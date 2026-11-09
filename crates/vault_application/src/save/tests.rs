use super::*;
use crate::{VaultCodec, VaultDocument};
use vault_domain::EntrySummary;
struct Codec;
struct Model {
    title: String,
}
impl VaultCodec for Codec {
    fn unlock(&self, input: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
        Ok(Box::new(Model {
            title: String::from_utf8(input.to_vec()).map_err(|_| CoreError::InvalidDatabase)?,
        }))
    }
}
impl VaultDocument for Model {
    fn page(&self, _: u64, _: u32) -> Result<(u64, Vec<EntrySummary>), CoreError> {
        Ok((
            1,
            vec![EntrySummary {
                id: "entry".into(),
                title: Some(self.title.clone()),
                username: None,
                    icon_index: None, entry_type: None, created_at: None, modified_at: None,
            }],
        ))
    }
    fn edit_title(&mut self, id: &str, title: &str) -> Result<(), CoreError> {
        if id != "entry" {
            return Err(CoreError::NotFound);
        }
        self.title = title.into();
        Ok(())
    }
    fn encode(&self, _: UnlockCredentials<'_>) -> Result<Vec<u8>, CoreError> {
        Ok(self.title.as_bytes().to_vec())
    }
}
fn credentials() -> UnlockCredentials<'static> {
    UnlockCredentials {
        password: Some("synthetic"),
        keyfile: None,
    }
}
fn isolated_host() -> CoreHost {
    CoreHost {
        plan_budget: std::sync::Arc::new(crate::byte_budget::ByteBudget::new(
            plan_budget::IMAGE_PLAN_BYTES,
        )),
        ..CoreHost::default()
    }
}
fn setup() -> (CoreHost, SessionToken, u64) {
    let host = isolated_host();
    let token = host.unlock(&Codec, b"old", "synthetic").unwrap();
    let id = host
        .save_attach(
            token,
            &EncryptedSnapshot {
                bytes: b"old".to_vec(),
                version: StorageVersion(100),
            },
        )
        .unwrap();
    (host, token, id)
}
#[test]
fn backup_restore_ticket_requires_clean_state_and_rejects_a_later_edit() {
    let (host, token, id) = setup();
    let ticket = host.backup_restore_ticket(token, id).unwrap();
    assert_eq!(host.backup_restore_publication(ticket, || 7).unwrap(), 7);
    assert_eq!(
        host.edit_title(token, id, "entry", "new"),
        Err(CoreError::Conflict)
    );
    assert!(host.backup_restore_ticket(token, id).is_err());
    host.backup_restore_finish(ticket, false).unwrap();
    host.edit_title(token, id, "entry", "new").unwrap();
    let called = std::cell::Cell::new(false);
    assert!(
        host.backup_restore_publication(ticket, || called.set(true))
            .is_err()
    );
    assert!(!called.get());
    assert!(matches!(
        host.backup_restore_ticket(token, id),
        Err(CoreError::Conflict)
    ));
}

#[test]
fn backup_restore_retires_only_its_exact_saved_marker_and_keeps_retry_editable() {
    let (host, token, id) = setup();
    let source = RecoveryId::new([42; 32]).unwrap();
    let base = {
        let mut state = host.state().unwrap();
        let b = state.saves.bindings.get_mut(&id).unwrap();
        b.recovery = Some((source, b.base));
        b.base
    };
    let ticket = host.backup_restore_ticket(token, id).unwrap();
    assert_eq!(
        host.backup_restore_recovery_retired(
            ticket,
            source,
            EncryptedIdentity::of(b"another candidate")
        ),
        Err(CoreError::Conflict)
    );
    assert_eq!(
        host.backup_restore_recovery_retired(ticket, RecoveryId::new([43; 32]).unwrap(), base),
        Err(CoreError::Conflict)
    );
    assert!(host.state().unwrap().saves.bindings[&id].recovery.is_some());
    host.backup_restore_recovery_retired(ticket, source, base)
        .unwrap();
    assert!(host.state().unwrap().saves.bindings[&id].recovery.is_none());
    host.backup_restore_finish(ticket, false).unwrap();
    host.edit_title(token, id, "entry", "retry after failed replacement")
        .unwrap();
}

#[test]
fn a_retired_restore_ticket_cannot_clear_a_recovery_marker() {
    let (host, token, id) = setup();
    let source = RecoveryId::new([42; 32]).unwrap();
    let base = host.state().unwrap().saves.bindings[&id].base;
    let ticket = host.backup_restore_ticket(token, id).unwrap();
    host.backup_restore_finish(ticket, false).unwrap();
    host.state()
        .unwrap()
        .saves
        .bindings
        .get_mut(&id)
        .unwrap()
        .recovery = Some((source, base));
    assert!(
        host.backup_restore_recovery_retired(ticket, source, base)
            .is_err()
    );
    assert!(host.state().unwrap().saves.bindings[&id].recovery.is_some());
}

#[test]
fn backup_restore_old_authority_is_not_revived_by_reauthorization() {
    let (host, token, id) = setup();
    let old = host.backup_restore_ticket(token, id).unwrap();
    host.save_revoke_authority(id, host.save_status(id).unwrap().authority)
        .unwrap();
    assert!(host.backup_restore_publication(old, || ()).is_err());
    host.save_reauthorize(
        id,
        token,
        &EncryptedSnapshot {
            bytes: b"old".to_vec(),
            version: StorageVersion(101),
        },
    )
    .unwrap();
    assert!(host.backup_restore_publication(old, || ()).is_err());
    let fresh = host.backup_restore_ticket(token, id).unwrap();
    assert!(host.backup_restore_publication(fresh, || ()).is_ok());
    let (other, _, _) = setup();
    assert!(other.backup_restore_publication(fresh, || ()).is_err());
}

#[test]
fn backup_restore_source_refresh_or_revoke_retires_the_old_ticket() {
    for refresh in [false, true] {
        let (host, source, token, id) = source_setup();
        let ticket = host.backup_restore_ticket(token, id).unwrap();
        if refresh {
            let reading = host.source_read_begin(source).unwrap();
            assert!(host.backup_restore_publication(ticket, || ()).is_err());
            host.source_read_publish(reading, b"new-source").unwrap();
        } else {
            host.source_revoke(source).unwrap();
        }
        assert!(host.backup_restore_publication(ticket, || ()).is_err());
    }
}

#[test]
fn backup_restore_late_completion_never_locks_a_new_session() {
    let (host, token, id) = setup();
    let ticket = host.backup_restore_ticket(token, id).unwrap();
    host.lock_all().unwrap();
    let fresh = host.unlock(&Codec, b"fresh", "synthetic").unwrap();
    assert!(host.backup_restore_finish(ticket, true).is_err());
    assert!(host.status(fresh.handle).unwrap().unlocked);
    assert_eq!(
        host.page(fresh, 0, 1).unwrap().entries[0].title.as_deref(),
        Some("fresh")
    );
}

#[test]
fn backup_restore_success_closes_old_sessions_but_cancel_keeps_the_model() {
    let (host, token, id) = setup();
    let cancelled = host.backup_restore_ticket(token, id).unwrap();
    host.backup_restore_finish(cancelled, false).unwrap();
    assert!(host.status(token.handle).unwrap().unlocked);
    assert_eq!(host.save_status(id).unwrap().phase, SavePhase::Clean);
    let successful = host.backup_restore_ticket(token, id).unwrap();
    host.backup_restore_finish(successful, true).unwrap();
    assert!(host.page(token, 0, 1).is_err());
    assert!(host.backup_restore_publication(successful, || ()).is_err());
}

