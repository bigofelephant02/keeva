//! Conservative eligibility for the synthetic writer. Product codec remains read-only.
//! This describes the pinned codec's modeled XML, not every valid KDBX extension.
//! Structural admission is followed by duplicate-key and conservative reference checks.
//! This is not a complete production write-eligibility proof.
use quick_xml::{Reader, events::Event};
use std::collections::HashSet;
use vault_domain::{CoreError, ReadOnlyReason};

#[derive(Clone, Copy)]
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

fn child(parent: Node, tag: &[u8]) -> Result<Node, CoreError> {
    use Node::*;
    let node = match (parent, tag) {
        (Document, b"Meta") => Meta,
        (Document, b"Root") => Root,
        (Meta, b"MemoryProtection") => Memory,
        (Meta, b"CustomIcons") => Icons,
        (Meta, b"Binaries") => Binaries,
        (Meta | Group | Entry, b"CustomData") => Custom,
        (
            Meta,
            b"Generator"
            | b"DatabaseName"
            | b"DatabaseNameChanged"
            | b"DatabaseDescription"
            | b"DatabaseDescriptionChanged"
            | b"DefaultUserName"
            | b"DefaultUserNameChanged"
            | b"MaintenanceHistoryDays"
            | b"Color"
            | b"MasterKeyChanged"
            | b"MasterKeyChangeRec"
            | b"MasterKeyChangeForce"
            | b"MasterKeyChangeForceOnce"
            | b"RecycleBinEnabled"
            | b"RecycleBinUUID"
            | b"RecycleBinChanged"
            | b"EntryTemplatesGroup"
            | b"EntryTemplatesGroupChanged"
            | b"HistoryMaxItems"
            | b"HistoryMaxSize"
            | b"LastSelectedGroup"
            | b"LastTopVisibleGroup"
            | b"SettingsChanged",
        ) => Leaf,
        (Root | Group, b"Group") => Group,
        (Root, b"DeletedObjects") => Deleted,
        (Group | History, b"Entry") => Entry,
        (Group | Entry, b"Times") => Times,
        (
            Group | Entry,
            b"UUID" | b"IconID" | b"CustomIconUUID" | b"Tags" | b"PreviousParentGroup",
        ) => Leaf,
        (
            Group,
            b"Name"
            | b"Notes"
            | b"IsExpanded"
            | b"DefaultAutoTypeSequence"
            | b"EnableAutoType"
            | b"EnableSearching"
            | b"LastTopVisibleEntry",
        ) => Leaf,
        (Entry, b"String") => String,
        (Entry, b"Binary") => Binary,
        (Entry, b"AutoType") => AutoType,
        (Entry, b"History") => History,
        (Entry, b"ForegroundColor" | b"BackgroundColor" | b"OverrideURL" | b"QualityCheck") => Leaf,
        (
            Times,
            b"CreationTime"
            | b"LastModificationTime"
            | b"LastAccessTime"
            | b"ExpiryTime"
            | b"Expires"
            | b"UsageCount"
            | b"LocationChanged",
        ) => Leaf,
        (
            Memory,
            b"ProtectTitle" | b"ProtectUserName" | b"ProtectPassword" | b"ProtectURL"
            | b"ProtectNotes",
        ) => Leaf,
        (Icons, b"Icon") => Icon,
        (Icon, b"UUID" | b"Data" | b"Name" | b"LastModificationTime") => Leaf,
        (Custom, b"Item") => Item,
        (Item, b"Key" | b"Value" | b"LastModificationTime") => Leaf,
        (Binaries, b"Binary") => PoolBinary,
        (String | Binary, b"Key") => Leaf,
        (String, b"Value") => StringValue,
        (Binary, b"Value") => BinaryValue,
        (AutoType, b"Enabled" | b"DataTransferObfuscation" | b"DefaultSequence") => Leaf,
        (AutoType, b"Association") => Association,
        (Association, b"Window" | b"KeystrokeSequence") => Leaf,
        (Deleted, b"DeletedObject") => DeletedObject,
        (DeletedObject, b"UUID" | b"DeletionTime") => Leaf,
        _ => return Err(CoreError::UnsupportedFormat),
    };
    Ok(node)
}

#[cfg(any(test, feature = "dev-fixtures"))]
pub(super) fn payload(data: &[u8]) -> Result<(), CoreError> {
    let payload_data = data;
    crate::payload::validate(data)?;
    let data = crate::payload::xml_bytes(data)?;
    xml(data)?;
    crate::write_keys::validate(data)?;
    crate::write_references::validate(payload_data)
}

// Called only after the authenticated payload already passed read bounds.
// Failure means a restriction; it never grants permission or rejects a readable DB.
pub(super) fn assess_payload(data: &[u8]) -> Option<ReadOnlyReason> {
    let Ok(xml_data) = crate::payload::xml_bytes(data) else {
        return Some(ReadOnlyReason::UnmodeledData);
    };
    if xml(xml_data).is_err() {
        return Some(ReadOnlyReason::UnmodeledData);
    }
    if crate::write_keys::validate(xml_data).is_err() {
        return Some(ReadOnlyReason::AmbiguousKeys);
    }
    if crate::write_references::validate(data).is_err() {
        return Some(ReadOnlyReason::UnresolvedReferences);
    }
    None
}

