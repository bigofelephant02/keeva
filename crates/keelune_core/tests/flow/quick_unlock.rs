//! Device enrollment, cancellation and recovery through the same intents as the UI.

use super::support::{self, Fixture, PASSWORD, SENTINEL};
use keelune_core::{AccessActionKind, AccessIntent, AccessPhase, FileIdentity, KeychainError};
use keepass::db::fields;

fn enrolled(f: &mut Fixture) -> String {
    let id = f.open("/syn/a.kdbx");
    f.unlock(&id, PASSWORD);
    assert!(!configured(f, &id));
    f.run(f.core.set_quick_unlock(&id, true, 0));
    assert!(configured(f, &id));
    assert_eq!(f.platform.keychain.len(), 1);
    f.run(f.core.lock());
    id
}

fn configured(f: &Fixture, id: &str) -> bool {
    f.core
        .access_view()
        .actions
        .iter()
        .any(|a| a.kind == AccessActionKind::QuickUnlock && a.id.as_deref() == Some(id))
}

#[test]
fn quick_unlock_opens_vault_without_master_password_entry() {
    let mut f = Fixture::new();
    let id = enrolled(&mut f);
    let stored = f.platform.keychain.values().next().unwrap();
    assert!(
        !stored
            .windows(PASSWORD.len())
            .any(|s| s == PASSWORD.as_bytes())
    );
    f.run(f.core.submit_access(AccessIntent::QuickUnlock(id)));
    assert_eq!(f.core.access_view().phase, AccessPhase::Unlocked);
    let session = f.core.workspace_start(3).unwrap().session;
    let entry = support::entries(&f.core, &session, &keelune_core::workspace::Scope::All)
        .unwrap()
        .into_iter()
        .find(|e| e.title.as_deref() == Some("Synthetic mail"))
        .unwrap();
    assert!(
        f.core
            .workspace_reveal(&session, &entry.id, fields::PASSWORD, 0)
            .unwrap()
            .0
            .as_str()
            == SENTINEL
    );
}

#[test]
fn cancel_retains_enrollment_and_allows_retry() {
    let mut f = Fixture::new();
    let id = enrolled(&mut f);
    f.platform.next_auth_error = Some(KeychainError::Cancelled);
    f.run(f.core.submit_access(AccessIntent::QuickUnlock(id.clone())));
    assert_eq!(f.core.access_view().phase, AccessPhase::Locked);
    assert!(f.core.access_view().issue.is_none());
    assert!(configured(&f, &id));
    f.run(f.core.submit_access(AccessIntent::QuickUnlock(id)));
    assert_eq!(f.core.access_view().phase, AccessPhase::Unlocked);
}

#[test]
fn missing_device_key_invalidates_only_that_registration() {
    let mut f = Fixture::new();
    let id = enrolled(&mut f);
    f.platform.change_biometry();
    f.run(f.core.submit_access(AccessIntent::QuickUnlock(id.clone())));
    assert!(!configured(&f, &id));
    assert_eq!(f.core.access_view().phase, AccessPhase::Locked);
    f.unlock(&id, PASSWORD);
    assert_eq!(f.core.access_view().phase, AccessPhase::Unlocked);
}

#[test]
fn reopening_compares_opened_file_identity_before_inheriting_enrollment() {
    let mut f = Fixture::new();
    let id = enrolled(&mut f);
    assert_eq!(id, f.open("/syn/a.kdbx"));
    f.run(f.core.submit_access(AccessIntent::QuickUnlock(id.clone())));
    assert_eq!(f.core.access_view().phase, AccessPhase::Unlocked);
    f.run(f.core.lock());
    f.platform.identities.insert(
        "/syn/a.kdbx".into(),
        FileIdentity {
            scope: "fixture".into(),
            value: "replacement".into(),
        },
    );
    let other = f.open("/syn/a.kdbx");
    assert_ne!(id, other);
    assert!(!configured(&f, &other));
}