#[test]
fn backup_restore_inflight_work_is_revoked_without_holding_core_during_the_wait() {
    use std::sync::{
        Arc, Barrier,
        atomic::{AtomicBool, Ordering},
    };
    for mode in 0..3 {
        let (host, token, id) = setup();
        let host = Arc::new(host);
        let ticket = host.backup_restore_ticket(token, id).unwrap();
        let entered = Arc::new(Barrier::new(2));
        let resume = Arc::new(Barrier::new(2));
        let called = Arc::new(AtomicBool::new(false));
        let worker = {
            let host = host.clone();
            let entered = entered.clone();
            let resume = resume.clone();
            let called = called.clone();
            std::thread::spawn(move || {
                entered.wait();
                resume.wait();
                host.backup_restore_publication(ticket, || called.store(true, Ordering::SeqCst))
                    .is_err()
            })
        };
        entered.wait();
        match mode {
            0 => {
                host.lock(token.handle).unwrap();
            }
            1 => host.shutdown(),
            _ => host
                .save_revoke_authority(id, host.save_status(id).unwrap().authority)
                .unwrap(),
        }
        resume.wait();
        assert!(worker.join().unwrap());
        assert!(!called.load(Ordering::SeqCst));
    }
}

#[test]
fn edit_encode_save_and_revision_are_owned_by_core() {
    let (host, token, id) = setup();
    assert_eq!(host.save_status(id).unwrap().phase, SavePhase::Clean);
    assert_eq!(
        host.edit_title(token, id, "absent", "new"),
        Err(CoreError::NotFound)
    );
    assert_eq!(host.page(token, 0, 1).unwrap().revision, 0);
    host.edit_title(token, id, "entry", "new").unwrap();
    assert_eq!(host.page(token, 0, 1).unwrap().revision, 1);
    let plan = host.save_prepare(token, id, credentials()).unwrap();
    assert_eq!(plan.encrypted(), b"new");
    assert_eq!(
        host.edit_title(token, id, "entry", "later"),
        Err(CoreError::Conflict)
    );
    host.save_begin(plan.ticket).unwrap();
    let called = std::cell::Cell::new(false);
    host.save_publication(plan.ticket, || called.set(true))
        .unwrap();
    assert!(called.get());
    let status = host
        .save_complete(
            plan.ticket,
            CommitOutcome::Committed(EncryptedSnapshot {
                version: StorageVersion(101),
                bytes: plan.encrypted().to_vec(),
            }),
        )
        .unwrap();
    assert_eq!(status.phase, SavePhase::Clean);
    assert_eq!(status.revision, status.saved_revision);
    assert_eq!(host.save_begin(plan.ticket), Err(CoreError::StaleEpoch));
}
#[cfg(feature = "local-write")]
#[test]
fn attachment_draft_requires_exact_revision_and_cannot_silently_drop_unsupported_binaries() {
    struct Store(std::sync::atomic::AtomicUsize);
    impl RecoveryStore for Store {
        fn persist(
            &self,
            _: RecoveryDraft<'_>,
            _: &RecoveryPublication<'_>,
        ) -> Result<(), StorageError> {
            self.0.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
            Err(StorageError::Unavailable)
        }
    }
    let store = Store(std::sync::atomic::AtomicUsize::new(0));
    let (host, token, binding) = setup();
    let additions = [vault_domain::NewAttachment {
        name: "synthetic.bin",
        data: &[1],
    }];
    let edit = vault_domain::EntryEdit {
        id: "entry",
        fields: &[],
        group: None,
        tags: None,
        remove_attachments: &[],
        add_attachments: &additions,
    };
    let source = RecoveryId::new([41; 32]).unwrap();
    assert!(matches!(
        host.edit_prepare_recoverable_with_attachments(token, binding, 1, edit, source, &store),
        Err(CoreError::Conflict)
    ));
    assert!(matches!(
        host.edit_prepare_recoverable_with_attachments(token, binding, 0, edit, source, &store),
        Err(CoreError::UnsupportedFormat)
    ));
    assert_eq!(store.0.load(std::sync::atomic::Ordering::SeqCst), 0);
    let state = host.save_status(binding).unwrap();
    assert_eq!(state.revision, 0);
    assert_eq!(state.phase, SavePhase::Clean);
    assert_eq!(
        host.page(token, 0, 1).unwrap().entries[0].title.as_deref(),
        Some("old")
    );
}
#[test]
fn uncertainty_needs_actual_snapshot_even_if_journal_was_cleaned() {
    let (host, token, id) = setup();
    host.edit_title(token, id, "entry", "new").unwrap();
    let plan = host.save_prepare(token, id, credentials()).unwrap();
    host.save_begin(plan.ticket).unwrap();
    let status = host
        .save_complete(
            plan.ticket,
            CommitOutcome::Failed(StorageError::CommitUncertain),
        )
        .unwrap();
    assert_eq!(status.phase, SavePhase::Uncertain);
    assert_eq!(host.save_detach(id), Err(CoreError::Conflict));
    assert_eq!(
        host.save_reconcile(
            id,
            status.attempt.unwrap(),
            &EncryptedSnapshot {
                bytes: b"external".to_vec(),
                version: StorageVersion(102)
            }
        ),
        Err(CoreError::Conflict)
    );
    assert_eq!(host.save_status(id).unwrap().attempt, status.attempt);
    assert_eq!(
        host.save_reconcile(
            id,
            status.attempt.unwrap(),
            &EncryptedSnapshot {
                bytes: plan.encrypted().to_vec(),
                version: StorageVersion(103)
            }
        )
        .unwrap(),
        SaveResolution::CandidatePresent
    );
    assert_eq!(host.save_status(id).unwrap().phase, SavePhase::Clean);
}
#[test]
fn lock_revoke_close_and_lock_all_reject_late_publication_and_saved_results() {
    for kind in 0..4 {
        let (host, token, id) = setup();
        host.edit_title(token, id, "entry", "new").unwrap();
        let plan = host.save_prepare(token, id, credentials()).unwrap();
        host.save_begin(plan.ticket).unwrap();
        match kind {
            0 => {
                host.lock(token.handle).unwrap();
            }
            1 => host.save_revoke(id).unwrap(),
            2 => host.close(token.handle).unwrap(),
            _ => host.lock_all().unwrap(),
        }
        let called = std::cell::Cell::new(false);
        assert!(
            host.save_publication(plan.ticket, || called.set(true))
                .is_err()
        );
        assert!(!called.get());
        assert!(
            host.save_complete(
                plan.ticket,
                CommitOutcome::Committed(EncryptedSnapshot {
                    version: StorageVersion(200),
                    bytes: plan.encrypted().to_vec()
                })
            )
            .is_err()
        );
        let status = host.save_status(id).unwrap();
        assert_eq!(status.phase, SavePhase::Uncertain);
        assert_eq!(
            host.save_reconcile(
                id,
                status.attempt.unwrap(),
                &EncryptedSnapshot {
                    bytes: plan.encrypted().to_vec(),
                    version: StorageVersion(201)
                }
            )
            .unwrap(),
            SaveResolution::CandidatePresent
        );
        assert_eq!(
            host.save_status(id).unwrap().phase,
            SavePhase::ReopenRequired
        );
        let reopened = host.unlock(&Codec, plan.encrypted(), "synthetic").unwrap();
        host.save_reattach(
            id,
            reopened,
            &EncryptedSnapshot {
                bytes: plan.encrypted().to_vec(),
                version: StorageVersion(201),
            },
        )
        .unwrap();
        assert_eq!(host.save_status(id).unwrap().phase, SavePhase::Clean);
    }
}
#[test]
fn incorrect_success_identity_cannot_clear_dirty() {
    let (host, token, id) = setup();
    host.edit_title(token, id, "entry", "new").unwrap();
    let plan = host.save_prepare(token, id, credentials()).unwrap();
    host.save_begin(plan.ticket).unwrap();
    let status = host
        .save_complete(
            plan.ticket,
            CommitOutcome::Committed(EncryptedSnapshot {
                version: StorageVersion(200),
                bytes: b"external".to_vec(),
            }),
        )
        .unwrap();
    assert_eq!(status.phase, SavePhase::Uncertain);
    host.save_reconcile(
        id,
        status.attempt.unwrap(),
        &EncryptedSnapshot {
            bytes: b"old".to_vec(),
            version: StorageVersion(201),
        },
    )
    .unwrap();
    assert_eq!(host.save_status(id).unwrap().phase, SavePhase::Dirty);
}

