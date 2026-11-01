//! Real KDBX recovery authentication, private mutation capability only.
use super::super::recovery_mutation::MutationAction;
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
unsafe extern "C" fn check_ok(_: *mut c_void) -> u32 {
    0
}
unsafe extern "C" fn publish_ok(_: *mut c_void, a: Action, c: *mut c_void) -> u32 {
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
    if mode == 6
        && let Some(hook) = p.after.lock().unwrap().take()
    {
        let code = hook();
        if code != 0 {
            return code;
        }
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
    token: SessionToken,
    writer: u64,
    provider: Arc<Provider>,
    registration: u64,
    fingerprint: [u8; 32],
    id: [u8; 32],
}
impl Fixture {
    fn new(detached: bool, live: bool) -> Self {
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
        if !live {
            host.close_token(token).unwrap();
        }
        if !live {
            let _ = kl_local_close(owner, writer);
        }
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
            token,
            writer,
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
            kl_recovery_discard_scope_register(
                self.owner,
                self.source,
                self.id.as_ptr(),
                Provider::port(&self.provider),
                &mut self.registration,
            )
        }
    }
    fn prepare(&self) -> Result<Ticket, Error> {
        crate::api::prepare_recovery_discard(self.owner, self.source, self.registration)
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
        let _ = kl_recovery_discard_scope_unregister(self.owner, self.registration);
        let _ = crate::kl_host_destroy(self.owner);
    }
}
fn gate() -> std::sync::MutexGuard<'static, ()> {
    crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner())
}
#[test]
fn recovery_discard_prepare_cancel_preserves_session_and_exact_record() {
    let _g = gate();
    let f = Fixture::new(false, true);
    let before = fs::read(f.path()).unwrap();
    let old = f.host.host_snapshot().unwrap();
    let ticket = f.prepare().unwrap();
    assert_eq!(
        copy_confirmation(f.owner, f.source, ticket.ticket).unwrap(),
        (f.id, f.fingerprint)
    );
    crate::api::cancel_recovery_discard(f.owner, ticket.ticket).unwrap();
    assert_eq!(f.host.host_snapshot().unwrap().cursor, old.cursor);
    assert_eq!(fs::read(f.path()).unwrap(), before);
    assert!(f.host.session_revision(f.token).is_ok());
    let r = execute(f.owner, ticket.ticket, f.registration);
    assert!(!r.revoked);
    assert!(r.error.is_some());
}
#[test]
fn recovery_discard_confirmed_exact_record_revokes_and_archives_without_original_io() {
    let _g = gate();
    for detached in [false, true] {
        let f = Fixture::new(detached, !detached);
        let ticket = f.prepare().unwrap();
        fs::remove_file(f.root.path().join("vault/input.kdbx")).unwrap();
        let r = execute(f.owner, ticket.ticket, f.registration);
        assert!(r.revoked);
        assert_eq!(r.error, None);
        assert!(!f.path().exists());
        assert!(f.host.host_snapshot().unwrap().sources.is_empty());
        assert!(f.host.host_snapshot().unwrap().sessions.is_empty());
        let mut revoked = 0;
        assert_eq!(
            unsafe {
                kl_recovery_discard_execution_revoked(
                    f.owner,
                    ticket.ticket,
                    f.registration,
                    &mut revoked,
                )
            },
            0
        );
        assert_eq!(revoked, 1);
        let duplicate = execute(f.owner, ticket.ticket, f.registration);
        assert!(!duplicate.revoked);
        assert!(duplicate.error.is_some());
    }
}
#[test]
fn recovery_discard_modified_revision_cannot_consume_confirmation() {
    let _g = gate();
    let f = Fixture::new(false, true);
    let ticket = f.prepare().unwrap();
    let original = fs::read(f.path()).unwrap();
    let context = context(f.owner, f.writer).unwrap();
    unsafe {
        mutate_command(
            &context,
            f.provider.scope(),
            vault_domain::VaultMutation::EditMetadata {
                edit: vault_domain::VaultMetadataEdit {
                    name: Some("Synthetic newer revision"),
                    history_max_items: None,
                    history_max_size: None,
                    recycle_bin_enabled: None,
                    confirm_history_pruning: false,
                },
                revision: 1,
            },
        )
    }
    .unwrap();
    let changed = fs::read(f.path()).unwrap();
    assert_ne!(changed, original);
    let r = execute(f.owner, ticket.ticket, f.registration);
    assert!(!r.revoked);
    assert_eq!(r.error, Some(Error::StaleEpoch));
    assert_eq!(fs::read(f.path()).unwrap(), changed);
}
#[test]
fn recovery_discard_changed_fingerprint_preserves_replacement_after_revoke() {
    let _g = gate();
    let f = Fixture::new(false, true);
    let ticket = f.prepare().unwrap();
    let replacement = b"new synthetic encrypted envelope";
    fs::write(f.path(), replacement).unwrap();
    let r = execute(f.owner, ticket.ticket, f.registration);
    assert!(r.revoked);
    assert!(r.error.is_some());
    assert_eq!(fs::read(f.path()).unwrap(), replacement);
}
#[test]
fn recovery_discard_scope_callback_contract_and_late_revocation() {
    let _g = gate();
    for mode in [1, 2, 3, 4, 5] {
        let f = Fixture::new(true, false);
        f.provider.mode.store(mode, Ordering::SeqCst);
        let before = fs::read(f.path()).unwrap();
        assert!(f.prepare().is_err());
        assert_eq!(fs::read(f.path()).unwrap(), before);
    }
    for shutdown in [false, true] {
        let f = Fixture::new(true, false);
        let ticket = f.prepare().unwrap();
        let owner = f.owner;
        *f.provider.after.lock().unwrap() = Some(Box::new(move || {
            if shutdown {
                crate::kl_host_destroy(owner)
            } else {
                crate::kl_host_lock_all(owner)
            }
        }));
        let r = execute(f.owner, ticket.ticket, f.registration);
        assert!(r.revoked);
        assert!(r.error.is_some());
        let mut out = 255;
        assert_ne!(
            unsafe {
                kl_recovery_discard_execution_revoked(
                    f.owner,
                    ticket.ticket,
                    f.registration,
                    &mut out,
                )
            },
            0
        );
        assert_eq!(out, 0);
    }
}
#[test]
fn recovery_discard_wrong_owner_source_registration_and_unregistered_ticket() {
    let _g = gate();
    let f = Fixture::new(false, false);
    let ticket = f.prepare().unwrap();
    let other = hosts().create().unwrap();
    assert!(prepare(f.owner, f.source + 1, f.registration).is_err());
    assert!(copy_confirmation(other, f.source, ticket.ticket).is_err());
    assert!(copy_confirmation(f.owner, 0, ticket.ticket).is_err());
    let r = execute(other, ticket.ticket, f.registration);
    assert!(!r.revoked);
    assert!(r.error.is_some());
    let r = execute(f.owner, ticket.ticket, f.registration + 1);
    assert!(!r.revoked);
    assert!(r.error.is_some());
    assert_eq!(
        kl_recovery_discard_scope_unregister(f.owner, f.registration),
        0
    );
    assert!(copy_confirmation(f.owner, f.source, ticket.ticket).is_err());
    let _ = crate::kl_host_destroy(other);
}
#[test]
fn recovery_discard_missing_record_and_lock_before_confirmation_are_stable() {
    let _g = gate();
    let f = Fixture::new(true, false);
    fs::remove_file(f.path()).unwrap();
    assert!(matches!(f.prepare(), Err(Error::NotFound)));
    let f = Fixture::new(true, false);
    let ticket = f.prepare().unwrap();
    assert_eq!(crate::kl_host_lock_all(f.owner), 0);
    let r = execute(f.owner, ticket.ticket, f.registration);
    assert!(!r.revoked);
    assert!(r.error.is_some());
    assert!(f.path().exists());
}
#[test]
fn recovery_discard_concurrent_execute_and_cancel_are_single_consumer() {
    let _g = gate();
    for _ in 0..8 {
        let f = Fixture::new(true, false);
        let ticket = f.prepare().unwrap().ticket;
        let (execution, cancellation) = std::thread::scope(|s| {
            let run = s.spawn(|| execute(f.owner, ticket, f.registration));
            let cancel = s.spawn(|| cancel(f.owner, ticket));
            (run.join().unwrap(), cancel.join().unwrap())
        });
        if cancellation.is_ok() {
            assert!(!execution.revoked);
            assert!(f.path().exists())
        } else {
            assert!(execution.revoked);
            assert_eq!(execution.error, None);
            assert!(!f.path().exists())
        }
    }
}
#[test]
fn recovery_discard_second_lock_before_namespace_preserves_exact_draft() {
    let _g = gate();
    let f = Fixture::new(true, false);
    let ticket = f.prepare().unwrap();
    let before = fs::read(f.path()).unwrap();
    let owner = f.owner;
    f.provider.mode.store(6, Ordering::SeqCst);
    *f.provider.after.lock().unwrap() = Some(Box::new(move || crate::kl_host_lock_all(owner)));
    let r = execute(f.owner, ticket.ticket, f.registration);
    assert!(r.revoked);
    assert!(r.error.is_some());
    assert_eq!(fs::read(f.path()).unwrap(), before);
}
#[test]
fn recovery_discard_opaque_ticket_registers_copy_without_exporting_fingerprint() {
    let _g = gate();
    let f = Fixture::new(true, false);
    let ticket = f.prepare().unwrap();
    let port = Provider::port(&f.provider);
    let copy_port = super::super::recovery_copy_auth::KlRecoveryCopyScopePort {
        abi_version: port.abi_version,
        reserved: port.reserved,
        context: port.context,
        retain: port.retain,
        release: port.release,
        with_scope: port.with_scope,
    };
    let mut registration = 0;
    assert_eq!(
        unsafe {
            super::super::recovery_copy_auth::kl_recovery_copy_scope_register_discard(
                f.owner,
                f.source,
                ticket.ticket,
                copy_port,
                &mut registration,
            )
        },
        0
    );
    assert_ne!(registration, 0);
    let receipt =
        crate::api::prepare_recovery_copy(f.owner, f.source, registration, "fixture-only".into())
            .unwrap();
    assert!(crate::api::cancel_recovery_copy(f.owner, receipt.request).is_ok());
    assert_eq!(
        super::super::recovery_copy_auth::kl_recovery_copy_scope_unregister(f.owner, registration),
        0
    );
    assert!(f.path().exists());
    let mut wrong = 99;
    assert_ne!(
        unsafe {
            super::super::recovery_copy_auth::kl_recovery_copy_scope_register_discard(
                f.owner,
                f.source,
                ticket.ticket + 1,
                copy_port,
                &mut wrong,
            )
        },
        0
    );
    assert_eq!(wrong, 0);
}
