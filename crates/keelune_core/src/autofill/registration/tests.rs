use super::*;
use serde_json::Value;
use tempfile::TempDir;

const GRANT: &str = "synthetic-directory-reference";
const BINARY: &str = "/Synthetic/Keelune.app/Contents/Helpers/KeeluneNativeMessagingHost";

fn pick(token: Token) -> Outcome {
    Outcome::DirectoryPicked {
        token,
        result: Ok(Some(GRANT.into())),
    }
}

fn resolve(token: Token) -> Outcome {
    Outcome::BundleExecutablePathResolved {
        token,
        result: Ok(BINARY.into()),
    }
}

fn prepare_write(dir: &Path) -> Registration {
    let mut reg = Registration::new(dir);
    assert!(reg.start(1).is_empty());
    assert!(!dir.join(SETTINGS).exists());
    assert!(reg.set_enabled(true, 2).is_empty());
    assert!(
        matches!(reg.authorize(3).as_slice(), [Effect::PickDirectory { token: 3, suggested_path }] if suggested_path == DIRECTORY)
    );
    assert!(
        matches!(reg.outcome(&pick(3), 4).as_slice(), [Effect::BundleExecutablePath { token: 4, name }] if name == HELPER)
    );
    let effects = reg.outcome(&resolve(4), 5);
    let [
        Effect::WriteDirectoryFile {
            token: 5,
            dir_ref,
            file_name,
            bytes,
        },
    ] = effects.as_slice()
    else {
        panic!("expected a manifest write")
    };
    assert_eq!(dir_ref, GRANT);
    assert_eq!(file_name, MANIFEST_FILENAME);
    assert_eq!(Path::new(file_name).components().count(), 1);
    let manifest: Value = serde_json::from_slice(bytes).unwrap();
    assert_eq!(manifest["path"], BINARY);
    reg
}

fn prepare_listen(dir: &Path) -> Registration {
    let mut reg = prepare_write(dir);
    assert_eq!(reg.claim_write(5), Some(true));
    assert_eq!(reg.claim_write(5), Some(false));
    assert!(
        matches!(reg.outcome(&Outcome::DirectoryFileWritten { token: 5, result: Ok(()) }, 6).as_slice(),
        [Effect::LocalIpcListen { token: 6, endpoint }] if endpoint == ENDPOINT)
    );
    assert!(!reg.accepts_ipc());
    reg
}

fn online(dir: &Path) -> Registration {
    let mut reg = prepare_listen(dir);
    assert!(
        reg.outcome(
            &Outcome::LocalIpcListening {
                token: 6,
                result: Ok(())
            },
            7
        )
        .is_empty()
    );
    assert!(reg.accepts_ipc());
    reg
}

#[test]
fn disable_stops_before_cleanup_and_restart_reuses_the_grant() {
    let dir = TempDir::new().unwrap();
    let mut reg = online(dir.path());
    assert!(
        matches!(reg.set_enabled(false, 8).as_slice(), [Effect::LocalIpcStop { token: 8, endpoint }] if endpoint == ENDPOINT)
    );
    assert!(!reg.accepts_ipc());
    assert!(
        matches!(reg.outcome(&Outcome::LocalIpcStopped { token: 8, result: Ok(()) }, 9).as_slice(),
        [Effect::DeleteDirectoryFile { token: 9, dir_ref, file_name }] if dir_ref == GRANT && file_name == MANIFEST_FILENAME)
    );
    assert!(
        reg.outcome(
            &Outcome::DirectoryFileDeleted {
                token: 9,
                result: Ok(())
            },
            10
        )
        .is_empty()
    );
    let mut reg = Registration::new(dir.path());
    assert!(!reg.enabled());
    assert!(reg.authorized());
    assert!(reg.start(11).is_empty());
    assert!(matches!(
        reg.set_enabled(true, 12).as_slice(),
        [Effect::BundleExecutablePath { token: 12, .. }]
    ));
}

