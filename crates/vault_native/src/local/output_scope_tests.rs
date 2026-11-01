//! Real readonly KDBX attachment export, owned output lease lifecycle only.
use super::*;
use std::{
    fs::File,
    os::{fd::AsRawFd, unix::fs::PermissionsExt},
};
type Hook = Box<dyn FnOnce() -> u32 + Send>;
struct Provider {
    file: File,
    mode: AtomicUsize,
    live: AtomicBool,
    after: Mutex<Option<Hook>>,
    releases: AtomicUsize,
    hook: AtomicUsize,
}
impl Provider {
    fn scope(&self) -> KlLocalScope {
        KlLocalScope {
            descriptor: self.file.as_raw_fd(),
            reserved: 0,
            callbacks: KlLocalCallbacks {
                context: std::ptr::from_ref(self).cast_mut().cast(),
                check: Some(check),
                publish: Some(publish),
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
unsafe extern "C" fn retain(raw: *mut c_void) {
    unsafe { Arc::increment_strong_count(raw.cast::<Provider>()) }
}
unsafe extern "C" fn release(raw: *mut c_void) {
    let p = unsafe { &*raw.cast::<Provider>() };
    p.releases.fetch_add(1, Ordering::SeqCst);
    let _ = kl_output_scope_unregister(u64::MAX, 0);
    unsafe { Arc::decrement_strong_count(raw.cast::<Provider>()) }
}
unsafe extern "C" fn check(raw: *mut c_void) -> u32 {
    let p = unsafe { &*raw.cast::<Provider>() };
    if p.live.load(Ordering::SeqCst) { 0 } else { 4 }
}
unsafe extern "C" fn publish(raw: *mut c_void, action: Action, context: *mut c_void) -> u32 {
    if unsafe { check(raw) } != 0 {
        return 4;
    }
    unsafe { action(context) }
}
unsafe extern "C" fn scopes(raw: *mut c_void, action: OutputAction, context: *mut c_void) -> u32 {
    let p = unsafe { &*raw.cast::<Provider>() };
    let mode = p.mode.load(Ordering::SeqCst);
    if mode == 1 {
        return 13;
    }
    if mode == 2 {
        return 0;
    }
    if mode == 4 {
        // Pass integers to join a synchronous wrong-thread callback without retaining
        // either borrowed pointer after this function returns.
        let pointer = context as usize;
        let fd = p.file.as_raw_fd();
        return std::thread::spawn(move || unsafe {
            action(
                pointer as *mut c_void,
                KlLocalScope {
                    descriptor: fd,
                    reserved: 0,
                    callbacks: KlLocalCallbacks {
                        context: std::ptr::null_mut(),
                        check: Some(check_noop),
                        publish: Some(publish_noop),
                        io_denied: None,
                    },
                },
            )
        })
        .join()
        .unwrap_or(255);
    }
    let result = unsafe { action(context, p.scope()) };
    if mode == 3 {
        let _ = unsafe { action(context, p.scope()) };
    }
    let after = match p.after.lock() {
        Ok(mut h) => h.take(),
        Err(_) => return 255,
    };
    if let Some(h) = after {
        let result = h();
        p.hook.store(result as usize, Ordering::SeqCst);
        if result != 0 {
            return result;
        }
    }
    if mode == 5 {
        13
    } else {
        let _ = result;
        0
    }
}
unsafe extern "C" fn check_noop(_: *mut c_void) -> u32 {
    0
}
unsafe extern "C" fn publish_noop(_: *mut c_void, action: Action, context: *mut c_void) -> u32 {
    unsafe { action(context) }
}
struct Fixture {
    owner: u64,
    host: Arc<CoreHost>,
    token: SessionToken,
    entry: String,
    directory: tempfile::TempDir,
    provider: Arc<Provider>,
    registration: u64,
}
impl Fixture {
    fn new() -> Self {
        Self::with_editable(false)
    }
    fn with_editable(editable: bool) -> Self {
        let mut db = keepass::db::Database::new();
        db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        let entry = {
            let mut root = db.root_mut();
            let mut e = root.add_entry();
            e.add_attachment(
                "synthetic.bin",
                keepass::db::Value::Unprotected(vec![0, 1, 255, 7]),
            );
            e.id().uuid().to_string()
        };
        let mut bytes = Vec::new();
        db.save(
            &mut bytes,
            keepass::DatabaseKey::new().with_password("fixture-only"),
        )
        .unwrap();
        let owner = hosts().create().unwrap();
        let host = hosts().get(owner).unwrap();
        let source = host.source_create().unwrap();
        let read = host.source_read_begin(source).unwrap();
        host.source_read_publish(read, &bytes).unwrap();
        let token = host
            .unlock_source(
                if editable {
                    &vault_kdbx::EditableKdbxCodec as &dyn vault_application::VaultCodec
                } else {
                    &vault_kdbx::KdbxCodec
                },
                source,
                UnlockCredentials {
                    password: Some("fixture-only"),
                    keyfile: None,
                },
            )
            .unwrap();
        let directory = tempfile::tempdir().unwrap();
        let provider = Arc::new(Provider {
            file: File::open(directory.path()).unwrap(),
            mode: AtomicUsize::new(0),
            live: AtomicBool::new(true),
            after: Mutex::new(None),
            releases: AtomicUsize::new(0),
            hook: AtomicUsize::new(0),
        });
        let mut registration = 0;
        assert_eq!(
            unsafe {
                kl_output_scope_register(
                    owner,
                    KlSessionToken {
                        handle: token.handle,
                        epoch: token.epoch,
                    },
                    b"export.bin".as_ptr(),
                    10,
                    Provider::port(&provider),
                    &mut registration,
                )
            },
            0
        );
        Self {
            owner,
            host,
            token,
            entry,
            directory,
            provider,
            registration,
        }
    }
    fn export(&self) -> Result<BridgeAttachmentExportResult, BridgeAttachmentExportError> {
        crate::api::export_entry_attachment(
            self.owner,
            self.token.handle,
            self.token.epoch,
            self.registration,
            self.entry.clone(),
            "synthetic.bin".into(),
            0,
        )
    }
    fn path(&self) -> std::path::PathBuf {
        self.directory.path().join("export.bin")
    }
}
impl Drop for Fixture {
    fn drop(&mut self) {
        let _ = kl_output_scope_unregister(self.owner, self.registration);
        let _ = crate::kl_host_destroy(self.owner);
    }
}
fn gate() -> std::sync::MutexGuard<'static, ()> {
    crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner())
}
#[test]
fn typed_readonly_export_exact_bytes_private_create_only_and_one_shot() {
    let _gate = gate();
    let f = Fixture::new();
    let receipt = f.export().unwrap();
    assert_eq!(receipt.registration, f.registration);
    assert_eq!(receipt.revision, 0);
    assert!(std::fs::read(f.path()).unwrap() == [0, 1, 255, 7]);
    assert_eq!(
        std::fs::metadata(f.path()).unwrap().permissions().mode() & 0o777,
        0o600
    );
    assert!(matches!(
        f.export(),
        Err(BridgeAttachmentExportError::StaleEpoch)
    ));
    assert_eq!(std::fs::read_dir(f.directory.path()).unwrap().count(), 1);
}
#[test]
fn typed_output_existing_invalid_names_and_seen_revision_are_rejected() {
    let _gate = gate();
    let f = Fixture::new();
    std::fs::write(f.path(), b"existing").unwrap();
    assert!(matches!(
        f.export(),
        Err(BridgeAttachmentExportError::Conflict)
    ));
    assert!(std::fs::read(f.path()).unwrap() == b"existing");
    for name in ["", ".", "..", "../escape", "bad\\name", "bad\nname"] {
        let mut id = 77;
        assert_eq!(
            unsafe {
                kl_output_scope_register(
                    f.owner,
                    KlSessionToken {
                        handle: f.token.handle,
                        epoch: f.token.epoch,
                    },
                    name.as_ptr(),
                    name.len(),
                    Provider::port(&f.provider),
                    &mut id,
                )
            },
            Status::InvalidArgument as u32
        );
        assert_eq!(id, 0)
    }
    let f = Fixture::new();
    assert!(matches!(
        crate::api::export_entry_attachment(
            f.owner,
            f.token.handle,
            f.token.epoch,
            f.registration,
            f.entry.clone(),
            "synthetic.bin".into(),
            1
        ),
        Err(BridgeAttachmentExportError::Conflict)
    ));
    assert!(!f.path().exists());
    assert!(matches!(
        crate::api::export_entry_attachment(
            f.owner,
            f.token.handle,
            f.token.epoch + 1,
            f.registration,
            f.entry.clone(),
            "synthetic.bin".into(),
            0
        ),
        Err(BridgeAttachmentExportError::StaleEpoch)
    ));
    f.export().unwrap();
}
#[test]
fn typed_output_provider_zero_wrongthread_prewrite_outer_and_postpublish_outcomes() {
    let _gate = gate();
    for mode in 1..=5 {
        let f = Fixture::new();
        f.provider.mode.store(mode, Ordering::SeqCst);
        let result = f.export();
        if mode == 3 || mode == 5 {
            assert!(matches!(
                result,
                Err(BridgeAttachmentExportError::CommitUncertain)
            ));
            assert!(std::fs::read(f.path()).unwrap() == [0, 1, 255, 7]);
        } else {
            assert!(result.is_err());
            assert!(!f.path().exists());
        }
        assert!(f.export().is_err());
    }
}
#[test]
fn typed_output_postpublish_unregister_lock_shutdown_and_wrong_owner() {
    let _gate = gate();
    for mode in 0..4 {
        let f = Fixture::new();
        let owner = f.owner;
        let id = f.registration;
        let host = f.host.clone();
        *f.provider.after.lock().unwrap() = Some(Box::new(move || match mode {
            0 => kl_output_scope_unregister(owner, id),
            1 => host.lock_sessions().map(|()| 0).unwrap_or(255),
            2 => {
                host.shutdown();
                0
            }
            _ => crate::kl_host_destroy(owner),
        }));
        assert!(matches!(
            f.export(),
            Err(BridgeAttachmentExportError::CommitUncertain)
        ));
        assert_eq!(f.provider.hook.load(Ordering::SeqCst), 0);
        assert!(std::fs::read(f.path()).unwrap() == [0, 1, 255, 7]);
    }
    let f = Fixture::new();
    assert_eq!(
        kl_output_scope_unregister(u64::MAX, f.registration),
        Status::InvalidHandle as u32
    );
    f.export().unwrap();
}
#[test]
fn typed_output_replacement_revokes_old_cap_and_releases_outside_registry() {
    let _gate = gate();
    let f = Fixture::new();
    let mut next = 0;
    assert_eq!(
        unsafe {
            kl_output_scope_register(
                f.owner,
                KlSessionToken {
                    handle: f.token.handle,
                    epoch: f.token.epoch,
                },
                b"second.bin".as_ptr(),
                10,
                Provider::port(&f.provider),
                &mut next,
            )
        },
        0
    );
    assert_eq!(
        PORTS
            .lock()
            .unwrap()
            .values()
            .filter(|r| r.owner == f.owner)
            .count(),
        1
    );
    assert!(matches!(
        f.export(),
        Err(BridgeAttachmentExportError::InvalidHandle)
    ));
    assert_eq!(f.provider.releases.load(Ordering::SeqCst), 1);
    assert_eq!(kl_output_scope_unregister(f.owner, next), 0);
    assert_eq!(f.provider.releases.load(Ordering::SeqCst), 2);
}

#[test]
fn typed_output_lifecycle_before_dispatch_never_creates_plaintext() {
    let _gate = gate();
    for mode in 0..3 {
        let f = Fixture::new();
        match mode {
            0 => {
                assert_eq!(crate::kl_host_lock_sessions(f.owner), 0);
            }
            1 => f.host.shutdown(),
            _ => {
                assert_eq!(crate::kl_host_destroy(f.owner), 0);
            }
        }
        assert!(f.export().is_err());
        assert!(!f.path().exists());
        assert_eq!(std::fs::read_dir(f.directory.path()).unwrap().count(), 0);
    }
}

fn manual_prepare(f: &Fixture) -> crate::api::BridgeManualBackupReceipt {
    crate::api::prepare_manual_backup(f.owner, f.token.handle, f.token.epoch, f.registration, 0)
        .unwrap()
}
fn manual_confirm(f: &Fixture, r: &crate::api::BridgeManualBackupReceipt) {
    crate::api::confirm_manual_backup(
        f.owner,
        f.token.handle,
        f.token.epoch,
        r.registration,
        r.request,
        r.revision,
    )
    .unwrap();
}
fn manual_run(
    f: &Fixture,
    r: &crate::api::BridgeManualBackupReceipt,
    reconcile: bool,
) -> Result<crate::api::BridgeManualBackupResult, crate::api::BridgeManualBackupError> {
    crate::api::run_manual_backup(
        f.owner,
        f.token.handle,
        f.token.epoch,
        r.request,
        f.registration,
        r.revision,
        reconcile,
    )
}
#[test]
fn manual_backup_confirm_create_keeps_original_clean_and_live() {
    let _gate = gate();
    let f = Fixture::with_editable(true);
    let r = manual_prepare(&f);
    assert!(matches!(
        manual_run(&f, &r, false),
        Err(crate::api::BridgeManualBackupError::Conflict)
    ));
    manual_confirm(&f, &r);
    let result = manual_run(&f, &r, false).unwrap();
    assert_eq!(
        result.outcome,
        crate::api::BridgeManualBackupOutcome::Created
    );
    assert_eq!(f.host.session_revision(f.token).unwrap(), 0);
    let bytes = std::fs::read(f.path()).unwrap();
    keepass::Database::parse(
        &bytes,
        keepass::DatabaseKey::new().with_password("fixture-only"),
    )
    .unwrap();
    assert_eq!(kl_output_scope_unregister(f.owner, f.registration), 0);
    // Confirm transferred ownership: retiring the old scope must not cancel it.
    save_as::manual_check(f.owner, r.request, f.token, 0).unwrap();
    crate::api::cancel_manual_backup(f.owner, r.request).unwrap();
    crate::api::cancel_manual_backup(f.owner, r.request).unwrap();
    assert!(save_as::manual_check(f.owner, r.request, f.token, 0).is_err());
    assert_eq!(f.host.session_revision(f.token).unwrap(), 0);
}
#[test]
fn manual_backup_lost_prepare_and_replacement_cancel_only_unconfirmed_plan() {
    let _gate = gate();
    let f = Fixture::with_editable(true);
    let r = manual_prepare(&f);
    assert_eq!(kl_output_scope_unregister(f.owner, f.registration), 0);
    assert!(save_as::manual_check(f.owner, r.request, f.token, 0).is_err());
    assert!(!f.path().exists());
    assert_eq!(f.host.session_revision(f.token).unwrap(), 0);
    let f2 = Fixture::with_editable(true);
    f2.provider.mode.store(5, Ordering::SeqCst);
    assert!(
        crate::api::prepare_manual_backup(
            f2.owner,
            f2.token.handle,
            f2.token.epoch,
            f2.registration,
            0
        )
        .is_err()
    );
    assert!(
        get(f2.owner, f2.registration, f2.token)
            .unwrap()
            .pending_manual
            .lock()
            .unwrap()
            .is_none()
    );
}
#[test]
fn manual_backup_outer_failure_requires_explicit_same_target_reconciliation() {
    let _gate = gate();
    let mut f = Fixture::with_editable(true);
    let r = manual_prepare(&f);
    manual_confirm(&f, &r);
    f.provider.mode.store(5, Ordering::SeqCst);
    assert!(matches!(
        manual_run(&f, &r, false),
        Err(crate::api::BridgeManualBackupError::CommitUncertain)
    ));
    let bytes = std::fs::read(f.path()).unwrap();
    f.provider.mode.store(0, Ordering::SeqCst);
    assert!(manual_run(&f, &r, false).is_err());
    // Regrant replaces the old registration without replacing the plan's pinned destination.
    let mut next = 0;
    assert_eq!(
        unsafe {
            kl_output_scope_register(
                f.owner,
                KlSessionToken {
                    handle: f.token.handle,
                    epoch: f.token.epoch,
                },
                b"export.bin".as_ptr(),
                10,
                Provider::port(&f.provider),
                &mut next,
            )
        },
        0
    );
    f.registration = next;
    assert_eq!(
        manual_run(&f, &r, true).unwrap().outcome,
        crate::api::BridgeManualBackupOutcome::Created
    );
    assert_eq!(std::fs::read(f.path()).unwrap(), bytes);
    assert!(f.export().is_err());
    crate::api::cancel_manual_backup(f.owner, r.request).unwrap();
}
#[test]
fn manual_backup_reconciliation_absence_is_not_success_and_needs_explicit_create() {
    let _gate = gate();
    let f = Fixture::with_editable(true);
    let r = manual_prepare(&f);
    manual_confirm(&f, &r);
    assert_eq!(save_as::kl_save_as_scope_failed(f.owner, r.request), 0);
    assert_eq!(
        manual_run(&f, &r, true).unwrap().outcome,
        crate::api::BridgeManualBackupOutcome::ReadyToCreate
    );
    assert!(!f.path().exists());
    assert_eq!(
        manual_run(&f, &r, false).unwrap().outcome,
        crate::api::BridgeManualBackupOutcome::Created
    );
    crate::api::cancel_manual_backup(f.owner, r.request).unwrap();
}
#[test]
fn manual_backup_existing_destination_wrong_revision_and_wrong_host_never_overwrite() {
    let _gate = gate();
    let f = Fixture::with_editable(true);
    assert!(matches!(
        crate::api::prepare_manual_backup(
            f.owner,
            f.token.handle,
            f.token.epoch,
            f.registration,
            1
        ),
        Err(crate::api::BridgeManualBackupError::Conflict)
    ));
    let r = manual_prepare(&f);
    manual_confirm(&f, &r);
    std::fs::write(f.path(), b"synthetic-existing").unwrap();
    assert!(manual_run(&f, &r, false).is_err());
    assert_eq!(std::fs::read(f.path()).unwrap(), b"synthetic-existing");
    assert!(crate::api::cancel_manual_backup(f.owner + 1, r.request).is_err());
    save_as::manual_check(f.owner, r.request, f.token, 0).unwrap();
    crate::api::cancel_manual_backup(f.owner, r.request).unwrap();
}
#[test]
fn manual_backup_provider_callback_contract_fails_closed_without_writing() {
    let _gate = gate();
    for mode in [1, 2, 4] {
        let f = Fixture::with_editable(true);
        f.provider.mode.store(mode, Ordering::SeqCst);
        assert!(
            crate::api::prepare_manual_backup(
                f.owner,
                f.token.handle,
                f.token.epoch,
                f.registration,
                0
            )
            .is_err()
        );
        assert!(!f.path().exists());
        assert_eq!(f.host.session_revision(f.token).unwrap(), 0);
    }
    let f = Fixture::with_editable(true);
    f.provider.mode.store(3, Ordering::SeqCst);
    assert!(
        crate::api::prepare_manual_backup(
            f.owner,
            f.token.handle,
            f.token.epoch,
            f.registration,
            0
        )
        .is_err()
    );
    assert!(
        get(f.owner, f.registration, f.token)
            .unwrap()
            .pending_manual
            .lock()
            .unwrap()
            .is_none()
    );
}
#[test]
fn manual_backup_late_lock_never_reports_created_and_exact_cancel_is_safe() {
    let _gate = gate();
    let f = Fixture::with_editable(true);
    let r = manual_prepare(&f);
    manual_confirm(&f, &r);
    let owner = f.owner;
    *f.provider.after.lock().unwrap() = Some(Box::new(move || crate::kl_host_lock_all(owner)));
    assert!(matches!(
        manual_run(&f, &r, false),
        Err(crate::api::BridgeManualBackupError::CommitUncertain)
    ));
    assert!(f.path().exists());
    crate::api::cancel_manual_backup(f.owner, r.request).unwrap();
    assert!(f.host.session_revision(f.token).is_err());
}

fn copy_prepare(f: &Fixture) -> crate::api::BridgeSessionCopyReceipt {
    crate::api::prepare_session_copy(f.owner, f.token.handle, f.token.epoch, f.registration, 0)
        .unwrap()
}
fn copy_confirm(f: &Fixture, r: &crate::api::BridgeSessionCopyReceipt) {
    crate::api::confirm_session_copy(
        f.owner,
        f.token.handle,
        f.token.epoch,
        f.registration,
        r.request,
        r.revision,
    )
    .unwrap();
}
fn copy_run(
    f: &Fixture,
    r: &crate::api::BridgeSessionCopyReceipt,
    reconcile: bool,
) -> Result<crate::api::BridgeSessionCopyResult, crate::api::BridgeSessionCopyError> {
    crate::api::run_session_copy(
        f.owner,
        f.token.handle,
        f.token.epoch,
        r.request,
        f.registration,
        r.revision,
        reconcile,
    )
}
#[test]
fn typed_session_copy_created_keeps_session_until_separate_finish_and_is_purpose_exact() {
    let _gate = gate();
    let f = Fixture::with_editable(true);
    let r = copy_prepare(&f);
    assert!(copy_run(&f, &r, false).is_err());
    assert!(
        crate::api::confirm_manual_backup(
            f.owner,
            f.token.handle,
            f.token.epoch,
            f.registration,
            r.request,
            0
        )
        .is_err()
    );
    assert!(crate::api::cancel_manual_backup(f.owner, r.request).is_err());
    copy_confirm(&f, &r);
    assert!(
        crate::api::run_manual_backup(
            f.owner,
            f.token.handle,
            f.token.epoch,
            r.request,
            f.registration,
            0,
            false
        )
        .is_err()
    );
    assert_eq!(
        copy_run(&f, &r, false).unwrap().outcome,
        crate::api::BridgeSessionCopyOutcome::Created
    );
    assert_eq!(f.host.session_revision(f.token).unwrap(), 0);
    let bytes = std::fs::read(f.path()).unwrap();
    keepass::Database::parse(
        &bytes,
        keepass::DatabaseKey::new().with_password("fixture-only"),
    )
    .unwrap();
    crate::api::cancel_session_copy(f.owner, r.request).unwrap();
    assert_eq!(f.host.session_revision(f.token).unwrap(), 0);
}
#[test]
fn typed_session_copy_pending_scope_retirement_and_lost_outer_prepare_release_plan() {
    let _gate = gate();
    let f = Fixture::with_editable(true);
    let r = copy_prepare(&f);
    assert_eq!(kl_output_scope_unregister(f.owner, f.registration), 0);
    assert!(save_as::session_copy_check(f.owner, r.request, f.token, 0).is_err());
    assert!(!f.path().exists());
    crate::api::cancel_session_copy(f.owner, r.request).unwrap();
    let f = Fixture::with_editable(true);
    f.provider.mode.store(5, Ordering::SeqCst);
    assert!(
        crate::api::prepare_session_copy(f.owner, f.token.handle, f.token.epoch, f.registration, 0)
            .is_err()
    );
    assert!(
        get(f.owner, f.registration, f.token)
            .unwrap()
            .pending_manual
            .lock()
            .unwrap()
            .is_none()
    );
    assert_eq!(f.host.session_revision(f.token).unwrap(), 0);
}
#[test]
fn typed_session_copy_uncertain_regrant_reconcile_is_explicit_and_same_destination() {
    let _gate = gate();
    let mut f = Fixture::with_editable(true);
    let r = copy_prepare(&f);
    copy_confirm(&f, &r);
    f.provider.mode.store(5, Ordering::SeqCst);
    assert!(matches!(
        copy_run(&f, &r, false),
        Err(crate::api::BridgeSessionCopyError::CommitUncertain)
    ));
    let bytes = std::fs::read(f.path()).unwrap();
    f.provider.mode.store(0, Ordering::SeqCst);
    assert!(copy_run(&f, &r, false).is_err());
    let mut next = 0;
    assert_eq!(
        unsafe {
            kl_output_scope_register(
                f.owner,
                KlSessionToken {
                    handle: f.token.handle,
                    epoch: f.token.epoch,
                },
                b"export.bin".as_ptr(),
                10,
                Provider::port(&f.provider),
                &mut next,
            )
        },
        0
    );
    f.registration = next;
    assert_eq!(
        copy_run(&f, &r, true).unwrap().outcome,
        crate::api::BridgeSessionCopyOutcome::Created
    );
    assert_eq!(std::fs::read(f.path()).unwrap(), bytes);
    assert_eq!(f.host.session_revision(f.token).unwrap(), 0);
    assert!(f.export().is_err());
    crate::api::cancel_session_copy(f.owner, r.request).unwrap();
}
#[test]
fn typed_session_copy_absence_requires_explicit_create_and_rejects_stale_or_other_purpose() {
    let _gate = gate();
    let f = Fixture::with_editable(true);
    assert!(
        crate::api::prepare_session_copy(f.owner, f.token.handle, f.token.epoch, f.registration, 1)
            .is_err()
    );
    let r = copy_prepare(&f);
    copy_confirm(&f, &r);
    assert!(
        crate::api::run_session_copy(
            f.owner,
            f.token.handle,
            f.token.epoch + 1,
            r.request,
            f.registration,
            0,
            false
        )
        .is_err()
    );
    assert_eq!(save_as::kl_save_as_scope_failed(f.owner, r.request), 0);
    assert_eq!(
        copy_run(&f, &r, true).unwrap().outcome,
        crate::api::BridgeSessionCopyOutcome::ReadyToCreate
    );
    assert!(!f.path().exists());
    assert_eq!(
        copy_run(&f, &r, false).unwrap().outcome,
        crate::api::BridgeSessionCopyOutcome::Created
    );
    crate::api::cancel_session_copy(f.owner, r.request).unwrap();
    let f = Fixture::with_editable(true);
    let r = manual_prepare(&f);
    assert!(
        crate::api::confirm_session_copy(
            f.owner,
            f.token.handle,
            f.token.epoch,
            f.registration,
            r.request,
            0
        )
        .is_err()
    );
    assert!(crate::api::cancel_session_copy(f.owner, r.request).is_err());
    manual_confirm(&f, &r);
    crate::api::cancel_manual_backup(f.owner, r.request).unwrap();
}

#[test]
fn typed_copy_lost_success_receipt_reconciles_actual_target_for_manual_and_session() {
    let _gate = gate();
    let f = Fixture::with_editable(true);
    let r = manual_prepare(&f);
    manual_confirm(&f, &r);
    assert_eq!(
        manual_run(&f, &r, false).unwrap().outcome,
        crate::api::BridgeManualBackupOutcome::Created
    );
    // Treat the first result as lost. Reconciliation must work without a new scope.
    assert_eq!(
        manual_run(&f, &r, true).unwrap().outcome,
        crate::api::BridgeManualBackupOutcome::Created
    );
    std::fs::write(f.path(), b"foreign bytes after successful backup").unwrap();
    assert!(manual_run(&f, &r, true).is_err());
    assert_eq!(
        std::fs::read(f.path()).unwrap(),
        b"foreign bytes after successful backup"
    );
    crate::api::cancel_manual_backup(f.owner, r.request).unwrap();
    let f = Fixture::with_editable(true);
    let r = copy_prepare(&f);
    copy_confirm(&f, &r);
    assert_eq!(
        copy_run(&f, &r, false).unwrap().outcome,
        crate::api::BridgeSessionCopyOutcome::Created
    );
    assert_eq!(
        copy_run(&f, &r, true).unwrap().outcome,
        crate::api::BridgeSessionCopyOutcome::Created
    );
    assert_eq!(f.host.session_revision(f.token).unwrap(), 0);
    assert_eq!(crate::kl_host_lock_all(f.owner), 0);
    assert!(copy_run(&f, &r, true).is_err());
    crate::api::cancel_session_copy(f.owner, r.request).unwrap();
}
