#![cfg_attr(
    not(any(target_os = "linux", target_os = "android", target_os = "redox")),
    allow(dead_code, unused_imports)
)]
use super::*;
use crate::fd_directory::NamespaceMutation;
use std::{
    os::{fd::AsFd, unix::fs::PermissionsExt},
    sync::atomic::AtomicUsize,
};

struct Fence {
    tail: AtomicBool,
    calls: AtomicUsize,
}
impl NamespaceFence for Fence {
    fn check(&self) -> io::Result<()> {
        Ok(())
    }
    fn publish(&self, mutation: NamespaceMutation<'_>) -> io::Result<()> {
        mutation.execute()?;
        self.calls.fetch_add(1, Ordering::SeqCst);
        if self.tail.swap(false, Ordering::SeqCst) {
            Err(io::ErrorKind::Interrupted.into())
        } else {
            Ok(())
        }
    }
}
fn fixture() -> (tempfile::TempDir, File, Fence) {
    let dir = tempfile::tempdir().unwrap();
    std::fs::set_permissions(dir.path(), std::fs::Permissions::from_mode(0o700)).unwrap();
    let file = File::open(dir.path()).unwrap();
    (
        dir,
        file,
        Fence {
            tail: AtomicBool::new(false),
            calls: AtomicUsize::new(0),
        },
    )
}
fn row(id: u8) -> Record {
    intent_record([1; 32], [id; 32], [3; 32], 1).unwrap()
}
fn phase(record: Record, value: u8) -> Record {
    let mut bytes = record.encode();
    bytes[8] = value;
    let hash = Sha256::digest(&bytes[..120]);
    bytes[120..].copy_from_slice(&hash);
    Record::decode(&bytes).unwrap()
}
fn put(dir: &std::path::Path, name: &str, bytes: &[u8]) {
    std::fs::write(dir.join(name), bytes).unwrap();
    std::fs::set_permissions(dir.join(name), std::fs::Permissions::from_mode(0o600)).unwrap();
}
fn persist(j: &FileEnrollmentJournal<'_>, r: Record) -> Result<(), CoreError> {
    j.persist_with(r, |operation| operation())
}

#[test]
fn unsupported_platform_rejects_without_touching_namespace() {
    #[cfg(not(any(target_os = "linux", target_os = "android", target_os = "redox")))]
    {
        let (dir, file, fence) = fixture();
        assert!(matches!(
            FileEnrollmentJournal::new(file.as_fd(), &fence),
            Err(CoreError::UnsupportedFormat)
        ));
        assert_eq!(std::fs::read_dir(dir.path()).unwrap().count(), 0);
    }
}

