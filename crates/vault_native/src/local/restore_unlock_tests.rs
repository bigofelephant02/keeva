//! Real encrypted drafts, scoped authority, and late revocation cleanup.
use super::*;
use crate::local::restore_unlock::{
    KlRestoreScopePort, kl_restore_scope_register, kl_restore_scope_unlock_claim,
    kl_restore_scope_unregister,
};
type AfterRestore = Box<dyn FnOnce() -> Result<(), Status> + Send>;
struct RestoreLease {
    provider: Arc<Provider>,
    before: Mutex<Option<AfterRestore>>,
    after: Mutex<Option<AfterRestore>>,
    after_status: AtomicU32,
    owner: u64,
    original_writer: u64,
    minted: Mutex<Vec<(u64, SessionToken)>>,
    fault: AtomicU32,
}
unsafe extern "C" fn keep(raw: *mut c_void) {
    unsafe { Arc::increment_strong_count(raw.cast::<RestoreLease>()) }
}
unsafe extern "C" fn release_restore(raw: *mut c_void) {
    unsafe { Arc::decrement_strong_count(raw.cast::<RestoreLease>()) }
}
unsafe extern "C" fn restore_scopes(
    raw: *mut c_void,
    action: unsafe extern "C" fn(*mut c_void, KlLocalScope, KlLocalScope) -> u32,
    context: *mut c_void,
) -> u32 {
    let p = unsafe { &*raw.cast::<RestoreLease>() };
    if p.fault.load(Ordering::SeqCst) == 10 {
        return Status::StorageUnavailable as u32;
    }
    if p.fault.load(Ordering::SeqCst) == 11 {
        return 0;
    }
    if p.fault.load(Ordering::SeqCst) == 12 {
        let pointer = context as usize;
        let vault = p.provider.vault.as_raw_fd();
        let recovery = p.provider.recovery.as_raw_fd();
        return std::thread::spawn(move || unsafe {
            action(
                pointer as *mut c_void,
                KlLocalScope {
                    descriptor: vault,
                    selected_file: std::ptr::null(),
                    reserved: 0,
                    callbacks: KlLocalCallbacks {
                        context: std::ptr::null_mut(),
                        check: Some(check),
                        publish: Some(publish),
                        io_denied: None,
                    },
                },
                KlLocalScope {
                    descriptor: recovery,
                    selected_file: std::ptr::null(),
                    reserved: 0,
                    callbacks: KlLocalCallbacks {
                        context: std::ptr::null_mut(),
                        check: Some(check),
                        publish: Some(publish),
                        io_denied: None,
                    },
                },
            )
        })
        .join()
        .unwrap_or(255);
    }
    let before = match p.before.lock() {
        Ok(mut h) => h.take(),
        Err(_) => return 255,
    };
    if let Some(before) = before
        && let Err(code) = before()
    {
        return code as u32;
    }
    let result = unsafe {
        action(
            context,
            lease(&p.provider.vault),
            lease(&p.provider.recovery),
        )
    };
    if p.fault.load(Ordering::SeqCst) == 2 {
        let _ = unsafe {
            action(
                context,
                lease(&p.provider.vault),
                lease(&p.provider.recovery),
            )
        };
    }
    if result == 0 {
        let contexts = match CONTEXTS.lock() {
            Ok(v) => v,
            Err(_) => return 255,
        };
        let mut minted = match p.minted.lock() {
            Ok(v) => v,
            Err(_) => return 255,
        };
        minted.extend(
            contexts
                .iter()
                .filter(|(id, c)| c.host_handle == p.owner && **id != p.original_writer)
                .map(|(id, c)| (*id, c.token)),
        );
    }
    let after = match p.after.lock() {
        Ok(mut v) => v.take(),
        Err(_) => return 255,
    };
    if let Some(after) = after {
        let code = after().map(|()| 0).unwrap_or_else(|e| e as u32);
        p.after_status.store(code, Ordering::SeqCst);
        if code != 0 {
            return code;
        }
    }
    if p.fault.load(Ordering::SeqCst) == 1 {
        13
    } else {
        result
    }
}
fn prepared() -> (Fixture, u64, Arc<RestoreLease>, u64) {
    prepared_mode(false)
}
fn prepared_mode(saved: bool) -> (Fixture, u64, Arc<RestoreLease>, u64) {
    let mut db = keepass::db::Database::new();
    db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
    db.root_mut()
        .add_entry()
        .set_protected("Password", "synthetic-only");
    let mut bytes = Vec::new();
    db.save(
        &mut bytes,
        keepass::DatabaseKey::new().with_password(PASSWORD),
    )
    .unwrap();
    let f = Fixture::new(&bytes);
    let before = crate::api::query_save_state(f.request()).unwrap();
    crate::api::mutate_metadata(
        f.request(),
        before.revision,
        BridgeVaultMetadataMutation {
            name: Some("Recovered Synthetic".into()),
            history_max_items: None,
            history_max_size: None,
            recycle_bin_enabled: None,
            confirm_history_pruning: false,
        },
        policy(),
    )
    .unwrap();
    assert!(f.recovery_blob().is_ok());
    if saved {
        let revision = crate::api::query_save_state(f.request()).unwrap().revision;
        crate::api::safe_save(f.request(), policy(), revision).unwrap();
    }
    let source_bytes = if saved { f.bytes() } else { bytes };
    let host = f.owner().host.clone();
    host.lock(f.request.session_handle).unwrap();
    let source = host.source_create().unwrap();
    let read = host.source_read_begin(source).unwrap();
    host.source_read_publish(read, &source_bytes).unwrap();
    let p = Arc::new(RestoreLease {
        provider: f.provider.clone(),
        before: Mutex::new(None),
        after: Mutex::new(None),
        fault: AtomicU32::new(0),
        after_status: AtomicU32::new(0),
        owner: f.request.host_handle,
        original_writer: f.request.writer,
        minted: Mutex::new(Vec::new()),
    });
    let reg = register_restore(&f, source, &p);
    (f, source, p, reg)
}
fn register_restore(f: &Fixture, source: u64, p: &Arc<RestoreLease>) -> u64 {
    register_restore_for_owner(f.request.host_handle, source, p)
}
fn register_restore_for_owner(owner: u64, source: u64, p: &Arc<RestoreLease>) -> u64 {
    let port = KlRestoreScopePort {
        abi_version: 1,
        reserved: 0,
        context: Arc::as_ptr(p).cast_mut().cast(),
        retain: Some(keep),
        release: Some(release_restore),
        with_scopes: Some(restore_scopes),
    };
    let mut reg = 0;
    assert_eq!(
        unsafe {
            kl_restore_scope_register(
                owner,
                source,
                [29; 32].as_ptr(),
                b"synthetic.kdbx".as_ptr(),
                14,
                port,
                &mut reg,
            )
        },
        0
    );
    reg
}
fn recover(
    f: &Fixture,
    source: u64,
    reg: u64,
    password: &str,
) -> Result<BridgeRecoveryUnlock, BridgeRecoveryUnlockError> {
    crate::api::restore_vault(f.request.host_handle, source, reg, password.into())
}

