//! Synthetic-only editor. KdbxCodec always leaves fixture_mode=None, even when
//! this feature is compiled. Never expose this codec through the product ABI.
use super::*;
#[cfg(test)]
use crate::encoding::EncryptedBuffer;
#[cfg(test)]
use std::io::Write;

#[derive(Clone, Copy, PartialEq, Eq)]
pub(super) enum FixtureMode {
    Password,
    Keyfile,
    Combo,
    EmptyCombo,
}
impl FixtureMode {
    fn of(credentials: &UnlockCredentials<'_>) -> Result<Self, CoreError> {
        let key = match credentials.keyfile {
            None => false,
            Some(input) => {
                let canonical = keyfile::canonical(input)?;
                if canonical.as_str() != "07".repeat(32) {
                    return Err(CoreError::AuthenticationFailed);
                }
                true
            }
        };
        match (credentials.password, key) {
            (Some("fixture-only"), false) => Ok(Self::Password),
            (None, true) => Ok(Self::Keyfile),
            (Some("fixture-only"), true) => Ok(Self::Combo),
            (Some(""), true) => Ok(Self::EmptyCombo),
            _ => Err(CoreError::AuthenticationFailed),
        }
    }
}
/// Call only from explicitly marked synthetic workspace/harness adapters.
/// Accepts solely the public fixture credentials and the conservative write
/// admission policy; normal KdbxCodec remains unconditionally read-only.
pub struct SyntheticEditCodec;
impl VaultCodec for SyntheticEditCodec {
    fn unlock(
        &self,
        encrypted: &[u8],
        password: &str,
    ) -> Result<Box<dyn VaultDocument>, CoreError> {
        self.unlock_with_credentials(
            encrypted,
            UnlockCredentials {
                password: Some(password),
                keyfile: None,
            },
        )
    }
    fn unlock_with_credentials(
        &self,
        encrypted: &[u8],
        credentials: UnlockCredentials<'_>,
    ) -> Result<Box<dyn VaultDocument>, CoreError> {
        let mode = FixtureMode::of(&credentials)?;
        let mut document = decode_document(encrypted, credentials)?;
        if document.restrictions != [ReadOnlyReason::FormatNotFullyValidated] {
            return Err(CoreError::UnsupportedFormat);
        }
        document.fixture_mode = Some(mode);
        Ok(Box::new(document))
    }
}
pub(super) fn edit_title(
    document: &mut KdbxDocument,
    entry: &str,
    title: &str,
) -> Result<(), CoreError> {
    if document.fixture_mode.is_none() {
        return Err(CoreError::UnsupportedFormat);
    }
    if title.len() > MAX_SUMMARY_FIELD_BYTES || entry.len() > 256 {
        return Err(CoreError::ResourceLimit);
    }
    editing::edit_title(document, entry, title)
}

pub(super) fn encode(
    document: &KdbxDocument,
    credentials: UnlockCredentials<'_>,
) -> Result<Vec<u8>, CoreError> {
    encode_with_budget(document, credentials, conversion_budget::shared(), || {})
}
pub(super) fn encode_with_budget(
    document: &KdbxDocument,
    credentials: UnlockCredentials<'_>,
    budget: std::sync::Arc<resident::Budget>,
    admitted: impl FnOnce(),
) -> Result<Vec<u8>, CoreError> {
    encode_with_work_budget(
        document,
        credentials,
        budget,
        work_budget::shared(),
        admitted,
        || {},
    )
}
pub(super) fn encode_with_work_budget(
    document: &KdbxDocument,
    credentials: UnlockCredentials<'_>,
    budget: std::sync::Arc<resident::Budget>,
    working: std::sync::Arc<resident::Budget>,
    admitted: impl FnOnce(),
    work_admitted: impl FnOnce(),
) -> Result<Vec<u8>, CoreError> {
    let mode = document.fixture_mode.ok_or(CoreError::UnsupportedFormat)?;
    if mode != FixtureMode::of(&credentials)? {
        return Err(CoreError::AuthenticationFailed);
    }
    let output = encoding::encode_with_key(
        document,
        || credentials_key(&credentials),
        budget,
        working,
        admitted,
        work_admitted,
    )?;
    // A bounded encrypted writer alone does not constrain decompressed XML or
    // node counts after history growth. Never hand Core a candidate that its
    // normal reader cannot reopen. Release the image gate before reentering it.
    let verified = decode_document(&output, credentials)?;
    if verified.restrictions != [ReadOnlyReason::FormatNotFullyValidated] {
        return Err(CoreError::UnsupportedFormat);
    }
    drop(verified);
    Ok(output)
}

