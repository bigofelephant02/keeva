//! Pure WebDAV request construction and bounded response parsing.
//!
//! The session owns authorization, write permission, retries and readback.

mod propfind;

use std::fmt;

use crate::http::{HttpHeader, HttpMethod, HttpRequest, HttpResponse};
use base64::{Engine as _, engine::general_purpose::STANDARD};
use keeva_platform::{FileIdentity, FileRead};
use url::Url;
use zeroize::Zeroizing;

use crate::connections::{ConnectionKind, ConnectionRecord};

pub use propfind::parse_propfind_response;

use super::{
    RemoteVersion, SourceRead, WebDavSecret, join_vault_path_with, normalize_webdav_base_url,
};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum WebDavError {
    InvalidPath,
    InvalidConnection,
    InvalidResponse,
    TooLarge,
    AuthExpired,
    NotFound,
    Conflict,
    OutcomeUncertain,
    NetworkUnavailable,
    Unsupported,
}

impl fmt::Display for WebDavError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            Self::InvalidPath => "invalid WebDAV path",
            Self::InvalidConnection => "invalid WebDAV connection",
            Self::InvalidResponse => "invalid WebDAV response",
            Self::TooLarge => "WebDAV data exceeds its size limit",
            Self::AuthExpired => "WebDAV authorization has expired",
            Self::NotFound => "WebDAV resource was not found",
            Self::Conflict => "WebDAV precondition failed",
            Self::OutcomeUncertain => "WebDAV write outcome is uncertain",
            Self::NetworkUnavailable => "WebDAV network is unavailable",
            Self::Unsupported => "WebDAV operation is unsupported",
        })
    }
}

impl std::error::Error for WebDavError {}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum GetOutcome {
    Modified(SourceRead),
    NotModified { remote_version: RemoteVersion },
}

#[derive(Clone, Copy)]
pub enum PutCondition<'a> {
    Update(&'a RemoteVersion),
    Create,
}

impl fmt::Debug for PutCondition<'_> {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("PutCondition").finish_non_exhaustive()
    }
}

const MAX_METADATA_BYTES: usize = 4 * 1024 * 1024;
const MAX_XML_DEPTH: usize = 64;
const MAX_PATH_BYTES: usize = 16 * 1024;
const PROPFIND_BODY: &[u8] = br#"<?xml version="1.0" encoding="utf-8"?><d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/><d:getetag/></d:prop></d:propfind>"#;
const PROPFIND_EXISTS_BODY: &[u8] = br#"<?xml version="1.0" encoding="utf-8"?><d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/></d:prop></d:propfind>"#;

fn decode_segment(segment: &str) -> Result<String, WebDavError> {
    let mut decoded = Vec::with_capacity(segment.len());
    let bytes = segment.as_bytes();
    let mut index = 0;
    while index < bytes.len() {
        if bytes[index] == b'%' {
            let high = bytes
                .get(index + 1)
                .and_then(|byte| (*byte as char).to_digit(16));
            let low = bytes
                .get(index + 2)
                .and_then(|byte| (*byte as char).to_digit(16));
            let (Some(high), Some(low)) = (high, low) else {
                return Err(WebDavError::InvalidPath);
            };
            decoded.push((high * 16 + low) as u8);
            index += 3;
        } else {
            decoded.push(bytes[index]);
            index += 1;
        }
    }
    let value = String::from_utf8(decoded).map_err(|_| WebDavError::InvalidPath)?;
    if value == "."
        || value == ".."
        || value.chars().any(|character| {
            character.is_control() || matches!(character, '/' | '\\' | '?' | '#' | '%')
        })
    {
        return Err(WebDavError::InvalidPath);
    }
    Ok(value)
}

fn canonical_path(raw: &str) -> Result<String, WebDavError> {
    if raw.len() > MAX_PATH_BYTES
        || raw.chars().any(char::is_control)
        || raw.contains(['\\', '?', '#'])
    {
        return Err(WebDavError::InvalidPath);
    }
    let segments = raw
        .split('/')
        .map(decode_segment)
        .collect::<Result<Vec<_>, _>>()?;
    let decoded = segments.join("/");
    // set_path performs canonical UTF-8 escaping without URL dot-segment removal.
    let mut url = Url::parse("https://path.invalid/").map_err(|_| WebDavError::InvalidPath)?;
    url.set_path(&decoded);
    Ok(url.path().to_owned())
}