#[test]
fn typed_recovery_authenticates_before_clearing_original_transaction_scratch() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let (f, source, _p, reg) = prepared();
    let scratch = f.root.path().join("vault/.keeplune-transaction.new");
    std::fs::write(&scratch, b"interrupted synthetic transaction").unwrap();
    let original = f.bytes();
    assert!(matches!(
        recover(&f, source, reg, "incorrect"),
        Err(BridgeRecoveryUnlockError::AuthenticationFailed)
    ));
    assert!(scratch.exists());
    assert!(f.bytes() == original);
    let restored = recover(&f, source, reg, PASSWORD).unwrap();
    assert!(!scratch.exists());
    assert!(f.bytes() == original);
    assert_eq!(kl_restore_scope_unregister(restored.host, reg), 0);
}

#[test]
fn typed_recovery_real_draft_password_bounds_and_exact_abandon() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let (f, source, _p, reg) = prepared();
    assert!(matches!(
        recover(&f, source, reg, "incorrect"),
        Err(BridgeRecoveryUnlockError::AuthenticationFailed)
    ));
    assert!(matches!(
        recover(&f, source, reg, &"x".repeat(MAX_PASSWORD_BYTES + 1)),
        Err(BridgeRecoveryUnlockError::ResourceLimit)
    ));
    let v = recover(&f, source, reg, PASSWORD).unwrap();
    assert_eq!(v.vault_name.as_deref(), Some("Recovered Synthetic"));
    assert!(
        crate::api::abandon_recovery_unlock(v.host, v.session_handle, v.epoch + 1, v.writer)
            .is_err()
    );
    assert!(f.owner().host.status(v.session_handle).unwrap().unlocked);
    crate::api::abandon_recovery_unlock(v.host, v.session_handle, v.epoch, v.writer).unwrap();
    assert!(f.owner().host.status(v.session_handle).is_err());
    assert!(
        crate::api::abandon_recovery_unlock(v.host, v.session_handle, v.epoch, v.writer).is_err()
    );
    assert_eq!(kl_restore_scope_unregister(v.host, reg), 0);
}
#[test]
fn typed_recovery_late_outer_failure_duplicate_and_unregistration_close_new_sessions() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    for fault in [1, 2, 3, 4, 5, 6, 7, 8, 9] {
        let (f, source, p, reg) = prepared();
        let host = f.owner().host.clone();
        let owner = f.request.host_handle;
        let retained_host = host.clone();
        let replacement = f_bytes();
        match fault {
            1 | 2 => p.fault.store(fault, Ordering::SeqCst),
            3 => {
                *p.after.lock().unwrap() = Some(Box::new(move || {
                    let code = kl_restore_scope_unregister(owner, reg);
                    if code == 0 {
                        Ok(())
                    } else {
                        Err(Status::Internal)
                    }
                }))
            }
            4 => {
                *p.after.lock().unwrap() =
                    Some(Box::new(move || host.lock_all().map_err(Status::from)))
            }
            5 => {
                *p.after.lock().unwrap() = Some(Box::new(move || {
                    host.source_revoke(source).map_err(Status::from)
                }))
            }
            7 => {
                *p.after.lock().unwrap() = Some(Box::new(move || {
                    host.shutdown();
                    Ok(())
                }));
            }
            8 => {
                *p.after.lock().unwrap() = Some(Box::new(move || {
                    hosts().remove(owner).map_err(Status::from)?;
                    Ok(())
                }));
            }
            9 => {
                *p.after.lock().unwrap() = Some(Box::new(move || {
                    if kl_host_destroy(owner) == 0 {
                        Ok(())
                    } else {
                        Err(Status::Internal)
                    }
                }));
            }
            _ => {
                *p.after.lock().unwrap() = Some(Box::new(move || {
                    for session in host.host_snapshot().map_err(Status::from)?.sessions {
                        if session.source == Some(source) && session.unlocked {
                            host.lock(session.handle).map_err(Status::from)?;
                        }
                    }
                    let read = host.source_read_begin(source).map_err(Status::from)?;
                    host.source_read_publish(read, &replacement)
                        .map_err(Status::from)?;
                    Ok(())
                }))
            }
        }
        assert!(recover(&f, source, reg, PASSWORD).is_err());
        assert_eq!(
            p.after_status.load(Ordering::SeqCst),
            0,
            "fault injection failed"
        );
        let minted = p.minted.lock().unwrap();
        assert_eq!(minted.len(), 1);
        for (writer, token) in minted.iter() {
            assert!(
                context(owner, *writer).is_err(),
                "new writer leaked after failed publication"
            );
            assert!(
                retained_host.status(token.handle).is_err()
                    || !retained_host.status(token.handle).unwrap().unlocked,
                "new session leaked after failed publication"
            );
        }
        let state = retained_host.host_snapshot();
        assert!(state.is_err() || !state.unwrap().sessions.iter().any(|s| s.unlocked));
        let _ = kl_restore_scope_unregister(owner, reg);
    }
}
fn f_bytes() -> Vec<u8> {
    let mut db = keepass::db::Database::new();
    db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
    let mut bytes = Vec::new();
    db.save(
        &mut bytes,
        keepass::DatabaseKey::new().with_password(PASSWORD),
    )
    .unwrap();
    bytes
}
#[test]
fn typed_recovery_registration_owner_and_source_fences() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let (f, source, _p, reg) = prepared();
    let other = hosts().create().unwrap();
    assert!(matches!(
        crate::api::restore_vault(other, source, reg, PASSWORD.into()),
        Err(BridgeRecoveryUnlockError::InvalidHandle)
    ));
    assert_eq!(
        kl_restore_scope_unregister(other, reg),
        Status::InvalidHandle as u32
    );
    assert!(matches!(
        recover(&f, source + 1, reg, PASSWORD),
        Err(BridgeRecoveryUnlockError::InvalidHandle)
    ));
    assert_eq!(kl_restore_scope_unregister(f.request.host_handle, reg), 0);
    assert!(recover(&f, source, reg, PASSWORD).is_err());
}

