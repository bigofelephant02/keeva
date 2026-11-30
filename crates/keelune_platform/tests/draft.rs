//! Use the actual authentication boundary, synthetic KDBX bytes and the public draft commands.
mod support;

use keelune_core::{
    AccessPhase, Core, Zeroizing,
    close::{CloseReply, Scope as CloseScope},
    draft::{Change, Error, Revision, Target, Template},
    workspace::Scope,
};
use support::{Fixture, PASSWORD, SENTINEL, entries, synthetic_vault};

fn text(value: &str) -> Zeroizing<String> {
    Zeroizing::new(value.to_owned())
}

fn set(field: &str, value: &str) -> Change {
    Change::SetValue {
        field: field.to_owned(),
        value: text(value),
        edit_group: None,
    }
}

fn authenticate(fixture: &mut Fixture, path: &str) -> (String, String) {
    let id = fixture.open(path);
    fixture.unlock(&id, PASSWORD);
    let session = fixture.core.workspace_start(3).unwrap().session;
    (id, session)
}

fn writable_fixture() -> Fixture {
    Fixture::with_core(Core::with_conditional_publication)
}

#[test]
fn authenticated_history_resumes_without_merging_input_from_the_previous_session() {
    let mut f = writable_fixture();
    let (id, session) = authenticate(&mut f, "/syn/a.kdbx");
    let initial = f
        .core
        .begin_draft(
            &session,
            Target::New {
                template: Template::Login,
                group: None,
            },
        )
        .unwrap();
    let typing = |value: &str| Change::SetValue {
        field: "Title".into(),
        value: text(value),
        edit_group: Some(1),
    };
    let before = f
        .core
        .update_draft(&session, &initial.revision, 1, typing("First"))
        .unwrap();
    f.run(f.core.lock());
    assert_eq!(
        f.core
            .update_draft(&session, &before.revision, 2, Change::Undo)
            .err(),
        Some(Error::StaleSession),
    );
    f.unlock(&id, PASSWORD);
    let reopened = f.core.workspace_start(3).unwrap().session;
    let resumed = f.core.resume_draft(&reopened).unwrap().unwrap();
    assert!(resumed.can_undo && !resumed.can_redo);
    assert_eq!(
        f.core
            .update_draft(&reopened, &before.revision, 2, Change::Undo)
            .err(),
        Some(Error::StaleSession),
    );
    let edited = f
        .core
        .update_draft(&reopened, &resumed.revision, 2, typing("Second"))
        .unwrap();
    let undone = f
        .core
        .update_draft(&reopened, &edited.revision, 3, Change::Undo)
        .unwrap();
    assert!(undone.dirty && undone.can_undo && undone.can_redo);
    assert!(
        undone
            .form
            .fields
            .iter()
            .any(|field| field.name.as_str() == "Title" && field.value.as_str() == "First")
    );
    let undone = f
        .core
        .update_draft(&reopened, &undone.revision, 4, Change::Undo)
        .unwrap();
    assert!(!undone.dirty && !undone.can_undo && undone.can_redo);
}

fn close_draft(f: &mut Fixture) -> (String, String) {
    let (id, session) = authenticate(f, "/syn/a.kdbx");
    let draft = f
        .core
        .begin_draft(
            &session,
            Target::New {
                template: Template::Login,
                group: None,
            },
        )
        .unwrap();
    f.core
        .update_draft(
            &session,
            &draft.revision,
            1,
            set("Title", "Synthetic close save"),
        )
        .unwrap();
    (id, session)
}

#[test]
fn save_and_close_waits_for_readback_and_completes_only_once() {
    use keelune_core::close::Decision;
    let mut f = writable_fixture();
    close_draft(&mut f);
    assert!(matches!(
        f.core
            .request_close("save-close".into(), CloseScope::Window),
        CloseReply::Confirm { can_save: true }
    ));
    let CloseReply::StartSave(reply) = f.core.choose_close("save-close", Decision::Save) else {
        panic!("close must start the accepted draft save");
    };
    assert!(matches!(
        f.core
            .request_close("save-close".into(), CloseScope::Window),
        CloseReply::WaitForSave
    ));
    assert_eq!(f.core.access_view().phase, AccessPhase::Unlocked);
    let result = keelune_platform::drive_save(&f.core, &mut f.platform, reply);
    assert!(matches!(
        result.as_slice(),
        [keelune_core::save::Event::Saved { .. }]
    ));
    assert!(matches!(
        f.core
            .request_close("save-close".into(), CloseScope::Window),
        CloseReply::Allow(_)
    ));
    assert!(matches!(
        f.core
            .request_close("save-close".into(), CloseScope::Window),
        CloseReply::Cancel
    ));
    assert!(matches!(
        f.core
            .request_close("new-system-request".into(), CloseScope::Process),
        CloseReply::Allow(_)
    ));
    assert!(matches!(
        f.core
            .request_close("save-close".into(), CloseScope::Window),
        CloseReply::Cancel
    ));
}

