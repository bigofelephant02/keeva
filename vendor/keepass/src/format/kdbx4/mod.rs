#[cfg(feature = "save_kdbx4")]
mod dump;
mod parse;

use std::fmt;

use zeroize::{Zeroize, ZeroizeOnDrop, Zeroizing};

use crate::{
    config::{CompressionConfig, InnerCipherConfig, KdfConfig, OuterCipherConfig},
    format::variant_dictionary::VariantDictionary,
};

#[cfg(feature = "save_kdbx4")]
pub(crate) use crate::format::kdbx4::dump::{dump_kdbx4, dump_kdbx4_limited_with_key};
pub(crate) use crate::format::kdbx4::parse::{
    decrypt_kdbx4, parse_kdbx4, parse_kdbx4_limited_cached,
};

pub use crate::format::kdbx4::parse::{Kdbx4InnerHeaderError, Kdbx4OpenError, Kdbx4OuterHeaderError};

/// Cached KDF output bound to an exact `(kdf_config, kdf_seed, composite_key)` triple.
/// Callers must drop this when an unlocked session locks or changes epoch.
#[derive(Clone)]
pub struct Kdbx4TransformedKey {
    kdf_config: KdfConfig,
    kdf_seed: Vec<u8>,
    composite_key: [u8; 32],
    transformed_key: [u8; 32],
}

impl Kdbx4TransformedKey {
    pub(crate) fn new(
        kdf_config: KdfConfig,
        kdf_seed: Vec<u8>,
        composite_key: [u8; 32],
        transformed_key: [u8; 32],
    ) -> Self {
        Self {
            kdf_config,
            kdf_seed,
            composite_key,
            transformed_key,
        }
    }

    pub(crate) fn matches(
        &self,
        kdf_config: &KdfConfig,
        kdf_seed: &[u8],
        composite_key: &[u8; 32],
    ) -> bool {
        if &self.kdf_config != kdf_config || self.kdf_seed.as_slice() != kdf_seed {
            return false;
        }
        let mut diff = 0_u8;
        for (a, b) in self.composite_key.iter().zip(composite_key.iter()) {
            diff |= a ^ b;
        }
        diff == 0
    }

    pub(crate) fn transformed_key_bytes(&self) -> Zeroizing<[u8; 32]> {
        Zeroizing::new(self.transformed_key)
    }
}

impl Drop for Kdbx4TransformedKey {
    fn drop(&mut self) {
        self.kdf_seed.zeroize();
        self.composite_key.zeroize();
        self.transformed_key.zeroize();
    }
}

impl fmt::Debug for Kdbx4TransformedKey {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Kdbx4TransformedKey")
            .field("kdf_config", &self.kdf_config)
            .finish_non_exhaustive()
    }
}

#[cfg(feature = "save_kdbx4")]
/// Size for a master seed in bytes
pub const HEADER_MASTER_SEED_SIZE: usize = 32;

/// Header entry denoting the end of the header
pub const HEADER_END: u8 = 0;
/// Header entry denoting a comment
pub const HEADER_COMMENT: u8 = 1;
/// A UUID specifying which cipher suite should be used to encrypt the payload
pub const HEADER_OUTER_ENCRYPTION_ID: u8 = 2;
/// First byte determines compression of payload
pub const HEADER_COMPRESSION_ID: u8 = 3;
/// Master seed for deriving the master key
pub const HEADER_MASTER_SEED: u8 = 4;
/// Initialization Vector for decrypting the payload
pub const HEADER_ENCRYPTION_IV: u8 = 7;
/// Parameters for the key derivation function
pub const HEADER_KDF_PARAMS: u8 = 11;
/// Custom data of plugins/ports.
pub const HEADER_PUBLIC_CUSTOM_DATA: u8 = 12;

/// Inner header entry denoting the end of the inner header
pub const INNER_HEADER_END: u8 = 0x00;
/// Inner header entry denoting the UUID of the inner cipher
pub const INNER_HEADER_RANDOM_STREAM_ID: u8 = 0x01;
/// Inner header entry denoting the key of the inner cipher
pub const INNER_HEADER_RANDOM_STREAM_KEY: u8 = 0x02;
/// Inner header entry denoting a binary attachment
pub const INNER_HEADER_BINARY_ATTACHMENTS: u8 = 0x03;

struct KDBX4OuterHeader {
    outer_cipher_config: OuterCipherConfig,
    compression_config: CompressionConfig,
    master_seed: Vec<u8>,
    outer_iv: Vec<u8>,
    kdf_config: KdfConfig,
    kdf_seed: Vec<u8>,
    public_custom_data: Option<VariantDictionary>,
}

#[derive(ZeroizeOnDrop)]
struct KDBX4InnerHeader {
    #[zeroize(skip)]
    inner_random_stream: InnerCipherConfig,
    inner_random_stream_key: Zeroizing<Vec<u8>>,
}

