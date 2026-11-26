use super::*;
use crate::fixture::FixtureWorkspace;
use std::{fs as stdfs, os::fd::AsFd};
fn root(workspace: &FixtureWorkspace) -> File {
    File::open(workspace.path()).unwrap()
}

#[test]
fn rebind_preserves_versions_without_retaining_descriptor() {
    let workspace = FixtureWorkspace::create().unwrap();
    let first = root(&workspace);
    let state = FdFixtureState::new(first.as_fd()).unwrap();
    let version = state
        .bind(first.as_fd())
        .unwrap()
        .commit("vault.kdbx", b"old", None)
        .unwrap();
    drop(first);
    let second = root(&workspace);
    let provider = state.bind(second.as_fd()).unwrap();
    assert_eq!(
        provider.read_snapshot("vault.kdbx").unwrap().version,
        version
    );
    provider
        .commit("vault.kdbx", b"new", Some(version))
        .unwrap();
    assert_eq!(provider.backup_bytes("vault.kdbx").unwrap(), b"old");
    let foreign = FdFixtureState::new(second.as_fd()).unwrap();
    assert_eq!(
        foreign
            .bind(second.as_fd())
            .unwrap()
            .commit("vault.kdbx", b"other", Some(version)),
        Err(StorageError::Conflict)
    );
    let another = FixtureWorkspace::create().unwrap();
    assert!(matches!(
        state.bind(root(&another).as_fd()),
        Err(StorageError::InvalidLocator)
    ));
}
#[test]
fn refuses_unmarked_public_or_non_directory_descriptors() {
    let dir = tempfile::tempdir().unwrap();
    let file = File::open(dir.path()).unwrap();
    assert!(matches!(
        FdFixtureState::new(file.as_fd()),
        Err(StorageError::InvalidLocator)
    ));
    let workspace = FixtureWorkspace::create().unwrap();
    let marker = File::open(workspace.path().join(".synthetic-workspace")).unwrap();
    assert!(matches!(
        FdFixtureState::new(marker.as_fd()),
        Err(StorageError::InvalidLocator)
    ));
    stdfs::set_permissions(
        workspace.path(),
        std::os::unix::fs::PermissionsExt::from_mode(0o755),
    )
    .unwrap();
    assert!(matches!(
        FdFixtureState::new(root(&workspace).as_fd()),
        Err(StorageError::InvalidLocator)
    ));
}
#[test]
fn descriptor_does_not_follow_replacement_directory_path() {
    let workspace = FixtureWorkspace::create().unwrap();
    let file = root(&workspace);
    let state = FdFixtureState::new(file.as_fd()).unwrap();
    let moved = workspace.path().with_extension("moved");
    stdfs::rename(workspace.path(), &moved).unwrap();
    stdfs::create_dir(workspace.path()).unwrap();
    state
        .bind(file.as_fd())
        .unwrap()
        .commit("vault.kdbx", b"synthetic", None)
        .unwrap();
    assert_eq!(stdfs::read(moved.join("vault.kdbx")).unwrap(), b"synthetic");
    assert!(!workspace.path().join("vault.kdbx").exists());
    stdfs::remove_dir_all(moved).unwrap();
}
#[test]
fn identical_replacement_and_in_place_changes_conflict() {
    for replace in [false, true] {
        let workspace = FixtureWorkspace::create().unwrap();
        let file = root(&workspace);
        let state = FdFixtureState::new(file.as_fd()).unwrap();
        let provider = state.bind(file.as_fd()).unwrap();
        let version = provider.commit("vault.kdbx", b"old", None).unwrap();
        let path = workspace.path().join("vault.kdbx");
        if replace {
            let replacement = workspace.path().join("replacement");
            stdfs::write(&replacement, b"old").unwrap();
            stdfs::rename(replacement, &path).unwrap();
        } else {
            stdfs::write(&path, b"external").unwrap();
        }
        let external = stdfs::read(&path).unwrap();
        assert_eq!(
            provider.commit("vault.kdbx", b"ours", Some(version)),
            Err(StorageError::ExternalModification)
        );
        assert_eq!(stdfs::read(path).unwrap(), external);
    }
}
#[test]
fn refuses_symlink_and_traversal() {
    let workspace = FixtureWorkspace::create().unwrap();
    let file = root(&workspace);
    let state = FdFixtureState::new(file.as_fd()).unwrap();
    let provider = state.bind(file.as_fd()).unwrap();
    for name in [
        "../vault.kdbx",
        "/vault.kdbx",
        ".hidden.kdbx",
        "nested/vault.kdbx",
    ] {
        assert_eq!(
            provider.commit(name, b"synthetic", None),
            Err(StorageError::InvalidLocator)
        );
    }
    std::os::unix::fs::symlink(".synthetic-workspace", workspace.path().join("vault.kdbx"))
        .unwrap();
    assert!(matches!(
        provider.read_snapshot("vault.kdbx"),
        Err(StorageError::InvalidLocator)
    ));
}
#[test]
fn recover_all_error_stages_and_keep_complete_backup() {
    let stages = [
        Stage::PartialTemp,
        Stage::TempSynced,
        Stage::BackupSynced,
        Stage::IntentSynced,
        Stage::BeforePublish,
        Stage::Published,
        Stage::DirectorySynced,
        Stage::Cleaned,
    ];
    for (index, stage) in stages.into_iter().enumerate() {
        let workspace = FixtureWorkspace::create().unwrap();
        let file = root(&workspace);
        let state = FdFixtureState::new(file.as_fd()).unwrap();
        let provider = state.bind(file.as_fd()).unwrap();
        let version = provider.commit("vault.kdbx", b"old", None).unwrap();
        let error = provider
            .commit_with_hook("vault.kdbx", b"new", Some(version), |current| {
                if current == stage {
                    Err(io::Error::other("injected"))
                } else {
                    Ok(())
                }
            })
            .unwrap_err();
        assert_eq!(
            error,
            if index >= 5 {
                StorageError::CommitUncertain
            } else {
                StorageError::Unavailable
            }
        );
        let restarted = FdFixtureState::new(file.as_fd()).unwrap();
        let provider = restarted.bind(file.as_fd()).unwrap();
        provider.recover("vault.kdbx").unwrap();
        assert_eq!(
            provider.read_snapshot("vault.kdbx").unwrap().bytes,
            if index >= 5 { b"new" } else { b"old" }
        );
        if index >= 2 {
            assert_eq!(provider.backup_bytes("vault.kdbx").unwrap(), b"old");
        }
    }
}
#[test]
fn last_recheck_preserves_external_bytes_and_recovery_evidence() {
    let workspace = FixtureWorkspace::create().unwrap();
    let file = root(&workspace);
    let state = FdFixtureState::new(file.as_fd()).unwrap();
    let provider = state.bind(file.as_fd()).unwrap();
    // Seed and sync independently; this test targets the final recheck, not
    // the create transaction's returned observation. Observe just before use.
    stdfs::write(workspace.path().join("vault.kdbx"), b"old").unwrap();
    File::open(workspace.path().join("vault.kdbx"))
        .unwrap()
        .sync_all()
        .unwrap();
    let version = provider.read_snapshot("vault.kdbx").unwrap().version;
    let mut reached = false;
    assert_eq!(
        provider.commit_with_hook("vault.kdbx", b"new", Some(version), |stage| {
            if stage == Stage::BeforePublish {
                reached = true;
                stdfs::write(workspace.path().join("vault.kdbx"), b"external")?;
            }
            Ok(())
        }),
        Err(StorageError::ExternalModification)
    );
    assert!(reached);
    assert_eq!(provider.recover("vault.kdbx"), Err(StorageError::Conflict));
    assert_eq!(
        stdfs::read(workspace.path().join("vault.kdbx")).unwrap(),
        b"external"
    );
    assert!(workspace.path().join(".vault.kdbx.intent").exists());
}

