use super::*;
use crate::transaction::Stage;
use std::{
    fs::{self, File},
    io,
    os::{
        fd::AsFd,
        unix::fs::{PermissionsExt, symlink},
    },
    sync::atomic::{AtomicBool, AtomicUsize, Ordering},
};

#[derive(Default)]
struct Fence {
    revoked: AtomicBool,
    published: AtomicUsize,
    denied: AtomicBool,
}
impl NamespaceFence for Fence {
    fn check(&self) -> io::Result<()> {
        if self.revoked.load(Ordering::SeqCst) {
            Err(io::Error::other("revoked"))
        } else {
            Ok(())
        }
    }
    fn publish(&self, mutation: NamespaceMutation<'_>) -> io::Result<()> {
        self.check()?;
        self.published.fetch_add(1, Ordering::SeqCst);
        mutation.execute()
    }
    fn observe_io_error(&self, error: &io::Error) {
        if error.kind() == io::ErrorKind::PermissionDenied {
            self.denied.store(true, Ordering::SeqCst);
        }
    }
}
const NAME: &str = "个人 密码🌙.kdbx";
fn setup() -> (tempfile::TempDir, File, Fence) {
    let dir = tempfile::tempdir().unwrap();
    fs::set_permissions(dir.path(), fs::Permissions::from_mode(0o755)).unwrap();
    let descriptor = File::open(dir.path()).unwrap();
    (dir, descriptor, Fence::default())
}
fn injected() -> io::Error {
    io::Error::other("synthetic fault")
}

#[test]
fn ordinary_directory_unicode_single_target_rebind_and_fresh_authority() {
    let (dir, descriptor, fence) = setup();
    let state = AuthorizedFileState::new(descriptor.as_fd(), NAME, &fence).unwrap();
    let first = state
        .bind(descriptor.as_fd(), &fence)
        .unwrap()
        .commit(NAME, b"old", None)
        .unwrap();
    drop(descriptor);
    let descriptor = File::open(dir.path()).unwrap();
    let provider = state.bind(descriptor.as_fd(), &fence).unwrap();
    assert_eq!(provider.read_snapshot(NAME).unwrap().version, first);
    assert_eq!(
        provider.commit("other.kdbx", b"other", None),
        Err(StorageError::InvalidLocator)
    );
    let next = provider.commit(NAME, b"new", Some(first)).unwrap();
    assert_ne!(next, first);
    assert_eq!(provider.backup_bytes(NAME).unwrap(), b"old");
    assert_eq!(
        fs::metadata(dir.path().join(NAME))
            .unwrap()
            .permissions()
            .mode()
            & 0o777,
        0o600
    );
    let fresh = AuthorizedFileState::new(descriptor.as_fd(), NAME, &fence).unwrap();
    assert_eq!(
        fresh
            .bind(descriptor.as_fd(), &fence)
            .unwrap()
            .commit(NAME, b"late", Some(next)),
        Err(StorageError::Conflict)
    );
    assert_eq!(fs::read(dir.path().join(NAME)).unwrap(), b"new");
    assert!(!dir.path().join(".synthetic-workspace").exists());
}

#[test]
fn rejects_reserved_traversal_symlinks_and_foreign_directory() {
    let (dir, descriptor, fence) = setup();
    for name in [
        "",
        ".",
        "..",
        "../vault",
        "/vault",
        "a/b",
        "a\0b",
        ".keeplune-transaction.new",
        ".KEEPLUNE-backup.kdbx",
        ".Keeplune-transaction.new",
        &"x".repeat(256),
    ] {
        assert!(matches!(
            AuthorizedFileState::new(descriptor.as_fd(), name, &fence),
            Err(StorageError::InvalidLocator)
        ));
    }
    let state = AuthorizedFileState::new(descriptor.as_fd(), NAME, &fence).unwrap();
    let (_other_dir, other, _) = setup();
    assert!(matches!(
        state.bind(other.as_fd(), &fence),
        Err(StorageError::InvalidLocator)
    ));
    fs::write(dir.path().join("synthetic"), b"unchanged").unwrap();
    symlink("synthetic", dir.path().join(NAME)).unwrap();
    let provider = state.bind(descriptor.as_fd(), &fence).unwrap();
    assert!(matches!(
        provider.read_snapshot(NAME),
        Err(StorageError::InvalidLocator)
    ));
    assert_eq!(
        provider.commit(NAME, b"new", None),
        Err(StorageError::InvalidLocator)
    );
    assert_eq!(
        fs::read(dir.path().join("synthetic")).unwrap(),
        b"unchanged"
    );
    fs::remove_file(dir.path().join(NAME)).unwrap();
    if dir.path().join(".keeplune-transaction.lock").exists() {
        fs::remove_file(dir.path().join(".keeplune-transaction.lock")).unwrap();
    }
    symlink("synthetic", dir.path().join(".keeplune-transaction.lock")).unwrap();
    assert!(provider.commit(NAME, b"new", None).is_err());
    assert!(!dir.path().join(NAME).exists());
}

