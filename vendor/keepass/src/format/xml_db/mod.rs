//! XML (de)serialization for KeePass databases.
//!
//! This module provides types that mirror the ones in `crate::db`, but are tailored to closely fit
//! the XML structure of KeePass databases for easy `#[derive(Serialize, Deserialize)]`.
//!
//! See <https://keepass.info/help/download/KDBX_XML.xsd> for an XML schema.

pub mod custom_serde;
pub mod entry;
pub mod group;
pub mod meta;
mod protected;
pub mod tags;
pub mod times;
pub mod timestamp;
#[cfg(feature = "save_kdbx4")]
mod allocation_charge;

use serde::{Deserialize, Serialize, Serializer};

use base64::{engine::general_purpose as base64_engine, Engine as _};
use std::collections::{HashMap, HashSet};
use thiserror::Error;
use uuid::Uuid;

#[cfg(feature = "save_kdbx4")]
use zeroize::Zeroizing;

use crate::{
    crypt::ciphers::Cipher,
    db::{GroupId, Value},
    format::xml_db::{
        custom_serde::cs_opt_string, entry::UnprotectError, group::Group, meta::Meta, timestamp::Timestamp,
    },
};
#[cfg(feature = "save_kdbx4")]
use crate::{crypt::CryptographyError, db::DatabaseSaveError};

pub fn parse_xml(
    data: &[u8],
    header_attachments: &[Value<Vec<u8>>],
    inner_decryptor: &mut dyn Cipher,
) -> Result<crate::db::Database, ParseXmlError> {
    parse_xml_limited(data, header_attachments.to_vec(), inner_decryptor, None)
}

impl crate::db::Database {
    /// Prospective pinned XML-deserialization/model-conversion capacity charge.
    /// Callers must first validate XML/structural/binary bounds. Node allowances
    /// cover DTO/model containers and growth; text covers decoding/copy overlap.
    /// This is not allocator RSS, KDF or pre-decompression buffer accounting.
    pub fn xml_read_allocation_charge(xml_bytes: usize, nodes: usize, binary_bytes: usize) -> Option<usize> {
        use std::mem::size_of;
        let node = size_of::<group::GroupOrEntry>()
            .max(size_of::<crate::db::Entry>())
            .max(size_of::<crate::db::Group>());
        let per_node = node.checked_mul(4)?.checked_add(1024)?;
        nodes.checked_mul(per_node)?
            .checked_add(xml_bytes.checked_mul(8)?)?
            .checked_add(binary_bytes.checked_mul(4)?)?
            .checked_add(64 * 1024)
    }
}

pub(crate) fn parse_xml_limited(
    data: &[u8],
    header_attachments: Vec<Value<Vec<u8>>>,
    inner_decryptor: &mut dyn Cipher,
    binary_limit: Option<usize>,
) -> Result<crate::db::Database, ParseXmlError> {
    let data = protected::unprotect_xml(data, inner_decryptor)?;
    let kdbx: KeePassFile = quick_xml::de::from_reader(data.as_slice())?;
    kdbx.xml_to_db(header_attachments, binary_limit)
}

