use super::*;
use crate::protected_keychain::{callbacks::KlProtectedKeychainCallbacks, registration, workspace};
use sha2::{Digest, Sha256};
use std::{
    ffi::c_void,
    fs::File,
    os::{fd::AsRawFd, unix::fs::PermissionsExt},
    sync::atomic::AtomicUsize,
    time::{Duration, Instant},
};
use vault_application::quick_unlock::{
    EnrollmentConfigurationPhase, EnrollmentConfigurationRecord, EnrollmentJournalPhase,
};
struct Os {
    locator: [u8; 64],
    owner: [u8; 32],
    deletes: AtomicUsize,
    fail: AtomicBool,
    fail_returned: AtomicBool,
    foreign: bool,
}
unsafe extern "C" fn retain(context: *mut c_void) {
    unsafe {
        Arc::increment_strong_count(context.cast::<Os>());
    }
}
unsafe extern "C" fn release(context: *mut c_void) {
    drop(unsafe { Arc::from_raw(context.cast::<Os>()) });
}
unsafe extern "C" fn operation(_: *mut c_void) -> *mut c_void {
    Box::into_raw(Box::new(AtomicBool::new(false))).cast()
}
unsafe extern "C" fn cancel(_: *mut c_void, op: *mut c_void) {
    unsafe { &*op.cast::<AtomicBool>() }.store(true, Ordering::SeqCst);
}
unsafe extern "C" fn release_operation(_: *mut c_void, op: *mut c_void) {
    drop(unsafe { Box::from_raw(op.cast::<AtomicBool>()) });
}
unsafe extern "C" fn add(
    _: *mut c_void,
    _: *mut c_void,
    _: *const u8,
    _: u64,
    _: *const u8,
    _: u64,
    _: *const u8,
    _: u64,
) -> i32 {
    -25291
}
unsafe extern "C" fn read_callback(
    _: *mut c_void,
    _: *mut c_void,
    _: *const u8,
    _: u64,
    _: *const u8,
    _: u64,
    _: *mut c_void,
    _: Option<unsafe extern "C" fn(*mut c_void, *const u8, u64)>,
) -> i32 {
    -25291
}
unsafe extern "C" fn delete(
    context: *mut c_void,
    locator: *const u8,
    l: u64,
    owner: *const u8,
    o: u64,
) -> i32 {
    let state = unsafe { &*context.cast::<Os>() };
    if l != 64 || o != 32 || locator.is_null() || owner.is_null() {
        return -50;
    }
    if unsafe { std::slice::from_raw_parts(locator, 64) } != state.locator
        || unsafe { std::slice::from_raw_parts(owner, 32) } != state.owner
    {
        return -25300;
    }
    state.deletes.fetch_add(1, Ordering::SeqCst);
    if state.foreign {
        return -25300;
    } // Exact owned item absent; foreign item stays.
    if state.fail.load(Ordering::SeqCst) {
        state.fail_returned.store(true, Ordering::SeqCst);
        -25291
    } else {
        0
    }
}
fn config(
    intent: vault_application::quick_unlock::EnrollmentIntent,
    enabled: bool,
) -> EnrollmentConfigurationRecord {
    let mut bytes = [0; 168];
    bytes[..8].copy_from_slice(b"KLCONF01");
    bytes[8] = if enabled { 2 } else { 1 };
    bytes[16..24].copy_from_slice(&1u64.to_le_bytes());
    bytes[24..32]
        .copy_from_slice(&(intent.credential_version() + u64::from(!enabled)).to_le_bytes());
    bytes[40..72].copy_from_slice(&intent.source().bytes());
    if enabled {
        bytes[72..104].copy_from_slice(&intent.record().identifier());
        bytes[104..136].copy_from_slice(&intent.ownership());
    }
    let hash = Sha256::digest(&bytes[..136]);
    bytes[136..].copy_from_slice(&hash);
    EnrollmentConfigurationRecord::decode(&bytes).unwrap()
}
#[test]
fn product_cold_admission_preserves_enabled_and_retires_intent_missing_disabled_with_retry() {
    for case in [
        "intent", "missing", "disabled", "revoking", "foreign", "enabled",
    ] {
        let root = tempfile::Builder::new()
            .prefix("keeplune-enrollment-process-")
            .tempdir()
            .unwrap();
        std::fs::set_permissions(root.path(), std::fs::Permissions::from_mode(0o700)).unwrap();
        let mut source_identity = [0; 32];
        getrandom::fill(&mut source_identity).unwrap();
        let source_hex: String = source_identity.iter().map(|b| format!("{b:02x}")).collect();
        let output = std::process::Command::new(std::env::current_exe().unwrap())
            .args([
                "--exact",
                "enrollment_namespace::tests::synthetic_process_exit_child",
                "--ignored",
                "--nocapture",
            ])
            .env(
                "KEEPLUNE_ENROLLMENT_SYNTHETIC_MARKER",
                "private-journal-process-exit-v1",
            )
            .env("KEEPLUNE_ENROLLMENT_SYNTHETIC_DIR", root.path())
            .env("KEEPLUNE_ENROLLMENT_SYNTHETIC_SOURCE", source_hex)
            .env(
                "KEEPLUNE_ENROLLMENT_SYNTHETIC_BOUNDARY",
                if case == "intent" {
                    "intent"
                } else {
                    "committed"
                },
            )
            .output()
            .unwrap();
        assert!(
            output.status.success(),
            "cold metadata child failed in {case}: status={:?}, stderr={}, stdout={}",
            output.status.code(),
            String::from_utf8_lossy(&output.stderr[..output.stderr.len().min(4096)]),
            String::from_utf8_lossy(&output.stdout[..output.stdout.len().min(4096)])
        );
        let final_path = std::fs::read_dir(root.path())
            .unwrap()
            .map(|v| v.unwrap().path())
            .find(|p| {
                p.file_name()
                    .unwrap()
                    .to_str()
                    .unwrap()
                    .starts_with("enroll-")
            })
            .unwrap();
        let evidence: Vec<_> = std::fs::read_dir(root.path())
            .unwrap()
            .map(|e| e.unwrap().path())
            .filter(|p| p.file_name().unwrap() != ".enrollment.lock")
            .map(|p| {
                let bytes = std::fs::read(&p).unwrap();
                (p, bytes)
            })
            .collect();
        let original = std::fs::read(&final_path).unwrap();
        let row =
            vault_application::quick_unlock::EnrollmentJournalRecord::decode(&original).unwrap();
        let intent = row.intent();
        assert!(
            row.phase()
                == if case == "intent" {
                    EnrollmentJournalPhase::Intent
                } else {
                    EnrollmentJournalPhase::Committed
                }
        );
        // Separate owned configuration directory: never place metadata in the journal.
        let cfg = tempfile::tempdir().unwrap();
        std::fs::set_permissions(cfg.path(), std::fs::Permissions::from_mode(0o700)).unwrap();
        if ["enabled", "disabled", "revoking"].contains(&case) {
            let mut record = config(intent, case == "enabled");
            if case == "revoking" {
                let mut bytes = config(intent, true).encode();
                bytes[8] = 3;
                bytes[32..40].copy_from_slice(&(intent.credential_version() + 1).to_le_bytes());
                let hash = Sha256::digest(&bytes[..136]);
                bytes[136..].copy_from_slice(&hash);
                record = EnrollmentConfigurationRecord::decode(&bytes).unwrap();
            }
            let name = format!(
                "config-{}.record",
                intent
                    .source()
                    .bytes()
                    .iter()
                    .map(|b| format!("{b:02x}"))
                    .collect::<String>()
            );
            let path = cfg.path().join(name);
            std::fs::write(&path, record.encode()).unwrap();
            std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o600)).unwrap();
        }
        let mut locator = [0; 64];
        locator[..32].copy_from_slice(&intent.source().bytes());
        locator[32..].copy_from_slice(&intent.record().identifier());
        let os = Arc::new(Os {
            locator,
            owner: Sha256::digest(crate::protected_keychain::metadata(intent)).into(),
            deletes: AtomicUsize::new(0),
            fail: AtomicBool::new(case == "intent"),
            fail_returned: AtomicBool::new(false),
            foreign: case == "foreign",
        });
        let context = Arc::as_ptr(&os).cast_mut().cast();
        let callbacks = KlProtectedKeychainCallbacks {
            version: 1,
            reserved: 0,
            context,
            retain: Some(retain),
            release: Some(release),
            operation_create: Some(operation),
            operation_cancel: Some(cancel),
            operation_release: Some(release_operation),
            add: Some(add),
            read: Some(read_callback),
            delete_owned: Some(delete),
        };
        let mut owner = 0;
        assert_eq!(unsafe { crate::kl_host_create(&mut owner) }, 0);
        let mut source = 0;
        assert_eq!(unsafe { crate::kl_source_create(owner, &mut source) }, 0);
        // Match the real openLocation order: refresh the encrypted read source
        // before acquiring a source-scoped OS capability. No vault is unlocked.
        let host = crate::host(owner).unwrap();
        let read = host.source_read_begin(source).unwrap();
        host.source_read_publish(read, b"synthetic-ciphertext")
            .unwrap();
        let jfd = File::open(root.path()).unwrap();
        let cfd = File::open(cfg.path()).unwrap();
        assert_eq!(
            unsafe {
                workspace::kl_quick_source_attach(
                    owner,
                    source,
                    intent.source().bytes().as_ptr(),
                    jfd.as_raw_fd(),
                    cfd.as_raw_fd(),
                )
            },
            0
        );
        assert_eq!(
            unsafe { registration::kl_quick_platform_register(owner, source, &callbacks) },
            0
        );
        let ws = workspace::ensure_cold_ready(owner, source).unwrap_or_else(|error| {
            panic!("cold admission failed in synthetic case {case}: {error:?}")
        });
        assert!(
            crate::host(owner)
                .unwrap()
                .host_snapshot()
                .unwrap()
                .sessions
                .is_empty()
        );
        if case == "enabled" {
            assert!(ws.configuration().is_enabled(intent.source()).unwrap());
            assert_eq!(os.deletes.load(Ordering::SeqCst), 0);
            assert_eq!(std::fs::read(&final_path).unwrap(), original);
            for (path, bytes) in &evidence {
                assert_eq!(std::fs::read(path).unwrap(), *bytes);
            }
            // Explicit synthetic teardown follows a genuine durable Disabled
            // proof; the preserved Enabled path above never deletes the item.
            let disabled = config(intent, false);
            let name = format!(
                "config-{}.record",
                intent
                    .source()
                    .bytes()
                    .iter()
                    .map(|b| format!("{b:02x}"))
                    .collect::<String>()
            );
            let path = cfg.path().join(name);
            std::fs::write(&path, disabled.encode()).unwrap();
            std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o600)).unwrap();
            let recovered = recover_enrollment_journal(
                ws.journal(),
                Arc::new(ProtectedKeychainProvider::new(
                    registration::operation(owner, source).unwrap(),
                )),
            )
            .unwrap();
            for record in recovered {
                ws.configuration().prepare_cold_enrollment(&record).unwrap();
                assert!(record.retry_cleanup().unwrap() == EnrollmentProgress::Removed);
            }
        } else {
            if case == "intent" {
                let deadline = Instant::now() + Duration::from_secs(3);
                while !os.fail_returned.load(Ordering::SeqCst) {
                    assert!(Instant::now() < deadline);
                    std::thread::yield_now();
                }
                assert!(final_path.exists());
                os.fail.store(false, Ordering::SeqCst);
            }
            let deadline = Instant::now() + Duration::from_secs(3);
            loop {
                match ws.journal().load() {
                    Ok(rows) if rows.is_empty() => break,
                    Ok(_) | Err(CoreError::Conflict) => (),
                    Err(error) => panic!("unexpected cold journal error: {error:?}"),
                }
                assert!(Instant::now() < deadline);
                match workspace::ensure_cold_ready(owner, source) {
                    Ok(_) | Err(CoreError::Conflict) => (),
                    Err(error) => panic!("unexpected cold admission error: {error:?}"),
                }
                std::thread::yield_now();
            }
            assert!(os.deletes.load(Ordering::SeqCst) > 0);
            assert!(!ws.configuration().is_enabled(intent.source()).unwrap());
            let row = ws
                .configuration()
                .current(intent.source())
                .unwrap()
                .unwrap();
            assert!(
                row.phase()
                    == if case == "revoking" {
                        EnrollmentConfigurationPhase::RevocationPending
                    } else {
                        EnrollmentConfigurationPhase::Disabled
                    }
            );
            assert!(
                row.credential_version()
                    .max(row.pending_version().unwrap_or(0))
                    > intent.credential_version()
            );
            if case == "foreign" {
                assert!(os.foreign);
            }
        }
        // Repeated source queries share admission, never re-register the same journal
        // records or delete a valid committed item because of stale staging.
        let deadline = Instant::now() + Duration::from_secs(3);
        loop {
            match workspace::ensure_cold_ready(owner, source) {
                Ok(_) => break,
                Err(CoreError::Conflict) => {
                    assert!(Instant::now() < deadline);
                    std::thread::yield_now();
                }
                Err(error) => panic!("repeat cold admission failed: {error:?}"),
            }
        }
        if case == "intent" {
            assert!(os.deletes.load(Ordering::SeqCst) >= 2);
        }
        assert_eq!(crate::kl_host_destroy(owner), 0);
    }
}