#[test]
fn revoked_fence_refuses_bind_and_all_later_io() {
    let (dir, descriptor, fence) = setup();
    let state = AuthorizedFileState::new(descriptor.as_fd(), NAME, &fence).unwrap();
    let provider = state.bind(descriptor.as_fd(), &fence).unwrap();
    let version = provider.commit(NAME, b"old", None).unwrap();
    let publications = fence.published.load(Ordering::SeqCst);
    fence.revoked.store(true, Ordering::SeqCst);
    assert!(state.bind(descriptor.as_fd(), &fence).is_err());
    assert!(provider.read_snapshot(NAME).is_err());
    assert!(provider.commit(NAME, b"new", Some(version)).is_err());
    assert!(provider.recover(NAME).is_err());
    assert_eq!(fence.published.load(Ordering::SeqCst), publications);
    assert_eq!(fs::read(dir.path().join(NAME)).unwrap(), b"old");
}

#[test]
fn every_fault_stage_recovers_exact_old_or_new_and_backup() {
    for (index, stage) in [
        Stage::PartialTemp,
        Stage::TempSynced,
        Stage::BackupSynced,
        Stage::IntentSynced,
        Stage::BeforePublish,
        Stage::Published,
        Stage::DirectorySynced,
        Stage::Cleaned,
    ]
    .into_iter()
    .enumerate()
    {
        let (_dir, descriptor, fence2) = setup();
        let state = AuthorizedFileState::new(descriptor.as_fd(), NAME, &fence2).unwrap();
        let provider = state.bind(descriptor.as_fd(), &fence2).unwrap();
        let version = provider.commit(NAME, b"old", None).unwrap();
        assert_eq!(
            provider
                .inner
                .commit_with_hook(NAME, b"new", Some(version), |point| if point == stage {
                    Err(injected())
                } else {
                    Ok(())
                }),
            Err(if index >= 5 {
                StorageError::CommitUncertain
            } else {
                StorageError::Unavailable
            })
        );
        let fresh = AuthorizedFileState::new(descriptor.as_fd(), NAME, &fence2).unwrap();
        let recovered = fresh.bind(descriptor.as_fd(), &fence2).unwrap();
        recovered.recover(NAME).unwrap();
        assert_eq!(
            recovered.read_snapshot(NAME).unwrap().bytes,
            if index >= 5 { b"new" } else { b"old" }
        );
        if index >= 2 {
            assert_eq!(recovered.backup_bytes(NAME).unwrap(), b"old");
        }
    }
}

#[test]
fn directory_wide_intent_cannot_be_recovered_as_another_filename() {
    let (dir, descriptor, fence) = setup();
    let first = AuthorizedFileState::new(descriptor.as_fd(), "Vault.kdbx", &fence).unwrap();
    let provider = first.bind(descriptor.as_fd(), &fence).unwrap();
    let version = provider.commit("Vault.kdbx", b"old", None).unwrap();
    assert!(
        provider
            .inner
            .commit_with_hook("Vault.kdbx", b"new", Some(version), |stage| {
                if stage == Stage::IntentSynced {
                    Err(injected())
                } else {
                    Ok(())
                }
            })
            .is_err()
    );
    // Test both an unrelated target and a spelling alias. This remains valid on
    // both case-sensitive and case-insensitive filesystems.
    for name in ["vault.kdbx", "other.kdbx"] {
        let other = AuthorizedFileState::new(descriptor.as_fd(), name, &fence).unwrap();
        let other = other.bind(descriptor.as_fd(), &fence).unwrap();
        assert!(matches!(
            other.read_snapshot(name),
            Err(StorageError::RecoveryRequired)
        ));
        assert_eq!(
            other.commit(name, b"other", None),
            Err(StorageError::RecoveryRequired)
        );
        assert_eq!(other.recover(name), Err(StorageError::Conflict));
        assert!(dir.path().join(".keeplune-transaction.intent").exists());
    }
    assert_eq!(provider.recover("Vault.kdbx"), Ok(Recovery::Aborted));
    assert_eq!(provider.read_snapshot("Vault.kdbx").unwrap().bytes, b"old");
}

