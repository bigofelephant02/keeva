//! Dropbox OAuth 2.0 PKCE, token refresh, and shared authenticated HTTP transport framing.

use crate::http::{HttpHeader, HttpMethod, HttpRequest, HttpResponse};
use base64::{Engine as _, engine::general_purpose::URL_SAFE_NO_PAD};
use serde::Deserialize;
use sha2::{Digest as _, Sha256};
use zeroize::Zeroizing;

use super::super::{DropboxSecret, RemoteError};

pub(crate) const MAX_METADATA_BYTES: usize = 4 * 1024 * 1024;
pub const REDIRECT_URI: &str = "keelune://auth/dropbox";
const TOKEN_URL: &str = "https://api.dropboxapi.com/oauth2/token";

pub(crate) struct Authorization {
    verifier: Zeroizing<String>,
    state: Zeroizing<String>,
}

impl std::fmt::Debug for Authorization {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Authorization").finish_non_exhaustive()
    }
}

impl Authorization {
    pub(crate) fn new(client_id: &str) -> Result<(Self, Zeroizing<String>), RemoteError> {
        let mut verifier_bytes = Zeroizing::new([0u8; 32]);
        let mut state_bytes = Zeroizing::new([0u8; 32]);
        getrandom::fill(verifier_bytes.as_mut()).map_err(|_| RemoteError::Unsupported)?;
        getrandom::fill(state_bytes.as_mut()).map_err(|_| RemoteError::Unsupported)?;
        let verifier = Zeroizing::new(URL_SAFE_NO_PAD.encode(verifier_bytes.as_ref()));
        let state = Zeroizing::new(URL_SAFE_NO_PAD.encode(state_bytes.as_ref()));
        let challenge = URL_SAFE_NO_PAD.encode(Sha256::digest(verifier.as_bytes()));
        let query = url::form_urlencoded::Serializer::new(String::new())
            .append_pair("client_id", client_id)
            .append_pair("response_type", "code")
            .append_pair("redirect_uri", REDIRECT_URI)
            .append_pair("state", &state)
            .append_pair("code_challenge", &challenge)
            .append_pair("code_challenge_method", "S256")
            .append_pair("token_access_type", "offline")
            .finish();
        let auth_url = Zeroizing::new(format!("https://www.dropbox.com/oauth2/authorize?{query}"));
        Ok((Self { verifier, state }, auth_url))
    }

    pub(crate) fn exchange(
        &self,
        client_id: &str,
        callback: &str,
    ) -> Result<HttpRequest, RemoteError> {
        if callback.len() > MAX_METADATA_BYTES
            || callback.chars().any(char::is_control)
            || callback.contains('#')
        {
            return Err(RemoteError::InvalidResponse);
        }
        // Check the raw target before parsing can normalize userinfo, ports or paths.
        let query = callback
            .strip_prefix("keelune://auth/dropbox?")
            .ok_or(RemoteError::InvalidResponse)?;
        let mut state = None;
        let mut code = None;
        let mut fields = std::collections::HashSet::new();
        for (name, value) in url::form_urlencoded::parse(query.as_bytes()) {
            if !fields.insert(name.to_string()) {
                return Err(RemoteError::InvalidResponse);
            }
            // Query order is irrelevant. Secret values move into zeroizing buffers.
            match name.as_ref() {
                "state" => state = Some(Zeroizing::new(value.into_owned())),
                "code" => code = Some(Zeroizing::new(value.into_owned())),
                "error" => return Err(RemoteError::AuthExpired),
                _ => {}
            }
        }
        let code = code
            .filter(|value| valid_token(value))
            .ok_or(RemoteError::InvalidResponse)?;
        if state.as_deref().map(String::as_str) != Some(self.state.as_str()) {
            return Err(RemoteError::InvalidResponse);
        }
        let form = url::form_urlencoded::Serializer::new(String::new())
            .append_pair("grant_type", "authorization_code")
            .append_pair("code", &code)
            .append_pair("client_id", client_id)
            .append_pair("code_verifier", &self.verifier)
            .append_pair("redirect_uri", REDIRECT_URI)
            .finish();
        Ok(request(
            TOKEN_URL,
            Zeroizing::new(form.into_bytes()),
            None,
            MAX_METADATA_BYTES,
            false,
        ))
    }
}

pub(super) fn valid_token(value: &str) -> bool {
    !value.is_empty() && value.len() <= 16 * 1024 && !value.chars().any(char::is_control)
}