#[cfg(feature = "save_kdbx4")]
#[cfg(test)]
#[allow(clippy::unwrap_used)]
mod kdbx4_tests {
    use super::*;

    use crate::db::{fields, Value};
    use crate::format::kdbx4::dump::dump_kdbx4;
    use crate::format::DatabaseVersion;
    use crate::{
        config::{CompressionConfig, DatabaseConfig, InnerCipherConfig, KdfConfig, OuterCipherConfig},
        db::Database,
        format::KDBX4_CURRENT_MINOR_VERSION,
        key::DatabaseKey,
    };

    #[cfg(feature = "challenge_response")]
    #[test]
    fn test_with_challenge_response() {
        let mut db = Database::new();

        db.root_mut().add_entry();
        db.root_mut().add_entry();
        db.root_mut().add_entry();

        let mut password_bytes: Vec<u8> = vec![];
        let mut password: String = "".to_string();
        password_bytes.resize(40, 0);
        getrandom::fill(&mut password_bytes).unwrap();
        for random_char in password_bytes {
            password += &std::char::from_u32(u32::from(random_char)).unwrap().to_string();
        }

        let db_key = DatabaseKey::new()
            .with_password(&password)
            .with_challenge_response_key(crate::key::ChallengeResponseKey::LocalChallenge(
                "0102030405060708090a0b0c0d0e0f1011121314".to_string(),
            ));

        let mut encrypted_db = Vec::new();
        dump_kdbx4(&db, &db_key, &mut encrypted_db).unwrap();

        let decrypted_db = parse_kdbx4(&encrypted_db, &db_key).unwrap();

        assert_eq!(decrypted_db.num_entries(), 3);
    }

    fn test_with_config(config: DatabaseConfig) {
        let mut db = Database::with_config(config);

        db.root_mut().add_entry().edit(|e| {
            e.set_unprotected(fields::TITLE, "Demo Entry");
            e.set_protected(fields::PASSWORD, "secret")
        });

        db.root_mut().add_entry();
        db.root_mut().add_entry();

        let mut password_bytes: Vec<u8> = vec![];
        let mut password: String = "".to_string();
        password_bytes.resize(40, 0);
        getrandom::fill(&mut password_bytes).unwrap();
        for random_char in password_bytes {
            password += &std::char::from_u32(u32::from(random_char)).unwrap().to_string();
        }

        let db_key = DatabaseKey::new().with_password(&password);

        let mut encrypted_db = Vec::new();
        dump_kdbx4(&db, &db_key, &mut encrypted_db).unwrap();

        let decrypted_db = parse_kdbx4(&encrypted_db, &db_key).unwrap();

        assert_eq!(decrypted_db.num_entries(), 3);

        let root = decrypted_db.root();
        let entry = root.entry_by_name("Demo Entry").unwrap();
        assert_eq!(entry.get_password(), Some("secret"));
    }

    #[test]
    pub fn test_config_matrix() {
        let outer_cipher_configs = [
            OuterCipherConfig::AES256,
            OuterCipherConfig::Twofish,
            OuterCipherConfig::ChaCha20,
        ];

        let compression_configs = [CompressionConfig::None, CompressionConfig::GZip];

        let inner_cipher_configs = [
            InnerCipherConfig::Plain,
            InnerCipherConfig::Salsa20,
            InnerCipherConfig::ChaCha20,
        ];

        let kdf_configs = [
            KdfConfig::Aes { rounds: 10 },
            KdfConfig::Argon2 {
                iterations: 10,
                memory: 65536,
                parallelism: 2,
                version: argon2::Version::Version13,
            },
            KdfConfig::Argon2id {
                iterations: 10,
                memory: 65536,
                parallelism: 2,
                version: argon2::Version::Version13,
            },
        ];

        for outer_cipher_config in &outer_cipher_configs {
            for compression_config in &compression_configs {
                for inner_cipher_config in &inner_cipher_configs {
                    for kdf_config in &kdf_configs {
                        let config = DatabaseConfig {
                            version: DatabaseVersion::KDB4(KDBX4_CURRENT_MINOR_VERSION),
                            outer_cipher_config: outer_cipher_config.clone(),
                            compression_config: compression_config.clone(),
                            inner_cipher_config: inner_cipher_config.clone(),
                            kdf_config: kdf_config.clone(),
                            public_custom_data: Default::default(),
                        };

                        println!("Testing with config: {config:?}");

                        test_with_config(config);
                    }
                }
            }
        }
    }

