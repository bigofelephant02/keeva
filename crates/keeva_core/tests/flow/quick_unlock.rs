//! Device enrollment, cancellation and recovery through the same intents as the UI.

use super::support::{self, Fixture, PASSWORD, SENTINEL};
use keepass::db::fields;
use keeva_core::{AccessActionKind, AccessIntent, AccessPhase, Effect, KeychainError, Outcome};

use keeva_platform::Platform;

fn add_orphan(f: &mut Fixture) {
    f.platform
        .keychain_put(
            "orphan",
            &[],
            keeva_core::KeychainPolicy::BiometryCurrentSet,
            None,
        )
        .unwrap();
}

fn failed_delete(effect: &Effect) -> Option<Outcome> {
    match effect {
        Effect::KeychainDelete { token, .. } => Some(Outcome::KeychainDeleted {
            token: *token,
            result: Err(KeychainError::Failed),
        }),
        _ => None,
    }
}

fn restart_with_fault(f: &mut Fixture, fault: impl FnMut(&Effect) -> Option<Outcome>) {
    f.core = keeva_core::Core::new();
    let reply = f.core.start(f.dir.path().into());
    support::drive_with(&f.core, &mut f.platform, reply, 0, fault);
}

fn enrolled(f: &mut Fixture) -> String {
    let id = f.open("/syn/a.kdbx");
    f.unlock(&id, PASSWORD);
    assert!(!configured(f, &id));
    f.run(f.core.set_quick_unlock(&id, true, 0));
    assert!(configured(f, &id));
    assert_eq!(f.platform.keychain().len(), 1);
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
    let stored = f.platform.keychain().values().next().unwrap().clone();
    assert!(
        !stored
            .windows(PASSWORD.len())
            .any(|s| s == PASSWORD.as_bytes())
    );
    f.run(f.core.submit_access_at(AccessIntent::QuickUnlock(id), 0));
    assert_eq!(f.platform.last_interactive(), Some(true));
    assert_eq!(f.core.access_view().phase, AccessPhase::Unlocked);
    let session = f.core.workspace_start(3).unwrap().session;
    let entry = support::entries(&f.core, &session, &keeva_core::workspace::Scope::All)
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
    support::drive_with(
        &f.core,
        &mut f.platform,
        f.core
            .submit_access_at(AccessIntent::QuickUnlock(id.clone()), 0),
        0,
        |effect| match effect {
            Effect::KeychainGet {
                token,
                interactive: true,
                ..
            } => Some(Outcome::KeychainRead {
                token: *token,
                result: Err(KeychainError::Cancelled),
            }),
            _ => None,
        },
    );
    assert_eq!(f.core.access_view().phase, AccessPhase::Locked);
    assert!(f.core.access_view().issue.is_none());
    assert!(configured(&f, &id));
    f.run(f.core.submit_access_at(AccessIntent::QuickUnlock(id), 0));
    assert_eq!(f.core.access_view().phase, AccessPhase::Unlocked);
}

#[test]
fn missing_device_key_invalidates_only_that_registration() {
    let mut f = Fixture::new();
    let id = enrolled(&mut f);
    f.platform.change_biometry();
    f.run(
        f.core
            .submit_access_at(AccessIntent::QuickUnlock(id.clone()), 0),
    );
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
    f.run(
        f.core
            .submit_access_at(AccessIntent::QuickUnlock(id.clone()), 0),
    );
    assert_eq!(f.core.access_view().phase, AccessPhase::Unlocked);
    f.run(f.core.lock());
    let replacement = f.platform.file_bytes("/syn/a.kdbx").unwrap().to_vec();
    f.platform.add_file("/syn/a.kdbx", &replacement, true);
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
    assert!(f.platform.keychain().is_empty());
}

#[test]
fn startup_sweep_requires_valid_registration_and_successful_enumeration() {
    let mut f = Fixture::new();
    enrolled(&mut f);
    add_orphan(&mut f);
    restart_with_fault(&mut f, |effect| match effect {
        Effect::KeychainList { token } => Some(Outcome::KeychainListed {
            token: *token,
            result: Err(KeychainError::Failed),
        }),
        _ => None,
    });
    assert_eq!(f.platform.keychain().len(), 2);
    f.restart();
    assert_eq!(f.platform.keychain().len(), 1);
    assert!(!f.platform.keychain().contains_key("orphan"));
    std::fs::write(f.dir.path().join("access-v2.json"), b"truncated").unwrap();
    add_orphan(&mut f);
    f.restart();
    assert_eq!(
        f.platform.keychain().len(),
        2,
        "an unreadable inventory must never authorize deletion"
    );
}

