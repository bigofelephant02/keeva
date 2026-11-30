#[path = "save/stage_recovery.rs"]
mod stage_recovery;
mod support;

use keelune_core::{
    Core, Zeroizing,
    close::{CloseReply, Scope as CloseScope},
    draft::{self, Change, Target, Template},
    save::{Claim, Effect, Error, Event, Outcome, Publication, Reply, StageSlot},
    workspace::Scope,
};
use keelune_platform::{ConditionalFilePlatform, drive_save, run_save_effect};
use support::{Fixture, PASSWORD, entries, synthetic_vault};

const PATH: &str = "/syn/a.kdbx";

#[test]
fn restart_after_publication_authenticates_the_current_location_without_publishing_again() {
    let mut fixture = Fixture::with_core(Core::with_conditional_publication);
    let (session, revision) = pending_creation(&mut fixture);
    let id = fixture.core.access_view().target.unwrap().id;
    let old_reference = fixture
        .platform
        .references
        .iter()
        .find(|(_, path)| path.as_str() == PATH)
        .unwrap()
        .0
        .clone();
    let prior = fixture.platform.files[PATH].clone();
    let prior_identity = fixture.platform.identities[PATH].clone();
    let entry_count = entries(&fixture.core, &session, &Scope::All).unwrap().len();
    let request = fixture
        .core
        .request_draft_save(&session, &revision)
        .unwrap();
    let publication = publish_effect(&mut fixture, request);
    let _receipt_lost_at_exit = run_save_effect(&fixture.core, &mut fixture.platform, publication);
    let published = fixture.platform.files[PATH].clone();
    assert!(published != prior);
    let former_path = "/syn/before-publication.kdbx".to_owned();
    fixture.platform.files.insert(former_path.clone(), prior);
    fixture
        .platform
        .identities
        .insert(former_path.clone(), prior_identity);
    fixture
        .platform
        .references
        .insert(old_reference, former_path);

    fixture.restart();
    let (events, _) = fixture.unlock(&id, PASSWORD);
    assert!(events.contains(&keelune_core::Event::Unlocked));
    let live = fixture.core.workspace_start(0).unwrap().session;
    assert_eq!(
        entries(&fixture.core, &live, &Scope::All).unwrap().len(),
        entry_count + 1
    );
    assert!(fixture.platform.files[PATH] == published);
    assert_eq!(fixture.platform.publish_attempt_count(), 1);
    fixture.restart();
    let (events, _) = fixture.unlock(&id, PASSWORD);
    assert!(events.contains(&keelune_core::Event::Unlocked));
    assert_eq!(fixture.platform.publish_attempt_count(), 1);
}

#[test]
fn restart_from_the_original_requires_authentication_and_publishes_the_same_stage_once() {
    let mut fixture = Fixture::with_core(Core::with_conditional_publication);
    let (session, revision) = pending_creation(&mut fixture);
    let id = fixture.core.access_view().target.unwrap().id;
    let original_count = entries(&fixture.core, &session, &Scope::All).unwrap().len();
    let request = fixture
        .core
        .request_draft_save(&session, &revision)
        .unwrap();
    let publication = publish_effect(&mut fixture, request);
    let Effect::Publish {
        prepared_digest, ..
    } = publication
    else {
        unreachable!()
    };
    let original = fixture.platform.files[PATH].clone();

    fixture.restart();
    let (events, _) = fixture.unlock(&id, "synthetic wrong password");
    assert!(!events.contains(&keelune_core::Event::Unlocked));
    assert!(fixture.core.workspace_start(0).is_err());
    assert!(fixture.platform.files[PATH] == original);
    assert_eq!(fixture.platform.prepared_file_count(), 1);
    assert_eq!(fixture.platform.publish_attempt_count(), 0);

    let (events, _) = fixture.unlock(&id, PASSWORD);
    assert!(events.contains(&keelune_core::Event::Unlocked));
    let live = fixture.core.workspace_start(0).unwrap().session;
    assert_eq!(
        entries(&fixture.core, &live, &Scope::All).unwrap().len(),
        original_count + 1
    );
    let version = keelune_core::save::FileVersion::observed(
        fixture.platform.identities[PATH].clone(),
        &fixture.platform.files[PATH],
    );
    assert_eq!(version.digest, prepared_digest);
    assert_eq!(fixture.platform.publish_attempt_count(), 1);
    assert_eq!(fixture.platform.prepared_file_count(), 0);
    fixture.restart();
    let (events, _) = fixture.unlock(&id, PASSWORD);
    assert!(events.contains(&keelune_core::Event::Unlocked));
    assert_eq!(fixture.platform.publish_attempt_count(), 1);
}