/// Validate before URL parsing can erase traversal, controls or backslashes.
pub(super) fn validate_base_path(input: &str) -> Result<(), WebDavError> {
    if input.chars().any(char::is_control) || input.contains(['\\', '?', '#']) {
        return Err(WebDavError::InvalidPath);
    }
    let (_, remainder) = input.split_once(':').ok_or(WebDavError::InvalidPath)?;
    let remainder = remainder
        .strip_prefix("//")
        .ok_or(WebDavError::InvalidPath)?;
    let path = remainder.find('/').map_or("/", |index| &remainder[index..]);
    canonical_path(path).map(|_| ())
}

fn base_url(connection: &ConnectionRecord) -> Result<Url, WebDavError> {
    if connection.kind != ConnectionKind::WebDav
        || connection.connection_id.is_empty()
        || connection.connection_id.chars().any(char::is_control)
    {
        return Err(WebDavError::InvalidConnection);
    }
    let input = connection
        .webdav_base_url
        .as_deref()
        .ok_or(WebDavError::InvalidConnection)?;
    let normalized =
        normalize_webdav_base_url(input).map_err(|_| WebDavError::InvalidConnection)?;
    let mut base = Url::parse(&normalized).map_err(|_| WebDavError::InvalidConnection)?;
    let path = canonical_path(base.path()).map_err(|_| WebDavError::InvalidConnection)?;
    base.set_path(&path);
    Ok(base)
}

/// Empty input and `/` select the configured base directory.
/// Other paths must remain below that directory on the configured origin.
pub fn normalize_path(connection: &ConnectionRecord, path: &str) -> Result<String, WebDavError> {
    let base = base_url(connection)?;
    if path.is_empty() || path == "/" {
        return Ok(base.path().to_owned());
    }
    if path.chars().any(char::is_control)
        || path.contains(['\\', '?', '#'])
        || path.starts_with("//")
    {
        return Err(WebDavError::InvalidPath);
    }
    let normalized = if path.contains("://") {
        validate_base_path(path)?;
        let url = Url::parse(path).map_err(|_| WebDavError::InvalidPath)?;
        let authority = path
            .split_once("://")
            .map(|(_, rest)| rest.split('/').next().unwrap_or_default())
            .ok_or(WebDavError::InvalidPath)?;
        if url.scheme() != "https"
            || url.origin() != base.origin()
            || !url.username().is_empty()
            || url.password().is_some()
            || authority.contains('@')
        {
            return Err(WebDavError::InvalidPath);
        }
        canonical_path(url.path())?
    } else if path.starts_with('/') {
        canonical_path(path)?
    } else {
        canonical_path(&format!("{}{path}", base.path()))?
    };
    if !normalized.starts_with(base.path()) {
        return Err(WebDavError::InvalidPath);
    }
    Ok(normalized)
}

/// Join a new vault name below the selected connection directory.
pub fn join_vault_path(
    connection: &ConnectionRecord,
    folder_path: &str,
    name: &str,
) -> Result<(String, String), WebDavError> {
    join_vault_path_with(
        folder_path,
        name,
        WebDavError::InvalidPath,
        |path| normalize_path(connection, path),
        |path, file_name| {
            let segment = path.rsplit('/').next().ok_or(WebDavError::InvalidPath)?;
            if decode_segment(segment)? != file_name {
                return Err(WebDavError::InvalidPath);
            }
            Ok(())
        },
    )
}

