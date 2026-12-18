//! Write admission for the pinned KDBX codec's modeled XML.
use super::{CoreError, WriteRestriction};
use base64::{Engine as _, engine::general_purpose::STANDARD};
use quick_xml::{
    XmlVersion,
    events::{BytesRef, attributes::Attribute},
};
use std::collections::HashSet;

#[derive(Clone, Copy, PartialEq, Eq, Hash)]
enum Node {
    Document,
    Meta,
    Root,
    Group,
    Entry,
    History,
    Times,
    Memory,
    Icons,
    Icon,
    Custom,
    Item,
    ItemValue,
    Binaries,
    PoolBinary,
    String,
    Binary,
    StringValue,
    BinaryValue,
    AutoType,
    Association,
    Deleted,
    DeletedObject,
    Leaf,
}

/// Returns `(child_node, unique_bit)` where `None` marks repeatable children
/// and `Some(bit)` assigns a unique bit (0..32) per non-repeatable child tag under `parent`.
fn child(parent: Node, tag: &[u8]) -> Result<(Node, Option<u8>), CoreError> {
    use Node::*;
    let mapped = match (parent, tag) {
        (Document, b"Meta") => (Meta, Some(0)),
        (Document, b"Root") => (Root, Some(1)),
        (Meta, b"MemoryProtection") => (Memory, Some(0)),
        (Meta, b"CustomIcons") => (Icons, Some(1)),
        (Meta, b"Binaries") => (Binaries, Some(2)),
        (Meta, b"CustomData") => (Custom, Some(3)),
        (Meta, b"Generator") => (Leaf, Some(4)),
        (Meta, b"DatabaseName") => (Leaf, Some(5)),
        (Meta, b"DatabaseNameChanged") => (Leaf, Some(6)),
        (Meta, b"DatabaseDescription") => (Leaf, Some(7)),
        (Meta, b"DatabaseDescriptionChanged") => (Leaf, Some(8)),
        (Meta, b"DefaultUserName") => (Leaf, Some(9)),
        (Meta, b"DefaultUserNameChanged") => (Leaf, Some(10)),
        (Meta, b"MaintenanceHistoryDays") => (Leaf, Some(11)),
        (Meta, b"Color") => (Leaf, Some(12)),
        (Meta, b"MasterKeyChanged") => (Leaf, Some(13)),
        (Meta, b"MasterKeyChangeRec") => (Leaf, Some(14)),
        (Meta, b"MasterKeyChangeForce") => (Leaf, Some(15)),
        (Meta, b"MasterKeyChangeForceOnce") => (Leaf, Some(16)),
        (Meta, b"RecycleBinEnabled") => (Leaf, Some(17)),
        (Meta, b"RecycleBinUUID") => (Leaf, Some(18)),
        (Meta, b"RecycleBinChanged") => (Leaf, Some(19)),
        (Meta, b"EntryTemplatesGroup") => (Leaf, Some(20)),
        (Meta, b"EntryTemplatesGroupChanged") => (Leaf, Some(21)),
        (Meta, b"HistoryMaxItems") => (Leaf, Some(22)),
        (Meta, b"HistoryMaxSize") => (Leaf, Some(23)),
        (Meta, b"LastSelectedGroup") => (Leaf, Some(24)),
        (Meta, b"LastTopVisibleGroup") => (Leaf, Some(25)),
        (Meta, b"SettingsChanged") => (Leaf, Some(26)),
        (Root, b"Group") => (Group, Some(0)),
        (Root, b"DeletedObjects") => (Deleted, Some(1)),
        (Group, b"Group") => (Group, None),
        (Group | History, b"Entry") => (Entry, None),
        (Group | Entry, b"CustomData") => (Custom, Some(0)),
        (Group | Entry, b"Times") => (Times, Some(1)),
        (Group | Entry, b"UUID") => (Leaf, Some(2)),
        (Group | Entry, b"IconID") => (Leaf, Some(3)),
        (Group | Entry, b"CustomIconUUID") => (Leaf, Some(4)),
        (Group | Entry, b"Tags") => (Leaf, Some(5)),
        (Group | Entry, b"PreviousParentGroup") => (Leaf, Some(6)),
        (Group, b"Name") => (Leaf, Some(7)),
        (Group, b"Notes") => (Leaf, Some(8)),
        (Group, b"IsExpanded") => (Leaf, Some(9)),
        (Group, b"DefaultAutoTypeSequence") => (Leaf, Some(10)),
        (Group, b"EnableAutoType") => (Leaf, Some(11)),
        (Group, b"EnableSearching") => (Leaf, Some(12)),
        (Group, b"LastTopVisibleEntry") => (Leaf, Some(13)),
        (Entry, b"String") => (String, None),
        (Entry, b"Binary") => (Binary, None),
        (Entry, b"AutoType") => (AutoType, Some(7)),
        (Entry, b"History") => (History, Some(8)),
        (Entry, b"ForegroundColor") => (Leaf, Some(9)),
        (Entry, b"BackgroundColor") => (Leaf, Some(10)),
        (Entry, b"OverrideURL") => (Leaf, Some(11)),
        (Entry, b"QualityCheck") => (Leaf, Some(12)),
        (Times, b"CreationTime") => (Leaf, Some(0)),
        (Times, b"LastModificationTime") => (Leaf, Some(1)),
        (Times, b"LastAccessTime") => (Leaf, Some(2)),
        (Times, b"ExpiryTime") => (Leaf, Some(3)),
        (Times, b"Expires") => (Leaf, Some(4)),
        (Times, b"UsageCount") => (Leaf, Some(5)),
        (Times, b"LocationChanged") => (Leaf, Some(6)),
        (Memory, b"ProtectTitle") => (Leaf, Some(0)),
        (Memory, b"ProtectUserName") => (Leaf, Some(1)),
        (Memory, b"ProtectPassword") => (Leaf, Some(2)),
        (Memory, b"ProtectURL") => (Leaf, Some(3)),
        (Memory, b"ProtectNotes") => (Leaf, Some(4)),
        (Icons, b"Icon") => (Icon, None),
        (Icon, b"UUID") => (Leaf, Some(0)),
        (Icon, b"Data") => (Leaf, Some(1)),
        (Icon, b"Name") => (Leaf, Some(2)),
        (Icon, b"LastModificationTime") => (Leaf, Some(3)),
        (Custom, b"Item") => (Item, None),
        (Item, b"Key") => (Leaf, Some(0)),
        (Item, b"LastModificationTime") => (Leaf, Some(1)),
        (Item, b"Value") => (ItemValue, Some(2)),
        (Binaries, b"Binary") => (PoolBinary, None),
        (String | Binary, b"Key") => (Leaf, Some(0)),
        (String, b"Value") => (StringValue, Some(1)),
        (Binary, b"Value") => (BinaryValue, Some(1)),
        (AutoType, b"Enabled") => (Leaf, Some(0)),
        (AutoType, b"DataTransferObfuscation") => (Leaf, Some(1)),
        (AutoType, b"DefaultSequence") => (Leaf, Some(2)),
        (AutoType, b"Association") => (Association, None),
        (Association, b"Window") => (Leaf, Some(0)),
        (Association, b"KeystrokeSequence") => (Leaf, Some(1)),
        (Deleted, b"DeletedObject") => (DeletedObject, None),
        (DeletedObject, b"UUID") => (Leaf, Some(0)),
        (DeletedObject, b"DeletionTime") => (Leaf, Some(1)),
        _ => return Err(CoreError::UnsupportedFormat),
    };
    Ok(mapped)
}