#[test]
fn typed_saved_recovery_cleanup_exact_archive_source_epoch_and_retry() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let (f, source, p, reg) = prepared_mode(true);
    let before = f.bytes();
    let blob = f.recovery_blob().unwrap();
    let encoded = blob.encoded().to_vec();
    let result = crate::api::cleanup_saved_recovery(f.request.host_handle, source, reg).unwrap();
    assert!(result.source_epoch > 0);
    assert!(f.bytes() == before);
    assert!(matches!(f.recovery_blob(), Err(StorageError::NotFound)));
    let archived = std::fs::read_dir(f.root.path().join("recovery"))
        .unwrap()
        .filter_map(|e| {
            let path = e.ok()?.path();
            if path.is_file() {
                Some(std::fs::read(path).ok()?)
            } else {
                None
            }
        })
        .filter(|data| *data == encoded)
        .count();
    assert_eq!(archived, 1);
    let _ = kl_restore_scope_unregister(f.request.host_handle, reg);
    let retry = register_restore(&f, source, &p);
    crate::api::cleanup_saved_recovery(f.request.host_handle, source, retry).unwrap();
    assert!(f.bytes() == before);
    let _ = kl_restore_scope_unregister(f.request.host_handle, retry);
}
#[test]
fn typed_saved_recovery_cleanup_refuses_unsaved_and_live_session() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let (f, source, _p, reg) = prepared();
    let before = f.bytes();
    let blob = f.recovery_blob().unwrap().encoded().to_vec();
    assert!(matches!(
        crate::api::cleanup_saved_recovery(f.request.host_handle, source, reg),
        Err(BridgeRecoveryCleanupError::Conflict)
    ));
    assert!(f.bytes() == before);
    assert!(f.recovery_blob().unwrap().encoded() == blob);
    let _ = kl_restore_scope_unregister(f.request.host_handle, reg);
    let (f, source, _p, reg) = prepared_mode(true);
    let live = f
        .owner()
        .host
        .unlock_source(
            &vault_kdbx::EditableKdbxCodec,
            source,
            UnlockCredentials {
                password: Some(PASSWORD),
                keyfile: None,
            },
        )
        .unwrap();
    assert!(matches!(
        crate::api::cleanup_saved_recovery(f.request.host_handle, source, reg),
        Err(BridgeRecoveryCleanupError::Conflict)
    ));
    assert!(f.owner().host.status(live.handle).unwrap().unlocked);
    let _ = kl_restore_scope_unregister(f.request.host_handle, reg);
}
#[test]
fn typed_saved_recovery_cleanup_outer_failure_and_late_revoke_are_uncertain() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    for fault in [1, 2, 3] {
        let (f, source, p, reg) = prepared_mode(true);
        let before = f.bytes();
        let owner = f.request.host_handle;
        match fault {
            1 | 2 => p.fault.store(fault, Ordering::SeqCst),
            _ => {
                *p.after.lock().unwrap() = Some(Box::new(move || {
                    if kl_restore_scope_unregister(owner, reg) == 0 {
                        Ok(())
                    } else {
                        Err(Status::Internal)
                    }
                }))
            }
        }
        assert!(matches!(
            crate::api::cleanup_saved_recovery(owner, source, reg),
            Err(BridgeRecoveryCleanupError::CommitUncertain)
        ));
        assert!(f.bytes() == before);
        assert!(matches!(f.recovery_blob(), Err(StorageError::NotFound)));
        let _ = kl_restore_scope_unregister(owner, reg);
    }
}