#[cfg(test)]
mod tests {
    use super::*;
    use vault_application::{
        CoreHost,
        save::{CommitOutcome, SavePhase},
        storage::{EncryptedSnapshot, StorageVersion},
    };
    fn credentials(mode: FixtureMode) -> UnlockCredentials<'static> {
        static RAW: [u8; 32] = [7; 32];
        UnlockCredentials {
            password: match mode {
                FixtureMode::Keyfile => None,
                FixtureMode::EmptyCombo => Some(""),
                _ => Some("fixture-only"),
            },
            keyfile: if mode == FixtureMode::Password {
                None
            } else {
                Some(&RAW)
            },
        }
    }
    fn key(mode: FixtureMode) -> DatabaseKey {
        let credentials = credentials(mode);
        let mut key = DatabaseKey::new();
        if let Some(password) = credentials.password {
            key = key.with_password(password);
        }
        if let Some(raw) = credentials.keyfile {
            key = key.with_keyfile(&mut &raw[..]).unwrap();
        }
        key
    }
    #[test]
    fn core_edit_preserves_protection_history_order_attachments_and_credentials() {
        for mode in [
            FixtureMode::Password,
            FixtureMode::Combo,
            FixtureMode::Keyfile,
            FixtureMode::EmptyCombo,
        ] {
            for protected in [false, true] {
                let mut database = Database::new();
                database.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
                let id = {
                    let mut root = database.root_mut();
                    let mut entry = root.add_entry();
                    entry.add_attachment("synthetic.bin", Value::protected(vec![0, 255, 7]));
                    for title in ["earlier", "later"] {
                        entry.set_unprotected(fields::TITLE, title);
                        let old = (*entry).clone();
                        entry.history.get_or_insert_default().append_entry(old);
                    }
                    if protected {
                        entry.set_protected(fields::TITLE, "original");
                    } else {
                        entry.set_unprotected(fields::TITLE, "original");
                    }
                    entry.id()
                };
                let mut original = Vec::new();
                database.save(&mut original, key(mode)).unwrap();
                let normal = CoreHost::default();
                let normal_token = normal
                    .unlock_with_credentials(&KdbxCodec, &original, credentials(mode))
                    .unwrap();
                let ordinary_binding = normal
                    .save_attach(
                        normal_token,
                        &EncryptedSnapshot {
                            bytes: original.clone(),
                            version: StorageVersion(100),
                        },
                    )
                    .unwrap();
                assert_eq!(
                    normal.edit_title(
                        normal_token,
                        ordinary_binding,
                        &id.uuid().to_string(),
                        "edited"
                    ),
                    Err(CoreError::UnsupportedFormat)
                );
                let host = CoreHost::default();
                let token = host
                    .unlock_with_credentials(&SyntheticEditCodec, &original, credentials(mode))
                    .unwrap();
                let binding = host
                    .save_attach(
                        token,
                        &EncryptedSnapshot {
                            bytes: original,
                            version: StorageVersion(100),
                        },
                    )
                    .unwrap();
                host.edit_title(token, binding, &id.uuid().to_string(), "edited")
                    .unwrap();
                assert_eq!(
                    host.save_prepare(
                        token,
                        binding,
                        UnlockCredentials {
                            password: Some("wrong-synthetic"),
                            keyfile: None
                        }
                    )
                    .err(),
                    Some(CoreError::AuthenticationFailed)
                );
                assert_eq!(host.save_status(binding).unwrap().phase, SavePhase::Dirty);
                let plan = host
                    .save_prepare(token, binding, credentials(mode))
                    .unwrap();
                let decoded = Database::parse(plan.encrypted(), key(mode)).unwrap();
                let entry = decoded.entry(id).unwrap();
                assert!(entry.get_title() == Some("edited"));
                assert!(entry.fields.get(fields::TITLE).unwrap().is_protected() == protected);
                let history = entry.history.as_ref().unwrap().get_entries();
                assert_eq!(history.len(), 3);
                for (index, expected) in ["earlier", "later", "original"].into_iter().enumerate() {
                    assert!(history[index].get_title() == Some(expected));
                    let historical = entry.historical(index).unwrap();
                    assert!(historical.attachment_by_name("synthetic.bin").is_some());
                }
                // Production bounded identity/reference parser must accept added history.
                let reopened = CoreHost::default();
                let fresh = reopened
                    .unlock_with_credentials(&KdbxCodec, plan.encrypted(), credentials(mode))
                    .unwrap();
                assert!(reopened.page(fresh, 0, 1).is_ok());
                host.save_begin(plan.ticket).unwrap();
                let status = host
                    .save_complete(
                        plan.ticket,
                        CommitOutcome::Committed(EncryptedSnapshot {
                            bytes: plan.encrypted().to_vec(),
                            version: StorageVersion(101),
                        }),
                    )
                    .unwrap();
                assert_eq!(status.phase, SavePhase::Clean);
            }
        }
    }
    #[test]
    fn xml_growth_refuses_plan_without_losing_dirty_revision() {
        let mut database = Database::new();
        database.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        let id = {
            let mut root = database.root_mut();
            let mut entry = root.add_entry();
            entry.set_unprotected(fields::TITLE, "synthetic");
            entry.set_unprotected("SyntheticLargeField", "x".repeat(512 * 1024));
            entry.id().uuid().to_string()
        };
        let mut input = Vec::new();
        database
            .save(&mut input, key(FixtureMode::Password))
            .unwrap();
        drop(database);
        let host = CoreHost::default();
        let token = host
            .unlock_with_credentials(
                &SyntheticEditCodec,
                &input,
                credentials(FixtureMode::Password),
            )
            .unwrap();
        let binding = host
            .save_attach(
                token,
                &EncryptedSnapshot {
                    bytes: input,
                    version: StorageVersion(1),
                },
            )
            .unwrap();
        for index in 0..48 {
            host.edit_title(token, binding, &id, &format!("synthetic-{index}"))
                .unwrap();
        }
        assert_eq!(
            host.save_prepare(token, binding, credentials(FixtureMode::Password))
                .err(),
            Some(CoreError::ResourceLimit)
        );
        let status = host.save_status(binding).unwrap();
        assert_eq!(status.phase, SavePhase::Dirty);
        assert_eq!(status.revision, 48);
        assert!(status.attempt.is_none());
        // Rejection does not make the mutable model inaccessible or reset edits.
        host.edit_title(token, binding, &id, "synthetic-after-refusal")
            .unwrap();
        assert_eq!(host.save_status(binding).unwrap().revision, 49);
    }
    #[test]
    fn encoded_candidate_must_pass_reader_bounds_after_many_history_snapshots() {
        let mut database = Database::new();
        database.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        let id = {
            let mut root = database.root_mut();
            let mut entry = root.add_entry();
            entry.set_unprotected(fields::TITLE, "synthetic");
            for index in 0..100 {
                entry.set_unprotected(format!("SyntheticField{index:03}"), "x");
            }
            entry.id().uuid().to_string()
        };
        let mut input = Vec::new();
        database
            .save(&mut input, key(FixtureMode::Password))
            .unwrap();
        let mut document = decode_document(&input, credentials(FixtureMode::Password)).unwrap();
        document.fixture_mode = Some(FixtureMode::Password);
        for index in 0..400 {
            edit_title(&mut document, &id, &format!("synthetic-{index}")).unwrap();
        }
        // The old encode path would have accepted this small encrypted file,
        // while the actual client's authenticated XML node limit rejects it.
        let mut otherwise_valid = Vec::new();
        document
            .database
            .save(&mut otherwise_valid, key(FixtureMode::Password))
            .unwrap();
        assert!(otherwise_valid.len() < MAX_DATABASE_BYTES);
        assert_eq!(
            decode_document(&otherwise_valid, credentials(FixtureMode::Password))
                .err()
                .map(|error| error == CoreError::ResourceLimit),
            Some(true)
        );
        assert_eq!(
            encode(&document, credentials(FixtureMode::Password)).err(),
            Some(CoreError::ResourceLimit)
        );
        drop(document);
        let host = CoreHost::default();
        let token = host
            .unlock_with_credentials(
                &SyntheticEditCodec,
                &input,
                credentials(FixtureMode::Password),
            )
            .unwrap();
        let binding = host
            .save_attach(
                token,
                &EncryptedSnapshot {
                    bytes: input,
                    version: StorageVersion(1),
                },
            )
            .unwrap();
        for index in 0..400 {
            host.edit_title(token, binding, &id, &format!("synthetic-{index}"))
                .unwrap();
        }
        assert_eq!(
            host.save_prepare(token, binding, credentials(FixtureMode::Password))
                .err(),
            Some(CoreError::ResourceLimit)
        );
        let status = host.save_status(binding).unwrap();
        assert_eq!(status.phase, SavePhase::Dirty);
        assert_eq!(status.revision, 400);
        assert!(status.attempt.is_none());
    }
    #[test]
    fn encrypted_writer_caps_amortized_capacity_at_output_boundary() {
        let mut output = EncryptedBuffer {
            bytes: vec![7; MAX_DATABASE_BYTES - 1],
            limit_hit: false,
        };
        assert_eq!(output.write(&[7]).unwrap(), 1);
        assert_eq!(output.bytes.len(), MAX_DATABASE_BYTES);
        assert!(output.bytes.capacity() <= MAX_DATABASE_BYTES);
        assert!(output.write(&[7]).is_err());
        assert!(output.limit_hit);
        assert_eq!(output.bytes.len(), MAX_DATABASE_BYTES);
    }
}