/// Errors that can occur during parsing of the inner XML database of a KDBX file
#[derive(Debug, Error)]
#[non_exhaustive]
pub enum ParseXmlError {
    /// Errors related to XML deserialization or serialization.
    #[error("Error parsing XML inside KDBX: {0}")]
    Xml(#[from] quick_xml::DeError),

    /// Errors related to unprotecting entries, such as decryption failures or unsupported
    /// encryption methods.
    #[error("Error unprotecting entry: {0}")]
    Unprotect(#[from] UnprotectError),

    /// Two attachments have the same ID, in the inner header and `Meta/Binaries` or twice in
    /// `Meta/Binaries`.
    #[error("Attachment ID {0} is used more than once")]
    DuplicateAttachmentId(usize),
}

#[cfg(feature = "save_kdbx4")]
#[allow(clippy::type_complexity)]
pub fn to_xml(
    db: &crate::db::Database,
    inner_encryptor: &mut dyn Cipher,
) -> Result<(Zeroizing<Vec<u8>>, Vec<crate::db::Value<Vec<u8>>>), DatabaseSaveError> {
    to_xml_limited(db, inner_encryptor, None)
}

#[cfg(feature = "save_kdbx4")]
#[allow(clippy::type_complexity)]
pub(crate) fn to_xml_limited(
    db: &crate::db::Database,
    inner_encryptor: &mut dyn Cipher,
    limit: Option<usize>,
) -> Result<(Zeroizing<Vec<u8>>, Vec<crate::db::Value<Vec<u8>>>), DatabaseSaveError> {
    // The file refers to attachments by their position in the inner header,
    // so the IDs must run 0..n; removing an attachment leaves a gap.
    let renumbered;
    let db = if db.has_dense_attachment_ids() {
        db
    } else {
        renumbered = db.with_dense_attachment_ids();
        &renumbered
    };
    let kdbx = KeePassFile::db_to_xml(db, inner_encryptor)?;
    let xml = serialize_xml(&kdbx, limit)?;

    drop(kdbx);

    let mut attachments: Vec<(usize, Value<Vec<u8>>)> = db
        .attachments
        .iter()
        .map(|(id, attachment)| (id.id(), attachment.data.clone()))
        .collect();

    attachments.sort_by_key(|(id, _)| *id);

    let attachments = attachments.into_iter().map(|(_, data)| data).collect();

    Ok((xml, attachments))
}

#[cfg(feature = "save_kdbx4")]
fn serialize_xml(kdbx: &KeePassFile, limit: Option<usize>) -> Result<Zeroizing<Vec<u8>>, DatabaseSaveError> {
    let xml = if let Some(limit) = limit {
        let mut buffer = crate::compression::LimitedBuffer::new(limit);
        let result = quick_xml::se::to_writer_with_root(&mut buffer, "KeePassFile", kdbx);
        if buffer.limit_hit { return Err(DatabaseSaveError::ResourceLimit); }
        result?;
        buffer.into_zeroizing()
    } else {
        let mut s = Zeroizing::new(quick_xml::se::to_string_with_root("KeePassFile", kdbx)?);
        Zeroizing::new(std::mem::take(&mut *s).into_bytes())
    };

    Ok(xml)
}

/// Limited-save attachment bytes remain borrowed from the source database.
/// Remap only the output DTO's references, never clone/renumber the model.
#[cfg(feature = "save_kdbx4")]
#[allow(clippy::type_complexity)]
pub(crate) fn to_xml_borrowed_limited<'db>(
    db: &'db crate::db::Database,
    inner_encryptor: &mut dyn Cipher,
    limit: usize,
) -> Result<(Zeroizing<Vec<u8>>, Vec<&'db Value<Vec<u8>>>), DatabaseSaveError> {
    let mut attachments: Vec<_> = db.attachments.iter()
        .map(|(id, attachment)| (id.id(), &attachment.data))
        .collect();
    attachments.sort_by_key(|(id, _)| *id);
    let mut kdbx = KeePassFile::db_to_xml(db, inner_encryptor)?;
    fn remap_entry(
        entry: &mut entry::Entry,
        attachments: &[(usize, &Value<Vec<u8>>)],
    ) -> Result<(), DatabaseSaveError> {
        for field in &mut entry.binary_fields {
            field.value.value_ref = attachments.binary_search_by_key(&field.value.value_ref, |(id, _)| *id)
                .map_err(|_| std::io::Error::new(std::io::ErrorKind::InvalidData, "Invalid attachment reference"))?;
        }
        if let Some(history) = &mut entry.history {
            for entry in &mut history.entries {
                remap_entry(entry, attachments)?;
            }
        }
        Ok(())
    }
    fn remap_group(
        group: &mut Group,
        attachments: &[(usize, &Value<Vec<u8>>)],
    ) -> Result<(), DatabaseSaveError> {
        for child in &mut group.children {
            match child {
                group::GroupOrEntry::Group(group) => remap_group(group, attachments)?,
                group::GroupOrEntry::Entry(entry) => remap_entry(entry, attachments)?,
            }
        }
        Ok(())
    }
    remap_group(&mut kdbx.root.group, &attachments)?;
    let xml = serialize_xml(&kdbx, Some(limit))?;
    Ok((xml, attachments.into_iter().map(|(_, data)| data).collect()))
}

#[derive(Debug, Serialize, Deserialize)]
#[serde(rename_all = "PascalCase")]
struct KeePassFile {
    meta: Meta,
    root: Root,
}

impl KeePassFile {
    /// Convert from XML representation, with its protected values already decrypted, to database
    /// representation.
    fn xml_to_db(
        mut self,
        header_attachments: Vec<Value<Vec<u8>>>,
        mut binary_limit: Option<usize>,
    ) -> Result<crate::db::Database, ParseXmlError> {
        let mut db = crate::db::Database::new_with_root_id(GroupId::from_uuid(self.root.group.uuid.0));

        let mut attachments = HashMap::new();

        // convert header attachments (KDBX4-style) to database attachments
        for (i, header_attachment) in header_attachments.into_iter().enumerate() {
            if let Some(remaining) = &mut binary_limit {
                *remaining = remaining.checked_sub(header_attachment.len())
                    .ok_or_else(|| UnprotectError::Io(std::io::Error::from(std::io::ErrorKind::FileTooLarge)))?;
            }
            let attachment = crate::db::Attachment {
                id: crate::db::AttachmentId::new(i),
                entries: HashSet::new(),
                data: header_attachment,
            };
            attachments.insert(attachment.id, attachment);
        }

        // convert XML attachments (KDBX3-style) to database attachments
        if let Some(binaries) = self.meta.binaries.take() {
            for binary in binaries.binaries {
                // Entries point at the pool by the ID attribute (`<Value Ref="N"/>`),
                // so the attachment has to keep that ID.
                let id = crate::db::AttachmentId::new(binary.id);
                if attachments.contains_key(&id) {
                    return Err(ParseXmlError::DuplicateAttachmentId(binary.id));
                }
                let data = binary.xml_to_db_limited(binary_limit)?;
                if let Some(remaining) = &mut binary_limit {
                    *remaining = remaining.checked_sub(data.len())
                        .ok_or_else(|| UnprotectError::Io(std::io::Error::from(std::io::ErrorKind::FileTooLarge)))?;
                }

                attachments.insert(
                    id,
                    crate::db::Attachment {
                        id,
                        entries: HashSet::new(),
                        data,
                    },
                );
            }
        }

        let custom_icons = self
            .meta
            .custom_icons
            .take()
            .map(|ci| {
                ci.icons
                    .into_iter()
                    .map(|icon| {
                        let ci: crate::db::CustomIcon = icon.into();
                        (ci.id, ci)
                    })
                    .collect()
            })
            .unwrap_or_default();

        db.meta = self.meta.into();

        db.deleted_objects = self
            .root
            .deleted_objects
            .map(|del_objs| {
                del_objs
                    .objects
                    .into_iter()
                    .map(|obj| (obj.uuid.0, obj.deletion_time.map(|ts| ts.time)))
                    .collect()
            })
            .unwrap_or_default();

        self.root
            .group
            .xml_to_db_handle(db.root_mut(), &attachments, &custom_icons)?;

        db.attachments = attachments;
        db.custom_icons = custom_icons;

        // Populate Attachment back-reference sets from the entries that refer to them, current
        // versions and history alike. Without them, removing an attachment from one version
        // would drop the data every other version and entry still uses.
        let entry_ids: Vec<crate::db::EntryId> = db.entries.keys().copied().collect();
        for entry_id in entry_ids {
            let attachment_ids = db.entry_attachment_ids(entry_id);
            db.sync_attachment_refs(entry_id, attachment_ids);
        }

        // Re-populate CustomIcon back-reference sets.
        //
        // The XML parser creates CustomIcon values with empty `entries` and `groups` sets
        // because icon data and entry/group data live in separate parts of the XML file.
        // We perform a single pass here to reconstruct all back-references from the icon
        // fields that were already set on each entry and group during xml_to_db_handle.
        let entry_ids: Vec<crate::db::EntryId> = db.entries.keys().copied().collect();
        for entry_id in entry_ids {
            // current version
            if let Some(crate::db::Icon::Custom(icon_id)) =
                db.entries.get(&entry_id).and_then(|e| e.icon.as_ref())
            {
                if let Some(icon) = db.custom_icons.get_mut(icon_id) {
                    icon.entries.insert((entry_id, None));
                }
            }

            // historical versions
            if let Some(entry) = db.entries.get(&entry_id) {
                let history_len = entry.history.as_ref().map_or(0, |h| h.entries.len());

                for i in 0..history_len {
                    #[allow(clippy::indexing_slicing)] // We just checked that the index is in bounds
                    if let Some(crate::db::Icon::Custom(icon_id)) =
                        entry.history.as_ref().and_then(|h| h.entries[i].icon.as_ref())
                    {
                        if let Some(icon) = db.custom_icons.get_mut(icon_id) {
                            icon.entries.insert((entry_id, Some(i)));
                        }
                    }
                }
            }
        }

        let group_ids: Vec<crate::db::GroupId> = db.groups.keys().copied().collect();
        for group_id in group_ids {
            if let Some(crate::db::Icon::Custom(icon_id)) =
                db.groups.get(&group_id).and_then(|g| g.icon.as_ref())
            {
                if let Some(icon) = db.custom_icons.get_mut(icon_id) {
                    icon.groups.insert(group_id);
                }
            }
        }

        Ok(db)
    }