#[test]
fn recovery_retirement_core_gate_blocks_inflight_unlock_even_after_cancel() {
    use vault_application::recovery_retirement::RecoveryRetirementTicket;
    use vault_application::{VaultCodec, VaultDocument};
    struct GateCodec {
        host: Arc<CoreHost>,
        source: u64,
        finish: bool,
        ticket: Mutex<Option<RecoveryRetirementTicket>>,
    }
    impl VaultCodec for GateCodec {
        fn unlock(
            &self,
            encrypted: &[u8],
            password: &str,
        ) -> Result<Box<dyn VaultDocument>, vault_domain::CoreError> {
            let document = VaultCodec::unlock(&vault_kdbx::KdbxCodec, encrypted, password)?;
            let state = self.host.host_snapshot()?;
            let epoch = state
                .sources
                .iter()
                .find(|s| s.handle == self.source)
                .ok_or(vault_domain::CoreError::InvalidHandle)?
                .epoch;
            let ticket =
                self.host
                    .prepare_recovery_retirement(self.source, epoch, state.generation)?;
            if self.finish {
                self.host.finish_recovery_retirement(ticket)?;
            } else {
                *self
                    .ticket
                    .lock()
                    .map_err(|_| vault_domain::CoreError::Internal)? = Some(ticket);
            }
            Ok(document)
        }
    }
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    for finish in [false, true] {
        let (f, source, _p, reg) = prepared_mode(true);
        let host = f.owner().host.clone();
        let codec = GateCodec {
            host: host.clone(),
            source,
            finish,
            ticket: Mutex::new(None),
        };
        assert!(matches!(
            host.unlock_source(
                &codec,
                source,
                UnlockCredentials {
                    password: Some(PASSWORD),
                    keyfile: None
                }
            ),
            Err(vault_domain::CoreError::StaleEpoch)
        ));
        if let Some(ticket) = codec.ticket.lock().unwrap().take() {
            assert!(matches!(
                host.unlock_source(
                    &vault_kdbx::KdbxCodec,
                    source,
                    UnlockCredentials {
                        password: Some(PASSWORD),
                        keyfile: None
                    }
                ),
                Err(vault_domain::CoreError::Conflict)
            ));
            host.finish_recovery_retirement(ticket).unwrap();
        }
        let live = host
            .unlock_source(
                &vault_kdbx::KdbxCodec,
                source,
                UnlockCredentials {
                    password: Some(PASSWORD),
                    keyfile: None,
                },
            )
            .unwrap();
        assert!(host.status(live.handle).unwrap().unlocked);
        let _ = kl_restore_scope_unregister(f.request.host_handle, reg);
    }
}
#[test]
fn recovery_retirement_core_gate_publication_rejects_source_refresh_and_lock() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    for lock in [false, true] {
        let (f, source, _p, reg) = prepared_mode(true);
        let host = f.owner().host.clone();
        let state = host.host_snapshot().unwrap();
        let epoch = state
            .sources
            .iter()
            .find(|s| s.handle == source)
            .unwrap()
            .epoch;
        let ticket = host
            .prepare_recovery_retirement(source, epoch, state.generation)
            .unwrap();
        if lock {
            host.lock_sessions().unwrap();
        } else {
            let read = host.source_read_begin(source).unwrap();
            host.source_read_publish(read, &f.bytes()).unwrap();
        }
        let called = std::sync::atomic::AtomicBool::new(false);
        assert!(
            host.publish_recovery_retirement(ticket, || called.store(true, Ordering::SeqCst))
                .is_err()
        );
        assert!(!called.load(Ordering::SeqCst));
        let _ = host.finish_recovery_retirement(ticket);
        let _ = kl_restore_scope_unregister(f.request.host_handle, reg);
    }
}

