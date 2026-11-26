use super::*;
use std::{
    fs::File,
    os::{fd::AsFd, unix::fs::PermissionsExt},
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering},
    },
};
use vault_application::quick_unlock::*;
use vault_application::{
    AuthenticationOrigin, CoreHost, QuickUnlockMaterial, UnlockCredentials, VaultCodec,
    VaultDocument,
};
use vault_domain::{CoreError, EntrySummary, ReadOnlyReason};
use vault_storage::{
    authorized::{NamespaceFence, NamespaceMutation},
    quick_unlock::FileEnrollmentJournal,
};

struct Fence(AtomicBool);
impl NamespaceFence for Fence {
    fn check(&self) -> io::Result<()> {
        Ok(())
    }
    fn publish(&self, mutation: NamespaceMutation<'_>) -> io::Result<()> {
        mutation.execute()?;
        if self.0.swap(false, Ordering::SeqCst) {
            Err(io::ErrorKind::Interrupted.into())
        } else {
            Ok(())
        }
    }
}
struct Journal {
    file: File,
    fence: Fence,
    fail_commit: AtomicBool,
}
impl EnrollmentJournal for Journal {
    fn persist(
        &self,
        row: EnrollmentJournalRecord,
        publication: &EnrollmentJournalPublication<'_>,
    ) -> Result<(), CoreError> {
        if row.phase() == EnrollmentJournalPhase::Committed
            && self.fail_commit.swap(false, Ordering::SeqCst)
        {
            self.fence.0.store(true, Ordering::SeqCst);
        }
        FileEnrollmentJournal::with_namespace(
            self.file.as_fd(),
            &self.fence,
            &MacEnrollmentNamespace,
        )?
        .persist(row, publication)
    }
    fn load(&self) -> Result<Vec<EnrollmentJournalRecord>, CoreError> {
        FileEnrollmentJournal::with_namespace(
            self.file.as_fd(),
            &self.fence,
            &MacEnrollmentNamespace,
        )?
        .load()
    }
}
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
    fn format_restrictions(&self) -> Vec<ReadOnlyReason> {
        vec![ReadOnlyReason::FormatNotFullyValidated]
    }
    fn page(&self, _: u64, _: u32) -> Result<(u64, Vec<EntrySummary>), CoreError> {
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
struct Provider;
impl EnrollmentProvider for Provider {
    fn store_and_verify(
        &self,
        _: EnrollmentRecord,
        _: &dyn QuickUnlockMaterial,
    ) -> EnrollmentStoreOutcome {
        EnrollmentStoreOutcome::Uncertain
    }
    fn remove(&self, _: EnrollmentRecord) -> EnrollmentCleanupOutcome {
        EnrollmentCleanupOutcome::Uncertain
    }
    fn store_and_verify_persistent(
        &self,
        _: EnrollmentIntent,
        material: &dyn QuickUnlockMaterial,
    ) -> EnrollmentStoreOutcome {
        material.with_bytes(&mut |v| assert_eq!(v, &[17; 32]));
        EnrollmentStoreOutcome::Verified
    }
    fn remove_persistent(&self, _: EnrollmentIntent) -> EnrollmentCleanupOutcome {
        EnrollmentCleanupOutcome::Removed
    }
}

// Trusted metadata-only fake for tests whose subject is the real journal IO.
// No configuration publication is exercised or bypassed by this fixture.
struct JournalPreauthConfiguration;
impl EnrollmentConfigurationStore for JournalPreauthConfiguration {
    fn load(&self) -> Result<Vec<EnrollmentConfigurationRecord>, CoreError> {
        Ok(vec![])
    }
    fn persist(
        &self,
        _: Option<EnrollmentConfigurationRecord>,
        _: EnrollmentConfigurationRecord,
        _: &EnrollmentConfigurationPublication<'_>,
    ) -> Result<(), CoreError> {
        panic!("journal-only fixture must not publish configuration")
    }
}
fn attach_journal_preauth(
    host: &CoreHost,
    source: u64,
) -> (EnrollmentSourceIdentity, Arc<EnrollmentConfigurationOwner>) {
    let identity = if let Ok(value) = std::env::var("KEEPLUNE_ENROLLMENT_SYNTHETIC_SOURCE") {
        // Only the exact ignored synthetic child receives this optional public
        // identity, allowing concurrent parent acceptance tests to stay isolated.
        assert_eq!(
            std::env::var("KEEPLUNE_ENROLLMENT_SYNTHETIC_MARKER").as_deref(),
            Ok("private-journal-process-exit-v1")
        );
        assert_eq!(value.len(), 64);
        let mut bytes = [0; 32];
        for (index, slot) in bytes.iter_mut().enumerate() {
            *slot = u8::from_str_radix(&value[index * 2..index * 2 + 2], 16).unwrap();
        }
        bytes
    } else {
        [81; 32]
    };
    let stable = EnrollmentSourceIdentity::new(identity).unwrap();
    let owner = EnrollmentConfigurationOwner::load(Arc::new(JournalPreauthConfiguration)).unwrap();
    host.attach_enrollment_configuration(source, stable, owner.clone())
        .unwrap();
    (stable, owner)
}
#[test]
fn mac_real_namespace_persistent_lifecycle_and_lost_publication_ack() {
    let dir = tempfile::tempdir().unwrap();
    std::fs::set_permissions(dir.path(), std::fs::Permissions::from_mode(0o700)).unwrap();
    let journal = Arc::new(Journal {
        file: File::open(dir.path()).unwrap(),
        fence: Fence(AtomicBool::new(false)),
        fail_commit: AtomicBool::new(false),
    });
    let host = CoreHost::default();
    let source = host.source_create().unwrap();
    let read = host.source_read_begin(source).unwrap();
    host.source_read_publish(read, b"synthetic-ciphertext")
        .unwrap();
    let (stable, owner) = attach_journal_preauth(&host, source);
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
    host.bind_enrollment_configuration(source, token, stable, owner)
        .unwrap();
    let request = host
        .enrollment_prepare_persistent(
            EnrollmentBinding {
                source,
                token,
                revision: 0,
            },
            stable,
            1,
            &Entropy,
            journal.clone(),
        )
        .unwrap();
    host.enrollment_dispatch(request, Arc::new(Provider))
        .unwrap();
    assert!(journal.load().unwrap()[0].phase() == EnrollmentJournalPhase::Intent);
    journal.fail_commit.store(true, Ordering::SeqCst);
    assert!(host.enrollment_finish(request).is_err());
    // Fresh borrowed adapter cold-reads published truth despite the lost ACK.
    assert!(journal.load().unwrap()[0].phase() == EnrollmentJournalPhase::Committed);
    let receipt = host.enrollment_finish(request).unwrap();
    host.enrollment_retire(&receipt).unwrap();
    let deadline = std::time::Instant::now() + std::time::Duration::from_secs(3);
    while host.enrollment_progress(request).unwrap() != EnrollmentProgress::Removed {
        assert!(std::time::Instant::now() < deadline);
        std::thread::yield_now();
    }
    assert!(journal.load().unwrap().is_empty());
    assert_eq!(std::fs::read_dir(dir.path()).unwrap().count(), 1);
}
#[test]
fn mac_no_replace_preserves_foreign_and_swap_preserves_both_objects() {
    let dir = tempfile::tempdir().unwrap();
    let file = File::open(dir.path()).unwrap();
    std::fs::write(dir.path().join("candidate"), b"owned").unwrap();
    std::fs::write(dir.path().join("final"), b"foreign").unwrap();
    assert!(
        MacEnrollmentNamespace
            .rename(file.as_fd(), "candidate", "final", true)
            .is_err()
    );
    assert_eq!(std::fs::read(dir.path().join("final")).unwrap(), b"foreign");
    MacEnrollmentNamespace
        .rename(file.as_fd(), "candidate", "final", false)
        .unwrap();
    assert_eq!(
        std::fs::read(dir.path().join("candidate")).unwrap(),
        b"foreign"
    );
    assert_eq!(std::fs::read(dir.path().join("final")).unwrap(), b"owned");
    assert!(
        MacEnrollmentNamespace
            .rename(file.as_fd(), "../escape", "final", true)
            .is_err()
    );
}

#[test]
fn mac_cold_final_committed_dominates_partial_stage_and_foreign_identity_is_rejected() {
    let dir = tempfile::tempdir().unwrap();
    std::fs::set_permissions(dir.path(), std::fs::Permissions::from_mode(0o700)).unwrap();
    let file = File::open(dir.path()).unwrap();
    let fence = Fence(AtomicBool::new(false));
    let journal =
        FileEnrollmentJournal::with_namespace(file.as_fd(), &fence, &MacEnrollmentNamespace)
            .unwrap();
    let committed = row(1, 2);
    let final_name = format!("enroll-{}.journal", hex([2; 32]));
    let stage_name = format!(
        "stage-{}-{}-{}-0000000000000001.candidate",
        hex([2; 32]),
        hex([1; 32]),
        hex([3; 32])
    );
    put(dir.path(), &final_name, &committed.encode());
    put(dir.path(), &stage_name, &row(1, 1).encode()[..65]);
    assert!(journal.load().unwrap()[0].phase() == EnrollmentJournalPhase::Committed);
    // Full foreign intent under the same record cannot be merged or removed.
    put(dir.path(), &final_name, &row(9, 2).encode());
    assert!(matches!(journal.load(), Err(CoreError::Conflict)));
    assert_eq!(
        std::fs::read(dir.path().join(&final_name)).unwrap(),
        row(9, 2).encode()
    );
    assert!(dir.path().join(stage_name).exists());
}

use sha2::{Digest, Sha256};
fn row(source: u8, phase: u8) -> EnrollmentJournalRecord {
    let mut bytes = [0; JOURNAL_RECORD_BYTES];
    bytes[..8].copy_from_slice(b"KLENRL01");
    bytes[8] = phase;
    bytes[16..48].fill(source);
    bytes[48..80].fill(2);
    bytes[80..112].fill(3);
    bytes[112..120].copy_from_slice(&1u64.to_le_bytes());
    let digest = Sha256::digest(&bytes[..120]);
    bytes[120..].copy_from_slice(&digest);
    EnrollmentJournalRecord::decode(&bytes).unwrap()
}
fn hex(bytes: [u8; 32]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}
fn put(dir: &std::path::Path, name: &str, bytes: &[u8]) {
    std::fs::write(dir.join(name), bytes).unwrap();
    std::fs::set_permissions(dir.join(name), std::fs::Permissions::from_mode(0o600)).unwrap();
}

#[test]
fn mac_cold_load_rejects_unsafe_objects_without_altering_evidence() {
    use std::os::unix::fs::{MetadataExt, symlink};
    for case in [
        "unknown",
        "symlink",
        "hardlink",
        "public-file",
        "public-directory",
        "corrupt",
        "oversized",
    ] {
        let dir = tempfile::tempdir().unwrap();
        std::fs::set_permissions(dir.path(), std::fs::Permissions::from_mode(0o700)).unwrap();
        let external = tempfile::tempdir().unwrap();
        let file = File::open(dir.path()).unwrap();
        let fence = Fence(AtomicBool::new(false));
        let journal =
            FileEnrollmentJournal::with_namespace(file.as_fd(), &fence, &MacEnrollmentNamespace)
                .unwrap();
        let name = format!("enroll-{}.journal", hex([2; 32]));
        let path = dir.path().join(&name);
        let mut bytes = row(1, 2).encode().to_vec();
        match case {
            "unknown" => put(dir.path(), "unknown", &bytes),
            "symlink" => {
                // Separate owned tempdir; verify no traversal or mutation.
                put(external.path(), "target", &bytes);
                symlink(external.path().join("target"), &path).unwrap();
            }
            "hardlink" => {
                put(dir.path(), &name, &bytes);
                std::fs::hard_link(&path, external.path().join("alias")).unwrap();
            }
            "public-file" => {
                put(dir.path(), &name, &bytes);
                std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o644)).unwrap();
            }
            "public-directory" => {
                put(dir.path(), &name, &bytes);
                std::fs::set_permissions(dir.path(), std::fs::Permissions::from_mode(0o755))
                    .unwrap();
            }
            "corrupt" => {
                bytes[120] ^= 1;
                put(dir.path(), &name, &bytes);
            }
            "oversized" => {
                bytes.push(0);
                put(dir.path(), &name, &bytes);
            }
            _ => unreachable!(),
        }
        let evidence_path = if case == "unknown" {
            dir.path().join("unknown")
        } else if case == "symlink" {
            external.path().join("target")
        } else {
            path.clone()
        };
        let before = std::fs::read(&evidence_path).unwrap();
        let inode = std::fs::metadata(&evidence_path).unwrap().ino();
        assert!(journal.load().is_err(), "case {case}");
        assert_eq!(
            std::fs::read(&evidence_path).unwrap(),
            before,
            "case {case}"
        );
        assert_eq!(
            std::fs::metadata(&evidence_path).unwrap().ino(),
            inode,
            "case {case}"
        );
        if case == "symlink" {
            assert!(
                std::fs::symlink_metadata(&path)
                    .unwrap()
                    .file_type()
                    .is_symlink()
            );
        }
        if case == "hardlink" {
            assert_eq!(std::fs::metadata(&path).unwrap().nlink(), 2);
        }
    }
}

