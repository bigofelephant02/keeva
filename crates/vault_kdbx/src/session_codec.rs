//! Formal session-key candidate encoder. No paths, fixture credentials or UI.
use super::*;
use sha2::{Digest, Sha256};
use zeroize::Zeroizing;

// Inline fixed-size key elements only. No password string or original keyfile.
// No Debug/Clone/Serialize: these components are key-equivalent secrets.
pub(super) struct SessionKey {
    password: Option<Zeroizing<[u8; 32]>>,
    keyfile: Option<Zeroizing<[u8; 32]>>,
}
impl SessionKey {
    // Deliberate duplication only for a budgeted unpublished edit model.
    pub(super) fn fork_for_edit(&self) -> Self {
        Self {
            password: self.password.as_ref().map(|v| Zeroizing::new(**v)),
            keyfile: self.keyfile.as_ref().map(|v| Zeroizing::new(**v)),
        }
    }

    pub(super) fn new(credentials: &UnlockCredentials<'_>) -> Result<Self, CoreError> {
        if credentials.password.is_none() && credentials.keyfile.is_none() {
            return Err(CoreError::InvalidArgument);
        }
        if credentials
            .password
            .is_some_and(|v| v.len() > MAX_PASSWORD_BYTES)
        {
            return Err(CoreError::ResourceLimit);
        }
        let password = credentials
            .password
            .map(|p| Zeroizing::new(Sha256::digest(p.as_bytes()).into()));
        let keyfile = credentials
            .keyfile
            .map(|input| {
                let canonical = keyfile::canonical(input)?;
                let mut value = Zeroizing::new([0u8; 32]);
                hex::decode_to_slice(canonical.as_str(), value.as_mut())
                    .map_err(|_| CoreError::InvalidKeyFile)?;
                Ok::<_, CoreError>(value)
            })
            .transpose()?;
        Ok(Self { password, keyfile })
    }
    fn from_password_digest(digest: Zeroizing<[u8; 32]>) -> Self {
        Self {
            password: Some(digest),
            keyfile: None,
        }
    }
    fn vendor_key(&self) -> Result<DatabaseKey, CoreError> {
        let mut key = DatabaseKey::new();
        if let Some(digest) = &self.password {
            key = key.with_password_digest(**digest);
        }
        if let Some(raw) = &self.keyfile {
            // Preserve canonical keyfile interpretation even for bytes starting '<'.
            let canonical = Zeroizing::new(hex::encode(**raw));
            key = key
                .with_keyfile(&mut canonical.as_bytes())
                .map_err(|_| CoreError::InvalidKeyFile)?;
        }
        Ok(key)
    }
    pub(super) fn decode(&self, encrypted: &[u8]) -> Result<KdbxDocument, CoreError> {
        decode_document_with_key(
            encrypted,
            || self.vendor_key(),
            resident::shared(),
            parse_budget::shared(),
            work_budget::shared(),
            || {},
            || {},
        )
    }
}
/// Formal writable-model codec, not enabled in Native until storage/recovery
/// qualification. Accepts ordinary credentials, never fixed fixture passwords.
pub struct EditableKdbxCodec;

#[derive(Clone, Copy, PartialEq, Eq)]
pub(super) enum WriteVersion {
    V4_0,
    V4_1,
}

impl WriteVersion {
    pub(super) fn from_header(version: &DatabaseVersion) -> Result<Self, CoreError> {
        match version {
            DatabaseVersion::KDB4(0) => Ok(Self::V4_0),
            DatabaseVersion::KDB4(1) => Ok(Self::V4_1),
            _ => Err(CoreError::UnsupportedFormat),
        }
    }

    pub(super) fn supports_group_tags(self) -> bool {
        match self {
            Self::V4_0 => false,
            Self::V4_1 => true,
        }
    }
}