fn request(
    connection: &ConnectionRecord,
    secret: &WebDavSecret,
    path: &str,
    method: HttpMethod,
    body: Zeroizing<Vec<u8>>,
    max_response_bytes: usize,
    mutating: bool,
) -> Result<HttpRequest, WebDavError> {
    let normalized = normalize_path(connection, path)?;
    let mut url = base_url(connection)?;
    url.set_path(&normalized);
    if secret.username.contains(':')
        || secret
            .username
            .bytes()
            .chain(secret.password.bytes())
            .any(|byte| byte <= 0x1f || byte == 0x7f)
    {
        return Err(WebDavError::InvalidConnection);
    }
    let raw = Zeroizing::new(format!("{}:{}", secret.username, secret.password.as_str()));
    let encoded = Zeroizing::new(STANDARD.encode(raw.as_bytes()));
    Ok(HttpRequest {
        method,
        url: Zeroizing::new(url.into()),
        headers: vec![
            HttpHeader {
                name: "Authorization".into(),
                value: Zeroizing::new(format!("Basic {}", encoded.as_str())),
            },
            HttpHeader {
                name: "Accept-Encoding".into(),
                value: Zeroizing::new("identity".into()),
            },
        ],
        body,
        max_response_bytes: max_response_bytes as u64,
        connect_timeout_ms: 10_000,
        total_timeout_ms: if mutating { 120_000 } else { 30_000 },
        mutating,
    })
}

pub fn build_propfind_request(
    connection: &ConnectionRecord,
    secret: &WebDavSecret,
    folder_path: &str,
) -> Result<HttpRequest, WebDavError> {
    let mut folder = normalize_path(connection, folder_path)?;
    if !folder.ends_with('/') {
        folder.push('/');
    }
    let mut result = request(
        connection,
        secret,
        &folder,
        HttpMethod::Propfind,
        Zeroizing::new(PROPFIND_BODY.to_vec()),
        MAX_METADATA_BYTES,
        false,
    )?;
    result.headers.push(HttpHeader {
        name: "Depth".into(),
        value: Zeroizing::new("1".into()),
    });
    result.headers.push(HttpHeader {
        name: "Content-Type".into(),
        value: Zeroizing::new("application/xml; charset=utf-8".into()),
    });
    Ok(result)
}

pub fn build_exists_request(
    connection: &ConnectionRecord,
    secret: &WebDavSecret,
    remote_path: &str,
) -> Result<HttpRequest, WebDavError> {
    let normalized = normalize_path(connection, remote_path)?;
    if normalized.ends_with('/') {
        return Err(WebDavError::InvalidPath);
    }
    let mut result = request(
        connection,
        secret,
        &normalized,
        HttpMethod::Propfind,
        Zeroizing::new(PROPFIND_EXISTS_BODY.to_vec()),
        MAX_METADATA_BYTES,
        false,
    )?;
    result.headers.push(HttpHeader {
        name: "Depth".into(),
        value: Zeroizing::new("0".into()),
    });
    result.headers.push(HttpHeader {
        name: "Content-Type".into(),
        value: Zeroizing::new("application/xml; charset=utf-8".into()),
    });
    Ok(result)
}