#[test]
fn ordinary_core_cannot_start_or_resume_a_draft() {
    let mut f = Fixture::new();
    let (_, session) = authenticate(&mut f, "/syn/a.kdbx");
    let result = f.core.begin_draft(
        &session,
        Target::New {
            template: Template::Login,
            group: None,
        },
    );
    assert_eq!(result.err(), Some(Error::Unavailable));
    assert!(f.core.resume_draft(&session).unwrap().is_none());
}

#[test]
fn cancelling_authentication_revokes_inflight_password_for_original_and_keeps_draft() {
    use keelune_core::{AccessActionKind, AccessIntent, close::Decision};
    let mut f = writable_fixture();
    let (id, _) = close_draft(&mut f);
    let original = f.platform.files["/syn/a.kdbx"].clone();
    f.run(f.core.lock());
    let copy = "/syn/identical-copy.kdbx";
    f.platform.files.insert(copy.into(), original.clone());
    let different = f.open(copy);
    assert!(matches!(
        f.core
            .request_close("authenticate-original".into(), CloseScope::Process),
        CloseReply::Confirm { can_save: true }
    ));
    let CloseReply::Authenticate(reply) =
        f.core.choose_close("authenticate-original", Decision::Save)
    else {
        panic!("a locked draft needs authentication before save");
    };
    f.run(reply);
    let view = f.core.access_view();
    assert_eq!(view.target.unwrap().id, id);
    assert!(
        !view
            .actions
            .iter()
            .any(|action| action.kind == AccessActionKind::SelectRecent)
    );
    f.unlock(&different, PASSWORD);
    assert_eq!(f.core.access_view().phase, AccessPhase::Locked);
    let pending = f.core.submit_access(AccessIntent::UnlockWithPassword {
        id: id.clone(),
        secret: text(PASSWORD),
    });
    assert_eq!(f.core.access_view().phase, AccessPhase::Unlocking);
    let CloseReply::CancelAuthentication(reply) = f
        .core
        .choose_close("authenticate-original", Decision::Continue)
    else {
        panic!("cancellation must revoke access in flight");
    };
    f.run(reply);
    f.run(pending);
    assert_eq!(f.core.access_view().phase, AccessPhase::Locked);
    assert!(f.platform.leases.is_empty());
    assert!(f.platform.files["/syn/a.kdbx"] == original);
    f.unlock(&id, PASSWORD);
    let session = f.core.workspace_start(3).unwrap().session;
    assert!(f.core.resume_draft(&session).unwrap().unwrap().dirty);
    assert!(matches!(
        f.core
            .request_close("authenticate-original".into(), CloseScope::Process),
        CloseReply::Cancel
    ));
}