    /// Convert from database representation to XML representation.
    #[cfg(feature = "save_kdbx4")]
    fn db_to_xml(db: &crate::db::Database, inner_cipher: &mut dyn Cipher) -> Result<Self, CryptographyError> {
        use crate::format::xml_db::meta::Icon;

        let write_quality_check = !matches!(db.config.version, crate::config::DatabaseVersion::KDB4(0));
        let group = Group::db_to_xml(db.root(), inner_cipher, write_quality_check)?;

        let mut meta: Meta = db.meta.clone().into();
        meta.custom_icons.get_or_insert_default().icons =
            db.custom_icons.values().cloned().map(Icon::from).collect();

        let deleted_objects = if db.deleted_objects.is_empty() {
            None
        } else {
            Some(DeletedObjects {
                objects: db
                    .deleted_objects
                    .iter()
                    .map(|(uuid, deletion_time)| DeletedObject {
                        uuid: UUID(*uuid),
                        deletion_time: deletion_time.map(Timestamp::from),
                    })
                    .collect(),
            })
        };

        Ok(KeePassFile {
            meta,
            root: Root {
                group,
                deleted_objects,
            },
        })
    }
}

/// A UUID deserialized from a Base64 string.
#[allow(clippy::upper_case_acronyms)] // Keep the name consistent with KeePass XML schema
#[derive(Debug, PartialEq, Eq, Clone, Copy)]
pub struct UUID(Uuid);

impl<'de> Deserialize<'de> for UUID {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: serde::Deserializer<'de>,
    {
        let input = String::deserialize(deserializer)?;

