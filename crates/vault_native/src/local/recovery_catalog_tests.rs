//! Real encrypted recovery envelope pages, with no authentication or settlement.
use super::*;
type ReadAction = unsafe extern "C" fn(*mut c_void, KlLocalScope) -> u32;
use std::{
    fs::{self, File},
    os::{fd::AsRawFd, unix::fs::PermissionsExt},
};
type Hook = Box<dyn FnOnce() -> u32 + Send>;
struct Provider {
    file: File,
    mode: AtomicUsize,
    after: Mutex<Option<Hook>>,
    releases: AtomicUsize,
}
impl Provider {
    fn scope(&self) -> KlLocalScope {
        KlLocalScope {
            descriptor: self.file.as_raw_fd(),
            reserved: 0,
            callbacks: KlLocalCallbacks {
                context: std::ptr::null_mut(),
                check: Some(allow),
                publish: Some(namespace),
                io_denied: None,
            },
        }
    }
    fn port(p: &Arc<Self>) -> KlRecoveryReadScopePort {
        KlRecoveryReadScopePort {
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
    let p_ref = unsafe { &*p.cast::<Provider>() };
    p_ref.releases.fetch_add(1, Ordering::SeqCst);
    let _ = kl_recovery_catalog_scope_unregister(u64::MAX, 0);
    unsafe { Arc::decrement_strong_count(p.cast::<Provider>()) }
}
unsafe extern "C" fn allow(_: *mut c_void) -> u32 {
    0
}
unsafe extern "C" fn namespace(_: *mut c_void, a: Action, c: *mut c_void) -> u32 {
    unsafe { a(c) }
}
unsafe extern "C" fn scopes(p: *mut c_void, a: ReadAction, c: *mut c_void) -> u32 {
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
    provider: Arc<Provider>,
    registration: u64,
    writer: u64,
}
impl Fixture {
    fn new(unlocked: bool) -> Self {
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
        let provider = Arc::new(Provider {
            file: File::open(root.path().join("recovery")).unwrap(),
            mode: AtomicUsize::new(0),
            after: Mutex::new(None),
            releases: AtomicUsize::new(0),
        });
        let vault = File::open(root.path().join("vault")).unwrap();
        let vault_scope = KlLocalScope {
            descriptor: vault.as_raw_fd(),
            reserved: 0,
            callbacks: KlLocalCallbacks {
                context: std::ptr::null_mut(),
                check: Some(allow),
                publish: Some(namespace),
                io_denied: None,
            },
        };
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
                    [37; 32].as_ptr(),
                    &mut writer,
                    &mut authority,
                )
            },
            0
        );
        let c = context(owner, writer).unwrap();
        unsafe {
            mutate_command(
                &c,
                provider.scope(),
                vault_domain::VaultMutation::EditMetadata {
                    edit: vault_domain::VaultMetadataEdit {
                        name: Some("Synthetic catalog draft"),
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
        drop(c);
        if !unlocked {
            host.close_token(token).unwrap();
        }
        fs::write(
            root.path()
                .join("recovery")
                .join(format!("recovery-{}.klr", "26".repeat(32))),
            b"synthetic malformed envelope",
        )
        .unwrap();
        let mut f = Self {
            root,
            owner,
            host,
            provider,
            registration: 0,
            writer,
        };
        assert_eq!(f.register(), 0);
        f
    }
    fn candidates() -> [KlRecoveryCatalogCandidate; 3] {
        [
            KlRecoveryCatalogCandidate {
                source_id: [37; 32],
                name: b"Valid synthetic.kdbx".as_ptr(),
                name_len: 20,
            },
            KlRecoveryCatalogCandidate {
                source_id: [38; 32],
                name: b"Damaged synthetic.kdbx".as_ptr(),
                name_len: 22,
            },
            KlRecoveryCatalogCandidate {
                source_id: [39; 32],
                name: b"Missing synthetic.kdbx".as_ptr(),
                name_len: 22,
            },
        ]
    }
    fn register(&mut self) -> u32 {
        let candidates = Self::candidates();
        unsafe {
            kl_recovery_catalog_scope_register(
                self.owner,
                candidates.as_ptr(),
                3,
                10,
                13,
                Provider::port(&self.provider),
                &mut self.registration,
            )
        }
    }
    fn query(&self) -> Result<Page, Error> {
        crate::api::query_recovery_catalog(self.owner, self.registration)
    }
    fn snapshot(&self) -> BTreeMap<String, Vec<u8>> {
        fs::read_dir(self.root.path().join("recovery"))
            .unwrap()
            .map(|e| {
                let p = e.unwrap().path();
                (
                    p.file_name().unwrap().to_str().unwrap().to_owned(),
                    fs::read(p).unwrap(),
                )
            })
            .collect()
    }
}
impl Drop for Fixture {
    fn drop(&mut self) {
        let _ = kl_recovery_catalog_scope_unregister(self.owner, self.registration);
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
fn recovery_catalog_real_envelopes_unlocked_or_no_session_missing_skip_and_damage_visible() {
    let _g = gate();
    for unlocked in [false, true] {
        let f = Fixture::new(unlocked);
        let before = f.snapshot();
        let page = f.query().unwrap();
        assert_eq!(page.host, f.owner);
        assert_eq!(page.registration, f.registration);
        assert_eq!(page.offset, 10);
        assert_eq!(page.next_offset, Some(13));
        assert_eq!(page.items.len(), 2);
        assert_eq!(page.items[0].source_id, [37; 32]);
        assert!(!page.items[0].unavailable);
        assert_eq!(page.items[1].source_id, [38; 32]);
        assert!(page.items[1].unavailable);
        assert_eq!(f.snapshot(), before);
    }
}
#[test]
fn recovery_catalog_rejects_malformed_locator_pages_and_copies_borrowed_names() {
    let _g = gate();
    let f = Fixture::new(false);
    let port = || Provider::port(&f.provider);
    let mut out = 9;
    for kind in [
        "duplicate",
        "zero",
        "path",
        "long",
        "next",
        "count",
        "offset",
    ] {
        let mut c = Fixture::candidates();
        let mut next = 13;
        let mut count = 3;
        let mut offset = 10;
        match kind {
            "duplicate" => c[1].source_id = c[0].source_id,
            "zero" => c[0].source_id = [0; 32],
            "path" => {
                c[0].name = b"../bad".as_ptr();
                c[0].name_len = 6;
            }
            "long" => c[0].name_len = 256,
            "next" => next = 14,
            "count" => count = 21,
            _ => offset = 8193,
        };
        assert_ne!(
            unsafe {
                kl_recovery_catalog_scope_register(
                    f.owner,
                    c.as_ptr(),
                    count,
                    offset,
                    next,
                    port(),
                    &mut out,
                )
            },
            0
        );
        assert_eq!(out, 0);
    }
    let mut name = b"Owned synthetic.kdbx".to_vec();
    let candidate = KlRecoveryCatalogCandidate {
        source_id: [37; 32],
        name: name.as_ptr(),
        name_len: name.len(),
    };
    assert_eq!(
        unsafe {
            kl_recovery_catalog_scope_register(
                f.owner,
                &candidate,
                1,
                0,
                u64::MAX,
                port(),
                &mut out,
            )
        },
        0
    );
    name.fill(b'X');
    let page = crate::api::query_recovery_catalog(f.owner, out).unwrap();
    assert_eq!(page.items[0].name, "Owned synthetic.kdbx");
    assert_eq!(page.next_offset, None);
    assert_eq!(kl_recovery_catalog_scope_unregister(f.owner, out), 0);
}
#[test]
fn recovery_catalog_callbacks_exact_once_same_thread_and_outer_failures() {
    let _g = gate();
    for mode in [1, 2, 3, 4, 5] {
        let f = Fixture::new(false);
        let before = f.snapshot();
        f.provider.mode.store(mode, Ordering::SeqCst);
        assert!(f.query().is_err());
        assert_eq!(f.snapshot(), before);
    }
}
#[test]
fn recovery_catalog_wrong_owner_unregister_replacement_and_provider_release_are_exact() {
    let _g = gate();
    let mut f = Fixture::new(false);
    assert!(crate::api::query_recovery_catalog(f.owner + 1, f.registration).is_err());
    assert_ne!(
        kl_recovery_catalog_scope_unregister(f.owner + 1, f.registration),
        0
    );
    let old = f.registration;
    let released = f.provider.releases.load(Ordering::SeqCst);
    assert_eq!(f.register(), 0);
    assert!(crate::api::query_recovery_catalog(f.owner, old).is_err());
    assert!(f.provider.releases.load(Ordering::SeqCst) > released);
    assert_eq!(
        kl_recovery_catalog_scope_unregister(f.owner, f.registration),
        0
    );
    assert!(f.query().is_err());
}
#[test]
fn recovery_catalog_late_lock_host_destroy_source_change_and_unregister_reject_results() {
    let _g = gate();
    for kind in ["lock", "destroy", "source", "unregister"] {
        let f = Fixture::new(false);
        let owner = f.owner;
        let registration = f.registration;
        let host = f.host.clone();
        *f.provider.after.lock().unwrap() = Some(Box::new(move || match kind {
            "lock" => crate::kl_host_lock_all(owner),
            "destroy" => crate::kl_host_destroy(owner),
            "unregister" => kl_recovery_catalog_scope_unregister(owner, registration),
            _ => match host.source_create() {
                Ok(_) => 0,
                Err(e) => Status::from(e) as u32,
            },
        }));
        assert!(f.query().is_err());
    }
}

struct Interrupted(AtomicUsize);
unsafe extern "C" fn interrupt(raw: *mut c_void, a: Action, c: *mut c_void) -> u32 {
    let p = unsafe { &*raw.cast::<Interrupted>() };
    if p.0.fetch_add(1, Ordering::SeqCst) == 2 {
        return 13;
    }
    unsafe { a(c) }
}
#[test]
fn recovery_catalog_does_not_settle_a_real_interrupted_recovery_transaction() {
    let _g = gate();
    let f = Fixture::new(false);
    let name = format!("recovery-{}.klr", "25".repeat(32));
    let bytes = fs::read(f.root.path().join("recovery").join(&name)).unwrap();
    let fault = Interrupted(AtomicUsize::new(0));
    let borrowed = KlLocalScope {
        descriptor: f.provider.file.as_raw_fd(),
        reserved: 0,
        callbacks: KlLocalCallbacks {
            context: std::ptr::from_ref(&fault).cast_mut().cast(),
            check: Some(allow),
            publish: Some(interrupt),
            io_denied: None,
        },
    };
    let (fd, fence) = unsafe { scope(borrowed) }.unwrap();
    let state = AuthorizedFileState::new(fd, &name, &fence).unwrap();
    let provider = state.bind(fd, &fence).unwrap();
    let observed = provider.read_snapshot(&name).unwrap();
    assert!(
        provider
            .commit(&name, &bytes, Some(observed.version))
            .is_err()
    );
    assert_eq!(fault.0.load(Ordering::SeqCst), 3);
    drop(provider);
    let before = f.snapshot();
    let page = f.query().unwrap();
    assert!(page.items[0].unavailable);
    assert_eq!(f.snapshot(), before);
}
#[test]
fn recovery_catalog_same_source_read_epoch_change_revokes_page() {
    let _g = gate();
    let mut f = Fixture::new(false);
    let source = f.host.source_create().unwrap();
    f.host
        .source_read_publish(
            f.host.source_read_begin(source).unwrap(),
            b"synthetic selected source",
        )
        .unwrap();
    assert_eq!(f.register(), 0);
    let host = f.host.clone();
    *f.provider.after.lock().unwrap() = Some(Box::new(move || {
        let ticket = match host.source_read_begin(source) {
            Ok(t) => t,
            Err(e) => return Status::from(e) as u32,
        };
        match host.source_read_publish(ticket, b"synthetic external replacement") {
            Ok(_) => 0,
            Err(e) => Status::from(e) as u32,
        }
    }));
    assert!(f.query().is_err());
}

fn register_page(
    f: &Fixture,
    candidates: &[KlRecoveryCatalogCandidate],
    offset: u64,
    next: u64,
) -> u64 {
    let mut registration = 0;
    assert_eq!(
        unsafe {
            kl_recovery_catalog_scope_register(
                f.owner,
                candidates.as_ptr(),
                candidates.len(),
                offset,
                next,
                Provider::port(&f.provider),
                &mut registration,
            )
        },
        0
    );
    registration
}
fn pending_only(f: &Fixture) {
    let directory = f.root.path().join("recovery");
    let active = directory.join(format!("recovery-{}.klr", "25".repeat(32)));
    let bytes = fs::read(&active).unwrap();
    fs::write(directory.join(".keeplune-transaction.new"), bytes).unwrap();
    fs::remove_file(active).unwrap();
    let lock = directory.join(".keeplune-transaction.lock");
    if lock.exists() {
        fs::remove_file(lock).unwrap();
    }
}
#[test]
fn recovery_catalog_pending_only_without_active_or_metadata_is_visible_and_pure_read() {
    let _g = gate();
    let f = Fixture::new(false);
    pending_only(&f);
    let reg = register_page(&f, &[], 0, u64::MAX);
    let before = f.snapshot();
    let page = crate::api::query_recovery_catalog(f.owner, reg).unwrap();
    assert_eq!(page.items.len(), 1);
    assert_eq!(page.items[0].source_id, [37; 32]);
    assert_eq!(page.items[0].name, "未命名密码库");
    assert!(page.items[0].unavailable);
    assert_eq!(page.next_offset, None);
    assert_eq!(f.snapshot(), before);
    assert!(
        !f.root
            .path()
            .join("recovery/.keeplune-transaction.lock")
            .exists()
    );
    let mut ids = [9u8; 640];
    let mut count = 9;
    assert_eq!(
        unsafe {
            kl_recovery_catalog_selection_ids(f.owner, reg, ids.as_mut_ptr(), 20, &mut count)
        },
        0
    );
    assert_eq!(count, 1);
    assert_eq!(&ids[..32], &[37; 32]);
    assert!(ids[32..].iter().all(|b| *b == 0));
    assert_eq!(kl_recovery_catalog_scope_unregister(f.owner, reg), 0);
}
#[test]
fn recovery_catalog_pending_full_page_consumes19_and_later_page_suppresses_duplicate() {
    let _g = gate();
    let f = Fixture::new(false);
    pending_only(&f);
    let name = b"Synthetic locator.kdbx";
    let candidates: Vec<_> = (50u8..70)
        .map(|n| KlRecoveryCatalogCandidate {
            source_id: [n; 32],
            name: name.as_ptr(),
            name_len: name.len(),
        })
        .collect();
    let reg = register_page(&f, &candidates, 0, u64::MAX);
    let page = crate::api::query_recovery_catalog(f.owner, reg).unwrap();
    assert_eq!(page.items.len(), 1);
    assert_eq!(page.next_offset, Some(19));
    assert!(page.items[0].unavailable);
    let later = [
        KlRecoveryCatalogCandidate {
            source_id: [37; 32],
            name: name.as_ptr(),
            name_len: name.len(),
        },
        KlRecoveryCatalogCandidate {
            source_id: [69; 32],
            name: name.as_ptr(),
            name_len: name.len(),
        },
    ];
    let reg2 = register_page(&f, &later, 19, u64::MAX);
    let page = crate::api::query_recovery_catalog(f.owner, reg2).unwrap();
    assert!(page.items.is_empty());
    assert_eq!(page.offset, 19);
    assert_eq!(page.next_offset, None);
    assert_eq!(kl_recovery_catalog_scope_unregister(f.owner, reg2), 0);
}
#[test]
fn recovery_catalog_unknown_pending_errors_not_hidden_and_selection_ids_fail_closed() {
    let _g = gate();
    let f = Fixture::new(false);
    pending_only(&f);
    let reg = register_page(&f, &[], 0, u64::MAX);
    let mut ids = [9u8; 640];
    let mut count = 9;
    assert_ne!(
        unsafe {
            kl_recovery_catalog_selection_ids(f.owner, reg, ids.as_mut_ptr(), 20, &mut count)
        },
        0
    );
    assert_eq!(count, 0);
    assert!(ids.iter().all(|b| *b == 0));
    crate::api::query_recovery_catalog(f.owner, reg).unwrap();
    assert_ne!(
        unsafe {
            kl_recovery_catalog_selection_ids(f.owner + 1, reg, ids.as_mut_ptr(), 20, &mut count)
        },
        0
    );
    assert_eq!(count, 0);
    fs::write(
        f.root.path().join("recovery/.keeplune-transaction.new"),
        b"damaged pending envelope",
    )
    .unwrap();
    let before = f.snapshot();
    assert!(matches!(
        crate::api::query_recovery_catalog(f.owner, reg),
        Err(Error::RecoveryRequired)
    ));
    assert_eq!(f.snapshot(), before);
    ids.fill(9);
    count = 9;
    assert_ne!(
        unsafe {
            kl_recovery_catalog_selection_ids(f.owner, reg, ids.as_mut_ptr(), 20, &mut count)
        },
        0
    );
    assert_eq!(count, 0);
    assert!(ids.iter().all(|b| *b == 0));
    assert_eq!(kl_recovery_catalog_scope_unregister(f.owner, reg), 0);
}
#[test]
fn recovery_catalog_clean_reads_do_not_create_missing_lock_file() {
    let _g = gate();
    let f = Fixture::new(false);
    let lock = f.root.path().join("recovery/.keeplune-transaction.lock");
    if lock.exists() {
        fs::remove_file(&lock).unwrap();
    }
    let before = f.snapshot();
    assert_eq!(f.query().unwrap().items.len(), 2);
    assert!(!lock.exists());
    assert_eq!(f.snapshot(), before);
}

#[test]
fn recovery_catalog_intent_only_known_active_stays_selectable_without_cleanup() {
    let _g = gate();
    let f = Fixture::new(false);
    let name = format!("recovery-{}.klr", "25".repeat(32));
    let bytes = fs::read(f.root.path().join("recovery").join(&name)).unwrap();
    let fault = Interrupted(AtomicUsize::new(0));
    let borrowed = KlLocalScope {
        descriptor: f.provider.file.as_raw_fd(),
        reserved: 0,
        callbacks: KlLocalCallbacks {
            context: std::ptr::from_ref(&fault).cast_mut().cast(),
            check: Some(allow),
            publish: Some(interrupt),
            io_denied: None,
        },
    };
    let (fd, fence) = unsafe { scope(borrowed) }.unwrap();
    let state = AuthorizedFileState::new(fd, &name, &fence).unwrap();
    let provider = state.bind(fd, &fence).unwrap();
    let observed = provider.read_snapshot(&name).unwrap();
    assert!(
        provider
            .commit(&name, &bytes, Some(observed.version))
            .is_err()
    );
    drop(provider);
    fs::remove_file(f.root.path().join("recovery/.keeplune-transaction.new")).unwrap();
    let candidates = Fixture::candidates();
    let reg = register_page(&f, &candidates, 0, u64::MAX);
    let before = f.snapshot();
    let page = crate::api::query_recovery_catalog(f.owner, reg).unwrap();
    assert_eq!(page.items[0].source_id, [37; 32]);
    assert!(page.items[0].unavailable);
    assert_eq!(f.snapshot(), before);
    assert_eq!(kl_recovery_catalog_scope_unregister(f.owner, reg), 0);
}

fn make_catalog_intent_only(f: &Fixture) {
    let name = format!("recovery-{}.klr", "25".repeat(32));
    let bytes = fs::read(f.root.path().join("recovery").join(&name)).unwrap();
    let fault = Interrupted(AtomicUsize::new(0));
    let borrowed = KlLocalScope {
        descriptor: f.provider.file.as_raw_fd(),
        reserved: 0,
        callbacks: KlLocalCallbacks {
            context: std::ptr::from_ref(&fault).cast_mut().cast(),
            check: Some(allow),
            publish: Some(interrupt),
            io_denied: None,
        },
    };
    let (fd, fence) = unsafe { scope(borrowed) }.unwrap();
    let state = AuthorizedFileState::new(fd, &name, &fence).unwrap();
    let provider = state.bind(fd, &fence).unwrap();
    let observed = provider.read_snapshot(&name).unwrap();
    assert!(
        provider
            .commit(&name, &bytes, Some(observed.version))
            .is_err()
    );
    assert_eq!(fault.0.load(Ordering::SeqCst), 3);
    drop(provider);
    fs::remove_file(f.root.path().join("recovery/.keeplune-transaction.new")).unwrap();
}
fn create_catalog_record(f: &Fixture, id: u8) {
    let bytes = fs::read(f.root.path().join("vault/input.kdbx")).unwrap();
    let token = f
        .host
        .unlock_with_credentials(
            &vault_kdbx::EditableKdbxCodec,
            &bytes,
            UnlockCredentials {
                password: Some("fixture-only"),
                keyfile: None,
            },
        )
        .unwrap();
    let vault = File::open(f.root.path().join("vault")).unwrap();
    let vault_scope = KlLocalScope {
        descriptor: vault.as_raw_fd(),
        reserved: 0,
        callbacks: KlLocalCallbacks {
            context: std::ptr::null_mut(),
            check: Some(allow),
            publish: Some(namespace),
            io_denied: None,
        },
    };
    let mut writer = 0;
    let mut authority = 0;
    assert_eq!(
        unsafe {
            kl_local_bind(
                f.owner,
                KlSessionToken {
                    handle: token.handle,
                    epoch: token.epoch,
                },
                vault_scope,
                f.provider.scope(),
                b"input.kdbx".as_ptr(),
                10,
                [id; 32].as_ptr(),
                &mut writer,
                &mut authority,
            )
        },
        0
    );
    let c = context(f.owner, writer).unwrap();
    unsafe {
        mutate_command(
            &c,
            f.provider.scope(),
            vault_domain::VaultMutation::EditMetadata {
                edit: vault_domain::VaultMetadataEdit {
                    name: Some("Additional synthetic catalog draft"),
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
    drop(c);
    f.host.close_token(token).unwrap();
    assert_eq!(kl_local_close(f.owner, writer), 0);
}
#[test]
fn recovery_catalog_intent_only_outside_first20_locators_is_discovered_without_writes() {
    let _g = gate();
    for active in [true, false] {
        let f = Fixture::new(false);
        for id in 90u8..110 {
            create_catalog_record(&f, id);
        }
        make_catalog_intent_only(&f);
        if !active {
            fs::remove_file(
                f.root
                    .path()
                    .join("recovery")
                    .join(format!("recovery-{}.klr", "25".repeat(32))),
            )
            .unwrap();
        }
        let name = b"Other synthetic.kdbx";
        let others: Vec<_> = (90u8..110)
            .map(|id| KlRecoveryCatalogCandidate {
                source_id: [id; 32],
                name: name.as_ptr(),
                name_len: name.len(),
            })
            .collect();
        let reg = register_page(&f, &others, 0, u64::MAX);
        let before = f.snapshot();
        let page = crate::api::query_recovery_catalog(f.owner, reg).unwrap();
        assert_eq!(page.items.len(), 20);
        assert_eq!(page.items[0].source_id, [37; 32]);
        assert!(page.items[0].unavailable);
        assert!(page.items[1..].iter().all(|item| !item.unavailable));
        assert_eq!(page.next_offset, Some(19));
        assert_eq!(f.snapshot(), before);
        let later = [
            KlRecoveryCatalogCandidate {
                source_id: [37; 32],
                name: name.as_ptr(),
                name_len: name.len(),
            },
            others[19],
        ];
        let reg2 = register_page(&f, &later, 19, u64::MAX);
        let page = crate::api::query_recovery_catalog(f.owner, reg2).unwrap();
        assert_eq!(page.items.len(), 1);
        assert_eq!(page.items[0].source_id, [109; 32]);
        assert!(!page.items[0].unavailable);
        assert_eq!(page.next_offset, None);
        assert_eq!(f.snapshot(), before);
        assert_eq!(kl_recovery_catalog_scope_unregister(f.owner, reg2), 0);
    }
}
#[test]
fn recovery_catalog_pending_directory_enumeration_has_finite_entry_budget() {
    let _g = gate();
    let f = Fixture::new(false);
    make_catalog_intent_only(&f);
    for i in 0..8193 {
        fs::write(
            f.root
                .path()
                .join("recovery")
                .join(format!("ignored-synthetic-{i:04}")),
            b"",
        )
        .unwrap();
    }
    let reg = register_page(&f, &[], 0, u64::MAX);
    assert!(matches!(
        crate::api::query_recovery_catalog(f.owner, reg),
        Err(Error::ResourceLimit)
    ));
    assert!(
        f.root
            .path()
            .join("recovery/.keeplune-transaction.intent")
            .exists()
    );
    assert_eq!(kl_recovery_catalog_scope_unregister(f.owner, reg), 0);
}

#[test]
fn recovery_catalog_intent_without_active_or_valid_backup_reports_recovery_required() {
    let _g = gate();
    let f = Fixture::new(false);
    make_catalog_intent_only(&f);
    let directory = f.root.path().join("recovery");
    fs::remove_file(directory.join(format!("recovery-{}.klr", "25".repeat(32)))).unwrap();
    for entry in fs::read_dir(&directory).unwrap() {
        let path = entry.unwrap().path();
        if path
            .file_name()
            .unwrap()
            .to_str()
            .unwrap()
            .starts_with(".keeplune-backup-")
        {
            fs::remove_file(path).unwrap();
        }
    }
    let candidates = Fixture::candidates();
    let reg = register_page(&f, &candidates, 0, u64::MAX);
    let before = f.snapshot();
    assert!(matches!(
        crate::api::query_recovery_catalog(f.owner, reg),
        Err(Error::RecoveryRequired)
    ));
    assert_eq!(f.snapshot(), before);
    assert_eq!(kl_recovery_catalog_scope_unregister(f.owner, reg), 0);
}