#[test]
fn typed_saved_recovery_cleanup_rejects_stale_core_ciphertext_cache() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let (f, source, p, reg) = prepared_mode(true);
    let before = f.bytes();
    let blob = f.recovery_blob().unwrap().encoded().to_vec();
    let _ = kl_restore_scope_unregister(f.request.host_handle, reg);
    let host = f.owner().host.clone();
    let read = host.source_read_begin(source).unwrap();
    host.source_read_publish(read, &f_bytes()).unwrap();
    let reg = register_restore(&f, source, &p);
    assert!(matches!(
        crate::api::cleanup_saved_recovery(f.request.host_handle, source, reg),
        Err(BridgeRecoveryCleanupError::Conflict)
    ));
    assert!(f.bytes() == before);
    assert!(f.recovery_blob().unwrap().encoded() == blob);
    let _ = kl_restore_scope_unregister(f.request.host_handle, reg);
}

#[test]
fn typed_saved_recovery_cleanup_outer_failure_before_action_preserves_draft_and_cancels_gate() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let (f, source, p, reg) = prepared_mode(true);
    let before = f.bytes();
    let encoded = f.recovery_blob().unwrap().encoded().to_vec();
    p.fault.store(10, Ordering::SeqCst);
    assert!(matches!(
        crate::api::cleanup_saved_recovery(f.request.host_handle, source, reg),
        Err(BridgeRecoveryCleanupError::StorageUnavailable)
    ));
    assert!(f.bytes() == before);
    assert!(f.recovery_blob().unwrap().encoded() == encoded);
    let _ = kl_restore_scope_unregister(f.request.host_handle, reg);
    p.fault.store(0, Ordering::SeqCst);
    let retry = register_restore(&f, source, &p);
    crate::api::cleanup_saved_recovery(f.request.host_handle, source, retry).unwrap();
    assert!(matches!(f.recovery_blob(), Err(StorageError::NotFound)));
    let _ = kl_restore_scope_unregister(f.request.host_handle, retry);
}

#[path = "editing_authorization_tests.rs"]
mod editing_authorization_tests;

#[path = "recovery_read_tests.rs"]
mod recovery_read_tests;

fn claim_restore(value: &BridgeRecoveryUnlock) -> u32 {
    kl_restore_scope_unlock_claim(
        value.host,
        value.source,
        value.registration,
        KlSessionToken {
            handle: value.session_handle,
            epoch: value.epoch,
        },
        value.writer,
        value.authority,
    )
}

#[test]
fn recovery_handoff_rejects_authority_revoked_during_scope_close() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let (f, source, _provider, registration) = prepared();
    let recovery = recover(&f, source, registration, PASSWORD).unwrap();
    assert!(check_recovery_typed(&recovery).is_ok());
    let mut stale = recovery.clone();
    stale.authority = 0;
    assert!(matches!(check_recovery_typed(&stale), Err(Status::StaleEpoch)));
    let writer = context(recovery.host, recovery.writer).unwrap();
    let original = f.bytes();
    let withdrawn = std::cell::Cell::new(false);
    let result = futures::executor::block_on(crate::unlock_handoff::run(
        recovery.host,
        source,
        true,
        false,
        None,
        Some(registration),
        || std::future::ready(crate::api::BridgeUnlockAuthentication {
            unlock: Some(crate::api::BridgeVaultUnlock {
                host: recovery.host,
                source,
                session_handle: recovery.session_handle,
                epoch: recovery.epoch,
                editable: true,
                vault_name: recovery.vault_name.clone(),
            }),
            recovery: Some(recovery.clone()),
        }),
        |_| std::future::ready(None),
        |_, _| std::future::ready(true),
        |_| {
            withdrawn.set(true);
            std::future::ready(true)
        },
        || {
            writer.host.save_revoke_authority(writer.binding, recovery.authority).unwrap();
            assert!(writer.host.session_revision(writer.token).is_ok());
            std::future::ready(kl_restore_scope_unregister(recovery.host, registration) == 0)
        },
        || std::future::ready(true),
    ));
    assert!(matches!(result, Err(crate::api::BridgeReadError::StaleEpoch)));
    assert!(withdrawn.get());
    assert!(context(recovery.host, recovery.writer).is_err());
    assert!(writer.host.session_revision(writer.token).is_err());
    assert!(f.recovery_blob().is_ok());
    assert!(f.bytes() == original);
}