#[test]
fn detaching_or_reauthorizing_does_not_forget_unsaved_revision() {
    let (host, token, id) = setup();
    host.edit_title(token, id, "entry", "new").unwrap();
    host.save_revoke(id).unwrap();
    let observed = EncryptedSnapshot {
        bytes: b"old".to_vec(),
        version: StorageVersion(101),
    };
    assert_eq!(
        host.save_reattach(id, token, &observed),
        Err(CoreError::Conflict)
    );
    host.save_reauthorize(id, token, &observed).unwrap();
    assert_eq!(host.save_status(id).unwrap().phase, SavePhase::Dirty);
    host.save_detach(id).unwrap();
    let rebound = host.save_attach(token, &observed).unwrap();
    let status = host.save_status(rebound).unwrap();
    assert_eq!(status.phase, SavePhase::Dirty);
    assert_eq!(status.revision, 1);
    assert_eq!(status.saved_revision, 0);
}
#[test]
fn recovery_cannot_race_a_live_prepared_or_saving_attempt() {
    let (host, token, id) = setup();
    host.edit_title(token, id, "entry", "new").unwrap();
    let plan = host.save_prepare(token, id, credentials()).unwrap();
    let attempt = host.save_status(id).unwrap().attempt.unwrap();
    let observed = EncryptedSnapshot {
        bytes: b"new".to_vec(),
        version: StorageVersion(102),
    };
    assert_eq!(
        host.save_reconcile(id, attempt, &observed),
        Err(CoreError::Conflict)
    );
    host.save_begin(plan.ticket).unwrap();
    assert_eq!(
        host.save_reconcile(id, attempt, &observed),
        Err(CoreError::Conflict)
    );
}

struct SlowCodec {
    entered: std::sync::Arc<std::sync::Barrier>,
    resume: std::sync::Arc<std::sync::Barrier>,
}
struct SlowModel {
    entered: std::sync::Arc<std::sync::Barrier>,
    resume: std::sync::Arc<std::sync::Barrier>,
}
impl VaultCodec for SlowCodec {
    fn unlock(&self, _: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
        Ok(Box::new(SlowModel {
            entered: self.entered.clone(),
            resume: self.resume.clone(),
        }))
    }
}
impl VaultDocument for SlowModel {
    fn page(&self, _: u64, _: u32) -> Result<(u64, Vec<EntrySummary>), CoreError> {
        Ok((0, vec![]))
    }
    fn edit_title(&mut self, _: &str, _: &str) -> Result<(), CoreError> {
        Ok(())
    }
    fn encode(&self, _: UnlockCredentials<'_>) -> Result<Vec<u8>, CoreError> {
        self.entered.wait();
        self.resume.wait();
        Ok(b"new".to_vec())
    }
}
#[test]
fn encoding_does_not_hold_lifecycle_lock_and_late_plan_is_revoked() {
    use std::{
        sync::{Arc, Barrier, mpsc},
        time::Duration,
    };
    for kind in 0..4 {
        let entered = Arc::new(Barrier::new(2));
        let resume = Arc::new(Barrier::new(2));
        let host = Arc::new(isolated_host());
        let token = host
            .unlock(
                &SlowCodec {
                    entered: entered.clone(),
                    resume: resume.clone(),
                },
                b"old",
                "synthetic",
            )
            .unwrap();
        let id = host
            .save_attach(
                token,
                &EncryptedSnapshot {
                    bytes: b"old".to_vec(),
                    version: StorageVersion(100),
                },
            )
            .unwrap();
        host.edit_title(token, id, "entry", "new").unwrap();
        let encoding = host.clone();
        let worker =
            std::thread::spawn(move || encoding.save_prepare(token, id, credentials()).err());
        entered.wait();
        let cancelling = host.clone();
        let (sender, receiver) = mpsc::channel();
        let cancel = std::thread::spawn(move || {
            match kind {
                0 => {
                    cancelling.lock(token.handle).unwrap();
                }
                1 => cancelling.save_revoke(id).unwrap(),
                2 => cancelling.lock_all().unwrap(),
                _ => cancelling.shutdown(),
            }
            let _ = sender.send(());
        });
        let stopped = receiver.recv_timeout(Duration::from_secs(2));
        resume.wait();
        cancel.join().unwrap();
        assert!(stopped.is_ok());
        assert!(worker.join().unwrap().is_some());
        if kind < 3 {
            let status = host.save_status(id).unwrap();
            assert_eq!(status.attempt, None);
            assert_eq!(status.phase, SavePhase::ReopenRequired);
        }
    }
}

fn source_setup() -> (CoreHost, u64, SessionToken, u64) {
    let host = isolated_host();
    let source = host.source_create().unwrap();
    let ticket = host.source_read_begin(source).unwrap();
    host.source_read_publish(ticket, b"old").unwrap();
    let token = host.unlock_source(&Codec, source, credentials()).unwrap();
    let id = host
        .save_attach(
            token,
            &EncryptedSnapshot {
                bytes: b"old".to_vec(),
                version: StorageVersion(100),
            },
        )
        .unwrap();
    (host, source, token, id)
}
#[test]
fn source_revoke_and_other_session_lock_revoke_save() {
    for kind in 2..4 {
        let (host, source, token, id) = source_setup();
        host.edit_title(token, id, "entry", "new").unwrap();
        let plan = host.save_prepare(token, id, credentials()).unwrap();
        host.save_begin(plan.ticket).unwrap();
        if kind == 2 {
            host.source_revoke(source).unwrap();
        } else {
            let other = host.unlock_source(&Codec, source, credentials()).unwrap();
            host.lock(other.handle).unwrap();
        }
        let called = std::cell::Cell::new(false);
        assert!(
            host.save_publication(plan.ticket, || called.set(true))
                .is_err()
        );
        assert!(!called.get());
        assert_eq!(host.save_status(id).unwrap().phase, SavePhase::Uncertain);
    }
}
#[test]
fn successful_save_updates_source_cache_and_revokes_other_old_models() {
    let (host, source, token, id) = source_setup();
    let other = host.unlock_source(&Codec, source, credentials()).unwrap();
    host.edit_title(token, id, "entry", "new").unwrap();
    let plan = host.save_prepare(token, id, credentials()).unwrap();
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
    assert_eq!(host.page(other, 0, 1).err(), Some(CoreError::InvalidHandle));
    let reopened = host.unlock_source(&Codec, source, credentials()).unwrap();
    assert!(
        host.page(reopened, 0, 1).unwrap().entries[0]
            .title
            .as_deref()
            == Some("new")
    );
    // A second save proves that the current binding received the new source epoch.
    host.edit_title(token, id, "entry", "next").unwrap();
    assert!(host.save_prepare(token, id, credentials()).is_ok());
}
#[test]
fn post_commit_cache_budget_failure_is_uncertain_and_stale_cache_cannot_unlock() {
    use std::sync::{Arc, Barrier};
    struct PausedDecode {
        entered: Arc<Barrier>,
        resume: Arc<Barrier>,
    }
    impl VaultCodec for PausedDecode {
        fn unlock(
            &self,
            bytes: &[u8],
            password: &str,
        ) -> Result<Box<dyn VaultDocument>, CoreError> {
            self.entered.wait();
            self.resume.wait();
            Codec.unlock(bytes, password)
        }
    }
    let (host, source, token, id) = source_setup();
    let host = Arc::new(host);
    let entered = Arc::new(Barrier::new(2));
    let resume = Arc::new(Barrier::new(2));
    let decoder = PausedDecode {
        entered: entered.clone(),
        resume: resume.clone(),
    };
    let decoding_host = host.clone();
    let pending =
        std::thread::spawn(move || decoding_host.unlock_source(&decoder, source, credentials()));
    entered.wait();
    host.edit_title(token, id, "entry", "larger-new").unwrap();
    let plan = host.save_prepare(token, id, credentials()).unwrap();
    host.save_begin(plan.ticket).unwrap();
    // Fill the real encrypted-source budget, without decoding the other blobs.
    for length in [MAX_SNAPSHOT_BYTES, MAX_SNAPSHOT_BYTES - 3] {
        let extra = host.source_create().unwrap();
        let ticket = host.source_read_begin(extra).unwrap();
        host.source_read_publish(ticket, &vec![0; length]).unwrap();
    }
    let status = host
        .save_complete(
            plan.ticket,
            CommitOutcome::Committed(EncryptedSnapshot {
                bytes: plan.encrypted().to_vec(),
                version: StorageVersion(101),
            }),
        )
        .unwrap();
    // Decoding started before cache invalidation cannot publish the old model
    // afterwards, even though its encrypted input was already copied out.
    resume.wait();
    assert_eq!(pending.join().unwrap().err(), Some(CoreError::StaleEpoch));
    assert_eq!(status.phase, SavePhase::Uncertain);
    assert!(status.attempt.is_some());
    assert_eq!(
        host.unlock_source(&Codec, source, credentials()).err(),
        Some(CoreError::NotFound)
    );
    assert_eq!(host.page(token, 0, 1).err(), Some(CoreError::InvalidHandle));
}