#[test]
fn restart_detects_external_changes_at_the_recorded_location() {
    for same_identity in [true, false] {
        let mut fixture = Fixture::with_core(Core::with_conditional_publication);
        let (session, revision) = pending_creation(&mut fixture);
        let id = fixture.core.access_view().target.unwrap().id;
        let request = fixture
            .core
            .request_draft_save(&session, &revision)
            .unwrap();
        let _publication = publish_effect(&mut fixture, request);
        fixture
            .platform
            .files
            .insert(PATH.into(), synthetic_vault());
        if !same_identity {
            fixture.platform.identities.get_mut(PATH).unwrap().value =
                "independent replacement".into();
        }
        let external = fixture.platform.files[PATH].clone();
        fixture.restart();
        let (events, _) = fixture.unlock(&id, PASSWORD);
        assert!(!events.contains(&keelune_core::Event::Unlocked));
        assert!(fixture.core.workspace_start(0).is_err());
        assert!(fixture.core.external_modification_conflict().is_some());
        assert_eq!(fixture.platform.publish_attempt_count(), 0);
        assert!(fixture.platform.files[PATH] == external);
        assert_eq!(fixture.platform.prepared_file_count(), 1);
    }
}

#[test]
fn restart_with_a_missing_stage_keeps_the_workbench_locked_and_the_original_untouched() {
    let mut fixture = Fixture::with_core(Core::with_conditional_publication);
    let (session, revision) = pending_creation(&mut fixture);
    let id = fixture.core.access_view().target.unwrap().id;
    let request = fixture
        .core
        .request_draft_save(&session, &revision)
        .unwrap();
    let publication = publish_effect(&mut fixture, request);
    let Effect::Publish { prepared, .. } = publication else {
        unreachable!()
    };
    fixture
        .platform
        .discard_sibling_stage(&StageSlot {
            reference: prepared.reference,
            location_reference: prepared.location_reference,
        })
        .unwrap();
    let original = fixture.platform.files[PATH].clone();
    fixture.restart();
    let (events, _) = fixture.unlock(&id, PASSWORD);
    assert!(!events.contains(&keelune_core::Event::Unlocked));
    assert!(fixture.core.workspace_start(0).is_err());
    assert!(matches!(
        fixture.core.access_view().issue.unwrap().kind,
        keelune_core::AccessIssueKind::Recovery(keelune_core::save::RecoveryHold::StageUnavailable)
    ));
    assert_eq!(fixture.platform.publish_attempt_count(), 0);
    assert!(fixture.platform.files[PATH] == original);
}

#[test]
fn restart_during_credential_change_requires_the_factors_for_the_actual_candidate() {
    use keelune_core::save::{CredentialChange, CredentialKeyFileChange, RecoveryHold};
    const NEW: &str = "synthetic replacement credential";

    for already_published in [false, true] {
        let mut fixture = Fixture::with_core(Core::with_conditional_publication);
        let id = fixture.open(PATH);
        fixture.unlock(&id, PASSWORD);
        fixture.run(fixture.core.set_quick_unlock(&id, true, 0));
        let live = fixture.core.workspace_start(0).unwrap().session;
        let change = fixture
            .core
            .request_credentials_save(
                &live,
                CredentialChange {
                    current_password: Zeroizing::new(PASSWORD.to_owned()),
                    new_password: Zeroizing::new(NEW.to_owned()),
                    confirmation: Zeroizing::new(NEW.to_owned()),
                    key_file: CredentialKeyFileChange::Keep,
                },
            )
            .unwrap();
        let publish = publish_effect(&mut fixture, change.reply);
        if already_published {
            let _lost = run_save_effect(&fixture.core, &mut fixture.platform, publish);
        }
        let contents_before_restart = fixture.platform.files[PATH].clone();
        fixture.restart();
        let (events, _) = fixture.unlock(&id, PASSWORD);
        assert!(!events.contains(&keelune_core::Event::Unlocked));
        assert!(fixture.core.workspace_start(0).is_err());
        if already_published {
            let (events, _) = fixture.unlock(&id, NEW);
            assert!(events.contains(&keelune_core::Event::Unlocked));
            assert_eq!(fixture.platform.publish_attempt_count(), 1);
            fixture.restart();
            let (events, _) = fixture.run(
                fixture
                    .core
                    .submit_access(keelune_core::AccessIntent::QuickUnlock(id.clone())),
            );
            assert!(events.contains(&keelune_core::Event::Unlocked));
            assert_eq!(fixture.platform.publish_attempt_count(), 1);
        } else {
            assert!(matches!(
                fixture.core.access_view().issue.unwrap().kind,
                keelune_core::AccessIssueKind::Recovery(RecoveryHold::CandidateAuthentication)
            ));
            assert_eq!(fixture.platform.prepared_file_count(), 1);
            assert_eq!(fixture.platform.publish_attempt_count(), 0);
        }
        assert!(fixture.platform.files[PATH] == contents_before_restart);
    }
}

