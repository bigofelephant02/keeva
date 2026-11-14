//! Database metadata conversion and explicitly confirmed, private staged edits.
use super::*;
#[cfg(feature = "local-write")]
use vault_domain::VaultMetadataEdit;
use vault_domain::VaultSettings;

pub(super) fn settings(document: &KdbxDocument) -> Result<VaultSettings, CoreError> {
    let meta = &document.database.meta;
    if meta
        .database_name
        .as_ref()
        .is_some_and(|name| name.len() > 4096)
    {
        return Err(CoreError::ResourceLimit);
    }
    Ok(VaultSettings {
        name: meta.database_name.clone(),
        history_max_items: meta.history_max_items.map(|n| n as i64),
        history_max_size: meta.history_max_size.map(|n| n as i64),
        recycle_bin_enabled: meta.recyclebin_enabled,
        recycle_bin_group: meta.recyclebin_uuid.map(|id| id.to_string()),
    })
}

#[cfg(feature = "local-write")]
pub(super) fn validate(edit: &VaultMetadataEdit<'_>) -> Result<(), CoreError> {
    if edit.name.is_none()
        && edit.history_max_items.is_none()
        && edit.history_max_size.is_none()
        && edit.recycle_bin_enabled.is_none()
    {
        return Err(CoreError::InvalidArgument);
    }
    if edit.name.is_some_and(|name| {
        vault_domain::input_policy::vault_name(name) != vault_domain::input_policy::Check::Valid
    }) {
        return Err(CoreError::InvalidArgument);
    }
    for value in [edit.history_max_items, edit.history_max_size]
        .into_iter()
        .flatten()
    {
        if value < -1 || isize::try_from(value).is_err() {
            return Err(CoreError::InvalidArgument);
        }
    }
    if (edit.history_max_items.is_some() || edit.history_max_size.is_some())
        && !edit.confirm_history_pruning
    {
        return Err(CoreError::InvalidArgument);
    }
    Ok(())
}

#[cfg(feature = "local-write")]
pub(super) fn prune_charge(document: &KdbxDocument) -> Result<usize, CoreError> {
    let mut count = 0usize;
    let mut scratch = 0;
    for entry in document.database.iter_all_entries() {
        count = count.checked_add(1).ok_or(CoreError::ResourceLimit)?;
        scratch = scratch.max(history::prune_scratch_charge(
            &document.database,
            entry.id(),
        )?);
    }
    count
        .checked_mul(std::mem::size_of::<EntryId>())
        .and_then(|n| n.checked_add(scratch))
        .ok_or(CoreError::ResourceLimit)
}

#[cfg(feature = "local-write")]
pub(super) fn apply(database: &mut Database, edit: VaultMetadataEdit<'_>) -> Result<(), CoreError> {
    validate(&edit)?;
    let now = keepass::db::Times::now();
    let mut changed = false;
    if let Some(name) = edit.name
        && database.meta.database_name.as_deref() != Some(name)
    {
        database.meta.database_name = Some(name.to_owned());
        database.meta.database_name_changed = Some(now);
        changed = true;
    }
    if let Some(value) = edit.history_max_items {
        let value = isize::try_from(value).map_err(|_| CoreError::InvalidArgument)?;
        changed |= database.meta.history_max_items != Some(value);
        database.meta.history_max_items = Some(value);
    }
    if let Some(value) = edit.history_max_size {
        let value = isize::try_from(value).map_err(|_| CoreError::InvalidArgument)?;
        changed |= database.meta.history_max_size != Some(value);
        database.meta.history_max_size = Some(value);
    }
    if let Some(enabled) = edit.recycle_bin_enabled
        && database.meta.recyclebin_enabled != Some(enabled)
    {
        database.meta.recyclebin_enabled = Some(enabled);
        database.meta.recyclebin_changed = Some(now);
        changed = true;
    }
    if changed {
        database.meta.settings_changed = Some(now);
    }
    if edit.history_max_items.is_some() || edit.history_max_size.is_some() {
        let mut entries = Vec::with_capacity(database.iter_all_entries().count());
        entries.extend(database.iter_all_entries().map(|entry| entry.id()));
        for id in entries {
            history::enforce_limits(database, id)?;
        }
    }
    Ok(())
}