#[test]
fn refresh_cannot_discard_dirty_model_and_one_source_has_one_edit_binding() {
    let (host, source, token, id) = source_setup();
    let other = host.unlock_source(&Codec, source, credentials()).unwrap();
    let observed = EncryptedSnapshot {
        bytes: b"old".to_vec(),
        version: StorageVersion(100),
    };
    assert_eq!(host.save_attach(other, &observed), Err(CoreError::Conflict));
    host.edit_title(token, id, "entry", "new").unwrap();
    assert_eq!(
        host.source_read_begin(source).err(),
        Some(CoreError::Conflict)
    );
    assert!(host.page(token, 0, 1).unwrap().entries[0].title.as_deref() == Some("new"));
    let plan = host.save_prepare(token, id, credentials()).unwrap();
    host.save_begin(plan.ticket).unwrap();
    assert_eq!(
        host.source_read_begin(source).err(),
        Some(CoreError::Conflict)
    );
    // Explicit security lock drops the dirty model and then permits a refresh.
    host.lock(token.handle).unwrap();
    assert!(host.source_read_begin(source).is_ok());
}
#[test]
fn recovery_after_lock_updates_read_cache_without_reviving_old_token() {
    let (host, source, token, id) = source_setup();
    host.edit_title(token, id, "entry", "new").unwrap();
    let plan = host.save_prepare(token, id, credentials()).unwrap();
    host.save_begin(plan.ticket).unwrap();
    host.lock(token.handle).unwrap();
    let attempt = host.save_status(id).unwrap().attempt.unwrap();
    host.save_reconcile(
        id,
        attempt,
        &EncryptedSnapshot {
            bytes: plan.encrypted().to_vec(),
            version: StorageVersion(103),
        },
    )
    .unwrap();
    assert_eq!(
        host.save_status(id).unwrap().phase,
        SavePhase::ReopenRequired
    );
    assert!(host.page(token, 0, 1).is_err());
    let reopened = host.unlock_source(&Codec, source, credentials()).unwrap();
    assert!(
        host.page(reopened, 0, 1).unwrap().entries[0]
            .title
            .as_deref()
            == Some("new")
    );
}

#[test]
fn revoked_encoders_still_hold_admission_until_their_workers_return() {
    use std::sync::{Arc, Barrier};
    let host = Arc::new(isolated_host());
    let entered = Arc::new(Barrier::new(5));
    let resume = Arc::new(Barrier::new(5));
    let mut workers = Vec::new();
    for _ in 0..4 {
        let token = host
            .unlock(
                &SlowCodec {
                    entered: entered.clone(),
                    resume: resume.clone(),
                },
                b"old",
                "synthetic",
            )
            .unwrap();
        let id = host
            .save_attach(
                token,
                &EncryptedSnapshot {
                    bytes: b"old".to_vec(),
                    version: StorageVersion(100),
                },
            )
            .unwrap();
        host.edit_title(token, id, "entry", "new").unwrap();
        let working = host.clone();
        workers.push(std::thread::spawn(move || {
            working.save_prepare(token, id, credentials()).err()
        }));
    }
    entered.wait();
    host.lock_all().unwrap();
    let token = host.unlock(&Codec, b"old", "synthetic").unwrap();
    let id = host
        .save_attach(
            token,
            &EncryptedSnapshot {
                bytes: b"old".to_vec(),
                version: StorageVersion(100),
            },
        )
        .unwrap();
    host.edit_title(token, id, "entry", "new").unwrap();
    let refused = host.save_prepare(token, id, credentials()).err();
    resume.wait();
    for worker in workers {
        assert!(worker.join().unwrap().is_some());
    }
    assert_eq!(refused, Some(CoreError::ResourceLimit));
    let plan = host.save_prepare(token, id, credentials()).unwrap();
    host.save_cancel_prepared(plan.ticket).unwrap();
    assert_eq!(host.save_status(id).unwrap().phase, SavePhase::Dirty);
    let again = host.save_prepare(token, id, credentials()).unwrap();
    host.save_begin(again.ticket).unwrap();
    assert_eq!(
        host.save_cancel_prepared(again.ticket),
        Err(CoreError::Conflict)
    );
}

#[test]
fn delayed_old_authority_observer_cannot_revoke_a_fresh_grant() {
    let (host, token, id) = setup();
    let old = host.save_status(id).unwrap().authority;
    host.save_revoke_authority(id, old).unwrap();
    host.save_reauthorize(
        id,
        token,
        &EncryptedSnapshot {
            bytes: b"old".to_vec(),
            version: StorageVersion(101),
        },
    )
    .unwrap();
    let fresh = host.save_status(id).unwrap().authority;
    assert_ne!(old, fresh);
    assert_eq!(
        host.save_revoke_authority(id, old),
        Err(CoreError::StaleEpoch)
    );
    host.edit_title(token, id, "entry", "new").unwrap();
    host.save_revoke_authority(id, fresh).unwrap();
    assert!(host.save_prepare(token, id, credentials()).is_err());
}

#[test]
fn plan_quota_follows_buffer_after_cancel_lock_shutdown_and_successful_commit() {
    use crate::byte_budget::ByteBudget;
    use std::sync::Arc;
    for control in 0..4 {
        let pool = Arc::new(ByteBudget::new(plan_budget::MAX_RESERVATION));
        let (mut host, token, id) = setup();
        host.plan_budget = pool.clone();
        host.edit_title(token, id, "entry", "new").unwrap();
        let plan = host.save_prepare(token, id, credentials()).unwrap();
        match control {
            0 => host.save_cancel_prepared(plan.ticket).unwrap(),
            1 => {
                host.lock(token.handle).unwrap();
            }
            2 => host.shutdown(),
            _ => {
                host.save_begin(plan.ticket).unwrap();
                assert_eq!(
                    host.save_complete(
                        plan.ticket,
                        CommitOutcome::Committed(EncryptedSnapshot {
                            bytes: plan.encrypted().to_vec(),
                            version: StorageVersion(101)
                        })
                    )
                    .unwrap()
                    .phase,
                    SavePhase::Clean
                );
            }
        }
        drop(host);
        let (mut next, token, id) = setup();
        next.plan_budget = pool.clone();
        next.edit_title(token, id, "entry", "new").unwrap();
        assert_eq!(
            next.save_prepare(token, id, credentials()).err(),
            Some(CoreError::ResourceLimit)
        );
        assert_eq!(next.save_status(id).unwrap().phase, SavePhase::Dirty);
        assert!(next.save_status(id).unwrap().attempt.is_none());
        assert!(plan.encrypted() == b"new");
        drop(plan);
        let ready = next.save_prepare(token, id, credentials()).unwrap();
        next.save_cancel_prepared(ready.ticket).unwrap();
        drop(ready);
        assert!(pool.reserve(plan_budget::MAX_RESERVATION).is_ok());
    }
    let defaults = [CoreHost::default(), CoreHost::default()];
    assert!(Arc::ptr_eq(
        &defaults[0].plan_budget,
        &defaults[1].plan_budget
    ));
}