#[test]
fn keeps_the_recovery_record_when_the_verified_target_cannot_be_remembered() {
    let mut fixture = Fixture::with_core(Core::with_conditional_publication);
    let (session, revision) = pending_creation(&mut fixture);
    let request = fixture
        .core
        .request_draft_save(&session, &revision)
        .unwrap();
    let publish = publish_effect(&mut fixture, request);
    let actual = run_save_effect(&fixture.core, &mut fixture.platform, publish);

    let access_data = fixture.dir.path().join("access-v2.json");
    let old_access_data = fixture.dir.path().join("stored-recent-fixture.json");
    std::fs::rename(&access_data, &old_access_data).unwrap();
    std::fs::create_dir(&access_data).unwrap();
    let events = drive_save(&fixture.core, &mut fixture.platform, actual);
    assert!(matches!(
        events.as_slice(),
        [Event::Saved { .. }, Event::RecentSaveFailed]
    ));

    let next = fixture
        .core
        .begin_draft(
            &session,
            Target::New {
                template: Template::Login,
                group: None,
            },
        )
        .unwrap();
    let next = fixture
        .core
        .update_draft(
            &session,
            &next.revision,
            1,
            title("Synthetic second operation"),
        )
        .unwrap();
    assert!(matches!(
        fixture.core.request_draft_save(&session, &next.revision),
        Err(Error::RecoveryPending)
    ));
}

#[test]
fn proven_external_change_blocks_close_and_new_saves_until_the_user_accepts_exit() {
    let mut fixture = Fixture::with_core(Core::with_conditional_publication);
    let (session, revision) = pending_creation(&mut fixture);
    let request = fixture
        .core
        .request_draft_save(&session, &revision)
        .unwrap();
    let publish = publish_effect(&mut fixture, request);
    fixture
        .platform
        .files
        .insert(PATH.into(), synthetic_vault());
    let external = fixture.platform.files[PATH].clone();
    let rejected = run_save_effect(&fixture.core, &mut fixture.platform, publish);
    assert_eq!(
        drive_save(&fixture.core, &mut fixture.platform, rejected),
        [Event::Failed(Error::ExternalModification)]
    );
    let reference = fixture.core.external_modification_conflict().unwrap();
    assert!(
        !fixture
            .core
            .acknowledge_external_modification_conflict(reference + 1)
    );

    assert!(matches!(
        fixture
            .core
            .request_close("unconfirmed quit".into(), CloseScope::Process),
        CloseReply::Cancel
    ));
    assert!(matches!(
        fixture.core.request_draft_save(&session, &revision),
        Err(Error::ExternalModification)
    ));
    assert!(
        fixture
            .core
            .acknowledge_external_modification_conflict(reference)
    );
    assert!(matches!(
        fixture
            .core
            .request_close("window".into(), CloseScope::Window),
        CloseReply::Cancel
    ));
    assert!(matches!(
        fixture
            .core
            .request_close("accepted quit".into(), CloseScope::Process),
        CloseReply::Allow(_)
    ));
    assert!(matches!(
        fixture
            .core
            .request_close("accepted quit".into(), CloseScope::Process),
        CloseReply::Cancel
    ));
    assert!(fixture.platform.files[PATH] == external);
}