#[test]
fn disable_removes_registration_and_keychain_item() {
    let mut f = Fixture::new();
    let id = enrolled(&mut f);
    f.run(f.core.set_quick_unlock(&id, false, 0));
    assert!(!configured(&f, &id));
    assert!(f.platform.keychain.is_empty());
}

#[test]
fn startup_sweep_requires_valid_registration_and_successful_enumeration() {
    let mut f = Fixture::new();
    enrolled(&mut f);
    f.platform.keychain.insert("orphan".into(), vec![]);
    f.platform.list_error = Some(KeychainError::Failed);
    f.restart();
    assert_eq!(f.platform.keychain.len(), 2);
    f.platform.list_error = None;
    f.restart();
    assert_eq!(f.platform.keychain.len(), 1);
    assert!(!f.platform.keychain.contains_key("orphan"));
    std::fs::write(f.dir.path().join("access-v2.json"), b"truncated").unwrap();
    f.platform.keychain.insert("orphan".into(), vec![]);
    f.restart();
    assert_eq!(
        f.platform.keychain.len(),
        2,
        "an unreadable inventory must never authorize deletion"
    );
}

#[test]
fn failed_sweep_delete_keeps_the_orphan_without_looping_and_next_start_removes_it() {
    let mut f = Fixture::new();
    enrolled(&mut f);
    f.platform.keychain.insert("orphan".into(), vec![]);
    f.platform.delete_error = Some(KeychainError::Failed);
    f.restart();
    assert_eq!(f.platform.keychain.len(), 2);
    assert!(f.platform.keychain.contains_key("orphan"));
    f.platform.delete_error = None;
    f.restart();
    assert_eq!(f.platform.keychain.len(), 1);
    assert!(!f.platform.keychain.contains_key("orphan"));
}

#[test]
fn disabling_quick_unlock_drops_the_registration_even_when_the_item_cannot_be_deleted() {
    let mut f = Fixture::new();
    let id = enrolled(&mut f);
    f.platform.delete_error = Some(KeychainError::Failed);
    f.run(f.core.set_quick_unlock(&id, false, 0));
    assert!(!configured(&f, &id));
    assert_eq!(f.platform.keychain.len(), 1);
    f.platform.delete_error = None;
    f.restart();
    assert!(f.platform.keychain.is_empty());
}

#[test]
fn quick_unlock_reports_damaged_database_as_a_file_error() {
    use keelune_core::{AccessIssueKind, OpenError, ReadError};

    let mut fixture = Fixture::new();
    let id = enrolled(&mut fixture);
    fixture
        .platform
        .files
        .get_mut("/syn/a.kdbx")
        .unwrap()
        .truncate(12);
    fixture.run(
        fixture
            .core
            .submit_access(AccessIntent::QuickUnlock(id.clone())),
    );
    let view = fixture.core.access_view();
    assert!(matches!(
        view.issue.unwrap().kind,
        AccessIssueKind::Open(OpenError::Read(ReadError::Corrupted))
    ));
    assert!(configured(&fixture, &id));
}

#[test]
fn forgetting_a_recent_vault_keeps_its_registered_reference() {
    let mut fixture = Fixture::new();
    let id = enrolled(&mut fixture);
    let reference = fixture.platform.references.keys().next().unwrap().clone();
    let bytes = fixture.platform.files["/syn/a.kdbx"].clone();
    fixture
        .platform
        .files
        .insert("/syn/other.kdbx".into(), bytes);
    fixture.open("/syn/other.kdbx");
    fixture.run(
        fixture
            .core
            .submit_access(AccessIntent::ForgetRecent(id.clone())),
    );
    assert!(
        !fixture
            .core
            .access_view()
            .recent
            .iter()
            .any(|vault| vault.id == id)
    );
    assert!(fixture.platform.references.contains_key(&reference));
}