#[test]
fn quota_refusal_precedes_encode_and_oversized_capacity_does_not_publish_plan() {
    use std::sync::{
        Arc,
        atomic::{AtomicUsize, Ordering},
    };
    struct CountingCodec {
        calls: Arc<AtomicUsize>,
        capacity: usize,
    }
    struct CountingModel {
        calls: Arc<AtomicUsize>,
        capacity: usize,
    }
    impl VaultCodec for CountingCodec {
        fn unlock(&self, _: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
            Ok(Box::new(CountingModel {
                calls: self.calls.clone(),
                capacity: self.capacity,
            }))
        }
    }
    impl VaultDocument for CountingModel {
        fn page(&self, _: u64, _: u32) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            Ok((0, vec![]))
        }
        fn edit_title(&mut self, _: &str, _: &str) -> Result<(), CoreError> {
            Ok(())
        }
        fn encode(&self, _: UnlockCredentials<'_>) -> Result<Vec<u8>, CoreError> {
            self.calls.fetch_add(1, Ordering::Relaxed);
            let mut bytes = Vec::with_capacity(self.capacity);
            if self.capacity > 0 {
                bytes.extend_from_slice(b"new");
            }
            Ok(bytes)
        }
    }
    let pool = Arc::new(crate::byte_budget::ByteBudget::new(
        plan_budget::MAX_RESERVATION,
    ));
    let calls = Arc::new(AtomicUsize::new(0));
    for capacity in [0, 3, MAX_SNAPSHOT_BYTES + 1] {
        let mut host = isolated_host();
        host.plan_budget = pool.clone();
        let token = host
            .unlock(
                &CountingCodec {
                    calls: calls.clone(),
                    capacity,
                },
                b"old",
                "synthetic",
            )
            .unwrap();
        let id = host
            .save_attach(
                token,
                &EncryptedSnapshot {
                    bytes: b"old".to_vec(),
                    version: StorageVersion(1),
                },
            )
            .unwrap();
        host.edit_title(token, id, "entry", "new").unwrap();
        let blocker = pool.reserve(plan_budget::MAX_RESERVATION).unwrap();
        let before = calls.load(Ordering::Relaxed);
        assert_eq!(
            host.save_prepare(token, id, credentials()).err(),
            Some(CoreError::ResourceLimit)
        );
        assert_eq!(calls.load(Ordering::Relaxed), before);
        assert_eq!(host.save_status(id).unwrap().phase, SavePhase::Dirty);
        drop(blocker);
        if capacity > MAX_SNAPSHOT_BYTES {
            assert_eq!(
                host.save_prepare(token, id, credentials()).err(),
                Some(CoreError::ResourceLimit)
            );
            assert_eq!(host.save_status(id).unwrap().phase, SavePhase::Dirty);
            assert!(host.save_status(id).unwrap().attempt.is_none());
        } else {
            let ready = host.save_prepare(token, id, credentials()).unwrap();
            host.save_cancel_prepared(ready.ticket).unwrap();
            if capacity == 0 {
                assert!(ready.encrypted().is_empty());
                // Even a generic zero-byte candidate must retain its plan's
                // metadata charge, rather than allowing unbounded stale plans.
                assert_eq!(
                    host.save_prepare(token, id, credentials()).err(),
                    Some(CoreError::ResourceLimit)
                );
            }
            drop(ready);
        }
        assert_eq!(calls.load(Ordering::Relaxed), before + 1);
        assert!(pool.reserve(plan_budget::MAX_RESERVATION).is_ok());
    }
}

#[test]
fn in_flight_encoding_keeps_worst_case_bytes_after_shutdown_until_worker_returns() {
    use std::sync::{Arc, Barrier};
    let pool = Arc::new(crate::byte_budget::ByteBudget::new(
        plan_budget::MAX_RESERVATION,
    ));
    let mut host = isolated_host();
    host.plan_budget = pool.clone();
    let host = Arc::new(host);
    let entered = Arc::new(Barrier::new(2));
    let resume = Arc::new(Barrier::new(2));
    let token = host
        .unlock(
            &SlowCodec {
                entered: entered.clone(),
                resume: resume.clone(),
            },
            b"old",
            "synthetic",
        )
        .unwrap();
    let id = host
        .save_attach(
            token,
            &EncryptedSnapshot {
                bytes: b"old".to_vec(),
                version: StorageVersion(1),
            },
        )
        .unwrap();
    host.edit_title(token, id, "entry", "new").unwrap();
    let working = host.clone();
    let worker = std::thread::spawn(move || working.save_prepare(token, id, credentials()).err());
    entered.wait();
    host.shutdown();
    let (mut next, token, id) = setup();
    next.plan_budget = pool.clone();
    next.edit_title(token, id, "entry", "new").unwrap();
    let refused = next.save_prepare(token, id, credentials()).err();
    resume.wait();
    assert_eq!(worker.join().unwrap(), Some(CoreError::InvalidHandle));
    assert_eq!(refused, Some(CoreError::ResourceLimit));
    assert!(next.save_prepare(token, id, credentials()).is_ok());
}

