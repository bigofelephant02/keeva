use std::{collections::HashMap, mem};

use thiserror::Error;

use crate::{
    config::DatabaseVersion,
    db::{AttachmentId, Database, Entry},
    DatabaseKey, CURRENT_TARGET_DATABASE_VERSION,
};

/// Opt-in serialized limits and prospective conversion charge. These are not
/// allocator/RSS accounting; callers must separately admit KDFs and stage memory.
#[derive(Clone, Copy)]
pub struct Kdbx4SaveLimits {
    /// Prospective pinned XML conversion charge, checked before KDF/output/DTO.
    pub conversion_bytes: usize,
    /// UTF-8 serialized XML, including escaping and protected-value base64.
    pub xml_bytes: usize,
    /// Complete uncompressed inner header, attachments and XML.
    pub payload_bytes: usize,
    /// Compressed bytes supplied to the unchanged outer cipher.
    pub compressed_bytes: usize,
}

impl Database {
    /// Upgrades the database to the current format version supported for saving.
    pub fn upgrade(&mut self) -> Result<(), DatabaseUpgradeError> {
        let can_upgrade = match (&self.config.version, &CURRENT_TARGET_DATABASE_VERSION) {
            (DatabaseVersion::KDB4(current), DatabaseVersion::KDB4(target)) => current < target,
            _ => false,
        };

        if can_upgrade {
            self.config.version = CURRENT_TARGET_DATABASE_VERSION;
            return Ok(());
        }

        if self.config.version == CURRENT_TARGET_DATABASE_VERSION {
            return Ok(());
        }

        Err(DatabaseUpgradeError {
            from_version: self.config.version.clone(),
            to_version: CURRENT_TARGET_DATABASE_VERSION,
        })
    }

    /// Checks a limited-save round trip against the complete persisted model.
    ///
    /// The writer orders the binary pool by its in-memory IDs. KDBX stores
    /// positions in that pool. The reader also derives historical parents
    /// and reverse references from the serialized forward references.
    pub fn kdbx4_roundtrip_matches(mut self, decoded: &Self) -> bool {
        fn remap(entry: &mut Entry, ids: &HashMap<AttachmentId, AttachmentId>) -> bool {
            for id in entry.attachments.values_mut() {
                let Some(mapped) = ids.get(id) else {
                    return false;
                };
                *id = *mapped;
            }
            true
        }

        let mut ordered: Vec<_> = self.attachments.keys().copied().collect();
        ordered.sort_unstable_by_key(AttachmentId::id);
        let positions: HashMap<_, _> = ordered
            .into_iter()
            .enumerate()
            .map(|(position, id)| (id, AttachmentId::new(position)))
            .collect();
        for (id, mut binary) in mem::take(&mut self.attachments) {
            binary.id = positions[&id];
            self.attachments.insert(binary.id, binary);
        }

        for entry in self.entries.values_mut() {
            if !remap(entry, &positions) {
                return false;
            }
            if let Some(history) = &mut entry.history {
                for version in &mut history.entries {
                    version.parent = entry.parent;
                    if !remap(version, &positions) {
                        return false;
                    }
                }
            }
        }

        self.config == decoded.config
            && self.meta == decoded.meta
            && self.root == decoded.root
            && self.entries == decoded.entries
            && self.groups == decoded.groups
            && self.deleted_objects == decoded.deleted_objects
            && self.attachments.len() == decoded.attachments.len()
            && self.attachments.iter().all(|(id, a)| {
                decoded
                    .attachments
                    .get(id)
                    .is_some_and(|b| a.id == b.id && a.data == b.data)
            })
            && self.custom_icons.len() == decoded.custom_icons.len()
            && self.custom_icons.iter().all(|(id, a)| {
                decoded.custom_icons.get(id).is_some_and(|b| {
                    a.id == b.id
                        && a.name == b.name
                        && a.last_modification_time == b.last_modification_time
                        && a.data == b.data
                })
            })
    }

    /// Checks whether the configured KDBX version can represent this model.
    pub fn validate_kdbx4_write_version(&self) -> Result<(), DatabaseSaveError> {
        use crate::db::{CustomDataItem, Entry};
        use std::collections::HashMap;

        fn timestamped(items: &HashMap<String, CustomDataItem>) -> bool {
            items.values().any(|item| item.last_modification_time.is_some())
        }

        fn entry_requires_41(entry: &Entry) -> bool {
            !entry.quality_check
                || timestamped(&entry.custom_data)
                || entry.history.as_ref().is_some_and(|history| {
                    history.get_entries().iter().any(entry_requires_41)
                })
        }

        match self.config.version {
            DatabaseVersion::KDB4(1) => Ok(()),
            DatabaseVersion::KDB4(0)
                if !timestamped(&self.meta.custom_data)
                    && !self.groups.values().any(|group| {
                        !group.tags.is_empty() || timestamped(&group.custom_data)
                    })
                    && !self.entries.values().any(entry_requires_41)
                    && !self.custom_icons.values().any(|icon| {
                        icon.name.is_some() || icon.last_modification_time.is_some()
                    }) => Ok(()),
            _ => Err(DatabaseSaveError::UnsupportedVersion(self.config.version.clone())),
        }
    }

