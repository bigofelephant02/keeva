//! Normalize key files in the adapter; never forward unvalidated XML to the codec.
use super::{CreateError, ReadError};
use base64::{Engine as _, engine::general_purpose::STANDARD};
use quick_xml::{Reader, events::Event};
use sha2::{Digest, Sha256};
use std::io::Write;
use zeroize::Zeroizing;

pub(crate) const MAX_KEYFILE_BYTES: usize = 1024 * 1024;
const MAX_XML_BYTES: usize = 64 * 1024;

pub(crate) struct GeneratedKeyFile {
    pub(crate) xml: Zeroizing<Vec<u8>>,
    pub(crate) canonical: Zeroizing<String>,
}

impl GeneratedKeyFile {
    pub(crate) fn generate() -> Result<Self, CreateError> {
        let mut key = Zeroizing::new([0; 32]);
        getrandom::fill(key.as_mut()).map_err(|_| CreateError::Encode)?;
        let xml = encode_v2(&key)?;
        let canonical = canonical(&xml).map_err(|_| CreateError::Encode)?;
        Ok(Self { xml, canonical })
    }
}

fn encode_v2(key: &[u8; 32]) -> Result<Zeroizing<Vec<u8>>, CreateError> {
    let hash = Zeroizing::new(hex::encode_upper(&Sha256::digest(key)[..4]));
    let mut data = Zeroizing::new([0; 64]);
    hex::encode_to_slice(key, data.as_mut()).map_err(|_| CreateError::Encode)?;
    data.make_ascii_uppercase();
    let mut xml = Zeroizing::new(Vec::with_capacity(256));
    write!(
        &mut *xml,
        "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<KeyFile>\n\t<Meta>\n\t\t<Version>2.0</Version>\n\t</Meta>\n\t<Key>\n\t\t<Data Hash=\"{}\">\n\t\t\t",
        &*hash,
    )
    .map_err(|_| CreateError::Encode)?;
    for (i, group) in data.chunks_exact(8).enumerate() {
        if i == 4 {
            xml.extend_from_slice(b"\n\t\t\t");
        } else if i != 0 {
            xml.push(b' ');
        }
        xml.extend_from_slice(group);
    }
    xml.extend_from_slice(b"\n\t\t</Data>\n\t</Key>\n</KeyFile>\n");
    Ok(xml)
}

/// Canonical hex prevents the upstream parser from reinterpreting 32 raw key bytes as XML.
pub(super) fn canonical(input: &[u8]) -> Result<Zeroizing<String>, ReadError> {
    if input.len() > MAX_KEYFILE_BYTES {
        return Err(ReadError::ResourceLimit);
    }
    if input.is_empty() {
        return Err(ReadError::InvalidKeyFile);
    }
    let trimmed = input
        .strip_prefix(&[0xef, 0xbb, 0xbf])
        .unwrap_or(input)
        .trim_ascii_start();
    let decoded = if trimmed.starts_with(b"<") {
        xml(input)?
    } else {
        None
    };
    let key = if let Some(key) = decoded {
        key
    } else if input.len() == 32 {
        Zeroizing::new(input.to_vec())
    } else if input.len() == 64 && input.iter().all(u8::is_ascii_hexdigit) {
        Zeroizing::new(hex::decode(input).map_err(|_| ReadError::InvalidKeyFile)?)
    } else {
        Zeroizing::new(Sha256::digest(input).to_vec())
    };
    Ok(Zeroizing::new(hex::encode(&*key)))
}