#[test]
fn losing_only_the_prepared_file_never_claims_an_external_change() {
    let mut fixture = Fixture::with_core(Core::with_conditional_publication);
    let (session, revision) = pending_creation(&mut fixture);
    let request = fixture
        .core
        .request_draft_save(&session, &revision)
        .unwrap();
    let publish = publish_effect(&mut fixture, request);
    let Effect::Publish { prepared, .. } = &publish else {
        unreachable!()
    };
    fixture
        .platform
        .discard_sibling_stage(&StageSlot {
            reference: prepared.reference.clone(),
            location_reference: prepared.location_reference.clone(),
        })
        .unwrap();
    let reply = run_save_effect(&fixture.core, &mut fixture.platform, publish);
    assert_eq!(
        drive_save(&fixture.core, &mut fixture.platform, reply),
        [Event::Failed(Error::Publish(
            keelune_core::FileError::NotFound
        ))]
    );
    assert_eq!(fixture.core.external_modification_conflict(), None);
}

#[test]
fn close_confirmation_can_adopt_a_save_that_started_while_it_was_open() {
    use keelune_core::close::Decision;

    let mut fixture = Fixture::with_core(Core::with_conditional_publication);
    let (session, revision) = pending_creation(&mut fixture);
    assert!(matches!(
        fixture
            .core
            .request_close("open confirmation".into(), CloseScope::Window),
        CloseReply::Confirm { can_save: true }
    ));
    let save = fixture
        .core
        .request_draft_save(&session, &revision)
        .unwrap();
    assert!(matches!(
        fixture
            .core
            .choose_close("open confirmation", Decision::Save),
        CloseReply::WaitForSave
    ));
    let events = drive_save(&fixture.core, &mut fixture.platform, save);
    assert!(matches!(events.as_slice(), [Event::Saved { .. }]));
    assert!(matches!(
        fixture
            .core
            .request_close("open confirmation".into(), CloseScope::Window),
        CloseReply::Allow(_)
    ));
    assert!(matches!(
        fixture
            .core
            .request_close("next window".into(), CloseScope::Window),
        CloseReply::Allow(_)
    ));
}

#[test]
fn close_waits_for_publication_and_keeps_the_window_after_a_conflict() {
    for conflict in [false, true] {
        let mut fixture = Fixture::with_core(Core::with_conditional_publication);
        let (session, revision) = pending_creation(&mut fixture);
        let request = fixture
            .core
            .request_draft_save(&session, &revision)
            .unwrap();
        let publish = publish_effect(&mut fixture, request);
        assert!(matches!(
            fixture
                .core
                .request_close("original close".into(), CloseScope::Process),
            CloseReply::WaitForSave
        ));
        assert!(matches!(
            fixture
                .core
                .request_close("duplicate close".into(), CloseScope::Process),
            CloseReply::Cancel
        ));
        if conflict {
            fixture.platform.identities.get_mut(PATH).unwrap().value = "different file".into();
        }
        let reply = run_save_effect(&fixture.core, &mut fixture.platform, publish);
        let events = drive_save(&fixture.core, &mut fixture.platform, reply);
        let reply = fixture
            .core
            .request_close("original close".into(), CloseScope::Process);
        if conflict {
            assert_eq!(events, [Event::Failed(Error::ExternalModification)]);
            assert!(matches!(reply, CloseReply::Cancel));
            assert!(fixture.core.resume_draft(&session).unwrap().unwrap().dirty);
        } else {
            assert!(
                events
                    .iter()
                    .any(|event| matches!(event, Event::Saved { .. }))
            );
            assert!(matches!(reply, CloseReply::Allow(_)));
        }
    }
}

fn pending_creation(fixture: &mut Fixture) -> (String, draft::Revision) {
    let id = fixture.open(PATH);
    fixture.unlock(&id, PASSWORD);
    let session = fixture.core.workspace_start(0).unwrap().session;
    let draft = fixture.core.begin_draft(
        &session,
        Target::New {
            template: Template::Login,
            group: None,
        },
    );
    let revision = draft
        .and_then(|draft| {
            fixture.core.update_draft(
                &session,
                &draft.revision,
                1,
                title("Synthetic pending account"),
            )
        })
        .unwrap()
        .revision;
    (session, revision)
}