#[cfg(any(target_os = "linux", target_os = "android", target_os = "redox"))]
mod supported {
    use super::*;
    #[test]
    fn phases_are_durable_and_retirement_does_not_accumulate_tombstones() {
        let (dir, file, fence) = fixture();
        let j = FileEnrollmentJournal::new(file.as_fd(), &fence).unwrap();
        for id in 1..=65 {
            let r = row(id);
            persist(&j, r).unwrap();
            persist(&j, phase(r, 2)).unwrap();
            assert!(j.load().unwrap()[0].phase() == Phase::Committed);
            assert!(matches!(persist(&j, r), Err(CoreError::Conflict)));
            persist(&j, phase(r, 3)).unwrap();
            assert!(j.load().unwrap().is_empty());
        }
        assert_eq!(std::fs::read_dir(dir.path()).unwrap().count(), 1);
    }
    #[test]
    fn published_final_wins_over_every_owned_stage() {
        let (dir, file, fence) = fixture();
        let j = FileEnrollmentJournal::new(file.as_fd(), &fence).unwrap();
        let r = row(1);
        for stage in [
            Vec::new(),
            r.encode()[..50].to_vec(),
            r.encode().to_vec(),
            phase(r, 2).encode().to_vec(),
        ] {
            put(dir.path(), &final_name(r), &phase(r, 2).encode());
            put(dir.path(), &stage_name(r), &stage);
            assert!(j.load().unwrap()[0].phase() == Phase::Committed);
        }
        put(dir.path(), &final_name(r), &r.encode());
        put(dir.path(), &stage_name(r), &phase(r, 2).encode());
        assert!(j.load().unwrap()[0].phase() == Phase::Intent);
    }
    #[test]
    fn cancelled_gate_and_torn_stage_preserve_cleanup_identity() {
        let (dir, file, fence) = fixture();
        let j = FileEnrollmentJournal::new(file.as_fd(), &fence).unwrap();
        let r = row(1);
        assert!(j.persist_with(r, |_| Err(CoreError::StaleEpoch)).is_err());
        assert!(j.load().unwrap()[0].intent() == r.intent());
        put(dir.path(), &stage_name(r), &r.encode()[..73]);
        assert!(j.load().unwrap()[0].phase() == Phase::Intent);
        persist(&j, r).unwrap();
    }
    #[test]
    fn namespace_success_survives_post_syscall_lease_failure() {
        let (_dir, file, fence) = fixture();
        let j = FileEnrollmentJournal::new(file.as_fd(), &fence).unwrap();
        let r = row(1);
        fence.tail.store(true, Ordering::SeqCst);
        let mut published = false;
        assert!(
            j.persist_with(r, |op| {
                op()?;
                published = true;
                Ok(())
            })
            .is_err()
        );
        assert!(published);
        assert!(j.load().unwrap()[0].intent() == r.intent());
        persist(&j, r).unwrap();
    }
    #[test]
    fn foreign_intent_and_unsafe_files_are_never_accepted() {
        let (dir, file, fence) = fixture();
        let j = FileEnrollmentJournal::new(file.as_fd(), &fence).unwrap();
        let r = row(1);
        let foreign = intent_record([9; 32], [1; 32], [3; 32], 1).unwrap();
        put(dir.path(), &final_name(r), &foreign.encode());
        assert!(matches!(persist(&j, r), Err(CoreError::Conflict)));
        assert_eq!(
            std::fs::read(dir.path().join(final_name(r))).unwrap(),
            foreign.encode()
        );
        std::fs::remove_file(dir.path().join(final_name(r))).unwrap();
        std::os::unix::fs::symlink("missing", dir.path().join(final_name(r))).unwrap();
        assert!(j.load().is_err());
        std::fs::remove_file(dir.path().join(final_name(r))).unwrap();
        put(dir.path(), "unknown", b"metadata");
        assert!(j.load().is_err());
    }
    #[test]
    fn fault_after_exchange_keeps_committed_final_authoritative() {
        let (_dir, file, fence) = fixture();
        let mut j = FileEnrollmentJournal::new(file.as_fd(), &fence).unwrap();
        let r = row(1);
        persist(&j, r).unwrap();
        j.fault = Some(Fault::NamespacePublished);
        assert!(persist(&j, phase(r, 2)).is_err());
        assert!(j.load().unwrap()[0].phase() == Phase::Committed);
        j.fault = None;
        persist(&j, phase(r, 2)).unwrap();
    }
    #[test]
    fn active_capacity_and_directory_scan_are_bounded() {
        let (dir, file, fence) = fixture();
        let j = FileEnrollmentJournal::new(file.as_fd(), &fence).unwrap();
        for id in 1..=64 {
            persist(&j, row(id)).unwrap();
        }
        assert!(matches!(
            persist(&j, row(65)),
            Err(CoreError::ResourceLimit)
        ));
        persist(&j, phase(row(1), 3)).unwrap();
        persist(&j, row(65)).unwrap();
        for id in 66..=196 {
            let r = row(id);
            put(dir.path(), &final_name(r), &phase(r, 3).encode());
        }
        assert!(matches!(j.load(), Err(CoreError::ResourceLimit)));
    }
}