    #[test]
    pub fn test_attachments() {
        let mut db = Database::new();

        db.root_mut().add_entry().edit(|e| {
            e.set_unprotected(fields::TITLE, "Demo entry");

            e.add_attachment("file1.txt", Value::protected(vec![0x01, 0x02, 0x03, 0x04]));
            e.add_attachment("file2.txt", Value::unprotected(vec![0x04, 0x03, 0x02, 0x01]));
        });

        let db_key = DatabaseKey::new().with_password("test");

        let mut encrypted_db = Vec::new();
        dump_kdbx4(&db, &db_key, &mut encrypted_db).unwrap();

        let decrypted_db = parse_kdbx4(&encrypted_db, &db_key).unwrap();

        assert_eq!(decrypted_db.num_entries(), 1);

        let root = decrypted_db.root();

        let entry = root.entry_by_name("Demo entry").unwrap();

        assert_eq!(entry.attachments().count(), 2);

        assert!(entry.attachment_by_name("file1.txt").is_some());
        assert!(entry.attachment_by_name("file1.txt").unwrap().is_protected());
        assert_eq!(
            entry.attachment_by_name("file1.txt").unwrap().get(),
            &[0x01, 0x02, 0x03, 0x04]
        );

        assert!(entry.attachment_by_name("file2.txt").is_some());
        assert!(!entry.attachment_by_name("file2.txt").unwrap().is_protected());
        assert_eq!(
            entry.attachment_by_name("file2.txt").unwrap().get(),
            &[0x04, 0x03, 0x02, 0x01]
        );

        // attachments_named() yields (name, AttachmentRef) pairs, allowing callers
        // to recover the per-entry filename without a separate lookup.
        let mut seen = std::collections::HashSet::new();
        for (name, attachment) in entry.attachments_named() {
            let expected: &[u8] = match name {
                "file1.txt" => &[0x01, 0x02, 0x03, 0x04],
                "file2.txt" => &[0x04, 0x03, 0x02, 0x01],
                _ => panic!("unexpected attachment name: {}", name),
            };
            assert_eq!(attachment.get(), expected);
            assert!(seen.insert(name.to_owned()), "duplicate name: {}", name);
        }
        assert_eq!(seen.len(), 2);
    }

    #[test]
    pub fn test_icons() {
        let mut db = Database::new();

        db.root_mut().add_entry().edit(|e| {
            e.set_unprotected(fields::TITLE, "Entry without icon");
        });

        db.root_mut().add_entry().edit(|e| {
            e.set_unprotected(fields::TITLE, "Entry with built-in icon");
            e.set_icon_builtin(42);
        });

        db.root_mut().add_entry().edit(|e| {
            e.set_unprotected(fields::TITLE, "Entry with custom icon");
            e.set_icon_custom_new(vec![0x01, 0x02, 0x03, 0x04]);
        });

        db.root_mut().add_group().edit(|g| {
            g.name = "Group with custom icon".into();
            g.set_icon_custom_new(vec![0x04, 0x03, 0x02, 0x01]);
        });

        let db_key = DatabaseKey::new().with_password("test");

        let mut encrypted_db = Vec::new();
        dump_kdbx4(&db, &db_key, &mut encrypted_db).unwrap();

        let decrypted_db = parse_kdbx4(&encrypted_db, &db_key).unwrap();

        dbg!(&db, &decrypted_db);

        assert_eq!(decrypted_db.num_entries(), 3);

        let root = decrypted_db.root();

        let entry1 = root.entry_by_name("Entry without icon").unwrap();
        assert_eq!(entry1.icon(), None);

        let entry2 = root.entry_by_name("Entry with built-in icon").unwrap();
        assert_eq!(entry2.icon(), Some(&crate::db::Icon::BuiltIn(42)));

        let entry3 = root.entry_by_name("Entry with custom icon").unwrap();
        assert_eq!(entry3.custom_icon().unwrap().data, &[0x01, 0x02, 0x03, 0x04]);

        let group = root.group_by_name("Group with custom icon").unwrap();
        assert_eq!(group.custom_icon().unwrap().data, &[0x04, 0x03, 0x02, 0x01]);
    }

    mod kdf_cache {
        use super::*;
        use crate::db::{Kdbx4ReadLimits, Kdbx4SaveLimits};

        fn fixture() -> (Database, DatabaseKey) {
            let config = DatabaseConfig {
                version: DatabaseVersion::KDB4(KDBX4_CURRENT_MINOR_VERSION),
                outer_cipher_config: OuterCipherConfig::AES256,
                compression_config: CompressionConfig::GZip,
                inner_cipher_config: InnerCipherConfig::ChaCha20,
                kdf_config: KdfConfig::Argon2id {
                    iterations: 2,
                    memory: 64 * 1024,
                    parallelism: 1,
                    version: argon2::Version::Version13,
                },
                public_custom_data: Default::default(),
            };
            let mut db = Database::with_config(config);
            db.root_mut().add_entry().edit(|entry| {
                entry.set_unprotected(fields::TITLE, "Synthetic");
                entry.set_protected(fields::PASSWORD, "synthetic-secret");
            });
            (db, DatabaseKey::new().with_password("synthetic-pass"))
        }