fn title(text: &str) -> Change {
    Change::SetValue {
        field: "Title".into(),
        value: Zeroizing::new(text.into()),
        edit_group: None,
    }
}

fn publish_effect(fixture: &mut Fixture, mut reply: Reply) -> Effect {
    loop {
        assert!(reply.events.is_empty());
        let mut next = Vec::new();
        let mut publish = None;
        for effect in reply.effects {
            if matches!(effect, Effect::Publish { .. }) {
                publish = Some(effect);
            } else {
                let reply = run_save_effect(&fixture.core, &mut fixture.platform, effect);
                assert!(reply.events.is_empty());
                next.extend(reply.effects);
            }
        }
        if let Some(effect) = publish {
            return effect;
        }
        assert!(!next.is_empty());
        reply = Reply {
            effects: next,
            events: Vec::new(),
        };
    }
}

#[test]
fn locking_before_publication_revokes_the_claim_and_preserves_the_accepted_revision() {
    let mut fixture = Fixture::with_core(Core::with_conditional_publication);
    let (session, revision) = pending_creation(&mut fixture);
    let original = fixture.platform.files[PATH].clone();
    let reply = fixture
        .core
        .request_draft_save(&session, &revision)
        .unwrap();
    assert_eq!(
        fixture
            .core
            .update_draft(&session, &revision, 2, title("Later edit"))
            .err(),
        Some(draft::Error::Busy)
    );
    let publish = publish_effect(&mut fixture, reply);
    assert!(
        fixture
            .core
            .request_draft_save(&session, &revision)
            .unwrap()
            .effects
            .is_empty()
    );
    fixture.run(fixture.core.lock());
    let stopped = run_save_effect(&fixture.core, &mut fixture.platform, publish);
    assert!(drive_save(&fixture.core, &mut fixture.platform, stopped).is_empty());
    assert!(fixture.platform.files[PATH] == original);
    assert_eq!(fixture.platform.prepared_file_count(), 0);
    let id = fixture.core.access_view().target.unwrap().id;
    fixture.unlock(&id, PASSWORD);
    let session = fixture.core.workspace_start(0).unwrap().session;
    let draft = fixture.core.resume_draft(&session).unwrap().unwrap();
    assert!(draft.dirty);
    assert!(
        draft
            .form
            .fields
            .iter()
            .any(|field| field.name.as_str() == "Title"
                && field.value.as_str() == "Synthetic pending account")
    );
}

#[test]
fn atomic_publication_detects_external_changes_to_bytes_or_object() {
    for same_identity in [true, false] {
        let mut fixture = Fixture::with_core(Core::with_conditional_publication);
        let (session, revision) = pending_creation(&mut fixture);
        let reply = fixture
            .core
            .request_draft_save(&session, &revision)
            .unwrap();
        let publish = publish_effect(&mut fixture, reply);
        if same_identity {
            fixture
                .platform
                .files
                .insert(PATH.into(), synthetic_vault());
        } else {
            fixture.platform.identities.get_mut(PATH).unwrap().value =
                "independent replacement".into();
        }
        let external_contents = fixture.platform.files[PATH].clone();
        let external_identity = fixture.platform.identities[PATH].clone();
        let rejected = run_save_effect(&fixture.core, &mut fixture.platform, publish);
        assert_eq!(
            drive_save(&fixture.core, &mut fixture.platform, rejected),
            [Event::Failed(Error::ExternalModification)]
        );
        assert!(fixture.platform.files[PATH] == external_contents);
        assert_eq!(fixture.platform.identities[PATH], external_identity);
        assert_eq!(fixture.platform.prepared_file_count(), 0);
        assert_eq!(
            fixture
                .core
                .resume_draft(&session)
                .unwrap()
                .unwrap()
                .revision,
            revision
        );
    }
}

#[test]
fn hosts_without_conditional_publication_never_request_a_write() {
    let mut fixture = Fixture::new();
    let (_, revision) =
        pending_creation(&mut Fixture::with_core(Core::with_conditional_publication));
    let id = fixture.open(PATH);
    fixture.unlock(&id, PASSWORD);
    let session = fixture.core.workspace_start(0).unwrap().session;
    assert_eq!(
        fixture.core.request_draft_save(&session, &revision).err(),
        Some(Error::Unavailable)
    );
    assert_eq!(fixture.platform.prepared_file_count(), 0);
}

