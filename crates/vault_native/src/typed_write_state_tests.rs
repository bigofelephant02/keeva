//! Real encrypted fixture and lifecycle fences; no credentials/values logged.
use super::*;
use vault_application::{CoreHost, UnlockCredentials};
struct Fixture {
    owner: u64,
    host: Arc<CoreHost>,
    token: SessionToken,
    #[cfg(feature = "local-product")]
    bytes: Vec<u8>,
    #[cfg(feature = "local-product")]
    id: String,
}
impl Fixture {
    fn new() -> Self {
        Self::with_minor(1)
    }

    fn with_minor(minor: u16) -> Self {
        let mut db = keepass::db::Database::new();
        db.config.version = keepass::config::DatabaseVersion::KDB4(minor);
        db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        #[cfg(feature = "local-product")]
        let id;
        {
            let mut root = db.root_mut();
            let mut entry = root.add_entry();
            entry.set_unprotected("Title", "synthetic write state");
            #[cfg(feature = "local-product")]
            {
                id = entry.id().uuid().to_string();
            }
        }
        let mut bytes = Vec::new();
        db.save(
            &mut bytes,
            keepass::DatabaseKey::new().with_password("fixture-only"),
        )
        .unwrap();
        let owner = crate::hosts().create().unwrap();
        let host = crate::hosts().get(owner).unwrap();
        let source = host.source_create().unwrap();
        let read = host.source_read_begin(source).unwrap();
        host.source_read_publish(read, &bytes).unwrap();
        #[cfg(feature = "local-product")]
        let codec = vault_kdbx::EditableKdbxCodec;
        #[cfg(not(feature = "local-product"))]
        let codec = vault_kdbx::KdbxCodec;
        let token = host
            .unlock_source(
                &codec,
                source,
                UnlockCredentials {
                    password: Some("fixture-only"),
                    keyfile: None,
                },
            )
            .unwrap();
        Self {
            owner,
            host,
            token,
            #[cfg(feature = "local-product")]
            bytes,
            #[cfg(feature = "local-product")]
            id,
        }
    }
    fn query(&self) -> Result<BridgeSessionWriteState, BridgeReadError> {
        query(self.owner, self.token.handle, self.token.epoch)
    }
    #[cfg(feature = "local-product")]
    fn attach(&self) -> u64 {
        use vault_application::storage::{EncryptedSnapshot, StorageVersion};
        self.host
            .save_attach(
                self.token,
                &EncryptedSnapshot {
                    bytes: self.bytes.clone(),
                    version: StorageVersion(1),
                },
            )
            .unwrap()
    }
}
impl Drop for Fixture {
    fn drop(&mut self) {
        let _ = crate::kl_host_destroy(self.owner);
    }
}
fn gate() -> std::sync::MutexGuard<'static, ()> {
    crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner())
}
#[cfg(feature = "local-product")]
#[test]
fn group_tag_capability_is_independent_of_versioned_file_write_access() {
    let _gate = gate();
    for minor in [0, 1] {
        let fixture = Fixture::with_minor(minor);
        assert!(!fixture.query().unwrap().can_edit_group_tags);
        fixture.attach();
        let state = fixture.query().unwrap();
        assert!(state.can_save);
        assert_eq!(state.can_edit_group_tags, minor == 1);
    }
}
#[test]
fn read_only_session_needs_no_writer_or_platform_scope() {
    let _gate = gate();
    let f = Fixture::new();
    let state = f.query().unwrap();
    assert_eq!(state.epoch, f.token.epoch);
    assert_eq!(state.revision, 0);
    assert!(!state.dirty);
    assert!(!state.needs_recovery);
    assert!(!state.can_save);
    assert!(
        state
            .read_only_reasons
            .contains(&BridgeReadOnlyReason::ReadOnlySource)
    );
    assert!(
        state
            .read_only_reasons
            .contains(&BridgeReadOnlyReason::WritePermissionRequired)
    );
    let again = f.query().unwrap();
    assert_eq!(again.revision, 0);
    assert!(!again.dirty);
}
#[test]
fn wrong_host_session_epoch_and_closed_host_have_stable_errors() {
    let _gate = gate();
    let f = Fixture::new();
    let other = Fixture::new();
    assert!(matches!(
        query(other.owner, f.token.handle, f.token.epoch),
        Err(BridgeReadError::InvalidHandle)
    ));
    assert!(matches!(
        query(0, f.token.handle, f.token.epoch),
        Err(BridgeReadError::InvalidHandle)
    ));
    assert!(matches!(
        query(f.owner, f.token.handle, f.token.epoch + 1),
        Err(BridgeReadError::StaleEpoch)
    ));
    let locked = f.host.lock(f.token.handle).unwrap();
    assert!(matches!(f.query(), Err(BridgeReadError::StaleEpoch)));
    assert!(matches!(
        query(f.owner, f.token.handle, locked.epoch),
        Err(BridgeReadError::Locked)
    ));
    f.host.close(f.token.handle).unwrap();
    assert!(matches!(f.query(), Err(BridgeReadError::InvalidHandle)));
    assert_eq!(crate::kl_host_destroy(f.owner), 0);
    assert!(matches!(f.query(), Err(BridgeReadError::InvalidHandle)));
}
#[test]
fn in_flight_lock_close_shutdown_and_owner_removal_revoke_results() {
    let _gate = gate();
    for kind in 0..4 {
        let f = Fixture::new();
        let host = f.host.clone();
        let token = f.token;
        let owner = f.owner;
        AFTER_READ.with(|hook| {
            *hook.borrow_mut() = Some(Box::new(move || match kind {
                0 => {
                    host.lock(token.handle).unwrap();
                }
                1 => {
                    host.close(token.handle).unwrap();
                }
                2 => host.shutdown(),
                _ => {
                    assert_eq!(crate::kl_host_destroy(owner), 0);
                }
            }))
        });
        assert!(f.query().is_err());
    }
}
#[cfg(feature = "local-product")]
#[test]
fn dirty_and_saved_state_come_from_real_candidate_commit() {
    use vault_application::save::CommitOutcome;
    use vault_application::storage::{EncryptedSnapshot, StorageError, StorageVersion};
    let _gate = gate();
    let f = Fixture::new();
    let binding = f.attach();
    let ready = f.query().unwrap();
    assert!(ready.can_save);
    assert!(!ready.dirty);
    f.host
        .edit_title(f.token, binding, &f.id, "synthetic candidate")
        .unwrap();
    let dirty = f.query().unwrap();
    assert!(dirty.dirty);
    assert_eq!(dirty.revision, 1);
    assert!(!dirty.needs_recovery);
    let plan = f.host.save_prepare_session(f.token, binding).unwrap();
    let encrypted = plan.encrypted().to_vec();
    f.host.save_begin(plan.ticket).unwrap();
    let uncertain_status = f
        .host
        .save_complete(
            plan.ticket,
            CommitOutcome::Failed(StorageError::CommitUncertain),
        )
        .unwrap();
    let uncertain = f.query().unwrap();
    assert!(uncertain.dirty);
    assert!(uncertain.needs_recovery);
    assert_eq!(uncertain.revision, 1);
    // Reconcile the actual candidate proof, not a synthetic UI dirty toggle.
    f.host
        .save_reconcile(
            binding,
            uncertain_status.attempt.unwrap(),
            &EncryptedSnapshot {
                bytes: encrypted,
                version: StorageVersion(2),
            },
        )
        .unwrap();
    let clean = f.query().unwrap();
    assert!(!clean.dirty);
    assert!(!clean.needs_recovery);
    assert_eq!(clean.revision, 1);
}
#[cfg(feature = "local-product")]
#[test]
fn same_revision_authority_revocation_is_rejected_in_flight() {
    let _gate = gate();
    let f = Fixture::new();
    let binding = f.attach();
    let host = f.host.clone();
    AFTER_READ.with(|hook| {
        *hook.borrow_mut() = Some(Box::new(move || host.save_revoke(binding).unwrap()))
    });
    assert!(matches!(f.query(), Err(BridgeReadError::Conflict)));
    let revoked = f.query().unwrap();
    assert_eq!(revoked.revision, 0);
    assert!(revoked.needs_recovery);
    assert!(!revoked.can_save);
}

#[cfg(feature = "local-product")]
#[test]
fn same_revision_save_completion_is_rejected_in_flight() {
    use vault_application::save::CommitOutcome;
    use vault_application::storage::{EncryptedSnapshot, StorageVersion};
    let _gate = gate();
    let f = Fixture::new();
    let binding = f.attach();
    f.host
        .edit_title(f.token, binding, &f.id, "synthetic pending save")
        .unwrap();
    let plan = f.host.save_prepare_session(f.token, binding).unwrap();
    let bytes = plan.encrypted().to_vec();
    let ticket = plan.ticket;
    f.host.save_begin(ticket).unwrap();
    let host = f.host.clone();
    AFTER_READ.with(|hook| {
        *hook.borrow_mut() = Some(Box::new(move || {
            host.save_complete(
                ticket,
                CommitOutcome::Committed(EncryptedSnapshot {
                    bytes,
                    version: StorageVersion(2),
                }),
            )
            .unwrap();
        }))
    });
    assert!(matches!(f.query(), Err(BridgeReadError::Conflict)));
    let current = f.query().unwrap();
    assert_eq!(current.revision, 1);
    assert!(!current.dirty);
    assert!(!current.needs_recovery);
}