#[test]
fn typed_document_recovery_reopens_after_save_acknowledgement_is_lost() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let (f, _, provider, old_registration) = prepared();
    let owner = f.request.host_handle;
    assert_eq!(kl_restore_scope_unregister(owner, old_registration), 0);
    let path = f.root.path().join("vault/synthetic.kdbx");
    let original = f.bytes();
    let source = crate::document_entry::open(owner, path.to_str().unwrap()).unwrap();
    let reg = register_restore(&f, source, &provider);
    let value = recover(&f, source, reg, PASSWORD).unwrap();
    assert_eq!(claim_restore(&value), 0);
    let token = KlSessionToken {
        handle: value.session_handle,
        epoch: value.epoch,
    };
    let state = crate::api::query_session_write_state(owner, token.handle, token.epoch).unwrap();
    assert!(state.dirty && state.can_save && !state.needs_recovery);
    let mut registration = 0;
    assert_eq!(
        unsafe {
            kl_local_save_port_register(
                owner,
                value.writer,
                token,
                KlSaveScopePort {
                    abi_version: 2,
                    reserved: 0,
                    context: Arc::as_ptr(&f.provider).cast_mut().cast(),
                    retain: Some(retain),
                    release: Some(release),
                    with_scopes: Some(scopes),
                },
                &mut registration,
            )
        },
        0
    );
    let save = || {
        crate::api::safe_save(
            BridgeSafeSaveRequest {
                host_handle: owner,
                writer: value.writer,
                session_handle: token.handle,
                epoch: token.epoch,
                registration,
            },
            BridgeSafeSavePolicy {
                automatic_enabled: true,
                retention_limit: 12,
            },
            state.revision,
        )
    };
    let draft = f.recovery_blob().unwrap().encoded().to_vec();
    let key = || keepass::DatabaseKey::new().with_password(PASSWORD);
    let mut external = keepass::db::Database::parse(&original, key()).unwrap();
    external.meta.database_name = Some("External Synthetic".into());
    let mut replacement = Vec::new();
    external.save(&mut replacement, key()).unwrap();
    std::fs::write(&path, &replacement).unwrap();
    assert!(matches!(save(), Err(BridgeSaveError::ExternalModification)));
    assert_eq!(f.bytes(), replacement);
    assert_eq!(f.recovery_blob().unwrap().encoded(), draft);
    assert!(f.backup_ciphers().is_empty());
    std::fs::write(&path, &original).unwrap();

    f.deny_backup(true);
    assert!(matches!(save(), Err(BridgeSaveError::BackupFailed)));
    assert_eq!(f.bytes(), original);
    assert_eq!(f.recovery_blob().unwrap().encoded(), draft);
    f.deny_backup(false);
    f.set_fault(1);
    assert!(matches!(save(), Err(BridgeSaveError::CommitUncertain)));
    f.set_fault(0);
    let published = f.bytes();
    assert_ne!(published, original);
    assert!(f.backup_ciphers().contains(&original));
    #[cfg(target_os = "linux")]
    if let Some(destination) = std::env::var_os("KEELUNE_DOCUMENT_RECOVERY_CRASH_FIXTURE") {
        std::fs::rename(f.root.path(), destination).unwrap();
        // Kill only this fixture process before any Rust destructors run.
        unsafe { libc::kill(libc::getpid(), libc::SIGKILL) };
        unreachable!("fixture process should have exited");
    }

    assert_eq!(kl_restore_scope_unregister(owner, reg), 0);
    crate::api::abandon_recovery_unlock(owner, token.handle, token.epoch, value.writer).unwrap();

    let reopened_source = crate::document_entry::open(owner, path.to_str().unwrap()).unwrap();
    let reopened_registration = register_restore(&f, reopened_source, &provider);
    crate::api::cleanup_saved_recovery(owner, reopened_source, reopened_registration).unwrap();
    assert_eq!(f.bytes(), published);
    assert!(matches!(f.recovery_blob(), Err(StorageError::NotFound)));
    assert_eq!(kl_restore_scope_unregister(owner, reopened_registration), 0);

    let reopened = keepass::db::Database::open(
        &mut std::fs::File::open(path).unwrap(),
        keepass::DatabaseKey::new().with_password(PASSWORD),
    )
    .unwrap();
    assert_eq!(
        reopened.meta.database_name.as_deref(),
        Some("Recovered Synthetic")
    );
}