const UNMODELED: WriteRestriction = WriteRestriction::UnmodeledData;
const KEYS: WriteRestriction = WriteRestriction::AmbiguousKeys;
const REFERENCES: WriteRestriction = WriteRestriction::UnresolvedReferences;

type Id = [u8; 16];

#[derive(Clone, Copy)]
enum Capture {
    None,
    Key,
    RequiredId,
    OptionalId { empty_allowed: bool },
    GroupReference,
    IconReference,
}

struct Frame {
    node: Node,
    children: u32,
    capture: Capture,
    text: String,
    key: Option<String>,
    has_value: bool,
    keys: HashSet<(Node, String)>,
    id: Option<Id>,
    history_id: Option<Id>,
    historical: bool,
    has_ref: bool,
}

impl Frame {
    fn new(node: Node, capture: Capture, historical: bool) -> Self {
        Self {
            node,
            children: 0,
            capture,
            text: String::new(),
            key: None,
            has_value: false,
            keys: HashSet::new(),
            id: None,
            history_id: None,
            historical,
            has_ref: false,
        }
    }
}

#[derive(Default)]
struct Index {
    live: HashSet<Id>,
    groups: HashSet<Id>,
    icons: HashSet<Id>,
    deleted: HashSet<Id>,
    group_refs: HashSet<Id>,
    icon_refs: HashSet<Id>,
}