#[test]
fn authenticated_save_failure_retains_window_and_allows_another_attempt() {
    use keelune_core::close::Decision;
    let mut f = writable_fixture();
    let (id, _) = close_draft(&mut f);
    let original = f.platform.files["/syn/a.kdbx"].clone();
    f.run(f.core.lock());
    assert!(matches!(
        f.core
            .request_close("stage-fails".into(), CloseScope::Process),
        CloseReply::Confirm { can_save: true }
    ));
    let CloseReply::Authenticate(reply) = f.core.choose_close("stage-fails", Decision::Save) else {
        unreachable!()
    };
    f.run(reply);
    f.unlock(&id, "synthetic incorrect credential");
    assert!(matches!(
        f.core
            .request_close("stage-fails".into(), CloseScope::Process),
        CloseReply::Authenticate(_)
    ));
    assert!(f.platform.files["/syn/a.kdbx"] == original);
    f.unlock(&id, PASSWORD);
    let CloseReply::StartSave(reply) = f
        .core
        .request_close("stage-fails".into(), CloseScope::Process)
    else {
        unreachable!()
    };
    f.platform.fail_staging = true;
    let events = keelune_platform::drive_save(&f.core, &mut f.platform, reply);
    assert_eq!(
        events,
        [keelune_core::save::Event::Failed(
            keelune_core::save::Error::Stage
        )]
    );
    assert!(matches!(
        f.core
            .request_close("stage-fails".into(), CloseScope::Process),
        CloseReply::Cancel
    ));
    assert_eq!(f.core.access_view().phase, AccessPhase::Unlocked);
    let session = f.core.workspace_start(3).unwrap().session;
    assert!(f.core.resume_draft(&session).unwrap().unwrap().dirty);
    assert!(f.platform.files["/syn/a.kdbx"] == original);

    f.platform.fail_staging = false;
    assert!(matches!(
        f.core
            .request_close("retry-close".into(), CloseScope::Process),
        CloseReply::Confirm { can_save: true }
    ));
    let CloseReply::StartSave(reply) = f.core.choose_close("retry-close", Decision::Save) else {
        unreachable!()
    };
    assert!(matches!(
        keelune_platform::drive_save(&f.core, &mut f.platform, reply).as_slice(),
        [keelune_core::save::Event::Saved { .. }]
    ));
    assert!(matches!(
        f.core
            .request_close("retry-close".into(), CloseScope::Process),
        CloseReply::Allow(_)
    ));
}

#[test]
fn cancelling_device_authentication_cancels_the_close_request_only() {
    use keelune_core::{AccessIntent, KeychainError, close::Decision};
    let mut f = writable_fixture();
    let (id, _) = close_draft(&mut f);
    f.run(f.core.set_quick_unlock(&id, true, 0));
    f.run(f.core.lock());
    assert!(matches!(
        f.core
            .request_close("cancel-device".into(), CloseScope::Process),
        CloseReply::Confirm { can_save: true }
    ));
    let CloseReply::Authenticate(reply) = f.core.choose_close("cancel-device", Decision::Save)
    else {
        unreachable!()
    };
    f.run(reply);
    f.platform.next_auth_error = Some(KeychainError::Cancelled);
    f.run(f.core.submit_access(AccessIntent::QuickUnlock(id.clone())));
    assert_eq!(f.core.access_view().phase, AccessPhase::Locked);
    assert!(matches!(
        f.core
            .request_close("cancel-device".into(), CloseScope::Process),
        CloseReply::Cancel
    ));
    f.unlock(&id, PASSWORD);
    let session = f.core.workspace_start(3).unwrap().session;
    assert!(f.core.resume_draft(&session).unwrap().unwrap().dirty);
}

#[test]
fn cancelling_close_preserves_locked_draft_and_rejects_late_answers() {
    let mut f = writable_fixture();
    let (id, session) = authenticate(&mut f, "/syn/a.kdbx");
    let draft = f
        .core
        .begin_draft(
            &session,
            Target::New {
                template: Template::Login,
                group: None,
            },
        )
        .unwrap();
    assert!(matches!(
        f.core.request_close("clean".into(), CloseScope::Process),
        CloseReply::Allow(_)
    ));
    f.core
        .update_draft(
            &session,
            &draft.revision,
            1,
            set("Title", "Synthetic close"),
        )
        .unwrap();
    f.run(f.core.lock());

    assert!(matches!(
        f.core.request_close("first".into(), CloseScope::Process),
        CloseReply::Confirm { .. }
    ));
    assert!(matches!(
        f.core.request_close("first".into(), CloseScope::Process),
        CloseReply::Confirm { .. }
    ));
    assert!(matches!(
        f.core.request_close("first".into(), CloseScope::Window),
        CloseReply::Cancel
    ));
    assert!(matches!(
        f.core.decide_close("first", false),
        CloseReply::Cancel
    ));
    assert!(matches!(
        f.core.request_close("second".into(), CloseScope::Window),
        CloseReply::Confirm { .. }
    ));
    assert!(matches!(
        f.core.decide_close("first", true),
        CloseReply::Cancel
    ));
    f.unlock(&id, PASSWORD);
    let session = f.core.workspace_start(3).unwrap().session;
    assert!(f.core.resume_draft(&session).unwrap().unwrap().dirty);
    let CloseReply::Allow(reply) = f.core.decide_close("second", true) else {
        panic!("expected confirmed close to allow closing the main window");
    };
    f.run(reply);
    assert_eq!(f.core.access_view().phase, AccessPhase::Locked);
    f.unlock(&id, PASSWORD);
    let session = f.core.workspace_start(3).unwrap().session;
    assert!(f.core.resume_draft(&session).unwrap().is_none());
}