#[cfg(target_os = "linux")]
#[test]
fn typed_document_recovery_cold_reopen_after_process_exit() {
    use std::os::unix::process::ExitStatusExt;
    let directory = tempfile::tempdir().unwrap();
    let fixture = directory.path().join("fixture");
    let child = std::process::Command::new(std::env::current_exe().unwrap())
        .arg("typed_document_recovery_reopens_after_save_acknowledgement_is_lost")
        .env("KEELUNE_DOCUMENT_RECOVERY_CRASH_FIXTURE", &fixture)
        .output()
        .unwrap();
    assert_eq!(child.status.signal(), Some(libc::SIGKILL), "{child:?}");

    let path = fixture.join("vault/synthetic.kdbx");
    let before = fs::read(&path).unwrap();
    let owner = crate::hosts().create().unwrap();
    let source = crate::document_entry::open(owner, path.to_str().unwrap()).unwrap();
    let provider = Arc::new(RestoreLease {
        provider: Arc::new(Provider {
            vault: File::open(fixture.join("vault")).unwrap(),
            recovery: File::open(fixture.join("recovery")).unwrap(),
            backup: File::open(fixture.join("backup")).unwrap(),
            fault: AtomicU32::new(0),
            requested_mask: AtomicU32::new(0),
            deny_backup: std::sync::atomic::AtomicBool::new(false),
        }),
        before: Mutex::new(None),
        after: Mutex::new(None),
        after_status: AtomicU32::new(0),
        owner,
        original_writer: 0,
        minted: Mutex::new(Vec::new()),
        fault: AtomicU32::new(0),
    });
    let reg = register_restore_for_owner(owner, source, &provider);
    crate::api::cleanup_saved_recovery(owner, source, reg).unwrap();
    assert_eq!(fs::read(&path).unwrap(), before);
    assert_eq!(kl_restore_scope_unregister(owner, reg), 0);
    let unlocked =
        crate::typed_unlock::attempts::unlock_and_claim(owner, source, PASSWORD, false).unwrap();
    assert_eq!(unlocked.vault_name.as_deref(), Some("Recovered Synthetic"));
    assert_eq!(crate::kl_host_destroy(owner), 0);
}