#[test]
fn final_recheck_external_conflict_and_unknown_recovery_preserve_evidence() {
    let (dir, descriptor, fence) = setup();
    let state = AuthorizedFileState::new(descriptor.as_fd(), NAME, &fence).unwrap();
    let provider = state.bind(descriptor.as_fd(), &fence).unwrap();
    let version = provider.commit(NAME, b"old", None).unwrap();
    assert_eq!(
        provider
            .inner
            .commit_with_hook(NAME, b"new", Some(version), |stage| {
                if stage == Stage::BeforePublish {
                    fs::write(dir.path().join(NAME), b"external")?;
                }
                Ok(())
            }),
        Err(StorageError::ExternalModification)
    );
    assert_eq!(provider.recover(NAME), Err(StorageError::Conflict));
    assert_eq!(fs::read(dir.path().join(NAME)).unwrap(), b"external");
    assert!(dir.path().join(".keeplune-transaction.intent").exists());
    assert_eq!(provider.backup_bytes(NAME).unwrap(), b"old");
}

#[test]
fn actual_permission_error_observed_without_reentering_authority() {
    let (dir, descriptor, fence) = setup();
    let state = AuthorizedFileState::new(descriptor.as_fd(), NAME, &fence).unwrap();
    let provider = state.bind(descriptor.as_fd(), &fence).unwrap();
    let version = provider.commit(NAME, b"old", None).unwrap();
    fs::set_permissions(dir.path(), fs::Permissions::from_mode(0o500)).unwrap();
    let result = provider.commit(NAME, b"new", Some(version));
    fs::set_permissions(dir.path(), fs::Permissions::from_mode(0o755)).unwrap();
    assert_eq!(result, Err(StorageError::Unavailable));
    assert!(fence.denied.load(Ordering::SeqCst));
    assert_eq!(fs::read(dir.path().join(NAME)).unwrap(), b"old");
}

#[test]
fn retirement_settles_only_a_published_candidate_and_never_restores_a_missing_target() {
    for (stage, remove_target) in [
        (Stage::Published, false),
        (Stage::BeforePublish, false),
        (Stage::Published, true),
    ] {
        let (dir, descriptor, fence) = setup();
        let state = AuthorizedFileState::new(descriptor.as_fd(), NAME, &fence).unwrap();
        let provider = state.bind(descriptor.as_fd(), &fence).unwrap();
        let version = provider.commit(NAME, b"old", None).unwrap();
        assert!(
            provider
                .inner
                .commit_with_hook(NAME, b"new", Some(version), |point| {
                    if point == stage {
                        Err(injected())
                    } else {
                        Ok(())
                    }
                })
                .is_err()
        );
        let target = dir.path().join(NAME);
        let intent = dir.path().join(Paths::authorized(NAME).unwrap().intent);
        assert!(intent.exists());
        let observed = provider.read_with_pending_transaction(NAME).unwrap().bytes;
        if remove_target {
            fs::remove_file(&target).unwrap();
            assert_eq!(
                provider.settle_published(NAME, &observed),
                Err(StorageError::ExternalModification)
            );
            assert!(!target.exists());
            assert!(intent.exists());
        } else if stage == Stage::BeforePublish {
            assert_eq!(
                provider.settle_published(NAME, &observed),
                Err(StorageError::Conflict)
            );
            assert_eq!(fs::read(&target).unwrap(), b"old");
            assert!(intent.exists());
        } else {
            provider.settle_published(NAME, &observed).unwrap();
            assert_eq!(provider.read_snapshot(NAME).unwrap().bytes, b"new");
            assert!(!intent.exists());
        }
    }
}

#[test]
fn revocation_at_publication_boundaries_keeps_uncertainty_and_recovery() {
    for stage in [Stage::BeforePublish, Stage::Published] {
        let (dir, descriptor, fence) = setup();
        let state = AuthorizedFileState::new(descriptor.as_fd(), NAME, &fence).unwrap();
        let provider = state.bind(descriptor.as_fd(), &fence).unwrap();
        let version = provider.commit(NAME, b"old", None).unwrap();
        assert_eq!(
            provider
                .inner
                .commit_with_hook(NAME, b"new", Some(version), |point| {
                    if point == stage {
                        fence.revoked.store(true, Ordering::SeqCst);
                    }
                    Ok(())
                }),
            Err(if stage == Stage::Published {
                StorageError::CommitUncertain
            } else {
                StorageError::Unavailable
            })
        );
        assert_eq!(
            fs::read(dir.path().join(NAME)).unwrap(),
            if stage == Stage::Published {
                b"new"
            } else {
                b"old"
            }
        );
        let fresh_fence = Fence::default();
        let fresh_state = AuthorizedFileState::new(descriptor.as_fd(), NAME, &fresh_fence).unwrap();
        let fresh = fresh_state.bind(descriptor.as_fd(), &fresh_fence).unwrap();
        assert_eq!(
            fresh.recover(NAME).unwrap(),
            if stage == Stage::Published {
                Recovery::Published
            } else {
                Recovery::Aborted
            }
        );
    }
}

