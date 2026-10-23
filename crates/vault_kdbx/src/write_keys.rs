//! Admission before the adapter model can collapse duplicate dictionary keys.
//! Used by the explicit synthetic writer only; no credential/field diagnostics.
use quick_xml::{Reader, events::Event};
use std::collections::HashSet;
use vault_domain::CoreError;

struct Frame {
    name: Vec<u8>,
    text: String,
    key: Option<String>,
    has_value: bool,
    strings: HashSet<String>,
    binaries: HashSet<String>,
    custom: HashSet<String>,
}
impl Frame {
    fn new(name: &[u8]) -> Self {
        Self {
            name: name.to_vec(),
            text: String::new(),
            key: None,
            has_value: false,
            strings: HashSet::new(),
            binaries: HashSet::new(),
            custom: HashSet::new(),
        }
    }
}

fn finish(stack: &mut Vec<Frame>) -> Result<(), CoreError> {
    let frame = stack.pop().ok_or(CoreError::InvalidDatabase)?;
    let Some(parent) = stack.last_mut() else {
        return Ok(());
    };
    match frame.name.as_slice() {
        b"Key" if matches!(parent.name.as_slice(), b"String" | b"Binary" | b"Item") => {
            if parent.key.replace(frame.text).is_some() {
                return Err(CoreError::UnsupportedFormat);
            }
        }
        b"Value" if matches!(parent.name.as_slice(), b"String" | b"Binary" | b"Item") => {
            parent.has_value = true
        }
        b"String" | b"Binary" if parent.name == b"Entry" => {
            let key = frame.key.ok_or(CoreError::UnsupportedFormat)?;
            if !frame.has_value {
                return Err(CoreError::UnsupportedFormat);
            }
            let keys = if frame.name == b"String" {
                &mut parent.strings
            } else {
                &mut parent.binaries
            };
            if !keys.insert(key) {
                return Err(CoreError::UnsupportedFormat);
            }
        }
        b"Item" if parent.name == b"CustomData" => {
            let key = frame.key.ok_or(CoreError::UnsupportedFormat)?;
            if !frame.has_value || !parent.custom.insert(key) {
                return Err(CoreError::UnsupportedFormat);
            }
        }
        _ => {}
    }
    Ok(())
}

pub(super) fn validate(data: &[u8]) -> Result<(), CoreError> {
    // Caller first runs bounded payload and structural admission. Consequently
    // stack/text/key allocation is bounded by the same authenticated XML budget.
    let mut reader = Reader::from_reader(data);
    let mut stack: Vec<Frame> = vec![];
    loop {
        match reader
            .read_event()
            .map_err(|_| CoreError::InvalidDatabase)?
        {
            Event::Start(tag) => stack.push(Frame::new(tag.name().as_ref().as_bytes())),
            Event::Empty(tag) => {
                stack.push(Frame::new(tag.name().as_ref().as_bytes()));
                finish(&mut stack)?;
            }
            Event::End(_) => finish(&mut stack)?,
            Event::Text(text) => {
                if let Some(frame) = stack.last_mut().filter(|f| f.name == b"Key") {
                    frame
                        .text
                        .push_str(&text.as_ref().replace("\r\n", "\n").replace('\r', "\n"));
                }
            }
            Event::CData(text) => {
                if let Some(frame) = stack.last_mut().filter(|f| f.name == b"Key") {
                    frame
                        .text
                        .push_str(&text.as_ref().replace("\r\n", "\n").replace('\r', "\n"));
                }
            }
            Event::GeneralRef(reference) => {
                if let Some(frame) = stack.last_mut().filter(|f| f.name == b"Key") {
                    let ch = reference
                        .resolve_char_ref()
                        .map_err(|_| CoreError::InvalidDatabase)?;
                    match ch {
                        Some(value) => frame.text.push(value),
                        None => frame.text.push(match reference.as_ref() {
                            "amp" => '&',
                            "lt" => '<',
                            "gt" => '>',
                            "apos" => '\'',
                            "quot" => '"',
                            _ => return Err(CoreError::UnsupportedFormat),
                        }),
                    }
                }
            }
            Event::Eof => {
                return if stack.is_empty() {
                    Ok(())
                } else {
                    Err(CoreError::InvalidDatabase)
                };
            }
            _ => {}
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn entry(fields: &str) -> String {
        format!("<KeePassFile><Root><Group><Entry>{fields}</Entry></Group></Root></KeePassFile>")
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
            assert_eq!(
                validate(entry(fields).as_bytes()),
                Err(CoreError::UnsupportedFormat)
            );
        }
    }
    #[test]
    fn key_scope_is_local_to_container_entry_and_history() {
        let source = entry(
            "<String><Key>a</Key><Value>x</Value></String><Binary><Key>a</Key><Value Ref='0'/></Binary><CustomData><Item><Key>a</Key><Value>x</Value></Item></CustomData><History><Entry><String><Key>a</Key><Value>x</Value></String></Entry></History>",
        );
        assert_eq!(validate(source.as_bytes()), Ok(()));
        assert_eq!(validate(b"<KeePassFile><Meta><CustomData><Item><Key/><Value/></Item></CustomData></Meta><Root><Group><CustomData><Item><Key/><Value/></Item></CustomData></Group></Root></KeePassFile>"), Ok(()));
    }
}