// These hooks exist only in this cfg(test) module. No product environment switch.
struct ExitFence {
    boundary: String,
    committing: AtomicBool,
}
impl NamespaceFence for ExitFence {
    fn check(&self) -> io::Result<()> {
        Ok(())
    }
    fn publish(&self, mutation: NamespaceMutation<'_>) -> io::Result<()> {
        if self.boundary == "staging" {
            std::process::exit(0);
        }
        mutation.execute()?;
        if self.boundary == "committed" && self.committing.load(Ordering::SeqCst) {
            // Exit after real atomic exchange, before adapter cleanup/Drop.
            std::process::exit(0);
        }
        Ok(())
    }
}
struct ExitJournal {
    file: File,
    fence: ExitFence,
}
impl EnrollmentJournal for ExitJournal {
    fn persist(
        &self,
        row: EnrollmentJournalRecord,
        publication: &EnrollmentJournalPublication<'_>,
    ) -> Result<(), CoreError> {
        self.fence.committing.store(
            row.phase() == EnrollmentJournalPhase::Committed,
            Ordering::SeqCst,
        );
        FileEnrollmentJournal::with_namespace(
            self.file.as_fd(),
            &self.fence,
            &MacEnrollmentNamespace,
        )?
        .persist(row, publication)
    }
    fn load(&self) -> Result<Vec<EnrollmentJournalRecord>, CoreError> {
        FileEnrollmentJournal::with_namespace(
            self.file.as_fd(),
            &self.fence,
            &MacEnrollmentNamespace,
        )?
        .load()
    }
}
#[test]
#[ignore = "only invoked by the parent process-termination acceptance test"]
fn synthetic_process_exit_child() {
    assert_eq!(
        std::env::var("KEEPLUNE_ENROLLMENT_SYNTHETIC_MARKER").unwrap(),
        "private-journal-process-exit-v1"
    );
    let path =
        std::path::PathBuf::from(std::env::var_os("KEEPLUNE_ENROLLMENT_SYNTHETIC_DIR").unwrap());
    assert!(
        path.file_name()
            .unwrap()
            .to_str()
            .unwrap()
            .starts_with("keeplune-enrollment-process-")
    );
    let boundary = std::env::var("KEEPLUNE_ENROLLMENT_SYNTHETIC_BOUNDARY").unwrap();
    assert!(["intent", "staging", "committed"].contains(&boundary.as_str()));
    assert_eq!(std::fs::read_dir(&path).unwrap().count(), 0);
    let journal = Arc::new(ExitJournal {
        file: File::open(&path).unwrap(),
        fence: ExitFence {
            boundary: boundary.clone(),
            committing: AtomicBool::new(false),
        },
    });
    let host = CoreHost::default();
    let source = host.source_create().unwrap();
    let read = host.source_read_begin(source).unwrap();
    host.source_read_publish(read, b"synthetic-ciphertext")
        .unwrap();
    let (stable, owner) = attach_journal_preauth(&host, source);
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
    host.bind_enrollment_configuration(source, token, stable, owner)
        .unwrap();
    let request = host
        .enrollment_prepare_persistent(
            EnrollmentBinding {
                source,
                token,
                revision: 0,
            },
            stable,
            1,
            &Entropy,
            journal.clone(),
        )
        .unwrap();
    host.enrollment_dispatch(request, Arc::new(Provider))
        .unwrap();
    if boundary == "intent" {
        assert!(journal.load().unwrap()[0].phase() == EnrollmentJournalPhase::Intent);
        std::process::exit(0);
    }
    host.enrollment_finish(request).unwrap();
    panic!("requested process-exit boundary was not reached");
}

