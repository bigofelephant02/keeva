//! Pre-model identity safety for readers and conservative reference admission for
//! the explicit development writer. Unknown extension subtrees stay opaque on read.
use base64::{Engine as _, engine::general_purpose::STANDARD};
use quick_xml::{Reader, events::Event};
use std::collections::HashSet;
use vault_domain::CoreError;

type Id = [u8; 16];
#[derive(Clone, Copy)]
enum Target {
    Group,
    Entry,
    Icon,
}
struct Frame {
    name: Vec<u8>,
    text: String,
    id: Option<Id>,
    historical: bool,
    modeled: bool,
    capture: bool,
    history_ids: Vec<Id>,
}
#[derive(Default)]
struct Index {
    live: HashSet<Id>,
    groups: HashSet<Id>,
    entries: HashSet<Id>,
    icons: HashSet<Id>,
    references: Vec<(Target, Id)>,
}
fn uuid(text: &str) -> Result<Id, CoreError> {
    if text.len() != 24 {
        return Err(CoreError::UnsupportedFormat);
    }
    STANDARD
        .decode(text)
        .map_err(|_| CoreError::UnsupportedFormat)?
        .try_into()
        .map_err(|_| CoreError::UnsupportedFormat)
}
fn identifier(name: &[u8]) -> bool {
    matches!(
        name,
        b"UUID"
            | b"CustomIconUUID"
            | b"RecycleBinUUID"
            | b"EntryTemplatesGroup"
            | b"PreviousParentGroup"
            | b"LastSelectedGroup"
            | b"LastTopVisibleGroup"
            | b"LastTopVisibleEntry"
    )
}
fn finish(stack: &mut Vec<Frame>, index: &mut Index) -> Result<(), CoreError> {
    let frame = stack.pop().ok_or(CoreError::InvalidDatabase)?;
    if frame.capture {
        let value = uuid(&frame.text)?;
        let parent = stack.last_mut().ok_or(CoreError::InvalidDatabase)?;
        if frame.name == b"UUID"
            && parent.modeled
            && matches!(parent.name.as_slice(), b"Group" | b"Entry" | b"Icon")
        {
            if parent.id.replace(value).is_some() {
                return Err(CoreError::UnsupportedFormat);
            }
        } else {
            let target = match frame.name.as_slice() {
                b"CustomIconUUID" => Some(Target::Icon),
                b"RecycleBinUUID"
                | b"EntryTemplatesGroup"
                | b"PreviousParentGroup"
                | b"LastSelectedGroup"
                | b"LastTopVisibleGroup" => Some(Target::Group),
                b"LastTopVisibleEntry" => Some(Target::Entry),
                _ => None, // Tombstone UUIDs are preserved, not live object IDs.
            };
            if let Some(target) = target
                && value != [0; 16]
            {
                index.references.push((target, value));
            }
        }
    }
    if frame.modeled && matches!(frame.name.as_slice(), b"Group" | b"Entry" | b"Icon") {
        let value = frame.id.ok_or(CoreError::UnsupportedFormat)?;
        if value == [0; 16] {
            return Err(CoreError::UnsupportedFormat);
        }
        if frame.history_ids.iter().any(|id| *id != value) {
            return Err(CoreError::UnsupportedFormat);
        }
        if frame.historical {
            let owner = stack
                .iter_mut()
                .rev()
                .find(|p| p.modeled && p.name == b"Entry" && !p.historical)
                .ok_or(CoreError::UnsupportedFormat)?;
            owner.history_ids.push(value);
        } else if frame.name == b"Icon" {
            if !index.icons.insert(value) {
                return Err(CoreError::UnsupportedFormat);
            }
        } else {
            if !index.live.insert(value) {
                return Err(CoreError::UnsupportedFormat);
            }
            if frame.name == b"Group" {
                index.groups.insert(value);
            } else {
                index.entries.insert(value);
            }
        }
    }
    Ok(())
}

pub(super) fn validate(payload: &[u8]) -> Result<(), CoreError> {
    scan(payload, true)
}

