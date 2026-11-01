//! Real KDBX recovery authentication, private mutation capability only.
use super::*;
use std::{
    fs::{self, File},
    os::{fd::AsRawFd, unix::fs::PermissionsExt},
};
struct Provider {
    file: File,
    mode: AtomicUsize,
    after: Mutex<Option<Box<dyn FnOnce() -> u32 + Send>>>,
}
impl Provider {
    fn scope(&self) -> KlLocalScope {
        KlLocalScope {
            descriptor: self.file.as_raw_fd(),
            reserved: 0,
            callbacks: KlLocalCallbacks {
                context: std::ptr::null_mut(),
                check: Some(check_ok),
                publish: Some(publish_ok),
                io_denied: None,
            },
        }
    }
    fn port(p: &Arc<Self>) -> KlRecoveryCopyScopePort {
        KlRecoveryCopyScopePort {
            abi_version: 1,
            reserved: 0,
            context: Arc::as_ptr(p).cast_mut().cast(),
            retain: Some(retain),
            release: Some(release),
            with_scope: Some(scopes),
        }
    }
}
unsafe extern "C" fn retain(p: *mut c_void) {
    unsafe { Arc::increment_strong_count(p.cast::<Provider>()) }
}
unsafe extern "C" fn release(p: *mut c_void) {
    unsafe { Arc::decrement_strong_count(p.cast::<Provider>()) }
}
unsafe extern "C" fn check_ok(_: *mut c_void) -> u32 {
    0
}
unsafe extern "C" fn publish_ok(_: *mut c_void, a: Action, c: *mut c_void) -> u32 {
    unsafe { a(c) }
}
unsafe extern "C" fn scopes(p: *mut c_void, a: CopyAction, c: *mut c_void) -> u32 {
    let p = unsafe { &*p.cast::<Provider>() };
    let mode = p.mode.load(Ordering::SeqCst);
    if mode == 1 {
        return 13;
    }
    if mode == 2 {
        return 0;
    }
    if mode == 4 {
        let raw = c as usize;
        let fd = p.file.as_raw_fd();
        return std::thread::spawn(move || unsafe {
            a(
                raw as *mut c_void,
                KlLocalScope {
                    descriptor: fd,
                    reserved: 0,
                    callbacks: KlLocalCallbacks {
                        context: std::ptr::null_mut(),
                        check: Some(check_ok),
                        publish: Some(publish_ok),
                        io_denied: None,
                    },
                },
            )
        })
        .join()
        .unwrap_or(255);
    }
    let _ = unsafe { a(c, p.scope()) };
    if mode == 3 {
        let _ = unsafe { a(c, p.scope()) };
    }
    let hook = match p.after.lock() {
        Ok(mut h) => h.take(),
        Err(_) => return 255,
    };
    if let Some(hook) = hook {
        let code = hook();
        if code != 0 {
            return code;
        }
    }
    if mode == 5 { 13 } else { 0 }
}
struct Fixture {
    root: tempfile::TempDir,
    owner: u64,
    host: Arc<CoreHost>,
    source: u64,
    provider: Arc<Provider>,
    registration: u64,
    fingerprint: [u8; 32],
    id: [u8; 32],
}
impl Fixture {
    fn new(detached: bool) -> Self {
        let root = tempfile::tempdir().unwrap();
        for name in ["vault", "recovery"] {
            fs::create_dir(root.path().join(name)).unwrap();
            fs::set_permissions(root.path().join(name), fs::Permissions::from_mode(0o700)).unwrap();
        }
        let mut db = keepass::db::Database::new();
        db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        let mut bytes = vec![];
        db.save(
            &mut bytes,
            keepass::DatabaseKey::new().with_password("fixture-only"),
        )
        .unwrap();
        fs::write(root.path().join("vault/input.kdbx"), &bytes).unwrap();
        let owner = hosts().create().unwrap();
        let host = hosts().get(owner).unwrap();
        let source = host.source_create().unwrap();
        host.source_read_publish(host.source_read_begin(source).unwrap(), &bytes)
            .unwrap();
        let token = host
            .unlock_source(
                &vault_kdbx::EditableKdbxCodec,
                source,
                UnlockCredentials {
                    password: Some("fixture-only"),
                    keyfile: None,
                },
            )
            .unwrap();
        let provider = Arc::new(Provider {
            file: File::open(root.path().join("recovery")).unwrap(),
            mode: AtomicUsize::new(0),
            after: Mutex::new(None),
        });
        let vault = File::open(root.path().join("vault")).unwrap();
        let vault_scope = KlLocalScope {
            descriptor: vault.as_raw_fd(),
            reserved: 0,
            callbacks: KlLocalCallbacks {
                context: std::ptr::null_mut(),
                check: Some(check_ok),
                publish: Some(publish_ok),
                io_denied: None,
            },
        };
        let id = [37; 32];
        let mut writer = 0;
        let mut authority = 0;
        assert_eq!(
            unsafe {
                kl_local_bind(
                    owner,
                    KlSessionToken {
                        handle: token.handle,
                        epoch: token.epoch,
                    },
                    vault_scope,
                    provider.scope(),
                    b"input.kdbx".as_ptr(),
                    10,
                    id.as_ptr(),
                    &mut writer,
                    &mut authority,
                )
            },
            0
        );
        let context = context(owner, writer).unwrap();
        unsafe {
            mutate_command(
                &context,
                provider.scope(),
                vault_domain::VaultMutation::EditMetadata {
                    edit: vault_domain::VaultMetadataEdit {
                        name: Some("Synthetic recovery copy"),
                        history_max_items: None,
                        history_max_size: None,
                        recycle_bin_enabled: None,
                        confirm_history_pruning: false,
                    },
                    revision: 0,
                },
            )
        }
        .unwrap();
        let (fd, fence) = unsafe { scope(provider.scope()) }.unwrap();
        let state = RecoveryFileState::new(fd, RecoveryId::new(id).unwrap(), &fence).unwrap();
        let blob = state.bind(fd, &fence).unwrap().read().unwrap();
        let fingerprint = blob.fingerprint();
        host.close_token(token).unwrap();
        let _ = kl_local_close(owner, writer);
        drop(context);
        let (owner, host, source) = if detached {
            assert_eq!(crate::kl_host_destroy(owner), 0);
            let owner = hosts().create().unwrap();
            (owner, hosts().get(owner).unwrap(), 0)
        } else {
            (owner, host, source)
        };
        let mut f = Self {
            root,
            owner,
            host,
            source,
            provider,
            registration: 0,
            fingerprint,
            id,
        };
        assert_eq!(f.register(), 0);
        f
    }
    fn register(&mut self) -> u32 {
        unsafe {
            kl_recovery_copy_scope_register(
                self.owner,
                self.source,
                self.id.as_ptr(),
                self.fingerprint.as_ptr(),
                Provider::port(&self.provider),
                &mut self.registration,
            )
        }
    }
    fn prepare(&self, password: &str) -> Result<Receipt, Error> {
        crate::api::prepare_recovery_copy(
            self.owner,
            self.source,
            self.registration,
            password.into(),
        )
    }
    fn path(&self) -> std::path::PathBuf {
        self.root
            .path()
            .join("recovery")
            .join(format!("recovery-{}.klr", "25".repeat(32)))
    }
}
impl Drop for Fixture {
    fn drop(&mut self) {
        let _ = kl_recovery_copy_scope_unregister(self.owner, self.registration);
        let _ = crate::kl_host_destroy(self.owner);
    }
}
fn gate() -> std::sync::MutexGuard<'static, ()> {
    crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner())
}
#[test]
fn recovery_copy_auth_source_and_detached_real_kdbx_confirm_transfer() {
    let _g = gate();
    for detached in [false, true] {
        let f = Fixture::new(detached);
        let before = fs::read(f.path()).unwrap();
        let r = f.prepare("fixture-only").unwrap();
        assert_eq!(r.host, f.owner);
        assert_eq!(r.source, f.source);
        assert_eq!(r.revision, 1);
        assert!(crate::api::cancel_session_copy(f.owner, r.request).is_err());
        assert!(crate::api::cancel_manual_backup(f.owner, r.request).is_err());
        crate::api::confirm_recovery_copy(f.owner, f.source, f.registration, r.request).unwrap();
        assert_eq!(
            kl_recovery_copy_scope_unregister(f.owner, f.registration),
            0
        );
        let source = if f.source == 0 {
            None
        } else {
            let snap = f.host.host_snapshot().unwrap();
            Some((
                f.source,
                snap.sources
                    .iter()
                    .find(|s| s.handle == f.source)
                    .unwrap()
                    .epoch,
            ))
        };
        let generation = f.host.host_snapshot().unwrap().generation;
        assert_eq!(
            save_as::recovery_copy_check(f.owner, r.request, source, generation).unwrap(),
            1
        );
        assert_eq!(fs::read(f.path()).unwrap(), before);
        crate::api::cancel_recovery_copy(f.owner, r.request).unwrap();
        crate::api::cancel_recovery_copy(f.owner, r.request).unwrap();
    }
}
#[test]
fn recovery_copy_auth_wrong_password_and_stale_witness_never_create_request() {
    let _g = gate();
    let mut f = Fixture::new(false);
    assert!(matches!(
        f.prepare("wrong-synthetic"),
        Err(Error::InvalidCredentials)
    ));
    assert!(
        get(f.owner, f.source, f.registration)
            .unwrap()
            .pending
            .lock()
            .unwrap()
            .is_none()
    );
    f.fingerprint[0] ^= 1;
    assert_eq!(f.register(), 0);
    let before = fs::read(f.path()).unwrap();
    assert!(matches!(f.prepare("fixture-only"), Err(Error::Conflict)));
    assert_eq!(fs::read(f.path()).unwrap(), before);
}
#[test]
fn recovery_copy_auth_lost_prepare_or_confirm_ack_exact_cleanup() {
    let _g = gate();
    let f = Fixture::new(false);
    let r = f.prepare("fixture-only").unwrap();
    assert_eq!(
        kl_recovery_copy_scope_unregister(f.owner, f.registration),
        0
    );
    assert!(
        crate::api::confirm_recovery_copy(f.owner, f.source, f.registration, r.request).is_err()
    );
    crate::api::cancel_recovery_copy(f.owner, r.request).unwrap();
    let f = Fixture::new(true);
    let r = f.prepare("fixture-only").unwrap();
    crate::api::confirm_recovery_copy(f.owner, f.source, f.registration, r.request).unwrap();
    crate::api::cancel_recovery_copy(f.owner, r.request).unwrap();
    assert_eq!(
        kl_recovery_copy_scope_unregister(f.owner, f.registration),
        0
    );
}
#[test]
fn recovery_copy_auth_outer_error_and_callback_contract_release_pending() {
    let _g = gate();
    for mode in [1, 2, 3, 4, 5] {
        let f = Fixture::new(false);
        let before = fs::read(f.path()).unwrap();
        f.provider.mode.store(mode, Ordering::SeqCst);
        assert!(f.prepare("fixture-only").is_err());
        assert!(
            get(f.owner, f.source, f.registration)
                .unwrap()
                .pending
                .lock()
                .unwrap()
                .is_none()
        );
        assert_eq!(fs::read(f.path()).unwrap(), before);
    }
}
#[test]
fn recovery_copy_auth_late_lock_shutdown_and_source_epoch_are_revoked() {
    let _g = gate();
    for change in ["lock", "destroy", "refresh"] {
        let f = Fixture::new(false);
        let owner = f.owner;
        let host = f.host.clone();
        let source = f.source;
        *f.provider.after.lock().unwrap() = Some(Box::new(move || match change {
            "lock" => crate::kl_host_lock_all(owner),
            "destroy" => crate::kl_host_destroy(owner),
            _ => {
                let read = match host.source_read_begin(source) {
                    Ok(r) => r,
                    Err(e) => return Status::from(e) as u32,
                };
                match host.source_read_publish(read, b"synthetic replacement") {
                    Ok(_) => 0,
                    Err(e) => Status::from(e) as u32,
                }
            }
        }));
        assert!(f.prepare("fixture-only").is_err());
        assert!(f.root.path().join("recovery").exists());
    }
}
#[test]
fn recovery_copy_auth_wrong_owner_source_and_scope_replacement_preserve_request_ownership() {
    let _g = gate();
    let mut f = Fixture::new(false);
    let r = f.prepare("fixture-only").unwrap();
    assert!(
        crate::api::confirm_recovery_copy(f.owner + 1, f.source, f.registration, r.request)
            .is_err()
    );
    assert!(
        crate::api::confirm_recovery_copy(f.owner, f.source + 1, f.registration, r.request)
            .is_err()
    );
    assert!(crate::api::cancel_recovery_copy(f.owner + 1, r.request).is_err());
    assert_eq!(f.register(), 0);
    assert!(
        crate::api::confirm_recovery_copy(f.owner, f.source, f.registration, r.request).is_err()
    );
    crate::api::cancel_recovery_copy(f.owner, r.request).unwrap();
}