#[test]
fn mac_cross_process_exit_reconstructs_only_exact_metadata_ownership() {
    use std::sync::atomic::AtomicUsize;
    struct ColdProvider(AtomicUsize, EnrollmentIntent);
    impl EnrollmentProvider for ColdProvider {
        fn store_and_verify(
            &self,
            _: EnrollmentRecord,
            _: &dyn QuickUnlockMaterial,
        ) -> EnrollmentStoreOutcome {
            panic!("cold load cannot authenticate")
        }
        fn remove(&self, _: EnrollmentRecord) -> EnrollmentCleanupOutcome {
            panic!("persistent exact intent required")
        }
        fn store_and_verify_persistent(
            &self,
            _: EnrollmentIntent,
            _: &dyn QuickUnlockMaterial,
        ) -> EnrollmentStoreOutcome {
            panic!("cold load cannot authenticate")
        }
        fn remove_persistent(&self, intent: EnrollmentIntent) -> EnrollmentCleanupOutcome {
            assert!(intent == self.1);
            assert!(intent.source().bytes() == [81; 32]);
            assert_eq!(intent.credential_version(), 1);
            self.0.fetch_add(1, Ordering::SeqCst);
            EnrollmentCleanupOutcome::Removed
        }
    }
    for boundary in ["intent", "staging", "committed"] {
        let dir = tempfile::Builder::new()
            .prefix("keeplune-enrollment-process-")
            .tempdir()
            .unwrap();
        std::fs::set_permissions(dir.path(), std::fs::Permissions::from_mode(0o700)).unwrap();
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
            .env("KEEPLUNE_ENROLLMENT_SYNTHETIC_DIR", dir.path())
            .env("KEEPLUNE_ENROLLMENT_SYNTHETIC_BOUNDARY", boundary)
            .output()
            .unwrap();
        assert!(
            output.status.success(),
            "child {boundary} failed: {}",
            String::from_utf8_lossy(&output.stderr)
        );
        // Assert exact real artifacts, preventing an unmatched --exact filter
        // (which otherwise exits successfully with zero tests) from passing.
        let artifacts: Vec<_> = std::fs::read_dir(dir.path())
            .unwrap()
            .map(|e| e.unwrap().path())
            .filter(|p| p.file_name().unwrap() != ".enrollment.lock")
            .collect();
        assert_eq!(artifacts.len(), if boundary == "committed" { 2 } else { 1 });
        let before: Vec<_> = artifacts
            .iter()
            .map(|p| (p.clone(), std::fs::read(p).unwrap()))
            .collect();
        for (_, bytes) in &before {
            assert_eq!(bytes.len(), JOURNAL_RECORD_BYTES);
            EnrollmentJournalRecord::decode(bytes).unwrap();
        }
        assert_eq!(
            artifacts
                .iter()
                .filter(|p| p
                    .file_name()
                    .unwrap()
                    .to_str()
                    .unwrap()
                    .starts_with("stage-"))
                .count(),
            usize::from(boundary != "intent")
        );
        let journal = Arc::new(Journal {
            file: File::open(dir.path()).unwrap(),
            fence: Fence(AtomicBool::new(false)),
            fail_commit: AtomicBool::new(false),
        });
        let rows = journal.load().unwrap();
        assert_eq!(rows.len(), 1);
        let expected = rows[0].intent();
        assert!(
            rows[0].phase()
                == if boundary == "committed" {
                    EnrollmentJournalPhase::Committed
                } else {
                    EnrollmentJournalPhase::Intent
                }
        );
        let provider = Arc::new(ColdProvider(AtomicUsize::new(0), expected));
        let recovered = recover_enrollment_journal(journal.clone(), provider.clone()).unwrap();
        assert_eq!(recovered.len(), 1);
        assert!(recovered[0].intent() == expected);
        for (path, bytes) in &before {
            assert_eq!(std::fs::read(path).unwrap(), *bytes);
        }
        if boundary == "committed" {
            assert!(recovered[0].journal_phase() == EnrollmentJournalPhase::Committed);
            assert!(recovered[0].retry_cleanup().unwrap() == EnrollmentProgress::Transferred);
            assert_eq!(provider.0.load(Ordering::SeqCst), 0);
            for (path, bytes) in before {
                assert_eq!(std::fs::read(path).unwrap(), bytes);
            }
        } else {
            assert!(recovered[0].journal_phase() == EnrollmentJournalPhase::Intent);
            assert!(recovered[0].retry_cleanup().unwrap() == EnrollmentProgress::Removed);
            assert_eq!(provider.0.load(Ordering::SeqCst), 1);
            assert!(journal.load().unwrap().is_empty());
        }
    }
}