#[test]
fn product_query_retries_failed_live_cleanup_not_present_in_initial_cold_list() {
    use vault_application::quick_unlock::{
        EnrollmentBinding, EnrollmentCleanupOutcome, EnrollmentIntent, EnrollmentProvider,
        EnrollmentRecord, EnrollmentStoreOutcome,
    };
    use vault_application::{
        AuthenticationOrigin, QuickUnlockMaterial, UnlockCredentials, VaultCodec, VaultDocument,
    };
    struct Material(zeroize::Zeroizing<[u8; 32]>);
    impl QuickUnlockMaterial for Material {
        fn with_bytes(&self, f: &mut dyn FnMut(&[u8])) {
            f(self.0.as_ref());
        }
    }
    struct Document(Option<Box<dyn QuickUnlockMaterial>>);
    impl VaultDocument for Document {
        fn authentication_origin(&self) -> AuthenticationOrigin {
            AuthenticationOrigin::MasterPassword
        }
        fn take_quick_unlock_material(&mut self) -> Option<Box<dyn QuickUnlockMaterial>> {
            self.0.take()
        }
        fn format_restrictions(&self) -> Vec<vault_domain::ReadOnlyReason> {
            vec![vault_domain::ReadOnlyReason::FormatNotFullyValidated]
        }
        fn page(
            &self,
            _: u64,
            _: u32,
        ) -> Result<(u64, Vec<vault_domain::EntrySummary>), CoreError> {
            Ok((0, vec![]))
        }
    }
    struct Codec;
    impl VaultCodec for Codec {
        fn unlock(&self, _: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
            Ok(Box::new(Document(Some(Box::new(Material(
                zeroize::Zeroizing::new([17; 32]),
            ))))))
        }
    }
    struct Entropy;
    impl vault_application::password::PasswordEntropy for Entropy {
        fn fill(&self, bytes: &mut [u8]) -> Result<(), CoreError> {
            getrandom::fill(bytes).map_err(|_| CoreError::Internal)
        }
    }
    struct Live {
        present: AtomicBool,
        fail: AtomicBool,
        removes: AtomicUsize,
    }
    impl EnrollmentProvider for Live {
        fn store_and_verify(
            &self,
            _: EnrollmentRecord,
            _: &dyn QuickUnlockMaterial,
        ) -> EnrollmentStoreOutcome {
            panic!("persistent test only")
        }
        fn remove(&self, _: EnrollmentRecord) -> EnrollmentCleanupOutcome {
            panic!("persistent test only")
        }
        fn store_and_verify_persistent(
            &self,
            _: EnrollmentIntent,
            material: &dyn QuickUnlockMaterial,
        ) -> EnrollmentStoreOutcome {
            material.with_bytes(&mut |bytes| assert_eq!(bytes.len(), 32));
            self.present.store(true, Ordering::SeqCst);
            EnrollmentStoreOutcome::Verified
        }
        fn remove_persistent(&self, _: EnrollmentIntent) -> EnrollmentCleanupOutcome {
            self.removes.fetch_add(1, Ordering::SeqCst);
            if self.fail.load(Ordering::SeqCst) {
                return EnrollmentCleanupOutcome::Uncertain;
            }
            self.present.store(false, Ordering::SeqCst);
            EnrollmentCleanupOutcome::Removed
        }
    }
    let journal_dir = tempfile::tempdir().unwrap();
    let config_dir = tempfile::tempdir().unwrap();
    for dir in [&journal_dir, &config_dir] {
        std::fs::set_permissions(dir.path(), std::fs::Permissions::from_mode(0o700)).unwrap();
    }
    let jfd = File::open(journal_dir.path()).unwrap();
    let cfd = File::open(config_dir.path()).unwrap();
    let mut owner = 0;
    assert_eq!(unsafe { crate::kl_host_create(&mut owner) }, 0);
    let mut source = 0;
    assert_eq!(unsafe { crate::kl_source_create(owner, &mut source) }, 0);
    let host = crate::host(owner).unwrap();
    let read = host.source_read_begin(source).unwrap();
    host.source_read_publish(read, b"synthetic-only").unwrap();
    let mut stable = [0; 32];
    getrandom::fill(&mut stable).unwrap();
    assert_eq!(
        unsafe {
            workspace::kl_quick_source_attach(
                owner,
                source,
                stable.as_ptr(),
                jfd.as_raw_fd(),
                cfd.as_raw_fd(),
            )
        },
        0
    );
    let os = Arc::new(Os {
        locator: [0; 64],
        owner: [0; 32],
        deletes: AtomicUsize::new(0),
        fail: AtomicBool::new(false),
        fail_returned: AtomicBool::new(false),
        foreign: false,
    });
    let callbacks = KlProtectedKeychainCallbacks {
        version: 1,
        reserved: 0,
        context: Arc::as_ptr(&os).cast_mut().cast(),
        retain: Some(retain),
        release: Some(release),
        operation_create: Some(operation),
        operation_cancel: Some(cancel),
        operation_release: Some(release_operation),
        add: Some(add),
        read: Some(read_callback),
        delete_owned: Some(delete),
    };
    assert_eq!(
        unsafe { registration::kl_quick_platform_register(owner, source, &callbacks) },
        0
    );
    let ws = workspace::ensure_cold_ready(owner, source).unwrap();
    assert!(ws.journal().load().unwrap().is_empty());
    let deadline = Instant::now() + Duration::from_secs(3);
    while MAINTENANCE_RUNNING.load(Ordering::SeqCst) {
        assert!(Instant::now() < deadline);
        std::thread::yield_now();
    }
    let token = host
        .unlock_source(
            &Codec,
            source,
            UnlockCredentials {
                password: Some("synthetic-only"),
                keyfile: None,
            },
        )
        .unwrap();
    let request = host
        .enrollment_prepare_persistent(
            EnrollmentBinding {
                source,
                token,
                revision: 0,
            },
            ws.stable_identity(),
            1,
            &Entropy,
            ws.journal(),
        )
        .unwrap();
    let live = Arc::new(Live {
        present: AtomicBool::new(false),
        fail: AtomicBool::new(true),
        removes: AtomicUsize::new(0),
    });
    host.enrollment_dispatch(request, live.clone()).unwrap();
    host.enrollment_finish(request).unwrap();
    host.configuration_enable(request).unwrap();
    host.configuration_disable(source, token).unwrap();
    let deadline = Instant::now() + Duration::from_secs(3);
    while host.enrollment_progress(request).unwrap() != EnrollmentProgress::CleanupRequired {
        assert!(Instant::now() < deadline);
        std::thread::yield_now();
    }
    assert!(live.present.load(Ordering::SeqCst));
    assert!(!ws.journal().load().unwrap().is_empty());
    let failed = live.removes.load(Ordering::SeqCst);
    assert!(failed > 0);
    live.fail.store(false, Ordering::SeqCst);
    let deadline = Instant::now() + Duration::from_secs(3);
    loop {
        // Core prunes a Removed request at its next state observation. Both
        // observations mean this known request is retired; prove OS/journal
        // absence below rather than requiring a transient handle to survive.
        match host.enrollment_progress(request) {
            Ok(EnrollmentProgress::Removed) | Err(CoreError::InvalidHandle) => break,
            Ok(_) => {}
            Err(error) => panic!("synthetic cleanup progress: {error:?}"),
        }
        assert!(Instant::now() < deadline);
        workspace::ensure_cold_ready(owner, source).unwrap();
        std::thread::yield_now();
    }
    assert!(!live.present.load(Ordering::SeqCst));
    assert!(live.removes.load(Ordering::SeqCst) > failed);
    assert!(ws.journal().load().unwrap().is_empty());
    assert_eq!(crate::kl_host_destroy(owner), 0);
}