#[test]
fn only_an_authenticated_copy_of_the_original_file_recovers_the_last_accepted_revision() {
    let mut f = writable_fixture();
    let source = "/syn/a.kdbx";
    let copy = "/syn/duplicate.kdbx";
    f.platform
        .files
        .insert(copy.into(), f.platform.files[source].clone());
    let (id, session) = authenticate(&mut f, source);
    let entry = entries(&f.core, &session, &Scope::All).unwrap().remove(0);
    let before = f
        .core
        .begin_draft(&session, Target::Existing(entry.id))
        .unwrap();
    assert!(
        before
            .form
            .fields
            .iter()
            .any(|field| field.name.as_str() == "Password"
                && field.protected
                && field.value.as_str() == SENTINEL)
    );
    let accepted = f
        .core
        .update_draft(&session, &before.revision, 1, set("Title", "Draft mail"))
        .unwrap();
    assert!(accepted.dirty);

    let retry = f
        .core
        .update_draft(&session, &before.revision, 1, set("Title", "Draft mail"))
        .unwrap();
    assert_eq!(retry.revision, accepted.revision);
    assert_eq!(
        f.core
            .update_draft(
                &session,
                &before.revision,
                1,
                set("Title", "Different retry")
            )
            .err(),
        Some(Error::ConflictingRetry)
    );
    assert_eq!(
        f.core
            .update_draft(&session, &before.revision, 2, set("Title", "Old revision"))
            .err(),
        Some(Error::StaleRevision)
    );

    f.run(f.core.lock());
    assert_eq!(
        f.core.resume_draft(&session).err(),
        Some(Error::StaleSession)
    );
    f.unlock(&id, "");
    assert_eq!(f.core.access_view().phase, AccessPhase::Locked);
    f.unlock(&id, "incorrect");
    assert_eq!(f.core.access_view().phase, AccessPhase::Locked);

    let (_, unrelated) = authenticate(&mut f, copy);
    assert!(f.core.resume_draft(&unrelated).unwrap().is_none());
    f.run(f.core.lock());
    let (_, reopened) = authenticate(&mut f, source);
    let recovered = f.core.resume_draft(&reopened).unwrap().unwrap();
    assert!(
        recovered
            .form
            .fields
            .iter()
            .any(|field| field.name.as_str() == "Title" && field.value.as_str() == "Draft mail")
    );
    assert_ne!(recovered.revision, accepted.revision);
    let across_bridge = Revision::from_reference(&accepted.revision.reference()).unwrap();
    assert_eq!(
        f.core
            .update_draft(&reopened, &across_bridge, 2, set("Title", "Late edit"))
            .err(),
        Some(Error::StaleSession)
    );

    f.core
        .discard_draft(&reopened, &recovered.revision)
        .unwrap();
    assert!(f.core.resume_draft(&reopened).unwrap().is_none());
    assert!(f.platform.files[source] == f.platform.files[copy]);
}

#[test]
fn changing_the_encrypted_source_or_restarting_prevents_draft_recovery() {
    let mut f = writable_fixture();
    let (_, session) = authenticate(&mut f, "/syn/a.kdbx");
    let start = f
        .core
        .begin_draft(
            &session,
            Target::New {
                template: Template::Login,
                group: None,
            },
        )
        .unwrap();
    assert!(!start.dirty);
    assert!(start.form.title_required());
    f.core
        .update_draft(&session, &start.revision, 1, set("Title", "Draft only"))
        .unwrap();
    f.run(f.core.lock());
    // A new KDBX encoding of the same model changes the encrypted bottom version.
    f.platform
        .files
        .insert("/syn/a.kdbx".into(), synthetic_vault());
    let (_, reopened) = authenticate(&mut f, "/syn/a.kdbx");
    assert_eq!(
        f.core.resume_draft(&reopened).err(),
        Some(Error::BaseChanged)
    );
    f.restart();
    let (_, restarted) = authenticate(&mut f, "/syn/a.kdbx");
    assert!(f.core.resume_draft(&restarted).unwrap().is_none());
}

