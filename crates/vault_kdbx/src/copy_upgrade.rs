//! Deliberate 4.0 -> 4.1 conversion. No paths, writes or fixture credentials.
use super::*;

/// Re-authenticates a qualified 4.0 source for an explicit copy operation.
/// Its document never implements in-place save, edit or recovery-save authority.
pub struct UpgradeCopyCodec;
struct UpgradeCopyDocument(KdbxDocument);
impl VaultCodec for UpgradeCopyCodec {
    fn unlock(&self, input: &[u8], password: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
        self.unlock_with_credentials(
            input,
            UnlockCredentials {
                password: Some(password),
                keyfile: None,
            },
        )
    }
    fn unlock_with_credentials(
        &self,
        input: &[u8],
        credentials: UnlockCredentials<'_>,
    ) -> Result<Box<dyn VaultDocument>, CoreError> {
        if input.len() > MAX_DATABASE_BYTES {
            return Err(CoreError::ResourceLimit);
        }
        if !matches!(
            Database::get_version(&mut &input[..]).map_err(map_error)?,
            DatabaseVersion::KDB4(0)
        ) {
            return Err(CoreError::UnsupportedFormat);
        }
        let key = session_codec::SessionKey::new(&credentials)?;
        let mut document = key.decode(input)?;
        if document.restrictions != [ReadOnlyReason::FormatNotFullyValidated]
            || !matches!(document.database.config.version, DatabaseVersion::KDB4(0))
        {
            return Err(CoreError::UnsupportedFormat);
        }
        // This owned model belongs only to the explicit copy session. No model
        // clone, history entry, timestamp or source ciphertext is changed.
        document.database.config.version = DatabaseVersion::KDB4(1);
        document.session_key = Some(key);
        Ok(Box::new(UpgradeCopyDocument(document)))
    }
}
impl VaultDocument for UpgradeCopyDocument {
    fn encode_upgrade_copy(&self) -> Result<Vec<u8>, CoreError> {
        session_codec::encode(&self.0)
    }
    fn page(&self, offset: u64, limit: u32) -> Result<(u64, Vec<EntrySummary>), CoreError> {
        self.0.page(offset, limit)
    }
    fn entry_fields(&self, id: &str) -> Result<Vec<vault_domain::EntryField>, CoreError> {
        self.0.entry_fields(id)
    }
    fn field_value(&self, id: &str, field: &str) -> Result<String, CoreError> {
        self.0.field_value(id, field)
    }
    fn search(
        &self,
        query: &str,
        offset: u64,
        limit: u32,
    ) -> Result<(u64, Vec<EntrySummary>), CoreError> {
        self.0.search(query, offset, limit)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn ordinary_reader_cannot_gain_copy_authority_and_four_one_cannot_reupgrade() {
        let mut database = Database::new();
        // Only this synthetic test uses a deliberately low KDF cost.
        database.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        let mut encrypted = Vec::new();
        database
            .save(
                &mut encrypted,
                DatabaseKey::new().with_password("synthetic-test-only"),
            )
            .unwrap();
        let reader = KdbxCodec.unlock(&encrypted, "synthetic-test-only").unwrap();
        assert_eq!(
            reader.encode_upgrade_copy().err(),
            Some(CoreError::UnsupportedFormat)
        );
        assert!(matches!(
            UpgradeCopyCodec.unlock(&encrypted, "synthetic-test-only"),
            Err(CoreError::UnsupportedFormat)
        ));
        // Changing an authenticated header cannot manufacture a valid 4.0 file.
        encrypted[8..10].copy_from_slice(&0u16.to_le_bytes());
        assert!(
            UpgradeCopyCodec
                .unlock(&encrypted, "synthetic-test-only")
                .is_err()
        );
    }
}