        fn limits() -> Kdbx4SaveLimits {
            Kdbx4SaveLimits {
                conversion_bytes: 1 << 24,
                xml_bytes: 1 << 24,
                payload_bytes: 1 << 24,
                compressed_bytes: 1 << 24,
            }
        }

        fn save(db: &Database, key: &DatabaseKey) -> (Vec<u8>, Kdbx4TransformedKey) {
            let mut out = Vec::new();
            let cached = db
                .save_kdbx4_limited_with_key(&mut out, key.clone(), limits())
                .unwrap();
            (out, cached)
        }

        fn parse(
            bytes: &[u8],
            key: &DatabaseKey,
            cached: Option<&Kdbx4TransformedKey>,
        ) -> Result<(Database, Kdbx4TransformedKey), crate::db::DatabaseOpenError> {
            let validate = |_: &[u8]| Ok(());
            let read_limits = Kdbx4ReadLimits {
                payload_bytes: 1 << 24,
                binary_bytes: 1 << 24,
                validate_payload: &validate,
            };
            parse_kdbx4_limited_cached(bytes, key, &read_limits, cached)
        }

        #[test]
        fn matching_cache_reads_the_same_database_as_a_cold_parse() {
            let (db, key) = fixture();
            let (bytes, cached) = save(&db, &key);
            let (warm, _) = parse(&bytes, &key, Some(&cached)).unwrap();
            let cold = parse_kdbx4(&bytes, &key).unwrap();
            assert_eq!(warm.num_entries(), cold.num_entries());
            let root = warm.root();
            let entry = root.entry_by_name("Synthetic").unwrap();
            assert_eq!(entry.get_password(), Some("synthetic-secret"));
        }

        #[test]
        fn wrong_password_never_trusts_the_cache() {
            let (db, key) = fixture();
            let (bytes, cached) = save(&db, &key);
            let wrong = DatabaseKey::new().with_password("other-pass");
            assert!(parse(&bytes, &wrong, Some(&cached)).is_err());
        }

        #[test]
        fn new_seed_is_a_cache_miss_and_still_opens() {
            let (db, key) = fixture();
            let (_, first) = save(&db, &key);
            let (second_bytes, second) = save(&db, &key);
            assert!(!first.matches(&second.kdf_config, &second.kdf_seed, &second.composite_key));
            assert!(parse(&second_bytes, &key, Some(&first)).is_ok());
        }

        #[test]
        fn a_matching_but_wrong_cached_output_cannot_authenticate() {
            let (db, key) = fixture();
            let (bytes, cached) = save(&db, &key);
            let mut poisoned = cached.clone();
            poisoned.transformed_key[0] ^= 1;
            assert!(parse(&bytes, &key, Some(&poisoned)).is_err());
        }

        #[test]
        fn tampered_payload_is_rejected_even_with_a_matching_cache() {
            let (db, key) = fixture();
            let (mut bytes, cached) = save(&db, &key);
            let last = bytes.len() - 1;
            bytes[last] ^= 1;
            assert!(parse(&bytes, &key, Some(&cached)).is_err());
        }

        #[test]
        fn kdbx4_inner_header_and_decrypted_xml_enforce_zeroizing_types() {
            fn assert_zeroize_on_drop<T: zeroize::ZeroizeOnDrop>(_value: &T) {}
            let dummy = KDBX4InnerHeader {
                inner_random_stream: InnerCipherConfig::ChaCha20,
                inner_random_stream_key: Default::default(),
            };
            assert_zeroize_on_drop(&dummy);

            let (mut db, key) = fixture();
            db.root_mut().add_entry().edit(|entry| {
                entry.set_unprotected(fields::TITLE, "With Attachment");
                entry.set_protected(fields::PASSWORD, "synthetic-protected-pw");
                entry.add_attachment("secret.bin", Value::protected(vec![0xaa; 64]));
            });
            let (bytes, cached) = save(&db, &key);
            let (_, _, _, xml): (_, _, _, zeroize::Zeroizing<Vec<u8>>) = decrypt_kdbx4(&bytes, &key).unwrap();
            assert!(!xml.is_empty());
            let (reopened, _) = parse(&bytes, &key, Some(&cached)).unwrap();
            let root = reopened.root();
            let entry = root.entry_by_name("With Attachment").unwrap();
            assert_eq!(entry.get_password(), Some("synthetic-protected-pw"));
            assert_eq!(entry.attachment_by_name("secret.bin").unwrap().get(), &[0xaa; 64]);
        }
    }
}
