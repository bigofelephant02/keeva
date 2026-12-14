//! Validate the authenticated, bounded payload before allocating codec models.
use super::{
    CoreError,
    writer::{WriteRestriction, eligibility::Audit},
};
use quick_xml::{
    Reader,
    events::{BytesStart, Event},
};

pub(super) const MAX_PAYLOAD_BYTES: usize = 32 * 1024 * 1024;
// Binaries share the authenticated payload envelope; this is not a separate
// per-attachment policy and never replaces KDBX HistoryMaxSize.
pub(super) const MAX_BINARY_BYTES: usize = MAX_PAYLOAD_BYTES;
const MAX_BINARIES: usize = 1024;
pub(super) const MAX_XML_BYTES: usize = 24 * 1024 * 1024;
const MAX_DEPTH: usize = 256;
const MAX_NODES: usize = 100_000;
const MAX_EVENTS: usize = 400_000;
const MAX_TEXT_BYTES: usize = 1024 * 1024;
const MAX_ATTRIBUTES: usize = 32;
const MAX_ATTRIBUTE_BYTES: usize = 4096;

#[cfg(test)]
pub(super) fn validate(data: &[u8]) -> Result<(), CoreError> {
    assess(data, false).map(|_| ())
}

pub(super) struct Assessment {
    pub(super) charge: usize,
    pub(super) restriction: Option<WriteRestriction>,
}

pub(super) fn assess(data: &[u8], certify: bool) -> Result<Assessment, CoreError> {
    let (xml, binary_bytes, binaries) = inner_parts(data)?;
    let mut audit = certify.then(|| Audit::new(binaries));
    let stats = xml_stats(xml, audit.as_mut())?;
    // Bound decoded legacy gzip binaries, rather than their base64 representation.
    let binary_bytes = if stats.legacy_binaries {
        MAX_BINARY_BYTES
    } else {
        binary_bytes
    };
    let charge =
        keepass::Database::xml_read_allocation_charge(xml.len(), stats.nodes, binary_bytes)
            .ok_or(CoreError::ResourceLimit)?;
    Ok(Assessment {
        charge,
        restriction: audit.and_then(Audit::finish),
    })
}

#[cfg(test)]
fn validation_charge(data: &[u8]) -> Result<usize, CoreError> {
    assess(data, false).map(|result| result.charge)
}

fn inner_parts(data: &[u8]) -> Result<(&[u8], usize, usize), CoreError> {
    if data.len() > MAX_PAYLOAD_BYTES {
        return Err(CoreError::ResourceLimit);
    }
    let mut cursor = data;
    let mut seen_stream = false;
    let mut seen_key = false;
    let mut binary_bytes = 0usize;
    let mut binaries = 0;
    for _ in 0..MAX_BINARIES + 3 {
        let header = cursor.get(..5).ok_or(CoreError::InvalidDatabase)?;
        let kind = header[0];
        let length = u32::from_le_bytes(
            header[1..]
                .try_into()
                .map_err(|_| CoreError::InvalidDatabase)?,
        ) as usize;
        cursor = &cursor[5..];
        let value = cursor.get(..length).ok_or(CoreError::InvalidDatabase)?;
        cursor = &cursor[length..];
        match kind {
            0 => {
                if !value.is_empty() || !seen_stream || !seen_key {
                    return Err(CoreError::InvalidDatabase);
                }
                return Ok((cursor, binary_bytes, binaries));
            }
            1 if !seen_stream && value.len() == 4 => {
                seen_stream = true;
            }
            2 if !seen_key && value.len() <= 64 => {
                seen_key = true;
            }
            3 => {
                let (&flags, bytes) = value.split_first().ok_or(CoreError::InvalidDatabase)?;
                if flags & !1 != 0 {
                    return Err(CoreError::UnsupportedFormat);
                }
                binaries += 1;
                binary_bytes = binary_bytes
                    .checked_add(bytes.len())
                    .ok_or(CoreError::ResourceLimit)?;
                if binaries > MAX_BINARIES || binary_bytes > MAX_BINARY_BYTES {
                    return Err(CoreError::ResourceLimit);
                }
            }
            1 | 2 => return Err(CoreError::InvalidDatabase),
            _ => return Err(CoreError::UnsupportedFormat),
        }
    }
    Err(CoreError::ResourceLimit)
}