#[test]
fn missing_target_restores_only_verified_backup() {
    for corrupt in [false, true] {
        let (dir, descriptor, fence) = setup();
        let state = AuthorizedFileState::new(descriptor.as_fd(), NAME, &fence).unwrap();
        let provider = state.bind(descriptor.as_fd(), &fence).unwrap();
        let version = provider.commit(NAME, b"old", None).unwrap();
        assert!(
            provider
                .inner
                .commit_with_hook(NAME, b"new", Some(version), |stage| {
                    if stage == Stage::IntentSynced {
                        Err(injected())
                    } else {
                        Ok(())
                    }
                })
                .is_err()
        );
        fs::remove_file(dir.path().join(NAME)).unwrap();
        if corrupt {
            let paths = Paths::authorized(NAME).unwrap();
            fs::write(dir.path().join(paths.backup), b"corrupt").unwrap();
            assert_eq!(provider.recover(NAME), Err(StorageError::RecoveryRequired));
            assert!(!dir.path().join(NAME).exists());
            assert_eq!(
                fs::read(dir.path().join(".keeplune-transaction.new")).unwrap(),
                b"new"
            );
        } else {
            assert_eq!(provider.recover(NAME), Ok(Recovery::RestoredBackup));
            assert_eq!(provider.read_snapshot(NAME).unwrap().bytes, b"old");
        }
    }
}

#[test]
fn corrupt_or_unbound_journal_does_not_discard_recovery_evidence() {
    use sha2::{Digest, Sha256};
    for mode in ["checksum", "scope", "legacy"] {
        let (dir, descriptor, fence) = setup();
        let state = AuthorizedFileState::new(descriptor.as_fd(), NAME, &fence).unwrap();
        let provider = state.bind(descriptor.as_fd(), &fence).unwrap();
        let version = provider.commit(NAME, b"old", None).unwrap();
        assert!(
            provider
                .inner
                .commit_with_hook(NAME, b"new", Some(version), |stage| {
                    if stage == Stage::IntentSynced {
                        Err(injected())
                    } else {
                        Ok(())
                    }
                })
                .is_err()
        );
        let path = dir.path().join(".keeplune-transaction.intent");
        let mut bytes = fs::read(&path).unwrap();
        assert_eq!(bytes.len(), 137);
        bytes[8] ^= 1;
        if mode == "scope" {
            let sum = Sha256::digest(&bytes[..105]);
            bytes[105..].copy_from_slice(&sum);
        } else if mode == "legacy" {
            bytes = b"KLSTORE1".to_vec();
            bytes.extend_from_slice(&[0; 65]);
            let sum = Sha256::digest(&bytes);
            bytes.extend_from_slice(&sum);
        }
        fs::write(&path, &bytes).unwrap();
        assert_eq!(
            provider.recover(NAME),
            Err(if mode == "checksum" {
                StorageError::RecoveryRequired
            } else {
                StorageError::Conflict
            })
        );
        assert_eq!(fs::read(path).unwrap(), bytes);
        assert_eq!(fs::read(dir.path().join(NAME)).unwrap(), b"old");
        assert_eq!(
            fs::read(dir.path().join(".keeplune-transaction.new")).unwrap(),
            b"new"
        );
    }
}

#[test]
fn orphan_hardlink_cleanup_keeps_distinct_target_entry() {
    let (dir, descriptor, fence) = setup();
    fs::write(
        dir.path().join(".keeplune-transaction.new"),
        b"synthetic candidate",
    )
    .unwrap();
    fs::hard_link(
        dir.path().join(".keeplune-transaction.new"),
        dir.path().join(NAME),
    )
    .unwrap();
    let state = AuthorizedFileState::new(descriptor.as_fd(), NAME, &fence).unwrap();
    let provider = state.bind(descriptor.as_fd(), &fence).unwrap();
    assert_eq!(provider.recover(NAME), Ok(Recovery::Aborted));
    assert_eq!(
        provider.commit(NAME, b"other", None),
        Err(StorageError::Conflict)
    );
    assert_eq!(
        fs::read(dir.path().join(NAME)).unwrap(),
        b"synthetic candidate"
    );
    assert!(!dir.path().join(".keeplune-transaction.new").exists());
}