impl VaultCodec for EditableKdbxCodec {
    fn unlock_with_password_digest(
        &self,
        input: &[u8],
        digest: &[u8],
    ) -> Result<Box<dyn VaultDocument>, CoreError> {
        let version = qualify_input(input)?;
        let key = SessionKey::from_password_digest(authentication::digest(digest)?);
        let mut document = decode_editable(input, key, version)?;
        document.authentication = authentication::Authentication::quick();
        Ok(Box::new(document))
    }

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
        let version = qualify_input(input)?;
        let authentication = authentication::Authentication::primary(&credentials)?;
        let key = SessionKey::new(&credentials)?;
        let mut document = decode_editable(input, key, version)?;
        document.authentication = authentication;
        Ok(Box::new(document))
    }
}
fn qualify_input(input: &[u8]) -> Result<WriteVersion, CoreError> {
    if input.len() > MAX_DATABASE_BYTES {
        return Err(CoreError::ResourceLimit);
    }
    WriteVersion::from_header(&Database::get_version(&mut &input[..]).map_err(map_error)?)
}
fn decode_editable(
    input: &[u8],
    key: SessionKey,
    version: WriteVersion,
) -> Result<KdbxDocument, CoreError> {
    let mut document = key.decode(input)?;
    validate_write_document(&document, version)?;
    document.session_key = Some(key);
    Ok(document)
}

fn validate_write_document(
    document: &KdbxDocument,
    version: WriteVersion,
) -> Result<(), CoreError> {
    if WriteVersion::from_header(&document.database.config.version)? != version
        || document.restrictions != [ReadOnlyReason::FormatNotFullyValidated]
        || document.database.validate_kdbx4_write_version().is_err()
    {
        return Err(CoreError::UnsupportedFormat);
    }
    Ok(())
}

pub(super) fn encode(document: &KdbxDocument) -> Result<Vec<u8>, CoreError> {
    let version = WriteVersion::from_header(&document.database.config.version)?;
    let key = document
        .session_key
        .as_ref()
        .ok_or(CoreError::UnsupportedFormat)?;
    let bytes = encoding::encode_with_key(
        document,
        || key.vendor_key(),
        conversion_budget::shared(),
        work_budget::shared(),
        || {},
        || {},
    )?;
    let verified = key.decode(&bytes)?;
    validate_write_document(&verified, version)?;
    Ok(bytes)
}

