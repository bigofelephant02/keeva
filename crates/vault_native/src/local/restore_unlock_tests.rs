//! Real encrypted drafts, scoped authority, and late revocation cleanup.
use super::*;
use crate::local::restore_unlock::{
    KlRestoreScopePort, kl_restore_scope_register, kl_restore_scope_unregister,
};
type AfterRestore = Box<dyn FnOnce() -> Result<(), Status> + Send>;
struct RestoreLease {
    provider: Arc<Provider>,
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
    let host = f.owner().host.clone();
    host.lock(f.request.session_handle).unwrap();
    let source = host.source_create().unwrap();
    let read = host.source_read_begin(source).unwrap();
    host.source_read_publish(read, &bytes).unwrap();
    let p = Arc::new(RestoreLease {
        provider: f.provider.clone(),
        after: Mutex::new(None),
        fault: AtomicU32::new(0),
        after_status: AtomicU32::new(0),
        owner: f.request.host_handle,
        original_writer: f.request.writer,
        minted: Mutex::new(Vec::new()),
    });
    let port = KlRestoreScopePort {
        abi_version: 1,
        reserved: 0,
        context: Arc::as_ptr(&p).cast_mut().cast(),
        retain: Some(keep),
        release: Some(release_restore),
        with_scopes: Some(restore_scopes),
    };
    let mut reg = 0;
    assert_eq!(
        unsafe {
            kl_restore_scope_register(
                f.request.host_handle,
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
    (f, source, p, reg)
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