#[cfg(feature = "local-write")]
mod recovery_copy {
    use super::*;
    use std::sync::{
        Arc, Condvar, Mutex,
        atomic::{AtomicUsize, Ordering},
        mpsc,
    };
    use std::time::Duration;
    type DecodeGate = (mpsc::Sender<()>, Arc<(Mutex<bool>, Condvar)>);
    struct CopyCodec {
        calls: Arc<AtomicUsize>,
        gate: Option<DecodeGate>,
    }
    struct CopyDocument;
    impl VaultDocument for CopyDocument {
        fn page(&self, _: u64, _: u32) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            Ok((0, vec![]))
        }
        fn supports_recovery_save(&self) -> bool {
            true
        }
        fn encode_session(&self) -> Result<Vec<u8>, CoreError> {
            panic!("recovery copy must retain authenticated ciphertext")
        }
    }
    impl VaultCodec for CopyCodec {
        fn unlock(&self, _: &[u8], password: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
            self.calls.fetch_add(1, Ordering::SeqCst);
            if password != "synthetic-latest" {
                return Err(CoreError::AuthenticationFailed);
            }
            if let Some((entered, resume)) = &self.gate {
                entered.send(()).unwrap();
                let mut ready = resume.0.lock().unwrap();
                while !*ready {
                    ready = resume.1.wait(ready).unwrap();
                }
            }
            Ok(Box::new(CopyDocument))
        }
    }
    fn decoder() -> CopyCodec {
        CopyCodec {
            calls: Arc::new(AtomicUsize::new(0)),
            gate: None,
        }
    }
    fn original_source(host: &CoreHost) -> u64 {
        let source = host.source_create().unwrap();
        host.source_read_publish(
            host.source_read_begin(source).unwrap(),
            b"externally changed original",
        )
        .unwrap();
        source
    }
    fn blob() -> RecoveryBlob {
        RecoveryBlob::encode(&RecoveryDraft {
            source: RecoveryId::new([31; 32]).unwrap(),
            base: EncryptedIdentity::of(b"older original"),
            previous: None,
            revision: 7,
            encrypted: b"synthetic encrypted accepted draft",
        })
        .unwrap()
    }
    fn fresh() -> UnlockCredentials<'static> {
        UnlockCredentials {
            password: Some("synthetic-latest"),
            keyfile: None,
        }
    }
    #[test]
    fn detached_recovery_needs_no_source_or_session_and_retains_exact_ciphertext() {
        let host = isolated_host();
        let blob = blob();
        let codec = decoder();
        let plan = host
            .prepare_detached_recovery_save_as(
                &codec,
                blob.source(),
                &blob,
                blob.fingerprint(),
                fresh(),
            )
            .unwrap();
        assert_eq!(codec.calls.load(Ordering::SeqCst), 1);
        let snapshot = host.host_snapshot().unwrap();
        assert!(snapshot.sources.is_empty() && snapshot.sessions.is_empty());
        assert!(host.state().unwrap().saves.bindings.is_empty());
        assert_eq!(host.save_as_candidate(&plan).unwrap(), blob.encrypted());
        assert_eq!(host.finish_save_as(&plan).err(), Some(CoreError::Conflict));
        let publication = host.begin_save_as(&plan, 42).unwrap();
        let observed = EncryptedSnapshot {
            bytes: publication.encrypted().to_vec(),
            version: StorageVersion(1),
        };
        publication.complete(Some(observed)).unwrap();
        assert!(host.finish_save_as(&plan).unwrap().unwrap().matches(&blob));
        assert!(host.save_as_candidate(&plan).is_err());
    }
    #[test]
    fn detached_recovery_refuses_stale_wrong_auth_busy_host_and_budget_before_decode() {
        let host = isolated_host();
        let blob = blob();
        let codec = decoder();
        assert_eq!(
            host.prepare_detached_recovery_save_as(&codec, blob.source(), &blob, [0; 32], fresh())
                .err(),
            Some(CoreError::Conflict)
        );
        assert_eq!(codec.calls.load(Ordering::SeqCst), 0);
        assert_eq!(
            host.prepare_detached_recovery_save_as(
                &codec,
                blob.source(),
                &blob,
                blob.fingerprint(),
                UnlockCredentials {
                    password: Some("synthetic-wrong"),
                    keyfile: None
                }
            )
            .err(),
            Some(CoreError::AuthenticationFailed)
        );
        let occupied = isolated_host();
        let source = occupied.source_create().unwrap();
        let untouched = decoder();
        assert_eq!(
            occupied
                .prepare_detached_recovery_save_as(
                    &untouched,
                    blob.source(),
                    &blob,
                    blob.fingerprint(),
                    fresh()
                )
                .err(),
            Some(CoreError::Conflict)
        );
        assert_eq!(untouched.calls.load(Ordering::SeqCst), 0);
        occupied.source_revoke(source).unwrap();
        let tiny = CoreHost {
            plan_budget: Arc::new(crate::byte_budget::ByteBudget::new(16)),
            ..CoreHost::default()
        };
        assert_eq!(
            tiny.prepare_detached_recovery_save_as(
                &untouched,
                blob.source(),
                &blob,
                blob.fingerprint(),
                fresh()
            )
            .err(),
            Some(CoreError::ResourceLimit)
        );
        assert_eq!(untouched.calls.load(Ordering::SeqCst), 0);
    }
    #[test]
    fn detached_recovery_authentication_late_result_is_revoked_without_waiting() {
        for action in 0..3 {
            let host = Arc::new(isolated_host());
            let blob = blob();
            let (entered, notified) = mpsc::channel();
            let resume = Arc::new((Mutex::new(false), Condvar::new()));
            let codec = CopyCodec {
                calls: Arc::new(AtomicUsize::new(0)),
                gate: Some((entered, resume.clone())),
            };
            let worker_host = host.clone();
            let worker = std::thread::spawn(move || {
                worker_host
                    .prepare_detached_recovery_save_as(
                        &codec,
                        blob.source(),
                        &blob,
                        blob.fingerprint(),
                        fresh(),
                    )
                    .err()
            });
            notified.recv_timeout(Duration::from_secs(5)).unwrap();
            let lifecycle = host.clone();
            let (finished, done) = mpsc::channel();
            let controller = std::thread::spawn(move || {
                match action {
                    0 => lifecycle.lock_all().unwrap(),
                    1 => lifecycle.shutdown(),
                    _ => {
                        lifecycle.source_create().unwrap();
                    }
                }
                finished.send(()).unwrap();
            });
            let immediate = done.recv_timeout(Duration::from_secs(5)).is_ok();
            *resume.0.lock().unwrap() = true;
            resume.1.notify_all();
            assert!(immediate);
            controller.join().unwrap();
            assert!(worker.join().unwrap().is_some());
        }
    }
    #[test]
    fn detached_recovery_ready_candidate_is_revoked_by_cancel_lock_and_host_reuse() {
        for action in 0..3 {
            let host = isolated_host();
            let blob = blob();
            let plan = host
                .prepare_detached_recovery_save_as(
                    &decoder(),
                    blob.source(),
                    &blob,
                    blob.fingerprint(),
                    fresh(),
                )
                .unwrap();
            match action {
                0 => host.cancel_save_as(&plan).unwrap(),
                1 => host.lock_all().unwrap(),
                _ => {
                    host.source_create().unwrap();
                }
            }
            assert!(host.save_as_candidate(&plan).is_err());
            assert!(host.begin_save_as(&plan, 42).is_err());
            assert!(host.finish_save_as(&plan).is_err());
        }
    }
    #[test]
    fn recovery_copy_authenticates_without_original_write_session_and_retains_exact_ciphertext() {
        let host = isolated_host();
        let source = original_source(&host);
        let blob = blob();
        let codec = decoder();
        let plan = host
            .prepare_recovery_save_as(
                &codec,
                source,
                blob.source(),
                &blob,
                blob.fingerprint(),
                fresh(),
            )
            .unwrap();
        assert_eq!(codec.calls.load(Ordering::SeqCst), 1);
        assert!(host.host_snapshot().unwrap().sessions.is_empty());
        assert!(host.state().unwrap().saves.bindings.is_empty());
        assert!(host.save_as_candidate(&plan).unwrap() == blob.encrypted());
        assert_eq!(host.finish_save_as(&plan).err(), Some(CoreError::Conflict));
        let publication = host.begin_save_as(&plan, 42).unwrap();
        let observed = EncryptedSnapshot {
            bytes: publication.encrypted().to_vec(),
            version: StorageVersion(1),
        };
        publication.complete(Some(observed)).unwrap();
        assert!(host.finish_save_as(&plan).unwrap().unwrap().matches(&blob));
        assert!(host.save_as_candidate(&plan).is_err());
        assert!(host.host_snapshot().unwrap().sessions.is_empty());
    }
    #[test]
    fn stale_observation_wrong_credentials_active_source_and_quota_are_refused() {
        let host = isolated_host();
        let source = original_source(&host);
        let blob = blob();
        let codec = decoder();
        assert_eq!(
            host.prepare_recovery_save_as(&codec, source, blob.source(), &blob, [0; 32], fresh())
                .err(),
            Some(CoreError::Conflict)
        );
        assert_eq!(codec.calls.load(Ordering::SeqCst), 0);
        let wrong = UnlockCredentials {
            password: Some("synthetic-wrong"),
            keyfile: None,
        };
        assert_eq!(
            host.prepare_recovery_save_as(
                &codec,
                source,
                blob.source(),
                &blob,
                blob.fingerprint(),
                wrong
            )
            .err(),
            Some(CoreError::AuthenticationFailed)
        );
        let token = host.unlock_source(&codec, source, fresh()).unwrap();
        assert_eq!(
            host.prepare_recovery_save_as(
                &codec,
                source,
                blob.source(),
                &blob,
                blob.fingerprint(),
                fresh()
            )
            .err(),
            Some(CoreError::Conflict)
        );
        host.close(token.handle).unwrap();
        let tiny = CoreHost {
            plan_budget: Arc::new(crate::byte_budget::ByteBudget::new(16)),
            ..CoreHost::default()
        };
        let tiny_source = original_source(&tiny);
        let untouched = decoder();
        assert_eq!(
            tiny.prepare_recovery_save_as(
                &untouched,
                tiny_source,
                blob.source(),
                &blob,
                blob.fingerprint(),
                fresh()
            )
            .err(),
            Some(CoreError::ResourceLimit)
        );
        assert_eq!(untouched.calls.load(Ordering::SeqCst), 0);
    }
    #[test]
    fn recovery_copy_decrypt_is_fenced_by_lock_source_revoke_and_shutdown() {
        for action in 0..3 {
            let host = Arc::new(isolated_host());
            let source = original_source(&host);
            let blob = blob();
            let (entered, notified) = mpsc::channel();
            let resume = Arc::new((Mutex::new(false), Condvar::new()));
            let codec = CopyCodec {
                calls: Arc::new(AtomicUsize::new(0)),
                gate: Some((entered, resume.clone())),
            };
            let worker_host = host.clone();
            let worker = std::thread::spawn(move || {
                worker_host
                    .prepare_recovery_save_as(
                        &codec,
                        source,
                        blob.source(),
                        &blob,
                        blob.fingerprint(),
                        fresh(),
                    )
                    .err()
            });
            notified
                .recv_timeout(std::time::Duration::from_secs(5))
                .unwrap();
            match action {
                0 => host.lock_all().unwrap(),
                1 => host.source_revoke(source).unwrap(),
                _ => host.shutdown(),
            }
            *resume.0.lock().unwrap() = true;
            resume.1.notify_all();
            assert!(worker.join().unwrap().is_some());
        }
    }
}