pub(in crate::kdbx) struct Audit {
    stack: Vec<Frame>,
    index: Index,
    binary_count: usize,
    restriction: Option<WriteRestriction>,
}

impl Audit {
    pub(in crate::kdbx) fn new(binary_count: usize) -> Self {
        Self {
            stack: Vec::new(),
            index: Index::default(),
            binary_count,
            restriction: None,
        }
    }

    pub(in crate::kdbx) fn restriction(&mut self, issue: WriteRestriction) {
        // Schema errors take precedence over ambiguity, which takes precedence
        // over reference errors. Bounds are enforced independently by the scanner.
        if self.restriction.is_none()
            || issue == UNMODELED
            || (self.restriction == Some(REFERENCES) && issue == KEYS)
        {
            self.restriction = Some(issue);
        }
    }

    pub(in crate::kdbx) fn start(&mut self, tag: &[u8]) {
        if self.restriction == Some(UNMODELED) {
            return;
        }
        let (node, historical) = if let Some(parent) = self.stack.last_mut() {
            let Ok((node, unique_bit)) = child(parent.node, tag) else {
                self.restriction(UNMODELED);
                return;
            };
            if let Some(bit) = unique_bit {
                let mask = 1u32 << bit;
                if parent.children & mask != 0 {
                    self.restriction(UNMODELED);
                    return;
                }
                parent.children |= mask;
            }
            (node, parent.historical || parent.node == Node::History)
        } else if tag == b"KeePassFile" {
            (Node::Document, false)
        } else {
            self.restriction(UNMODELED);
            return;
        };
        let capture = match tag {
            b"Key" => Capture::Key,
            b"UUID" => Capture::RequiredId,
            b"CustomIconUUID" => Capture::IconReference,
            b"RecycleBinUUID" | b"EntryTemplatesGroup" => Capture::GroupReference,
            // These fields are preserved even if the corresponding object is absent.
            b"PreviousParentGroup" => Capture::OptionalId {
                empty_allowed: false,
            },
            b"LastSelectedGroup" | b"LastTopVisibleGroup" | b"LastTopVisibleEntry" => {
                Capture::OptionalId {
                    empty_allowed: true,
                }
            }
            _ => Capture::None,
        };
        self.stack.push(Frame::new(node, capture, historical));
        if (node == Node::History && historical) || node == Node::PoolBinary {
            self.restriction(REFERENCES);
        }
    }

    pub(in crate::kdbx) fn attribute(&mut self, attribute: &Attribute<'_>) {
        if self.restriction == Some(UNMODELED) {
            return;
        }
        let Some(frame) = self.stack.last_mut() else {
            return;
        };
        match (frame.node, attribute.key.as_ref().as_bytes()) {
            (Node::StringValue, b"Protected")
            | (Node::PoolBinary, b"ID" | b"Compressed" | b"Protected") => {}
            (Node::BinaryValue, b"Ref") => {
                frame.has_ref = attribute
                    .normalized_value(XmlVersion::Implicit1_0)
                    .ok()
                    .and_then(|value| value.parse::<usize>().ok())
                    .is_some_and(|value| value < self.binary_count);
            }
            _ => self.restriction(UNMODELED),
        }
    }

