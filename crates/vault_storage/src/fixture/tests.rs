use super::*;
use std::os::unix::fs::{PermissionsExt, symlink};
use vault_application::storage::{ConditionalReplace, MAX_SNAPSHOT_BYTES};

const NAME: &str = "vault.kdbx";

#[test]
fn provider_keeps_its_temporary_workspace_alive() {
    let provider = {
        let workspace = FixtureWorkspace::create().unwrap();
        workspace.provider().unwrap()
    };
    provider
        .commit(NAME, b"synthetic encrypted snapshot", None)
        .unwrap();
    assert_eq!(
        provider.read_snapshot(NAME).unwrap().bytes,
        b"synthetic encrypted snapshot"
    );
}

#[test]
fn create_replace_reopen_and_backup_use_opaque_versions() {
    let workspace = FixtureWorkspace::create().unwrap();
    let provider = workspace.provider().unwrap();
    let version = provider
        .commit(NAME, b"synthetic encrypted old", None)
        .unwrap();
    assert_eq!(provider.read_snapshot(NAME).unwrap().version, version);
    assert_eq!(
        provider.commit(NAME, b"duplicate", None),
        Err(StorageError::Conflict)
    );
    let next = provider
        .commit(NAME, b"synthetic encrypted new", Some(version))
        .unwrap();
    assert_ne!(next, version);
    assert_eq!(
        provider.backup_bytes(NAME).unwrap(),
        b"synthetic encrypted old"
    );
    assert_eq!(
        provider.commit(NAME, b"stale", Some(version)),
        Err(StorageError::Conflict)
    );
    assert_eq!(
        provider.read_snapshot(NAME).unwrap().bytes,
        b"synthetic encrypted new"
    );
    let reopened = workspace.provider().unwrap();
    assert_eq!(
        reopened.commit(NAME, b"foreign version", Some(next)),
        Err(StorageError::Conflict)
    );
    let fresh = reopened.read_snapshot(NAME).unwrap();
    assert_ne!(fresh.version, next);
    reopened
        .commit(NAME, b"third", Some(fresh.version))
        .unwrap();
    assert_eq!(
        reopened.backup_bytes(NAME).unwrap(),
        b"synthetic encrypted new"
    );
    assert_eq!(
        fs::metadata(workspace.path().join(NAME))
            .unwrap()
            .permissions()
            .mode()
            & 0o777,
        0o600
    );
}

#[test]
fn two_providers_and_external_replacements_cannot_use_stale_observations() {
    let workspace = FixtureWorkspace::create().unwrap();
    let first = workspace.provider().unwrap();
    let second = workspace.provider().unwrap();
    first.commit(NAME, b"old", None).unwrap();
    let a = first.read_snapshot(NAME).unwrap();
    let b = second.read_snapshot(NAME).unwrap();
    second.commit(NAME, b"new", Some(b.version)).unwrap();
    assert_eq!(
        first.commit(NAME, b"stale", Some(a.version)),
        Err(StorageError::ExternalModification)
    );
    let current = first.read_snapshot(NAME).unwrap();
    let outside = workspace.path().join("external.kdbx");
    fs::write(&outside, b"external").unwrap();
    fs::rename(&outside, workspace.path().join(NAME)).unwrap();
    assert_eq!(
        first.commit(NAME, b"stale", Some(current.version)),
        Err(StorageError::ExternalModification)
    );
    let current = first.read_snapshot(NAME).unwrap();
    let result = first.commit_with_hook(NAME, b"candidate", Some(current.version), |stage| {
        if stage == Stage::BeforePublish {
            fs::write(workspace.path().join(NAME), b"external concurrent edit")?;
        }
        Ok(())
    });
    assert_eq!(result, Err(StorageError::ExternalModification));
    assert_eq!(first.recover(NAME), Err(StorageError::Conflict));
    assert_eq!(
        fs::read(workspace.path().join(NAME)).unwrap(),
        b"external concurrent edit"
    );
    assert!(workspace.path().join(format!(".{NAME}.intent")).exists());
}

#[test]
fn failures_before_publication_preserve_original_and_after_publication_are_uncertain() {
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
        let workspace = FixtureWorkspace::create().unwrap();
        let provider = workspace.provider().unwrap();
        let version = provider.commit(NAME, b"complete-old", None).unwrap();
        let result = provider.commit_with_hook(NAME, b"complete-new", Some(version), |current| {
            if current == stage {
                return Err(io::ErrorKind::StorageFull.into());
            }
            Ok(())
        });
        assert_eq!(
            result,
            Err(if index >= 5 {
                StorageError::CommitUncertain
            } else {
                StorageError::Unavailable
            })
        );
        let restarted = workspace.provider().unwrap();
        restarted.recover(NAME).unwrap();
        assert_eq!(
            restarted.read_snapshot(NAME).unwrap().bytes,
            if index >= 5 {
                b"complete-new"
            } else {
                b"complete-old"
            }
        );
    }
}