fn element(tag: &BytesStart<'_>, mut audit: Option<&mut Audit>) -> Result<(), CoreError> {
    if tag.name().as_ref().len() > 128 {
        return Err(CoreError::ResourceLimit);
    }
    if let Some(audit) = &mut audit {
        audit.start(tag.name().as_ref().as_bytes());
    }
    for (index, attribute) in tag.attributes().enumerate() {
        if index >= MAX_ATTRIBUTES {
            return Err(CoreError::ResourceLimit);
        }
        let attribute = attribute.map_err(|_| CoreError::InvalidDatabase)?;
        if attribute.key.as_ref().len() > 128 || attribute.value.len() > MAX_ATTRIBUTE_BYTES {
            return Err(CoreError::ResourceLimit);
        }
        if let Some(audit) = &mut audit {
            audit.attribute(&attribute);
        }
    }
    Ok(())
}

#[cfg(test)]
fn xml(data: &[u8]) -> Result<(), CoreError> {
    xml_stats(data, None).map(|_| ())
}
struct XmlStats {
    nodes: usize,
    legacy_binaries: bool,
}
fn xml_stats(data: &[u8], mut audit: Option<&mut Audit>) -> Result<XmlStats, CoreError> {
    if data.len() > MAX_XML_BYTES {
        return Err(CoreError::ResourceLimit);
    }
    std::str::from_utf8(data).map_err(|_| CoreError::InvalidDatabase)?;
    let mut reader = Reader::from_reader(data);
    let mut text_bytes = Vec::<usize>::new();
    let mut nodes = 0;
    let mut root_seen = false;
    let mut binaries_depths = Vec::new();
    let mut legacy_binaries = false;
    for _ in 0..MAX_EVENTS {
        let event = reader
            .read_event()
            .map_err(|_| CoreError::InvalidDatabase)?;
        let empty = matches!(&event, Event::Empty(_));
        match event {
            Event::Start(tag) | Event::Empty(tag) => {
                nodes += 1;
                if nodes > MAX_NODES || text_bytes.len() >= MAX_DEPTH {
                    return Err(CoreError::ResourceLimit);
                }
                if text_bytes.is_empty() {
                    if root_seen || tag.name().as_ref() != "KeePassFile" {
                        return Err(CoreError::InvalidDatabase);
                    }
                    root_seen = true;
                }
                if binaries_depths.last().copied() == Some(text_bytes.len())
                    && tag.local_name().as_ref() == "Binary"
                {
                    legacy_binaries = true;
                }
                element(&tag, audit.as_deref_mut())?;
                if empty {
                    if let Some(audit) = &mut audit {
                        audit.end();
                    }
                } else {
                    text_bytes.push(0);
                    if tag.local_name().as_ref() == "Binaries" {
                        binaries_depths.push(text_bytes.len());
                    }
                }
            }
            Event::End(_) => {
                if binaries_depths.last().copied() == Some(text_bytes.len()) {
                    binaries_depths.pop();
                }
                text_bytes.pop().ok_or(CoreError::InvalidDatabase)?;
                if let Some(audit) = &mut audit {
                    audit.end();
                }
            }
            Event::Text(text) => {
                count_text(&mut text_bytes, text.as_ref().as_bytes())?;
                if let Some(audit) = &mut audit {
                    audit.text(text.as_ref());
                }
            }
            Event::CData(text) => {
                count_text(&mut text_bytes, text.as_ref().as_bytes())?;
                if let Some(audit) = &mut audit {
                    audit.text(text.as_ref());
                }
            }
            Event::GeneralRef(reference) => {
                count_text(&mut text_bytes, reference.as_ref().as_bytes())?;
                if let Some(audit) = &mut audit {
                    audit.reference(&reference);
                }
            }
            Event::DocType(_) | Event::PI(_) => return Err(CoreError::UnsupportedFormat),
            Event::Decl(declaration) => {
                if root_seen || declaration.len() > MAX_ATTRIBUTE_BYTES {
                    return Err(CoreError::InvalidDatabase);
                }
                if let Some(audit) = &mut audit
                    && declaration
                        .version()
                        .map_or(true, |version| version.as_ref() != "1.0")
                {
                    audit.restriction(WriteRestriction::UnmodeledData);
                }
                if let Some(encoding) = declaration.encoding() {
                    let encoding = encoding.map_err(|_| CoreError::InvalidDatabase)?;
                    if !encoding.eq_ignore_ascii_case("utf-8") {
                        return Err(CoreError::UnsupportedFormat);
                    }
                }
            }
            Event::Comment(comment) => {
                if let Some(audit) = &mut audit {
                    audit.restriction(WriteRestriction::UnmodeledData);
                }
                if comment.len() > MAX_TEXT_BYTES {
                    return Err(CoreError::ResourceLimit);
                }
            }
            Event::Eof => {
                return if root_seen && text_bytes.is_empty() {
                    Ok(XmlStats {
                        nodes,
                        legacy_binaries,
                    })
                } else {
                    Err(CoreError::InvalidDatabase)
                };
            }
        }
    }
    Err(CoreError::ResourceLimit)
}