#[cfg(test)]
mod tests {
    use super::*;
    use vault_application::{
        CoreHost,
        save::{CommitOutcome, SavePhase},
        storage::{MemoryStorage, StorageProvider},
    };
    fn credentials(mode: u8) -> UnlockCredentials<'static> {
        static KEY: [u8; 32] = [19; 32];
        UnlockCredentials {
            password: match mode {
                0 | 1 => Some("synthetic-session-password"),
                2 => None,
                _ => Some(""),
            },
            keyfile: if mode == 0 { None } else { Some(&KEY) },
        }
    }
    fn fixture(mode: u8, version: DatabaseVersion) -> Vec<u8> {
        let mut database = Database::new();
        database.config.version = version;
        database.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        database
            .root_mut()
            .add_entry()
            .set_protected(fields::TITLE, "synthetic-original");
        let mut data = Vec::new();
        database
            .save(&mut data, credentials_key(&credentials(mode)).unwrap())
            .unwrap();
        data
    }
    #[test]
    fn core_session_key_repeated_saves_all_credential_modes_and_lock_revocation() {
        for (minor, mode) in [0, 1]
            .into_iter()
            .flat_map(|minor| (0..4).map(move |mode| (minor, mode)))
        {
            let encrypted = fixture(mode, DatabaseVersion::KDB4(minor));
            let storage = MemoryStorage::default();
            storage.commit("session", &encrypted, None).unwrap();
            let mut observed = storage.read_snapshot("session").unwrap();
            let host = CoreHost::default();
            let source = host.source_create().unwrap();
            let ticket = host.source_read_begin(source).unwrap();
            host.source_read_publish(ticket, &encrypted).unwrap();
            let token = host
                .unlock_source(&EditableKdbxCodec, source, credentials(mode))
                .unwrap();
            let binding = host.save_attach(token, &observed).unwrap();
            let entry = host.page(token, 0, 1).unwrap().entries[0].id.clone();
            for revision in 1..=3 {
                host.edit_title(
                    token,
                    binding,
                    &entry,
                    &format!("synthetic-edited-{revision}"),
                )
                .unwrap();
                // No password/keyfile is supplied to this Core save operation.
                let plan = host.save_prepare_session(token, binding).unwrap();
                host.save_begin(plan.ticket).unwrap();
                storage
                    .commit("session", plan.encrypted(), Some(plan.expected))
                    .unwrap();
                observed = storage.read_snapshot("session").unwrap();
                assert_eq!(
                    Database::get_version(&mut observed.bytes.as_slice()).unwrap(),
                    DatabaseVersion::KDB4(minor)
                );
                let status = host
                    .save_complete(
                        plan.ticket,
                        CommitOutcome::Committed(storage.read_snapshot("session").unwrap()),
                    )
                    .unwrap();
                assert_eq!(status.phase, SavePhase::Clean);
                assert_eq!(status.saved_revision, revision);
                let normal = CoreHost::default();
                let reopened = normal
                    .unlock_with_credentials(&KdbxCodec, &observed.bytes, credentials(mode))
                    .unwrap();
                assert!(
                    normal
                        .field_value(reopened, &entry, fields::TITLE)
                        .unwrap()
                        .value
                        == format!("synthetic-edited-{revision}")
                );
            }
            host.lock_all().unwrap();
            assert!(host.save_prepare_session(token, binding).is_err());
            assert!(host.field_value(token, &entry, fields::TITLE).is_err());
            // Save credentials have not changed. Wrong password still fails.
            assert!(matches!(
                CoreHost::default().unlock(&KdbxCodec, &observed.bytes, "synthetic-wrong"),
                Err(CoreError::AuthenticationFailed)
            ));
        }
    }
    #[test]
    fn ordinary_reader_stays_read_only_and_unknown_minor_has_no_writer() {
        let encrypted = fixture(0, DatabaseVersion::KDB4(1));
        let model = KdbxCodec
            .unlock(&encrypted, "synthetic-session-password")
            .unwrap();
        assert!(matches!(
            model.encode_session(),
            Err(CoreError::UnsupportedFormat)
        ));
        // Header dispatch only; changing version invalidates authentication.
        let mut unknown = encrypted;
        unknown[8..10].copy_from_slice(&2u16.to_le_bytes());
        assert!(matches!(
            EditableKdbxCodec.unlock(&unknown, "synthetic-session-password"),
            Err(CoreError::UnsupportedFormat)
        ));
    }
    #[test]
    fn group_tag_capability_matches_staged_write() {
        for minor in [0, 1] {
            let encrypted = fixture(0, DatabaseVersion::KDB4(minor));
            let model = EditableKdbxCodec
                .unlock(&encrypted, "synthetic-session-password")
                .unwrap();
            let (_, groups) = model.groups(0, 1).unwrap();
            let id = &groups[0].id;
            let with_tags = model.stage_mutation(vault_domain::VaultMutation::RenameGroup {
                id,
                name: "Renamed group",
                tags: Some(&["synthetic tag".into()]),
            });
            assert_eq!(model.supports_group_tags(), minor == 1);
            if minor == 0 {
                assert!(matches!(with_tags, Err(CoreError::UnsupportedFormat)));
            } else {
                assert!(with_tags.is_ok());
            }
            assert!(
                model
                    .stage_mutation(vault_domain::VaultMutation::RenameGroup {
                        id,
                        name: "Renamed group",
                        tags: None,
                    })
                    .is_ok()
            );
        }
    }
    fn setup_edit(
        mode: u8,
    ) -> (
        CoreHost,
        vault_application::SessionToken,
        u64,
        String,
        MemoryStorage,
    ) {
        let encrypted = fixture(mode, DatabaseVersion::KDB4(1));
        let storage = MemoryStorage::default();
        storage.commit("session", &encrypted, None).unwrap();
        let observed = storage.read_snapshot("session").unwrap();
        let host = CoreHost::default();
        let token = host
            .unlock_with_credentials(&EditableKdbxCodec, &encrypted, credentials(mode))
            .unwrap();
        let binding = host.save_attach(token, &observed).unwrap();
        let entry = host.page(token, 0, 1).unwrap().entries[0].id.clone();
        (host, token, binding, entry, storage)
    }
    fn change(name: &str, value: &str, protected: Option<bool>) -> vault_domain::FieldEdit {
        vault_domain::FieldEdit {
            name: name.into(),
            value: value.into(),
            protected,
            remove: false,
        }
    }
    fn remove(name: &str) -> vault_domain::FieldEdit {
        vault_domain::FieldEdit {
            name: name.into(),
            value: String::new(),
            protected: None,
            remove: true,
        }
    }
    #[test]
    fn staged_replacement_and_standard_custom_removals_share_one_history_snapshot() {
        let (host, token, binding, entry, storage) = setup_edit(0);
        let added = host
            .edit_prepare(
                token,
                binding,
                &entry,
                &[change("Synthetic custom", "synthetic-only", Some(true))],
            )
            .unwrap();
        host.save_begin(added.ticket).unwrap();
        storage
            .commit("session", added.encrypted(), Some(added.expected))
            .unwrap();
        host.save_complete(
            added.ticket,
            CommitOutcome::Committed(storage.read_snapshot("session").unwrap()),
        )
        .unwrap();

        assert!(
            host.edit_prepare(token, binding, &entry, &[remove("missing")])
                .is_err()
        );
        let plan = host
            .edit_prepare(
                token,
                binding,
                &entry,
                &[
                    change("UserName", "batch-user", None),
                    remove("Synthetic custom"),
                    remove("Title"),
                ],
            )
            .unwrap();
        let parsed = SessionKey::new(&credentials(0))
            .unwrap()
            .decode(plan.encrypted())
            .unwrap();
        let selected = parsed.selected_entry(&entry).unwrap();
        assert!(!selected.fields.contains_key("Synthetic custom"));
        assert!(!selected.fields.contains_key("Title"));
        assert_eq!(selected.fields.get("UserName").unwrap().get(), "batch-user");
        let history = selected.history.as_ref().unwrap().get_entries();
        assert_eq!(history.len(), 2);
        assert!(history.last().unwrap().fields.contains_key("Title"));
        assert!(
            history
                .last()
                .unwrap()
                .fields
                .contains_key("Synthetic custom")
        );
    }
    #[test]
    fn staged_standard_fields_have_one_history_and_encrypted_candidate_survives_lock() {
        for mode in 0..4 {
            let (host, token, binding, entry, storage) = setup_edit(mode);
            let changes = [
                change("Title", "synthetic-new", None),
                change("UserName", "synthetic-user", Some(false)),
                change("Password", "synthetic-secret", Some(false)),
                change("URL", "https://synthetic.invalid", None),
                change("Notes", "合成备注\n第二行", None),
                change("自定义", "synthetic-custom", Some(true)),
            ];
            let plan = host.edit_prepare(token, binding, &entry, &changes).unwrap();
            let status = host.save_status(binding).unwrap();
            assert_eq!(
                (status.phase, status.revision, status.saved_revision),
                (SavePhase::Prepared, 1, 0)
            );
            for field in &changes {
                assert!(host.field_value(token, &entry, &field.name).unwrap().value == field.value);
            }
            let detail = host.entry_detail(token, &entry).unwrap();
            assert!(
                detail
                    .fields
                    .iter()
                    .any(|f| f.name == "Password" && f.protected)
            );
            assert!(
                detail
                    .fields
                    .iter()
                    .any(|f| f.name == "Title" && f.protected)
            );
            let parsed = SessionKey::new(&credentials(mode))
                .unwrap()
                .decode(plan.encrypted())
                .unwrap();
            let selected = parsed.selected_entry(&entry).unwrap();
            assert_eq!(selected.history.as_ref().unwrap().get_entries().len(), 1);
            assert!(
                selected
                    .history
                    .as_ref()
                    .unwrap()
                    .get_entries()
                    .first()
                    .unwrap()
                    .fields
                    .get("Title")
                    .unwrap()
                    .get()
                    == "synthetic-original"
            );
            // No filesystem commit took place merely by accepting this edit.
            assert!(storage.read_snapshot("session").unwrap().bytes != plan.encrypted());
            host.save_begin(plan.ticket).unwrap();
            storage
                .commit("session", plan.encrypted(), Some(plan.expected))
                .unwrap();
            let clean = host
                .save_complete(
                    plan.ticket,
                    CommitOutcome::Committed(storage.read_snapshot("session").unwrap()),
                )
                .unwrap();
            assert_eq!((clean.phase, clean.saved_revision), (SavePhase::Clean, 1));
            let recovery = host
                .edit_prepare(
                    token,
                    binding,
                    &entry,
                    &[change("Title", "synthetic-recovery", None)],
                )
                .unwrap();
            host.lock_all().unwrap();
            assert!(host.save_begin(recovery.ticket).is_err());
            let reopened = CoreHost::default();
            let fresh = reopened
                .unlock_with_credentials(&KdbxCodec, recovery.encrypted(), credentials(mode))
                .unwrap();
            assert!(
                reopened
                    .field_value(fresh, &entry, "Password")
                    .unwrap()
                    .value
                    == "synthetic-secret"
            );
        }
    }
    #[test]
    fn staging_failure_preserves_clean_and_dirty_content_revision_and_attempt() {
        let (host, token, binding, entry, _) = setup_edit(0);
        for dirty in [false, true] {
            if dirty {
                host.edit_title(token, binding, &entry, "synthetic-dirty")
                    .unwrap();
            }
            let before = host.save_status(binding).unwrap();
            let value = host.field_value(token, &entry, "Title").unwrap();
            for fields in [
                vec![
                    change("Title", "first", None),
                    change("Title", "duplicate", None),
                ],
                vec![change("Large", &"x".repeat(1024 * 1024 + 1), None)],
            ] {
                assert!(host.edit_prepare(token, binding, &entry, &fields).is_err());
                let after = host.save_status(binding).unwrap();
                assert_eq!(
                    (after.phase, after.revision, after.attempt),
                    (before.phase, before.revision, before.attempt)
                );
                assert!(host.field_value(token, &entry, "Title").unwrap().value == value.value);
            }
        }
    }
    #[test]
    fn staged_model_clone_reserves_original_pool_before_any_copy_or_edit() {
        let encrypted = fixture(0, DatabaseVersion::KDB4(1));
        let pool = std::sync::Arc::new(resident::Budget::new(1024 * 1024, 1024 * 1024));
        let mut document =
            decode_document_with_budget(&encrypted, credentials(0), pool.clone()).unwrap();
        document.session_key = Some(SessionKey::new(&credentials(0)).unwrap());
        let charge = document._resident.charged();
        let reserve = pool.reserve(1024 * 1024 - charge).unwrap();
        let id = document.order[0].uuid().to_string();
        assert!(matches!(
            document.stage_edit(&id, &[change("Title", "synthetic-new", None)]),
            Err(CoreError::ResourceLimit)
        ));
        assert!(document.field_value(&id, "Title").unwrap() == "synthetic-original");
        drop(reserve);
        assert!(
            document
                .stage_edit(&id, &[change("Title", "synthetic-new", None)])
                .is_ok()
        );
        assert!(document.field_value(&id, "Title").unwrap() == "synthetic-original");
    }
    #[test]
    fn revoked_staged_model_never_replaces_original_and_controls_do_not_wait_for_encoder() {
        use std::sync::{Arc, Condvar, Mutex, mpsc};
        use std::time::Duration;
        struct PausedCodec {
            entered: mpsc::Sender<()>,
            resume: Arc<(Mutex<bool>, Condvar)>,
        }
        struct PausedDoc {
            inner: Box<dyn VaultDocument>,
            entered: mpsc::Sender<()>,
            resume: Arc<(Mutex<bool>, Condvar)>,
        }
        impl VaultCodec for PausedCodec {
            fn unlock(
                &self,
                bytes: &[u8],
                password: &str,
            ) -> Result<Box<dyn VaultDocument>, CoreError> {
                Ok(Box::new(PausedDoc {
                    inner: EditableKdbxCodec.unlock(bytes, password)?,
                    entered: self.entered.clone(),
                    resume: self.resume.clone(),
                }))
            }
        }
        impl VaultDocument for PausedDoc {
            fn page(
                &self,
                offset: u64,
                limit: u32,
            ) -> Result<(u64, Vec<vault_domain::EntrySummary>), CoreError> {
                self.inner.page(offset, limit)
            }
            fn field_value(&self, id: &str, name: &str) -> Result<String, CoreError> {
                self.inner.field_value(id, name)
            }
            fn stage_edit(
                &self,
                id: &str,
                fields: &[vault_domain::FieldEdit],
            ) -> Result<vault_application::StagedEdit, CoreError> {
                let staged = self.inner.stage_edit(id, fields)?;
                self.entered.send(()).unwrap();
                let (mutex, changed) = &*self.resume;
                let mut ready = mutex.lock().unwrap();
                while !*ready {
                    ready = changed.wait(ready).unwrap();
                }
                Ok(staged)
            }
        }
        for control in 0..3 {
            let encrypted = fixture(0, DatabaseVersion::KDB4(1));
            let storage = MemoryStorage::default();
            storage.commit("session", &encrypted, None).unwrap();
            let (entered, notified) = mpsc::channel();
            let resume = Arc::new((Mutex::new(false), Condvar::new()));
            let host = Arc::new(CoreHost::default());
            let token = host
                .unlock(
                    &PausedCodec {
                        entered,
                        resume: resume.clone(),
                    },
                    &encrypted,
                    "synthetic-session-password",
                )
                .unwrap();
            let binding = host
                .save_attach(token, &storage.read_snapshot("session").unwrap())
                .unwrap();
            let authority = host.save_status(binding).unwrap().authority;
            let entry = host.page(token, 0, 1).unwrap().entries[0].id.clone();
            let working = host.clone();
            let editing = entry.clone();
            let worker = std::thread::spawn(move || {
                working
                    .edit_prepare(
                        token,
                        binding,
                        &editing,
                        &[change("Title", "synthetic-unpublished", None)],
                    )
                    .err()
            });
            notified.recv_timeout(Duration::from_secs(5)).unwrap();
            let controlling = host.clone();
            let (done, completed) = mpsc::channel();
            let lifecycle = std::thread::spawn(move || {
                match control {
                    0 => controlling.lock_all().unwrap(),
                    1 => controlling
                        .save_revoke_authority(binding, authority)
                        .unwrap(),
                    _ => controlling.shutdown(),
                }
                done.send(()).unwrap();
            });
            let immediate = completed.recv_timeout(Duration::from_secs(5)).is_ok();
            *resume.0.lock().unwrap() = true;
            resume.1.notify_all();
            assert!(immediate);
            lifecycle.join().unwrap();
            assert!(matches!(
                worker.join().unwrap(),
                Some(CoreError::StaleEpoch | CoreError::InvalidHandle)
            ));
            if control == 1 {
                assert!(
                    host.field_value(token, &entry, "Title").unwrap().value == "synthetic-original"
                );
                let status = host.save_status(binding).unwrap();
                assert_eq!(
                    (status.revision, status.attempt, status.phase),
                    (0, None, SavePhase::ReopenRequired)
                );
            }
            assert!(storage.read_snapshot("session").unwrap().bytes == encrypted);
        }
    }
    #[test]
    fn edit_and_group_move_are_staged_as_one_history_snapshot() {
        let mut database = Database::new();
        database.config.version = DatabaseVersion::KDB4(1);
        database.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        let target = {
            let mut root = database.root_mut();
            let mut group = root.add_group();
            group.name = "Synthetic target".into();
            group.id().uuid().to_string()
        };
        let entry = {
            let mut root = database.root_mut();
            let mut entry = root.add_entry();
            entry.set_unprotected(fields::TITLE, "synthetic-original");
            entry.id().uuid().to_string()
        };
        let root = database.root().id().uuid().to_string();
        let mut data = Vec::new();
        database
            .save(&mut data, credentials_key(&credentials(0)).unwrap())
            .unwrap();
        let key = SessionKey::new(&credentials(0)).unwrap();
        let mut document = key.decode(&data).unwrap();
        document.session_key = Some(key);
        let staged = document
            .stage_edit_in_group(
                &entry,
                &[change("Title", "synthetic-moved", None)],
                Some(&target),
            )
            .unwrap();
        assert_eq!(
            staged.document.field_value(&entry, "Title").unwrap(),
            "synthetic-moved"
        );
        assert_eq!(
            staged
                .document
                .entry_location(&entry)
                .unwrap()
                .unwrap()
                .group,
            target
        );
        assert_eq!(staged.document.history_page(&entry, 0, 10).unwrap().0, 1);
        // The source model and its history remain untouched.
        assert_eq!(
            document.field_value(&entry, "Title").unwrap(),
            "synthetic-original"
        );
        assert_eq!(
            document.entry_location(&entry).unwrap().unwrap().group,
            root
        );
        assert_eq!(document.history_page(&entry, 0, 10).unwrap().0, 0);
        // Selecting the current parent is an edit, not a failed move.
        let same = document
            .stage_edit_in_group(&entry, &[change("Notes", "synthetic", None)], Some(&root))
            .unwrap();
        assert_eq!(
            same.document.entry_location(&entry).unwrap().unwrap().group,
            root
        );
        assert_eq!(
            document
                .stage_edit_in_group(
                    &entry,
                    &[change("Title", "synthetic", None)],
                    Some("00000000000000000000000000000000")
                )
                .err(),
            Some(CoreError::NotFound)
        );
        let tags = vec!["synthetic".to_string(), "合成".to_string()];
        let tagged = document
            .stage_edit_with_tags(&entry, &[], None, Some(&tags))
            .unwrap();
        assert_eq!(tagged.document.entry_tags(&entry).unwrap(), tags);
        assert_eq!(tagged.document.history_page(&entry, 0, 10).unwrap().0, 1);
        assert_eq!(
            document
                .stage_edit_with_tags(&entry, &[], None, Some(&["synthetic;invalid".to_string()]))
                .err(),
            Some(CoreError::InvalidArgument)
        );
    }

    #[test]
    fn newly_added_standard_fields_follow_database_protection_unless_explicitly_overridden() {
        let bytes = fixture(0, DatabaseVersion::KDB4(1));
        let key = SessionKey::new(&credentials(0)).unwrap();
        let mut document = key.decode(&bytes).unwrap();
        document.session_key = Some(key);
        document.database.meta.memory_protection = Some(keepass::db::MemoryProtection {
            protect_title: true,
            protect_username: true,
            protect_password: true,
            protect_url: true,
            protect_notes: true,
        });
        let id = document.order[0].uuid().to_string();
        let staged = document
            .stage_edit(
                &id,
                &[
                    change("UserName", "synthetic-user", None),
                    change("Notes", "synthetic-note", None),
                    change("URL", "https://synthetic.invalid", Some(false)),
                ],
            )
            .unwrap();
        let fields = staged.document.entry_fields(&id).unwrap();
        assert!(fields.iter().any(|f| f.name == "UserName" && f.protected));
        assert!(fields.iter().any(|f| f.name == "Notes" && f.protected));
        assert!(fields.iter().any(|f| f.name == "URL" && !f.protected));
    }
}
