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
/// Join a safe database filename below the selected Dropbox directory.
pub(crate) fn join_vault_path(
    folder_path: &str,
    name: &str,
) -> Result<(String, String), RemoteError> {
    let name = name.trim();
    if name.is_empty()
        || name == "."
        || name.len() > 255
        || name.contains(['/', '\\'])
        || name.contains("..")
        || name.chars().any(char::is_control)
    {
        return Err(RemoteError::InvalidPath);
    }
    let file_name = if name.to_ascii_lowercase().ends_with(".kdbx") {
        name.to_owned()
    } else {
        format!("{name}.kdbx")
    };
    if file_name.len() > 255 {
        return Err(RemoteError::InvalidPath);
    }
    let folder = normalize_folder(folder_path)?;
    let path = normalize_folder(&format!("{folder}/{file_name}"))?;
    Ok((path, file_name))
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
    #[serde(default)]
    path_display: Option<String>,
    #[serde(default)]
    path_lower: Option<String>,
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
/// Create only; Dropbox must reject an existing target without renaming it.
pub(crate) fn upload_create_request(
    connection: &ConnectionRecord,
    secret: &DropboxSecret,
    remote_path: &str,
    bytes: Zeroizing<Vec<u8>>,
) -> Result<HttpRequest, RemoteError> {
    validate_connection(connection)?;
    if !valid_token(&secret.access_token) {
        return Err(RemoteError::AuthExpired);
    }
    if bytes.len() > crate::kdbx::MAX_DATABASE_BYTES {
        return Err(RemoteError::TooLarge);
    }
    let path = normalize_folder(remote_path)?;
    if path.is_empty() || remote_path.ends_with('/') {
        return Err(RemoteError::InvalidPath);
    }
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
    request.headers.push(HttpHeader {
        name: "Dropbox-API-Arg".into(),
        value: Zeroizing::new(
            serde_json::json!({
                "path": path,
                "mode": "add",
                "autorename": false,
                "strict_conflict": true,
            })
            .to_string(),
        ),
    });
    Ok(request)
}

pub(crate) struct DropboxCreatedFile {
    pub file_id: String,
    pub path_display: String,
    pub rev: RemoteVersion,
}

impl std::fmt::Debug for DropboxCreatedFile {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("DropboxCreatedFile").finish_non_exhaustive()
    }
}

/// A receipt is not authenticated readback; the session must verify the created file.
pub(crate) fn parse_upload_create(
    response: HttpResponse,
) -> Result<DropboxCreatedFile, super::RemoteWriteError> {
    use super::RemoteWriteError as WriteError;
    classify_upload(&response)?;
    let file: FileMetadata = serde_json::from_slice(&response.body)
        .map_err(|_| WriteError::Failed(RemoteError::InvalidResponse))?;
    if !file.id.starts_with("id:") || !valid_token(&file.id) || !valid_token(&file.rev) {
        return Err(WriteError::Failed(RemoteError::InvalidResponse));
    }
    let path = file
        .path_display
        .or(file.path_lower)
        .ok_or(WriteError::Failed(RemoteError::InvalidResponse))?;
    if path.is_empty() || path.ends_with('/') {
        return Err(WriteError::Failed(RemoteError::InvalidResponse));
    }
    let path =
        normalize_folder(&path).map_err(|_| WriteError::Failed(RemoteError::InvalidResponse))?;
    Ok(DropboxCreatedFile {
        file_id: file.id,
        path_display: path,
        rev: RemoteVersion(file.rev),
    })
}