fn xml(input: &[u8]) -> Result<Option<Zeroizing<Vec<u8>>>, ReadError> {
    let mut reader = Reader::from_reader(input);
    let mut stack = Vec::new();
    let mut seen = std::collections::BTreeSet::new();
    let mut version = Zeroizing::new(String::new());
    let mut data = Zeroizing::new(String::new());
    let mut hash = None;
    let mut root_seen = false;
    let mut preamble_error = None;
    let mut events = 0;
    loop {
        events += 1;
        if root_seen && events > 64 {
            return Err(ReadError::ResourceLimit);
        }
        let position = reader.buffer_position() as usize;
        let event = match reader.read_event() {
            Ok(event) => event,
            Err(_) if !root_seen && !starts_keyfile_tag(&input[position..]) => return Ok(None),
            Err(_) => return Err(ReadError::InvalidKeyFile),
        };
        if !root_seen && !matches!(&event, Event::Start(_) | Event::Empty(_) | Event::Eof) {
            if !valid_preamble(&event) {
                preamble_error.get_or_insert(ReadError::InvalidKeyFile);
            }
            continue;
        }
        let empty = matches!(&event, Event::Empty(_));
        match event {
            Event::Start(tag) | Event::Empty(tag) => {
                let name = tag.name().as_ref().to_owned();
                if stack.is_empty() && !root_seen && name != "KeyFile" {
                    return Ok(None);
                }
                if !root_seen {
                    if input.len() > MAX_XML_BYTES || events > 64 {
                        return Err(ReadError::ResourceLimit);
                    }
                    if let Some(error) = preamble_error {
                        return Err(error);
                    }
                    std::str::from_utf8(input).map_err(|_| ReadError::InvalidKeyFile)?;
                }
                let valid = match stack.as_slice() {
                    [] => name == "KeyFile" && !root_seen,
                    [root] if root == "KeyFile" => matches!(name.as_str(), "Meta" | "Key"),
                    [root, parent] if root == "KeyFile" => {
                        (parent == "Meta" && name == "Version")
                            || (parent == "Key" && name == "Data")
                    }
                    _ => false,
                };
                if !valid || !seen.insert(name.clone()) {
                    return Err(ReadError::InvalidKeyFile);
                }
                root_seen = true;
                for attribute in tag.attributes() {
                    let attribute = attribute.map_err(|_| ReadError::InvalidKeyFile)?;
                    if name != "Data"
                        || attribute.key.as_ref() != "Hash"
                        || attribute.value.len() != 8
                        || hash.is_some()
                    {
                        return Err(ReadError::InvalidKeyFile);
                    }
                    hash = Some(Zeroizing::new(
                        hex::decode(attribute.value.as_bytes())
                            .map_err(|_| ReadError::InvalidKeyFile)?,
                    ));
                }
                if !empty {
                    stack.push(name);
                }
            }
            Event::End(_) => {
                stack.pop().ok_or(ReadError::InvalidKeyFile)?;
            }
            Event::Text(text) => append(&stack, text.as_ref(), &mut version, &mut data)?,
            Event::CData(text) => append(&stack, text.as_ref(), &mut version, &mut data)?,
            Event::Comment(comment) if comment.len() <= 4096 => {}
            Event::Eof => {
                if !root_seen {
                    return Ok(None);
                }
                if !stack.is_empty() || seen.len() != 5 {
                    return Err(ReadError::InvalidKeyFile);
                }
                data.retain(|ch| !ch.is_ascii_whitespace());
                let key = match version.trim() {
                    "1.0" | "1.00" => Zeroizing::new(
                        STANDARD
                            .decode(data.as_bytes())
                            .map_err(|_| ReadError::InvalidKeyFile)?,
                    ),
                    "2.0" => {
                        let key = Zeroizing::new(
                            hex::decode(data.as_bytes()).map_err(|_| ReadError::InvalidKeyFile)?,
                        );
                        let expected = hash.as_ref().ok_or(ReadError::InvalidKeyFile)?;
                        if &Sha256::digest(&*key)[..4] != expected.as_slice() {
                            return Err(ReadError::InvalidKeyFile);
                        }
                        key
                    }
                    _ => return Err(ReadError::InvalidKeyFile),
                };
                if key.len() != 32 {
                    return Err(ReadError::InvalidKeyFile);
                }
                return Ok(Some(key));
            }
            _ => return Err(ReadError::InvalidKeyFile),
        }
    }
}

fn starts_keyfile_tag(bytes: &[u8]) -> bool {
    let bytes = bytes.strip_prefix(&[0xef, 0xbb, 0xbf]).unwrap_or(bytes);
    bytes
        .trim_ascii_start()
        .strip_prefix(b"<KeyFile")
        .is_some_and(|rest| {
            rest.first()
                .is_none_or(|byte| byte.is_ascii_whitespace() || matches!(byte, b'/' | b'>'))
        })
}

fn valid_preamble(event: &Event<'_>) -> bool {
    match event {
        Event::Text(text) => text.as_ref().chars().all(char::is_whitespace),
        Event::Comment(comment) => comment.len() <= 4096,
        Event::Decl(declaration) => declaration.encoding().is_none_or(|encoding| {
            encoding.is_ok_and(|encoding| encoding.eq_ignore_ascii_case("utf-8"))
        }),
        _ => false,
    }
}

