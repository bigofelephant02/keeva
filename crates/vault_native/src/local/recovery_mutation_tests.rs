//! Real encrypted session-copy completion and private recovery archival.
use super::*;
use std::{
    fs::{self, File},
    os::{fd::AsRawFd, unix::fs::PermissionsExt},
};
struct Provider {
    directory: File,
    mode: AtomicUsize,
    live: AtomicBool,
}
impl Provider {
    fn scope(&self) -> KlLocalScope {
        KlLocalScope {
            descriptor: self.directory.as_raw_fd(),
            reserved: 0,
            callbacks: KlLocalCallbacks {
                context: std::ptr::from_ref(self).cast_mut().cast(),
                check: Some(allow),
                publish: Some(namespace),
                io_denied: None,
            },
        }
    }
    fn port(p: &Arc<Self>) -> KlRecoveryMutationScopePort {
        KlRecoveryMutationScopePort {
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
unsafe extern "C" fn allow(p: *mut c_void) -> u32 {
    let p = unsafe { &*p.cast::<Provider>() };
    if p.live.load(Ordering::SeqCst) { 0 } else { 4 }
}
unsafe extern "C" fn namespace(p: *mut c_void, a: Action, c: *mut c_void) -> u32 {
    if unsafe { allow(p) } != 0 {
        return 4;
    }
    unsafe { a(c) }
}
unsafe extern "C" fn noop(_: *mut c_void) -> u32 {
    0
}
unsafe extern "C" fn direct(_: *mut c_void, a: Action, c: *mut c_void) -> u32 {
    unsafe { a(c) }
}
unsafe extern "C" fn scopes(p: *mut c_void, a: MutationAction, c: *mut c_void) -> u32 {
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
        let fd = p.directory.as_raw_fd();
        return std::thread::spawn(move || unsafe {
            a(
                raw as *mut c_void,
                KlLocalScope {
                    descriptor: fd,
                    reserved: 0,
                    callbacks: KlLocalCallbacks {
                        context: std::ptr::null_mut(),
                        check: Some(noop),
                        publish: Some(direct),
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
    if mode == 5 { 13 } else { 0 }
}
struct Fixture {
    root: tempfile::TempDir,
    owner: u64,
    host: Arc<CoreHost>,
    token: SessionToken,
    writer: u64,
    request: u64,
    revision: u64,
    provider: Arc<Provider>,
    registration: u64,
    _vault: File,
    output: File,
}
impl Fixture {
    fn new(dirty: bool, manual: bool) -> Self {
        let root = tempfile::tempdir().unwrap();
        for n in ["vault", "output", "recovery"] {
            fs::create_dir(root.path().join(n)).unwrap();
            fs::set_permissions(root.path().join(n), fs::Permissions::from_mode(0o700)).unwrap();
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
        let token = host
            .unlock_with_credentials(
                &vault_kdbx::EditableKdbxCodec,
                &bytes,
                UnlockCredentials {
                    password: Some("fixture-only"),
                    keyfile: None,
                },
            )
            .unwrap();
        let vault = File::open(root.path().join("vault")).unwrap();
        let output = File::open(root.path().join("output")).unwrap();
        let provider = Arc::new(Provider {
            directory: File::open(root.path().join("recovery")).unwrap(),
            mode: AtomicUsize::new(0),
            live: AtomicBool::new(true),
        });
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
                    Self::raw(&vault),
                    provider.scope(),
                    b"input.kdbx".as_ptr(),
                    10,
                    [31u8; 32].as_ptr(),
                    &mut writer,
                    &mut authority,
                )
            },
            0
        );
        let mut f = Self {
            root,
            owner,
            host,
            token,
            writer,
            request: 0,
            revision: 0,
            provider,
            registration: 0,
            _vault: vault,
            output,
        };
        if dirty {
            f.mutate("Synthetic copied draft");
            f.revision = 1;
        }
        let mut request = 0;
        assert_eq!(
            unsafe {
                (if manual {
                    save_as::kl_manual_backup_prepare
                } else {
                    save_as::kl_save_as_prepare
                })(
                    owner,
                    KlSessionToken {
                        handle: token.handle,
                        epoch: token.epoch,
                    },
                    f.revision,
                    Self::raw(&f.output),
                    b"copy.kdbx".as_ptr(),
                    9,
                    &mut request,
                )
            },
            0
        );
        f.request = request;
        assert_eq!(
            unsafe { save_as::kl_save_as_create(owner, request, Self::raw(&f.output)) },
            0
        );
        f
    }
    fn raw(file: &File) -> KlLocalScope {
        KlLocalScope {
            descriptor: file.as_raw_fd(),
            reserved: 0,
            callbacks: KlLocalCallbacks {
                context: std::ptr::null_mut(),
                check: Some(noop),
                publish: Some(direct),
                io_denied: None,
            },
        }
    }
    fn mutate(&self, name: &str) {
        let c = context(self.owner, self.writer).unwrap();
        let current = self.host.session_revision(self.token).unwrap();
        unsafe {
            mutate_command(
                &c,
                self.provider.scope(),
                vault_domain::VaultMutation::EditMetadata {
                    edit: vault_domain::VaultMetadataEdit {
                        name: Some(name),
                        history_max_items: None,
                        history_max_size: None,
                        recycle_bin_enabled: None,
                        confirm_history_pruning: false,
                    },
                    revision: current,
                },
            )
        }
        .unwrap();
    }
    fn register(&mut self) -> u32 {
        unsafe {
            kl_recovery_mutation_scope_register(
                self.owner,
                self.request,
                Provider::port(&self.provider),
                &mut self.registration,
            )
        }
    }
    fn finish(&self) -> Result<BridgeSessionCopyCompletion, BridgeSessionCopyError> {
        finish(
            self.owner,
            self.token.handle,
            self.token.epoch,
            self.request,
            self.registration,
            self.revision,
        )
    }
    fn recovery(&self) -> std::path::PathBuf {
        self.root
            .path()
            .join("recovery")
            .join(format!("recovery-{}.klr", "1f".repeat(32)))
    }
}
impl Drop for Fixture {
    fn drop(&mut self) {
        let _ = kl_recovery_mutation_scope_unregister(self.owner, self.registration);
        let _ = save_as::kl_save_as_close(self.owner, self.request);
        let _ = kl_local_close(self.owner, self.writer);
        let _ = crate::kl_host_destroy(self.owner);
    }
}
fn gate() -> std::sync::MutexGuard<'static, ()> {
    crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner())
}
#[test]
fn recovery_mutation_clean_completion_closes_only_original_and_retries_same_scope() {
    let _g = gate();
    let mut f = Fixture::new(false, false);
    assert_eq!(f.register(), 0);
    let original = fs::read(f.root.path().join("vault/input.kdbx")).unwrap();
    f.finish().unwrap();
    assert!(f.host.session_revision(f.token).is_err());
    f.finish().unwrap();
    assert_eq!(
        fs::read(f.root.path().join("vault/input.kdbx")).unwrap(),
        original
    );
    assert!(!f.recovery().exists());
}
#[test]
fn recovery_mutation_dirty_exact_draft_archives_and_preserves_original_cipher() {
    let _g = gate();
    let mut f = Fixture::new(true, false);
    let before = fs::read(f.recovery()).unwrap();
    let original = fs::read(f.root.path().join("vault/input.kdbx")).unwrap();
    assert_eq!(f.register(), 0);
    f.finish().unwrap();
    assert!(!f.recovery().exists());
    let archived: Vec<_> = fs::read_dir(f.root.path().join("recovery"))
        .unwrap()
        .map(|e| e.unwrap().path())
        .filter(|p| p.is_file())
        .collect();
    assert!(archived.iter().any(|p| fs::read(p).unwrap() == before));
    f.finish().unwrap();
    assert_eq!(
        fs::read(f.root.path().join("vault/input.kdbx")).unwrap(),
        original
    );
}
#[test]
fn recovery_mutation_newer_candidate_and_wrong_identity_never_archive() {
    let _g = gate();
    let mut f = Fixture::new(true, false);
    assert_eq!(f.register(), 0);
    assert!(
        finish(
            f.owner + 1,
            f.token.handle,
            f.token.epoch,
            f.request,
            f.registration,
            f.revision
        )
        .is_err()
    );
    assert!(
        finish(
            f.owner,
            f.token.handle,
            f.token.epoch + 1,
            f.request,
            f.registration,
            f.revision
        )
        .is_err()
    );
    assert!(
        finish(
            f.owner,
            f.token.handle + 1,
            f.token.epoch,
            f.request,
            f.registration,
            f.revision
        )
        .is_err()
    );
    assert!(
        finish(
            f.owner,
            f.token.handle,
            f.token.epoch,
            f.request + 1,
            f.registration,
            f.revision
        )
        .is_err()
    );
    assert!(
        finish(
            f.owner,
            f.token.handle,
            f.token.epoch,
            f.request,
            f.registration,
            f.revision + 1
        )
        .is_err()
    );
    f.mutate("Synthetic newer draft");
    let newer = fs::read(f.recovery()).unwrap();
    assert!(f.finish().is_err());
    assert_eq!(fs::read(f.recovery()).unwrap(), newer);
    assert_eq!(f.host.session_revision(f.token).unwrap(), 2);
}
#[test]
fn recovery_mutation_outer_failure_then_explicit_repeat_is_idempotent() {
    let _g = gate();
    let mut f = Fixture::new(true, false);
    assert_eq!(f.register(), 0);
    f.provider.mode.store(5, Ordering::SeqCst);
    assert!(matches!(
        f.finish(),
        Err(BridgeSessionCopyError::CommitUncertain)
    ));
    assert!(f.host.session_revision(f.token).is_err());
    assert!(!f.recovery().exists());
    f.provider.mode.store(0, Ordering::SeqCst);
    f.finish().unwrap();
    f.finish().unwrap();
}
#[test]
fn recovery_mutation_provider_contract_rejections_and_duplicate_uncertainty() {
    let _g = gate();
    for mode in [1, 2, 4] {
        let mut f = Fixture::new(true, false);
        assert_eq!(f.register(), 0);
        let before = fs::read(f.recovery()).unwrap();
        f.provider.mode.store(mode, Ordering::SeqCst);
        assert!(f.finish().is_err());
        assert_eq!(fs::read(f.recovery()).unwrap(), before);
        assert_eq!(f.host.session_revision(f.token).unwrap(), 1);
    }
    let mut f = Fixture::new(true, false);
    assert_eq!(f.register(), 0);
    f.provider.mode.store(3, Ordering::SeqCst);
    assert!(matches!(
        f.finish(),
        Err(BridgeSessionCopyError::CommitUncertain)
    ));
    f.provider.mode.store(0, Ordering::SeqCst);
    f.finish().unwrap();
}
#[test]
fn recovery_mutation_wrong_purpose_scope_revocation_request_close_and_lock() {
    let _g = gate();
    let mut manual = Fixture::new(false, true);
    assert_ne!(manual.register(), 0);
    for action in ["unregister", "request", "lock", "host"] {
        let mut f = Fixture::new(true, false);
        assert_eq!(f.register(), 0);
        let before = fs::read(f.recovery()).unwrap();
        match action {
            "unregister" => {
                assert_eq!(
                    kl_recovery_mutation_scope_unregister(f.owner, f.registration),
                    0
                );
            }
            "request" => {
                assert_eq!(save_as::kl_save_as_close(f.owner, f.request), 0);
            }
            "lock" => {
                assert_eq!(crate::kl_host_lock_all(f.owner), 0);
            }
            _ => {
                assert_eq!(crate::kl_host_destroy(f.owner), 0);
            }
        }
        assert!(f.finish().is_err());
        assert_eq!(fs::read(f.recovery()).unwrap(), before);
    }
}

#[test]
fn recovery_mutation_different_stored_record_is_retained_after_session_closure() {
    let _g = gate();
    let mut f = Fixture::new(true, false);
    assert_eq!(f.register(), 0);
    // A different envelope cannot be silently archived as the copied candidate.
    let changed = b"synthetic different recovery record";
    fs::write(f.recovery(), changed).unwrap();
    assert!(matches!(
        f.finish(),
        Err(BridgeSessionCopyError::CommitUncertain)
    ));
    assert!(f.host.session_revision(f.token).is_err());
    assert_eq!(fs::read(f.recovery()).unwrap(), changed);
    assert!(f.finish().is_err());
    assert_eq!(fs::read(f.recovery()).unwrap(), changed);
}

#[test]
fn recovery_mutation_retry_rejects_replacement_directory_even_with_exact_blob() {
    let _g = gate();
    let mut f = Fixture::new(true, false);
    assert_eq!(f.register(), 0);
    let exact = fs::read(f.recovery()).unwrap();
    f.provider.mode.store(5, Ordering::SeqCst);
    assert!(matches!(
        f.finish(),
        Err(BridgeSessionCopyError::CommitUncertain)
    ));
    let other = tempfile::tempdir().unwrap();
    fs::set_permissions(other.path(), fs::Permissions::from_mode(0o700)).unwrap();
    let path = other.path().join(f.recovery().file_name().unwrap());
    fs::write(&path, &exact).unwrap();
    let replacement = Arc::new(Provider {
        directory: File::open(other.path()).unwrap(),
        mode: AtomicUsize::new(0),
        live: AtomicBool::new(true),
    });
    let mut registration = 0;
    assert_eq!(
        unsafe {
            kl_recovery_mutation_scope_register(
                f.owner,
                f.request,
                Provider::port(&replacement),
                &mut registration,
            )
        },
        0
    );
    assert!(
        finish(
            f.owner,
            f.token.handle,
            f.token.epoch,
            f.request,
            registration,
            f.revision
        )
        .is_err()
    );
    assert_eq!(fs::read(&path).unwrap(), exact);
    assert_eq!(
        kl_recovery_mutation_scope_unregister(f.owner, registration),
        0
    );
    // The original pinned directory can still complete idempotently.
    f.provider.mode.store(0, Ordering::SeqCst);
    assert_eq!(f.register(), 0);
    f.finish().unwrap();
}