fn xml(data: &[u8]) -> Result<(), CoreError> {
    let mut reader = Reader::from_reader(data);
    let mut stack = Vec::new();
    let mut seen: Vec<HashSet<Vec<u8>>> = Vec::new();
    loop {
        let event = reader
            .read_event()
            .map_err(|_| CoreError::InvalidDatabase)?;
        let empty = matches!(&event, Event::Empty(_));
        match event {
            Event::Start(tag) | Event::Empty(tag) => {
                let node = if let Some(parent) = stack.last() {
                    if !matches!(
                        (*parent, tag.name().as_ref()),
                        (Node::Group, "Group" | "Entry")
                            | (Node::Entry, "String" | "Binary")
                            | (Node::History, "Entry")
                            | (Node::Icons, "Icon")
                            | (Node::Custom, "Item")
                            | (Node::Binaries, "Binary")
                            | (Node::AutoType, "Association")
                            | (Node::Deleted, "DeletedObject")
                    ) && !seen
                        .last_mut()
                        .ok_or(CoreError::InvalidDatabase)?
                        .insert(tag.name().as_ref().as_bytes().to_vec())
                    {
                        return Err(CoreError::UnsupportedFormat);
                    }
                    child(*parent, tag.name().as_ref().as_bytes())?
                } else if tag.name().as_ref() == "KeePassFile" {
                    Node::Document
                } else {
                    return Err(CoreError::UnsupportedFormat);
                };
                for attribute in tag.attributes() {
                    let attribute = attribute.map_err(|_| CoreError::InvalidDatabase)?;
                    if !matches!(
                        (node, attribute.key.as_ref().as_bytes()),
                        (Node::StringValue, b"Protected")
                            | (Node::BinaryValue, b"Ref")
                            | (Node::PoolBinary, b"ID" | b"Compressed" | b"Protected")
                    ) {
                        return Err(CoreError::UnsupportedFormat);
                    }
                }
                if !empty {
                    stack.push(node);
                    seen.push(HashSet::new());
                }
            }
            Event::End(_) => {
                stack.pop().ok_or(CoreError::InvalidDatabase)?;
                seen.pop().ok_or(CoreError::InvalidDatabase)?;
            }
            // Comments are not represented in the model and must not disappear on save.
            Event::Comment(_) | Event::PI(_) | Event::DocType(_) => {
                return Err(CoreError::UnsupportedFormat);
            }
            Event::Decl(declaration) => {
                if declaration
                    .version()
                    .map_err(|_| CoreError::InvalidDatabase)?
                    .as_ref()
                    != "1.0"
                {
                    return Err(CoreError::UnsupportedFormat);
                }
            }
            Event::Eof => return Ok(()),
            Event::Text(text) => {
                if !scalar(stack.last())
                    && !text.as_ref().as_bytes().iter().all(u8::is_ascii_whitespace)
                {
                    return Err(CoreError::UnsupportedFormat);
                }
            }
            Event::CData(text) => {
                if !scalar(stack.last())
                    && !text.as_ref().as_bytes().iter().all(u8::is_ascii_whitespace)
                {
                    return Err(CoreError::UnsupportedFormat);
                }
            }
            Event::GeneralRef(_) if !scalar(stack.last()) => {
                return Err(CoreError::UnsupportedFormat);
            }
            _ => {}
        }
    }
}

fn scalar(node: Option<&Node>) -> bool {
    matches!(
        node,
        Some(Node::Leaf | Node::StringValue | Node::BinaryValue | Node::PoolBinary)
    )
}

pub(super) fn header(data: &[u8]) -> Result<(), CoreError> {
    crate::preflight::check(data)?;
    let mut offset = 12;
    loop {
        let kind = data[offset];
        let length = u32::from_le_bytes(
            data[offset + 1..offset + 5]
                .try_into()
                .map_err(|_| CoreError::InvalidDatabase)?,
        ) as usize;
        // Comments are accepted for reading but not represented in the writer model.
        if kind == 1 {
            return Err(CoreError::UnsupportedFormat);
        }
        if kind == 0 {
            return Ok(());
        }
        offset += 5 + length;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn inner(xml: &str) -> Vec<u8> {
        let mut out = vec![1, 4, 0, 0, 0, 3, 0, 0, 0, 2, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0];
        out.extend_from_slice(xml.as_bytes());
        out
    }

    #[test]
    fn known_schema_keeps_opaque_custom_values_but_refuses_unmodeled_structure() {
        let valid = inner(
            "<KeePassFile><Meta><CustomData><Item><Key>arbitrary-plugin</Key><Value>opaque</Value></Item></CustomData></Meta><Root><Group><UUID>AQAAAAAAAAAAAAAAAAAAAA==</UUID><Name>synthetic</Name></Group></Root></KeePassFile>",
        );
        assert_eq!(payload(&valid), Ok(()));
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
            assert_eq!(crate::payload::validate(&data), Ok(()));
            assert_eq!(payload(&data), Err(CoreError::UnsupportedFormat));
        }
    }
}