#[test]
fn normal_save_scope_publication_is_revoked_by_every_binding_lifecycle() {
    use std::sync::atomic::{AtomicUsize, Ordering};
    for operation in [
        "lock",
        "shutdown",
        "close",
        "authority",
        "revision",
        "binding",
    ] {
        let (host, token, id) = setup();
        let status = host.save_status(id).unwrap();
        let calls = AtomicUsize::new(0);
        assert_eq!(
            host.save_scope_publication(token, id, status.authority, status.revision, || calls
                .fetch_add(1, Ordering::SeqCst))
                .unwrap(),
            0
        );
        match operation {
            "lock" => {
                host.lock(token.handle).unwrap();
            }
            "shutdown" => host.shutdown(),
            "close" => host.close(token.handle).unwrap(),
            "authority" => host.save_revoke_authority(id, status.authority).unwrap(),
            "revision" => {
                host.edit_title(token, id, "entry", "changed").unwrap();
            }
            "binding" => {
                host.save_revoke(id).unwrap();
                #[cfg(feature = "local-write")]
                host.save_abandon(id).unwrap();
                #[cfg(not(feature = "local-write"))]
                host.save_detach(id).unwrap();
            }
            _ => unreachable!(),
        }
        assert!(
            host.save_scope_publication(token, id, status.authority, status.revision, || calls
                .fetch_add(1, Ordering::SeqCst))
                .is_err()
        );
        assert_eq!(calls.load(Ordering::SeqCst), 1, "{operation}");
    }
}

#[cfg(feature = "local-write")]
#[test]
fn created_identity_is_returned_only_after_durable_revision_acceptance() {
    struct CreationModel(bool);
    impl VaultDocument for CreationModel {
        fn page(&self, _: u64, _: u32) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            Ok((
                u64::from(self.0),
                if self.0 {
                    vec![EntrySummary {
                        id: "adapter-created-id".into(),
                        title: None,
                        username: None,
                    icon_index: None, entry_type: None, created_at: None, modified_at: None,
                    }]
                } else {
                    vec![]
                },
            ))
        }
        fn stage_create_entry(
            &self,
            _: vault_domain::VaultMutation<'_>,
        ) -> Result<(crate::StagedEdit, String), CoreError> {
            Ok((
                crate::StagedEdit {
                    document: Box::new(CreationModel(true)),
                    encrypted: b"created".to_vec(),
                },
                "adapter-created-id".into(),
            ))
        }
    }
    struct CreationCodec;
    impl VaultCodec for CreationCodec {
        fn unlock(&self, _: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
            Ok(Box::new(CreationModel(false)))
        }
    }
    struct Store(bool);
    impl RecoveryStore for Store {
        fn persist(
            &self,
            _: RecoveryDraft<'_>,
            publication: &RecoveryPublication<'_>,
        ) -> Result<(), StorageError> {
            if self.0 {
                return Err(StorageError::Unavailable);
            }
            publication
                .publish(|| ())
                .map_err(|_| StorageError::Unavailable)
        }
    }
    let host = isolated_host();
    let token = host.unlock(&CreationCodec, b"old", "synthetic").unwrap();
    let binding = host
        .save_attach(
            token,
            &EncryptedSnapshot {
                bytes: b"old".to_vec(),
                version: StorageVersion(100),
            },
        )
        .unwrap();
    let source = RecoveryId::new([46; 32]).unwrap();
    let command = || vault_domain::VaultMutation::CreateEntry {
        group: None,
        fields: &[],
        tags: &[],
        attachments: &[],
    };
    assert!(matches!(
        host.create_entry_recoverable_revision(token, binding, command(), source, &Store(false), 1),
        Err(CoreError::Conflict)
    ));
    assert!(
        host.create_entry_recoverable_revision(token, binding, command(), source, &Store(true), 0)
            .is_err()
    );
    assert_eq!(host.page(token, 0, 1).unwrap().revision, 0);
    assert!(host.page(token, 0, 1).unwrap().entries.is_empty());
    let (plan, identity) = host
        .create_entry_recoverable_revision(token, binding, command(), source, &Store(false), 0)
        .unwrap();
    assert_eq!(identity, "adapter-created-id");
    assert_eq!(plan.encrypted(), b"created");
    let page = host.page(token, 0, 1).unwrap();
    assert_eq!(page.revision, 1);
    assert_eq!(page.entries[0].id, identity);
    assert!(matches!(
        host.create_entry_recoverable_revision(token, binding, command(), source, &Store(false), 0),
        Err(CoreError::Conflict)
    ));
    host.lock(token.handle).unwrap();
    assert!(
        host.create_entry_recoverable_revision(token, binding, command(), source, &Store(false), 1)
            .is_err()
    );
}

#[test]
fn session_write_state_preserves_same_revision_uncertainty_and_recovery_flags() {
    let (host, token, binding) = setup();
    let initial = host.session_write_state(token).unwrap();
    assert!(!initial.dirty);
    assert!(!initial.needs_recovery);
    {
        let mut state = host.state().unwrap();
        state.saves.bindings.get_mut(&binding).unwrap().phase = SavePhase::Uncertain;
    }
    let uncertain = host.session_write_state(token).unwrap();
    assert_eq!(uncertain.status.revision, initial.status.revision);
    assert!(uncertain.dirty);
    assert!(uncertain.needs_recovery);
    {
        let mut state = host.state().unwrap();
        state.saves.bindings.get_mut(&binding).unwrap().phase = SavePhase::ReopenRequired;
    }
    let reopen = host.session_write_state(token).unwrap();
    assert!(!reopen.dirty);
    assert!(reopen.needs_recovery);
}