fn configuration_row(
    phase: u8,
    epoch: u64,
    version: u64,
    pending: u64,
) -> EnrollmentConfigurationRecord {
    use sha2::{Digest, Sha256};
    let mut bytes = [0; 168];
    bytes[..8].copy_from_slice(b"KLCONF01");
    bytes[8] = phase;
    bytes[16..24].copy_from_slice(&epoch.to_le_bytes());
    bytes[24..32].copy_from_slice(&version.to_le_bytes());
    bytes[32..40].copy_from_slice(&pending.to_le_bytes());
    bytes[40..72].fill(81);
    if phase != 1 {
        bytes[72..104].fill(82);
        bytes[104..136].fill(83);
    }
    let digest = Sha256::digest(&bytes[..136]);
    bytes[136..].copy_from_slice(&digest);
    EnrollmentConfigurationRecord::decode(&bytes).unwrap()
}
#[test]
fn mac_configuration_cold_final_is_authoritative_and_candidates_never_enable() {
    use sha2::{Digest, Sha256};
    use vault_storage::quick_unlock::configuration::FileEnrollmentConfiguration;
    let dir = tempfile::tempdir().unwrap();
    std::fs::set_permissions(dir.path(), std::fs::Permissions::from_mode(0o700)).unwrap();
    let file = File::open(dir.path()).unwrap();
    let fence = Fence(AtomicBool::new(false));
    let store =
        FileEnrollmentConfiguration::with_namespace(file.as_fd(), &fence, &MacEnrollmentNamespace)
            .unwrap();
    let disabled = configuration_row(1, 1, 1, 0);
    let enabled = configuration_row(2, 2, 1, 0);
    let expected: [u8; 32] = Sha256::digest(disabled.encode()).into();
    let next: [u8; 32] = Sha256::digest(enabled.encode()).into();
    let candidate = format!(
        "configstage-{}-{}-{}.candidate",
        hex([81; 32]),
        hex(expected),
        hex(next)
    );
    put(dir.path(), &candidate, &enabled.encode());
    assert!(store.load().unwrap().is_empty());
    let name = format!("config-{}.record", hex([81; 32]));
    put(dir.path(), &name, &disabled.encode());
    assert!(store.load().unwrap() == vec![disabled]);
    put(dir.path(), &name, &enabled.encode());
    put(dir.path(), &candidate, &disabled.encode());
    assert!(store.load().unwrap() == vec![enabled]);
    let revoking = configuration_row(3, 3, 1, 2);
    put(dir.path(), &name, &revoking.encode());
    assert!(store.load().unwrap() == vec![revoking]);
}

