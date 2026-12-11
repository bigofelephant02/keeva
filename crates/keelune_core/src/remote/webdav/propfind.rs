//! Bounded WebDAV PROPFIND XML SAX parser.

use std::collections::BTreeMap;

use quick_xml::{
    NsReader, XmlVersion,
    events::{BytesRef, BytesStart, Event},
    name::ResolveResult,
};

use crate::connections::ConnectionRecord;
use crate::http::HttpResponse;
use crate::remote::{RemoteBrowse, RemoteEntry, RemoteEntryKind};

use super::{
    MAX_METADATA_BYTES, MAX_XML_DEPTH, WebDavError, decode_segment, normalize_path,
    response_status, strong_version,
};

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

struct PropfindSaxState<'a> {
    connection: &'a ConnectionRecord,
    folder: String,
    stack: Vec<Tag>,
    root_seen: bool,
    root_closed: bool,
    item: DavResponse,
    props: Props,
    entries: BTreeMap<String, RemoteEntry>,
}

impl<'a> PropfindSaxState<'a> {
    fn new(connection: &'a ConnectionRecord, folder: String) -> Self {
        Self {
            connection,
            folder,
            stack: Vec::new(),
            root_seen: false,
            root_closed: false,
            item: DavResponse::default(),
            props: Props::default(),
            entries: BTreeMap::new(),
        }
    }

    fn step(
        &mut self,
        namespace: ResolveResult<'_>,
        event: Event<'_>,
    ) -> Result<bool, WebDavError> {
        match event {
            Event::Start(element) => self.on_start(namespace, &element)?,
            Event::End(_) => self.on_end()?,
            Event::Text(text) => self.append_text(&text.xml10_content())?,
            Event::CData(text) => self.append_text(&text.xml10_content())?,
            Event::GeneralRef(reference) => self.on_general_ref(&reference)?,
            Event::DocType(_) => return Err(WebDavError::InvalidResponse),
            Event::Decl(_) if self.root_seen => return Err(WebDavError::InvalidResponse),
            Event::Eof => return Ok(false),
            _ => (),
        }
        Ok(true)
    }

    fn on_start(
        &mut self,
        namespace: ResolveResult<'_>,
        element: &BytesStart<'_>,
    ) -> Result<(), WebDavError> {
        check_element_attributes(element)?;
        if self.stack.len() >= MAX_XML_DEPTH {
            return Err(WebDavError::InvalidResponse);
        }
        let tag = dav_tag(namespace, element.local_name().as_ref().as_bytes())?;
        if self.stack.is_empty() {
            if self.root_seen || tag != Tag::Multistatus {
                return Err(WebDavError::InvalidResponse);
            }
            self.root_seen = true;
        }
        self.stack.push(tag);
        self.begin_tag()
    }

    fn begin_tag(&mut self) -> Result<(), WebDavError> {
        match self.stack.as_slice() {
            [Tag::Multistatus, Tag::Response] => self.item = DavResponse::default(),
            [Tag::Multistatus, Tag::Response, Tag::Href] => {
                if self.item.href_seen {
                    return Err(WebDavError::InvalidResponse);
                }
                self.item.href_seen = true;
            }
            [Tag::Multistatus, Tag::Response, Tag::Propstat] => self.props = Props::default(),
            [
                Tag::Multistatus,
                Tag::Response,
                Tag::Propstat,
                Tag::Prop,
                Tag::ResourceType,
            ] => self.props.resource_type = true,
            [
                Tag::Multistatus,
                Tag::Response,
                Tag::Propstat,
                Tag::Prop,
                Tag::ResourceType,
                Tag::Collection,
            ] => self.props.collection = true,
            [
                Tag::Multistatus,
                Tag::Response,
                Tag::Propstat,
                Tag::Prop,
                Tag::Etag,
            ] => {
                if self.props.etag.is_some() {
                    return Err(WebDavError::InvalidResponse);
                }
                self.props.etag = Some(String::new());
            }
            _ => (),
        }
        Ok(())
    }

    fn on_end(&mut self) -> Result<(), WebDavError> {
        match self.stack.as_slice() {
            [Tag::Multistatus, Tag::Response, Tag::Propstat] => {
                if success_status(&self.props.status)? {
                    self.item.resource_type |= self.props.resource_type;
                    self.item.collection |= self.props.collection;
                    if let Some(etag) = self.props.etag.take() {
                        if self
                            .item
                            .etag
                            .as_ref()
                            .is_some_and(|previous| previous != &etag)
                        {
                            return Err(WebDavError::InvalidResponse);
                        }
                        self.item.etag = Some(etag);
                    }
                }
            }
            [Tag::Multistatus, Tag::Response] => append_entry(
                self.connection,
                &self.folder,
                std::mem::take(&mut self.item),
                &mut self.entries,
            )?,
            [Tag::Multistatus] => self.root_closed = true,
            _ => (),
        }
        self.stack.pop().ok_or(WebDavError::InvalidResponse)?;
        Ok(())
    }

    fn on_general_ref(&mut self, reference: &BytesRef<'_>) -> Result<(), WebDavError> {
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
        self.append_text(&text)
    }

    fn append_text(&mut self, text: &str) -> Result<(), WebDavError> {
        if !text.chars().all(legal_xml_character) {
            return Err(WebDavError::InvalidResponse);
        }
        match self.stack.as_slice() {
            [Tag::Multistatus, Tag::Response, Tag::Href] => self.item.href.push_str(text),
            [Tag::Multistatus, Tag::Response, Tag::Status] => self.item.status.push_str(text),
            [Tag::Multistatus, Tag::Response, Tag::Propstat, Tag::Status] => {
                self.props.status.push_str(text)
            }
            [
                Tag::Multistatus,
                Tag::Response,
                Tag::Propstat,
                Tag::Prop,
                Tag::Etag,
            ] => {
                self.props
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

    fn finish(self) -> Result<RemoteBrowse, WebDavError> {
        if !self.root_seen || !self.root_closed || !self.stack.is_empty() {
            return Err(WebDavError::InvalidResponse);
        }
        let mut entries: Vec<_> = self.entries.into_values().collect();
        entries.sort_by(|left, right| {
            let left_folder = left.kind == RemoteEntryKind::Folder;
            let right_folder = right.kind == RemoteEntryKind::Folder;
            right_folder
                .cmp(&left_folder)
                .then_with(|| left.display_name.cmp(&right.display_name))
                .then_with(|| left.path.cmp(&right.path))
        });
        Ok(RemoteBrowse {
            connection_id: self.connection.connection_id.clone(),
            folder_path: self.folder,
            entries,
        })
    }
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
    let mut sax = PropfindSaxState::new(connection, folder);
    loop {
        let (namespace, event) = reader
            .read_resolved_event()
            .map_err(|_| WebDavError::InvalidResponse)?;
        if !sax.step(namespace, event)? {
            break;
        }
    }
    sax.finish()
}

fn check_element_attributes(element: &BytesStart<'_>) -> Result<(), WebDavError> {
    for attribute in element.attributes() {
        let attribute = attribute.map_err(|_| WebDavError::InvalidResponse)?;
        let value = attribute
            .normalized_value(XmlVersion::Implicit1_0)
            .map_err(|_| WebDavError::InvalidResponse)?;
        if !value.chars().all(legal_xml_character) {
            return Err(WebDavError::InvalidResponse);
        }
    }
    Ok(())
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