pub(super) fn read_identity(payload: &[u8]) -> Result<(), CoreError> {
    scan(payload, false)
}

fn scan(payload: &[u8], strict_links: bool) -> Result<(), CoreError> {
    // The caller already performed payload and structural bounds. Count actual
    // inner-header binary records so current AND history refs must resolve.
    let xml = crate::payload::xml_bytes(payload)?;
    let mut cursor = payload;
    let mut binary_count = 0;
    while cursor.len() > xml.len() {
        let kind = cursor[0];
        let length = u32::from_le_bytes(
            cursor[1..5]
                .try_into()
                .map_err(|_| CoreError::InvalidDatabase)?,
        ) as usize;
        if kind == 3 {
            binary_count += 1;
        }
        cursor = &cursor[5 + length..];
    }
    let mut reader = Reader::from_reader(xml);
    let mut stack: Vec<Frame> = vec![];
    let mut index = Index::default();
    loop {
        let event = reader
            .read_event()
            .map_err(|_| CoreError::InvalidDatabase)?;
        let empty = matches!(&event, Event::Empty(_));
        match event {
            Event::Start(tag) | Event::Empty(tag) => {
                let name = tag.name().as_ref().as_bytes().to_vec();
                // Legacy XML binary pools need separate preservation evidence.
                if strict_links
                    && name == b"Binary"
                    && stack.last().is_some_and(|p| p.name == b"Binaries")
                {
                    return Err(CoreError::UnsupportedFormat);
                }
                if strict_links
                    && name == b"Value"
                    && stack.last().is_some_and(|p| p.name == b"Binary")
                {
                    let mut reference = None;
                    for attribute in tag.attributes() {
                        let attribute = attribute.map_err(|_| CoreError::InvalidDatabase)?;
                        if attribute.key.as_ref() == "Ref" {
                            reference = Some(
                                attribute
                                    .normalized_value(quick_xml::XmlVersion::Implicit1_0)
                                    .map_err(|_| CoreError::InvalidDatabase)?
                                    .parse::<usize>()
                                    .map_err(|_| CoreError::UnsupportedFormat)?,
                            );
                        }
                    }
                    if reference.is_none_or(|value| value >= binary_count) {
                        return Err(CoreError::UnsupportedFormat);
                    }
                }
                let modeled = match stack.last() {
                    None => name == b"KeePassFile",
                    Some(parent) if parent.modeled => matches!(
                        (parent.name.as_slice(), name.as_slice()),
                        (b"KeePassFile", b"Meta" | b"Root")
                            | (b"Meta", b"CustomIcons")
                            | (b"CustomIcons", b"Icon")
                            | (b"Root" | b"Group", b"Group")
                            | (b"Group" | b"History", b"Entry")
                            | (b"Entry", b"History")
                    ),
                    _ => false,
                };
                let capture = identifier(&name)
                    && (strict_links
                        || (name == b"UUID"
                            && stack.last().is_some_and(|p| {
                                p.modeled
                                    && matches!(p.name.as_slice(), b"Group" | b"Entry" | b"Icon")
                            })));
                let historical = stack.iter().any(|p| p.modeled && p.name == b"History");
                if modeled && name == b"History" && historical {
                    return Err(CoreError::UnsupportedFormat);
                }
                stack.push(Frame {
                    name,
                    text: String::new(),
                    id: None,
                    historical,
                    modeled,
                    capture,
                    history_ids: vec![],
                });
                if empty {
                    finish(&mut stack, &mut index)?;
                }
            }
            Event::End(_) => finish(&mut stack, &mut index)?,
            Event::Text(text) => {
                if let Some(frame) = stack.last_mut().filter(|p| p.capture) {
                    frame.text.push_str(text.as_ref());
                }
            }
            Event::CData(text) => {
                if let Some(frame) = stack.last_mut().filter(|p| p.capture) {
                    frame.text.push_str(text.as_ref());
                }
            }
            Event::GeneralRef(reference) => {
                if let Some(frame) = stack.last_mut().filter(|p| p.capture) {
                    frame.text.push(
                        reference
                            .resolve_char_ref()
                            .map_err(|_| CoreError::InvalidDatabase)?
                            .ok_or(CoreError::UnsupportedFormat)?,
                    );
                }
            }
            Event::Eof => break,
            _ => {}
        }
    }
    for (target, id) in index.references {
        let found = match target {
            Target::Group => index.groups.contains(&id),
            Target::Entry => index.entries.contains(&id),
            Target::Icon => index.icons.contains(&id),
        };
        if !found {
            return Err(CoreError::UnsupportedFormat);
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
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
            "<Entry><UUID>AgAAAAAAAAAAAAAAAAAAAA==</UUID><PreviousParentGroup>AwAAAAAAAAAAAAAAAAAAAA==</PreviousParentGroup></Entry>",
            "<Entry><UUID>AgAAAAAAAAAAAAAAAAAAAA==</UUID><Binary><Key>a</Key><Value Ref='1'/></Binary></Entry>",
            "<Entry><UUID>AgAAAAAAAAAAAAAAAAAAAA==</UUID><History><Entry><UUID>AgAAAAAAAAAAAAAAAAAAAA==</UUID><Binary><Key>a</Key><Value Ref='1'/></Binary></Entry></History></Entry>",
            "<Entry><UUID>AgAAAAAAAAAAAAAAAAAAAA==</UUID><History><Entry><UUID>AwAAAAAAAAAAAAAAAAAAAA==</UUID></Entry></History></Entry>",
        ] {
            assert_eq!(
                validate(&payload(&document(body), 1)),
                Err(CoreError::UnsupportedFormat)
            );
        }
    }
    #[test]
    fn history_identity_and_shared_attachment_with_forward_group_reference_are_valid() {
        let body = "<Entry><UUID>AgAAAAAAAAAAAAAAAAAAAA==</UUID><PreviousParentGroup>AwAAAAAAAAAAAAAAAAAAAA==</PreviousParentGroup><Binary><Key>a</Key><Value Ref='0'/></Binary><History><Entry><UUID>AgAAAAAAAAAAAAAAAAAAAA==</UUID><Binary><Key>a</Key><Value Ref='0'/></Binary></Entry></History></Entry><Group><UUID>AwAAAAAAAAAAAAAAAAAAAA==</UUID></Group>";
        assert_eq!(validate(&payload(&document(body), 1)), Ok(()));
    }
    #[test]
    fn read_identity_does_not_apply_write_link_policy_to_unknown_extensions() {
        let source = document(
            "<CustomIconUUID>AwAAAAAAAAAAAAAAAAAAAA==</CustomIconUUID><Future><Group><UUID>opaque</UUID></Group></Future>",
        );
        assert_eq!(read_identity(&payload(&source, 0)), Ok(()));
        assert_eq!(
            validate(&payload(
                &document("<CustomIconUUID>AwAAAAAAAAAAAAAAAAAAAA==</CustomIconUUID>"),
                0
            )),
            Err(CoreError::UnsupportedFormat)
        );
    }
    #[test]
    fn read_identity_handles_history_before_owner_uuid_and_rejects_model_assertions() {
        let source = document(
            "<Entry><History><Entry><UUID>AgAAAAAAAAAAAAAAAAAAAA==</UUID></Entry></History><UUID>AgAAAAAAAAAAAAAAAAAAAA==</UUID></Entry>",
        );
        assert_eq!(read_identity(&payload(&source, 0)), Ok(()));
        let mismatch = document(
            "<Entry><UUID>AgAAAAAAAAAAAAAAAAAAAA==</UUID><History><Entry><UUID>AwAAAAAAAAAAAAAAAAAAAA==</UUID></Entry></History></Entry>",
        );
        assert_eq!(
            read_identity(&payload(&mismatch, 0)),
            Err(CoreError::UnsupportedFormat)
        );
        let duplicate = document("<Group><UUID>AQAAAAAAAAAAAAAAAAAAAA==</UUID></Group>");
        assert_eq!(
            read_identity(&payload(&duplicate, 0)),
            Err(CoreError::UnsupportedFormat)
        );
    }
}
