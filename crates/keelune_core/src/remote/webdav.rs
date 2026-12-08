//! Pure WebDAV request construction and bounded response parsing.
//!
//! The session owns authorization, write permission, retries and readback.

use std::collections::BTreeMap;
use std::fmt;

use base64::{Engine as _, engine::general_purpose::STANDARD};
use keelune_platform::{FileIdentity, FileRead, HttpHeader, HttpMethod, HttpRequest, HttpResponse};
use quick_xml::{NsReader, XmlVersion, events::Event, name::ResolveResult};
use url::Url;
use zeroize::Zeroizing;

use crate::connections::{ConnectionKind, ConnectionRecord};

use super::{
    RemoteBrowse, RemoteEntry, RemoteEntryKind, RemoteVersion, SourceRead, WebDavSecret,
    normalize_webdav_base_url,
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
    let name = name.trim();
    if name.is_empty()
        || name == "."
        || name.len() > 255
        || name.contains(['/', '\\'])
        || name.contains("..")
        || name.chars().any(char::is_control)
    {
        return Err(WebDavError::InvalidPath);
    }
    let file_name = if name.to_ascii_lowercase().ends_with(".kdbx") {
        name.to_owned()
    } else {
        format!("{name}.kdbx")
    };
    if file_name.len() > 255 {
        return Err(WebDavError::InvalidPath);
    }
    let folder = normalize_path(connection, folder_path)?;
    let path = format!("{}/{file_name}", folder.trim_end_matches('/'));
    let path = normalize_path(connection, &path)?;
    let segment = path.rsplit('/').next().ok_or(WebDavError::InvalidPath)?;
    if decode_segment(segment)? != file_name {
        return Err(WebDavError::InvalidPath);
    }
    Ok((path, file_name))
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

#[derive(Clone, Copy, PartialEq, Eq)]
enum Tag {
    Multistatus,
    Response,
    Href,
    Propstat,
    Prop,
    Status,
    ResourceType,
    Collection,
    Etag,
    Other,
}

fn dav_tag(namespace: ResolveResult<'_>, local: &[u8]) -> Result<Tag, WebDavError> {
    match namespace {
        ResolveResult::Unknown(_) => return Err(WebDavError::InvalidResponse),
        ResolveResult::Unbound => return Ok(Tag::Other),
        ResolveResult::Bound(value) => {
            let namespace = quick_xml::escape::unescape(value.as_ref())
                .map_err(|_| WebDavError::InvalidResponse)?;
            if !namespace.chars().all(legal_xml_character) {
                return Err(WebDavError::InvalidResponse);
            }
            if namespace != "DAV:" {
                return Ok(Tag::Other);
            }
        }
    }
    Ok(match local {
        b"multistatus" => Tag::Multistatus,
        b"response" => Tag::Response,
        b"href" => Tag::Href,
        b"propstat" => Tag::Propstat,
        b"prop" => Tag::Prop,
        b"status" => Tag::Status,
        b"resourcetype" => Tag::ResourceType,
        b"collection" => Tag::Collection,
        b"getetag" => Tag::Etag,
        _ => Tag::Other,
    })
}

#[derive(Default)]
struct Props {
    resource_type: bool,
    collection: bool,
    etag: Option<String>,
    status: String,
}

#[derive(Default)]
struct DavResponse {
    href: String,
    href_seen: bool,
    status: String,
    resource_type: bool,
    collection: bool,
    etag: Option<String>,
}

fn success_status(status: &str) -> Result<bool, WebDavError> {
    let mut parts = status.split_ascii_whitespace();
    let protocol = parts.next().ok_or(WebDavError::InvalidResponse)?;
    if !matches!(
        protocol,
        "HTTP/1.0" | "HTTP/1.1" | "HTTP/2" | "HTTP/2.0" | "HTTP/3"
    ) {
        return Err(WebDavError::InvalidResponse);
    }
    let code = parts.next().ok_or(WebDavError::InvalidResponse)?;
    if code.len() != 3 || !code.bytes().all(|byte| byte.is_ascii_digit()) {
        return Err(WebDavError::InvalidResponse);
    }
    let code: u16 = code.parse().map_err(|_| WebDavError::InvalidResponse)?;
    Ok((200..300).contains(&code))
}

fn strong_version(value: &str) -> Option<RemoteVersion> {
    let bytes = value.as_bytes();
    if bytes.len() <= 2
        || bytes.len() > 8 * 1024
        || bytes.first() != Some(&b'"')
        || bytes.last() != Some(&b'"')
        || !bytes[1..bytes.len() - 1]
            .iter()
            .all(|byte| *byte == 0x21 || (0x23..=0x7e).contains(byte) || *byte >= 0x80)
    {
        return None;
    }
    Some(RemoteVersion(value.to_owned()))
}

fn response_status(status: u16) -> Result<(), WebDavError> {
    match status {
        401 | 403 => Err(WebDavError::AuthExpired),
        404 => Err(WebDavError::NotFound),
        500..=599 => Err(WebDavError::NetworkUnavailable),
        _ => Err(WebDavError::InvalidResponse),
    }
}

fn append_entry(
    connection: &ConnectionRecord,
    folder: &str,
    item: DavResponse,
    entries: &mut BTreeMap<String, RemoteEntry>,
) -> Result<(), WebDavError> {
    if !item.href_seen || item.href.is_empty() {
        return Err(WebDavError::InvalidResponse);
    }
    let mut path = normalize_path(connection, &item.href)?;
    if !item.status.is_empty() && !success_status(&item.status)? {
        return Ok(());
    }
    if !item.resource_type {
        return Ok(());
    }
    if item.collection && !path.ends_with('/') {
        path.push('/');
    }
    if path.trim_end_matches('/') == folder.trim_end_matches('/') {
        return Ok(());
    }
    let relative = path.strip_prefix(folder).ok_or(WebDavError::InvalidPath)?;
    let filename = relative.trim_end_matches('/');
    if filename.is_empty() || filename.contains('/') {
        return Err(WebDavError::InvalidPath);
    }
    let display_name = decode_segment(filename)?;
    let kind = if item.collection {
        RemoteEntryKind::Folder
    } else if display_name.to_ascii_lowercase().ends_with(".kdbx") {
        RemoteEntryKind::Vault
    } else {
        return Ok(());
    };
    let entry = RemoteEntry {
        path: path.clone(),
        display_name,
        kind,
        remote_version: item.etag.as_deref().and_then(strong_version),
        file_id: None,
    };
    if let Some(previous) = entries.insert(path, entry.clone())
        && previous != entry
    {
        return Err(WebDavError::InvalidResponse);
    }
    Ok(())
}

fn legal_xml_character(character: char) -> bool {
    matches!(character, '\t' | '\n' | '\r')
        || matches!(character as u32, 0x20..=0xd7ff | 0xe000..=0xfffd | 0x10000..=0x10ffff)
}

fn append_xml_text(
    stack: &[Tag],
    text: &str,
    item: &mut DavResponse,
    props: &mut Props,
) -> Result<(), WebDavError> {
    if !text.chars().all(legal_xml_character) {
        return Err(WebDavError::InvalidResponse);
    }
    match stack {
        [Tag::Multistatus, Tag::Response, Tag::Href] => item.href.push_str(text),
        [Tag::Multistatus, Tag::Response, Tag::Status] => item.status.push_str(text),
        [Tag::Multistatus, Tag::Response, Tag::Propstat, Tag::Status] => {
            props.status.push_str(text)
        }
        [
            Tag::Multistatus,
            Tag::Response,
            Tag::Propstat,
            Tag::Prop,
            Tag::Etag,
        ] => {
            props
                .etag
                .as_mut()
                .ok_or(WebDavError::InvalidResponse)?
                .push_str(text);
        }
        [] if !text.trim().is_empty() => return Err(WebDavError::InvalidResponse),
        _ => (),
    }
    Ok(())
}

pub fn parse_propfind_response(
    connection: &ConnectionRecord,
    folder_path: &str,
    response: HttpResponse,
) -> Result<RemoteBrowse, WebDavError> {
    if response.body.len() > MAX_METADATA_BYTES {
        return Err(WebDavError::TooLarge);
    }
    if response.status != 207 {
        return response_status(response.status).and(Err(WebDavError::InvalidResponse));
    }
    let mut folder = normalize_path(connection, folder_path)?;
    if !folder.ends_with('/') {
        folder.push('/');
    }
    let mut reader = NsReader::from_reader(response.body.as_slice());
    reader.config_mut().expand_empty_elements = true;
    let mut stack = Vec::new();
    let mut root_seen = false;
    let mut root_closed = false;
    let mut item = DavResponse::default();
    let mut props = Props::default();
    let mut entries = BTreeMap::new();
    loop {
        let (namespace, event) = reader
            .read_resolved_event()
            .map_err(|_| WebDavError::InvalidResponse)?;
        match event {
            Event::Start(element) => {
                for attribute in element.attributes() {
                    let attribute = attribute.map_err(|_| WebDavError::InvalidResponse)?;
                    let value = attribute
                        .normalized_value(XmlVersion::Implicit1_0)
                        .map_err(|_| WebDavError::InvalidResponse)?;
                    if !value.chars().all(legal_xml_character) {
                        return Err(WebDavError::InvalidResponse);
                    }
                }
                if stack.len() >= MAX_XML_DEPTH {
                    return Err(WebDavError::InvalidResponse);
                }
                let tag = dav_tag(namespace, element.local_name().as_ref().as_bytes())?;
                if stack.is_empty() {
                    if root_seen || tag != Tag::Multistatus {
                        return Err(WebDavError::InvalidResponse);
                    }
                    root_seen = true;
                }
                stack.push(tag);
                match stack.as_slice() {
                    [Tag::Multistatus, Tag::Response] => item = DavResponse::default(),
                    [Tag::Multistatus, Tag::Response, Tag::Href] => {
                        if item.href_seen {
                            return Err(WebDavError::InvalidResponse);
                        }
                        item.href_seen = true;
                    }
                    [Tag::Multistatus, Tag::Response, Tag::Propstat] => props = Props::default(),
                    [
                        Tag::Multistatus,
                        Tag::Response,
                        Tag::Propstat,
                        Tag::Prop,
                        Tag::ResourceType,
                    ] => props.resource_type = true,
                    [
                        Tag::Multistatus,
                        Tag::Response,
                        Tag::Propstat,
                        Tag::Prop,
                        Tag::ResourceType,
                        Tag::Collection,
                    ] => props.collection = true,
                    [
                        Tag::Multistatus,
                        Tag::Response,
                        Tag::Propstat,
                        Tag::Prop,
                        Tag::Etag,
                    ] => {
                        if props.etag.is_some() {
                            return Err(WebDavError::InvalidResponse);
                        }
                        props.etag = Some(String::new());
                    }
                    _ => (),
                }
            }
            Event::End(_) => {
                match stack.as_slice() {
                    [Tag::Multistatus, Tag::Response, Tag::Propstat] => {
                        if success_status(&props.status)? {
                            item.resource_type |= props.resource_type;
                            item.collection |= props.collection;
                            if let Some(etag) = props.etag.take() {
                                if item.etag.as_ref().is_some_and(|previous| previous != &etag) {
                                    return Err(WebDavError::InvalidResponse);
                                }
                                item.etag = Some(etag);
                            }
                        }
                    }
                    [Tag::Multistatus, Tag::Response] => {
                        append_entry(connection, &folder, std::mem::take(&mut item), &mut entries)?
                    }
                    [Tag::Multistatus] => root_closed = true,
                    _ => (),
                }
                if stack.pop().is_none() {
                    return Err(WebDavError::InvalidResponse);
                }
            }
            Event::Text(text) => {
                append_xml_text(&stack, &text.xml10_content(), &mut item, &mut props)?
            }
            Event::CData(text) => {
                append_xml_text(&stack, &text.xml10_content(), &mut item, &mut props)?
            }
            Event::GeneralRef(reference) => {
                let text = if reference.is_char_ref() {
                    let character = reference
                        .resolve_char_ref()
                        .map_err(|_| WebDavError::InvalidResponse)?
                        .ok_or(WebDavError::InvalidResponse)?;
                    if !legal_xml_character(character) {
                        return Err(WebDavError::InvalidResponse);
                    }
                    character.to_string()
                } else {
                    match reference.as_ref() {
                        "amp" => "&",
                        "lt" => "<",
                        "gt" => ">",
                        "quot" => "\"",
                        "apos" => "'",
                        _ => return Err(WebDavError::InvalidResponse),
                    }
                    .to_owned()
                };
                append_xml_text(&stack, &text, &mut item, &mut props)?;
            }
            Event::DocType(_) => return Err(WebDavError::InvalidResponse),
            Event::Eof => break,
            Event::Decl(_) if root_seen => return Err(WebDavError::InvalidResponse),
            _ => (),
        }
    }
    if !root_seen || !root_closed || !stack.is_empty() {
        return Err(WebDavError::InvalidResponse);
    }
    let mut entries: Vec<_> = entries.into_values().collect();
    entries.sort_by(|left, right| {
        let left_folder = left.kind == RemoteEntryKind::Folder;
        let right_folder = right.kind == RemoteEntryKind::Folder;
        right_folder
            .cmp(&left_folder)
            .then_with(|| left.display_name.cmp(&right.display_name))
            .then_with(|| left.path.cmp(&right.path))
    });
    Ok(RemoteBrowse {
        connection_id: connection.connection_id.clone(),
        folder_path: folder,
        entries,
    })
}

pub fn build_get_request(
    connection: &ConnectionRecord,
    secret: &WebDavSecret,
    remote_path: &str,
) -> Result<HttpRequest, WebDavError> {
    request(
        connection,
        secret,
        remote_path,
        HttpMethod::Get,
        Zeroizing::new(Vec::new()),
        crate::kdbx::MAX_DATABASE_BYTES,
        false,
    )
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
    let path = normalize_path(connection, remote_path)?;
    let origin = base_url(connection)?.origin().ascii_serialization();
    Ok(SourceRead {
        file: FileRead {
            bytes: response.body,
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
mod tests {
    use keelune_platform::HttpMethod;

    use crate::connections::ConnectionKind;
    use crate::remote::{RemoteEntryKind, normalize_webdav_base_url};

    use super::*;

    fn connection() -> ConnectionRecord {
        ConnectionRecord {
            connection_id: "synthetic-webdav".into(),
            kind: ConnectionKind::WebDav,
            display_name: "Synthetic WebDAV".into(),
            webdav_base_url: Some("https://synthetic.example/dav/".into()),
            dropbox_account_id: None,
            keychain_account: "remote-connection-v1:synthetic-webdav".into(),
        }
    }

    fn secret() -> WebDavSecret {
        WebDavSecret {
            username: "synthetic-user".into(),
            password: Zeroizing::new("synthetic-password".into()),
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

    fn response_with_headers(status: u16, body: &[u8], headers: &[(&str, &str)]) -> HttpResponse {
        let mut result = response(status, body);
        result.headers = headers
            .iter()
            .map(|(name, value)| HttpHeader {
                name: (*name).into(),
                value: Zeroizing::new((*value).into()),
            })
            .collect();
        result
    }

    #[test]
    fn create_vault_path_stays_below_the_connection_directory() {
        let (path, file_name) = join_vault_path(&connection(), "/dav/team/", "  Synthetic  ")
            .expect("safe vault name must join the selected directory");
        assert!(
            path == "/dav/team/Synthetic.kdbx" && file_name == "Synthetic.kdbx",
            "new vault path must preserve its directory and add one database suffix"
        );
    }

    #[test]
    fn create_vault_path_rejects_unsafe_names_and_preserves_one_suffix() {
        for name in [
            "",
            "  ",
            ".",
            "..",
            "vault..old",
            "a/b",
            "a\\b",
            "a\nb",
            "%2e%2e",
            "a%20b",
        ] {
            assert!(
                matches!(
                    join_vault_path(&connection(), "/dav/", name),
                    Err(WebDavError::InvalidPath)
                ),
                "unsafe new vault name must fail before any request"
            );
        }
        for name in ["a".repeat(251), "界".repeat(84)] {
            assert!(
                matches!(
                    join_vault_path(&connection(), "/dav/", &name),
                    Err(WebDavError::InvalidPath)
                ),
                "the completed database filename must fit its byte limit"
            );
        }
        let (path, file_name) =
            join_vault_path(&connection(), "team", "  Synthetic.KDBX ").unwrap();
        assert!(
            path == "/dav/team/Synthetic.KDBX" && file_name == "Synthetic.KDBX",
            "an existing database suffix must not be repeated or changed"
        );
        let (path, file_name) = join_vault_path(&connection(), "/dav/", "保险库").unwrap();
        assert!(
            path == "/dav/%E4%BF%9D%E9%99%A9%E5%BA%93.kdbx" && file_name == "保险库.kdbx",
            "Unicode names must keep their display name and canonical path"
        );
        assert!(
            matches!(
                join_vault_path(&connection(), "/elsewhere/", "Synthetic"),
                Err(WebDavError::InvalidPath)
            ),
            "selected directory must remain under the configured base"
        );
    }

    // This seam ensures a remote content version never becomes file identity,
    // and that only an exact strong validator grants write capability.
    #[test]
    fn bounded_download_preserves_identity_and_strong_versions_without_weak_upgrade() {
        let connection = connection();
        let request = build_get_request(&connection, &secret(), "synthetic.kdbx").unwrap();
        assert!(
            request.method == HttpMethod::Get
                && !request.mutating
                && request.url.as_str() == "https://synthetic.example/dav/synthetic.kdbx"
                && header(&request, "Accept-Encoding") == Some("identity")
                && header(&request, "Authorization")
                    == Some("Basic c3ludGhldGljLXVzZXI6c3ludGhldGljLXBhc3N3b3Jk"),
            "download must stay scoped and use zeroizing Basic authorization"
        );
        assert!(
            request.max_response_bytes == 32 * 1024 * 1024
                && request.connect_timeout_ms == 10_000
                && request.total_timeout_ms == 30_000,
            "download must carry the database and whole-request time budgets"
        );
        let read = parse_get_response(
            &connection,
            "synthetic.kdbx",
            response_with_headers(200, &[1, 2, 3], &[("ETag", "\"synthetic-old\"")]),
        )
        .unwrap();
        assert!(
            read.file.bytes.as_slice() == [1, 2, 3]
                && read.file.writable == Some(true)
                && read.remote_version == Some(RemoteVersion("\"synthetic-old\"".into()))
                && read.mode == super::super::SourceMode::Online,
            "exact strong ETag must authorize online writes without altering ciphertext"
        );
        let identity = read.file.identity.unwrap();
        assert!(
            identity.scope == "webdav:synthetic-webdav:https://synthetic.example"
                && identity.value == "/dav/synthetic.kdbx",
            "identity must contain connection, normalized origin and path, never ETag"
        );
        let changed = parse_get_response(
            &connection,
            "/dav/synthetic.kdbx",
            response_with_headers(200, &[4, 5, 6], &[("etag", "\"synthetic-new\"")]),
        )
        .unwrap();
        assert!(
            changed.file.identity == Some(identity.clone()),
            "a content revision must not change file object identity"
        );
        for etag in [
            None,
            Some("W/\"synthetic-weak\""),
            Some("\"\""),
            Some("*"),
            Some("synthetic-unquoted"),
            Some(" \"synthetic-whitespace\" "),
            Some("\"synthetic\"comma\""),
            Some("\"synthetic\ncontrol\""),
        ] {
            let headers: Vec<_> = etag.map(|value| ("ETag", value)).into_iter().collect();
            let read = parse_get_response(
                &connection,
                "synthetic.kdbx",
                response_with_headers(200, &[1], &headers),
            )
            .unwrap();
            assert!(
                read.file.writable == Some(false)
                    && read.remote_version.is_none()
                    && read.file.identity == Some(identity.clone()),
                "weak, absent or invalid ETag must never be upgraded to writable"
            );
        }
        for encoding in ["gzip", "br", "identity, gzip"] {
            assert!(
                parse_get_response(
                    &connection,
                    "synthetic.kdbx",
                    response_with_headers(200, &[1], &[("Content-Encoding", encoding)])
                ) == Err(WebDavError::Unsupported),
                "encoded representations must not acquire a misleading ETag"
            );
        }
        assert!(
            parse_get_response(
                &connection,
                "synthetic.kdbx",
                response_with_headers(200, &[1], &[("ETag", "\"a\""), ("etag", "\"b\"")])
            ) == Err(WebDavError::InvalidResponse),
            "duplicate validators must not select an arbitrary version"
        );
        assert!(
            parse_get_response(
                &connection,
                "synthetic.kdbx",
                response_with_headers(200, &[1], &[("Content-Length", "33554433")])
            ) == Err(WebDavError::TooLarge),
            "declared length must obey the database budget"
        );
        let oversized = vec![0; 32 * 1024 * 1024 + 1];
        assert!(
            parse_get_response(&connection, "synthetic.kdbx", response(200, &oversized))
                == Err(WebDavError::TooLarge),
            "unknown-length bodies must obey the database budget"
        );
        for (status, expected) in [
            (401, WebDavError::AuthExpired),
            (403, WebDavError::AuthExpired),
            (404, WebDavError::NotFound),
            (503, WebDavError::NetworkUnavailable),
            (206, WebDavError::InvalidResponse),
            (302, WebDavError::InvalidResponse),
        ] {
            assert!(
                parse_get_response(&connection, "synthetic.kdbx", response(status, &[]))
                    == Err(expected),
                "download status must remain typed without inspecting error text"
            );
        }
        for path in [
            "../synthetic.kdbx",
            "https://other.example/dav/synthetic.kdbx",
            "/outside/synthetic.kdbx",
        ] {
            assert!(
                build_get_request(&connection, &secret(), path).is_err(),
                "downloads must not send credentials outside their configured directory"
            );
        }
        assert!(
            format!("{changed:?}") == "SourceRead { .. }",
            "read Debug must redact bytes and ETag"
        );
    }

    // This seam protects remote files from unconditional overwrite and keeps
    // protocol receipts separate from authenticated save completion.
    #[test]
    fn conditional_put_keeps_exact_validator_and_classifies_unconfirmed_receipts() {
        let connection = connection();
        let version = RemoteVersion("\"synthetic-etag\\opaque\"".into());
        let request = build_put_request(
            &connection,
            &secret(),
            "synthetic.kdbx",
            PutCondition::Update(&version),
            Zeroizing::new(vec![1, 2, 3]),
        )
        .unwrap();
        assert!(
            request.method == HttpMethod::Put
                && request.mutating
                && request.url.as_str() == "https://synthetic.example/dav/synthetic.kdbx"
                && request.body.as_slice() == [1, 2, 3]
                && header(&request, "If-Match") == Some("\"synthetic-etag\\opaque\"")
                && header(&request, "If-None-Match").is_none()
                && header(&request, "Content-Type") == Some("application/octet-stream")
                && header(&request, "Accept-Encoding") == Some("identity"),
            "update must preserve the exact quoted validator and candidate ciphertext"
        );
        assert!(
            request.connect_timeout_ms == 10_000
                && request.total_timeout_ms == 120_000
                && request.max_response_bytes == 4 * 1024 * 1024,
            "write receipt must carry bounded metadata and a whole-request write budget"
        );
        let create = build_put_request(
            &connection,
            &secret(),
            "new.kdbx",
            PutCondition::Create,
            Zeroizing::new(vec![4, 5]),
        )
        .unwrap();
        assert!(
            create.mutating
                && header(&create, "If-None-Match") == Some("*")
                && header(&create, "If-Match").is_none(),
            "creation must use non-overwrite precondition without a version validator"
        );
        for invalid in [
            "W/\"synthetic\"",
            "*",
            "\"\"",
            "synthetic",
            " \"synthetic\" ",
            "\"synthetic\ncontrol\"",
        ] {
            assert!(
                build_put_request(
                    &connection,
                    &secret(),
                    "synthetic.kdbx",
                    PutCondition::Update(&RemoteVersion(invalid.into())),
                    Zeroizing::new(vec![1])
                )
                .is_err(),
                "invalid versions must not become an unconditional or wildcard update"
            );
        }
        for path in [
            "../outside.kdbx",
            "/outside/synthetic.kdbx",
            "https://other.example/dav/new.kdbx",
            "/dav/new.kdbx?synthetic",
            "/dav/%2e%2e/new.kdbx",
        ] {
            for condition in [PutCondition::Create, PutCondition::Update(&version)] {
                assert!(
                    build_put_request(
                        &connection,
                        &secret(),
                        path,
                        condition,
                        Zeroizing::new(vec![1])
                    )
                    .is_err(),
                    "both creation and update must enforce credential and path scope"
                );
            }
        }
        assert!(
            build_put_request(
                &connection,
                &secret(),
                "synthetic.kdbx",
                PutCondition::Update(&version),
                Zeroizing::new(vec![0; 32 * 1024 * 1024 + 1])
            ) == Err(WebDavError::TooLarge),
            "candidate ciphertext must obey the database budget before a write can be emitted"
        );
        for status in [200, 201, 204] {
            assert!(
                classify_put_response(&response(status, &[])) == Ok(()),
                "PUT success is only a receipt; Core still owns authenticated readback"
            );
        }
        for (status, expected) in [
            (412, WebDavError::Conflict),
            (401, WebDavError::AuthExpired),
            (403, WebDavError::AuthExpired),
            (500, WebDavError::OutcomeUncertain),
            (503, WebDavError::OutcomeUncertain),
            (404, WebDavError::NotFound),
            (409, WebDavError::InvalidResponse),
            (302, WebDavError::InvalidResponse),
            (428, WebDavError::Unsupported),
        ] {
            assert!(
                classify_put_response(&response(status, &[])) == Err(expected),
                "precondition conflict, authorization and unconfirmed write must remain separate"
            );
        }
        assert!(
            !format!("{request:?}").contains("synthetic")
                && format!("{:?}", PutCondition::Update(&version)) == "PutCondition { .. }",
            "write Debug must redact validators, paths and candidate bytes"
        );
    }

    // This directory seam accepts XML's bounded built-in character syntax,
    // but never expands a document-defined or external entity.
    #[test]
    fn directory_xml_accepts_safe_character_syntax_without_expanding_custom_entities() {
        let connection = connection();
        let xml = br#"<multistatus xmlns="DAV:" safe="&amp;&lt;&gt;&quot;&apos;&#65;&#x1F600;">
 <response><href>/dav/a&amp;b.kdbx</href><propstat><prop><resourcetype/><getetag>&quot;synthetic&amp;&lt;&gt;&apos;&quot;</getetag></prop><status>HTTP/1.1 200 OK</status></propstat></response>
 <response><href>/dav/&#x4E2D;.kdbx</href><propstat><prop safe="&#65;"><resourcetype/></prop><status>HTTP/1.1 200 OK</status></propstat></response>
 <response><href><![CDATA[/dav/cdata&name.kdbx]]></href><propstat><prop><resourcetype/><getetag><![CDATA["synthetic-cdata"]]></getetag></prop><status>HTTP/1.1 200 OK</status></propstat></response>
</multistatus>"#;
        let browse = parse_propfind_response(&connection, "/", response(207, xml)).unwrap();
        assert!(
            browse.entries.len() == 3
                && browse
                    .entries
                    .iter()
                    .any(|entry| entry.path == "/dav/a&b.kdbx"
                        && entry.display_name == "a&b.kdbx"
                        && entry.remote_version == Some(RemoteVersion("\"synthetic&<>'\"".into())))
                && browse
                    .entries
                    .iter()
                    .any(|entry| entry.path == "/dav/%E4%B8%AD.kdbx"
                        && entry.display_name == "中.kdbx")
                && browse
                    .entries
                    .iter()
                    .any(|entry| entry.path == "/dav/cdata&name.kdbx"
                        && entry.remote_version
                            == Some(RemoteVersion("\"synthetic-cdata\"".into()))),
            "predefined, Unicode numeric and bounded CDATA text must preserve safe DAV properties"
        );
        for xml in [
            br#"<multistatus xmlns="DA&#86;:"><response><href>/dav/numeric.kdbx</href><propstat><prop><resourcetype/></prop><status>HTTP/1.1 200 OK</status></propstat></response></multistatus>"#.as_slice(),
            br#"<d:multistatus xmlns:d="D&#65;V:"><d:response><d:href>/dav/numeric.kdbx</d:href><d:propstat><d:prop><d:resourcetype/></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>"#.as_slice(),
        ] {
            let browse = parse_propfind_response(&connection, "/", response(207, xml)).unwrap();
            assert!(browse.entries.len() == 1 && browse.entries[0].path == "/dav/numeric.kdbx",
                "numeric character syntax in default and prefixed DAV namespaces must preserve the namespace URI");
        }
        for reference in [
            "&custom;",
            "&external;",
            "&#0;",
            "&#x1;",
            "&#xD800;",
            "&#x110000;",
            "&#xFFFE;",
            "&#xFFFF;",
            "&#notdecimal;",
        ] {
            let attribute_xml = format!("<multistatus xmlns='DAV:' ignored='{reference}'/>");
            assert!(
                parse_propfind_response(&connection, "/", response(207, attribute_xml.as_bytes()))
                    == Err(WebDavError::InvalidResponse),
                "ignored XML attributes must not hide custom entities or illegal Unicode references"
            );
            let text_xml =
                format!("<multistatus xmlns='DAV:'><ignored>{reference}</ignored></multistatus>");
            assert!(
                parse_propfind_response(&connection, "/", response(207, text_xml.as_bytes()))
                    == Err(WebDavError::InvalidResponse),
                "ignored XML text must not hide custom entities or illegal Unicode references"
            );
        }
        let mut invalid_utf8 = b"<multistatus xmlns='DAV:'><![CDATA[".to_vec();
        invalid_utf8.push(0xff);
        invalid_utf8.extend_from_slice(b"]]></multistatus>");
        assert!(
            parse_propfind_response(&connection, "/", response(207, &invalid_utf8))
                == Err(WebDavError::InvalidResponse),
            "CDATA must be valid UTF-8 before it becomes metadata"
        );
    }

    // This seam prevents an untrusted listing from widening credential scope,
    // exhausting parser resources, or offering arbitrary files as vaults.
    #[test]
    fn scoped_directory_browse_is_bounded_and_never_widens_credentials() {
        let connection = connection();
        let request = build_propfind_request(&connection, &secret(), "/").unwrap();
        assert!(
            request.method == HttpMethod::Propfind && !request.mutating,
            "browse must issue one non-mutating PROPFIND"
        );
        assert!(
            request.url.as_str() == "https://synthetic.example/dav/"
                && header(&request, "Depth") == Some("1")
                && header(&request, "Accept-Encoding") == Some("identity")
                && header(&request, "Content-Type") == Some("application/xml; charset=utf-8"),
            "browse request must remain at the configured directory with Depth 1"
        );
        assert!(
            request.max_response_bytes == 4 * 1024 * 1024
                && request.connect_timeout_ms == 10_000
                && request.total_timeout_ms == 30_000,
            "browse must carry the metadata and total time budgets"
        );
        assert!(
            String::from_utf8_lossy(&request.body).contains("DAV:")
                && String::from_utf8_lossy(&request.body).contains("resourcetype"),
            "PROPFIND must request DAV resource properties"
        );
        assert!(
            !format!("{request:?}").contains("synthetic"),
            "request Debug must redact URLs and credentials"
        );

        for byte in (0_u8..=31).chain(std::iter::once(127)) {
            let mut unsafe_secret = secret();
            unsafe_secret.password =
                Zeroizing::new(format!("synthetic{}password", char::from(byte)));
            assert!(
                build_propfind_request(&connection, &unsafe_secret, "/").is_err(),
                "Basic passwords must reject ASCII control characters before credentials become a request"
            );
            let mut unsafe_secret = secret();
            unsafe_secret.username = format!("synthetic{}user", char::from(byte));
            assert!(
                build_propfind_request(&connection, &unsafe_secret, "/").is_err(),
                "Basic usernames must reject ASCII control characters before credentials become a request"
            );
        }
        for password in ["", "synthetic:password"] {
            let mut valid_secret = secret();
            valid_secret.password = Zeroizing::new(password.into());
            assert!(
                build_propfind_request(&connection, &valid_secret, "/").is_ok(),
                "Basic passwords may be empty or contain a colon"
            );
        }

        let listing = br#"<?xml version="1.0"?>
<d:multistatus xmlns:d="DAV:" xmlns:x="urn:not-dav">
 <d:response><d:href>/dav/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
 <d:response><d:href>/dav/z.KDBX</d:href><d:propstat><d:prop><d:resourcetype/><d:getetag>"synthetic-z"</d:getetag></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
 <d:response><d:href>https://synthetic.example/dav/a%20folder/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
 <d:response><d:href>/dav/a.kdbx</d:href><d:propstat><d:prop><d:resourcetype/></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat><d:propstat><d:prop><d:getetag>"not-authoritative"</d:getetag></d:prop><d:status>HTTP/1.1 404 Missing</d:status></d:propstat></d:response>
 <d:response><d:href>/dav/notes.txt</d:href><d:propstat><d:prop><d:resourcetype/></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
 <d:response><d:href>/dav/denied.kdbx</d:href><d:propstat><d:prop><d:resourcetype/></d:prop><d:status>HTTP/1.1 403 Denied</d:status></d:propstat></d:response>
 <x:response><x:href>/dav/fake.kdbx</x:href><x:propstat><x:prop><x:resourcetype/></x:prop><x:status>HTTP/1.1 200 OK</x:status></x:propstat></x:response>
</d:multistatus>"#;
        let browse = parse_propfind_response(&connection, "/", response(207, listing)).unwrap();
        assert!(
            browse.connection_id == "synthetic-webdav" && browse.folder_path == "/dav/",
            "browse must preserve its connection and canonical folder"
        );
        let entries: Vec<_> = browse
            .entries
            .iter()
            .map(|entry| (entry.path.as_str(), entry.display_name.as_str(), entry.kind))
            .collect();
        assert!(
            entries
                == [
                    ("/dav/a%20folder/", "a folder", RemoteEntryKind::Folder),
                    ("/dav/a.kdbx", "a.kdbx", RemoteEntryKind::Vault),
                    ("/dav/z.KDBX", "z.KDBX", RemoteEntryKind::Vault),
                ],
            "browse must offer only successful DAV folders and vaults in stable order"
        );
        assert!(
            browse.entries[1].remote_version.is_none()
                && browse.entries[2].remote_version
                    == Some(RemoteVersion("\"synthetic-z\"".into())),
            "only a successful propstat can provide a strong version"
        );
        assert!(
            format!("{browse:?}") == "RemoteBrowse { .. }"
                && format!("{:?}", browse.entries[0]) == "RemoteEntry { .. }",
            "browse Debug must redact all remote paths and metadata"
        );

        for path in [
            "../escape.kdbx",
            "/dav/../escape.kdbx",
            "/dav/%2e%2e/escape.kdbx",
            "/dav/%252e%252e/escape.kdbx",
            "/dav/a%2fb.kdbx",
            "/dav/%00bad.kdbx",
            "/dav/%0Abad.kdbx",
            "/dav/a.kdbx?token=x",
            "/dav/a.kdbx#fragment",
            "/davish/a.kdbx",
            "https://other.example/dav/a.kdbx",
            "http://synthetic.example/dav/a.kdbx",
            "//other.example/dav/a.kdbx",
            "https://@synthetic.example/dav/a.kdbx",
            "/dav/a\\b.kdbx",
        ] {
            assert!(
                normalize_path(&connection, path).is_err(),
                "invalid path must not widen scope or normalize away unsafe input"
            );
            let xml = format!(
                "<multistatus xmlns=\"DAV:\"><response><href>{path}</href><propstat><prop><resourcetype/></prop><status>HTTP/1.1 200 OK</status></propstat></response></multistatus>"
            );
            assert!(
                parse_propfind_response(&connection, "/", response(207, xml.as_bytes())).is_err(),
                "untrusted href must fail closed before credentials can be reused"
            );
        }
        for base in [
            "https://synthetic.example/dav/../escape/",
            "https://synthetic.example/dav/%2e%2e/escape/",
            "https://synthetic.example/dav/%252e%252e/escape/",
            "https://synthetic.example/dav/%00bad/",
        ] {
            assert!(
                normalize_webdav_base_url(base).is_err(),
                "configuration must reject traversal before the URL parser erases it"
            );
        }
        for xml in [
            b"<!DOCTYPE x [<!ENTITY y 'synthetic'>]><multistatus xmlns='DAV:'/>".as_slice(),
            b"<multistatus xmlns='DAV:'><response><href>&external;</href></response></multistatus>",
            b"<multistatus xmlns='not-dav'/>",
            b"<multistatus xmlns='DAV:'><response>",
        ] {
            assert!(
                parse_propfind_response(&connection, "/", response(207, xml)).is_err(),
                "DTD, entities, wrong root namespace and malformed XML must be rejected"
            );
        }
        let oversized = vec![b' '; 4 * 1024 * 1024 + 1];
        assert!(
            parse_propfind_response(&connection, "/", response(207, &oversized))
                == Err(WebDavError::TooLarge),
            "metadata must be bounded before XML parsing"
        );
        let deep = format!(
            "<multistatus xmlns='DAV:'>{}{}</multistatus>",
            "<unknown>".repeat(65),
            "</unknown>".repeat(65)
        );
        assert!(
            parse_propfind_response(&connection, "/", response(207, deep.as_bytes())).is_err(),
            "unknown XML elements must not bypass the nesting budget"
        );
    }
}