struct ConfigurationDisk {
    calls: std::sync::atomic::AtomicUsize,
    file: File,
    fence: Fence,
    fail_next: AtomicBool,
}
impl EnrollmentConfigurationStore for ConfigurationDisk {
    fn with_non_active_enrollment(
        &self,
        intent: EnrollmentIntent,
        publication: &EnrollmentRetirementPublication<'_>,
    ) -> Result<(), CoreError> {
        vault_storage::quick_unlock::configuration::FileEnrollmentConfiguration::with_namespace(
            self.file.as_fd(),
            &self.fence,
            &MacEnrollmentNamespace,
        )?
        .with_non_active_enrollment(intent, publication)
    }

    fn with_exact_current(
        &self,
        expected: EnrollmentConfigurationRecord,
        publication: &QuickUnlockConfigurationPublication<'_>,
    ) -> Result<vault_application::SessionToken, CoreError> {
        vault_storage::quick_unlock::configuration::FileEnrollmentConfiguration::with_namespace(
            self.file.as_fd(),
            &self.fence,
            &MacEnrollmentNamespace,
        )?
        .with_exact_current(expected, publication)
    }

    fn load(&self) -> Result<Vec<EnrollmentConfigurationRecord>, CoreError> {
        vault_storage::quick_unlock::configuration::FileEnrollmentConfiguration::with_namespace(
            self.file.as_fd(),
            &self.fence,
            &MacEnrollmentNamespace,
        )?
        .load()
    }
    fn persist(
        &self,
        expected: Option<EnrollmentConfigurationRecord>,
        next: EnrollmentConfigurationRecord,
        publication: &EnrollmentConfigurationPublication<'_>,
    ) -> Result<(), CoreError> {
        self.calls.fetch_add(1, Ordering::SeqCst);
        if self.fail_next.swap(false, Ordering::SeqCst) {
            self.fence.0.store(true, Ordering::SeqCst);
        }
        vault_storage::quick_unlock::configuration::FileEnrollmentConfiguration::with_namespace(
            self.file.as_fd(),
            &self.fence,
            &MacEnrollmentNamespace,
        )?
        .persist(expected, next, publication)
    }
}

fn configured_host(
    store: Arc<dyn EnrollmentConfigurationStore>,
) -> (
    CoreHost,
    u64,
    vault_application::SessionToken,
    Arc<EnrollmentConfigurationOwner>,
    EnrollmentSourceIdentity,
) {
    let host = CoreHost::default();
    let source = host.source_create().unwrap();
    let read = host.source_read_begin(source).unwrap();
    host.source_read_publish(read, b"synthetic-ciphertext")
        .unwrap();
    let owner = EnrollmentConfigurationOwner::load(store).unwrap();
    let mut id = [0; 32];
    getrandom::fill(&mut id).unwrap();
    let stable = EnrollmentSourceIdentity::new(id).unwrap();
    host.attach_enrollment_configuration(source, stable, owner.clone())
        .unwrap();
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
    host.bind_enrollment_configuration(source, token, stable, owner.clone())
        .unwrap();
    (host, source, token, owner, stable)
}
#[test]
fn mac_configuration_real_owner_lifecycle_ack_loss_and_foreign_cas() {
    let dir = tempfile::tempdir().unwrap();
    std::fs::set_permissions(dir.path(), std::fs::Permissions::from_mode(0o700)).unwrap();
    let disk = Arc::new(ConfigurationDisk {
        file: File::open(dir.path()).unwrap(),
        fence: Fence(AtomicBool::new(false)),
        fail_next: AtomicBool::new(false),
        calls: std::sync::atomic::AtomicUsize::new(0),
    });
    let (host, source, token, owner, stable) = configured_host(disk.clone());
    let disabled = host.configuration_disable(source, token).unwrap();
    assert!(disabled.phase() == EnrollmentConfigurationPhase::Disabled);
    let journal_dir = tempfile::tempdir().unwrap();
    std::fs::set_permissions(journal_dir.path(), std::fs::Permissions::from_mode(0o700)).unwrap();
    let journal = Arc::new(Journal {
        file: File::open(journal_dir.path()).unwrap(),
        fence: Fence(AtomicBool::new(false)),
        fail_commit: AtomicBool::new(false),
    });
    let request = host
        .enrollment_prepare_persistent(
            EnrollmentBinding {
                source,
                token,
                revision: 0,
            },
            stable,
            disabled.credential_version(),
            &Entropy,
            journal.clone(),
        )
        .unwrap();
    host.enrollment_dispatch(request, Arc::new(Provider))
        .unwrap();
    host.enrollment_finish(request).unwrap();
    disk.fail_next.store(true, Ordering::SeqCst);
    assert!(host.configuration_enable(request).is_err());
    assert!(disk.load().unwrap()[0].phase() == EnrollmentConfigurationPhase::Enabled);
    let calls = disk.calls.load(Ordering::SeqCst);
    let enabled = host.configuration_enable(request).unwrap();
    assert!(
        disk.calls.load(Ordering::SeqCst) > calls,
        "lost durable ACK must revalidate actual files before success"
    );
    assert!(owner.current(stable).unwrap() == Some(enabled));
    // A cooperating CAS still rejects an independently changed same-source row.
    let name = format!("config-{}.record", hex(stable.bytes()));
    let mut foreign = enabled.encode();
    foreign[16..24].copy_from_slice(&(enabled.epoch() + 100).to_le_bytes());
    let hash = Sha256::digest(&foreign[..136]);
    foreign[136..].copy_from_slice(&hash);
    put(dir.path(), &name, &foreign);
    assert!(matches!(
        host.configuration_disable(source, token),
        Err(CoreError::Conflict)
    ));
    assert_eq!(std::fs::read(dir.path().join(&name)).unwrap(), foreign);
    put(dir.path(), &name, &enabled.encode());
    let final_disabled = host.configuration_disable(source, token).unwrap();
    assert!(final_disabled.phase() == EnrollmentConfigurationPhase::Disabled);
    assert!(final_disabled.credential_version() > enabled.credential_version());
    let cold = EnrollmentConfigurationOwner::load(disk.clone()).unwrap();
    assert!(cold.current(stable).unwrap() == Some(final_disabled));
}