#[test]
fn missing_target_restores_only_verified_backup_and_corrupt_journal_is_preserved() {
    let workspace = FixtureWorkspace::create().unwrap();
    let provider = workspace.provider().unwrap();
    let version = provider.commit(NAME, b"complete-old", None).unwrap();
    let result = provider.commit_with_hook(NAME, b"complete-new", Some(version), |stage| {
        if stage == Stage::IntentSynced {
            return Err(io::ErrorKind::PermissionDenied.into());
        }
        Ok(())
    });
    assert_eq!(result, Err(StorageError::Unavailable));
    assert_eq!(
        provider.read_snapshot(NAME).err(),
        Some(StorageError::RecoveryRequired)
    );
    fs::remove_file(workspace.path().join(NAME)).unwrap();
    assert_eq!(provider.recover(NAME), Ok(Recovery::RestoredBackup));
    assert_eq!(provider.read_snapshot(NAME).unwrap().bytes, b"complete-old");
    let version = provider.read_snapshot(NAME).unwrap().version;
    let _ = provider.commit_with_hook(NAME, b"complete-new", Some(version), |stage| {
        if stage == Stage::IntentSynced {
            return Err(io::ErrorKind::PermissionDenied.into());
        }
        Ok(())
    });
    fs::write(workspace.path().join(format!(".{NAME}.intent")), b"corrupt").unwrap();
    assert_eq!(provider.recover(NAME), Err(StorageError::RecoveryRequired));
    assert!(workspace.path().join(format!(".{NAME}.new")).exists());
    assert_eq!(
        fs::read(workspace.path().join(NAME)).unwrap(),
        b"complete-old"
    );
}

#[test]
fn traversal_symlinks_oversize_and_unmarked_directories_are_rejected() {
    let workspace = FixtureWorkspace::create().unwrap();
    let provider = workspace.provider().unwrap();
    for locator in [
        "../vault.kdbx",
        "/vault.kdbx",
        ".vault.kdbx",
        "sub/vault.kdbx",
        "",
    ] {
        assert_eq!(
            provider.commit(locator, b"fixture", None),
            Err(StorageError::InvalidLocator)
        );
    }
    let outside = tempfile::tempdir().unwrap();
    fs::write(outside.path().join(NAME), b"outside-fixture").unwrap();
    symlink(outside.path().join(NAME), workspace.path().join(NAME)).unwrap();
    assert_eq!(
        provider.commit(NAME, b"fixture", None),
        Err(StorageError::InvalidLocator)
    );
    assert_eq!(
        provider.read_snapshot(NAME).err(),
        Some(StorageError::InvalidLocator)
    );
    assert_eq!(
        fs::read(outside.path().join(NAME)).unwrap(),
        b"outside-fixture"
    );
    assert_eq!(
        provider.commit("large.kdbx", &vec![0; MAX_SNAPSHOT_BYTES + 1], None),
        Err(StorageError::ResourceLimit)
    );
    assert!(LocalFixtureProvider::open_fixture(outside.path()).is_err());
    assert_eq!(
        provider.capabilities().conditional_replace,
        ConditionalReplace::CooperatingWriters
    );
    assert!(!provider.capabilities().power_loss_durability_verified);
}

#[test]
fn lock_contention_fails_without_mutating_files() {
    let workspace = FixtureWorkspace::create().unwrap();
    let provider = workspace.provider().unwrap();
    let paths = provider.paths(NAME).unwrap();
    let _lock = lock(&paths.lock).unwrap();
    assert_eq!(
        provider.commit(NAME, b"fixture", None),
        Err(StorageError::Conflict)
    );
    assert!(!paths.target.exists());
}

#[test]
fn filesystem_permission_denial_preserves_original() {
    let workspace = FixtureWorkspace::create().unwrap();
    let provider = workspace.provider().unwrap();
    let version = provider.commit(NAME, b"complete-old", None).unwrap();
    fs::set_permissions(workspace.path(), fs::Permissions::from_mode(0o500)).unwrap();
    let result = provider.commit(NAME, b"new-denied", Some(version));
    let original = fs::read(workspace.path().join(NAME)).unwrap();
    fs::set_permissions(workspace.path(), fs::Permissions::from_mode(0o700)).unwrap();
    assert_eq!(result, Err(StorageError::Unavailable));
    assert_eq!(original, b"complete-old");
}

#[test]
fn corrupt_backup_does_not_restore_or_discard_pending_new_file() {
    let workspace = FixtureWorkspace::create().unwrap();
    let provider = workspace.provider().unwrap();
    let version = provider.commit(NAME, b"complete-old", None).unwrap();
    let _ = provider.commit_with_hook(NAME, b"complete-new", Some(version), |stage| {
        if stage == Stage::IntentSynced {
            return Err(io::ErrorKind::Interrupted.into());
        }
        Ok(())
    });
    fs::remove_file(workspace.path().join(NAME)).unwrap();
    fs::write(
        workspace.path().join(format!(".{NAME}.bak")),
        b"corrupt-backup",
    )
    .unwrap();
    assert_eq!(provider.recover(NAME), Err(StorageError::RecoveryRequired));
    assert!(!workspace.path().join(NAME).exists());
    assert_eq!(
        fs::read(workspace.path().join(format!(".{NAME}.new"))).unwrap(),
        b"complete-new"
    );
}