    pub(in crate::kdbx) fn text(&mut self, text: &str) {
        if self.restriction == Some(UNMODELED) {
            return;
        }
        let Some(frame) = self.stack.last_mut() else {
            return;
        };
        if !frame.node.scalar() && !text.bytes().all(|b| b.is_ascii_whitespace()) {
            self.restriction(UNMODELED);
        } else if frame.node == Node::BinaryValue && !text.bytes().all(|b| b.is_ascii_whitespace())
        {
            self.restriction(REFERENCES);
        } else if !matches!(frame.capture, Capture::None) {
            if matches!(frame.capture, Capture::Key) && text.contains('\r') {
                frame
                    .text
                    .push_str(&text.replace("\r\n", "\n").replace('\r', "\n"));
            } else {
                frame.text.push_str(text);
            }
        }
    }

    pub(in crate::kdbx) fn reference(&mut self, reference: &BytesRef<'_>) {
        if self.restriction == Some(UNMODELED) {
            return;
        }
        let Some(frame) = self.stack.last_mut() else {
            self.restriction(UNMODELED);
            return;
        };
        if !frame.node.scalar() {
            self.restriction(UNMODELED);
        } else if frame.node == Node::BinaryValue {
            self.restriction(REFERENCES);
        } else if !matches!(frame.capture, Capture::None) {
            let decoded = match reference.resolve_char_ref() {
                Ok(Some(ch)) => Some(ch),
                Ok(None) => match reference.as_ref() {
                    "amp" => Some('&'),
                    "lt" => Some('<'),
                    "gt" => Some('>'),
                    "apos" => Some('\''),
                    "quot" => Some('"'),
                    _ => None,
                },
                Err(_) => None,
            };
            if let Some(ch) = decoded {
                frame.text.push(ch);
            } else if matches!(frame.capture, Capture::Key) {
                self.restriction(KEYS);
            } else {
                self.restriction(REFERENCES);
            }
        }
    }

    pub(in crate::kdbx) fn end(&mut self) {
        if self.restriction == Some(UNMODELED) {
            return;
        }
        let Some(frame) = self.stack.pop() else {
            return;
        };
        if let Err(issue) = self.finish_frame(frame) {
            self.restriction(issue);
        }
    }

    fn finish_frame(&mut self, frame: Frame) -> Result<(), WriteRestriction> {
        let Some(parent) = self.stack.last_mut() else {
            return Ok(());
        };
        match frame.capture {
            Capture::None => {}
            Capture::Key => parent.key = Some(frame.text),
            Capture::RequiredId => parent.id = Some(uuid(&frame.text)?),
            Capture::OptionalId { empty_allowed } => {
                if !empty_allowed || !frame.text.trim().is_empty() {
                    uuid(&frame.text)?;
                }
            }
            Capture::GroupReference => {
                if !frame.text.trim().is_empty() {
                    let id = uuid(&frame.text)?;
                    if id != [0; 16] {
                        self.index.group_refs.insert(id);
                    }
                }
            }
            Capture::IconReference => {
                let id = uuid(&frame.text)?;
                if id != [0; 16] {
                    self.index.icon_refs.insert(id);
                }
            }
        }
        match frame.node {
            Node::StringValue | Node::BinaryValue | Node::ItemValue => parent.has_value = true,
            Node::String | Node::Binary | Node::Item => {
                let key = frame.key.ok_or(KEYS)?;
                if !frame.has_value || !parent.keys.insert((frame.node, key)) {
                    return Err(KEYS);
                }
            }
            Node::Entry | Node::Group | Node::Icon | Node::DeletedObject => {
                let id = frame.id.ok_or(REFERENCES)?;
                if id == [0; 16] || frame.history_id.is_some_and(|historical| historical != id) {
                    return Err(REFERENCES);
                }
                if frame.historical {
                    let entry = self
                        .stack
                        .iter_mut()
                        .rev()
                        .find(|owner| owner.node == Node::Entry && !owner.historical)
                        .ok_or(REFERENCES)?;
                    if entry
                        .history_id
                        .replace(id)
                        .is_some_and(|historical| historical != id)
                    {
                        return Err(REFERENCES);
                    }
                } else {
                    let unique = match frame.node {
                        Node::Icon => self.index.icons.insert(id),
                        Node::DeletedObject => self.index.deleted.insert(id),
                        Node::Group => self.index.groups.insert(id) && self.index.live.insert(id),
                        _ => self.index.live.insert(id),
                    };
                    if !unique {
                        return Err(REFERENCES);
                    }
                }
            }
            _ => {}
        }
        if frame.node == Node::BinaryValue && !frame.has_ref {
            return Err(REFERENCES);
        }
        Ok(())
    }