#[cfg(feature = "local-write")]
mod manual_backup_contract {
    use super::*;
    struct ManualCodec;
    struct ManualDocument;
    impl VaultCodec for ManualCodec {
        fn unlock(&self, _: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
            Ok(Box::new(ManualDocument))
        }
    }
    impl VaultDocument for ManualDocument {
        fn page(&self, _: u64, _: u32) -> Result<(u64, Vec<EntrySummary>), CoreError> {
            Ok((0, Vec::new()))
        }
        fn supports_recovery_save(&self) -> bool {
            true
        }
        fn encode_session(&self) -> Result<Vec<u8>, CoreError> {
            Ok(b"synthetic manual ciphertext".to_vec())
        }
        fn edit_title(&mut self, _: &str, _: &str) -> Result<(), CoreError> {
            Ok(())
        }
    }
    fn fixture() -> (CoreHost, SessionToken, u64) {
        let host = CoreHost::default();
        let token = host
            .unlock(&ManualCodec, b"synthetic", "synthetic")
            .unwrap();
        let binding = host
            .save_attach(
                token,
                &EncryptedSnapshot {
                    bytes: b"synthetic".to_vec(),
                    version: StorageVersion(1),
                },
            )
            .unwrap();
        (host, token, binding)
    }
    #[test]
    fn manual_backup_uses_only_the_authenticated_read_only_snapshot() {
        let host = CoreHost::default();
        let source = host.source_create().unwrap();
        let ticket = host.source_read_begin(source).unwrap();
        host.source_read_publish(ticket, b"authenticated snapshot").unwrap();
        let token = host.unlock_source(&Codec, source, credentials()).unwrap();

        let plan = host.prepare_manual_backup(token, 0).unwrap();
        assert_eq!(host.save_as_candidate(&plan).unwrap(), b"authenticated snapshot");
        assert_eq!(host.prepare_save_as(token, 0).err(), Some(CoreError::UnsupportedFormat));

        let replacement = host.source_read_begin(source).unwrap();
        assert!(host.save_as_candidate(&plan).is_err());
        host.source_read_publish(replacement, b"replacement snapshot").unwrap();
        assert!(host.prepare_manual_backup(token, 0).is_err());
        assert!(host.save_as_candidate(&plan).is_err());
    }
    #[test]
    fn manual_backup_rejects_snapshot_that_differs_from_the_session_identity() {
        let host = CoreHost::default();
        let source = host.source_create().unwrap();
        let ticket = host.source_read_begin(source).unwrap();
        host.source_read_publish(ticket, b"authenticated snapshot").unwrap();
        let token = host.unlock_source(&Codec, source, credentials()).unwrap();

        // A source epoch alone is not proof that these are the session's bytes.
        host.state().unwrap().sessions.get_mut(&token.handle).unwrap().encrypted_identity =
            EncryptedIdentity::of(b"other ciphertext");
        assert_eq!(
            host.prepare_manual_backup(token, 0).err(),
            Some(CoreError::Conflict)
        );
    }
    #[test]
    fn manual_backup_rejects_actual_dirty_but_ordinary_save_as_preserves_it() {
        let (host, token, binding) = fixture();
        host.edit_title(token, binding, "entry", "synthetic changed")
            .unwrap();
        assert_eq!(
            host.prepare_manual_backup(token, 1).err(),
            Some(CoreError::Conflict)
        );
        let ordinary = host.prepare_save_as(token, 1).unwrap();
        assert!(!ordinary.is_manual_backup());
        assert!(host.save_as_candidate(&ordinary).is_ok());
        assert!(host.session_write_state(token).unwrap().dirty);
    }
    #[test]
    fn manual_backup_checks_all_same_revision_phases_at_prepare_candidate_and_finish() {
        for phase in [
            SavePhase::Dirty,
            SavePhase::Encoding,
            SavePhase::Prepared,
            SavePhase::Saving,
            SavePhase::Conflict,
            SavePhase::RecoveryRequired,
            SavePhase::Uncertain,
            SavePhase::ReopenRequired,
        ] {
            let (host, token, binding) = fixture();
            let plan = host.prepare_manual_backup(token, 0).unwrap();
            assert!(plan.is_manual_backup());
            let publication = host.begin_save_as(&plan, 1).unwrap();
            let snapshot = EncryptedSnapshot {
                bytes: publication.encrypted().to_vec(),
                version: StorageVersion(2),
            };
            publication.with_fence(|| ()).unwrap();
            publication.complete(Some(snapshot)).unwrap();
            let pending = host.prepare_manual_backup(token, 0).unwrap();
            let pending_publication = host.begin_save_as(&pending, 2).unwrap();
            host.state()
                .unwrap()
                .saves
                .bindings
                .get_mut(&binding)
                .unwrap()
                .phase = phase;
            assert_eq!(host.session_revision(token).unwrap(), 0);
            assert_eq!(
                pending_publication.with_fence(|| ()),
                Err(CoreError::Conflict)
            );
            drop(pending_publication);
            assert_eq!(
                host.prepare_manual_backup(token, 0).err(),
                Some(CoreError::Conflict)
            );
            assert_eq!(
                host.save_as_candidate(&plan).err(),
                Some(CoreError::Conflict)
            );
            assert_eq!(host.finish_save_as(&plan).err(), Some(CoreError::Conflict));
            // An idempotent completion still revalidates clean on every call,
            // and unlike ordinary Save As it never closes the live session.
            host.state()
                .unwrap()
                .saves
                .bindings
                .get_mut(&binding)
                .unwrap()
                .phase = SavePhase::Clean;
            assert!(host.finish_save_as(&plan).unwrap().is_none());
            assert!(host.page(token, 0, 1).is_ok());
            host.state()
                .unwrap()
                .saves
                .bindings
                .get_mut(&binding)
                .unwrap()
                .phase = phase;
            assert_eq!(host.finish_save_as(&plan).err(), Some(CoreError::Conflict));
        }
    }
}

#[test]
fn saved_location_exact_clean_authority_and_revision_are_checked_before_publication() {
    let (host, token, id) = setup();
    let authority = host.save_status(id).unwrap().authority;
    assert_eq!(host.check_saved_location(token, id, authority, 0), Ok(()));
    let calls = std::cell::Cell::new(0);
    assert_eq!(
        host.publish_saved_location(token, id, authority, 0, || calls.set(1)),
        Ok(())
    );
    for (wrong_token, wrong_authority, wrong_revision) in [
        (
            SessionToken {
                handle: token.handle,
                epoch: token.epoch + 1,
            },
            authority,
            0,
        ),
        (token, authority + 1, 0),
        (token, authority, 1),
    ] {
        assert!(
            host.publish_saved_location(wrong_token, id, wrong_authority, wrong_revision, || calls
                .set(2))
                .is_err()
        );
    }
    assert_eq!(calls.get(), 1);
    host.edit_title(token, id, "entry", "synthetic newer revision")
        .unwrap();
    assert!(host.check_saved_location(token, id, authority, 0).is_err());
    assert!(host.check_saved_location(token, id, authority, 1).is_err());
}
#[test]
fn saved_location_same_revision_attempt_and_replaced_authority_cannot_reuse_proof() {
    let (host, token, id) = setup();
    let authority = host.save_status(id).unwrap().authority;
    let ticket = host.backup_restore_ticket(token, id).unwrap();
    assert_eq!(
        host.check_saved_location(token, id, authority, 0),
        Err(CoreError::Conflict)
    );
    host.backup_restore_finish(ticket, false).unwrap();
    host.save_revoke_authority(id, authority).unwrap();
    host.save_reauthorize(
        id,
        token,
        &EncryptedSnapshot {
            bytes: b"old".to_vec(),
            version: StorageVersion(101),
        },
    )
    .unwrap();
    let replacement = host.save_status(id).unwrap().authority;
    assert_ne!(replacement, authority);
    assert!(host.check_saved_location(token, id, authority, 0).is_err());
    assert_eq!(host.check_saved_location(token, id, replacement, 0), Ok(()));
}
#[test]
fn saved_location_source_refresh_lock_and_shutdown_revoke_exact_gate() {
    for action in 0..3 {
        let (host, source, token, id) = source_setup();
        let authority = host.save_status(id).unwrap().authority;
        assert!(host.check_saved_location(token, id, authority, 0).is_ok());
        match action {
            0 => {
                let read = host.source_read_begin(source).unwrap();
                host.source_read_publish(read, b"synthetic refreshed source")
                    .unwrap();
            }
            1 => {
                host.lock_all().unwrap();
            }
            _ => {
                host.shutdown();
            }
        }
        let called = std::cell::Cell::new(false);
        assert!(
            host.publish_saved_location(token, id, authority, 0, || called.set(true))
                .is_err()
        );
        assert!(!called.get());
    }
}
#[test]
fn saved_location_check_and_namespace_action_share_one_lifecycle_lock() {
    let (host, token, id) = setup();
    let authority = host.save_status(id).unwrap().authority;
    host.publish_saved_location(token, id, authority, 0, || {
        // A recursive lifecycle operation cannot slip between the state check
        // and the sealed syscall. Production callbacks must never reenter Core.
        assert!(host.state.try_lock().is_err());
    })
    .unwrap();
    host.lock_all().unwrap();
    assert!(
        host.publish_saved_location(token, id, authority, 0, || panic!(
            "revoked callback must not run"
        ))
        .is_err()
    );
}

#[test]
fn editing_live_receipt_transfer_is_atomic_and_rejects_same_revision_revocation() {
    let (host, source, token, id) = source_setup();
    let snapshot = host.host_snapshot().unwrap();
    let source_epoch = snapshot
        .sources
        .iter()
        .find(|s| s.handle == source)
        .unwrap()
        .epoch;
    let authority = host.save_status(id).unwrap().authority;
    let witness = host
        .prepare_editing_authorization(
            token,
            source,
            source_epoch,
            snapshot.generation,
            0,
            Some((id, authority)),
        )
        .unwrap();
    host.publish_live_editing_authorization(witness, || assert!(host.state.try_lock().is_err()))
        .unwrap();
    host.save_revoke_authority(id, authority).unwrap();
    assert!(host.check_editing_authorization(witness).is_ok());
    let called = std::cell::Cell::new(false);
    assert!(
        host.publish_live_editing_authorization(witness, || called.set(true))
            .is_err()
    );
    assert!(!called.get());
}