fn append(
    stack: &[String],
    text: &str,
    version: &mut String,
    data: &mut String,
) -> Result<(), ReadError> {
    match stack.last().map(String::as_str) {
        Some("Version") => {
            if text.len() > 32usize.saturating_sub(version.len()) {
                return Err(ReadError::ResourceLimit);
            }
            version.push_str(text);
        }
        Some("Data") => {
            if text.len() > 4096usize.saturating_sub(data.len()) {
                return Err(ReadError::ResourceLimit);
            }
            data.push_str(text);
        }
        _ if text.chars().all(char::is_whitespace) => {}
        _ => return Err(ReadError::InvalidKeyFile),
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn xml_key(version: &str, data: &str, hash: &str) -> Vec<u8> {
        format!("<?xml version=\"1.0\" encoding=\"utf-8\"?><KeyFile><Meta><Version>{version}</Version></Meta><Key><Data{hash}>{data}</Data></Key></KeyFile>").into_bytes()
    }

    #[test]
    fn keyfile_v2_has_the_expected_checksum_and_groups_for_known_bytes() {
        let key: [u8; 32] = std::array::from_fn(|i| i as u8);
        let xml = encode_v2(&key).unwrap();
        let text = std::str::from_utf8(&xml).unwrap();
        assert!(text.contains("<Version>2.0</Version>"));
        assert!(text.contains("<Data Hash=\"630DCD29\">"));
        assert!(text.contains(
            "00010203 04050607 08090A0B 0C0D0E0F\n\t\t\t10111213 14151617 18191A1B 1C1D1E1F"
        ));
        assert!(canonical(&xml).is_ok_and(|value| value.as_str()
            == "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f"));
        let broken = Zeroizing::new(text.replace("630DCD29", "630DCD20"));
        assert_eq!(
            canonical(broken.as_bytes()).err(),
            Some(ReadError::InvalidKeyFile)
        );
    }

    #[test]
    fn raw_hex_and_xml_versions_normalize_to_the_same_key() {
        let raw = [7u8; 32];
        let expected = hex::encode(raw);
        let hash = hex::encode(&Sha256::digest(raw)[..4]);
        for file in [
            raw.to_vec(),
            expected.as_bytes().to_vec(),
            xml_key("1.00", &STANDARD.encode(raw), ""),
            xml_key(
                "2.0",
                &format!("\n {} \n", expected),
                &format!(" Hash=\"{hash}\""),
            ),
        ] {
            assert!(canonical(&file).is_ok_and(|key| *key == expected));
        }
        let mut binary_starting_with_angle = [0xff; 32];
        binary_starting_with_angle[0] = b'<';
        assert!(canonical(&binary_starting_with_angle).is_ok());
        let arbitrary = b"synthetic arbitrary file, not a keyfile format";
        assert!(
            canonical(arbitrary).is_ok_and(|key| *key == hex::encode(Sha256::digest(arbitrary)))
        );
    }

    #[test]
    fn xml_corruption_duplicates_future_versions_and_external_entities_are_rejected() {
        let data = hex::encode([7u8; 32]);
        for bad in [
            xml_key("2.0", &data, " Hash=\"00000000\""),
            xml_key("2.0", &data, ""),
            xml_key("1.0", "eA==", ""),
            xml_key("2.0", "GG", " Hash=\"00000000\""),
            b"<KeyFile><Meta/><Key/></KeyFile>".to_vec(),
        ] {
            assert_eq!(canonical(&bad).err(), Some(ReadError::InvalidKeyFile));
        }
        assert_eq!(
            canonical(&xml_key("3.0", &data, "")).err(),
            Some(ReadError::InvalidKeyFile)
        );
        let duplicate = "<KeyFile><Meta><Version>1.0</Version><Version>1.0</Version></Meta><Key><Data/></Key></KeyFile>";
        assert_eq!(
            canonical(duplicate.as_bytes()).err(),
            Some(ReadError::InvalidKeyFile)
        );
        assert_eq!(
            canonical(b"<!DOCTYPE KeyFile [<!ENTITY x SYSTEM 'file:///synthetic'>]><KeyFile/>")
                .err(),
            Some(ReadError::InvalidKeyFile)
        );
        let valid = xml_key("1.0", &STANDARD.encode([7u8; 32]), "");
        let root_end = valid
            .windows(9)
            .position(|bytes| bytes == b"<KeyFile>")
            .unwrap()
            + 9;
        for length in root_end..valid.len() {
            assert!(canonical(&valid[..length]).is_err());
        }
    }

    #[test]
    fn keyfile_input_and_xml_text_budgets_are_enforced() {
        assert_eq!(canonical(&[]).err(), Some(ReadError::InvalidKeyFile));
        assert_eq!(
            canonical(&vec![0; MAX_KEYFILE_BYTES + 1]).err(),
            Some(ReadError::ResourceLimit)
        );
        assert_eq!(
            canonical(&xml_key("1.0", &"a".repeat(4097), "")).err(),
            Some(ReadError::ResourceLimit)
        );
        assert_eq!(
            canonical(&xml_key("1.0", &"a".repeat(MAX_XML_BYTES), "")).err(),
            Some(ReadError::ResourceLimit)
        );
    }
}
