//! Typed restoration through the same owned three-scope capability as save.
use super::*;
use crate::local::platform_save_port::{KlSaveScopePort, kl_local_save_port_register};
type Hook = Box<dyn FnOnce() -> u32 + Send>;
struct SaveLease {
    vault: Arc<Provider>,
    recovery: Arc<Provider>,
    backup: Arc<Provider>,
    mode: AtomicUsize,
    before: Mutex<Option<Hook>>,
    after: Mutex<Option<Hook>>,
    hook_status: AtomicUsize,
    mask: AtomicUsize,
}
unsafe extern "C" fn retain_save(raw: *mut c_void) {
    unsafe { Arc::increment_strong_count(raw.cast::<SaveLease>()) }
}
unsafe extern "C" fn release_save(raw: *mut c_void) {
    unsafe { Arc::decrement_strong_count(raw.cast::<SaveLease>()) }
}
unsafe extern "C" fn save_scopes(
    raw: *mut c_void,
    mask: u32,
    action: unsafe extern "C" fn(*mut c_void, KlLocalScope, KlLocalScope, KlLocalScope) -> u32,
    context: *mut c_void,
) -> u32 {
    let p = unsafe { &*raw.cast::<SaveLease>() };
    p.mask.store(mask as usize, Ordering::SeqCst);
    let before = match p.before.lock() {
        Ok(mut h) => h.take(),
        Err(_) => return 255,
    };
    if let Some(h) = before {
        let code = h();
        p.hook_status.store(code as usize, Ordering::SeqCst);
        if code != 0 {
            return code;
        }
    }
    let _ = unsafe {
        action(
            context,
            p.vault.scope(),
            p.recovery.scope(),
            p.backup.scope(),
        )
    };
    if p.mode.load(Ordering::SeqCst) == 2 {
        let _ = unsafe {
            action(
                context,
                p.vault.scope(),
                p.recovery.scope(),
                p.backup.scope(),
            )
        };
    }
    let after = match p.after.lock() {
        Ok(mut h) => h.take(),
        Err(_) => return 255,
    };
    if let Some(h) = after {
        let code = h();
        p.hook_status.store(code as usize, Ordering::SeqCst);
        if code != 0 {
            return code;
        }
    }
    if p.mode.load(Ordering::SeqCst) == 1 {
        13
    } else {
        0
    }
}
struct RestoreFixture {
    f: Fixture,
    _vault: tempfile::TempDir,
    _recovery: tempfile::TempDir,
    lease: Arc<SaveLease>,
    request: BridgeSafeSaveRequest,
    verified: u64,
    target: Vec<u8>,
    name: String,
}
impl RestoreFixture {
    fn new() -> Self {
        let f = Fixture::new(false, true);
        let mut db = keepass::db::Database::new();
        db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        db.root_mut()
            .add_entry()
            .set_unprotected("Title", "synthetic restore target");
        let mut target = Vec::new();
        db.save(
            &mut target,
            keepass::DatabaseKey::new().with_password("fixture-only"),
        )
        .unwrap();
        BackupWorkspace::open(f.root.path(), VAULT, 12)
            .unwrap()
            .create_snapshot(1, BackupKind::Automatic, &target)
            .unwrap();
        let item = f.list().unwrap().items.remove(0);
        let verified = verify_backup_typed(&f.request(), item.entry_token, "fixture-only")
            .unwrap()
            .verified_token;
        let vault = private_directory();
        let recovery = private_directory();
        std::fs::write(vault.path().join("vault.kdbx"), &f.encrypted).unwrap();
        let lease = Arc::new(SaveLease {
            vault: Provider::new(vault.path()),
            recovery: Provider::new(recovery.path()),
            backup: f.provider.clone(),
            mode: AtomicUsize::new(0),
            before: Mutex::new(None),
            after: Mutex::new(None),
            hook_status: AtomicUsize::new(0),
            mask: AtomicUsize::new(0),
        });
        let mut writer = 0;
        let mut authority = 0;
        assert_eq!(
            unsafe {
                kl_local_bind(
                    f.owner,
                    KlSessionToken {
                        handle: f.token.handle,
                        epoch: f.token.epoch,
                    },
                    lease.vault.scope(),
                    lease.recovery.scope(),
                    b"vault.kdbx".as_ptr(),
                    10,
                    SOURCE_ID.as_ptr(),
                    &mut writer,
                    &mut authority,
                )
            },
            0
        );
        let mut registration = 0;
        let port = KlSaveScopePort {
            abi_version: 2,
            reserved: 0,
            context: Arc::as_ptr(&lease).cast_mut().cast(),
            retain: Some(retain_save),
            release: Some(release_save),
            with_scopes: Some(save_scopes),
        };
        assert_eq!(
            unsafe {
                kl_local_save_port_register(
                    f.owner,
                    writer,
                    KlSessionToken {
                        handle: f.token.handle,
                        epoch: f.token.epoch,
                    },
                    port,
                    &mut registration,
                )
            },
            0
        );
        let request = BridgeSafeSaveRequest {
            host_handle: f.owner,
            writer,
            session_handle: f.token.handle,
            epoch: f.token.epoch,
            registration,
        };
        Self {
            f,
            _vault: vault,
            _recovery: recovery,
            lease,
            request,
            verified,
            target,
            name: item.name,
        }
    }
    fn request(&self) -> BridgeSafeSaveRequest {
        BridgeSafeSaveRequest {
            host_handle: self.request.host_handle,
            writer: self.request.writer,
            session_handle: self.request.session_handle,
            epoch: self.request.epoch,
            registration: self.request.registration,
        }
    }
    fn read(&self) -> BridgeBackupReadRequest {
        self.f.request()
    }
    fn restore(
        &self,
        revision: u64,
        password: &str,
    ) -> Result<BridgeBackupRestoreResult, BridgeBackupRestoreError> {
        crate::api::restore_verified_backup(
            self.request(),
            self.read(),
            self.verified,
            revision,
            12,
            password.into(),
        )
    }
    fn bytes(&self) -> Vec<u8> {
        std::fs::read(self._vault.path().join("vault.kdbx")).unwrap()
    }
}
#[test]
fn typed_verified_backup_restore_exact_cipher_and_mandatory_protection() {
    let _gate = gate();
    let f = RestoreFixture::new();
    let receipt = f.restore(0, "fixture-only").unwrap();
    assert_eq!(receipt.writer, f.request.writer);
    assert_eq!(receipt.verified_token, f.verified);
    assert_eq!(receipt.read_registration, f.f.identity.registration);
    assert_eq!(f.lease.mask.load(Ordering::SeqCst), 7);
    assert!(f.bytes() == f.target);
    assert!(f.f.host.status(f.f.token.handle).is_err());
    let mut protected = 0;
    for file in std::fs::read_dir(f.f.root.path()).unwrap() {
        let path = file.unwrap().path();
        if path.extension().is_some_and(|e| e == "kdbx")
            && std::fs::read(&path).unwrap() == f.f.encrypted
        {
            protected += 1
        }
    }
    assert_eq!(
        protected, 1,
        "mandatory exact original-cipher protection point missing"
    );
}
#[test]
fn typed_verified_backup_restore_precommit_rejections_preserve_original() {
    let _gate = gate();
    let f = RestoreFixture::new();
    assert!(matches!(
        f.restore(1, "fixture-only"),
        Err(BridgeBackupRestoreError::Conflict)
    ));
    assert!(matches!(
        f.restore(0, "wrong"),
        Err(BridgeBackupRestoreError::AuthenticationFailed)
    ));
    let mut read = f.read();
    read.source_handle += 1;
    assert!(
        crate::api::restore_verified_backup(
            f.request(),
            read,
            f.verified,
            0,
            12,
            "fixture-only".into()
        )
        .is_err()
    );
    let mut request = f.request();
    request.registration += 1;
    assert!(
        crate::api::restore_verified_backup(
            request,
            f.read(),
            f.verified,
            0,
            12,
            "fixture-only".into()
        )
        .is_err()
    );
    std::fs::write(f.f.root.path().join(&f.name), b"replacement").unwrap();
    assert!(matches!(
        f.restore(0, "fixture-only"),
        Err(BridgeBackupRestoreError::Conflict)
    ));
    assert!(f.bytes() == f.f.encrypted);
}
#[test]
fn typed_verified_backup_restore_outer_and_revocation_commit_outcomes() {
    let _gate = gate();
    for fault in 1..=5 {
        let f = RestoreFixture::new();
        let read = f.read();
        let host = f.f.host.clone();
        let owner = f.f.owner;
        let readreg = f.f.identity.registration;
        match fault {
            1 | 2 => f.lease.mode.store(fault, Ordering::SeqCst),
            3 => {
                *f.lease.before.lock().unwrap() = Some(Box::new(move || {
                    kl_backup_read_scope_unregister(owner, readreg)
                }))
            }
            4 => {
                *f.lease.after.lock().unwrap() = Some(Box::new(move || {
                    kl_backup_read_scope_unregister(owner, readreg)
                }))
            }
            _ => {
                *f.lease.after.lock().unwrap() =
                    Some(Box::new(move || host.lock_all().map(|()| 0).unwrap_or(255)))
            }
        }
        let result = crate::api::restore_verified_backup(
            f.request(),
            read,
            f.verified,
            0,
            12,
            "fixture-only".into(),
        );
        assert_eq!(f.lease.hook_status.load(Ordering::SeqCst), 0);
        if fault == 3 {
            assert!(result.is_err());
            assert!(f.bytes() == f.f.encrypted)
        } else {
            assert!(matches!(
                result,
                Err(BridgeBackupRestoreError::CommitUncertain)
            ));
            assert!(f.bytes() == f.target)
        }
    }
}