struct ConfigurationExitFence {
    before: bool,
    armed: AtomicBool,
}
impl NamespaceFence for ConfigurationExitFence {
    fn check(&self) -> io::Result<()> {
        Ok(())
    }
    fn publish(&self, mutation: NamespaceMutation<'_>) -> io::Result<()> {
        if self.before && self.armed.load(Ordering::SeqCst) {
            std::process::exit(0);
        }
        mutation.execute()?;
        if self.armed.load(Ordering::SeqCst) {
            std::process::exit(0);
        }
        Ok(())
    }
}
struct ConfigurationExitDisk {
    file: File,
    fence: ConfigurationExitFence,
    target: EnrollmentConfigurationPhase,
}
impl EnrollmentConfigurationStore for ConfigurationExitDisk {
    fn load(&self) -> Result<Vec<EnrollmentConfigurationRecord>, CoreError> {
        vault_storage::quick_unlock::configuration::FileEnrollmentConfiguration::with_namespace(
            self.file.as_fd(),
            &self.fence,
            &MacEnrollmentNamespace,
        )?
        .load()
    }
    fn persist(
        &self,
        expected: Option<EnrollmentConfigurationRecord>,
        next: EnrollmentConfigurationRecord,
        publication: &EnrollmentConfigurationPublication<'_>,
    ) -> Result<(), CoreError> {
        // Initial Disabled creation isn't the later revocation boundary.
        self.fence.armed.store(
            next.phase() == self.target && expected.is_some(),
            Ordering::SeqCst,
        );
        vault_storage::quick_unlock::configuration::FileEnrollmentConfiguration::with_namespace(
            self.file.as_fd(),
            &self.fence,
            &MacEnrollmentNamespace,
        )?
        .persist(expected, next, publication)
    }
}
#[test]
#[ignore = "invoked exclusively by the configuration process-exit parent"]
fn synthetic_configuration_process_exit_child() {
    assert_eq!(
        std::env::var("KEEPLUNE_CONFIGURATION_SYNTHETIC_MARKER").unwrap(),
        "private-configuration-process-exit-v1"
    );
    let root =
        std::path::PathBuf::from(std::env::var_os("KEEPLUNE_CONFIGURATION_SYNTHETIC_DIR").unwrap());
    assert!(
        root.file_name()
            .unwrap()
            .to_str()
            .unwrap()
            .starts_with("keeplune-config-process-")
    );
    assert_eq!(std::fs::read_dir(&root).unwrap().count(), 0);
    let boundary = std::env::var("KEEPLUNE_CONFIGURATION_SYNTHETIC_BOUNDARY").unwrap();
    assert!(
        [
            "disabled",
            "staging-enabled",
            "enabled",
            "disabled-after-enabled"
        ]
        .contains(&boundary.as_str())
    );
    for name in ["configuration", "journal"] {
        std::fs::create_dir(root.join(name)).unwrap();
        std::fs::set_permissions(root.join(name), std::fs::Permissions::from_mode(0o700)).unwrap();
    }
    let disk = Arc::new(ConfigurationExitDisk {
        file: File::open(root.join("configuration")).unwrap(),
        fence: ConfigurationExitFence {
            before: boundary == "staging-enabled",
            armed: AtomicBool::new(false),
        },
        target: if boundary == "disabled-after-enabled" {
            EnrollmentConfigurationPhase::Disabled
        } else {
            EnrollmentConfigurationPhase::Enabled
        },
    });
    let (host, source, token, _owner, stable) = configured_host(disk);
    let disabled = host.configuration_disable(source, token).unwrap();
    if boundary == "disabled" {
        std::process::exit(0);
    }
    let journal = Arc::new(Journal {
        file: File::open(root.join("journal")).unwrap(),
        fence: Fence(AtomicBool::new(false)),
        fail_commit: AtomicBool::new(false),
    });
    let request = host
        .enrollment_prepare_persistent(
            EnrollmentBinding {
                source,
                token,
                revision: 0,
            },
            stable,
            disabled.credential_version(),
            &Entropy,
            journal,
        )
        .unwrap();
    host.enrollment_dispatch(request, Arc::new(Provider))
        .unwrap();
    host.enrollment_finish(request).unwrap();
    host.configuration_enable(request).unwrap();
    host.configuration_disable(source, token).unwrap();
    panic!("configuration process-exit boundary not reached");
}
#[test]
fn mac_configuration_cross_process_exit_preserves_final_state_without_authorization() {
    for boundary in [
        "disabled",
        "staging-enabled",
        "enabled",
        "disabled-after-enabled",
    ] {
        let root = tempfile::Builder::new()
            .prefix("keeplune-config-process-")
            .tempdir()
            .unwrap();
        let output = std::process::Command::new(std::env::current_exe().unwrap())
            .args([
                "--exact",
                "enrollment_namespace::tests::synthetic_configuration_process_exit_child",
                "--ignored",
                "--nocapture",
            ])
            .env(
                "KEEPLUNE_CONFIGURATION_SYNTHETIC_MARKER",
                "private-configuration-process-exit-v1",
            )
            .env("KEEPLUNE_CONFIGURATION_SYNTHETIC_DIR", root.path())
            .env("KEEPLUNE_CONFIGURATION_SYNTHETIC_BOUNDARY", boundary)
            .output()
            .unwrap();
        assert!(
            output.status.success(),
            "configuration child {boundary}: {}",
            String::from_utf8_lossy(&output.stderr)
        );
        let path = root.path().join("configuration");
        let artifacts: Vec<_> = std::fs::read_dir(&path)
            .unwrap()
            .map(|e| e.unwrap().path())
            .filter(|p| p.file_name().unwrap() != ".enrollment.lock")
            .collect();
        assert_eq!(artifacts.len(), if boundary == "disabled" { 1 } else { 2 });
        let before: Vec<_> = artifacts
            .iter()
            .map(|p| (p.clone(), std::fs::read(p).unwrap()))
            .collect();
        for (_, bytes) in &before {
            assert_eq!(bytes.len(), CONFIGURATION_RECORD_BYTES);
            EnrollmentConfigurationRecord::decode(bytes).unwrap();
        }
        let disk = Arc::new(ConfigurationDisk {
            file: File::open(&path).unwrap(),
            fence: Fence(AtomicBool::new(false)),
            fail_next: AtomicBool::new(false),
            calls: std::sync::atomic::AtomicUsize::new(0),
        });
        let rows = disk.load().unwrap();
        assert_eq!(rows.len(), 1);
        let row = rows[0];
        assert!(
            row.phase()
                == if boundary == "enabled" {
                    EnrollmentConfigurationPhase::Enabled
                } else {
                    EnrollmentConfigurationPhase::Disabled
                }
        );
        let owner = EnrollmentConfigurationOwner::load(disk.clone()).unwrap();
        assert!(owner.current(row.source()).unwrap() == Some(row));
        if boundary == "disabled-after-enabled" {
            assert!(row.credential_version() > 1);
        }
        // Cold configuration alone cannot authorize a fresh Core session.
        let fresh = CoreHost::default();
        assert!(
            fresh
                .configuration_disable(
                    0,
                    vault_application::SessionToken {
                        handle: 0,
                        epoch: 0
                    }
                )
                .is_err()
        );
        assert_eq!(disk.calls.load(Ordering::SeqCst), 0);
        for (path, bytes) in before {
            assert_eq!(std::fs::read(path).unwrap(), bytes);
        }
        if boundary == "staging-enabled" {
            // A later primary-authenticated operation may retire abandoned
            // metadata; it must not remain permanently blocked by a candidate.
            let host = CoreHost::default();
            let source = host.source_create().unwrap();
            let read = host.source_read_begin(source).unwrap();
            host.source_read_publish(read, b"synthetic-ciphertext")
                .unwrap();
            host.attach_enrollment_configuration(source, row.source(), owner.clone())
                .unwrap();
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
            host.bind_enrollment_configuration(source, token, row.source(), owner)
                .unwrap();
            assert!(host.configuration_disable(source, token).unwrap() == row);
            assert_eq!(
                std::fs::read_dir(root.path().join("configuration"))
                    .unwrap()
                    .count(),
                2
            );
        }
    }
}