#[test]
fn template_changes_validate_title_and_fixed_names_before_advancing_the_revision() {
    let mut f = writable_fixture();
    let (_, session) = authenticate(&mut f, "/syn/a.kdbx");
    let first = f
        .core
        .begin_draft(
            &session,
            Target::New {
                template: Template::Login,
                group: None,
            },
        )
        .unwrap();
    assert!(first.form.title_required());
    let filled = f
        .core
        .update_draft(
            &session,
            &first.revision,
            1,
            set("Password", "synthetic-value"),
        )
        .unwrap();
    assert_eq!(
        f.core
            .update_draft(
                &session,
                &filled.revision,
                2,
                Change::RenameField {
                    field: "Password".into(),
                    name: text("Custom"),
                    edit_group: None,
                }
            )
            .err(),
        Some(Error::FixedFieldName)
    );
    assert_eq!(
        f.core
            .update_draft(
                &session,
                &filled.revision,
                2,
                Change::SetTemplate {
                    template: Template::BankCard,
                    confirmed: false,
                }
            )
            .err(),
        Some(Error::TemplateWouldRemoveFields(vec![text("Password")]))
    );

    let changed = f
        .core
        .update_draft(
            &session,
            &filled.revision,
            2,
            Change::SetTemplate {
                template: Template::BankCard,
                confirmed: true,
            },
        )
        .unwrap();
    assert!(
        changed
            .form
            .fields
            .iter()
            .all(|field| field.name.as_str() != "Password")
    );
    assert!(
        changed
            .form
            .fields
            .iter()
            .any(|field| field.name.as_str() == "卡号" && field.protected && field.fixed_name)
    );
    let titled = f
        .core
        .update_draft(
            &session,
            &changed.revision,
            3,
            set("Title", "Synthetic card"),
        )
        .unwrap();
    assert!(!titled.form.title_required());
    let tagged = f
        .core
        .update_draft(
            &session,
            &titled.revision,
            4,
            Change::SetTags(vec![text("Team"), text(" team ")]),
        )
        .unwrap();
    assert_eq!(tagged.form.tags.len(), 1);
    assert!(tagged.form.tags[0].as_str() == "Team");
    f.run(f.core.shutdown());
    assert_eq!(
        f.core.resume_draft(&session).err(),
        Some(Error::StaleSession)
    );
}

#[test]
fn draft_recovery_reauthenticates_both_factors_of_a_compound_vault() {
    use keelune_core::AccessIntent;
    use keepass::{Database, DatabaseKey, config::KdfConfig};

    let mut f = writable_fixture();
    let source = "/syn/compound.kdbx";
    let key_path = "/syn/source.keyx";
    let wrong_path = "/syn/other.keyx";
    let key = [17; 32];
    let wrong_key = [29; 32];
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    let mut bytes = Vec::new();
    db.save(
        &mut bytes,
        DatabaseKey::new()
            .with_password(PASSWORD)
            .with_keyfile(&mut key.as_slice())
            .unwrap(),
    )
    .unwrap();
    f.platform.files.insert(source.into(), bytes);
    f.platform.files.insert(key_path.into(), key.to_vec());
    f.platform
        .files
        .insert(wrong_path.into(), wrong_key.to_vec());
    f.platform.read_only.insert(key_path.into());

    let id = f.open(source);
    let choose_key = |f: &mut Fixture, path: &str| {
        f.platform.next_pick = Some(path.into());
        f.run(
            f.core
                .submit_access(AccessIntent::ChooseKeyFile(id.clone())),
        );
    };

    choose_key(&mut f, key_path);
    f.unlock(&id, PASSWORD);
    let original = f.core.workspace_start(3).unwrap().session;
    let draft = f
        .core
        .begin_draft(
            &original,
            Target::New {
                template: Template::Login,
                group: None,
            },
        )
        .unwrap();
    f.core
        .update_draft(
            &original,
            &draft.revision,
            1,
            set("Title", "Compound draft"),
        )
        .unwrap();
    f.run(f.core.lock());

    choose_key(&mut f, wrong_path);
    f.unlock(&id, PASSWORD);
    assert_eq!(f.core.access_view().phase, AccessPhase::Locked);
    choose_key(&mut f, key_path);
    f.unlock(&id, PASSWORD);
    let restored = f.core.workspace_start(3).unwrap().session;
    let draft = f.core.resume_draft(&restored).unwrap().unwrap();
    assert!(draft.form.fields.iter().any(|field| field.name.as_str() == "Title"
        && field.value.as_str() == "Compound draft"));
}
