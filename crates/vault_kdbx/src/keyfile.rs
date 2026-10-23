//! Normalize key files in the adapter; never forward unvalidated XML to the codec.
use base64::{Engine as _, engine::general_purpose::STANDARD};
use quick_xml::{Reader, events::Event};
use sha2::{Digest, Sha256};
use vault_domain::CoreError;
use zeroize::Zeroizing;

pub(super) const MAX_KEYFILE_BYTES: usize = 1024 * 1024;
const MAX_XML_BYTES: usize = 64 * 1024;

/// Canonical hex prevents the upstream parser from reinterpreting 32 raw key bytes as XML.
pub(super) fn canonical(input: &[u8]) -> Result<Zeroizing<String>, CoreError> {
    if input.len() > MAX_KEYFILE_BYTES {
        return Err(CoreError::ResourceLimit);
    }
    if input.is_empty() {
        return Err(CoreError::InvalidKeyFile);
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
        Zeroizing::new(hex::decode(input).map_err(|_| CoreError::InvalidKeyFile)?)
    } else {
        Zeroizing::new(Sha256::digest(input).to_vec())
    };
    Ok(Zeroizing::new(hex::encode(&*key)))
}

fn xml(input: &[u8]) -> Result<Option<Zeroizing<Vec<u8>>>, CoreError> {
    let mut reader = Reader::from_reader(input);
    let mut stack = Vec::new();
    let mut seen = std::collections::BTreeSet::new();
    let mut version = Zeroizing::new(String::new());
    let mut data = Zeroizing::new(String::new());
    let mut hash = None;
    let mut root_seen = false;
    for _ in 0..64 {
        let event = match reader.read_event() {
            Ok(event) => event,
            Err(_) if !root_seen => return Ok(None),
            Err(_) => return Err(CoreError::InvalidKeyFile),
        };
        let empty = matches!(&event, Event::Empty(_));
        match event {
            Event::Start(tag) | Event::Empty(tag) => {
                let name = tag.name().as_ref().to_owned();
                if stack.is_empty() && !root_seen && name != "KeyFile" {
                    return Ok(None);
                }
                if !root_seen {
                    if input.len() > MAX_XML_BYTES {
                        return Err(CoreError::ResourceLimit);
                    }
                    std::str::from_utf8(input).map_err(|_| CoreError::InvalidKeyFile)?;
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
                    return Err(CoreError::InvalidKeyFile);
                }
                root_seen = true;
                for attribute in tag.attributes() {
                    let attribute = attribute.map_err(|_| CoreError::InvalidKeyFile)?;
                    if name != "Data"
                        || attribute.key.as_ref() != "Hash"
                        || attribute.value.len() != 8
                        || hash.is_some()
                    {
                        return Err(CoreError::InvalidKeyFile);
                    }
                    hash = Some(Zeroizing::new(
                        hex::decode(attribute.value.as_bytes())
                            .map_err(|_| CoreError::InvalidKeyFile)?,
                    ));
                }
                if !empty {
                    stack.push(name);
                }
            }
            Event::End(_) => {
                stack.pop().ok_or(CoreError::InvalidKeyFile)?;
            }
            Event::Text(text) => append(&stack, text.as_ref(), &mut version, &mut data)?,
            Event::CData(text) => append(&stack, text.as_ref(), &mut version, &mut data)?,
            Event::Decl(declaration) => {
                if root_seen {
                    return Err(CoreError::InvalidKeyFile);
                }
                if let Some(encoding) = declaration.encoding()
                    && !encoding
                        .map_err(|_| CoreError::InvalidKeyFile)?
                        .eq_ignore_ascii_case("utf-8")
                {
                    return Err(CoreError::UnsupportedFormat);
                }
            }
            Event::Comment(comment) if comment.len() <= 4096 => {}
            Event::Eof => {
                if !root_seen {
                    return Ok(None);
                }
                if !root_seen || !stack.is_empty() || seen.len() != 5 {
                    return Err(CoreError::InvalidKeyFile);
                }
                data.retain(|ch| !ch.is_ascii_whitespace());
                let key = match version.trim() {
                    "1.0" | "1.00" => Zeroizing::new(
                        STANDARD
                            .decode(data.as_bytes())
                            .map_err(|_| CoreError::InvalidKeyFile)?,
                    ),
                    "2.0" => {
                        let key = Zeroizing::new(
                            hex::decode(data.as_bytes()).map_err(|_| CoreError::InvalidKeyFile)?,
                        );
                        let expected = hash.as_ref().ok_or(CoreError::InvalidKeyFile)?;
                        if &Sha256::digest(&*key)[..4] != expected.as_slice() {
                            return Err(CoreError::InvalidKeyFile);
                        }
                        key
                    }
                    _ => return Err(CoreError::UnsupportedFormat),
                };
                if key.len() != 32 {
                    return Err(CoreError::InvalidKeyFile);
                }
                return Ok(Some(key));
            }
            _ => return Err(CoreError::UnsupportedFormat),
        }
    }
    Err(CoreError::ResourceLimit)
}

fn append(
    stack: &[String],
    text: &str,
    version: &mut String,
    data: &mut String,
) -> Result<(), CoreError> {
    match stack.last().map(String::as_str) {
        Some("Version") => {
            if text.len() > 32usize.saturating_sub(version.len()) {
                return Err(CoreError::ResourceLimit);
            }
            version.push_str(text);
        }
        Some("Data") => {
            if text.len() > 4096usize.saturating_sub(data.len()) {
                return Err(CoreError::ResourceLimit);
            }
            data.push_str(text);
        }
        _ if text.chars().all(char::is_whitespace) => {}
        _ => return Err(CoreError::InvalidKeyFile),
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
            assert_eq!(canonical(&bad).err(), Some(CoreError::InvalidKeyFile));
        }
        assert_eq!(
            canonical(&xml_key("3.0", &data, "")).err(),
            Some(CoreError::UnsupportedFormat)
        );
        let duplicate = "<KeyFile><Meta><Version>1.0</Version><Version>1.0</Version></Meta><Key><Data/></Key></KeyFile>";
        assert_eq!(
            canonical(duplicate.as_bytes()).err(),
            Some(CoreError::InvalidKeyFile)
        );
        assert_eq!(
            canonical(b"<!DOCTYPE KeyFile [<!ENTITY x SYSTEM 'file:///synthetic'>]><KeyFile/>")
                .err(),
            Some(CoreError::UnsupportedFormat)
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
        assert_eq!(canonical(&[]).err(), Some(CoreError::InvalidKeyFile));
        assert_eq!(
            canonical(&vec![0; MAX_KEYFILE_BYTES + 1]).err(),
            Some(CoreError::ResourceLimit)
        );
        assert_eq!(
            canonical(&xml_key("1.0", &"a".repeat(4097), "")).err(),
            Some(CoreError::ResourceLimit)
        );
        assert_eq!(
            canonical(&xml_key("1.0", &"a".repeat(MAX_XML_BYTES), "")).err(),
            Some(CoreError::ResourceLimit)
        );
    }
}