#[test]
fn shutdown_keeps_installation_and_next_launch_resolves_current_bundle() {
    let dir = TempDir::new().unwrap();
    let mut reg = online(dir.path());
    assert!(matches!(
        reg.shutdown(8).as_slice(),
        [Effect::LocalIpcStop { token: 8, .. }]
    ));
    assert!(!reg.accepts_ipc());
    assert!(
        reg.outcome(
            &Outcome::LocalIpcStopped {
                token: 8,
                result: Ok(())
            },
            9
        )
        .is_empty()
    );
    let mut reg = Registration::new(dir.path());
    assert!(reg.enabled());
    assert!(reg.authorized());
    assert!(matches!(
        reg.start(10).as_slice(),
        [Effect::BundleExecutablePath { token: 10, .. }]
    ));
}

#[test]
fn revoke_and_restart_retries_cleanup_before_releasing_grant() {
    let dir = TempDir::new().unwrap();
    let mut reg = online(dir.path());
    assert!(matches!(
        reg.revoke_directory(8).as_slice(),
        [Effect::LocalIpcStop { token: 8, .. }]
    ));
    assert!(!reg.authorized());
    let mut reg = Registration::new(dir.path());
    assert!(!reg.enabled());
    assert!(!reg.accepts_ipc());
    assert!(matches!(
        reg.start(9).as_slice(),
        [Effect::DeleteDirectoryFile { token: 9, .. }]
    ));
    assert!(
        reg.outcome(
            &Outcome::DirectoryFileDeleted {
                token: 9,
                result: Err(FileError::PermissionDenied)
            },
            10
        )
        .is_empty()
    );
    assert!(matches!(
        reg.issue(),
        Some(AutofillIssue::Directory(FileError::PermissionDenied))
    ));
    assert!(matches!(
        reg.revoke_directory(11).as_slice(),
        [Effect::DeleteDirectoryFile { token: 11, .. }]
    ));
    assert!(
        matches!(reg.outcome(&Outcome::DirectoryFileDeleted { token: 11, result: Err(FileError::NotFound) }, 12).as_slice(),
        [Effect::ReleaseReference { reference }] if reference == GRANT)
    );
    let mut reg = Registration::new(dir.path());
    assert!(!reg.authorized());
    assert!(reg.start(13).is_empty());
}

#[test]
fn late_picker_after_disable_or_shutdown_releases_unused_grant() {
    for shutdown in [true, false] {
        let dir = TempDir::new().unwrap();
        let mut reg = Registration::new(dir.path());
        reg.set_enabled(true, 1);
        reg.authorize(2);
        if shutdown {
            reg.shutdown(3);
        } else {
            reg.set_enabled(false, 3);
        }
        assert!(
            matches!(reg.outcome(&pick(2), 4).as_slice(), [Effect::ReleaseReference { reference }] if reference == GRANT)
        );
        assert!(!reg.authorized());
        assert!(!reg.accepts_ipc());
        assert!(!Registration::new(dir.path()).authorized());
    }
}

#[test]
fn unclaimed_write_is_cancelled_and_claimed_late_write_is_removed() {
    for claimed in [true, false] {
        let dir = TempDir::new().unwrap();
        let mut reg = prepare_write(dir.path());
        if claimed {
            assert_eq!(reg.claim_write(5), Some(true));
        }
        assert!(reg.set_enabled(false, 6).is_empty());
        assert_ne!(reg.claim_write(5), Some(true));
        assert_eq!(reg.busy(), claimed);
        let effects = reg.outcome(
            &Outcome::DirectoryFileWritten {
                token: 5,
                result: Ok(()),
            },
            7,
        );
        if claimed {
            assert!(matches!(
                effects.as_slice(),
                [Effect::DeleteDirectoryFile { token: 7, .. }]
            ));
        } else {
            assert!(effects.is_empty());
        }
        assert!(!reg.accepts_ipc());
    }
}

#[test]
fn obsolete_listener_cannot_become_active_even_if_reenabled() {
    let dir = TempDir::new().unwrap();
    let mut reg = prepare_listen(dir.path());
    reg.set_enabled(false, 7);
    reg.set_enabled(true, 8);
    assert!(
        reg.outcome(
            &Outcome::LocalIpcListening {
                token: 70,
                result: Ok(())
            },
            9
        )
        .is_empty()
    );
    assert!(reg.busy());
    assert!(matches!(
        reg.outcome(
            &Outcome::LocalIpcListening {
                token: 6,
                result: Ok(())
            },
            10
        )
        .as_slice(),
        [Effect::LocalIpcStop { token: 10, .. }]
    ));
    assert!(!reg.accepts_ipc());
    assert!(matches!(
        reg.outcome(
            &Outcome::LocalIpcStopped {
                token: 10,
                result: Ok(())
            },
            11
        )
        .as_slice(),
        [Effect::BundleExecutablePath { token: 11, .. }]
    ));
}