#[test]
#[ignore = "invoked only by the cached-configuration interprocess parent"]
fn synthetic_cached_configuration_disable_child() {
    assert_eq!(
        std::env::var("KEEPLUNE_CACHED_CONFIG_SYNTHETIC_MARKER").as_deref(),
        Ok("cached-enabled-cross-process-v1")
    );
    let root =
        std::path::PathBuf::from(std::env::var_os("KEEPLUNE_CACHED_CONFIG_SYNTHETIC_DIR").unwrap());
    assert!(
        root.file_name()
            .unwrap()
            .to_str()
            .unwrap()
            .starts_with("keeplune-cached-config-")
    );
    let disk = Arc::new(ConfigurationDisk {
        file: File::open(root.join("configuration")).unwrap(),
        fence: Fence(AtomicBool::new(false)),
        fail_next: AtomicBool::new(false),
        calls: std::sync::atomic::AtomicUsize::new(0),
    });
    let rows = disk.load().unwrap();
    assert_eq!(rows.len(), 1);
    let old = rows[0];
    assert!(old.phase() == EnrollmentConfigurationPhase::Enabled);
    let owner = EnrollmentConfigurationOwner::load(disk.clone()).unwrap();
    let host = CoreHost::default();
    let source = host.source_create().unwrap();
    let read = host.source_read_begin(source).unwrap();
    host.source_read_publish(read, &std::fs::read(root.join("synthetic.kdbx")).unwrap())
        .unwrap();
    host.attach_enrollment_configuration(source, old.source(), owner.clone())
        .unwrap();
    let token = host
        .unlock_source(
            &vault_kdbx::KdbxCodec,
            source,
            UnlockCredentials {
                password: Some("synthetic-cached-only"),
                keyfile: None,
            },
        )
        .unwrap();
    host.bind_enrollment_configuration(source, token, old.source(), owner)
        .unwrap();
    let disabled = host.configuration_disable(source, token).unwrap();
    assert!(disabled.phase() == EnrollmentConfigurationPhase::Disabled);
    assert!(disabled.credential_version() > old.credential_version());
    assert!(disk.load().unwrap() == vec![disabled]);
    // No provider is attached in this process. The parent's synthetic OS item
    // and committed journal deliberately remain an outstanding cleanup debt.
    std::process::exit(0);
}