struct InterruptedReplace(AtomicUsize);
unsafe extern "C" fn interrupt_before_publish(raw: *mut c_void, a: Action, c: *mut c_void) -> u32 {
    let p = unsafe { &*raw.cast::<InterruptedReplace>() };
    // Replacing an existing file publishes backup, intent, then target.
    if p.0.fetch_add(1, Ordering::SeqCst) == 2 {
        return 13;
    }
    unsafe { a(c) }
}
#[test]
fn recovery_copy_auth_settles_interrupted_exact_private_transaction_before_kdf() {
    let _g = gate();
    let f = Fixture::new(false);
    let original = fs::read(f.path()).unwrap();
    let failure = InterruptedReplace(AtomicUsize::new(0));
    let borrowed = KlLocalScope {
        descriptor: f.provider.file.as_raw_fd(),
        reserved: 0,
        callbacks: KlLocalCallbacks {
            context: std::ptr::from_ref(&failure).cast_mut().cast(),
            check: Some(check_ok),
            publish: Some(interrupt_before_publish),
            io_denied: None,
        },
    };
    let (fd, fence) = unsafe { scope(borrowed) }.unwrap();
    let name = f.path().file_name().unwrap().to_str().unwrap().to_owned();
    let file = AuthorizedFileState::new(fd, &name, &fence).unwrap();
    let provider = file.bind(fd, &fence).unwrap();
    let observed = provider.read_snapshot(&name).unwrap();
    assert!(
        provider
            .commit(&name, &original, Some(observed.version))
            .is_err()
    );
    assert_eq!(failure.0.load(Ordering::SeqCst), 3);
    drop(provider);
    // The typed operation owns writable private scope and explicitly settles
    // that exact interrupted transaction before authenticating the same witness.
    let result = f.prepare("fixture-only").unwrap();
    assert_eq!(fs::read(f.path()).unwrap(), original);
    crate::api::confirm_recovery_copy(f.owner, f.source, f.registration, result.request).unwrap();
    crate::api::cancel_recovery_copy(f.owner, result.request).unwrap();
}

