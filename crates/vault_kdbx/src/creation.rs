//! Production KDBX4.1 creation. No caller-selectable cheap KDF or fixed secrets.
use super::*;
use vault_application::creation::NewVaultCodec;
pub struct NewKdbxVault;
impl NewVaultCodec for NewKdbxVault {
    fn create(&self, name: &str, credentials: UnlockCredentials<'_>) -> Result<Vec<u8>, CoreError> {
        if vault_domain::input_policy::vault_name(name) != vault_domain::input_policy::Check::Valid
        {
            return Err(CoreError::InvalidArgument);
        }
        let mut lease = resident::shared().reserve(64 * 1024 + name.len() * 4)?;
        let mut database = Database::new();
        let version = match &database.config.kdf_config {
            keepass::config::KdfConfig::Argon2 { version, .. }
            | keepass::config::KdfConfig::Argon2id { version, .. } => *version,
            _ => return Err(CoreError::Internal),
        };
        database.config.version = DatabaseVersion::KDB4(1);
        database.config.kdf_config = keepass::config::KdfConfig::Argon2id {
            iterations: 3,
            memory: 64 * 1024 * 1024,
            parallelism: 2,
            version,
        };
        database.meta.generator = Some("Keelune".into());
        database.meta.database_name = Some(name.to_owned());
        // V1 defaults apply only to newly created vaults. An opened vault keeps
        // its own KDBX metadata, including disabled or unlimited history values.
        database.meta.history_max_items = Some(10);
        database.meta.history_max_size = Some(6 * 1024 * 1024);
        // Persist all metadata clocks at creation. Independent clients otherwise
        // invent different defaults on every load for absent optional clocks.
        let now = Some(keepass::db::Times::now());
        database.meta.database_name_changed = now;
        database.meta.database_description_changed = now;
        database.meta.default_username_changed = now;
        database.meta.master_key_changed = now;
        database.meta.recyclebin_changed = now;
        database.meta.entry_templates_group_changed = now;
        database.meta.settings_changed = now;
        database.meta.memory_protection = Some(keepass::db::MemoryProtection::default());
        database.root_mut().name = name.to_owned();
        let charge = model_charge(&database, 0, 1)?;
        if charge > lease.charged() {
            return Err(CoreError::Internal);
        }
        lease.shrink(charge)?;
        let document = KdbxDocument {
            authentication: authentication::Authentication::default(),
            database,
            session_key: Some(session_codec::SessionKey::new(&credentials)?),
            order: Vec::new(),
            restrictions: vec![ReadOnlyReason::FormatNotFullyValidated],
            #[cfg(feature = "dev-fixtures")]
            fixture_mode: None,
            _resident: lease,
        };
        session_codec::encode(&document)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn production_creation_is_empty_four_one_with_real_argon2id_and_credential_modes() {
        for mode in 0..4 {
            let key = [7u8; 32];
            let credentials = || UnlockCredentials {
                password: match mode {
                    2 => None,
                    3 => Some(""),
                    _ => Some("synthetic creation only"),
                },
                keyfile: if mode == 0 { None } else { Some(&key) },
            };
            let bytes = NewKdbxVault.create("合成新密码库", credentials()).unwrap();
            assert_eq!(&bytes[8..12], &[1, 0, 4, 0]);
            let doc = decode_document(&bytes, credentials()).unwrap();
            assert_eq!(doc.database.iter_all_entries().count(), 0);
            assert_eq!(doc.database.root().name, "合成新密码库");
            assert_eq!(doc.database.meta.history_max_items, Some(10));
            assert_eq!(doc.database.meta.history_max_size, Some(6 * 1024 * 1024));
            assert!(matches!(
                doc.database.config.kdf_config,
                keepass::config::KdfConfig::Argon2id {
                    iterations: 3,
                    memory: 67108864,
                    parallelism: 2,
                    ..
                }
            ));
            assert!(matches!(
                doc.database.config.outer_cipher_config,
                keepass::config::OuterCipherConfig::AES256
            ));
            assert!(matches!(
                doc.database.config.inner_cipher_config,
                keepass::config::InnerCipherConfig::ChaCha20
            ));
            assert_eq!(doc.restrictions, [ReadOnlyReason::FormatNotFullyValidated]);
        }
    }
}