#[test]
fn mac_cached_enabled_is_rechecked_under_same_file_lock_after_cross_process_disable() {
    use crate::protected_keychain::{
        KeychainAdd, KeychainDelete, KeychainRead, ProtectedKeychain, ProtectedKeychainProvider,
    };
    use std::sync::{Mutex, atomic::AtomicUsize};
    type Item = ([u8; 64], [u8; 32], zeroize::Zeroizing<Vec<u8>>);
    struct MemoryOs {
        item: Mutex<Option<Item>>,
        reads: AtomicUsize,
        cleanup: AtomicBool,
    }
    impl ProtectedKeychain for MemoryOs {
        fn add(&self, locator: &[u8; 64], owner: &[u8; 32], payload: &[u8]) -> KeychainAdd {
            let mut item = self.item.lock().unwrap();
            if item.is_some() {
                return KeychainAdd::Exists;
            }
            *item = Some((*locator, *owner, zeroize::Zeroizing::new(payload.to_vec())));
            KeychainAdd::Created
        }
        fn with_value(
            &self,
            locator: &[u8; 64],
            owner: &[u8; 32],
            visitor: &mut dyn FnMut(&[u8]),
        ) -> KeychainRead {
            self.reads.fetch_add(1, Ordering::SeqCst);
            let item = self.item.lock().unwrap();
            let Some((l, o, p)) = item.as_ref() else {
                return KeychainRead::Missing;
            };
            if l != locator || o != owner {
                return KeychainRead::Missing;
            }
            visitor(p);
            KeychainRead::Delivered
        }
        fn delete_owned(&self, locator: &[u8; 64], owner: &[u8; 32]) -> KeychainDelete {
            if !self.cleanup.load(Ordering::SeqCst) {
                return KeychainDelete::Uncertain;
            }
            let mut item = self.item.lock().unwrap();
            if item
                .as_ref()
                .is_some_and(|(l, o, _)| l == locator && o == owner)
            {
                *item = None;
                KeychainDelete::Removed
            } else {
                KeychainDelete::Missing
            }
        }
    }
    struct DisableAfterKdf {
        root: std::path::PathBuf,
        called: AtomicBool,
    }
    impl VaultCodec for DisableAfterKdf {
        fn unlock(&self, _: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
            Err(CoreError::UnsupportedFormat)
        }
        fn unlock_with_password_digest(
            &self,
            input: &[u8],
            digest: &[u8],
        ) -> Result<Box<dyn VaultDocument>, CoreError> {
            let document = vault_kdbx::KdbxCodec.unlock_with_password_digest(input, digest)?;
            assert!(!self.called.swap(true, Ordering::SeqCst));
            let output = std::process::Command::new(std::env::current_exe().unwrap())
                .args([
                    "--exact",
                    "enrollment_namespace::tests::synthetic_cached_configuration_disable_child",
                    "--ignored",
                    "--nocapture",
                ])
                .env(
                    "KEEPLUNE_CACHED_CONFIG_SYNTHETIC_MARKER",
                    "cached-enabled-cross-process-v1",
                )
                .env("KEEPLUNE_CACHED_CONFIG_SYNTHETIC_DIR", &self.root)
                .output()
                .unwrap();
            assert!(
                output.status.success(),
                "synthetic child disable failed: {}",
                String::from_utf8_lossy(&output.stderr)
            );
            Ok(document)
        }
    }
    let root = tempfile::Builder::new()
        .prefix("keeplune-cached-config-")
        .tempdir()
        .unwrap();
    for name in ["configuration", "journal"] {
        std::fs::create_dir(root.path().join(name)).unwrap();
        std::fs::set_permissions(
            root.path().join(name),
            std::fs::Permissions::from_mode(0o700),
        )
        .unwrap();
    }
    let mut db = keepass::db::Database::new();
    db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 }; // Explicit synthetic fixture only.
    let mut cipher = vec![];
    db.save(
        &mut cipher,
        keepass::DatabaseKey::new().with_password("synthetic-cached-only"),
    )
    .unwrap();
    std::fs::write(root.path().join("synthetic.kdbx"), &cipher).unwrap();
    let disk = Arc::new(ConfigurationDisk {
        file: File::open(root.path().join("configuration")).unwrap(),
        fence: Fence(AtomicBool::new(false)),
        fail_next: AtomicBool::new(false),
        calls: AtomicUsize::new(0),
    });
    let owner = EnrollmentConfigurationOwner::load(disk.clone()).unwrap();
    let mut id = [0; 32];
    getrandom::fill(&mut id).unwrap();
    let stable = EnrollmentSourceIdentity::new(id).unwrap();
    let host = CoreHost::default();
    let source = host.source_create().unwrap();
    let read = host.source_read_begin(source).unwrap();
    host.source_read_publish(read, &cipher).unwrap();
    host.attach_enrollment_configuration(source, stable, owner.clone())
        .unwrap();
    let token = host
        .unlock_source(
            &vault_kdbx::KdbxCodec,
            source,
            UnlockCredentials {
                password: Some("synthetic-cached-only"),
                keyfile: None,
            },
        )
        .unwrap();
    host.bind_enrollment_configuration(source, token, stable, owner.clone())
        .unwrap();
    let journal = Arc::new(Journal {
        file: File::open(root.path().join("journal")).unwrap(),
        fence: Fence(AtomicBool::new(false)),
        fail_commit: AtomicBool::new(false),
    });
    let request = host
        .enrollment_prepare_persistent(
            EnrollmentBinding {
                source,
                token,
                revision: 0,
            },
            stable,
            1,
            &Entropy,
            journal.clone(),
        )
        .unwrap();
    let os = Arc::new(MemoryOs {
        item: Mutex::new(None),
        reads: AtomicUsize::new(0),
        cleanup: AtomicBool::new(false),
    });
    host.enrollment_dispatch(
        request,
        Arc::new(ProtectedKeychainProvider::new(os.clone())),
    )
    .unwrap();
    let receipt = host.enrollment_finish(request).unwrap();
    let enabled = host.configuration_enable(request).unwrap();
    assert!(owner.is_enabled(stable).unwrap());
    let successful = host
        .unlock_source_quick(
            &vault_kdbx::KdbxCodec,
            source,
            journal.as_ref(),
            &ProtectedKeychainProvider::new(os.clone()),
        )
        .unwrap();
    host.close_token(successful).unwrap();
    assert_eq!(host.host_snapshot().unwrap().sessions.len(), 1);
    let journal_before = journal.load().unwrap()[0].encode();
    let count = os.reads.load(Ordering::SeqCst);
    let codec = DisableAfterKdf {
        root: root.path().to_owned(),
        called: AtomicBool::new(false),
    };
    let result = host.unlock_source_quick(
        &codec,
        source,
        journal.as_ref(),
        &ProtectedKeychainProvider::new(os.clone()),
    );
    assert!(result.is_err());
    assert!(codec.called.load(Ordering::SeqCst));
    assert!(os.reads.load(Ordering::SeqCst) > count);
    // The old process genuinely has a hot Enabled cache and a usable OS factor,
    // while the child durably changed the exact same directory's configuration.
    assert!(owner.current(stable).unwrap() == Some(enabled));
    assert!(owner.is_enabled(stable).unwrap());
    assert!(disk.load().unwrap()[0].phase() == EnrollmentConfigurationPhase::Disabled);
    assert_eq!(host.host_snapshot().unwrap().sessions.len(), 1); // Existing primary session survives.
    assert_eq!(journal.load().unwrap()[0].encode(), journal_before);
    assert!(os.item.lock().unwrap().is_some());
    os.cleanup.store(true, Ordering::SeqCst);
    host.enrollment_retire(&receipt).unwrap();
    let deadline = std::time::Instant::now() + std::time::Duration::from_secs(3);
    while host.enrollment_progress(request).unwrap() != EnrollmentProgress::Removed {
        assert!(std::time::Instant::now() < deadline);
        std::thread::yield_now();
    }
    assert!(os.item.lock().unwrap().is_none());
}