        let v = base64_engine::STANDARD
            .decode(input)
            .map_err(serde::de::Error::custom)?;

        let uuid = Uuid::from_slice(&v).map_err(serde::de::Error::custom)?;
        Ok(UUID(uuid))
    }
}

impl Serialize for UUID {
    fn serialize<S>(&self, serializer: S) -> Result<S::Ok, S::Error>
    where
        S: Serializer,
    {
        let b64 = base64_engine::STANDARD.encode(self.0.as_bytes());
        serializer.serialize_str(&b64)
    }
}

#[derive(Debug, Serialize, Deserialize)]
pub struct Root {
    #[serde(rename = "Group")]
    pub group: Group,

    #[serde(default, rename = "DeletedObjects")]
    pub deleted_objects: Option<DeletedObjects>,
}

#[derive(Debug, Serialize, Deserialize)]
pub struct DeletedObjects {
    #[serde(default, rename = "DeletedObject")]
    pub objects: Vec<DeletedObject>,
}

#[derive(Debug, Serialize, Deserialize)]
pub struct DeletedObject {
    #[serde(rename = "UUID")]
    uuid: UUID,

    #[serde(
        default,
        rename = "DeletionTime",
        alias = "deletion_time",
        with = "cs_opt_string"
    )]
    deletion_time: Option<Timestamp>,
}

#[allow(clippy::unwrap_used)]
#[cfg(test)]
mod tests {

    use super::*;

