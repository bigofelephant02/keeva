//! Recovery metadata over real rich encrypted drafts; no mutation during query.
use super::*;
use crate::local::recovery_read::{
    KlRecoveryReadScopePort, kl_recovery_read_scope_register, kl_recovery_read_scope_unregister,
};
unsafe extern "C" fn read_scope(
    raw: *mut c_void,
    action: unsafe extern "C" fn(*mut c_void, KlLocalScope) -> u32,
    context: *mut c_void,
) -> u32 {
    let p = unsafe { &*raw.cast::<RestoreLease>() };
    let mode = p.fault.load(Ordering::SeqCst);
    if mode == 10 {
        return 13;
    }
    if mode == 11 {
        return 0;
    }
    if mode == 12 {
        let pointer = context as usize;
        let fd = p.provider.recovery.as_raw_fd();
        return std::thread::spawn(move || unsafe {
            action(
                pointer as *mut c_void,
                KlLocalScope {
                    descriptor: fd,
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
    let result = unsafe { action(context, lease(&p.provider.recovery)) };
    if mode == 2 {
        let _ = unsafe { action(context, lease(&p.provider.recovery)) };
    }
    let after = match p.after.lock() {
        Ok(mut h) => h.take(),
        Err(_) => return 255,
    };
    if let Some(after) = after {
        let code = after().map(|()| 0).unwrap_or_else(|e| e as u32);
        p.after_status.store(code, Ordering::SeqCst);
        if code != 0 {
            return code;
        }
    }
    if mode == 1 {
        13
    } else {
        let _ = result;
        0
    }
}
fn register_read(f: &Fixture, source: u64, p: &Arc<RestoreLease>, id: u8) -> u64 {
    let port = KlRecoveryReadScopePort {
        abi_version: 1,
        reserved: 0,
        context: Arc::as_ptr(p).cast_mut().cast(),
        retain: Some(keep),
        release: Some(release_restore),
        with_scope: Some(read_scope),
    };
    let mut reg = 0;
    assert_eq!(
        unsafe {
            kl_recovery_read_scope_register(
                f.request.host_handle,
                source,
                [id; 32].as_ptr(),
                port,
                &mut reg,
            )
        },
        0
    );
    reg
}
fn query(
    f: &Fixture,
    source: u64,
    reg: u64,
) -> Result<BridgeRecoveryState, BridgeRecoveryStateError> {
    crate::api::query_recovery_state(f.request.host_handle, source, reg)
}
fn private_files(f: &Fixture) -> Vec<(String, Vec<u8>)> {
    let mut files = std::fs::read_dir(f.root.path().join("recovery"))
        .unwrap()
        .map(|e| {
            let p = e.unwrap().path();
            (
                p.file_name().unwrap().to_str().unwrap().to_owned(),
                std::fs::read(p).unwrap(),
            )
        })
        .collect::<Vec<_>>();
    files.sort_by(|a, b| a.0.cmp(&b.0));
    files
}
#[test]
fn typed_recovery_state_all_four_dispositions_are_read_only() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    for mode in 0..4 {
        let (f, source, p, restore) = prepared_mode(mode == 2);
        let _ = kl_restore_scope_unregister(f.request.host_handle, restore);
        if mode == 3 {
            let host = f.owner().host.clone();
            let read = host.source_read_begin(source).unwrap();
            host.source_read_publish(read, &f_bytes()).unwrap();
        }
        let before = private_files(&f);
        let vault = f.bytes();
        let reg = register_read(&f, source, &p, if mode == 0 { 30 } else { 29 });
        let value = query(&f, source, reg).unwrap();
        let expected = match mode {
            0 => BridgeRecoveryDisposition::None,
            1 => BridgeRecoveryDisposition::Unsaved,
            2 => BridgeRecoveryDisposition::AlreadySaved,
            _ => BridgeRecoveryDisposition::Conflict,
        };
        assert_eq!(value.disposition, expected);
        assert_eq!(value.host, f.request.host_handle);
        assert_eq!(value.source, source);
        assert_eq!(value.registration, reg);
        assert!(value.source_epoch > 0);
        assert!(private_files(&f) == before);
        assert!(f.bytes() == vault);
        assert_eq!(
            kl_recovery_read_scope_unregister(f.request.host_handle, reg),
            0
        );
    }
}
#[test]
fn typed_recovery_state_corruption_and_foreign_scope_do_not_report_none() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let (f, source, p, restore) = prepared();
    let _ = kl_restore_scope_unregister(f.request.host_handle, restore);
    let reg = register_read(&f, source, &p, 29);
    assert!(matches!(
        crate::api::query_recovery_state(u64::MAX, source, reg),
        Err(BridgeRecoveryStateError::InvalidHandle)
    ));
    assert!(matches!(
        query(&f, source + 1, reg),
        Err(BridgeRecoveryStateError::InvalidHandle)
    ));
    let path = f
        .root
        .path()
        .join("recovery")
        .join(format!("recovery-{}.klr", "1d".repeat(32)));
    std::fs::write(path, b"damaged synthetic recovery").unwrap();
    let before = private_files(&f);
    assert!(query(&f, source, reg).is_err());
    assert!(private_files(&f) == before);
    let _ = kl_recovery_read_scope_unregister(f.request.host_handle, reg);
}
#[test]
fn typed_recovery_state_count_thread_outer_and_epoch_fences_reject_late_results() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    for mode in [1, 2, 3, 4, 5, 6, 10, 11, 12] {
        let (f, source, p, restore) = prepared();
        let _ = kl_restore_scope_unregister(f.request.host_handle, restore);
        let reg = register_read(&f, source, &p, 29);
        let owner = f.request.host_handle;
        let host = f.owner().host.clone();
        let cipher = f.bytes();
        let files = private_files(&f);
        match mode {
            1 | 2 | 10 | 11 | 12 => p.fault.store(mode, Ordering::SeqCst),
            3 => {
                *p.after.lock().unwrap() = Some(Box::new(move || {
                    if kl_recovery_read_scope_unregister(owner, reg) == 0 {
                        Ok(())
                    } else {
                        Err(Status::Internal)
                    }
                }))
            }
            4 => {
                *p.after.lock().unwrap() =
                    Some(Box::new(move || host.lock_sessions().map_err(Status::from)))
            }
            5 => {
                *p.after.lock().unwrap() = Some(Box::new(move || {
                    let read = host.source_read_begin(source).map_err(Status::from)?;
                    host.source_read_publish(read, &cipher)
                        .map_err(Status::from)?;
                    Ok(())
                }))
            }
            _ => {
                *p.after.lock().unwrap() = Some(Box::new(move || {
                    host.shutdown();
                    Ok(())
                }))
            }
        }
        assert!(query(&f, source, reg).is_err());
        assert_eq!(p.after_status.load(Ordering::SeqCst), 0);
        assert!(private_files(&f) == files);
        let _ = kl_recovery_read_scope_unregister(owner, reg);
    }
}
#[test]
fn typed_recovery_state_registration_replacement_and_source_read_pending_fail_closed() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let (f, source, p, restore) = prepared();
    let _ = kl_restore_scope_unregister(f.request.host_handle, restore);
    let old = register_read(&f, source, &p, 29);
    let new = register_read(&f, source, &p, 29);
    assert!(matches!(
        query(&f, source, old),
        Err(BridgeRecoveryStateError::InvalidHandle)
    ));
    query(&f, source, new).unwrap();
    assert_eq!(
        kl_recovery_read_scope_unregister(u64::MAX, new),
        Status::InvalidHandle as u32
    );
    let read = f.owner().host.source_read_begin(source).unwrap();
    let port = KlRecoveryReadScopePort {
        abi_version: 1,
        reserved: 0,
        context: Arc::as_ptr(&p).cast_mut().cast(),
        retain: Some(keep),
        release: Some(release_restore),
        with_scope: Some(read_scope),
    };
    let mut rejected = 99;
    assert_eq!(
        unsafe {
            kl_recovery_read_scope_register(
                f.request.host_handle,
                source,
                [29; 32].as_ptr(),
                port,
                &mut rejected,
            )
        },
        Status::Conflict as u32
    );
    assert_eq!(rejected, 0);
    assert!(query(&f, source, new).is_err());
    let _ = f.owner().host.source_read_cancel(read);
    let _ = kl_recovery_read_scope_unregister(f.request.host_handle, new);
}

#[test]
fn typed_recovery_state_immutable_borrow_does_not_block_kdf_and_rejects_its_late_lock() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let (f, source, p, restore) = prepared();
    let _ = kl_restore_scope_unregister(f.request.host_handle, restore);
    let reg = register_read(&f, source, &p, 29);
    let host = f.owner().host.clone();
    let state = host.host_snapshot().unwrap();
    let epoch = state
        .sources
        .iter()
        .find(|s| s.handle == source)
        .unwrap()
        .epoch;
    let read = host.with_source_snapshot(source, epoch, state.generation, |cipher| {
        if cipher.is_empty() {
            return Err(vault_domain::CoreError::InvalidDatabase);
        }
        let token = host.unlock_source(
            &vault_kdbx::KdbxCodec,
            source,
            UnlockCredentials {
                password: Some(PASSWORD),
                keyfile: None,
            },
        )?;
        host.lock(token.handle)?;
        Ok::<(), vault_domain::CoreError>(())
    });
    assert!(matches!(read, Err(vault_domain::CoreError::StaleEpoch)));
    assert!(query(&f, source, reg).is_err());
    let _ = kl_recovery_read_scope_unregister(f.request.host_handle, reg);
}