#[test]
fn uncertain_publication_without_a_location_does_not_guess_or_start_again() {
    let mut fixture = Fixture::with_core(Core::with_conditional_publication);
    let (session, revision) = pending_creation(&mut fixture);
    let original = fixture.platform.files[PATH].clone();
    let reply = fixture
        .core
        .request_draft_save(&session, &revision)
        .unwrap();
    let publish = publish_effect(&mut fixture, reply);
    let Effect::Publish { token, .. } = publish else {
        unreachable!()
    };
    assert!(matches!(
        fixture.core.claim_save_effect(token),
        Some(Claim::Perform)
    ));
    let unresolved = fixture.core.report_save(Outcome::Published {
        token,
        result: Publication::Unknown { reference: None },
    });
    assert!(unresolved.effects.is_empty());
    assert_eq!(
        unresolved.events,
        [Event::Failed(Error::ReadbackUnavailable)]
    );
    assert_eq!(
        fixture.core.request_draft_save(&session, &revision).err(),
        Some(Error::ReadbackUnavailable)
    );
    assert!(fixture.platform.files[PATH] == original);
    assert_eq!(
        fixture
            .core
            .resume_draft(&session)
            .unwrap()
            .unwrap()
            .revision,
        revision
    );
}

#[test]
fn interrupted_verification_can_retry_without_publishing_twice() {
    let mut fixture = Fixture::with_core(Core::with_conditional_publication);
    let (session, revision) = pending_creation(&mut fixture);
    let original_count = entries(&fixture.core, &session, &Scope::All).unwrap().len();
    fixture.platform.conditional_result_unknown = true;
    let requested = fixture
        .core
        .request_draft_save(&session, &revision)
        .unwrap();
    let publish = publish_effect(&mut fixture, requested);
    let mut awaiting_readback = run_save_effect(&fixture.core, &mut fixture.platform, publish);
    let after_publish = fixture.platform.files[PATH].clone();
    let Some(Effect::BeginAccess { token, .. }) = awaiting_readback.effects.pop() else {
        unreachable!()
    };
    let interrupted = fixture.core.report_save(Outcome::Skipped { token });
    assert_eq!(
        interrupted.events,
        [Event::Failed(Error::ReadbackUnavailable)]
    );
    assert_eq!(
        entries(&fixture.core, &session, &Scope::All).unwrap().len(),
        original_count
    );
    let retry = fixture
        .core
        .request_draft_save(&session, &revision)
        .unwrap();
    let events = drive_save(&fixture.core, &mut fixture.platform, retry);
    assert!(matches!(events.as_slice(), [Event::Saved { .. }]));
    assert!(fixture.platform.files[PATH] == after_publish);
    assert_eq!(
        entries(&fixture.core, &session, &Scope::All).unwrap().len(),
        original_count + 1
    );
}

#[test]
fn already_accepted_publication_does_not_install_its_model_in_a_new_session() {
    let mut fixture = Fixture::with_core(Core::with_conditional_publication);
    let (session, revision) = pending_creation(&mut fixture);
    let original_library = fixture.core.access_view().target.unwrap().id;
    let requested = fixture
        .core
        .request_draft_save(&session, &revision)
        .unwrap();
    let publish = publish_effect(&mut fixture, requested);
    let Effect::Publish {
        token,
        reference,
        expected,
        prepared,
        prepared_digest,
    } = publish
    else {
        unreachable!()
    };
    assert!(matches!(
        fixture.core.claim_save_effect(token),
        Some(Claim::Perform)
    ));
    let actual_result = fixture.platform.publish_file_if_unchanged(
        &reference,
        &expected,
        &prepared,
        &prepared_digest,
    );
    assert!(matches!(actual_result, Publication::Published { .. }));

    fixture.run(fixture.core.lock());
    let next_path = "/syn/second.kdbx";
    fixture
        .platform
        .files
        .insert(next_path.into(), synthetic_vault());
    let other = fixture.open(next_path);
    fixture.unlock(&other, PASSWORD);
    let other_session = fixture.core.workspace_start(0).unwrap().session;
    let original_count = entries(&fixture.core, &other_session, &Scope::All)
        .unwrap()
        .len();
    let late = fixture.core.report_save(Outcome::Published {
        token,
        result: actual_result,
    });
    assert!(drive_save(&fixture.core, &mut fixture.platform, late).is_empty());
    assert_eq!(
        fixture.core.workspace_start(0).unwrap().session,
        other_session
    );
    assert_eq!(
        entries(&fixture.core, &other_session, &Scope::All)
            .unwrap()
            .len(),
        original_count
    );

    fixture.run(fixture.core.lock());
    fixture.run(
        fixture
            .core
            .submit_access(keelune_core::AccessIntent::SelectRecent(
                original_library.clone(),
            )),
    );
    fixture.unlock(&original_library, PASSWORD);
    let current = fixture.core.workspace_start(0).unwrap().session;
    assert_eq!(
        entries(&fixture.core, &current, &Scope::All).unwrap().len(),
        original_count + 1
    );
    assert!(fixture.core.resume_draft(&current).unwrap().is_none());
}