#[test]
fn typed_verified_backup_restore_dirty_and_bounds_never_write() {
    let _gate = gate();
    let f = RestoreFixture::new();
    assert!(matches!(
        crate::api::restore_verified_backup(
            f.request(),
            f.read(),
            f.verified,
            0,
            0,
            "fixture-only".into()
        ),
        Err(BridgeBackupRestoreError::InvalidArgument)
    ));
    assert!(matches!(
        crate::api::restore_verified_backup(f.request(), f.read(), 0, 0, 12, "fixture-only".into()),
        Err(BridgeBackupRestoreError::NotFound)
    ));
    let accepted = crate::api::mutate_metadata(
        f.request(),
        0,
        BridgeVaultMetadataMutation {
            name: Some("synthetic unsaved".into()),
            history_max_items: None,
            history_max_size: None,
            recycle_bin_enabled: None,
            confirm_history_pruning: false,
        },
        BridgeSafeSavePolicy {
            automatic_enabled: false,
            retention_limit: 12,
        },
    )
    .unwrap();
    assert_eq!(accepted.phase, BridgeSavePhase::Dirty);
    assert!(matches!(
        f.restore(accepted.revision, "fixture-only"),
        Err(BridgeBackupRestoreError::Conflict)
    ));
    assert!(f.bytes() == f.f.encrypted);
}
