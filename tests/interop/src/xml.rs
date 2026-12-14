use quick_xml::{Reader, events::Event};
use zeroize::Zeroizing;

#[derive(Default)]
pub struct XmlString {
    pub key: String,
    pub value: Zeroizing<String>,
    pub protected: bool,
    pub protect_in_memory: bool,
}

#[derive(Default)]
pub struct XmlEntry {
    pub strings: Vec<XmlString>,
    pub custom_data: Vec<(String, String)>,
    pub history: Vec<XmlEntry>,
}

impl XmlEntry {
    pub fn field(&self, key: &str) -> &XmlString {
        let mut matches = self.strings.iter().filter(|item| item.key == key);
        let field = matches.next().expect("missing XML string field");
        assert!(matches.next().is_none(), "duplicate XML string field");
        field
    }

    pub fn title(&self) -> Option<&str> {
        self.strings
            .iter()
            .find(|item| item.key == "Title")
            .map(|item| item.value.as_str())
    }
}

#[derive(Default)]
pub struct XmlVault {
    pub meta_custom_data: Vec<(String, String)>,
    pub group_custom_data: Vec<(String, String)>,
    pub entries: Vec<XmlEntry>,
}

impl XmlVault {
    pub fn entry_by_title(&self, title: &str) -> &XmlEntry {
        let mut matches = self
            .entries
            .iter()
            .filter(|entry| entry.title() == Some(title));
        let entry = matches.next().expect("missing XML entry");
        assert!(matches.next().is_none(), "duplicate XML entry");
        entry
    }
}

enum CustomDataScope {
    Meta,
    Group,
    Entry,
}

struct PendingItem {
    scope: CustomDataScope,
    key: String,
    value: String,
}

pub fn parse_vault(xml: &str) -> XmlVault {
    let mut reader = Reader::from_str(xml);
    let mut vault = XmlVault::default();
    let mut tags: Vec<String> = Vec::new();
    let mut entries: Vec<XmlEntry> = Vec::new();
    let mut current_string: Option<XmlString> = None;
    let mut current_item: Option<PendingItem> = None;

    let append_text = |tags: &[String],
                       current_string: &mut Option<XmlString>,
                       current_item: &mut Option<PendingItem>,
                       text: &str| {
        let Some(tag) = tags.last().map(String::as_str) else {
            return;
        };
        let parent = tags.iter().rev().nth(1).map(String::as_str);
        if parent == Some("String")
            && let Some(field) = current_string.as_mut()
        {
            match tag {
                "Key" => field.key.push_str(text),
                "Value" => field.value.push_str(text),
                _ => {}
            }
        } else if parent == Some("Item")
            && let Some(item) = current_item.as_mut()
        {
            match tag {
                "Key" => item.key.push_str(text),
                "Value" => item.value.push_str(text),
                _ => {}
            }
        }
    };

    loop {
        let event = reader.read_event().expect("parse KDBX XML");
        let empty = matches!(event, Event::Empty(_));
        match event {
            Event::Start(tag) | Event::Empty(tag) => {
                let name = tag.name().as_ref().to_owned();
                let parent = tags.last().map(String::as_str);
                if name == "Entry" {
                    assert!(
                        (parent == Some("Group") && entries.is_empty())
                            || (parent == Some("History") && entries.len() == 1),
                        "unexpected XML Entry nesting"
                    );
                    entries.push(XmlEntry::default());
                } else if name == "String" && parent == Some("Entry") {
                    current_string = Some(XmlString::default());
                } else if name == "Item" && parent == Some("CustomData") {
                    let grandparent = tags.iter().rev().nth(1).map(String::as_str);
                    let scope = match grandparent {
                        Some("Meta") => Some(CustomDataScope::Meta),
                        Some("Group") => Some(CustomDataScope::Group),
                        Some("Entry") => Some(CustomDataScope::Entry),
                        _ => None,
                    };
                    if let Some(scope) = scope {
                        current_item = Some(PendingItem {
                            scope,
                            key: String::new(),
                            value: String::new(),
                        });
                    }
                } else if name == "Value"
                    && parent == Some("String")
                    && let Some(field) = current_string.as_mut()
                {
                    for attribute in tag.attributes() {
                        let attribute = attribute.expect("parse XML attribute");
                        match attribute.key.as_ref() {
                            "Protected" => {
                                field.protected = attribute.value.eq_ignore_ascii_case("true");
                            }
                            "ProtectInMemory" => {
                                field.protect_in_memory =
                                    attribute.value.eq_ignore_ascii_case("true");
                            }
                            _ => {}
                        }
                    }
                }
                if empty {
                    finish_tag(
                        &name,
                        &tags,
                        &mut vault,
                        &mut entries,
                        &mut current_string,
                        &mut current_item,
                    );
                } else {
                    tags.push(name);
                }
            }
            Event::End(tag) => {
                let name = tag.name().as_ref().to_owned();
                let popped = tags.pop().expect("balanced XML tags");
                assert!(popped == name, "mismatched XML closing tag");
                finish_tag(
                    &name,
                    &tags,
                    &mut vault,
                    &mut entries,
                    &mut current_string,
                    &mut current_item,
                );
            }
            Event::Text(text) => {
                append_text(&tags, &mut current_string, &mut current_item, text.as_ref());
            }
            Event::CData(text) => {
                append_text(&tags, &mut current_string, &mut current_item, text.as_ref());
            }
            Event::GeneralRef(entity) => {
                if let Some(ch) = entity.resolve_char_ref().expect("resolve XML char ref") {
                    let mut buf = [0u8; 4];
                    append_text(
                        &tags,
                        &mut current_string,
                        &mut current_item,
                        ch.encode_utf8(&mut buf),
                    );
                } else {
                    let resolved = quick_xml::escape::resolve_xml_entity(entity.as_ref())
                        .expect("resolve XML entity");
                    append_text(&tags, &mut current_string, &mut current_item, resolved);
                }
            }
            Event::Eof => break,
            _ => {}
        }
    }
    assert!(
        tags.is_empty() && entries.is_empty(),
        "unterminated KDBX XML"
    );
    vault
}

fn finish_tag(
    name: &str,
    tags: &[String],
    vault: &mut XmlVault,
    entries: &mut Vec<XmlEntry>,
    current_string: &mut Option<XmlString>,
    current_item: &mut Option<PendingItem>,
) {
    let parent = tags.last().map(String::as_str);
    match name {
        "String" if parent == Some("Entry") => {
            if let Some(field) = current_string.take() {
                entries
                    .last_mut()
                    .expect("string outside entry")
                    .strings
                    .push(field);
            }
        }
        "Item" if parent == Some("CustomData") => {
            if let Some(item) = current_item.take() {
                let pair = (item.key, item.value);
                match item.scope {
                    CustomDataScope::Meta => vault.meta_custom_data.push(pair),
                    CustomDataScope::Group => vault.group_custom_data.push(pair),
                    CustomDataScope::Entry => entries
                        .last_mut()
                        .expect("custom data outside entry")
                        .custom_data
                        .push(pair),
                }
            }
        }
        "Entry" if matches!(parent, Some("Group" | "History")) => {
            let entry = entries.pop().expect("unmatched entry close");
            if parent == Some("History") {
                entries
                    .last_mut()
                    .expect("history entry without parent")
                    .history
                    .push(entry);
            } else {
                vault.entries.push(entry);
            }
        }
        _ => {}
    }
}