    pub(in crate::kdbx) fn finish(mut self) -> Option<WriteRestriction> {
        if !self.index.group_refs.is_subset(&self.index.groups)
            || !self.index.icon_refs.is_subset(&self.index.icons)
        {
            self.restriction(REFERENCES);
        }
        self.restriction
    }
}

fn uuid(text: &str) -> Result<Id, WriteRestriction> {
    let mut bytes = [0; 16];
    if text.len() != 24 || STANDARD.decode_slice(text, &mut bytes) != Ok(bytes.len()) {
        return Err(REFERENCES);
    }
    Ok(bytes)
}

impl Node {
    fn scalar(self) -> bool {
        matches!(
            self,
            Self::Leaf | Self::StringValue | Self::BinaryValue | Self::PoolBinary | Self::ItemValue
        )
    }
}

pub(super) fn header(data: &[u8]) -> Result<(), CoreError> {
    let mut cursor = data.get(12..).ok_or(CoreError::InvalidDatabase)?;
    loop {
        let (field, tail) = cursor
            .split_at_checked(5)
            .ok_or(CoreError::InvalidDatabase)?;
        let length = u32::from_le_bytes(
            field[1..]
                .try_into()
                .map_err(|_| CoreError::InvalidDatabase)?,
        ) as usize;
        cursor = tail.get(length..).ok_or(CoreError::InvalidDatabase)?;
        match field[0] {
            0 => return Ok(()),
            // Outer header comments are not represented in the writer model.
            1 => return Err(CoreError::UnsupportedFormat),
            _ => {}
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::kdbx::payload;

    fn assess_payload(data: &[u8]) -> Option<WriteRestriction> {
        payload::assess(data, true).unwrap().restriction
    }

    fn inner(xml: &str) -> Vec<u8> {
        payload(xml, 0)
    }

    #[test]
    fn truncated_header_is_rejected_without_panicking() {
        for prefix in [&[0; 11][..], &[0; 12][..], &[0; 14][..]] {
            assert_eq!(header(prefix), Err(CoreError::InvalidDatabase));
        }
        let mut header_bytes = vec![0; 12];
        header_bytes.extend_from_slice(&[0, 1, 0, 0, 0]);
        assert_eq!(header(&header_bytes), Err(CoreError::InvalidDatabase));
    }

    #[test]
    fn empty_optional_metadata_uuids_do_not_restrict_writing() {
        let data = inner(
            "<KeePassFile><Meta><RecycleBinUUID/><EntryTemplatesGroup></EntryTemplatesGroup><LastSelectedGroup/><LastTopVisibleGroup/></Meta><Root><Group><UUID>AQAAAAAAAAAAAAAAAAAAAA==</UUID><Name>synthetic</Name><LastTopVisibleEntry/></Group></Root></KeePassFile>",
        );
        assert_eq!(assess_payload(&data), None);
    }

    #[test]
    fn known_schema_keeps_opaque_custom_values_but_refuses_unmodeled_structure() {
        let valid = inner(
            "<KeePassFile><Meta><CustomData><Item><Key>arbitrary-plugin</Key><Value>opaque</Value></Item></CustomData></Meta><Root><Group><UUID>AQAAAAAAAAAAAAAAAAAAAA==</UUID><Name>synthetic</Name></Group></Root></KeePassFile>",
        );
        assert_eq!(assess_payload(&valid), None);
        for source in [
            "<KeePassFile><Meta><Future/></Meta></KeePassFile>",
            "<KeePassFile><Meta Future='true'/></KeePassFile>",
            "<KeePassFile><Meta><CustomData><Item><Extra/></Item></CustomData></Meta></KeePassFile>",
            "<KeePassFile><Root><Group><Entry><String><Value Future='true'>opaque</Value></String></Entry></Group></Root></KeePassFile>",
            "<KeePassFile><Meta><!--synthetic extension--></Meta></KeePassFile>",
            "<KeePassFile><Meta><DatabaseName><Future/></DatabaseName></Meta></KeePassFile>",
            "<KeePassFile><Meta>unmodeled mixed text</Meta></KeePassFile>",
            "<KeePassFile><Meta/><Meta/></KeePassFile>",
            "<KeePassFile><Meta><DatabaseName>a</DatabaseName><DatabaseName>b</DatabaseName></Meta></KeePassFile>",
        ] {
            let data = inner(source);
            assert_eq!(payload::validate(&data), Ok(()));
            assert_eq!(assess_payload(&data), Some(WriteRestriction::UnmodeledData));
        }
    }
    fn payload(xml: &str, binaries: usize) -> Vec<u8> {
        let mut data = vec![1, 4, 0, 0, 0, 3, 0, 0, 0, 2, 1, 0, 0, 0, 0];
        for _ in 0..binaries {
            data.extend_from_slice(&[3, 2, 0, 0, 0, 0, 7]);
        }
        data.extend_from_slice(&[0, 0, 0, 0, 0]);
        data.extend_from_slice(xml.as_bytes());
        data
    }
    fn document(body: &str) -> String {
        format!(
            "<KeePassFile><Root><Group><UUID>AQAAAAAAAAAAAAAAAAAAAA==</UUID>{body}</Group></Root></KeePassFile>"
        )
    }
    #[test]
    fn duplicate_ids_missing_targets_and_current_history_attachment_refs_refused() {
        for body in [
            "<Group><UUID>AQAAAAAAAAAAAAAAAAAAAA==</UUID></Group>",
            "<Entry><UUID>AQAAAAAAAAAAAAAAAAAAAA==</UUID></Entry>",
            "<Entry><UUID>AAAAAAAAAAAAAAAAAAAAAA==</UUID></Entry>",
            "<Entry><UUID>AgAAAAAAAAAAAAAAAAAAAA==</UUID><CustomIconUUID>AwAAAAAAAAAAAAAAAAAAAA==</CustomIconUUID></Entry>",
            "<Entry><UUID>AgAAAAAAAAAAAAAAAAAAAA==</UUID><Binary><Key>a</Key><Value Ref='1'/></Binary></Entry>",
            "<Entry><UUID>AgAAAAAAAAAAAAAAAAAAAA==</UUID><History><Entry><UUID>AgAAAAAAAAAAAAAAAAAAAA==</UUID><Binary><Key>a</Key><Value Ref='1'/></Binary></Entry></History></Entry>",
            "<Entry><UUID>AgAAAAAAAAAAAAAAAAAAAA==</UUID><History><Entry><UUID>AwAAAAAAAAAAAAAAAAAAAA==</UUID></Entry></History></Entry>",
        ] {
            assert_eq!(
                assess_payload(&payload(&document(body), 1)),
                Some(REFERENCES)
            );
        }
    }
    #[test]
    fn inline_attachment_value_is_rejected_instead_of_lost() {
        let source = document(
            "<Entry><UUID>AgAAAAAAAAAAAAAAAAAAAA==</UUID><Binary><Key>a</Key><Value Ref='0'>ignored data</Value></Binary></Entry>",
        );
        assert_eq!(assess_payload(&payload(&source, 1)), Some(REFERENCES));
    }

    #[test]
    fn deleted_object_ids_must_not_be_duplicated() {
        let xml = "<KeePassFile><Root><Group><UUID>AQAAAAAAAAAAAAAAAAAAAA==</UUID></Group><DeletedObjects><DeletedObject><UUID>AgAAAAAAAAAAAAAAAAAAAA==</UUID></DeletedObject><DeletedObject><UUID>AgAAAAAAAAAAAAAAAAAAAA==</UUID></DeletedObject></DeletedObjects></Root></KeePassFile>";
        assert_eq!(assess_payload(&payload(xml, 0)), Some(REFERENCES));
    }

    #[test]
    fn history_identity_and_shared_attachment_with_dangling_previous_parent_are_valid() {
        let body = "<Entry><UUID>AgAAAAAAAAAAAAAAAAAAAA==</UUID><PreviousParentGroup>AwAAAAAAAAAAAAAAAAAAAA==</PreviousParentGroup><Binary><Key>a</Key><Value Ref='0'/></Binary><History><Entry><UUID>AgAAAAAAAAAAAAAAAAAAAA==</UUID><Binary><Key>a</Key><Value Ref='0'/></Binary></Entry></History></Entry>";
        assert_eq!(assess_payload(&payload(&document(body), 1)), None);
    }
    #[test]
    fn validate_handles_history_before_owner_uuid_and_rejects_model_assertions() {
        let source = document(
            "<Entry><History><Entry><UUID>AgAAAAAAAAAAAAAAAAAAAA==</UUID></Entry></History><UUID>AgAAAAAAAAAAAAAAAAAAAA==</UUID></Entry>",
        );
        assert_eq!(assess_payload(&payload(&source, 0)), None);
        let mismatch = document(
            "<Entry><UUID>AgAAAAAAAAAAAAAAAAAAAA==</UUID><History><Entry><UUID>AwAAAAAAAAAAAAAAAAAAAA==</UUID></Entry></History></Entry>",
        );
        assert_eq!(assess_payload(&payload(&mismatch, 0)), Some(REFERENCES));
        let duplicate = document("<Group><UUID>AQAAAAAAAAAAAAAAAAAAAA==</UUID></Group>");
        assert_eq!(assess_payload(&payload(&duplicate, 0)), Some(REFERENCES));
    }

    fn entry(fields: &str) -> String {
        format!(
            "<KeePassFile><Root><Group><UUID>AQAAAAAAAAAAAAAAAAAAAA==</UUID><Entry><UUID>AgAAAAAAAAAAAAAAAAAAAA==</UUID>{fields}</Entry></Group></Root></KeePassFile>"
        )
    }
    #[test]
    fn duplicate_decoded_keys_are_refused_in_each_dictionary() {
        for fields in [
            "<String><Key>a</Key><Value>x</Value></String><String><Key>a</Key><Value>y</Value></String>",
            "<String><Key>a&amp;b</Key><Value>x</Value></String><String><Key><![CDATA[a&b]]></Key><Value>y</Value></String>",
            "<String><Key>&#65;</Key><Value>x</Value></String><String><Key>A</Key><Value>y</Value></String>",
            "<Binary><Key>a</Key><Value Ref='0'/></Binary><Binary><Key>a</Key><Value Ref='1'/></Binary>",
            "<CustomData><Item><Key>a</Key><Value>x</Value></Item><Item><Key>a</Key><Value>y</Value></Item></CustomData>",
            "<String><Value>x</Value></String>",
            "<String><Key>a</Key></String>",
            "<CustomData><Item><Key>a</Key></Item></CustomData>",
        ] {
            assert_eq!(assess_payload(&payload(&entry(fields), 2)), Some(KEYS));
        }
    }
    #[test]
    fn key_scope_is_local_to_container_entry_and_history() {
        let source = entry(
            "<String><Key>a</Key><Value>x</Value></String><Binary><Key>a</Key><Value Ref='0'/></Binary><CustomData><Item><Key>a</Key><Value>x</Value></Item></CustomData><History><Entry><UUID>AgAAAAAAAAAAAAAAAAAAAA==</UUID><String><Key>a</Key><Value>x</Value></String></Entry></History>",
        );
        assert_eq!(assess_payload(&payload(&source, 1)), None);
        assert_eq!(
            assess_payload(&inner(
                "<KeePassFile><Meta><CustomData><Item><Key/><Value/></Item></CustomData></Meta><Root><Group><UUID>AQAAAAAAAAAAAAAAAAAAAA==</UUID><CustomData><Item><Key/><Value/></Item></CustomData></Group></Root></KeePassFile>"
            )),
            None
        );
    }
}