    /// Saves KDBX 4.0 or 4.1 with bounded XML/payload/compression buffers. Errors may
    /// leave a partial destination; use a staging writer, never an original file.
    pub fn save_kdbx4_limited(
        &self,
        destination: &mut dyn std::io::Write,
        key: DatabaseKey,
        limits: Kdbx4SaveLimits,
    ) -> Result<(), DatabaseSaveError> {
        self.save_kdbx4_limited_with_key(destination, key, limits).map(|_| ())
    }

    /// Saves KDBX 4.0 or 4.1 with bounded buffers and returns the derived KDF output
    /// for in-session roundtrip and readback verification.
    pub fn save_kdbx4_limited_with_key(
        &self,
        destination: &mut dyn std::io::Write,
        key: DatabaseKey,
        limits: Kdbx4SaveLimits,
    ) -> Result<crate::format::kdbx4::Kdbx4TransformedKey, DatabaseSaveError> {
        if self.xml_write_allocation_charge().filter(|charge| *charge <= limits.conversion_bytes).is_none() {
            return Err(DatabaseSaveError::ResourceLimit);
        }
        crate::format::kdbx4::dump_kdbx4_limited_with_key(self, &key, destination, Some(limits))
            .map_err(|error| match error {
                DatabaseSaveError::Io(ref io) if io.kind() == std::io::ErrorKind::FileTooLarge =>
                    DatabaseSaveError::ResourceLimit,
                other => other,
            })
    }
    /// Saves the database to the given destination, using the provided key for encryption.
    pub fn save(
        &self,
        destination: &mut dyn std::io::Write,
        key: DatabaseKey,
    ) -> Result<(), DatabaseSaveError> {
        use crate::format::kdbx4::dump_kdbx4;

        match self.config.version {
            DatabaseVersion::KDB(_) => Err(DatabaseSaveError::UnsupportedVersion(self.config.version.clone())),
            DatabaseVersion::KDB2(_) => Err(DatabaseSaveError::UnsupportedVersion(self.config.version.clone())),
            DatabaseVersion::KDB3(_) => Err(DatabaseSaveError::UnsupportedVersion(self.config.version.clone())),
            DatabaseVersion::KDB4(_) => dump_kdbx4(self, &key, destination),
        }
    }
}

/// Error returned when a database cannot be upgraded to the current version.
#[derive(Debug, Error, PartialEq, Eq)]
#[error("Upgrading database from {from_version} to {to_version} is not supported")]
pub struct DatabaseUpgradeError {
    /// Version of the database before the attempted upgrade.
    pub from_version: DatabaseVersion,

    /// Version to which the database would have been upgraded.
    pub to_version: DatabaseVersion,
}