    #[cfg(feature = "save_kdbx4")]
    #[test]
    fn keeva_legacy_xml_gzip_binaries_share_total_budget() {
        use crate::compression::{Compression, GZipCompression};
        let compressed = GZipCompression.compress(&vec![0; 1024]).unwrap();
        let encoded = base64_engine::STANDARD.encode(compressed);
        let source = format!(
            "<KeePassFile><Meta><Binaries><Binary ID=\"0\" Compressed=\"True\">{encoded}</Binary><Binary ID=\"1\" Compressed=\"True\">{encoded}</Binary></Binaries></Meta><Root><Group><UUID>AAAAAAAAAAAAAAAAAAAAAA==</UUID><Name>Synthetic</Name></Group></Root></KeePassFile>"
        );
        for limit in [0, 1023, 2047] {
            let mut cipher = crate::config::InnerCipherConfig::Plain.get_cipher(&[]).unwrap();
            assert!(matches!(parse_xml_limited(source.as_bytes(), Vec::new(), &mut *cipher, Some(limit)),
                Err(ParseXmlError::Unprotect(UnprotectError::Io(error))) if error.kind() == std::io::ErrorKind::FileTooLarge));
        }
        let mut cipher = crate::config::InnerCipherConfig::Plain.get_cipher(&[]).unwrap();
        assert!(parse_xml_limited(source.as_bytes(), Vec::new(), &mut *cipher, Some(2048)).is_ok());
    }

    #[derive(Serialize, Deserialize)]
    struct Test<T>(T);

    #[test]
    fn keeva_parse_charge_checks_layout_growth_and_overflow() {
        use crate::db::Database;
        let base = Database::xml_read_allocation_charge(0, 0, 0).unwrap();
        assert_eq!(Database::xml_read_allocation_charge(4096, 0, 0).unwrap() - base, 4096 * 8);
        assert_eq!(Database::xml_read_allocation_charge(0, 0, 4096).unwrap() - base, 4096 * 4);
        assert!(Database::xml_read_allocation_charge(0, 1, 0).unwrap() > base + std::mem::size_of::<crate::db::Entry>());
        for (xml, nodes, binaries) in [(usize::MAX, 0, 0), (0, usize::MAX, 0), (0, 0, usize::MAX)] {
            assert!(Database::xml_read_allocation_charge(xml, nodes, binaries).is_none());
        }
    }