pub fn classify_exists_response(response: &HttpResponse) -> Result<bool, WebDavError> {
    if response.body.len() > MAX_METADATA_BYTES {
        return Err(WebDavError::TooLarge);
    }
    match response.status {
        404 => Ok(false),
        200 | 207 => Ok(true),
        401 | 403 => Err(WebDavError::AuthExpired),
        500..=599 => Err(WebDavError::NetworkUnavailable),
        _ => Err(WebDavError::InvalidResponse),
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum ParsedEtag<'a> {
    /// RFC 9110 §8.8.3 quoted strong entity-tag (`"..."`).
    Quoted(&'a str),
    /// Non-standard unquoted strong ETag token emitted by some WebDAV servers.
    /// Echoed verbatim in `If-Match` / `If-None-Match`; never wrapped in quotes.
    Unquoted(&'a str),
}

impl<'a> ParsedEtag<'a> {
    fn as_str(self) -> &'a str {
        match self {
            Self::Quoted(value) | Self::Unquoted(value) => value,
        }
    }
}

fn parse_strong_etag(value: &str) -> Option<ParsedEtag<'_>> {
    let bytes = value.as_bytes();
    if bytes.is_empty() || bytes.len() > 8 * 1024 {
        return None;
    }
    if bytes.first() == Some(&b'"') || bytes.last() == Some(&b'"') {
        if bytes.len() <= 2
            || bytes.first() != Some(&b'"')
            || bytes.last() != Some(&b'"')
            || !bytes[1..bytes.len() - 1]
                .iter()
                .all(|byte| *byte == 0x21 || (0x23..=0x7e).contains(byte) || *byte >= 0x80)
        {
            return None;
        }
        return Some(ParsedEtag::Quoted(value));
    }
    if value == "*"
        || (bytes.len() >= 2 && matches!(bytes[0], b'W' | b'w') && bytes[1] == b'/')
        || !bytes
            .iter()
            .all(|byte| *byte == 0x21 || ((0x23..=0x7e).contains(byte) && *byte != b','))
    {
        return None;
    }
    Some(ParsedEtag::Unquoted(value))
}

fn strong_version(value: &str) -> Option<RemoteVersion> {
    parse_strong_etag(value).map(|tag| RemoteVersion(tag.as_str().to_owned()))
}

pub fn is_strong_version(version: &RemoteVersion) -> bool {
    strong_version(&version.0).is_some()
}

fn response_status(status: u16) -> Result<(), WebDavError> {
    match status {
        401 | 403 => Err(WebDavError::AuthExpired),
        404 => Err(WebDavError::NotFound),
        500..=599 => Err(WebDavError::NetworkUnavailable),
        _ => Err(WebDavError::InvalidResponse),
    }
}

#[cfg(test)]
pub fn build_get_request(
    connection: &ConnectionRecord,
    secret: &WebDavSecret,
    remote_path: &str,
) -> Result<HttpRequest, WebDavError> {
    build_conditional_get_request(connection, secret, remote_path, None)
}

pub fn build_conditional_get_request(
    connection: &ConnectionRecord,
    secret: &WebDavSecret,
    remote_path: &str,
    remote_version: Option<&RemoteVersion>,
) -> Result<HttpRequest, WebDavError> {
    let mut result = request(
        connection,
        secret,
        remote_path,
        HttpMethod::Get,
        Zeroizing::new(Vec::new()),
        crate::kdbx::MAX_DATABASE_BYTES,
        false,
    )?;
    if let Some(version) = remote_version.filter(|version| is_strong_version(version)) {
        result.headers.push(HttpHeader {
            name: "If-None-Match".into(),
            value: Zeroizing::new(version.0.clone()),
        });
    }
    Ok(result)
}

fn response_header<'a>(
    response: &'a HttpResponse,
    name: &str,
) -> Result<Option<&'a str>, WebDavError> {
    let mut matches = response
        .headers
        .iter()
        .filter(|header| header.name.eq_ignore_ascii_case(name));
    let value = matches.next().map(|header| header.value.as_str());
    if matches.next().is_some() || value.is_some_and(|value| value.len() > 8 * 1024) {
        return Err(WebDavError::InvalidResponse);
    }
    Ok(value)
}

pub fn parse_get_response(
    connection: &ConnectionRecord,
    remote_path: &str,
    response: HttpResponse,
) -> Result<SourceRead, WebDavError> {
    if response.body.len() > crate::kdbx::MAX_DATABASE_BYTES {
        return Err(WebDavError::TooLarge);
    }
    if response.status != 200 {
        return response_status(response.status).and(Err(WebDavError::InvalidResponse));
    }
    if let Some(encoding) = response_header(&response, "Content-Encoding")?
        && !encoding.eq_ignore_ascii_case("identity")
    {
        return Err(WebDavError::Unsupported);
    }
    if let Some(length) = response_header(&response, "Content-Length")? {
        let length: u64 = length.parse().map_err(|_| WebDavError::InvalidResponse)?;
        if length > crate::kdbx::MAX_DATABASE_BYTES as u64 {
            return Err(WebDavError::TooLarge);
        }
        if length != response.body.len() as u64 {
            return Err(WebDavError::InvalidResponse);
        }
    }
    let remote_version = response_header(&response, "ETag")?.and_then(strong_version);
    source_read(connection, remote_path, response.body, remote_version)
}