fn output_port(p: &Arc<Provider>) -> output_scope::KlOutputScopePort {
    output_scope::KlOutputScopePort {
        abi_version: 1,
        reserved: 0,
        context: Arc::as_ptr(p).cast_mut().cast(),
        retain: Some(retain),
        release: Some(release),
        with_scope: Some(scopes),
    }
}
fn output_provider(f: &Fixture, name: &str) -> Arc<Provider> {
    let path = f.root.path().join(name);
    fs::create_dir(&path).unwrap();
    fs::set_permissions(&path, fs::Permissions::from_mode(0o700)).unwrap();
    Arc::new(Provider {
        file: File::open(path).unwrap(),
        mode: AtomicUsize::new(0),
        after: Mutex::new(None),
    })
}
fn output_register(f: &Fixture, request: u64, p: &Arc<Provider>, name: &str) -> Result<u64, u32> {
    let mut registration = 0;
    let status = unsafe {
        output_scope::kl_recovery_copy_output_scope_register(
            f.owner,
            f.source,
            request,
            name.as_ptr(),
            name.len(),
            output_port(p),
            &mut registration,
        )
    };
    if status == 0 {
        Ok(registration)
    } else {
        Err(status)
    }
}
fn run_copy(
    f: &Fixture,
    r: &Receipt,
    registration: u64,
    reconcile: bool,
) -> Result<crate::api::BridgeRecoveryCopyResult, Error> {
    crate::api::run_recovery_copy(
        f.owner,
        f.source,
        r.request,
        registration,
        r.revision,
        reconcile,
    )
}
fn completion_register(f: &Fixture, request: u64) -> u64 {
    let mut registration = 0;
    let port = recovery_mutation::KlRecoveryMutationScopePort {
        abi_version: 1,
        reserved: 0,
        context: Arc::as_ptr(&f.provider).cast_mut().cast(),
        retain: Some(retain),
        release: Some(release),
        with_scope: Some(scopes),
    };
    assert_eq!(
        unsafe {
            recovery_mutation::kl_recovery_mutation_scope_register(
                f.owner,
                request,
                port,
                &mut registration,
            )
        },
        0
    );
    registration
}
#[test]
fn recovery_copy_execute_confirmed_source_and_detached_create_then_exact_finish() {
    let _g = gate();
    for detached in [false, true] {
        let f = Fixture::new(detached);
        let r = f.prepare("fixture-only").unwrap();
        let original = fs::read(f.path()).unwrap();
        let p = output_provider(&f, "output");
        assert!(output_register(&f, r.request, &p, "copy.kdbx").is_err());
        crate::api::confirm_recovery_copy(f.owner, f.source, f.registration, r.request).unwrap();
        let reg = output_register(&f, r.request, &p, "copy.kdbx").unwrap();
        let result = run_copy(&f, &r, reg, false).unwrap();
        assert_eq!(
            result.outcome,
            crate::api::BridgeRecoveryCopyOutcome::Created
        );
        assert_eq!(fs::read(f.path()).unwrap(), original);
        let copied = fs::read(f.root.path().join("output/copy.kdbx")).unwrap();
        let db = keepass::Database::parse(
            &copied,
            keepass::DatabaseKey::new().with_password("fixture-only"),
        )
        .unwrap();
        assert_eq!(
            db.meta.database_name.as_deref(),
            Some("Synthetic recovery copy")
        );
        let completion = completion_register(&f, r.request);
        assert!(
            crate::api::finish_session_copy(f.owner, 1, 1, r.request, completion, r.revision)
                .is_err()
        );
        crate::api::finish_recovery_copy(f.owner, f.source, r.request, completion, r.revision)
            .unwrap();
        assert!(!f.path().exists());
        crate::api::finish_recovery_copy(f.owner, f.source, r.request, completion, r.revision)
            .unwrap();
        crate::api::cancel_recovery_copy(f.owner, r.request).unwrap();
    }
}
#[test]
fn recovery_copy_execute_uncertain_regrant_same_target_and_explicit_missing_retry() {
    let _g = gate();
    let f = Fixture::new(false);
    let r = f.prepare("fixture-only").unwrap();
    crate::api::confirm_recovery_copy(f.owner, f.source, f.registration, r.request).unwrap();
    let p = output_provider(&f, "output");
    let mut reg = output_register(&f, r.request, &p, "copy.kdbx").unwrap();
    assert_eq!(save_as::kl_save_as_scope_failed(f.owner, r.request), 1); // Target is not bound until its first run.
    p.mode.store(5, Ordering::SeqCst);
    assert!(matches!(
        run_copy(&f, &r, reg, false),
        Err(Error::CommitUncertain)
    ));
    let exact = fs::read(f.root.path().join("output/copy.kdbx")).unwrap();
    p.mode.store(0, Ordering::SeqCst);
    assert!(run_copy(&f, &r, reg, false).is_err());
    reg = output_register(&f, r.request, &p, "copy.kdbx").unwrap();
    assert_eq!(
        run_copy(&f, &r, reg, true).unwrap().outcome,
        crate::api::BridgeRecoveryCopyOutcome::Created
    );
    assert_eq!(
        fs::read(f.root.path().join("output/copy.kdbx")).unwrap(),
        exact
    );
    fs::remove_file(f.root.path().join("output/copy.kdbx")).unwrap();
    assert_eq!(save_as::kl_save_as_scope_failed(f.owner, r.request), 0);
    assert_eq!(
        run_copy(&f, &r, reg, true).unwrap().outcome,
        crate::api::BridgeRecoveryCopyOutcome::ReadyToCreate
    );
    assert!(!f.root.path().join("output/copy.kdbx").exists());
    assert_eq!(
        run_copy(&f, &r, reg, false).unwrap().outcome,
        crate::api::BridgeRecoveryCopyOutcome::Created
    );
    crate::api::cancel_recovery_copy(f.owner, r.request).unwrap();
}
#[test]
fn recovery_copy_execute_wrong_source_revision_and_replacement_directory_preserve_files() {
    let _g = gate();
    let f = Fixture::new(false);
    let r = f.prepare("fixture-only").unwrap();
    crate::api::confirm_recovery_copy(f.owner, f.source, f.registration, r.request).unwrap();
    let p = output_provider(&f, "output");
    let reg = output_register(&f, r.request, &p, "copy.kdbx").unwrap();
    assert!(
        crate::api::run_recovery_copy(f.owner, f.source + 1, r.request, reg, r.revision, false)
            .is_err()
    );
    assert!(
        crate::api::run_recovery_copy(f.owner, f.source, r.request, reg, r.revision + 1, false)
            .is_err()
    );
    run_copy(&f, &r, reg, false).unwrap();
    let p2 = output_provider(&f, "other-output");
    let newreg = output_register(&f, r.request, &p2, "copy.kdbx").unwrap();
    assert!(run_copy(&f, &r, newreg, true).is_err());
    assert!(!f.root.path().join("other-output/copy.kdbx").exists());
    crate::api::cancel_recovery_copy(f.owner, r.request).unwrap();
}
#[test]
fn recovery_copy_execute_finish_lost_ack_retries_without_writing_second_copy() {
    let _g = gate();
    let f = Fixture::new(true);
    let r = f.prepare("fixture-only").unwrap();
    crate::api::confirm_recovery_copy(f.owner, f.source, f.registration, r.request).unwrap();
    let p = output_provider(&f, "output");
    let reg = output_register(&f, r.request, &p, "copy.kdbx").unwrap();
    run_copy(&f, &r, reg, false).unwrap();
    let exact = fs::read(f.root.path().join("output/copy.kdbx")).unwrap();
    let completion = completion_register(&f, r.request);
    f.provider.mode.store(5, Ordering::SeqCst);
    assert!(matches!(
        crate::api::finish_recovery_copy(f.owner, f.source, r.request, completion, r.revision),
        Err(Error::CommitUncertain)
    ));
    f.provider.mode.store(0, Ordering::SeqCst);
    crate::api::finish_recovery_copy(f.owner, f.source, r.request, completion, r.revision).unwrap();
    assert_eq!(
        fs::read(f.root.path().join("output/copy.kdbx")).unwrap(),
        exact
    );
    crate::api::cancel_recovery_copy(f.owner, r.request).unwrap();
    assert!(
        crate::api::finish_recovery_copy(f.owner, f.source, r.request, completion, r.revision)
            .is_err()
    );
}
#[test]
fn recovery_copy_execute_late_lock_never_reports_created() {
    let _g = gate();
    let f = Fixture::new(false);
    let r = f.prepare("fixture-only").unwrap();
    crate::api::confirm_recovery_copy(f.owner, f.source, f.registration, r.request).unwrap();
    let p = output_provider(&f, "output");
    let reg = output_register(&f, r.request, &p, "copy.kdbx").unwrap();
    let owner = f.owner;
    *p.after.lock().unwrap() = Some(Box::new(move || crate::kl_host_lock_all(owner)));
    assert!(matches!(
        run_copy(&f, &r, reg, false),
        Err(Error::CommitUncertain)
    ));
    assert!(f.root.path().join("output/copy.kdbx").exists());
    crate::api::cancel_recovery_copy(f.owner, r.request).unwrap();
}