    #[cfg(feature = "save_kdbx4")]
    #[test]
    fn keeva_borrowed_sparse_attachments_preserve_current_history_and_source() {
        use crate::db::{Database, DatabaseSaveError, Kdbx4SaveLimits, AttachmentId};
        let mut db = Database::new();
        db.config.kdf_config = crate::config::KdfConfig::Aes { rounds: 10 };
        let id = {
            let mut root = db.root_mut();
            let mut entry = root.add_entry();
            entry.set_protected("Title", "synthetic");
            entry.add_attachment("discard", Value::unprotected(vec![0]));
            entry.add_attachment("history-only", Value::protected(vec![1; 4096]));
            entry.add_attachment("current", Value::unprotected(vec![2; 8192]));
            entry.add_attachment("shared", Value::protected(vec![3; 1024]));
            let mut previous = (*entry).clone();
            previous.attachments.remove("discard");
            previous.attachments.remove("current");
            entry.attachments.remove("discard");
            entry.attachments.remove("history-only");
            entry.history.get_or_insert_default().append_entry(previous);
            entry.id()
        };
        assert_eq!(db.remove_unused_attachments(), 1);
        assert!(!db.has_dense_attachment_ids());
        let before_charge = db.heap_allocation_charge().unwrap();
        let inner_key = vec![7; db.config.inner_cipher_config.get_key_size()];
        let cipher = || db.config.inner_cipher_config.get_cipher(&inner_key).unwrap();
        let legacy = to_xml_limited(&db, &mut *cipher(), Some(1 << 20)).unwrap();
        let (xml, attachments) = to_xml_borrowed_limited(&db, &mut *cipher(), 1 << 20).unwrap();
        assert!(xml == legacy.0);
        assert_eq!(attachments.len(), 3);
        for (index, data) in attachments.iter().enumerate() {
            let original = &db.attachments[&AttachmentId::new(index + 1)].data;
            assert!(std::ptr::eq(*data, original));
            assert!(data.get() == legacy.1[index].get());
            assert_eq!(data.is_protected(), legacy.1[index].is_protected());
        }
        assert_eq!(db.heap_allocation_charge().unwrap(), before_charge);
        assert_eq!(db.entry(id).unwrap().attachments["current"].id(), 2);
        assert_eq!(db.entry(id).unwrap().historical(0).unwrap().attachments["history-only"].id(), 1);
        assert!(matches!(to_xml_borrowed_limited(&db, &mut *cipher(), 1), Err(DatabaseSaveError::ResourceLimit)));
        drop(attachments);
        let mut output = Vec::new();
        db.save_kdbx4_limited(&mut output, crate::DatabaseKey::new().with_password("synthetic-only"),
            Kdbx4SaveLimits { conversion_bytes: 1 << 20, xml_bytes: 1 << 20, payload_bytes: 1 << 20, compressed_bytes: 1 << 20 }).unwrap();
        let reopened = Database::parse(&output, crate::DatabaseKey::new().with_password("synthetic-only")).unwrap();
        let current = reopened.entry(id).unwrap();
        assert!(current.attachment_by_name("current").unwrap().data.get() == &vec![2; 8192]);
        let history = current.historical(0).unwrap();
        assert!(history.attachment_by_name("history-only").unwrap().data.get() == &vec![1; 4096]);
        assert_eq!(reopened.num_attachments(), 3);
        assert_eq!(current.attachments["shared"], history.attachments["shared"]);
        db.entry_mut(id).unwrap().attachments.insert("dangling".to_string(), AttachmentId::new(99));
        let mut cipher = db.config.inner_cipher_config.get_cipher(&inner_key).unwrap();
        assert!(matches!(to_xml_borrowed_limited(&db, &mut *cipher, 1 << 20),
            Err(DatabaseSaveError::Io(error)) if error.kind() == std::io::ErrorKind::InvalidData));
    }

    #[cfg(feature = "save_kdbx4")]
    #[test]
    fn custom_icon_fallback_roundtrips_group_entry_and_history_without_inventing_defaults() {
        use crate::db::Database;
        for fallback in [None, Some(0), Some(23)] {
            let mut db = Database::new();
            let group_id = db.root_mut().add_group().id();
            let custom_id = {
                let mut group = db.group_mut(group_id).unwrap();
                if let Some(i) = fallback { group.set_icon_builtin(i); }
                group.set_icon_custom_new(vec![1, 2, 3]).id()
            };
            let entry_id = {
                let mut group = db.group_mut(group_id).unwrap();
                let mut entry = group.add_entry();
                if let Some(i) = fallback { entry.set_icon_builtin(i); }
                entry.set_icon_custom(custom_id).unwrap();
                let previous = (*entry).clone();
                entry.history.get_or_insert_default().append_entry(previous);
                entry.id()
            };
            let cipher = || crate::config::InnerCipherConfig::Plain.get_cipher(&[]).unwrap();
            let before = KeePassFile::db_to_xml(&db, &mut *cipher()).unwrap();
            fn verify(group: &Group, fallback: Option<usize>) {
                assert_eq!(group.icon_id, fallback);
                assert!(group.custom_icon_uuid.is_some(), "custom group icon was lost");
                let entry = group.children.iter().find_map(|child| match child {
                    group::GroupOrEntry::Entry(entry) => Some(entry), _ => None }).unwrap();
                assert_eq!(entry.icon_id, fallback);
                assert!(entry.custom_icon_uuid.is_some(), "custom entry icon was lost");
                let history = &entry.history.as_ref().unwrap().entries[0];
                assert_eq!(history.icon_id, fallback);
                assert!(history.custom_icon_uuid.is_some(), "custom history icon was lost");
            }
            let child = before.root.group.children.iter().find_map(|child| match child {
                group::GroupOrEntry::Group(group) => Some(group), _ => None }).unwrap();
            verify(child, fallback);
            let xml = serialize_xml(&before, None).unwrap();
            let parsed = parse_xml(&xml, &[], &mut *cipher()).unwrap();
            assert_eq!(parsed.group(group_id).unwrap().custom_icon_fallback, fallback);
            assert_eq!(parsed.entry(entry_id).unwrap().custom_icon_fallback, fallback);
            let after = KeePassFile::db_to_xml(&parsed, &mut *cipher()).unwrap();
            let child = after.root.group.children.iter().find_map(|child| match child {
                group::GroupOrEntry::Group(group) => Some(group), _ => None }).unwrap();
            verify(child, fallback);
            // Explicit built-ins remain built-ins; removing custom icons does
            // not leave hidden stale fallback values for future icon changes.
            let mut parsed = parsed;
            parsed.group_mut(group_id).unwrap().set_icon_builtin(48);
            parsed.entry_mut(entry_id).unwrap().set_icon_none();
            assert_eq!(parsed.group(group_id).unwrap().custom_icon_fallback, None);
            assert_eq!(parsed.entry(entry_id).unwrap().custom_icon_fallback, None);
            let normalized = KeePassFile::db_to_xml(&parsed, &mut *cipher()).unwrap();
            let child = normalized.root.group.children.iter().find_map(|child| match child {
                group::GroupOrEntry::Group(group) => Some(group), _ => None }).unwrap();
            assert_eq!(child.icon_id, Some(48));
            assert!(child.custom_icon_uuid.is_none());
        }
    }

