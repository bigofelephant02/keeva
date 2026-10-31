//! Synthetic real backup files/provider leases; never print credentials or data.
use super::*;
use std::{
    fs::File,
    os::{
        fd::AsRawFd,
        unix::fs::{MetadataExt, PermissionsExt},
    },
    sync::atomic::{AtomicI32, AtomicU64},
};
fn private_directory() -> tempfile::TempDir {
    let directory = tempfile::tempdir().unwrap();
    std::fs::set_permissions(directory.path(), std::fs::Permissions::from_mode(0o700)).unwrap();
    directory
}
const SOURCE_ID: [u8; 32] = [1; 32];
const VAULT: &str = "0101010101010101";
struct Provider {
    file: File,
    path: std::path::PathBuf,
    watched_inode: AtomicU64,
    fd: AtomicI32,
    live: AtomicBool,
    retains: AtomicUsize,
    releases: AtomicUsize,
    behavior: AtomicUsize,
    after: Mutex<Option<Box<dyn FnOnce() + Send>>>,
    reenter_release: AtomicBool,
    cancel_owner: AtomicU64,
    cancel_registration: AtomicU64,
}
impl Provider {
    fn new(path: &std::path::Path) -> Arc<Self> {
        let file = File::open(path).unwrap();
        let fd = file.as_raw_fd();
        Arc::new(Self {
            file,
            path: path.to_owned(),
            watched_inode: AtomicU64::new(0),
            fd: AtomicI32::new(fd),
            live: AtomicBool::new(true),
            retains: AtomicUsize::new(0),
            releases: AtomicUsize::new(0),
            behavior: AtomicUsize::new(1),
            after: Mutex::new(None),
            reenter_release: AtomicBool::new(false),
            cancel_owner: AtomicU64::new(0),
            cancel_registration: AtomicU64::new(0),
        })
    }
    fn scope(&self) -> KlLocalScope {
        KlLocalScope {
            descriptor: self.fd.load(Ordering::SeqCst),
            reserved: 0,
            callbacks: KlLocalCallbacks {
                context: std::ptr::from_ref(self).cast_mut().cast(),
                check: Some(check),
                publish: Some(publish),
                io_denied: None,
            },
        }
    }
    fn port(self: &Arc<Self>) -> KlBackupReadScopePort {
        KlBackupReadScopePort {
            abi_version: 1,
            reserved: 0,
            context: Arc::as_ptr(self).cast_mut().cast(),
            retain: Some(retain),
            release: Some(release),
            with_scope: Some(with_scope),
        }
    }
}
unsafe extern "C" fn retain(raw: *mut c_void) {
    let p = unsafe { &*raw.cast::<Provider>() };
    p.retains.fetch_add(1, Ordering::SeqCst);
    unsafe {
        Arc::increment_strong_count(raw.cast::<Provider>());
    }
}
unsafe extern "C" fn release(raw: *mut c_void) {
    let p = unsafe { &*raw.cast::<Provider>() };
    p.releases.fetch_add(1, Ordering::SeqCst);
    if p.reenter_release.load(Ordering::SeqCst) {
        let _ = kl_backup_read_scope_unregister(u64::MAX, 0);
    }
    unsafe {
        Arc::decrement_strong_count(raw.cast::<Provider>());
    }
}
unsafe extern "C" fn check(raw: *mut c_void) -> u32 {
    let p = unsafe { &*raw.cast::<Provider>() };
    if p.live.load(Ordering::SeqCst) {
        0
    } else {
        Status::StaleEpoch as u32
    }
}
unsafe extern "C" fn publish(raw: *mut c_void, action: Action, pending: *mut c_void) -> u32 {
    let p = unsafe { &*raw.cast::<Provider>() };
    let status = unsafe { check(raw) };
    if status != 0 {
        return status;
    }
    let result = unsafe { action(pending) };
    let registration = p.cancel_registration.load(Ordering::SeqCst);
    let initial = p.watched_inode.load(Ordering::SeqCst);
    let replaced = initial != 0
        && std::fs::metadata(p.path.join("vault.kdbx"))
            .is_ok_and(|metadata| metadata.ino() != initial);
    if result == 0 && registration != 0 && replaced {
        let _ =
            kl_backup_read_scope_unregister(p.cancel_owner.load(Ordering::SeqCst), registration);
    }
    result
}
unsafe extern "C" fn with_scope(raw: *mut c_void, action: ReadAction, pending: *mut c_void) -> u32 {
    let p = unsafe { &*raw.cast::<Provider>() };
    let live = unsafe { check(raw) };
    if live != 0 {
        return live;
    }
    let mode = p.behavior.load(Ordering::SeqCst);
    if mode == 0 {
        return 0;
    }
    let result = unsafe { action(pending, p.scope()) };
    if mode == 2 {
        let _ = unsafe { action(pending, p.scope()) };
    }
    let after = p.after.lock().unwrap().take();
    if let Some(after) = after {
        after();
    }
    if mode == 3 {
        return Status::StorageUnavailable as u32;
    }
    // Business outcome remains in Rust; an outer success is not an override.
    let _ = result;
    0
}
struct Fixture {
    owner: u64,
    host: Arc<CoreHost>,
    source: u64,
    token: SessionToken,
    encrypted: Vec<u8>,
    root: tempfile::TempDir,
    provider: Arc<Provider>,
    identity: KlBackupReadIdentity,
}
impl Fixture {
    fn new(snapshot: bool, session: bool) -> Self {
        let mut db = keepass::db::Database::new();
        db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        db.root_mut()
            .add_entry()
            .set_unprotected("Title", "synthetic backup entry");
        let mut encrypted = Vec::new();
        db.save(
            &mut encrypted,
            keepass::DatabaseKey::new().with_password("fixture-only"),
        )
        .unwrap();
        let owner = hosts().create().unwrap();
        let host = hosts().get(owner).unwrap();
        let source = host.source_create().unwrap();
        let read = host.source_read_begin(source).unwrap();
        host.source_read_publish(read, &encrypted).unwrap();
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
        if !session {
            host.lock(token.handle).unwrap();
        }
        let root = private_directory();
        if snapshot {
            BackupWorkspace::open(root.path(), VAULT, 12)
                .unwrap()
                .create_snapshot(1, BackupKind::Automatic, &encrypted)
                .unwrap();
        }
        let provider = Provider::new(root.path());
        let mut identity = KlBackupReadIdentity::default();
        let supplied = if session {
            KlSessionToken {
                handle: token.handle,
                epoch: token.epoch,
            }
        } else {
            KlSessionToken {
                handle: 0,
                epoch: 0,
            }
        };
        assert_eq!(
            unsafe {
                kl_backup_read_scope_register(
                    owner,
                    source,
                    supplied,
                    SOURCE_ID.as_ptr(),
                    provider.port(),
                    &mut identity,
                )
            },
            0
        );
        Self {
            owner,
            host,
            source,
            token,
            encrypted,
            root,
            provider,
            identity,
        }
    }
    fn request(&self) -> BridgeBackupReadRequest {
        let reg = get(self.owner, self.identity.registration).unwrap();
        BridgeBackupReadRequest {
            host_handle: self.owner,
            source_handle: self.source,
            source_epoch: self.identity.source_epoch,
            session_handle: reg.session.map(|t| t.handle),
            epoch: reg.session.map(|t| t.epoch),
            registration: self.identity.registration,
        }
    }
    fn list(&self) -> Result<BridgeBackupList, BridgeBackupReadError> {
        query_backup_list_typed(&self.request(), 0, 10)
    }
}
impl Drop for Fixture {
    fn drop(&mut self) {
        let _ = kl_backup_read_scope_unregister(self.owner, self.identity.registration);
        let _ = crate::kl_host_destroy(self.owner);
    }
}
fn gate() -> std::sync::MutexGuard<'static, ()> {
    ABI_TEST_GATE.lock().unwrap_or_else(|p| p.into_inner())
}
#[test]
fn source_only_locked_browsing_is_read_only_and_verification_publishes_no_session() {
    let _gate = gate();
    let f = Fixture::new(false, false);
    let listed = f.list().unwrap();
    assert_eq!(listed.total, 0);
    assert!(listed.items.is_empty());
    assert_eq!(std::fs::read_dir(f.root.path()).unwrap().count(), 0);
    let f = Fixture::new(true, false);
    let listed = f.list().unwrap();
    assert_eq!(listed.total, 1);
    assert_eq!(listed.items.len(), 1);
    let baseline = f.host.host_snapshot().unwrap();
    let entry = &listed.items[0];
    assert!(entry.bytes > 0);
    let verified = verify_backup_typed(&f.request(), entry.entry_token, "fixture-only").unwrap();
    assert_eq!(verified.total, 1);
    assert!(verified.verified_token > 0);
    assert_eq!(f.host.host_snapshot().unwrap(), baseline);
    assert!(matches!(
        verify_backup_typed(&f.request(), entry.entry_token, "incorrect-synthetic"),
        Err(BridgeBackupReadError::AuthenticationFailed)
    ));
    assert!(matches!(
        verify_backup_typed(
            &f.request(),
            entry.entry_token,
            &"x".repeat(MAX_PASSWORD_BYTES + 1)
        ),
        Err(BridgeBackupReadError::ResourceLimit)
    ));
}
#[test]
fn list_identity_rejects_same_name_replacement_and_unlisted_tokens() {
    let _gate = gate();
    let f = Fixture::new(true, true);
    let listed = f.list().unwrap();
    let item = &listed.items[0];
    assert!(matches!(
        verify_backup_typed(&f.request(), 0, "fixture-only"),
        Err(BridgeBackupReadError::NotFound)
    ));
    let replacement = f.root.path().join("replacement.tmp");
    std::fs::write(&replacement, b"different synthetic ciphertext").unwrap();
    std::fs::rename(replacement, f.root.path().join(&item.name)).unwrap();
    assert!(matches!(
        verify_backup_typed(&f.request(), item.entry_token, "fixture-only"),
        Err(BridgeBackupReadError::Conflict)
    ));
    let current = f.list().unwrap();
    assert_ne!(current.items[0].entry_token, item.entry_token);
    assert!(matches!(
        verify_backup_typed(&f.request(), item.entry_token, "fixture-only"),
        Err(BridgeBackupReadError::NotFound)
    ));
}
#[test]
fn malformed_provider_outer_failure_and_changed_directory_never_return_success() {
    let _gate = gate();
    let f = Fixture::new(true, true);
    for behavior in [0, 2, 3] {
        f.provider.behavior.store(behavior, Ordering::SeqCst);
        assert!(f.list().is_err());
    }
    f.provider.behavior.store(1, Ordering::SeqCst);
    assert!(f.list().is_ok());
    let other = private_directory();
    let file = File::open(other.path()).unwrap();
    f.provider.fd.store(file.as_raw_fd(), Ordering::SeqCst);
    assert!(matches!(f.list(), Err(BridgeBackupReadError::StaleEpoch)));
    f.provider
        .fd
        .store(f.provider.file.as_raw_fd(), Ordering::SeqCst);
    f.provider.live.store(false, Ordering::SeqCst);
    assert!(f.list().is_err());
}
#[test]
fn source_session_host_and_registration_replacement_are_exact() {
    let _gate = gate();
    let f = Fixture::new(true, true);
    let request = f.request();
    let mut wrong = f.request();
    wrong.source_epoch += 1;
    assert!(matches!(
        query_backup_list_typed(&wrong, 0, 10),
        Err(BridgeBackupReadError::StaleEpoch)
    ));
    wrong = f.request();
    wrong.session_handle = None;
    wrong.epoch = None;
    assert!(query_backup_list_typed(&wrong, 0, 10).is_err());
    f.provider.reenter_release.store(true, Ordering::SeqCst);
    let mut fresh = KlBackupReadIdentity::default();
    assert_eq!(
        unsafe {
            kl_backup_read_scope_register(
                f.owner,
                f.source,
                KlSessionToken {
                    handle: f.token.handle,
                    epoch: f.token.epoch,
                },
                SOURCE_ID.as_ptr(),
                f.provider.port(),
                &mut fresh,
            )
        },
        0
    );
    assert!(query_backup_list_typed(&request, 0, 10).is_err());
    assert_eq!(
        kl_backup_read_scope_unregister(f.owner, f.identity.registration),
        Status::InvalidHandle as u32
    );
    assert_eq!(
        kl_backup_read_scope_unregister(f.owner, fresh.registration),
        0
    );
    assert_eq!(
        f.provider.retains.load(Ordering::SeqCst),
        f.provider.releases.load(Ordering::SeqCst)
    );
}
#[test]
fn in_flight_lifecycle_or_provider_revocation_discards_lists_and_verifications() {
    let _gate = gate();
    for verification in [false, true] {
        for kind in 0..4 {
            let f = Fixture::new(true, true);
            let request = f.request();
            let entry = f.list().unwrap().items[0].entry_token;
            let host = f.host.clone();
            let owner = f.owner;
            let source = f.source;
            let token = f.token;
            let registration = f.identity.registration;
            *f.provider.after.lock().unwrap() = Some(Box::new(move || match kind {
                0 => {
                    host.lock(token.handle).unwrap();
                }
                1 => {
                    host.source_revoke(source).unwrap();
                }
                2 => {
                    assert_eq!(kl_backup_read_scope_unregister(owner, registration), 0);
                }
                _ => host.shutdown(),
            }));
            if verification {
                assert!(verify_backup_typed(&request, entry, "fixture-only").is_err());
            } else {
                assert!(query_backup_list_typed(&request, 0, 10).is_err());
            }
        }
    }
}
#[test]
fn pagination_rejects_index_changes_instead_of_mixing_observed_pages() {
    let _gate = gate();
    let f = Fixture::new(true, true);
    let request = f.request();
    let first = query_backup_list_typed(&request, 0, 1).unwrap();
    assert_eq!(first.total, 1);
    BackupWorkspace::open(f.root.path(), VAULT, 12)
        .unwrap()
        .create_snapshot(2, BackupKind::HighRisk, &f.encrypted)
        .unwrap();
    assert!(matches!(
        query_backup_list_typed(&request, 1, 1),
        Err(BridgeBackupReadError::Conflict)
    ));
    assert_eq!(query_backup_list_typed(&request, 0, 1).unwrap().total, 2);
    assert_eq!(
        query_backup_list_typed(&request, 1, 1).unwrap().items.len(),
        1
    );
    assert!(matches!(
        query_backup_list_typed(&request, 0, 101),
        Err(BridgeBackupReadError::InvalidArgument)
    ));
}
#[test]
fn restore_uses_verified_hash_and_confirmation_revision_without_arbitrary_name() {
    let _gate = gate();
    let f = Fixture::new(true, true);
    let item = f.list().unwrap().items.remove(0);
    let verified = verify_backup_typed(&f.request(), item.entry_token, "fixture-only").unwrap();
    let vault = private_directory();
    let recovery = private_directory();
    std::fs::write(vault.path().join("vault.kdbx"), &f.encrypted).unwrap();
    let v = Provider::new(vault.path());
    let r = Provider::new(recovery.path());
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
                v.scope(),
                r.scope(),
                b"vault.kdbx".as_ptr(),
                10,
                SOURCE_ID.as_ptr(),
                &mut writer,
                &mut authority,
            )
        },
        0
    );
    let restore = |revision| unsafe {
        kl_local_restore_backup_verified(
            f.owner,
            writer,
            v.scope(),
            f.provider.scope(),
            r.scope(),
            f.identity.registration,
            verified.verified_token,
            revision,
            12,
            b"fixture-only".as_ptr(),
            12,
        )
    };
    assert_eq!(restore(1), Status::Conflict as u32);
    assert!(
        std::fs::read(vault.path().join("vault.kdbx")).unwrap() == f.encrypted,
        "stale intent changed ciphertext"
    );
    std::fs::write(
        f.root.path().join(&item.name),
        b"replacement synthetic ciphertext",
    )
    .unwrap();
    assert_eq!(restore(0), Status::Conflict as u32);
    assert!(
        std::fs::read(vault.path().join("vault.kdbx")).unwrap() == f.encrypted,
        "replacement backup changed original ciphertext"
    );
    // Restoring the exact observed bytes is allowed after rejection; only the
    // selected immutable fingerprint authorizes the candidate, not the name.
    std::fs::write(f.root.path().join(&item.name), &f.encrypted).unwrap();
    assert_eq!(restore(0), 0);
}