pub(crate) fn classify_upload(response: &HttpResponse) -> Result<(), super::RemoteWriteError> {
    use super::RemoteWriteError as WriteError;
    if (500..=599).contains(&response.status) {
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

#[cfg(test)]
mod tests {
    use super::*;

    fn connection() -> ConnectionRecord {
        ConnectionRecord {
            connection_id: "synthetic-dropbox".into(),
            kind: ConnectionKind::Dropbox,
            display_name: "Synthetic Dropbox".into(),
            webdav_base_url: None,
            dropbox_account_id: Some("synthetic-account".into()),
            keychain_account: "remote-connection-v1:synthetic-dropbox".into(),
        }
    }

    fn secret() -> DropboxSecret {
        DropboxSecret {
            access_token: Zeroizing::new("synthetic-access".into()),
            refresh_token: Zeroizing::new("synthetic-refresh".into()),
            expires_at_ms: 60_000,
        }
    }

    fn response(status: u16, body: &[u8]) -> HttpResponse {
        HttpResponse {
            status,
            headers: Vec::new(),
            body: Zeroizing::new(body.to_vec()),
        }
    }

    fn header<'a>(request: &'a HttpRequest, name: &str) -> Option<&'a str> {
        request
            .headers
            .iter()
            .find(|header| header.name.eq_ignore_ascii_case(name))
            .map(|header| header.value.as_str())
    }

    #[test]
    fn create_upload_receipt_preserves_file_identity_path_and_revision() {
        let created = parse_upload_create(response(200, br#"{"id":"id:synthetic-created","path_display":"/Team/Synthetic.kdbx","rev":"synthetic-revision"}"#))
            .expect("successful creation receipt must provide validated file metadata");
        assert!(
            created.file_id == "id:synthetic-created"
                && created.path_display == "/Team/Synthetic.kdbx"
                && created.rev == RemoteVersion("synthetic-revision".into()),
            "creation must preserve stable file identity, display path and exact remote revision"
        );
        let debug = format!("{created:?}");
        assert!(
            !debug.contains("synthetic-created")
                && !debug.contains("/Team/")
                && !debug.contains("synthetic-revision"),
            "creation receipt Debug must redact remote metadata"
        );
        let lower = parse_upload_create(response(201, br#"{"id":"id:synthetic-lower","path_lower":"/team/synthetic.kdbx","rev":"synthetic-lower-revision"}"#)).unwrap();
        assert!(
            lower.path_display == "/team/synthetic.kdbx",
            "lower path metadata must remain available when display path is absent"
        );
    }

    #[test]
    fn create_upload_receipt_rejects_conflicts_and_unvalidated_success() {
        use super::super::RemoteWriteError as WriteError;
        assert!(
            matches!(
                parse_upload_create(response(
                    409,
                    br#"{"error":{".tag":"path","reason":{".tag":"conflict"}}}"#
                )),
                Err(WriteError::Conflict)
            ),
            "a same-name conflict must never become a successful creation"
        );
        for status in [401, 403] {
            assert!(
                matches!(
                    parse_upload_create(response(status, b"")),
                    Err(WriteError::Failed(RemoteError::AuthExpired))
                ),
                "expired authorization must fail the creation receipt"
            );
        }
        for status in [500, 503, 599] {
            assert!(
                matches!(
                    parse_upload_create(response(status, b"")),
                    Err(WriteError::OutcomeUncertain)
                ),
                "a server error after a write must retain an uncertain outcome"
            );
        }
        for status in [300, 400, 404, 429, 600] {
            assert!(
                matches!(
                    parse_upload_create(response(status, b"")),
                    Err(WriteError::Failed(_))
                ),
                "other unsuccessful responses must be explicit failures"
            );
        }
        for body in [
            b"".as_slice(),
            br#"{}"#,
            br#"{"id":"synthetic-invalid","path_display":"/Synthetic.kdbx","rev":"synthetic-revision"}"#,
            br#"{"id":"id:synthetic","path_display":"/Synthetic.kdbx","rev":""}"#,
            br#"{"id":"id:synthetic","path_display":"/Synthetic.kdbx","rev":"invalid\nrevision"}"#,
            br#"{"id":"id:synthetic","rev":"synthetic-revision"}"#,
            br#"{"id":"id:synthetic","path_display":"","rev":"synthetic-revision"}"#,
            br#"{"id":"id:synthetic","path_display":"/","rev":"synthetic-revision"}"#,
            br#"{"id":"id:synthetic","path_display":"/team/","rev":"synthetic-revision"}"#,
            br#"{"id":"id:synthetic","path_display":"/team/../Synthetic.kdbx","rev":"synthetic-revision"}"#,
            br#"{"id":"id:synthetic","path_display":"relative.kdbx","rev":"synthetic-revision"}"#,
        ] {
            assert!(
                matches!(parse_upload_create(response(200, body)), Err(WriteError::Failed(RemoteError::InvalidResponse))),
                "a successful status without validated file metadata must not become success"
            );
        }
        assert!(
            matches!(
                parse_upload_create(response(409, b"not-json")),
                Err(WriteError::Failed(RemoteError::InvalidResponse))
            ),
            "an invalid conflict receipt must not pretend to prove a same-name conflict"
        );
        assert!(
            matches!(
                parse_upload_create(response(
                    409,
                    br#"{"error":{".tag":"path","reason":{".tag":"not_found"}}}"#
                )),
                Err(WriteError::Failed(RemoteError::Unsupported))
            ),
            "a different Dropbox path error must not become a same-name conflict"
        );
        let oversized = vec![0; MAX_METADATA_BYTES + 1];
        assert!(
            matches!(
                parse_upload_create(response(200, &oversized)),
                Err(WriteError::Failed(RemoteError::TooLarge))
            ),
            "creation receipt metadata must stay within its shared byte limit"
        );
        assert!(
            matches!(
                parse_upload_create(response(503, &oversized)),
                Err(WriteError::OutcomeUncertain)
            ),
            "bounded parsing must not erase uncertainty after a server write failure"
        );
    }

    #[test]
    fn create_upload_requires_non_overwrite_mode_and_valid_input() {
        let request = upload_create_request(
            &connection(),
            &secret(),
            "/team/Synthetic.kdbx",
            Zeroizing::new(vec![1, 2, 3]),
        )
        .expect("safe new vault upload must produce a conditional request");
        let arg: serde_json::Value =
            serde_json::from_str(header(&request, "Dropbox-API-Arg").unwrap()).unwrap();
        assert!(
            request.method == HttpMethod::Post
                && request.url.as_str() == "https://content.dropboxapi.com/2/files/upload"
                && request.mutating
                && request.body.as_slice() == [1, 2, 3]
                && header(&request, "Content-Type") == Some("application/octet-stream")
                && header(&request, "Accept-Encoding") == Some("identity")
                && header(&request, "Authorization").is_some()
                && arg["path"] == "/team/Synthetic.kdbx"
                && arg["mode"] == "add"
                && arg["autorename"] == false
                && arg["strict_conflict"] == true,
            "creation must send candidate bytes with add mode and reject overwrite or automatic rename"
        );
        assert!(
            request.max_response_bytes == MAX_METADATA_BYTES as u64
                && request.connect_timeout_ms == 10_000
                && request.total_timeout_ms == 120_000,
            "creation request must carry bounded metadata and whole-request budgets"
        );
        for path in [
            "",
            "/",
            "relative",
            "//team/file.kdbx",
            "/team/../file.kdbx",
            "/team/",
        ] {
            assert!(
                matches!(
                    upload_create_request(&connection(), &secret(), path, Zeroizing::new(vec![1])),
                    Err(RemoteError::InvalidPath)
                ),
                "creation upload must target a valid file path instead of a directory"
            );
        }
        let mut invalid_connection = connection();
        invalid_connection.kind = ConnectionKind::WebDav;
        assert!(
            matches!(
                upload_create_request(
                    &invalid_connection,
                    &secret(),
                    "/Synthetic.kdbx",
                    Zeroizing::new(vec![1])
                ),
                Err(RemoteError::InvalidConnection)
            ),
            "creation upload must reject another provider's connection"
        );
        let mut invalid_secret = secret();
        invalid_secret.access_token = Zeroizing::new("invalid\ntoken".into());
        assert!(
            matches!(
                upload_create_request(
                    &connection(),
                    &invalid_secret,
                    "/Synthetic.kdbx",
                    Zeroizing::new(vec![1])
                ),
                Err(RemoteError::AuthExpired)
            ),
            "creation upload must reject an unsafe access token"
        );
        assert!(
            matches!(
                upload_create_request(
                    &connection(),
                    &secret(),
                    "/Synthetic.kdbx",
                    Zeroizing::new(vec![0; crate::kdbx::MAX_DATABASE_BYTES + 1])
                ),
                Err(RemoteError::TooLarge)
            ),
            "creation upload must reject a database above the shared size limit"
        );
    }

    #[test]
    fn create_vault_path_normalizes_folder_and_rejects_unsafe_names() {
        let (path, file_name) = join_vault_path("/team/", "  Synthetic.KDBX  ")
            .expect("safe new vault name must join the selected directory");
        assert!(
            path == "/team/Synthetic.KDBX" && file_name == "Synthetic.KDBX",
            "existing database suffix must remain single and unchanged"
        );
        let (path, file_name) = join_vault_path("/", "保险库").unwrap();
        assert!(
            path == "/保险库.kdbx" && file_name == "保险库.kdbx",
            "root directory must retain the Unicode filename"
        );
        for name in ["", "  ", ".", "..", "vault..old", "a/b", "a\\b", "a\nb"] {
            assert!(
                matches!(
                    join_vault_path("/team", name),
                    Err(RemoteError::InvalidPath)
                ),
                "unsafe new vault name must fail before any request"
            );
        }
        for name in ["a".repeat(251), "界".repeat(84)] {
            assert!(
                matches!(
                    join_vault_path("/team", &name),
                    Err(RemoteError::InvalidPath)
                ),
                "the completed database filename must fit its byte limit"
            );
        }
        for folder in ["relative", "//team", "/team/../other", "/team\\other"] {
            assert!(
                matches!(
                    join_vault_path(folder, "Synthetic"),
                    Err(RemoteError::InvalidPath)
                ),
                "selected directory must be a valid absolute Dropbox path"
            );
        }
    }
}