#[test]
fn picker_cancel_and_failed_storage_do_not_publish_grants() {
    let dir = TempDir::new().unwrap();
    let mut reg = Registration::new(dir.path());
    reg.authorize(1);
    assert!(
        reg.outcome(
            &Outcome::DirectoryPicked {
                token: 1,
                result: Ok(None)
            },
            2
        )
        .is_empty()
    );
    assert!(!reg.authorized());
    reg.authorize(3);
    reg.outcome(
        &Outcome::DirectoryPicked {
            token: 3,
            result: Err(FileError::PermissionDenied),
        },
        4,
    );
    assert!(matches!(
        reg.issue(),
        Some(AutofillIssue::Directory(FileError::PermissionDenied))
    ));
    fs::create_dir(dir.path().join(SETTINGS)).unwrap();
    reg.authorize(5);
    assert!(matches!(
        reg.outcome(&pick(5), 6).as_slice(),
        [Effect::ReleaseReference { .. }]
    ));
    assert!(!reg.authorized());
    assert!(matches!(
        reg.issue(),
        Some(AutofillIssue::Directory(FileError::Io))
    ));
}

#[test]
fn invalid_helper_and_write_errors_leave_ipc_closed() {
    let dir = TempDir::new().unwrap();
    let mut reg = prepare_write(dir.path());
    assert_eq!(reg.claim_write(5), Some(true));
    reg.outcome(
        &Outcome::DirectoryFileWritten {
            token: 5,
            result: Err(FileError::PermissionDenied),
        },
        6,
    );
    assert!(matches!(
        reg.issue(),
        Some(AutofillIssue::Directory(FileError::PermissionDenied))
    ));
    assert!(!reg.accepts_ipc());
    assert!(matches!(
        reg.authorize(7).as_slice(),
        [Effect::BundleExecutablePath { token: 7, .. }]
    ));
    reg.outcome(
        &Outcome::BundleExecutablePathResolved {
            token: 7,
            result: Ok("../bad".into()),
        },
        8,
    );
    assert!(matches!(
        reg.issue(),
        Some(AutofillIssue::Directory(FileError::InvalidReference))
    ));
    assert!(!reg.accepts_ipc());
}

#[test]
fn listener_failure_reports_connection_and_the_same_intent_retries() {
    let dir = TempDir::new().unwrap();
    let mut reg = prepare_listen(dir.path());
    assert!(
        reg.outcome(
            &Outcome::LocalIpcListening {
                token: 6,
                result: Err(FileError::Io)
            },
            7
        )
        .is_empty()
    );
    assert!(matches!(reg.issue(), Some(AutofillIssue::Connection)));
    assert!(!reg.accepts_ipc());
    assert!(matches!(
        reg.set_enabled(true, 8).as_slice(),
        [Effect::LocalIpcListen { token: 8, .. }]
    ));
    reg.outcome(
        &Outcome::LocalIpcListening {
            token: 8,
            result: Ok(()),
        },
        9,
    );
    reg.set_enabled(false, 10);
    reg.outcome(
        &Outcome::LocalIpcStopped {
            token: 10,
            result: Err(FileError::Io),
        },
        11,
    );
    assert!(matches!(reg.issue(), Some(AutofillIssue::Connection)));
    assert!(!reg.accepts_ipc());
    assert!(matches!(
        reg.set_enabled(false, 12).as_slice(),
        [Effect::LocalIpcStop { token: 12, .. }]
    ));
    assert!(matches!(
        reg.outcome(
            &Outcome::LocalIpcStopped {
                token: 12,
                result: Err(FileError::NotFound)
            },
            13
        )
        .as_slice(),
        [Effect::DeleteDirectoryFile { token: 13, .. }]
    ));
}
