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
            EnrollmentSourceIdentity::new([81; 32]).unwrap(),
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
            EnrollmentSourceIdentity::new([81; 32]).unwrap(),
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