#[test]
fn recovery_workflow_validates_the_post_cleanup_epoch_and_grant_withdrawal() {
    use crate::api::{
        BridgeRecoveryDirectoryBorrow as Borrow, BridgeRecoveryDirectoryError as Error,
        BridgeRecoveryDirectoryGrant as Grant, BridgeRecoveryDirectoryTask as Task,
    };
    use futures::executor::block_on;
    use std::{cell::Cell, future::ready};
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    for (task, lock, confirm, expected) in [
        (Task::Cleanup, false, true, Ok(None)),
        (Task::Cleanup, true, true, Err(Error::Uncertain)),
        (Task::Cleanup, false, false, Err(Error::Uncertain)),
        (Task::RetireForUnlock, false, false, Err(Error::Uncertain)),
        (Task::RetireForUnlock, true, true, Err(Error::Uncertain)),
    ] {
        let (f, source, _provider, registration) = prepared_mode(true);
        let host = f.request.host_handle;
        let returns = Cell::new(0);
        let result = block_on(crate::recovery_directory::run(
            task,
            Some("synthetic".into()),
            false,
            |_| -> std::future::Ready<Borrow> { panic!("cleanup must keep its exact source") },
            |selection| {
                ready(Borrow {
                    grant: Some(Grant {
                        host,
                        source,
                        registration,
                        selection: Some(selection),
                    }),
                    error: None,
                    can_reselect: false,
                })
            },
            || {
                returns.set(returns.get() + 1);
                assert_eq!(kl_restore_scope_unregister(host, registration), 0);
                if lock {
                    assert_eq!(crate::kl_host_lock_sessions(host), 0);
                }
                ready(confirm)
            },
            || ready(true),
        ));
        assert_eq!(result, expected);
        assert_eq!(returns.get(), 1);
    }
}

#[test]
fn stale_recovery_refresh_cannot_acquire_a_directory() {
    use crate::api::{
        BridgeRecoveryDirectoryBorrow as Borrow, BridgeRecoveryDirectoryError as Error,
        BridgeRecoveryDirectoryTask as Task,
    };
    use std::{cell::Cell, future::ready};
    let live = Cell::new(true);
    let result = futures::executor::block_on(
        crate::recovery_directory::run(
            Task::Inspect,
            Some("synthetic".into()),
            true,
            |_| {
                live.set(false);
                ready(Borrow {
                    grant: None,
                    error: None,
                    can_reselect: false,
                })
            },
            |_| -> std::future::Ready<Borrow> { panic!("a lost selection cannot borrow a grant") },
            || -> std::future::Ready<bool> { panic!("no grant was acquired") },
            || ready(live.get()),
        ),
    );
    assert_eq!(result, Err(Error::Stale));
}
