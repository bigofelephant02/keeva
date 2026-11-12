use thiserror::Error;

use crate::{config::DatabaseVersion, db::Database, DatabaseKey};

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
            _ => Err(DatabaseSaveError::UnsupportedVersion),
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
        if self.xml_write_allocation_charge().filter(|charge| *charge <= limits.conversion_bytes).is_none() {
            return Err(DatabaseSaveError::ResourceLimit);
        }
        crate::format::kdbx4::dump_kdbx4_limited(self, &key, destination, Some(limits))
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
            DatabaseVersion::KDB(_) => Err(DatabaseSaveError::UnsupportedVersion),
            DatabaseVersion::KDB2(_) => Err(DatabaseSaveError::UnsupportedVersion),
            DatabaseVersion::KDB3(_) => Err(DatabaseSaveError::UnsupportedVersion),
            DatabaseVersion::KDB4(_) => dump_kdbx4(self, &key, destination),
        }
    }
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

    /// Attempted to save a database with an unsupported version (e.g., KDB, KDBX2, or KDBX3)
    #[error("Unsupported database version")]
    UnsupportedVersion,
}

#[cfg(test)]
mod keeplune_tests {
    use super::*;

    #[test]
    fn keeplune_limited_save_handles_xml_escaping_payload_and_compressed_boundaries() {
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