#[cfg(all(test, feature = "local-write"))]
mod tests {
    use super::*;
    use std::sync::{Arc, Mutex, mpsc};
    use vault_application::{
        CoreHost, SessionToken,
        save::{RecoveryDraft, RecoveryId, RecoveryPublication, RecoveryStore, SavePhase},
        storage::{MemoryStorage, StorageError, StorageProvider},
    };
    use vault_domain::VaultMutation;

    fn credentials() -> UnlockCredentials<'static> {
        UnlockCredentials {
            password: Some("synthetic metadata only"),
            keyfile: None,
        }
    }
    fn fixture(missing_limits: bool) -> Vec<u8> {
        let mut db = Database::new();
        db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        db.meta.database_name = Some("Synthetic original".into());
        db.meta.history_max_items = (!missing_limits).then_some(7);
        db.meta.history_max_size = (!missing_limits).then_some(4096);
        db.meta.recyclebin_enabled = Some(false);
        for index in 0..2 {
            let mut root = db.root_mut();
            let mut entry = root.add_entry();
            entry.set_unprotected("Title", format!("Synthetic {index}"));
            entry.set_protected("Password", "synthetic preserved");
            entry.add_attachment("current.bin", Value::Unprotected(vec![index, 17, 255]));
            for version in 0..3 {
                let history = entry.history.take();
                let old = (*entry).clone();
                entry.history = history;
                entry.history.get_or_insert_default().append_entry(old);
                entry.set_unprotected("Notes", format!("Synthetic {version}"));
            }
        }
        let mut bytes = Vec::new();
        db.save(
            &mut bytes,
            DatabaseKey::new().with_password("synthetic metadata only"),
        )
        .unwrap();
        bytes
    }
    fn open(bytes: &[u8]) -> KdbxDocument {
        let mut doc = decode_document(bytes, credentials()).unwrap();
        doc.session_key = Some(session_codec::SessionKey::new(&credentials()).unwrap());
        doc
    }
    fn stage(doc: &KdbxDocument, edit: VaultMetadataEdit<'_>) -> vault_application::StagedEdit {
        doc.stage_mutation(VaultMutation::EditMetadata { edit, revision: 0 })
            .unwrap()
    }
    #[test]
    fn name_only_preserves_existing_and_missing_limits_and_entry_content() {
        for missing in [false, true] {
            let original = open(&fixture(missing));
            let before = original.vault_settings().unwrap();
            assert_eq!(before.history_max_items, (!missing).then_some(7));
            let candidate = stage(
                &original,
                VaultMetadataEdit {
                    name: Some("Synthetic renamed"),
                    ..Default::default()
                },
            );
            let reopened = open(&candidate.encrypted);
            let after = reopened.vault_settings().unwrap();
            assert_eq!(after.name.as_deref(), Some("Synthetic renamed"));
            assert_eq!(after.history_max_items, before.history_max_items);
            assert_eq!(after.history_max_size, before.history_max_size);
            assert_eq!(after.recycle_bin_enabled, before.recycle_bin_enabled);
            assert_eq!(after.recycle_bin_group, before.recycle_bin_group);
            assert!(reopened.database.meta.database_name_changed.is_some());
            assert!(reopened.database.meta.settings_changed.is_some());
            assert_eq!(original.vault_settings().unwrap().name, before.name);
            for id in &original.order {
                let id = id.uuid().to_string();
                assert_eq!(
                    reopened.field_value(&id, "Password").unwrap(),
                    original.field_value(&id, "Password").unwrap()
                );
                assert_eq!(
                    reopened.attachment_bytes(&id, "current.bin").unwrap(),
                    original.attachment_bytes(&id, "current.bin").unwrap()
                );
                assert_eq!(reopened.history_page(&id, 0, 100).unwrap().0, 3);
            }
        }
    }
    #[test]
    fn recycle_policy_roundtrip_preserves_group_contents_history_and_attachments() {
        let original = open(&fixture(false));
        let enabled = open(
            &stage(
                &original,
                VaultMetadataEdit {
                    recycle_bin_enabled: Some(true),
                    ..Default::default()
                },
            )
            .encrypted,
        );
        // Enabling is a metadata edit, not an implicit group creation.
        assert_eq!(
            enabled.database.iter_all_groups().count(),
            original.database.iter_all_groups().count()
        );
        assert_eq!(enabled.vault_settings().unwrap().recycle_bin_group, None);
        let id = original.order[0].uuid().to_string();
        let trashed = open(
            &enabled
                .stage_mutation(VaultMutation::TrashEntry { id: &id })
                .unwrap()
                .encrypted,
        );
        let before = trashed.vault_settings().unwrap();
        let disabled = open(
            &stage(
                &trashed,
                VaultMetadataEdit {
                    recycle_bin_enabled: Some(false),
                    ..Default::default()
                },
            )
            .encrypted,
        );
        let after = disabled.vault_settings().unwrap();
        assert_eq!(after.recycle_bin_enabled, Some(false));
        assert_eq!(after.recycle_bin_group, before.recycle_bin_group);
        assert_eq!(after.history_max_items, before.history_max_items);
        assert_eq!(after.history_max_size, before.history_max_size);
        assert_eq!(after.name, before.name);
        assert_eq!(
            disabled.database.iter_all_groups().count(),
            trashed.database.iter_all_groups().count()
        );
        assert_eq!(
            disabled.database.deleted_objects.len(),
            trashed.database.deleted_objects.len()
        );
        assert!(disabled.entry_location(&id).unwrap().unwrap().recycled);
        assert!(disabled.database.meta.recyclebin_changed.is_some());
        for id in &original.order {
            let id = id.uuid().to_string();
            assert!(
                disabled.selected_entry(&id).unwrap().fields
                    == trashed.selected_entry(&id).unwrap().fields
            );
            assert_eq!(disabled.history_page(&id, 0, 100).unwrap().0, 3);
            assert_eq!(
                disabled.attachment_bytes(&id, "current.bin").unwrap(),
                trashed.attachment_bytes(&id, "current.bin").unwrap()
            );
        }
        // Existing recycled data remains restorable even when new trash is disabled.
        let restored = open(
            &disabled
                .stage_mutation(VaultMutation::RestoreEntry {
                    id: &id,
                    destination: None,
                })
                .unwrap()
                .encrypted,
        );
        assert!(!restored.entry_location(&id).unwrap().unwrap().recycled);
        assert_eq!(
            restored.vault_settings().unwrap().recycle_bin_enabled,
            Some(false)
        );
        assert_eq!(
            original.vault_settings().unwrap().recycle_bin_enabled,
            Some(false)
        );
        let reenabled = open(
            &stage(
                &disabled,
                VaultMetadataEdit {
                    recycle_bin_enabled: Some(true),
                    ..Default::default()
                },
            )
            .encrypted,
        );
        assert_eq!(
            reenabled.vault_settings().unwrap().recycle_bin_group,
            before.recycle_bin_group
        );
        assert!(reenabled.entry_location(&id).unwrap().unwrap().recycled);
    }

    #[test]
    fn disabled_recycle_policy_rejects_trash_without_creating_bin_or_partial_batch() {
        let original = open(&fixture(false));
        let id = original.order[0].uuid().to_string();
        let root = original.database.root().id().uuid().to_string();
        for mutation in [
            VaultMutation::TrashEntry { id: &id },
            VaultMutation::TrashGroup { id: &root },
        ] {
            assert!(matches!(
                original.stage_mutation(mutation),
                Err(CoreError::InvalidArgument)
            ));
        }
        let operations = [
            VaultMutation::AddTags {
                id: &id,
                tags: &["synthetic rejected".to_owned()],
            },
            VaultMutation::TrashEntry { id: &id },
        ];
        assert!(matches!(
            original.stage_mutation(VaultMutation::Batch {
                operations: &operations
            }),
            Err(CoreError::InvalidArgument)
        ));
        assert!(original.selected_entry(&id).unwrap().tags.is_empty());
        assert_eq!(original.database.iter_all_groups().count(), 1);
        assert_eq!(original.vault_settings().unwrap().recycle_bin_group, None);
        assert!(original.selected_entry(&id).is_ok());
    }
    #[test]
    fn count_limit_prunes_every_entry_only_in_private_confirmed_candidate() {
        let original = open(&fixture(false));
        let edit = VaultMetadataEdit {
            history_max_items: Some(1),
            ..Default::default()
        };
        assert!(matches!(
            original.stage_mutation(VaultMutation::EditMetadata { edit, revision: 0 }),
            Err(CoreError::InvalidArgument)
        ));
        let candidate = stage(
            &original,
            VaultMetadataEdit {
                confirm_history_pruning: true,
                ..edit
            },
        );
        let reopened = open(&candidate.encrypted);
        for id in &original.order {
            let id = id.uuid().to_string();
            assert_eq!(original.history_page(&id, 0, 100).unwrap().0, 3);
            assert_eq!(reopened.history_page(&id, 0, 100).unwrap().0, 1);
            assert_eq!(
                reopened.history_value(&id, 0, "Notes").unwrap(),
                "Synthetic 1"
            );
        }
        assert_eq!(
            reopened.vault_settings().unwrap().history_max_size,
            Some(4096)
        );
    }
    #[test]
    fn byte_limit_and_unlimited_limits_have_distinct_confirmed_effects() {
        let original = open(&fixture(false));
        for (size, expected) in [(0, 0), (-1, 3)] {
            let candidate = stage(
                &original,
                VaultMetadataEdit {
                    history_max_items: Some(-1),
                    history_max_size: Some(size),
                    confirm_history_pruning: true,
                    ..Default::default()
                },
            );
            let reopened = open(&candidate.encrypted);
            for id in &original.order {
                assert_eq!(
                    reopened
                        .history_page(&id.uuid().to_string(), 0, 100)
                        .unwrap()
                        .0,
                    expected
                );
            }
            assert_eq!(
                reopened.vault_settings().unwrap().history_max_size,
                Some(size)
            );
        }
    }
    #[test]
    fn empty_invalid_and_unconfirmed_edits_are_rejected() {
        let original = open(&fixture(false));
        for edit in [
            VaultMetadataEdit::default(),
            VaultMetadataEdit {
                name: Some(" \t"),
                ..Default::default()
            },
            VaultMetadataEdit {
                name: Some("invalid\nname"),
                ..Default::default()
            },
            VaultMetadataEdit {
                history_max_items: Some(-2),
                confirm_history_pruning: true,
                ..Default::default()
            },
            VaultMetadataEdit {
                history_max_size: Some(-2),
                confirm_history_pruning: true,
                ..Default::default()
            },
            VaultMetadataEdit {
                history_max_size: Some(0),
                ..Default::default()
            },
        ] {
            assert!(matches!(
                original.stage_mutation(VaultMutation::EditMetadata { edit, revision: 0 }),
                Err(CoreError::InvalidArgument)
            ));
        }
    }
    fn host(bytes: &[u8]) -> (Arc<CoreHost>, SessionToken, u64) {
        let host = Arc::new(CoreHost::default());
        let source = host.source_create().unwrap();
        host.source_read_publish(host.source_read_begin(source).unwrap(), bytes)
            .unwrap();
        let token = host
            .unlock_source(&EditableKdbxCodec, source, credentials())
            .unwrap();
        let storage = MemoryStorage::default();
        storage.commit("synthetic", bytes, None).unwrap();
        let binding = host
            .save_attach(token, &storage.read_snapshot("synthetic").unwrap())
            .unwrap();
        (host, token, binding)
    }
    struct Store {
        fail: bool,
    }
    impl RecoveryStore for Store {
        fn persist(
            &self,
            _: RecoveryDraft<'_>,
            publication: &RecoveryPublication<'_>,
        ) -> Result<(), StorageError> {
            if self.fail {
                return Err(StorageError::Unavailable);
            }
            publication.check().map_err(|_| StorageError::Unavailable)
        }
    }
    #[test]
    fn read_only_models_project_settings_without_acquiring_edit_authority() {
        let bytes = fixture(false);
        let model = KdbxCodec
            .unlock_with_credentials(&bytes, credentials())
            .unwrap();
        assert_eq!(model.vault_settings().unwrap().history_max_items, Some(7));
        assert!(matches!(
            model.stage_mutation(VaultMutation::EditMetadata {
                edit: VaultMetadataEdit {
                    name: Some("Synthetic refused"),
                    ..Default::default()
                },
                revision: 0,
            }),
            Err(CoreError::UnsupportedFormat)
        ));
    }
    #[test]
    fn failed_durable_stage_and_stale_revision_do_not_publish_metadata() {
        let (host, token, binding) = host(&fixture(false));
        let mutation = VaultMutation::EditMetadata {
            edit: VaultMetadataEdit {
                name: Some("Synthetic changed"),
                recycle_bin_enabled: Some(true),
                ..Default::default()
            },
            revision: 0,
        };
        assert!(
            host.mutate_recoverable(
                token,
                binding,
                VaultMutation::EditMetadata {
                    edit: VaultMetadataEdit {
                        name: Some("Synthetic pruned"),
                        recycle_bin_enabled: Some(true),
                        history_max_items: Some(0),
                        confirm_history_pruning: true,
                        ..Default::default()
                    },
                    revision: 0
                },
                RecoveryId::new([17; 32]).unwrap(),
                &Store { fail: true }
            )
            .is_err()
        );
        assert_eq!(
            host.vault_settings(token).unwrap().settings.name.as_deref(),
            Some("Synthetic original")
        );
        assert_eq!(host.save_status(binding).unwrap().phase, SavePhase::Clean);
        assert_eq!(
            host.vault_settings(token)
                .unwrap()
                .settings
                .recycle_bin_enabled,
            Some(false)
        );
        for entry in host.page(token, 0, 100).unwrap().entries {
            assert_eq!(
                host.history_page(token, &entry.id, 0, 100).unwrap().total,
                3
            );
        }
        assert_eq!(
            host.vault_settings(token)
                .unwrap()
                .settings
                .history_max_items,
            Some(7)
        );
        let candidate = host
            .mutate_recoverable(
                token,
                binding,
                mutation,
                RecoveryId::new([17; 32]).unwrap(),
                &Store { fail: false },
            )
            .unwrap();
        assert_eq!(host.vault_settings(token).unwrap().revision, 1);
        assert_eq!(
            host.vault_settings(token)
                .unwrap()
                .settings
                .recycle_bin_enabled,
            Some(true)
        );
        assert_eq!(
            open(candidate.encrypted()).vault_name(),
            Some("Synthetic changed")
        );
        host.save_cancel_prepared(candidate.ticket).unwrap();
        assert!(matches!(
            host.mutate_recoverable(
                token,
                binding,
                mutation,
                RecoveryId::new([17; 32]).unwrap(),
                &Store { fail: false }
            ),
            Err(CoreError::Conflict)
        ));
        host.lock(token.handle).unwrap();
        assert!(host.vault_settings(token).is_err());
    }
    struct Paused {
        entered: mpsc::Sender<()>,
        proceed: Mutex<mpsc::Receiver<()>>,
    }
    impl RecoveryStore for Paused {
        fn persist(
            &self,
            _: RecoveryDraft<'_>,
            publication: &RecoveryPublication<'_>,
        ) -> Result<(), StorageError> {
            self.entered.send(()).unwrap();
            self.proceed
                .lock()
                .unwrap()
                .recv_timeout(std::time::Duration::from_secs(5))
                .unwrap();
            publication.check().map_err(|_| StorageError::Unavailable)
        }
    }
    #[test]
    fn lock_and_shutdown_revoke_in_flight_metadata_recovery_publication() {
        for shutdown in [false, true] {
            let (host, token, binding) = host(&fixture(false));
            let (entered, receiving) = mpsc::channel();
            let (resume, proceed) = mpsc::channel();
            let store = Arc::new(Paused {
                entered,
                proceed: Mutex::new(proceed),
            });
            let working = host.clone();
            let worker = std::thread::spawn(move || {
                working.mutate_recoverable(
                    token,
                    binding,
                    VaultMutation::EditMetadata {
                        edit: VaultMetadataEdit {
                            name: Some("Synthetic never published"),
                            recycle_bin_enabled: Some(true),
                            ..Default::default()
                        },
                        revision: 0,
                    },
                    RecoveryId::new([19; 32]).unwrap(),
                    store.as_ref(),
                )
            });
            let reached = receiving
                .recv_timeout(std::time::Duration::from_secs(3))
                .is_ok();
            if shutdown {
                host.shutdown();
            } else {
                host.lock(token.handle).unwrap();
            }
            resume.send(()).unwrap();
            assert!(worker.join().unwrap().is_err());
            assert!(reached);
            assert!(host.vault_settings(token).is_err());
        }
    }
}