#[test]
fn typed_recovery_success_reply_lost_scope_close_reclaims_exact_token_writer_keeps_cipher() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let (f, source, _p, reg) = prepared();
    let original = f.bytes();
    let encrypted = f.recovery_blob().unwrap().encoded().to_vec();
    let value = recover(&f, source, reg, PASSWORD).unwrap();
    assert!(
        f.owner()
            .host
            .status(value.session_handle)
            .unwrap()
            .unlocked
    );
    assert_eq!(kl_restore_scope_unregister(value.host, reg), 0);
    assert!(context(value.host, value.writer).is_err());
    assert!(f.owner().host.status(value.session_handle).is_err());
    assert_eq!(f.bytes(), original);
    assert!(f.recovery_blob().unwrap().encoded() == encrypted);
}
#[test]
fn typed_recovery_claim_is_exact_one_shot_and_late_scope_close_keeps_transferred_session() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let (f, source, _p, reg) = prepared();
    let value = recover(&f, source, reg, PASSWORD).unwrap();
    let token = KlSessionToken {
        handle: value.session_handle,
        epoch: value.epoch,
    };
    for (owner, source, registration, token, writer, authority) in [
        (
            value.host + 1,
            value.source,
            value.registration,
            token,
            value.writer,
            value.authority,
        ),
        (
            value.host,
            value.source + 1,
            value.registration,
            token,
            value.writer,
            value.authority,
        ),
        (
            value.host,
            value.source,
            value.registration + 1,
            token,
            value.writer,
            value.authority,
        ),
        (
            value.host,
            value.source,
            value.registration,
            KlSessionToken {
                handle: token.handle,
                epoch: token.epoch + 1,
            },
            value.writer,
            value.authority,
        ),
        (
            value.host,
            value.source,
            value.registration,
            token,
            value.writer + 1,
            value.authority,
        ),
        (
            value.host,
            value.source,
            value.registration,
            token,
            value.writer,
            value.authority + 1,
        ),
    ] {
        assert_ne!(
            kl_restore_scope_unlock_claim(owner, source, registration, token, writer, authority),
            0
        );
    }
    assert_eq!(claim_restore(&value), 0);
    assert_ne!(claim_restore(&value), 0);
    assert_eq!(kl_restore_scope_unregister(value.host, reg), 0);
    assert!(context(value.host, value.writer).is_ok());
    assert!(
        f.owner()
            .host
            .status(value.session_handle)
            .unwrap()
            .unlocked
    );
    crate::api::abandon_recovery_unlock(
        value.host,
        value.session_handle,
        value.epoch,
        value.writer,
    )
    .unwrap();
}
#[test]
fn typed_recovery_close_cancels_inflight_accessor_without_waiting_for_kdf_or_scope_operation() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let (f, source, p, reg) = prepared();
    let owner = f.request.host_handle;
    let host = f.owner().host.clone();
    let encoded = f.recovery_blob().unwrap().encoded().to_vec();
    let (entered, ready) = std::sync::mpsc::channel();
    let (resume, resumed) = std::sync::mpsc::channel();
    *p.before.lock().unwrap() = Some(Box::new(move || {
        entered.send(()).unwrap();
        resumed.recv().unwrap();
        Ok(())
    }));
    let worker =
        std::thread::spawn(move || crate::api::restore_vault(owner, source, reg, PASSWORD.into()));
    ready
        .recv_timeout(std::time::Duration::from_secs(5))
        .unwrap();
    let (closed, done) = std::sync::mpsc::channel();
    let controller = std::thread::spawn(move || {
        closed
            .send(kl_restore_scope_unregister(owner, reg))
            .unwrap()
    });
    let immediate = done.recv_timeout(std::time::Duration::from_secs(2));
    resume.send(()).unwrap();
    controller.join().unwrap();
    assert_eq!(immediate.unwrap(), 0);
    assert!(worker.join().unwrap().is_err());
    assert!(
        !host
            .host_snapshot()
            .unwrap()
            .sessions
            .iter()
            .any(|s| s.source == Some(source) && s.unlocked)
    );
    assert!(f.recovery_blob().unwrap().encoded() == encoded);
}
#[test]
fn typed_recovery_unclaimed_observer_failure_source_refresh_lock_and_shutdown_revoke() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    for action in 0..4 {
        let (f, source, _p, reg) = prepared();
        let value = recover(&f, source, reg, PASSWORD).unwrap();
        let host = f.owner().host.clone();
        let encrypted = f.recovery_blob().unwrap().encoded().to_vec();
        match action {
            0 => {
                let c = context(value.host, value.writer).unwrap();
                host.save_revoke_authority(c.binding, value.authority)
                    .unwrap();
            }
            1 => {
                // Refresh may not discard the newly recovered dirty model.
                assert!(matches!(
                    host.source_read_begin(source),
                    Err(vault_domain::CoreError::Conflict)
                ));
                assert!(host.status(value.session_handle).unwrap().unlocked);
                assert!(f.recovery_blob().unwrap().encoded() == encrypted);
                // A real lifecycle boundary must revoke that session before
                // replacing the cached source snapshot in this scenario.
                host.lock(value.session_handle).unwrap();
                let read = host.source_read_begin(source).unwrap();
                host.source_read_publish(read, &f.bytes()).unwrap();
            }
            2 => {
                host.lock_sessions().unwrap();
            }
            _ => {
                host.shutdown();
            }
        }
        assert_ne!(claim_restore(&value), 0);
        let _ = kl_restore_scope_unregister(value.host, reg);
        assert!(context(value.host, value.writer).is_err());
        assert!(
            host.status(value.session_handle).is_err()
                || !host.status(value.session_handle).unwrap().unlocked
        );
        assert!(f.recovery_blob().unwrap().encoded() == encrypted);
    }
}
#[test]
fn typed_recovery_claim_close_race_has_one_owner_and_old_epoch_never_closes_new_session() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    for _ in 0..4 {
        let (f, source, _p, reg) = prepared();
        let value = recover(&f, source, reg, PASSWORD).unwrap();
        let (claim, close) = std::thread::scope(|s| {
            let claim = s.spawn(|| claim_restore(&value));
            let close = s.spawn(|| kl_restore_scope_unregister(value.host, reg));
            (claim.join().unwrap(), close.join().unwrap())
        });
        assert_eq!(close, 0);
        assert_eq!(
            f.owner().host.status(value.session_handle).is_ok(),
            claim == 0
        );
        if claim == 0 {
            crate::api::abandon_recovery_unlock(
                value.host,
                value.session_handle,
                value.epoch,
                value.writer,
            )
            .unwrap();
        }
    }
    let (f, source, _p, reg) = prepared();
    let value = recover(&f, source, reg, PASSWORD).unwrap();
    let host = f.owner().host.clone();
    host.lock(value.session_handle).unwrap();
    let next = host
        .unlock_source(
            &vault_kdbx::EditableKdbxCodec,
            source,
            UnlockCredentials {
                password: Some(PASSWORD),
                keyfile: None,
            },
        )
        .unwrap();
    assert_eq!(kl_restore_scope_unregister(value.host, reg), 0);
    assert!(host.status(next.handle).unwrap().unlocked);
    assert!(context(value.host, value.writer).is_err());
}