fn count_text(stack: &mut [usize], bytes: &[u8]) -> Result<(), CoreError> {
    if let Some(total) = stack.last_mut() {
        *total = total
            .checked_add(bytes.len())
            .ok_or(CoreError::ResourceLimit)?;
        if *total > MAX_TEXT_BYTES {
            return Err(CoreError::ResourceLimit);
        }
    } else if !bytes.iter().all(u8::is_ascii_whitespace) {
        return Err(CoreError::InvalidDatabase);
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn field(out: &mut Vec<u8>, kind: u8, bytes: &[u8]) {
        out.push(kind);
        out.extend_from_slice(&(bytes.len() as u32).to_le_bytes());
        out.extend_from_slice(bytes);
    }

    fn inner(xml: &[u8]) -> Vec<u8> {
        let mut out = vec![];
        field(&mut out, 1, &3u32.to_le_bytes());
        field(&mut out, 2, &[0; 64]);
        field(&mut out, 0, &[]);
        out.extend_from_slice(xml);
        out
    }

    #[test]
    fn parse_charges_include_binary_growth_without_confusing_entry_references() {
        for source in [
            "<KeePassFile><Meta><Binaries/></Meta></KeePassFile>",
            "<KeePassFile><Entry><Binary><Value Ref=\"0\"/></Binary></Entry></KeePassFile>",
        ] {
            assert!(validation_charge(&inner(source.as_bytes())).unwrap() < 1024 * 1024);
        }
        for source in [
            "<KeePassFile><Meta><Binaries><Binary Compressed=\"True\">AA==</Binary></Binaries></Meta></KeePassFile>",
            "<KeePassFile><Meta><Binaries><Binaries><Unknown/></Binaries><Binary/></Binaries></Meta></KeePassFile>",
            "<KeePassFile><Meta><x:Binaries xmlns:x=\"synthetic\"><x:Binary/></x:Binaries></Meta></KeePassFile>",
        ] {
            assert!(validation_charge(&inner(source.as_bytes())).unwrap() >= MAX_BINARY_BYTES * 4);
        }
        let source = b"<KeePassFile/>";
        let base = validation_charge(&inner(source)).unwrap();
        let mut with_binary = Vec::new();
        field(&mut with_binary, 1, &3u32.to_le_bytes());
        field(&mut with_binary, 2, &[0; 64]);
        let mut binary = vec![7; 4097];
        binary[0] = 1;
        field(&mut with_binary, 3, &binary);
        field(&mut with_binary, 0, &[]);
        with_binary.extend_from_slice(source);
        assert_eq!(validation_charge(&with_binary).unwrap() - base, 4096 * 4);
        assert!(
            keepass::Database::xml_read_allocation_charge(
                MAX_XML_BYTES,
                MAX_NODES,
                MAX_BINARY_BYTES
            )
            .unwrap()
                <= crate::kdbx::MAX_PARSE_BYTES
        );
    }
    #[test]
    fn valid_xml_empty_elements_cdata_and_escaped_text_pass() {
        for source in [
            "<KeePassFile/>",
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?><KeePassFile><Meta/><Root><Group>合成 &amp; &#x41; <![CDATA[only]]></Group></Root></KeePassFile>",
            "<!-- synthetic --><KeePassFile><Root attr=\"synthetic\" /></KeePassFile>",
        ] {
            assert_eq!(validate(&inner(source.as_bytes())), Ok(()));
        }
    }

    #[test]
    fn xml_depth_nodes_and_text_are_bounded_before_model_deserialization() {
        let nested = |count: usize| {
            format!(
                "<KeePassFile>{}{}</KeePassFile>",
                "<Group>".repeat(count),
                "</Group>".repeat(count)
            )
        };
        assert_eq!(xml(nested(MAX_DEPTH - 1).as_bytes()), Ok(()));
        assert_eq!(
            xml(nested(MAX_DEPTH).as_bytes()),
            Err(CoreError::ResourceLimit)
        );
        let nodes = format!(
            "<KeePassFile>{}</KeePassFile>",
            "<Entry/>".repeat(MAX_NODES)
        );
        assert_eq!(xml(nodes.as_bytes()), Err(CoreError::ResourceLimit));
        let text = format!(
            "<KeePassFile><Value>{}<![CDATA[bb]]>&amp;</Value></KeePassFile>",
            "a".repeat(MAX_TEXT_BYTES - 1)
        );
        assert_eq!(xml(text.as_bytes()), Err(CoreError::ResourceLimit));
        let attributes = (0..=MAX_ATTRIBUTES)
            .map(|n| format!(" a{n}=\"v\""))
            .collect::<String>();
        assert_eq!(
            xml(format!("<KeePassFile{attributes}/>").as_bytes()),
            Err(CoreError::ResourceLimit)
        );
        let big_attribute = format!(
            "<KeePassFile value=\"{}\"/>",
            "a".repeat(MAX_ATTRIBUTE_BYTES + 1)
        );
        assert_eq!(xml(big_attribute.as_bytes()), Err(CoreError::ResourceLimit));
    }

    #[test]
    fn dtd_processing_instructions_and_invalid_xml_are_rejected() {
        for source in [
            "<!DOCTYPE KeePassFile [<!ENTITY bomb 'x'>]><KeePassFile>&bomb;</KeePassFile>",
            "<?external href=\"synthetic\"?><KeePassFile/>",
            "<?xml version=\"1.0\" encoding=\"UTF-16\"?><KeePassFile/>",
        ] {
            assert_eq!(xml(source.as_bytes()), Err(CoreError::UnsupportedFormat));
        }
        for source in [
            "",
            "<KeePassFile>",
            "<KeePassFile></Root>",
            "<KeePassFile/><KeePassFile/>",
            "<wrong/>",
            "<KeePassFile a=\"1\" a=\"2\"/>",
            "text<KeePassFile/>",
        ] {
            assert_eq!(xml(source.as_bytes()), Err(CoreError::InvalidDatabase));
        }
        assert_eq!(xml(&[0xff]), Err(CoreError::InvalidDatabase));
    }

    #[test]
    fn inner_header_truncation_fixed_width_duplicates_and_flags_are_checked() {
        let valid = inner(b"<KeePassFile/>");
        for length in 0..valid.len() {
            assert!(validate(&valid[..length]).is_err());
        }
        for (kind, value) in [(1, vec![0; 3]), (2, vec![0; 65]), (3, vec![])] {
            let mut bad = vec![];
            field(&mut bad, kind, &value);
            bad.extend_from_slice(&valid);
            assert_eq!(validate(&bad), Err(CoreError::InvalidDatabase));
        }
        let mut bad_flags = vec![];
        field(&mut bad_flags, 3, &[0x80]);
        bad_flags.extend_from_slice(&valid);
        assert_eq!(validate(&bad_flags), Err(CoreError::UnsupportedFormat));
        let mut duplicate = vec![];
        field(&mut duplicate, 1, &3u32.to_le_bytes());
        duplicate.extend_from_slice(&valid);
        assert_eq!(validate(&duplicate), Err(CoreError::InvalidDatabase));
    }

    #[test]
    fn attachment_count_and_total_bytes_are_bounded() {
        let valid = inner(b"<KeePassFile/>");
        let mut many = vec![];
        for _ in 0..=MAX_BINARIES {
            field(&mut many, 3, &[0]);
        }
        many.extend_from_slice(&valid);
        assert_eq!(validate(&many), Err(CoreError::ResourceLimit));
        let mut large = vec![];
        field(&mut large, 3, &vec![0; MAX_BINARY_BYTES + 2]);
        large.extend_from_slice(&valid);
        assert_eq!(validate(&large), Err(CoreError::ResourceLimit));
    }
}