#[test]
fn staging_failure_preserves_original_bytes_and_the_accepted_draft() {
    let mut fixture = Fixture::with_core(Core::with_conditional_publication);
    let (session, revision) = pending_creation(&mut fixture);
    let original = fixture.platform.files[PATH].clone();
    fixture.platform.fail_staging = true;
    let reply = fixture
        .core
        .request_draft_save(&session, &revision)
        .unwrap();
    let events = drive_save(&fixture.core, &mut fixture.platform, reply);
    assert_eq!(events, [Event::Failed(Error::Stage)]);
    assert!(fixture.platform.files[PATH] == original);
    let current = fixture.core.resume_draft(&session).unwrap().unwrap();
    assert_eq!(current.revision, revision);
    assert!(current.dirty);
    let retry = fixture.core.request_draft_save(&session, &revision);
    assert!(retry.is_ok());
}

#[test]
fn only_matching_readback_publishes_one_new_entry_in_the_live_workspace() {
    let mut fixture = Fixture::with_core(Core::with_conditional_publication);
    let (session, revision) = pending_creation(&mut fixture);
    let id = fixture.core.access_view().target.unwrap().id;
    let original_count = entries(&fixture.core, &session, &Scope::All).unwrap().len();
    let original = fixture.platform.files[PATH].clone();
    let original_reference = fixture
        .platform
        .references
        .iter()
        .find(|(_, path)| path.as_str() == PATH)
        .unwrap()
        .0
        .clone();
    let reply = fixture
        .core
        .request_draft_save(&session, &revision)
        .unwrap();
    let publish = publish_effect(&mut fixture, reply);
    let Effect::Publish {
        reference: location_reference,
        ..
    } = &publish
    else {
        unreachable!()
    };
    let location_reference = location_reference.clone();
    assert_ne!(location_reference, original_reference);
    let verification = run_save_effect(&fixture.core, &mut fixture.platform, publish);

    // Model a grant that follows the prior object when it leaves the target location.
    let former_location = "/syn/former-object.kdbx";
    fixture
        .platform
        .files
        .insert(former_location.into(), original.clone());
    fixture
        .platform
        .references
        .insert(original_reference, former_location.into());
    assert!(verification.events.is_empty());
    assert!(fixture.platform.files[PATH] != original);
    assert_eq!(
        entries(&fixture.core, &session, &Scope::All).unwrap().len(),
        original_count
    );
    assert!(fixture.core.resume_draft(&session).unwrap().is_some());
    let events = drive_save(&fixture.core, &mut fixture.platform, verification);
    assert!(matches!(events.as_slice(), [Event::Saved { .. }]));
    assert!(fixture.platform.released.contains(&location_reference));
    assert_eq!(
        entries(&fixture.core, &session, &Scope::All).unwrap().len(),
        original_count + 1
    );
    assert!(fixture.core.resume_draft(&session).unwrap().is_none());
    assert!(
        fixture
            .core
            .request_draft_save(&session, &revision)
            .is_err()
    );
    fixture.run(fixture.core.lock());
    fixture.unlock(&id, PASSWORD);
    let session = fixture.core.workspace_start(0).unwrap().session;
    assert_eq!(
        entries(&fixture.core, &session, &Scope::All).unwrap().len(),
        original_count + 1
    );
}
