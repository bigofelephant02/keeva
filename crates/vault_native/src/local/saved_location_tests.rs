//! Synthetic-only exact writer/token proof and synchronous namespace thunk tests.
use super::*;
use std::{
    fs::{self, File},
    os::{fd::AsRawFd, unix::fs::PermissionsExt},
    sync::atomic::AtomicUsize,
};
unsafe extern "C" fn allow(_: *mut c_void) -> u32 {
    0
}
unsafe extern "C" fn namespace(_: *mut c_void, a: Action, c: *mut c_void) -> u32 {
    unsafe { a(c) }
}
fn lease(file: &File) -> KlLocalScope {
    KlLocalScope {
        descriptor: file.as_raw_fd(),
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
struct Fixture {
    _root: tempfile::TempDir,
    owner: u64,
    token: KlSessionToken,
    writer: u64,
    authority: u64,
    source: u64,
}
impl Fixture {
    fn new() -> Self {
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
        let token = KlSessionToken {
            handle: token.handle,
            epoch: token.epoch,
        };
        let vault = File::open(root.path().join("vault")).unwrap();
        let recovery = File::open(root.path().join("recovery")).unwrap();
        let mut writer = 0;
        let mut authority = 0;
        assert_eq!(
            unsafe {
                kl_local_bind(
                    owner,
                    token,
                    lease(&vault),
                    lease(&recovery),
                    b"input.kdbx".as_ptr(),
                    10,
                    [47u8; 32].as_ptr(),
                    &mut writer,
                    &mut authority,
                )
            },
            0
        );
        Self {
            _root: root,
            owner,
            token,
            writer,
            authority,
            source,
        }
    }
    fn check(&self, revision: u64) -> u32 {
        kl_local_saved_location_check(
            self.owner,
            self.writer,
            self.token,
            self.authority,
            revision,
        )
    }
}
impl Drop for Fixture {
    fn drop(&mut self) {
        let _ = crate::kl_host_destroy(self.owner);
    }
}
unsafe extern "C" fn count(raw: *mut c_void) -> u32 {
    let calls = unsafe { &*raw.cast::<AtomicUsize>() };
    calls.fetch_add(1, Ordering::SeqCst);
    0
}
unsafe extern "C" fn refuse(_: *mut c_void) -> u32 {
    Status::StorageUnavailable as u32
}
fn gate() -> std::sync::MutexGuard<'static, ()> {
    crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner())
}
#[test]
fn saved_location_native_exact_tuple_calls_once_and_propagates_failure() {
    let _g = gate();
    let f = Fixture::new();
    let calls = AtomicUsize::new(0);
    assert_eq!(f.check(0), 0);
    assert_eq!(
        unsafe {
            kl_local_saved_location_publish(
                f.owner,
                f.writer,
                f.token,
                f.authority,
                0,
                Some(count),
                std::ptr::from_ref(&calls).cast_mut().cast(),
            )
        },
        0
    );
    assert_eq!(calls.load(Ordering::SeqCst), 1);
    assert_eq!(
        unsafe {
            kl_local_saved_location_publish(
                f.owner,
                f.writer,
                f.token,
                f.authority,
                0,
                Some(refuse),
                std::ptr::null_mut(),
            )
        },
        13
    );
    assert_eq!(
        unsafe {
            kl_local_saved_location_publish(
                f.owner,
                f.writer,
                f.token,
                f.authority,
                0,
                None,
                std::ptr::null_mut(),
            )
        },
        1
    );
    assert_eq!(f.check(0), 0);
}
#[test]
fn saved_location_native_wrong_owner_token_authority_revision_never_calls_action() {
    let _g = gate();
    let f = Fixture::new();
    let other = Fixture::new();
    let calls = AtomicUsize::new(0);
    for (owner, writer, token, authority, revision) in [
        (other.owner, f.writer, f.token, f.authority, 0),
        (f.owner, other.writer, f.token, f.authority, 0),
        (
            f.owner,
            f.writer,
            KlSessionToken {
                handle: f.token.handle,
                epoch: f.token.epoch + 1,
            },
            f.authority,
            0,
        ),
        (f.owner, f.writer, other.token, f.authority, 0),
        (f.owner, f.writer, f.token, f.authority + 1, 0),
        (f.owner, f.writer, f.token, f.authority, 1),
    ] {
        assert_ne!(
            unsafe {
                kl_local_saved_location_publish(
                    owner,
                    writer,
                    token,
                    authority,
                    revision,
                    Some(count),
                    std::ptr::from_ref(&calls).cast_mut().cast(),
                )
            },
            0
        );
    }
    assert_eq!(calls.load(Ordering::SeqCst), 0);
}
#[test]
fn saved_location_native_close_source_refresh_lock_shutdown_reject_stale_callback() {
    let _g = gate();
    for action in 0..4 {
        let f = Fixture::new();
        assert_eq!(f.check(0), 0);
        match action {
            0 => {
                assert_eq!(kl_local_close(f.owner, f.writer), 0);
            }
            1 => {
                let h = hosts().get(f.owner).unwrap();
                let read = h.source_read_begin(f.source).unwrap();
                h.source_read_publish(read, b"synthetic refreshed source")
                    .unwrap();
            }
            2 => {
                assert_eq!(crate::kl_host_lock_all(f.owner), 0);
            }
            _ => {
                assert_eq!(crate::kl_host_destroy(f.owner), 0);
            }
        }
        let calls = AtomicUsize::new(0);
        assert_ne!(
            unsafe {
                kl_local_saved_location_publish(
                    f.owner,
                    f.writer,
                    f.token,
                    f.authority,
                    0,
                    Some(count),
                    std::ptr::from_ref(&calls).cast_mut().cast(),
                )
            },
            0
        );
        assert_eq!(calls.load(Ordering::SeqCst), 0);
    }
}
