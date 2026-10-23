use super::*;
use std::{
    fs::{self, File},
    os::fd::AsFd,
    sync::{
        Arc, Mutex,
        atomic::{AtomicBool, AtomicUsize, Ordering},
    },
};
use vault_application::{VaultCodec, VaultDocument};
static SERIAL: Mutex<()> = Mutex::new(());
const CANDIDATE: &[u8] = b"synthetic encrypted upgrade candidate";
struct Codec;
struct Document;
impl VaultCodec for Codec {
    fn unlock(&self, _: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
        Ok(Box::new(Document))
    }
}
impl VaultDocument for Document {
    fn page(&self, _: u64, _: u32) -> Result<(u64, Vec<vault_domain::EntrySummary>), CoreError> {
        Ok((0, vec![]))
    }
    fn encode_upgrade_copy(&self) -> Result<Vec<u8>, CoreError> {
        Ok(CANDIDATE.to_vec())
    }
}
#[derive(Default)]
struct Fence {
    revoked: AtomicBool,
    calls: AtomicUsize,
    fail_after: AtomicUsize,
}
impl NamespaceFence for Fence {
    fn check(&self) -> io::Result<()> {
        if self.revoked.load(Ordering::SeqCst) {
            Err(io::Error::other("synthetic revoke"))
        } else {
            Ok(())
        }
    }
    fn publish(&self, mutation: NamespaceMutation<'_>) -> io::Result<()> {
        self.check()?;
        mutation.execute()?;
        let call = self.calls.fetch_add(1, Ordering::SeqCst) + 1;
        if call == self.fail_after.load(Ordering::SeqCst) {
            return Err(io::Error::other("synthetic post-publication failure"));
        }
        Ok(())
    }
}
fn host_plan() -> (CoreHost, UpgradeCopyPlan) {
    let host = CoreHost::default();
    let token = host
        .unlock(&Codec, b"synthetic source", "synthetic only")
        .unwrap();
    let plan = host.prepare_upgrade_copy(token).unwrap();
    (host, plan)
}
#[test]
fn create_new_copy_verified_and_original_remains_exact() {
    let _serial = SERIAL.lock().unwrap();
    let dir = tempfile::tempdir().unwrap();
    fs::write(dir.path().join("original.kdbx"), b"synthetic original").unwrap();
    let descriptor = File::open(dir.path()).unwrap();
    let fence = Fence::default();
    let target = UpgradeCopyDestination::new(descriptor.as_fd(), "副本 4.1.kdbx", &fence).unwrap();
    let (host, plan) = host_plan();
    assert_eq!(
        target.create(&host, &plan, descriptor.as_fd(), &fence),
        Ok(UpgradeCopyPhase::Created)
    );
    assert_eq!(
        fs::read(dir.path().join("副本 4.1.kdbx")).unwrap(),
        CANDIDATE
    );
    assert_eq!(
        fs::read(dir.path().join("original.kdbx")).unwrap(),
        b"synthetic original"
    );
    assert!(
        target
            .create(&host, &plan, descriptor.as_fd(), &fence)
            .is_err()
    );
}
#[test]
fn existing_original_or_foreign_target_never_overwritten_and_unknown_bytes_retained() {
    let _serial = SERIAL.lock().unwrap();
    let dir = tempfile::tempdir().unwrap();
    let descriptor = File::open(dir.path()).unwrap();
    let fence = Fence::default();
    let target = UpgradeCopyDestination::new(descriptor.as_fd(), "original.kdbx", &fence).unwrap();
    fs::write(dir.path().join("original.kdbx"), b"synthetic original").unwrap();
    let (host, plan) = host_plan();
    assert!(
        target
            .create(&host, &plan, descriptor.as_fd(), &fence)
            .is_err()
    );
    assert_eq!(
        host.upgrade_copy_phase(&plan).unwrap(),
        UpgradeCopyPhase::NeedsReconciliation
    );
    assert!(
        target
            .reconcile(&host, &plan, descriptor.as_fd(), &fence)
            .is_err()
    );
    assert_eq!(
        fs::read(dir.path().join("original.kdbx")).unwrap(),
        b"synthetic original"
    );
    let other = UpgradeCopyDestination::new(descriptor.as_fd(), "other.kdbx", &fence).unwrap();
    assert!(
        other
            .reconcile(&host, &plan, descriptor.as_fd(), &fence)
            .is_err()
    );
    assert!(!dir.path().join("other.kdbx").exists());
}
#[test]
fn revoked_authority_requires_explicit_reconciliation_then_allows_retry_same_target() {
    let _serial = SERIAL.lock().unwrap();
    let dir = tempfile::tempdir().unwrap();
    let descriptor = File::open(dir.path()).unwrap();
    let fence = Fence::default();
    let target = UpgradeCopyDestination::new(descriptor.as_fd(), "copy.kdbx", &fence).unwrap();
    let (host, plan) = host_plan();
    fence.revoked.store(true, Ordering::SeqCst);
    assert!(
        target
            .create(&host, &plan, descriptor.as_fd(), &fence)
            .is_err()
    );
    fence.revoked.store(false, Ordering::SeqCst);
    assert!(
        target
            .create(&host, &plan, descriptor.as_fd(), &fence)
            .is_err()
    );
    assert_eq!(
        target.reconcile(&host, &plan, descriptor.as_fd(), &fence),
        Ok(UpgradeCopyPhase::Prepared)
    );
    assert_eq!(
        target.create(&host, &plan, descriptor.as_fd(), &fence),
        Ok(UpgradeCopyPhase::Created)
    );
}
#[test]
fn failures_after_each_namespace_mutation_never_report_success_and_reconcile_known_copy() {
    let _serial = SERIAL.lock().unwrap();
    let mut failures = 0;
    for point in 1..=12 {
        let dir = tempfile::tempdir().unwrap();
        let descriptor = File::open(dir.path()).unwrap();
        let fence = Fence::default();
        fence.fail_after.store(point, Ordering::SeqCst);
        let target = UpgradeCopyDestination::new(descriptor.as_fd(), "copy.kdbx", &fence).unwrap();
        let (host, plan) = host_plan();
        match target.create(&host, &plan, descriptor.as_fd(), &fence) {
            Ok(UpgradeCopyPhase::Created) => {
                assert_eq!(failures, point - 1);
                break;
            }
            Err(_) => {
                failures += 1;
                assert_eq!(
                    host.upgrade_copy_phase(&plan).unwrap(),
                    UpgradeCopyPhase::NeedsReconciliation
                );
                fence.fail_after.store(0, Ordering::SeqCst);
                let phase = target
                    .reconcile(&host, &plan, descriptor.as_fd(), &fence)
                    .unwrap();
                if phase == UpgradeCopyPhase::Prepared {
                    assert_eq!(
                        target.create(&host, &plan, descriptor.as_fd(), &fence),
                        Ok(UpgradeCopyPhase::Created)
                    );
                }
                assert_eq!(fs::read(dir.path().join("copy.kdbx")).unwrap(), CANDIDATE);
            }
            _ => panic!("unexpected synthetic phase"),
        }
    }
    assert!(failures >= 3);
}
#[test]
fn lock_before_create_prevents_all_destination_io() {
    let _serial = SERIAL.lock().unwrap();
    let dir = tempfile::tempdir().unwrap();
    let descriptor = File::open(dir.path()).unwrap();
    let fence = Fence::default();
    let target = UpgradeCopyDestination::new(descriptor.as_fd(), "copy.kdbx", &fence).unwrap();
    let (host, plan) = host_plan();
    host.lock_all().unwrap();
    assert!(
        target
            .create(&host, &plan, descriptor.as_fd(), &fence)
            .is_err()
    );
    assert_eq!(fence.calls.load(Ordering::SeqCst), 0);
    assert_eq!(fs::read_dir(dir.path()).unwrap().count(), 0);
}
#[test]
fn staged_io_does_not_block_lock_and_no_late_publication_occurs() {
    let _serial = SERIAL.lock().unwrap();
    use std::{
        sync::{Condvar, mpsc},
        time::Duration,
    };
    struct Paused {
        entered: mpsc::Sender<()>,
        resume: Arc<(Mutex<bool>, Condvar)>,
        once: AtomicBool,
    }
    impl NamespaceFence for Paused {
        fn check(&self) -> io::Result<()> {
            if !self.once.swap(true, Ordering::SeqCst) {
                self.entered.send(()).unwrap();
                let mut resume = self.resume.0.lock().unwrap();
                while !*resume {
                    resume = self.resume.1.wait(resume).unwrap();
                }
            }
            Ok(())
        }
        fn publish(&self, mutation: NamespaceMutation<'_>) -> io::Result<()> {
            mutation.execute()
        }
    }
    let dir = tempfile::tempdir().unwrap();
    let descriptor = File::open(dir.path()).unwrap();
    let target =
        UpgradeCopyDestination::new(descriptor.as_fd(), "copy.kdbx", &Fence::default()).unwrap();
    let (host, plan) = host_plan();
    let host = Arc::new(host);
    let (entered, notified) = mpsc::channel();
    let resume = Arc::new((Mutex::new(false), Condvar::new()));
    let worker_host = host.clone();
    let worker_resume = resume.clone();
    let worker = std::thread::spawn(move || {
        target
            .create(
                &worker_host,
                &plan,
                descriptor.as_fd(),
                &Paused {
                    entered,
                    resume: worker_resume,
                    once: AtomicBool::new(false),
                },
            )
            .err()
    });
    notified.recv_timeout(Duration::from_secs(5)).unwrap();
    host.lock_all().unwrap();
    *resume.0.lock().unwrap() = true;
    resume.1.notify_all();
    assert!(worker.join().unwrap().is_some());
    assert!(!dir.path().join("copy.kdbx").exists());
}

#[test]
fn outer_accessor_failure_after_creation_is_uncertain_until_fresh_authorized_reconciliation() {
    let _serial = SERIAL.lock().unwrap();
    let dir = tempfile::tempdir().unwrap();
    let descriptor = File::open(dir.path()).unwrap();
    let fence = Fence::default();
    let target = UpgradeCopyDestination::new(descriptor.as_fd(), "copy.kdbx", &fence).unwrap();
    let (host, plan) = host_plan();
    assert_eq!(
        target.create(&host, &plan, descriptor.as_fd(), &fence),
        Ok(UpgradeCopyPhase::Created)
    );
    target.accessor_failed(&plan).unwrap();
    assert_eq!(
        host.upgrade_copy_phase(&plan).unwrap(),
        UpgradeCopyPhase::NeedsReconciliation
    );
    assert!(CoreHost::default().upgrade_copy_phase(&plan).is_err());
    let other = UpgradeCopyDestination::new(descriptor.as_fd(), "other.kdbx", &fence).unwrap();
    assert!(other.accessor_failed(&plan).is_err());
    assert_eq!(
        target.reconcile(&host, &plan, descriptor.as_fd(), &fence),
        Ok(UpgradeCopyPhase::Created)
    );
}