#[test]
fn locked_registration_cannot_be_upgraded_after_unlock_and_same_directory_source_refresh_revokes() {
    let _gate = gate();
    let f = Fixture::new(true, false);
    let request = f.request();
    let item = f.list().unwrap().items.remove(0);
    let verified = verify_backup_typed(&request, item.entry_token, "fixture-only").unwrap();
    let token = f
        .host
        .unlock_source(
            &vault_kdbx::EditableKdbxCodec,
            f.source,
            UnlockCredentials {
                password: Some("fixture-only"),
                keyfile: None,
            },
        )
        .unwrap();
    assert!(query_backup_list_typed(&request, 0, 10).is_err());
    assert_ne!(
        unsafe {
            kl_local_restore_backup_verified(
                f.owner,
                0,
                f.provider.scope(),
                f.provider.scope(),
                f.provider.scope(),
                f.identity.registration,
                verified.verified_token,
                0,
                12,
                b"fixture-only".as_ptr(),
                12,
            )
        },
        0
    );
    f.host.lock(token.handle).unwrap();
    let mut current = KlBackupReadIdentity::default();
    assert_eq!(
        unsafe {
            kl_backup_read_scope_register(
                f.owner,
                f.source,
                KlSessionToken {
                    handle: 0,
                    epoch: 0,
                },
                SOURCE_ID.as_ptr(),
                f.provider.port(),
                &mut current,
            )
        },
        0
    );
    let request = BridgeBackupReadRequest {
        host_handle: f.owner,
        source_handle: f.source,
        source_epoch: current.source_epoch,
        session_handle: None,
        epoch: None,
        registration: current.registration,
    };
    let pending = f.host.source_read_begin(f.source).unwrap();
    f.host.source_read_publish(pending, &f.encrypted).unwrap();
    assert!(query_backup_list_typed(&request, 0, 10).is_err());
}
#[test]
fn published_restore_followed_by_registration_withdrawal_is_commit_uncertain() {
    let _gate = gate();
    let f = Fixture::new(true, true);
    let item = f.list().unwrap().items.remove(0);
    let verified = verify_backup_typed(&f.request(), item.entry_token, "fixture-only").unwrap();
    let vault = private_directory();
    let recovery = private_directory();
    std::fs::write(vault.path().join("vault.kdbx"), &f.encrypted).unwrap();
    let v = Provider::new(vault.path());
    let r = Provider::new(recovery.path());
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
                v.scope(),
                r.scope(),
                b"vault.kdbx".as_ptr(),
                10,
                SOURCE_ID.as_ptr(),
                &mut writer,
                &mut authority,
            )
        },
        0
    );
    v.watched_inode.store(
        std::fs::metadata(vault.path().join("vault.kdbx"))
            .unwrap()
            .ino(),
        Ordering::SeqCst,
    );
    v.cancel_owner.store(f.owner, Ordering::SeqCst);
    v.cancel_registration
        .store(f.identity.registration, Ordering::SeqCst);
    assert_eq!(
        unsafe {
            kl_local_restore_backup_verified(
                f.owner,
                writer,
                v.scope(),
                f.provider.scope(),
                r.scope(),
                f.identity.registration,
                verified.verified_token,
                0,
                12,
                b"fixture-only".as_ptr(),
                12,
            )
        },
        Status::CommitUncertain as u32
    );
    assert!(f.host.host_snapshot().unwrap().sessions.is_empty());
}

#[path = "backup_restore_typed_tests.rs"]
mod backup_restore_typed_tests;
