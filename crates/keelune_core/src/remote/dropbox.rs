//! Dropbox protocol facts. Authorization and persistence remain owned by Core.
use base64::{Engine as _, engine::general_purpose::URL_SAFE_NO_PAD};
use keelune_platform::{HttpHeader, HttpMethod, HttpRequest, HttpResponse};
use serde::Deserialize;
use sha2::{Digest as _, Sha256};
use zeroize::Zeroizing;

use super::{DropboxSecret, RemoteError};

pub(crate) const MAX_METADATA_BYTES: usize = 4 * 1024 * 1024;
const REDIRECT_URI: &str = "keelune://auth/dropbox";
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

fn valid_token(value: &str) -> bool {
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

use super::{RemoteEntry, RemoteEntryKind, RemoteVersion, SourceMode, SourceRead, VaultSource};
use crate::connections::{ConnectionKind, ConnectionRecord};
use keelune_platform::{FileIdentity, FileRead};

pub(crate) fn normalize_folder(path: &str) -> Result<String, RemoteError> {
    if path == "/" || path.is_empty() {
        return Ok(String::new());
    }
    if path.len() > 16 * 1024
        || !path.starts_with('/')
        || path.starts_with("//")
        || path.chars().any(char::is_control)
        || path.contains('\\')
        || path.split('/').any(|segment| matches!(segment, "." | ".."))
    {
        return Err(RemoteError::InvalidPath);
    }
    Ok(path.trim_end_matches('/').to_owned())
}
fn validate_connection(connection: &ConnectionRecord) -> Result<(), RemoteError> {
    if connection.kind != ConnectionKind::Dropbox
        || connection.connection_id.is_empty()
        || !connection
            .dropbox_account_id
            .as_deref()
            .is_some_and(valid_token)
    {
        return Err(RemoteError::InvalidConnection);
    }
    Ok(())
}
pub(crate) fn validate_source(
    connection: &ConnectionRecord,
    source: &VaultSource,
) -> Result<(), RemoteError> {
    validate_connection(connection)?;
    match source {
        VaultSource::Dropbox {
            connection_id,
            file_id,
            path_display,
        } if connection_id == &connection.connection_id
            && file_id.starts_with("id:")
            && valid_token(file_id) =>
        {
            normalize_folder(path_display)?;
            Ok(())
        }
        _ => Err(RemoteError::InvalidPath),
    }
}
pub(crate) fn list_request(
    secret: &DropboxSecret,
    folder: &str,
    cursor: Option<&str>,
) -> Result<HttpRequest, RemoteError> {
    if !valid_token(&secret.access_token) {
        return Err(RemoteError::AuthExpired);
    }
    let (url, body) = if let Some(cursor) = cursor {
        if !valid_token(cursor) {
            return Err(RemoteError::InvalidResponse);
        }
        (
            "https://api.dropboxapi.com/2/files/list_folder/continue",
            serde_json::json!({"cursor":cursor}),
        )
    } else {
        (
            "https://api.dropboxapi.com/2/files/list_folder",
            serde_json::json!({"path":normalize_folder(folder)?,"recursive":false,"limit":2000}),
        )
    };
    Ok(request(
        url,
        Zeroizing::new(serde_json::to_vec(&body).map_err(|_| RemoteError::InvalidResponse)?),
        Some(&secret.access_token),
        MAX_METADATA_BYTES,
        false,
    ))
}

#[derive(Deserialize)]
struct ListResponse {
    entries: Vec<ListEntry>,
    cursor: Zeroizing<String>,
    has_more: bool,
}
#[derive(Deserialize)]
struct ListEntry {
    #[serde(rename = ".tag")]
    tag: String,
    name: String,
    #[serde(default)]
    path_display: Option<String>,
    #[serde(default)]
    path_lower: Option<String>,
    #[serde(default)]
    id: Option<String>,
    #[serde(default)]
    rev: Option<String>,
}
pub(crate) struct ListPage {
    pub entries: Vec<RemoteEntry>,
    pub entry_count: usize,
    pub cursor: Option<Zeroizing<String>>,
}
pub(crate) fn parse_list(response: HttpResponse) -> Result<ListPage, RemoteError> {
    metadata_status(&response)?;
    let list: ListResponse =
        serde_json::from_slice(&response.body).map_err(|_| RemoteError::InvalidResponse)?;
    if list.entries.len() > 5000 {
        return Err(RemoteError::TooLarge);
    }
    if list.has_more && !valid_token(&list.cursor) {
        return Err(RemoteError::InvalidResponse);
    }
    let entry_count = list.entries.len();
    let mut entries = Vec::new();
    for item in list.entries {
        if item.tag == "deleted" {
            continue;
        }
        if item.tag != "folder" && item.tag != "file" {
            return Err(RemoteError::InvalidResponse);
        }
        let path = item
            .path_display
            .or(item.path_lower)
            .ok_or(RemoteError::InvalidResponse)?;
        normalize_folder(&path).map_err(|_| RemoteError::InvalidResponse)?;
        if item.name.is_empty()
            || item.name.chars().any(char::is_control)
            || item.name.contains('/')
        {
            return Err(RemoteError::InvalidResponse);
        }
        let file_id = item
            .id
            .filter(|id| id.starts_with("id:") && valid_token(id))
            .ok_or(RemoteError::InvalidResponse)?;
        let kind = if item.tag == "folder" {
            RemoteEntryKind::Folder
        } else if item.name.to_ascii_lowercase().ends_with(".kdbx") {
            RemoteEntryKind::Vault
        } else {
            continue;
        };
        let remote_version = if kind == RemoteEntryKind::Vault {
            Some(RemoteVersion(
                item.rev
                    .filter(|rev| valid_token(rev))
                    .ok_or(RemoteError::InvalidResponse)?,
            ))
        } else {
            None
        };
        entries.push(RemoteEntry {
            path,
            display_name: item.name,
            kind,
            remote_version,
            file_id: Some(file_id),
        });
    }
    Ok(ListPage {
        entries,
        entry_count,
        cursor: list.has_more.then_some(list.cursor),
    })
}

pub(crate) fn download_request(
    connection: &ConnectionRecord,
    secret: &DropboxSecret,
    source: &VaultSource,
) -> Result<HttpRequest, RemoteError> {
    validate_source(connection, source)?;
    if !valid_token(&secret.access_token) {
        return Err(RemoteError::AuthExpired);
    }
    let VaultSource::Dropbox { file_id, .. } = source else {
        return Err(RemoteError::InvalidPath);
    };
    let mut request = request(
        "https://content.dropboxapi.com/2/files/download",
        Zeroizing::new(Vec::new()),
        Some(&secret.access_token),
        crate::kdbx::MAX_DATABASE_BYTES,
        false,
    );
    request
        .headers
        .retain(|header| header.name != "Content-Type");
    request.headers.push(HttpHeader {
        name: "Dropbox-API-Arg".into(),
        value: Zeroizing::new(serde_json::json!({"path":file_id}).to_string()),
    });
    Ok(request)
}
#[derive(Deserialize)]
struct FileMetadata {
    id: String,
    rev: String,
}
pub(crate) fn parse_download(
    connection: &ConnectionRecord,
    source: &VaultSource,
    response: HttpResponse,
) -> Result<SourceRead, RemoteError> {
    validate_source(connection, source)?;
    if response.body.len() > crate::kdbx::MAX_DATABASE_BYTES {
        return Err(RemoteError::TooLarge);
    }
    match response.status {
        200..=299 => {}
        401 | 403 => return Err(RemoteError::AuthExpired),
        409 => return Err(RemoteError::NotFound),
        429 | 500..=599 => return Err(RemoteError::NetworkUnavailable),
        _ => return Err(RemoteError::InvalidResponse),
    }
    if response.headers.iter().any(|header| {
        header.name.eq_ignore_ascii_case("content-encoding")
            && !header.value.eq_ignore_ascii_case("identity")
    }) {
        return Err(RemoteError::InvalidResponse);
    }
    let mut metadata = response
        .headers
        .iter()
        .filter(|header| header.name.eq_ignore_ascii_case("dropbox-api-result"));
    let header = metadata.next().ok_or(RemoteError::InvalidResponse)?;
    if metadata.next().is_some() || header.value.len() > MAX_METADATA_BYTES {
        return Err(RemoteError::InvalidResponse);
    }
    let file: FileMetadata =
        serde_json::from_str(&header.value).map_err(|_| RemoteError::InvalidResponse)?;
    let VaultSource::Dropbox { file_id, .. } = source else {
        return Err(RemoteError::InvalidPath);
    };
    if file.id != *file_id || !valid_token(&file.rev) {
        return Err(RemoteError::InvalidResponse);
    }
    Ok(SourceRead {
        file: FileRead {
            bytes: response.body,
            identity: Some(FileIdentity {
                scope: format!("dropbox:{}", connection.connection_id),
                value: file.id,
            }),
            writable: Some(true),
        },
        remote_version: Some(RemoteVersion(file.rev)),
        mode: SourceMode::Online,
    })
}
pub(crate) fn upload_request(
    connection: &ConnectionRecord,
    secret: &DropboxSecret,
    source: &VaultSource,
    version: &RemoteVersion,
    bytes: Zeroizing<Vec<u8>>,
) -> Result<HttpRequest, RemoteError> {
    validate_source(connection, source)?;
    if !valid_token(&secret.access_token) {
        return Err(RemoteError::AuthExpired);
    }
    if !valid_token(&version.0) {
        return Err(RemoteError::Unsupported);
    }
    if bytes.len() > crate::kdbx::MAX_DATABASE_BYTES {
        return Err(RemoteError::TooLarge);
    }
    let VaultSource::Dropbox { file_id, .. } = source else {
        return Err(RemoteError::InvalidPath);
    };
    let mut request = request(
        "https://content.dropboxapi.com/2/files/upload",
        bytes,
        Some(&secret.access_token),
        MAX_METADATA_BYTES,
        true,
    );
    if let Some(header) = request
        .headers
        .iter_mut()
        .find(|header| header.name == "Content-Type")
    {
        header.value = Zeroizing::new("application/octet-stream".into());
    }
    request.headers.push(HttpHeader { name: "Dropbox-API-Arg".into(), value: Zeroizing::new(serde_json::json!({"path":file_id,"mode":{".tag":"update","update":version.0},"autorename":false,"strict_conflict":true}).to_string()) });
    Ok(request)
}
pub(crate) fn classify_upload(response: &HttpResponse) -> Result<(), super::RemoteWriteError> {
    use super::RemoteWriteError as WriteError;
    if response.status >= 500 {
        return Err(WriteError::OutcomeUncertain);
    }
    if response.body.len() > MAX_METADATA_BYTES {
        return Err(WriteError::Failed(RemoteError::TooLarge));
    }
    match response.status {
        200..=299 => Ok(()),
        401 | 403 => Err(WriteError::Failed(RemoteError::AuthExpired)),
        409 => {
            let error: serde_json::Value = serde_json::from_slice(&response.body)
                .map_err(|_| WriteError::Failed(RemoteError::InvalidResponse))?;
            if error["error"][".tag"] == "path" && error["error"]["reason"][".tag"] == "conflict" {
                Err(WriteError::Conflict)
            } else {
                Err(WriteError::Failed(RemoteError::Unsupported))
            }
        }
        _ => Err(WriteError::Failed(RemoteError::Unsupported)),
    }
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