    #[test]
    fn test_deserialize_uuid() {
        let uuid_str = "AAECAwQFBgcICQoLDA0ODw==";
        let uuid: UUID = quick_xml::de::from_str(uuid_str).unwrap();
        assert_eq!(
            uuid.0.as_bytes(),
            &[0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x0e, 0x0f]
        );
    }

    #[test]
    fn test_serialize_uuid() {
        let uuid = UUID(Uuid::from_bytes([
            0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x0e, 0x0f,
        ]));
        let serialized = quick_xml::se::to_string(&Test(uuid)).unwrap();
        assert_eq!(serialized, "<Test>AAECAwQFBgcICQoLDA0ODw==</Test>");
    }

    #[test]
    fn test_serialize_deleted_object_deletion_time() {
        let deleted_object = DeletedObject {
            uuid: UUID(Uuid::nil()),
            deletion_time: Some(Timestamp::new_iso8601(
                chrono::NaiveDateTime::parse_from_str("2026-08-15T12:34:56", "%Y-%m-%dT%H:%M:%S").unwrap(),
            )),
        };

        let serialized = quick_xml::se::to_string_with_root("DeletedObject", &deleted_object).unwrap();

        assert!(serialized.contains("<DeletionTime>"));
        assert!(!serialized.contains("<deletion_time>"));
    }

    fn parse_binaries(
        binaries: &str,
        header_attachments: &[Value<Vec<u8>>],
    ) -> Result<crate::db::Database, ParseXmlError> {
        let xml = format!(
            "<KeePassFile><Meta><Binaries>{binaries}</Binaries></Meta><Root><Group>\
             <UUID>tP/vJ/3uSHyomfPZ4dXVlg==</UUID><Name></Name></Group></Root></KeePassFile>"
        );
        let mut cipher = crate::config::InnerCipherConfig::Plain.get_cipher(&[]).unwrap();
        parse_xml(xml.as_bytes(), header_attachments, &mut *cipher)
    }

