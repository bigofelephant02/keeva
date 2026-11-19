//! Synthetic encrypted candidates; no production KDF shortcuts enter the app.
use super::*;
use crate::api::BridgeVaultCreationPhase as Phase;
use std::sync::atomic::AtomicUsize;
use std::{
    fs::{self, File},
    os::{fd::AsRawFd, unix::fs::PermissionsExt},
};
type Hook = Box<dyn FnOnce() -> u32 + Send>;
struct Provider {
    file: File,
    mode: AtomicUsize,
    before: Mutex<Option<Hook>>,
    after: Mutex<Option<Hook>>,
    releases: AtomicUsize,
}
impl Provider {
    fn scope(&self) -> KlLocalScope {
        KlLocalScope {
            descriptor: self.file.as_raw_fd(),
            selected_file: std::ptr::null(),
            reserved: 0,
            callbacks: KlLocalCallbacks {
                context: std::ptr::null_mut(),
                check: Some(allow),
                publish: Some(namespace),
                io_denied: None,
            },
        }
    }
    fn port(p: &Arc<Self>) -> KlOutputScopePort {
        KlOutputScopePort {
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
    let r = unsafe { &*p.cast::<Provider>() };
    r.releases.fetch_add(1, Ordering::SeqCst);
    unsafe { Arc::decrement_strong_count(p.cast::<Provider>()) }
}
unsafe extern "C" fn allow(_: *mut c_void) -> u32 {
    0
}
unsafe extern "C" fn namespace(_: *mut c_void, a: Action, c: *mut c_void) -> u32 {
    unsafe { a(c) }
}
unsafe extern "C" fn scopes(
    p: *mut c_void,
    a: unsafe extern "C" fn(*mut c_void, KlLocalScope) -> u32,
    c: *mut c_void,
) -> u32 {
    let p = unsafe { &*p.cast::<Provider>() };
    let mode = p.mode.load(Ordering::SeqCst);
    if mode == 1 {
        return 13;
    }
    if mode == 2 {
        return 0;
    }
    if let Some(hook) = p.before.lock().unwrap().take() {
        let code = hook();
        if code != 0 {
            return code;
        }
    }
    if mode == 4 {
        let raw = c as usize;
        let fd = p.file.as_raw_fd();
        return std::thread::spawn(move || unsafe {
            a(
                raw as *mut c_void,
                KlLocalScope {
                    descriptor: fd,
                    selected_file: std::ptr::null(),
                    reserved: 0,
                    callbacks: KlLocalCallbacks {
                        context: std::ptr::null_mut(),
                        check: Some(allow),
                        publish: Some(namespace),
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
    if let Some(hook) = p.after.lock().unwrap().take() {
        let code = hook();
        if code != 0 {
            return code;
        }
    }
    if mode == 5 { 13 } else { 0 }
}
struct Codec(AtomicUsize);
impl vault_application::creation::NewVaultCodec for Codec {
    fn create(
        &self,
        _: &str,
        _: UnlockCredentials<'_>,
    ) -> Result<Vec<u8>, vault_domain::CoreError> {
        self.0.fetch_add(1, Ordering::SeqCst);
        Ok(b"synthetic encrypted creation candidate".to_vec())
    }
}
struct Fixture {
    root: tempfile::TempDir,
    owner: u64,
    provider: Arc<Provider>,
    registration: u64,
    codec: Codec,
}
impl Fixture {
    fn new() -> Self {
        let root = tempfile::tempdir().unwrap();
        fs::set_permissions(root.path(), fs::Permissions::from_mode(0o700)).unwrap();
        let owner = hosts().create().unwrap();
        let provider = Arc::new(Provider {
            file: File::open(root.path()).unwrap(),
            mode: AtomicUsize::new(0),
            before: Mutex::new(None),
            after: Mutex::new(None),
            releases: AtomicUsize::new(0),
        });
        let mut registration = 0;
        assert_eq!(
            unsafe {
                kl_creation_scope_register(
                    owner,
                    0,
                    b"new.kdbx".as_ptr(),
                    8,
                    Provider::port(&provider),
                    &mut registration,
                )
            },
            0
        );
        Self {
            root,
            owner,
            provider,
            registration,
            codec: Codec(AtomicUsize::new(0)),
        }
    }
    fn prepare(&self) -> Receipt {
        prepare_with_codec(
            self.owner,
            self.registration,
            "Synthetic",
            "fixture-only",
            &self.codec,
        )
        .unwrap()
    }
    fn path(&self) -> std::path::PathBuf {
        self.root.path().join("new.kdbx")
    }
    fn verified(&self, request: u64) -> u32 {
        let mut out = 0;
        let code =
            unsafe { kl_creation_scope_created(self.owner, request, self.registration, &mut out) };
        if code == 0 {
            assert_eq!(out, 1)
        }
        code
    }
}
impl Drop for Fixture {
    fn drop(&mut self) {
        let _ = kl_creation_scope_unregister(self.owner, self.registration);
        let _ = crate::kl_host_destroy(self.owner);
    }
}
fn gate() -> std::sync::MutexGuard<'static, ()> {
    crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner())
}
#[test]
fn typed_creation_prepare_query_single_encode_create_and_lost_ack_reconcile() {
    let _g = gate();
    let f = Fixture::new();
    assert!(matches!(
        query(f.owner, f.registration),
        Err(Error::NotFound)
    ));
    let receipt = f.prepare();
    assert_eq!(receipt.phase, Phase::ReadyToCreate);
    assert!(!f.path().exists());
    let replay = query(f.owner, f.registration).unwrap();
    assert_eq!(replay.request, receipt.request);
    assert_ne!(f.verified(receipt.request), 0);
    let done = run(f.owner, receipt.request, f.registration, false).unwrap();
    assert_eq!(done.phase, Phase::Created);
    assert_eq!(f.verified(receipt.request), 0);
    let bytes = fs::read(f.path()).unwrap();
    assert!(matches!(
        run(f.owner, receipt.request, f.registration, false),
        Err(Error::Conflict)
    ));
    assert_eq!(
        run(f.owner, receipt.request, f.registration, true)
            .unwrap()
            .phase,
        Phase::Created
    );
    assert_eq!(fs::read(f.path()).unwrap(), bytes);
    assert_eq!(f.codec.0.load(Ordering::SeqCst), 1);
}
#[test]
fn typed_creation_outer_ack_failure_requires_fresh_full_scope_reconcile() {
    let _g = gate();
    let f = Fixture::new();
    let receipt = f.prepare();
    f.provider.mode.store(5, Ordering::SeqCst);
    assert!(run(f.owner, receipt.request, f.registration, false).is_err());
    assert!(f.path().exists());
    assert_ne!(f.verified(receipt.request), 0);
    f.provider.mode.store(0, Ordering::SeqCst);
    assert_eq!(
        run(f.owner, receipt.request, f.registration, true)
            .unwrap()
            .phase,
        Phase::Created
    );
    assert_eq!(f.verified(receipt.request), 0);
    assert_eq!(f.codec.0.load(Ordering::SeqCst), 1);
}
#[test]
fn typed_creation_no_callback_missing_reconcile_never_creates_implicitly() {
    let _g = gate();
    let f = Fixture::new();
    let receipt = f.prepare();
    f.provider.mode.store(1, Ordering::SeqCst);
    assert!(run(f.owner, receipt.request, f.registration, false).is_err());
    f.provider.mode.store(0, Ordering::SeqCst);
    assert_eq!(
        run(f.owner, receipt.request, f.registration, true)
            .unwrap()
            .phase,
        Phase::ReadyToCreate
    );
    assert!(!f.path().exists());
    assert_eq!(
        run(f.owner, receipt.request, f.registration, false)
            .unwrap()
            .phase,
        Phase::Created
    );
}
#[test]
fn typed_creation_existing_target_or_foreign_candidate_is_never_adopted() {
    let _g = gate();
    let f = Fixture::new();
    let receipt = f.prepare();
    fs::write(f.path(), b"foreign synthetic bytes").unwrap();
    assert!(run(f.owner, receipt.request, f.registration, false).is_err());
    assert!(matches!(
        run(f.owner, receipt.request, f.registration, true),
        Err(Error::Conflict)
    ));
    assert_eq!(fs::read(f.path()).unwrap(), b"foreign synthetic bytes");
    assert_ne!(f.verified(receipt.request), 0);
}
#[test]
fn typed_creation_scope_callback_contract_cancel_lock_shutdown_revoke() {
    let _g = gate();
    for mode in [2, 3, 4] {
        let f = Fixture::new();
        let receipt = f.prepare();
        f.provider.mode.store(mode, Ordering::SeqCst);
        assert!(run(f.owner, receipt.request, f.registration, false).is_err());
        assert_ne!(f.verified(receipt.request), 0);
    }
    for action in 0..3 {
        let f = Fixture::new();
        let receipt = f.prepare();
        let owner = f.owner;
        let request = receipt.request;
        *f.provider.before.lock().unwrap() = Some(Box::new(move || match action {
            0 => {
                let _ = cancel(owner, request);
                0
            }
            1 => crate::kl_host_lock_all(owner),
            _ => crate::kl_host_destroy(owner),
        }));
        assert!(run(f.owner, request, f.registration, false).is_err());
        assert!(!f.path().exists());
    }
}
#[test]
fn typed_creation_rebinds_same_candidate_and_rejects_other_directory_or_name() {
    let _g = gate();
    let mut f = Fixture::new();
    let receipt = f.prepare();
    run(f.owner, receipt.request, f.registration, false).unwrap();
    let original = fs::read(f.path()).unwrap();
    let mut wrong = 99;
    assert_ne!(
        unsafe {
            kl_creation_scope_register(
                f.owner,
                receipt.request,
                b"other.kdbx".as_ptr(),
                10,
                Provider::port(&f.provider),
                &mut wrong,
            )
        },
        0
    );
    assert_eq!(wrong, 0);
    let old = f.registration;
    assert_eq!(
        unsafe {
            kl_creation_scope_register(
                f.owner,
                receipt.request,
                b"new.kdbx".as_ptr(),
                8,
                Provider::port(&f.provider),
                &mut f.registration,
            )
        },
        0
    );
    assert_ne!(old, f.registration);
    assert_eq!(
        query(f.owner, f.registration).unwrap().request,
        receipt.request
    );
    assert_ne!(f.verified(receipt.request), 0);
    assert_eq!(
        run(f.owner, receipt.request, f.registration, true)
            .unwrap()
            .phase,
        Phase::Created
    );
    let other = tempfile::tempdir().unwrap();
    fs::set_permissions(other.path(), fs::Permissions::from_mode(0o700)).unwrap();
    let provider = Arc::new(Provider {
        file: File::open(other.path()).unwrap(),
        mode: AtomicUsize::new(0),
        before: Mutex::new(None),
        after: Mutex::new(None),
        releases: AtomicUsize::new(0),
    });
    assert_eq!(
        unsafe {
            kl_creation_scope_register(
                f.owner,
                receipt.request,
                b"new.kdbx".as_ptr(),
                8,
                Provider::port(&provider),
                &mut f.registration,
            )
        },
        0
    );
    assert!(run(f.owner, receipt.request, f.registration, true).is_err());
    assert_eq!(fs::read(f.path()).unwrap(), original);
    assert!(!other.path().join("new.kdbx").exists());
}
#[test]
fn typed_creation_last_scope_close_cancels_and_wrong_ownership_never_consumes() {
    let _g = gate();
    let f = Fixture::new();
    let receipt = f.prepare();
    let other = hosts().create().unwrap();
    assert!(query(other, f.registration).is_err());
    assert!(cancel(other, receipt.request).is_err());
    assert!(run(f.owner, receipt.request + 1, f.registration, false).is_err());
    assert_eq!(kl_creation_scope_unregister(f.owner, f.registration), 0);
    assert!(run(f.owner, receipt.request, f.registration, false).is_err());
    assert!(!f.path().exists());
    assert_eq!(f.provider.releases.load(Ordering::SeqCst), 1);
    let _ = crate::kl_host_destroy(other);
}

#[test]
fn typed_creation_production_kdbx_defaults_ack_loss_and_new_scope_reconcile() {
    let _g = gate();
    let mut f = Fixture::new();
    // This exercises the production entry point, not the synthetic Codec above.
    let receipt = prepare(
        f.owner,
        f.registration,
        "Synthetic Typed Creation",
        "fixture-only",
    )
    .unwrap();
    assert_eq!(f.codec.0.load(Ordering::SeqCst), 0);
    assert_eq!(receipt.phase, Phase::ReadyToCreate);
    f.provider.mode.store(5, Ordering::SeqCst);
    assert!(run(f.owner, receipt.request, f.registration, false).is_err());
    let created = fs::read(f.path()).unwrap();
    assert_ne!(f.verified(receipt.request), 0);
    f.provider.mode.store(0, Ordering::SeqCst);
    let previous_registration = f.registration;
    assert_eq!(
        unsafe {
            kl_creation_scope_register(
                f.owner,
                receipt.request,
                b"new.kdbx".as_ptr(),
                8,
                Provider::port(&f.provider),
                &mut f.registration,
            )
        },
        0
    );
    assert_ne!(f.registration, previous_registration);
    assert_eq!(
        query(f.owner, f.registration).unwrap().request,
        receipt.request
    );
    assert_ne!(f.verified(receipt.request), 0);
    assert_eq!(
        run(f.owner, receipt.request, f.registration, true)
            .unwrap()
            .phase,
        Phase::Created
    );
    assert_eq!(f.verified(receipt.request), 0);
    assert_eq!(fs::read(f.path()).unwrap(), created);
    assert_eq!(&created[8..12], &[1, 0, 4, 0]);
    let database = keepass::db::Database::open(
        &mut created.as_slice(),
        keepass::DatabaseKey::new().with_password("fixture-only"),
    )
    .unwrap();
    assert_eq!(database.iter_all_entries().count(), 0);
    assert_eq!(database.root().groups().count(), 0);
    assert_eq!(database.root().name, "Synthetic Typed Creation");
    assert_eq!(database.meta.history_max_items, Some(10));
    assert_eq!(database.meta.history_max_size, Some(6 * 1024 * 1024));
    assert!(matches!(
        database.config.kdf_config,
        keepass::config::KdfConfig::Argon2id {
            iterations: 3,
            memory: 67108864,
            parallelism: 2,
            ..
        }
    ));
    assert!(matches!(
        database.config.outer_cipher_config,
        keepass::config::OuterCipherConfig::AES256
    ));
    assert!(matches!(
        database.config.inner_cipher_config,
        keepass::config::InnerCipherConfig::ChaCha20
    ));
    if let Some(directory) = std::env::var_os("KEEPLUNE_TYPED_CREATION_FIXTURE_DIR") {
        use std::io::Write;
        use std::os::unix::fs::OpenOptionsExt;
        let directory = std::path::PathBuf::from(directory);
        assert!(directory.is_dir());
        assert_eq!(
            fs::read(directory.join(".marker")).unwrap(),
            b"KEEPLUNE_SYNTHETIC_TYPED_CREATION_V1\n"
        );
        let mut output = fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(directory.join("Synthetic Typed Creation.kdbx"))
            .unwrap();
        output.write_all(&created).unwrap();
        output.sync_all().unwrap();
    }
}

#[test]
fn shared_creation_flow_keeps_created_candidate_when_opening_is_retried() {
    use crate::api::*;
    use crate::creation_flow as flow;
    fn ready<T>(future: impl std::future::Future<Output = T>) -> T {
        struct Wake;
        impl std::task::Wake for Wake {
            fn wake(self: Arc<Self>) {}
        }
        let waker = std::task::Waker::from(Arc::new(Wake));
        match std::pin::pin!(future)
            .as_mut()
            .poll(&mut std::task::Context::from_waker(&waker))
        {
            std::task::Poll::Ready(value) => value,
            _ => panic!("unexpected pending synthetic callback"),
        }
    }
    let _gate = gate();
    let f = Fixture::new();
    let receipt = f.prepare();
    let id = flow::start(Some(f.owner), Some("old-selection".into())).unwrap();
    flow::seed_fixture(id, receipt);
    for fail_open in [true, false] {
        let result = ready(flow::submit(
            id,
            "Synthetic".into(),
            "fixture-only".into(),
            |_, _| {
                std::future::ready(BridgeCreationScopeReply {
                    scope: None,
                    error: Some("unexpected_prepare".into()),
                })
            },
            |_, _, _, _| {
                std::future::ready(BridgeCreationScopeReply {
                    scope: None,
                    error: Some("unexpected_renew".into()),
                })
            },
            |receipt, _| {
                assert_eq!(f.verified(receipt.request), 0);
                std::future::ready(BridgeCreatedLocationReply {
                    location: if fail_open {
                        None
                    } else {
                        Some(BridgeCreatedLocation {
                            selection: "new-selection".into(),
                            name: "Synthetic".into(),
                        })
                    },
                    error: if fail_open {
                        Some("open_failed".into())
                    } else {
                        None
                    },
                })
            },
            |_| std::future::ready(true),
            || std::future::ready(true),
        ))
        .unwrap();
        if fail_open {
            assert_eq!(result.outcome, BridgeCreationOutcome::OpenCreated)
        } else {
            assert_eq!(result.outcome, BridgeCreationOutcome::Opened)
        }
        assert_eq!(f.codec.0.load(Ordering::SeqCst), 1);
        assert_eq!(
            fs::read(f.path()).unwrap(),
            b"synthetic encrypted creation candidate"
        );
    }
    ready(flow::close(id, |_| std::future::ready(true))).unwrap();
}
