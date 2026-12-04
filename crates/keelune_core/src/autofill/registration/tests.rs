use super::*;
use tempfile::TempDir;

fn listening(token: Token, result: Result<(), FileError>) -> Outcome {
    Outcome::LocalIpcListening { token, result }
}

fn stopped(token: Token, result: Result<(), FileError>) -> Outcome {
    Outcome::LocalIpcStopped { token, result }
}

fn assert_listen(effects: &[Effect], expected: Token) {
    assert!(
        matches!(effects, [Effect::LocalIpcListen { token, endpoint }] if *token == expected && endpoint == ENDPOINT)
    );
}

fn assert_stop(effects: &[Effect], expected: Token) {
    assert!(
        matches!(effects, [Effect::LocalIpcStop { token, endpoint }] if *token == expected && endpoint == ENDPOINT)
    );
}

#[test]
fn legacy_settings_restore_the_listener_and_only_the_switch_is_written() {
    let dir = TempDir::new().unwrap();
    let path = dir.path().join(SETTINGS);
    fs::write(
        &path,
        br#"{"enabled":true,"directory":"synthetic","manifest_may_exist":true,"revoking":false}"#,
    )
    .unwrap();
    let mut reg = Registration::new(dir.path());
    assert_listen(&reg.start(1), 1);
    assert!(reg.outcome(&listening(1, Ok(())), 2).is_empty());
    assert!(reg.accepts_ipc());
    assert_stop(&reg.set_enabled(false, 3), 3);
    assert!(!reg.accepts_ipc());
    assert!(reg.outcome(&stopped(3, Ok(())), 4).is_empty());
    let stored: serde_json::Value = serde_json::from_slice(&fs::read(path).unwrap()).unwrap();
    assert_eq!(stored, serde_json::json!({"enabled":false}));
    assert!(Registration::new(dir.path()).start(5).is_empty());
}

#[test]
fn reenable_waits_for_an_obsolete_listener_to_stop() {
    let dir = TempDir::new().unwrap();
    let mut reg = Registration::new(dir.path());
    assert_listen(&reg.set_enabled(true, 1), 1);
    assert!(reg.set_enabled(false, 2).is_empty());
    assert!(reg.set_enabled(true, 3).is_empty());
    assert!(reg.outcome(&stopped(1, Ok(())), 4).is_empty());
    assert!(reg.outcome(&listening(9, Ok(())), 5).is_empty());
    assert!(reg.busy());
    assert_stop(&reg.outcome(&listening(1, Ok(())), 6), 6);
    assert!(!reg.accepts_ipc());
    assert_listen(&reg.outcome(&stopped(6, Ok(())), 7), 7);
    assert!(reg.outcome(&listening(1, Ok(())), 8).is_empty());
    assert!(!reg.accepts_ipc());
    assert!(reg.outcome(&listening(7, Ok(())), 9).is_empty());
    assert!(reg.accepts_ipc());
}

#[test]
fn shutdown_during_listen_rejects_its_receipt_and_preserves_the_switch() {
    let dir = TempDir::new().unwrap();
    let mut reg = Registration::new(dir.path());
    assert_listen(&reg.set_enabled(true, 1), 1);
    assert!(reg.shutdown(2).is_empty());
    assert_stop(&reg.outcome(&listening(1, Ok(())), 3), 3);
    assert!(!reg.accepts_ipc());
    assert!(reg.outcome(&stopped(3, Ok(())), 4).is_empty());
    assert!(reg.set_enabled(false, 5).is_empty());
    assert_listen(&Registration::new(dir.path()).start(6), 6);
}

#[test]
fn the_same_intent_retries_failed_listener_operations() {
    let dir = TempDir::new().unwrap();
    let mut reg = Registration::new(dir.path());
    assert_listen(&reg.set_enabled(true, 1), 1);
    assert!(reg.outcome(&listening(1, Err(FileError::Io)), 2).is_empty());
    assert!(matches!(reg.issue(), Some(AutofillIssue::Connection)));
    assert!(!reg.accepts_ipc());
    assert_listen(&reg.set_enabled(true, 3), 3);
    assert!(reg.outcome(&listening(3, Ok(())), 4).is_empty());
    assert_stop(&reg.set_enabled(false, 5), 5);
    assert!(reg.outcome(&stopped(5, Err(FileError::Io)), 6).is_empty());
    assert!(matches!(reg.issue(), Some(AutofillIssue::Connection)));
    assert!(!reg.accepts_ipc());
    assert_stop(&reg.set_enabled(false, 7), 7);
    assert!(
        reg.outcome(&stopped(7, Err(FileError::NotFound)), 8)
            .is_empty()
    );
    assert!(!reg.busy());
}

#[test]
fn enabling_retries_failed_settings_writes_before_listening() {
    let dir = TempDir::new().unwrap();
    let mut reg = Registration::new(dir.path());
    let path = dir.path().join(SETTINGS);
    fs::create_dir(&path).unwrap();
    assert!(reg.set_enabled(true, 1).is_empty());
    assert!(matches!(reg.issue(), Some(AutofillIssue::Connection)));
    assert!(!reg.accepts_ipc());
    fs::remove_dir(path).unwrap();
    assert_listen(&reg.set_enabled(true, 2), 2);
}