#[test]
fn recovery_copy_confirm_wrong_real_plan_cannot_authorize_it_source_or_detached() {
    let _g = gate();
    for detached in [false, true] {
        let f = Fixture::new(detached);
        let pending = f.prepare("fixture-only").unwrap();
        // The retained internal ABI can prepare another real plan. It is not
        // owned by the typed authentication registration's pending receipt.
        let mut other = 0;
        let status = unsafe {
            if detached {
                save_as::kl_save_as_prepare_detached_recovery(
                    f.owner,
                    f.provider.scope(),
                    f.id.as_ptr(),
                    f.fingerprint.as_ptr(),
                    b"fixture-only".as_ptr(),
                    12,
                    std::ptr::null(),
                    0,
                    1,
                    &mut other,
                )
            } else {
                save_as::kl_save_as_prepare_recovery(
                    f.owner,
                    f.source,
                    f.provider.scope(),
                    f.id.as_ptr(),
                    f.fingerprint.as_ptr(),
                    b"fixture-only".as_ptr(),
                    12,
                    std::ptr::null(),
                    0,
                    1,
                    &mut other,
                )
            }
        };
        assert_eq!(status, 0);
        assert_ne!(other, pending.request);
        let p = output_provider(&f, "wrong-plan-output");
        assert!(output_register(&f, other, &p, "copy.kdbx").is_err());
        assert!(
            crate::api::confirm_recovery_copy(f.owner, f.source, f.registration, other).is_err()
        );
        // A failed confirm must not have flipped the other plan's ownership bit.
        assert!(output_register(&f, other, &p, "copy.kdbx").is_err());
        assert_eq!(
            *get(f.owner, f.source, f.registration)
                .unwrap()
                .pending
                .lock()
                .unwrap(),
            Some(pending.request)
        );
        crate::api::confirm_recovery_copy(f.owner, f.source, f.registration, pending.request)
            .unwrap();
        assert!(output_register(&f, pending.request, &p, "copy.kdbx").is_ok());
        assert!(output_register(&f, other, &p, "copy.kdbx").is_err());
        assert!(!f.root.path().join("wrong-plan-output/copy.kdbx").exists());
        crate::api::cancel_recovery_copy(f.owner, other).unwrap();
        crate::api::cancel_recovery_copy(f.owner, pending.request).unwrap();
    }
}

#[test]
fn recovery_copy_execute_lost_created_receipt_rechecks_exact_target_without_regrant() {
    let _g = gate();
    for detached in [false, true] {
        let f = Fixture::new(detached);
        let r = f.prepare("fixture-only").unwrap();
        crate::api::confirm_recovery_copy(f.owner, f.source, f.registration, r.request).unwrap();
        let p = output_provider(&f, "lost-ack-output");
        let reg = output_register(&f, r.request, &p, "copy.kdbx").unwrap();
        assert_eq!(
            run_copy(&f, &r, reg, false).unwrap().outcome,
            crate::api::BridgeRecoveryCopyOutcome::Created
        );
        assert_eq!(
            run_copy(&f, &r, reg, true).unwrap().outcome,
            crate::api::BridgeRecoveryCopyOutcome::Created
        );
        let path = f.root.path().join("lost-ack-output/copy.kdbx");
        fs::write(&path, b"foreign exact target replacement").unwrap();
        assert!(run_copy(&f, &r, reg, true).is_err());
        assert_eq!(
            fs::read(&path).unwrap(),
            b"foreign exact target replacement"
        );
        assert!(f.path().exists());
        crate::api::cancel_recovery_copy(f.owner, r.request).unwrap();
    }
}