    #[test]
    fn attachment_ids_are_unique() {
        let header = [Value::unprotected(b"header".to_vec())];

        // "eG1s" is "xml"
        let res = parse_binaries(r#"<Binary ID="0">eG1s</Binary>"#, &header);
        assert!(matches!(res, Err(ParseXmlError::DuplicateAttachmentId(0))));

        let res = parse_binaries(r#"<Binary ID="1">eG1s</Binary><Binary ID="1">eG1s</Binary>"#, &[]);
        assert!(matches!(res, Err(ParseXmlError::DuplicateAttachmentId(1))));

        // Duplicate IDs are rejected before trying to decode the duplicate payload.
        let res = parse_binaries(r#"<Binary ID="1">eG1s</Binary><Binary ID="1">@@@</Binary>"#, &[]);
        assert!(matches!(res, Err(ParseXmlError::DuplicateAttachmentId(1))));

        let db = parse_binaries(r#"<Binary ID="1">eG1s</Binary>"#, &header).unwrap();
        let data = |id| {
            db.attachments
                .get(&crate::db::AttachmentId::new(id))
                .map(|a| a.data.get().clone())
        };
        assert_eq!(data(0), Some(b"header".to_vec()));
        assert_eq!(data(1), Some(b"xml".to_vec()));
    }

    /// The protected values of a file are encrypted with one key stream, in the order they have in
    /// the document. pykeepass adds new fields to the end of `<Entry>`, after `<History>`.
    #[test]
    fn protected_values_are_decrypted_in_document_order() {
        let cipher = || {
            crate::config::InnerCipherConfig::ChaCha20
                .get_cipher(b"key")
                .unwrap()
        };

        let mut encryptor = cipher();
        // decrypting and encrypting are the same for a stream cipher
        let mut protect =
            |value: &str| base64_engine::STANDARD.encode(&*encryptor.decrypt(value.as_bytes()).unwrap());

        let xml = format!(
            r#"<KeePassFile><Meta></Meta><Root><Group>
                <UUID>tP/vJ/3uSHyomfPZ4dXVlg==</UUID><Name></Name>
                <Entry>
                    <UUID>AAECAwQFBgcICQoLDA0ODw==</UUID>
                    <String><Key>PIN</Key><Value Protected="True">{}</Value></String>
                    <History><Entry>
                        <UUID>AAECAwQFBgcICQoLDA0ODw==</UUID>
                        <String><Key>Password</Key><Value Protected="True">{}</Value></String>
                    </Entry></History>
                    <String><Key>Empty</Key><Value Protected="True"/></String>
                    <Unknown Protected="True">{}</Unknown>
                    <String><Key>Password</Key><Value Protected="True">{}</Value></String>
                </Entry>
            </Group></Root></KeePassFile>"#,
            protect("1234"),
            protect("old password"),
            protect("not read"),
            protect("new password"),
        );

        // with and without a byte order mark
        for xml in [xml.clone(), format!("\u{feff}{xml}")] {
            let db = parse_xml(xml.as_bytes(), &[], &mut *cipher()).unwrap();
            let entry = db.entries.values().next().unwrap();

            assert_eq!(entry.get("PIN"), Some("1234"));
            assert_eq!(entry.get("Empty"), Some(""));
            assert_eq!(entry.get("Password"), Some("new password"));
            assert!(entry.fields.get("Password").unwrap().is_protected());

            let old = entry.history.as_ref().unwrap().entries.first().unwrap();
            assert_eq!(old.get("Password"), Some("old password"));
        }
    }

    #[test]
    fn test_deserialize_legacy_deleted_object_deletion_time() {
        let deleted_object: DeletedObject = quick_xml::de::from_str(
            "<DeletedObject><UUID>AAAAAAAAAAAAAAAAAAAAAA==</UUID><deletion_time>2026-08-15T12:34:56Z</deletion_time></DeletedObject>",
        )
        .unwrap();

        assert!(deleted_object.deletion_time.is_some());
    }

    #[cfg(feature = "save_kdbx4")]
    #[test]
    fn test_serialize_deletion_time_mode() {
        let xml = r#"<KeePassFile>
            <Meta></Meta>
            <Root>
               <Group><UUID>tP/vJ/3uSHyomfPZ4dXVlg==</UUID><Name></Name></Group>
               <DeletedObjects>
                   <DeletedObject>
                       <UUID>30lsaI9KSYefuJb0PHSRiw==</UUID>
                       <DeletionTime>io8Y4g4AAAA=</DeletionTime>
                   </DeletedObject>
               </DeletedObjects>
            </Root>
        </KeePassFile>"#;
        let mut cipher = crate::config::InnerCipherConfig::Plain.get_cipher(&[]).unwrap();
        let db = parse_xml(xml.as_bytes(), &[], &mut *cipher).unwrap();
        let kdbx = KeePassFile::db_to_xml(&db, &mut *cipher).unwrap();
        let xml = quick_xml::se::to_string_with_root("DeletedObjects", &kdbx.root.deleted_objects).unwrap();
        assert!(xml.contains("<DeletionTime>io8Y4g4AAAA=</DeletionTime>"));
    }
}