fn source_read(
    connection: &ConnectionRecord,
    remote_path: &str,
    bytes: Zeroizing<Vec<u8>>,
    remote_version: Option<RemoteVersion>,
) -> Result<SourceRead, WebDavError> {
    let path = normalize_path(connection, remote_path)?;
    let origin = base_url(connection)?.origin().ascii_serialization();
    Ok(SourceRead {
        file: FileRead {
            bytes,
            identity: Some(FileIdentity {
                scope: format!("webdav:{}:{origin}", connection.connection_id),
                value: path,
            }),
            writable: Some(remote_version.is_some()),
        },
        remote_version,
        mode: super::SourceMode::Online,
    })
}

/// Reuse ciphertext only after a strong validator has confirmed it online.
pub fn source_read_from_cached(
    connection: &ConnectionRecord,
    remote_path: &str,
    bytes: Zeroizing<Vec<u8>>,
    remote_version: RemoteVersion,
) -> Result<SourceRead, WebDavError> {
    if bytes.len() > crate::kdbx::MAX_DATABASE_BYTES {
        return Err(WebDavError::TooLarge);
    }
    if !is_strong_version(&remote_version) {
        return Err(WebDavError::InvalidResponse);
    }
    source_read(connection, remote_path, bytes, Some(remote_version))
}

pub fn parse_conditional_get_response(
    connection: &ConnectionRecord,
    remote_path: &str,
    response: HttpResponse,
    expected_version: Option<&RemoteVersion>,
) -> Result<GetOutcome, WebDavError> {
    if response.status != 304 {
        return parse_get_response(connection, remote_path, response).map(GetOutcome::Modified);
    }
    normalize_path(connection, remote_path)?;
    let expected = expected_version
        .filter(|version| is_strong_version(version))
        .ok_or(WebDavError::InvalidResponse)?;
    if !response.body.is_empty() {
        return Err(WebDavError::InvalidResponse);
    }
    if let Some(etag) = response_header(&response, "ETag")?
        && strong_version(etag).as_ref() != Some(expected)
    {
        return Err(WebDavError::InvalidResponse);
    }
    // A 304 Content-Length describes the selected representation, not a body.
    Ok(GetOutcome::NotModified {
        remote_version: expected.clone(),
    })
}

pub fn build_put_request(
    connection: &ConnectionRecord,
    secret: &WebDavSecret,
    remote_path: &str,
    condition: PutCondition<'_>,
    bytes: Zeroizing<Vec<u8>>,
) -> Result<HttpRequest, WebDavError> {
    if bytes.len() > crate::kdbx::MAX_DATABASE_BYTES {
        return Err(WebDavError::TooLarge);
    }
    let normalized = normalize_path(connection, remote_path)?;
    if normalized.ends_with('/') {
        return Err(WebDavError::InvalidPath);
    }
    let precondition = match condition {
        PutCondition::Update(version) => {
            if strong_version(&version.0).is_none() {
                return Err(WebDavError::Unsupported);
            }
            HttpHeader {
                name: "If-Match".into(),
                value: Zeroizing::new(version.0.clone()),
            }
        }
        PutCondition::Create => HttpHeader {
            name: "If-None-Match".into(),
            value: Zeroizing::new("*".into()),
        },
    };
    let mut result = request(
        connection,
        secret,
        &normalized,
        HttpMethod::Put,
        bytes,
        MAX_METADATA_BYTES,
        true,
    )?;
    result.headers.push(precondition);
    result.headers.push(HttpHeader {
        name: "Content-Type".into(),
        value: Zeroizing::new("application/octet-stream".into()),
    });
    Ok(result)
}

/// Success is a protocol receipt only. The session must authenticate readback.
pub fn classify_put_response(response: &HttpResponse) -> Result<(), WebDavError> {
    if response.body.len() > MAX_METADATA_BYTES {
        return Err(WebDavError::TooLarge);
    }
    match response.status {
        200 | 201 | 204 => Ok(()),
        401 | 403 => Err(WebDavError::AuthExpired),
        404 => Err(WebDavError::NotFound),
        412 => Err(WebDavError::Conflict),
        428 => Err(WebDavError::Unsupported),
        500..=599 => Err(WebDavError::OutcomeUncertain),
        _ => Err(WebDavError::InvalidResponse),
    }
}

#[cfg(test)]
mod tests;