#[test]
fn failed_sweep_delete_keeps_the_orphan_without_looping_and_next_start_removes_it() {
    let mut f = Fixture::new();
    enrolled(&mut f);
    add_orphan(&mut f);
    restart_with_fault(&mut f, failed_delete);
    assert_eq!(f.platform.keychain().len(), 2);
    assert!(f.platform.keychain().contains_key("orphan"));
    f.restart();
    assert_eq!(f.platform.keychain().len(), 1);
    assert!(!f.platform.keychain().contains_key("orphan"));
}

#[test]
fn disabling_quick_unlock_drops_the_registration_even_when_the_item_cannot_be_deleted() {
    let mut f = Fixture::new();
    let id = enrolled(&mut f);
    support::drive_with(
        &f.core,
        &mut f.platform,
        f.core.set_quick_unlock(&id, false, 0),
        0,
        failed_delete,
    );
    assert!(!configured(&f, &id));
    assert_eq!(f.platform.keychain().len(), 1);
    f.restart();
    assert!(f.platform.keychain().is_empty());
}

#[test]
fn quick_unlock_reports_damaged_database_as_a_file_error() {
    use keeva_core::{AccessIssueKind, OpenError, ReadError};

    let mut fixture = Fixture::new();
    let id = enrolled(&mut fixture);
    let prefix = fixture.platform.file_bytes("/syn/a.kdbx").unwrap()[..12].to_vec();
    fixture.platform.rewrite("/syn/a.kdbx", &prefix);
    fixture.run(
        fixture
            .core
            .submit_access_at(AccessIntent::QuickUnlock(id.clone()), 0),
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
    let reference = fixture.platform.references().keys().next().unwrap().clone();
    let bytes = fixture.platform.file_bytes("/syn/a.kdbx").unwrap().to_vec();
    fixture.platform.add_file("/syn/other.kdbx", &bytes, true);
    fixture.open("/syn/other.kdbx");
    fixture.run(
        fixture
            .core
            .submit_access_at(AccessIntent::ForgetRecent(id.clone()), 0),
    );
    assert!(
        !fixture
            .core
            .access_view()
            .recent
            .iter()
            .any(|vault| vault.id == id)
    );
    assert!(fixture.platform.references().contains_key(&reference));
}

#[test]
fn windows_hello_quick_unlock_enrolls_with_distinct_windows_hello_policy() {
    use keeva_core::{BiometricMethod, KeychainPolicy, SystemEvent};

    let mut fixture = Fixture::new();
    let id = fixture.open("/syn/a.kdbx");
    fixture.unlock(&id, PASSWORD);
    let reply = fixture.core.system_event(SystemEvent::AppActivated);
    support::drive_with(&fixture.core, &mut fixture.platform, reply, 0, |effect| {
        if let Effect::BiometricCapability { token } = effect {
            Some(Outcome::BiometricCapability {
                token: *token,
                method: Some(BiometricMethod::WindowsHello),
            })
        } else {
            None
        }
    });
    assert_eq!(
        fixture.core.access_view().biometric,
        Some(BiometricMethod::WindowsHello)
    );

    let enroll = fixture.core.set_quick_unlock(&id, true, 0);
    let [Effect::KeychainPut { policy, .. }] = enroll.effects.as_slice() else {
        panic!("enrolling quick unlock must emit KeychainPut");
    };
    assert_eq!(*policy, KeychainPolicy::WindowsHello);
    fixture.run(enroll);
    assert!(configured(&fixture, &id));

    fixture.run(fixture.core.lock());
    fixture.run(
        fixture
            .core
            .submit_access_at(AccessIntent::QuickUnlock(id), 0),
    );
    assert_eq!(fixture.core.access_view().phase, AccessPhase::Unlocked);
}