pub(crate) fn request(
    url: &str,
    body: Zeroizing<Vec<u8>>,
    access: Option<&str>,
    max_response_bytes: usize,
    mutating: bool,
) -> HttpRequest {
    let mut headers = vec![HttpHeader {
        name: "Accept-Encoding".into(),
        value: Zeroizing::new("identity".into()),
    }];
    if let Some(access) = access {
        headers.push(HttpHeader {
            name: "Authorization".into(),
            value: Zeroizing::new(format!("Bearer {access}")),
        });
    }
    headers.push(HttpHeader {
        name: "Content-Type".into(),
        value: Zeroizing::new(
            if url == TOKEN_URL {
                "application/x-www-form-urlencoded"
            } else {
                "application/json"
            }
            .into(),
        ),
    });
    HttpRequest {
        method: HttpMethod::Post,
        url: Zeroizing::new(url.into()),
        headers,
        body,
        max_response_bytes: max_response_bytes as u64,
        connect_timeout_ms: 10_000,
        total_timeout_ms: if mutating { 120_000 } else { 30_000 },
        mutating,
    }
}

pub(crate) fn metadata_status(response: &HttpResponse) -> Result<(), RemoteError> {
    if response.body.len() > MAX_METADATA_BYTES {
        return Err(RemoteError::TooLarge);
    }
    match response.status {
        200..=299 => Ok(()),
        401 | 403 => Err(RemoteError::AuthExpired),
        500..=599 | 429 => Err(RemoteError::NetworkUnavailable),
        _ => Err(RemoteError::InvalidResponse),
    }
}

#[derive(Deserialize)]
struct TokenResponse {
    access_token: Zeroizing<String>,
    #[serde(default)]
    refresh_token: Option<Zeroizing<String>>,
    expires_in: u64,
    token_type: String,
    #[serde(default)]
    account_id: Option<String>,
}

pub(crate) fn parse_tokens(
    response: HttpResponse,
    now_ms: u64,
    previous: Option<&DropboxSecret>,
) -> Result<(DropboxSecret, Option<String>), RemoteError> {
    metadata_status(&response)?;
    let token: TokenResponse =
        serde_json::from_slice(&response.body).map_err(|_| RemoteError::InvalidResponse)?;
    if !valid_token(&token.access_token)
        || !token.token_type.eq_ignore_ascii_case("bearer")
        || token.expires_in == 0
    {
        return Err(RemoteError::InvalidResponse);
    }
    let refresh_token = token
        .refresh_token
        .or_else(|| previous.map(|secret| secret.refresh_token.clone()))
        .filter(|value| valid_token(value))
        .ok_or(RemoteError::InvalidResponse)?;
    let expires_at_ms = token
        .expires_in
        .checked_mul(1000)
        .and_then(|duration| now_ms.checked_add(duration))
        .ok_or(RemoteError::InvalidResponse)?;
    if token
        .account_id
        .as_ref()
        .is_some_and(|value| !valid_token(value))
    {
        return Err(RemoteError::InvalidResponse);
    }
    Ok((
        DropboxSecret {
            access_token: token.access_token,
            refresh_token,
            expires_at_ms,
        },
        token.account_id,
    ))
}

pub(crate) fn current_account_request(secret: &DropboxSecret) -> HttpRequest {
    request(
        "https://api.dropboxapi.com/2/users/get_current_account",
        Zeroizing::new(b"null".to_vec()),
        Some(&secret.access_token),
        MAX_METADATA_BYTES,
        false,
    )
}

#[derive(Deserialize)]
struct AccountResponse {
    account_id: String,
    #[serde(default)]
    name: Option<AccountName>,
}

#[derive(Deserialize)]
struct AccountName {
    #[serde(default)]
    display_name: Option<String>,
}

pub(crate) fn parse_current_account(
    response: HttpResponse,
    expected_account: &str,
) -> Result<String, RemoteError> {
    metadata_status(&response)?;
    let account: AccountResponse =
        serde_json::from_slice(&response.body).map_err(|_| RemoteError::InvalidResponse)?;
    if account.account_id != expected_account {
        return Err(RemoteError::InvalidResponse);
    }
    Ok(account
        .name
        .and_then(|name| name.display_name)
        .filter(|name| {
            !name.trim().is_empty()
                && name.len() <= 16 * 1024
                && !name.chars().any(char::is_control)
        })
        .unwrap_or_else(|| "Dropbox".into()))
}

pub(crate) fn refresh_request(
    client_id: &str,
    secret: &DropboxSecret,
) -> Result<HttpRequest, RemoteError> {
    if !valid_token(&secret.refresh_token) {
        return Err(RemoteError::AuthExpired);
    }
    let body = url::form_urlencoded::Serializer::new(String::new())
        .append_pair("grant_type", "refresh_token")
        .append_pair("refresh_token", &secret.refresh_token)
        .append_pair("client_id", client_id)
        .finish();
    Ok(request(
        TOKEN_URL,
        Zeroizing::new(body.into_bytes()),
        None,
        MAX_METADATA_BYTES,
        false,
    ))
}