/// Errors that can occur during saving of the database to a KDBX file
#[derive(Debug, Error)]
#[non_exhaustive]
pub enum DatabaseSaveError {
    /// An opt-in intermediate serialization/allocation limit was exceeded.
    #[error("Save resource limit")]
    ResourceLimit,
    /// I/O errors that can occur while writing the database to the destination, such as file system errors
    #[error(transparent)]
    Io(#[from] std::io::Error),

    /// Errors related to XML serialization of the database
    #[error(transparent)]
    Serialization(#[from] quick_xml::SeError),

    /// Errors related to database key operations
    #[error(transparent)]
    Key(#[from] crate::key::DatabaseKeyError),

    /// Errors related to encryption operations
    #[error(transparent)]
    Cryptography(#[from] crate::crypt::CryptographyError),

    /// Errors related to random number generation
    #[error(transparent)]
    Random(#[from] getrandom::Error),

    /// Attempted to save a database with an unsupported version.
    #[error(
        "Saving database version {0} is not supported; call Database::upgrade before saving it as {CURRENT_TARGET_DATABASE_VERSION}"
    )]
    UnsupportedVersion(DatabaseVersion),
}

#[cfg(test)]
#[allow(clippy::unwrap_used)]
mod tests {
    use super::*;

    #[test]
    fn unsupported_version_error_suggests_kdbx41_upgrade() {
        let mut db = Database::new();
        db.config.version = DatabaseVersion::KDB4(0);
        // Keeva supports clean 4.0 models; group tags require upgrading to 4.1.
        db.root_mut().tags.push("v41".into());

        let error = db
            .save(&mut Vec::new(), DatabaseKey::new().with_password("synthetic-only"))
            .unwrap_err();

        assert_eq!(
            error.to_string(),
            "Saving database version KDBX4.0 is not supported; call Database::upgrade before saving it as KDBX4.1"
        );
    }

    #[test]
    fn kdbx40_database_can_be_upgraded_and_saved() {
        let mut db = Database::new();
        db.config.version = DatabaseVersion::KDB4(0);
        let key = DatabaseKey::new().with_password("synthetic-only");
        let mut output = Vec::new();

        db.upgrade().unwrap();
        db.save(&mut output, key.clone()).unwrap();

        let reopened = Database::open(&mut output.as_slice(), key).unwrap();
        assert_eq!(reopened.config.version, CURRENT_TARGET_DATABASE_VERSION);
        assert_eq!(db.config.version, CURRENT_TARGET_DATABASE_VERSION);
    }

    #[test]
    fn upgrade_does_not_downgrade_a_newer_database() {
        let mut db = Database::new();
        db.config.version = DatabaseVersion::KDB4(2);

        let error = db.upgrade().unwrap_err();

        assert_eq!(error.from_version, DatabaseVersion::KDB4(2));
        assert_eq!(error.to_version, CURRENT_TARGET_DATABASE_VERSION);
        assert_eq!(db.config.version, DatabaseVersion::KDB4(2));
    }

    #[test]
    fn upgrading_current_database_is_a_noop() {
        let mut db = Database::new();

        db.upgrade().unwrap();

        assert_eq!(db.config.version, CURRENT_TARGET_DATABASE_VERSION);
    }

    #[test]
    fn upgrade_does_not_convert_older_major_versions() {
        let mut db = Database::new();
        db.config.version = DatabaseVersion::KDB3(1);

        let error = db.upgrade().unwrap_err();

        assert_eq!(error.from_version, DatabaseVersion::KDB3(1));
        assert_eq!(error.to_version, CURRENT_TARGET_DATABASE_VERSION);
        assert_eq!(db.config.version, DatabaseVersion::KDB3(1));
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used)]
mod keeva_tests {
    use super::*;

    #[test]
    fn keeva_limited_save_handles_xml_escaping_payload_and_compressed_boundaries() {
        let mut db = Database::new();
        db.config.kdf_config = crate::config::KdfConfig::Aes { rounds: 10 };
        {
            let mut root = db.root_mut();
            let mut entry = root.add_entry();
            entry.set_unprotected("Title", "<&>\"中".repeat(100));
            entry.add_attachment("synthetic.bin", crate::db::Value::protected(vec![7; 16384]));
        }
        let inner_key = vec![0; db.config.inner_cipher_config.get_key_size()];
        let xml = |limit| {
            let mut cipher = db.config.inner_cipher_config.get_cipher(&inner_key).unwrap();
            crate::format::xml_db::to_xml_limited(&db, &mut *cipher, limit)
        };
        let expected = xml(None).unwrap().0;
        let bounded = xml(Some(expected.len())).unwrap().0;
        assert_eq!(bounded, expected);
        assert!(bounded.capacity() <= expected.len());
        assert!(matches!(xml(Some(expected.len() - 1)), Err(DatabaseSaveError::ResourceLimit)));
        let maximum = Kdbx4SaveLimits { conversion_bytes: 1 << 20, xml_bytes: 1 << 20, payload_bytes: 1 << 20, compressed_bytes: 1 << 20 };
        let key = || DatabaseKey::new().with_password("synthetic-only");
        let charge = db.xml_write_allocation_charge().unwrap();
        let mut refused = Vec::new();
        assert!(matches!(db.save_kdbx4_limited(&mut refused, key(), Kdbx4SaveLimits {
            conversion_bytes: charge - 1, ..maximum
        }), Err(DatabaseSaveError::ResourceLimit)));
        assert!(refused.is_empty()); // Refuse before outer header/KDF/DTO.
        db.save_kdbx4_limited(&mut Vec::new(), key(), Kdbx4SaveLimits {
            conversion_bytes: charge, ..maximum
        }).unwrap();
        let mut output = Vec::new();
        db.save_kdbx4_limited(&mut output, key(), maximum).unwrap();
        let reopened = Database::parse(&output, key()).unwrap();
        assert_eq!(reopened.num_entries(), 1);
        for limits in [
            Kdbx4SaveLimits { xml_bytes: 1, ..maximum },
            Kdbx4SaveLimits { payload_bytes: 1, ..maximum },
            Kdbx4SaveLimits { compressed_bytes: 1, ..maximum },
        ] {
            let mut staging = Vec::new();
            assert!(matches!(db.save_kdbx4_limited(&mut staging, key(), limits), Err(DatabaseSaveError::ResourceLimit)));
        }
        // The opt-in limits do not change the legacy save API.
        db.save(&mut Vec::new(), key()).unwrap();
    }
}
