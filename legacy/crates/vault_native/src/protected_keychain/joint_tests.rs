//! Parent-driven real Rust/Swift ABI integration. The loaded library contains
//! only injected in-memory Security calls and is pinned until process exit.
use super::*;
use super::{callbacks::KlProtectedKeychainCallbacks, registration, workspace};
use std::{
    ffi::{CStr, c_void},
    fs::File,
    os::{fd::AsRawFd, unix::fs::PermissionsExt},
    time::{Duration, Instant},
};
use vault_application::{
    UnlockCredentials,
    quick_unlock::{
        EnrollmentBinding, EnrollmentStoreOutcome, QuickUnlockError, QuickUnlockReadOutcome,
    },
};

unsafe fn symbol<T: Copy>(library: *mut c_void, name: &CStr) -> T {
    let address = unsafe { libc::dlsym(library, name.as_ptr()) };
    assert!(!address.is_null(), "synthetic library symbol missing");
    assert_eq!(std::mem::size_of::<T>(), std::mem::size_of_val(&address));
    unsafe { std::mem::transmute_copy(&address) }
}
#[test]
#[ignore = "only the synthetic Swift/Rust joint verifier may invoke this test"]
fn swift_memory_provider_real_kdbx_source_enrollment_quick_authentication_and_cancellation() {
    assert_eq!(
        std::env::var("KEEPLUNE_SYNTHETIC_BIOMETRIC_JOINT").as_deref(),
        Ok("1")
    );
    let path = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../target/native-biometric-joint/fixture.dylib")
        .canonicalize()
        .unwrap();
    assert!(
        !std::fs::symlink_metadata(&path)
            .unwrap()
            .file_type()
            .is_symlink()
    );
    let path = std::ffi::CString::new(path.as_os_str().as_encoded_bytes()).unwrap();
    // Intentionally no dlclose: asynchronous owned cleanup may outlive a local
    // operation. This isolated test process pins all callback code until exit.
    let library = unsafe { libc::dlopen(path.as_ptr(), libc::RTLD_NOW | libc::RTLD_LOCAL) };
    assert!(!library.is_null(), "synthetic Swift library could not load");
    let create: unsafe extern "C" fn() -> *mut c_void =
        unsafe { symbol(library, c"kl_fixture_biometric_provider_create") };
    let count: unsafe extern "C" fn(*mut c_void) -> u32 =
        unsafe { symbol(library, c"kl_fixture_biometric_item_count") };
    let mode: unsafe extern "C" fn(*mut c_void, u32) =
        unsafe { symbol(library, c"kl_fixture_biometric_read_mode") };
    let context = unsafe { create() };
    let callbacks = unsafe {
        KlProtectedKeychainCallbacks {
            version: 1,
            reserved: 0,
            context,
            retain: Some(symbol(library, c"kl_swift_biometric_provider_retain")),
            release: Some(symbol(library, c"kl_swift_biometric_provider_release")),
            operation_create: Some(symbol(library, c"kl_swift_biometric_operation_create")),
            operation_cancel: Some(symbol(library, c"kl_swift_biometric_operation_cancel")),
            operation_release: Some(symbol(library, c"kl_swift_biometric_operation_release")),
            add: Some(symbol(library, c"kl_swift_biometric_add")),
            read: Some(symbol(library, c"kl_swift_biometric_read")),
            delete_owned: Some(symbol(library, c"kl_swift_biometric_delete")),
        }
    };
    assert_eq!(std::mem::size_of::<KlProtectedKeychainCallbacks>(), 80);
    let mut owner = 0;
    assert_eq!(unsafe { crate::kl_host_create(&mut owner) }, 0);
    let host = crate::host(owner).unwrap();
    let mut source = 0;
    assert_eq!(unsafe { crate::kl_source_create(owner, &mut source) }, 0);
    let root = tempfile::tempdir().unwrap();
    for name in ["journal", "configuration"] {
        std::fs::create_dir(root.path().join(name)).unwrap();
        std::fs::set_permissions(
            root.path().join(name),
            std::fs::Permissions::from_mode(0o700),
        )
        .unwrap();
    }
    let stable = [139; 32];
    {
        let journal = File::open(root.path().join("journal")).unwrap();
        let configuration = File::open(root.path().join("configuration")).unwrap();
        assert_eq!(
            unsafe {
                workspace::kl_quick_source_attach(
                    owner,
                    source,
                    stable.as_ptr(),
                    journal.as_raw_fd(),
                    configuration.as_raw_fd(),
                )
            },
            0
        );
    } // Original caller descriptors close; Rust's independent capabilities remain.
    let mut db = keepass::db::Database::new();
    db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 }; // Synthetic only.
    let mut ciphertext = Vec::new();
    db.save(
        &mut ciphertext,
        keepass::DatabaseKey::new().with_password("synthetic-joint-only"),
    )
    .unwrap();
    let ticket = host.source_read_begin(source).unwrap();
    host.source_read_publish(ticket, &ciphertext).unwrap();
    let mut invalid = callbacks;
    invalid.version = 2;
    assert_eq!(
        unsafe { registration::kl_quick_platform_register(owner, source, &invalid) },
        crate::Status::InvalidArgument as u32
    );
    assert_eq!(
        unsafe { registration::kl_quick_platform_register(owner, source, std::ptr::null()) },
        crate::Status::InvalidArgument as u32
    );
    assert_eq!(
        unsafe { registration::kl_quick_platform_register(owner, source, &callbacks) },
        0
    );
    assert_eq!(
        unsafe { registration::kl_quick_platform_register(owner, source, &callbacks) },
        crate::Status::Conflict as u32
    );
    let token = host
        .unlock_source(
            &vault_kdbx::KdbxCodec,
            source,
            UnlockCredentials {
                password: Some("synthetic-joint-only"),
                keyfile: None,
            },
        )
        .unwrap();
    let ws = workspace::get(owner, source).unwrap();
    let journal = ws.journal();
    let configuration = ws.configuration();
    let request = host
        .enrollment_prepare_persistent(
            EnrollmentBinding {
                source,
                token,
                revision: 0,
            },
            ws.stable_identity(),
            1,
            &super::tests::Entropy,
            journal.clone(),
        )
        .unwrap();
    let port = registration::operation(owner, source).unwrap();
    let provider = ProtectedKeychainProvider::new(port);
    assert!(
        host.enrollment_dispatch(request, Arc::new(provider))
            .unwrap()
            == EnrollmentStoreOutcome::Verified
    );
    let _receipt = host.enrollment_finish(request).unwrap();
    host.configuration_enable(request).unwrap();
    assert!(configuration.is_enabled(ws.stable_identity()).unwrap());
    assert_eq!(unsafe { count(context) }, 1);
    assert_eq!(crate::kl_host_lock_sessions(owner), 0);
    let quick_provider =
        ProtectedKeychainProvider::new(registration::operation(owner, source).unwrap());
    let quick = host
        .unlock_source_quick(
            &vault_kdbx::KdbxCodec,
            source,
            journal.as_ref(),
            &quick_provider,
        )
        .unwrap_or_else(|_| panic!("synthetic quick authentication failed"));
    assert!(
        host.enrollment_prepare_persistent(
            EnrollmentBinding {
                source,
                token: quick,
                revision: 0
            },
            ws.stable_identity(),
            1,
            &super::tests::Entropy,
            journal.clone()
        )
        .is_err()
    );
    assert_eq!(crate::kl_host_lock_sessions(owner), 0);
    for injected in 1..=3 {
        unsafe { mode(context, injected) };
        let provider =
            ProtectedKeychainProvider::new(registration::operation(owner, source).unwrap());
        let result =
            host.unlock_source_quick(&vault_kdbx::KdbxCodec, source, journal.as_ref(), &provider);
        assert!(result.is_err());
        if injected == 1 {
            assert!(matches!(
                result,
                Err(QuickUnlockError::Platform(
                    QuickUnlockReadOutcome::Cancelled
                ))
            ));
        }
        assert!(configuration.is_enabled(ws.stable_identity()).unwrap());
        assert!(host.host_snapshot().unwrap().sessions.is_empty());
    }
    unsafe { mode(context, 0) };
    struct CancelKdf(u64, u64);
    impl vault_application::VaultCodec for CancelKdf {
        fn unlock(
            &self,
            _: &[u8],
            _: &str,
        ) -> Result<Box<dyn vault_application::VaultDocument>, vault_domain::CoreError> {
            Err(vault_domain::CoreError::Internal)
        }
        fn unlock_with_password_digest(
            &self,
            input: &[u8],
            digest: &[u8],
        ) -> Result<Box<dyn vault_application::VaultDocument>, vault_domain::CoreError> {
            assert_eq!(registration::kl_quick_platform_cancel(self.0, self.1), 0);
            vault_kdbx::KdbxCodec.unlock_with_password_digest(input, digest)
        }
    }
    let canceled = registration::operation(owner, source).unwrap();
    let provider = ProtectedKeychainProvider::new(canceled.clone());
    assert!(
        host.unlock_source_quick(
            &CancelKdf(owner, source),
            source,
            journal.as_ref(),
            &provider
        )
        .is_err()
    );
    assert!(host.host_snapshot().unwrap().sessions.is_empty());
    assert!(configuration.is_enabled(ws.stable_identity()).unwrap());
    // A fully framed wrong factor reaches the actual KDBX authenticator; this
    // alone (not user cancel/unavailability/framing failure) disables configuration.
    unsafe { mode(context, 4) };
    let provider = ProtectedKeychainProvider::new(registration::operation(owner, source).unwrap());
    assert!(matches!(
        host.unlock_source_quick(&vault_kdbx::KdbxCodec, source, journal.as_ref(), &provider),
        Err(QuickUnlockError::AuthenticationFailed(_))
    ));
    assert!(!configuration.is_enabled(ws.stable_identity()).unwrap());
    let deadline = Instant::now() + Duration::from_secs(5);
    while unsafe { count(context) } != 0 && Instant::now() < deadline {
        std::thread::sleep(Duration::from_millis(2));
    }
    assert_eq!(unsafe { count(context) }, 0);
    let fallback = host
        .unlock_source(
            &vault_kdbx::KdbxCodec,
            source,
            UnlockCredentials {
                password: Some("synthetic-joint-only"),
                keyfile: None,
            },
        )
        .unwrap();
    assert!(fallback.handle != 0);
    assert_eq!(crate::kl_host_destroy(owner), 0);
    assert!(workspace::get(owner, source).is_err());
    assert!(registration::operation(owner, source).is_err());
    unsafe { callbacks.release.unwrap()(context) };
}