#[test]
fn actual_permission_denial_preserves_original() {
    use std::os::unix::fs::PermissionsExt;
    let workspace = FixtureWorkspace::create().unwrap();
    let file = root(&workspace);
    let state = FdFixtureState::new(file.as_fd()).unwrap();
    let provider = state.bind(file.as_fd()).unwrap();
    let version = provider.commit("vault.kdbx", b"old", None).unwrap();
    stdfs::set_permissions(workspace.path(), stdfs::Permissions::from_mode(0o500)).unwrap();
    let result = provider.commit("vault.kdbx", b"new", Some(version));
    let original = stdfs::read(workspace.path().join("vault.kdbx")).unwrap();
    stdfs::set_permissions(workspace.path(), stdfs::Permissions::from_mode(0o700)).unwrap();
    assert_eq!(result, Err(StorageError::Unavailable));
    assert_eq!(original, b"old");
}

#[test]
fn missing_target_needs_verified_backup_and_corrupt_intent_is_preserved() {
    for corrupt in [false, true] {
        let workspace = FixtureWorkspace::create().unwrap();
        let file = root(&workspace);
        let state = FdFixtureState::new(file.as_fd()).unwrap();
        let provider = state.bind(file.as_fd()).unwrap();
        let version = provider.commit("vault.kdbx", b"old", None).unwrap();
        assert_eq!(
            provider.commit_with_hook("vault.kdbx", b"new", Some(version), |stage| {
                if stage == Stage::IntentSynced {
                    Err(io::Error::other("injected"))
                } else {
                    Ok(())
                }
            }),
            Err(StorageError::Unavailable)
        );
        assert!(matches!(
            provider.read_snapshot("vault.kdbx"),
            Err(StorageError::RecoveryRequired)
        ));
        stdfs::remove_file(workspace.path().join("vault.kdbx")).unwrap();
        if corrupt {
            stdfs::write(workspace.path().join(".vault.kdbx.bak"), b"corrupt").unwrap();
            assert_eq!(
                provider.recover("vault.kdbx"),
                Err(StorageError::RecoveryRequired)
            );
            assert!(!workspace.path().join("vault.kdbx").exists());
            assert_eq!(
                stdfs::read(workspace.path().join(".vault.kdbx.new")).unwrap(),
                b"new"
            );
        } else {
            assert_eq!(provider.recover("vault.kdbx"), Ok(Recovery::RestoredBackup));
            assert_eq!(provider.read_snapshot("vault.kdbx").unwrap().bytes, b"old");
            stdfs::write(workspace.path().join(".vault.kdbx.intent"), b"corrupt").unwrap();
            assert_eq!(
                provider.recover("vault.kdbx"),
                Err(StorageError::RecoveryRequired)
            );
            assert_eq!(
                stdfs::read(workspace.path().join(".vault.kdbx.intent")).unwrap(),
                b"corrupt"
            );
        }
    }
}
