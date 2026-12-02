//! Save flow contracts exercised with synthetic databases and the shared platform fake.
use super::support::{Fixture, PASSWORD, entries};
use keelune_core::{
    AccessIntent, AccessIssueKind, AccessPhase, CloseScope, Core, Effect, Event, FileError,
    OpenError, Outcome, Reply, Zeroizing, close::CloseReply, draft, save, structure,
    workspace::Scope,
};
use keelune_platform::execute_effect;
use keepass::{
    Database, DatabaseKey,
    config::{DatabaseVersion, KdfConfig},
    db::fields,
};

const PATH: &str = "/syn/save.kdbx";

fn fixture(minor: u16) -> (Fixture, String) {
    let mut f = Fixture::new();
    f.run(f.core.start(f.dir.path().into()));
    let mut db = Database::new();
    db.config.version = DatabaseVersion::KDB4(minor);
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    db.root_mut()
        .add_entry()
        .set_unprotected(fields::TITLE, "Before");
    let mut bytes = Vec::new();
    db.save(&mut bytes, DatabaseKey::new().with_password(PASSWORD))
        .unwrap();
    f.platform.add_file(PATH, &bytes, true);
    let id = f.open(PATH);
    f.unlock(&id, PASSWORD);
    let start = f.core.workspace_start(1).unwrap();
    assert!(start.write_restriction.is_none());
    (f, start.session)
}

fn edit(core: &Core, session: &str) -> draft::Revision {
    let entry = entries(core, session, &Scope::All).unwrap().remove(0);
    let draft = core
        .begin_draft(session, draft::Target::Existing(entry.id))
        .unwrap();
    core.update_draft(
        session,
        &draft.revision,
        1,
        draft::Change::SetValue {
            field: fields::TITLE.into(),
            value: Zeroizing::new("After".into()),
            edit_group: None,
        },
    )
    .unwrap()
    .revision
}

fn emit_replace(f: &mut Fixture, session: &str, revision: &draft::Revision) -> Effect {
    let read = f.core.request_draft_save(session, revision).unwrap();
    let [effect] = read.effects.try_into().expect("one original read");
    assert!(matches!(effect, Effect::ReadFile { .. }));
    let (outcome, _) = execute_effect(&mut f.platform, effect);
    let reply = f.core.report(outcome.unwrap(), 0);
    let [replace] = reply.effects.try_into().expect("one replace");
    assert!(matches!(replace, Effect::AtomicReplace { .. }));
    replace
}

fn token(effect: &Effect) -> u64 {
    let Effect::AtomicReplace { token, .. } = effect else {
        panic!("expected replace")
    };
    *token
}

fn assert_dirty(core: &Core, session: &str) {
    assert!(core.resume_draft(session).unwrap().is_some_and(|d| d.dirty));
}

fn fail(events: &[Event], error: save::Error) {
    assert!(events.contains(&Event::Save(save::Event::Failed(error))));
    assert!(
        !events
            .iter()
            .any(|e| matches!(e, Event::Save(save::Event::Saved { .. })))
    );
}

#[test]
fn each_kdbx_version_preserves_library_id_and_verifies_saved_content() {
    for minor in [0, 1] {
        let (mut f, session) = fixture(minor);
        let library = f.core.access_view().target.unwrap().id;
        let revision = edit(&f.core, &session);
        let request = f.core.request_draft_save(&session, &revision).unwrap();
        let (events, _) = f.run(request);
        assert!(
            events
                .iter()
                .any(|event| matches!(event, Event::Save(save::Event::Saved { .. })))
        );
        assert!(f.core.resume_draft(&session).unwrap().is_none());
        let encrypted = f.platform.file_bytes(PATH).unwrap();
        assert_eq!(keelune_core::inspect_header(encrypted).unwrap(), minor);
        let db = keelune_core::read(encrypted, PASSWORD).unwrap();
        assert!(
            db.iter_all_entries()
                .any(|entry| entry.fields[fields::TITLE].get() == "After")
        );
        f.run(f.core.lock());
        assert_eq!(f.open(PATH), library);
    }
}

#[test]
fn operation_types_share_the_verified_save_path() {
    let (mut f, session) = fixture(1);
    let revision = edit(&f.core, &session);
    f.run(f.core.request_draft_save(&session, &revision).unwrap());
    let entry = entries(&f.core, &session, &Scope::All).unwrap().remove(0);
    let history = f.core.workspace_history(&session, &entry.id).unwrap();
    let reply = f
        .core
        .request_history_deletion(&session, &entry.id, &history[0].id, true)
        .unwrap();
    assert!(
        f.run(reply)
            .0
            .iter()
            .any(|e| matches!(e, Event::Save(save::Event::HistoryDeleted { .. })))
    );
    assert!(
        f.core
            .workspace_history(&session, &entry.id)
            .unwrap()
            .is_empty()
    );

    let start = f.core.workspace_start(1).unwrap();
    let preview = f
        .core
        .preview_structure(
            &session,
            structure::Intent::CreateGroup {
                parent: &start.groups.id,
                name: "Synthetic group",
            },
        )
        .unwrap();
    let reply = f
        .core
        .request_structure_save(&session, preview.reference, structure::Decision::default())
        .unwrap();
    assert!(f.run(reply).0.iter().any(|e| matches!(
        e,
        Event::Save(save::Event::StructureSaved {
            action: structure::Action::CreateGroup,
            ..
        })
    )));
    for (direction, action) in [
        (structure::Direction::Undo, structure::Action::Undo),
        (structure::Direction::Redo, structure::Action::Redo),
    ] {
        let undo = f.core.structure_undo_state(&session).unwrap();
        let reply = f
            .core
            .request_structure_undo(&session, undo.reference, direction)
            .unwrap();
        assert!(f.run(reply).0.iter().any(|e| matches!(e, Event::Save(save::Event::StructureSaved { action: actual, .. }) if *actual == action)));
    }

    let preview = f
        .core
        .preview_library_settings(
            &session,
            save::LibrarySettingsEdit {
                name: Some("Renamed synthetic library".into()),
                history_max_items: None,
                history_max_size: None,
                recycle_enabled: None,
            },
        )
        .unwrap();
    let reply = f
        .core
        .request_library_settings_save(&session, preview.reference, true)
        .unwrap();
    assert!(
        f.run(reply)
            .0
            .contains(&Event::Save(save::Event::LibrarySettingsSaved {
                reference: preview.reference
            }))
    );
    assert_eq!(
        f.core.library_settings(&session).unwrap().name.as_deref(),
        Some("Renamed synthetic library")
    );

    replace_credentials(&mut f, &session, false);
}

#[test]
fn credentials_save_keeps_active_keyfile_consistent_when_recent_store_fails() {
    let (mut f, session) = fixture(1);
    let recent_path = f.dir.path().join("access-v2.json");
    std::fs::remove_file(&recent_path).unwrap();
    std::fs::create_dir(recent_path).unwrap();
    replace_credentials(&mut f, &session, true);
}

fn replace_credentials(f: &mut Fixture, session: &str, recent_store_fails: bool) {
    const NEW_PASSWORD: &str = "synthetic-new-password";
    f.platform.add_file("/syn/key.bin", &[7; 32], false);
    f.platform.next_open = Some("/syn/key.bin".into());
    let pick = f.core.pick_credential_key_file(session).unwrap();
    let key = f
        .run(pick)
        .0
        .into_iter()
        .find_map(|event| match event {
            Event::Save(save::Event::CredentialKeyFilePicked(key)) => Some(key.reference),
            _ => None,
        })
        .unwrap();
    let save = f
        .core
        .request_credentials_save(
            session,
            save::CredentialChange {
                current_password: Zeroizing::new(PASSWORD.into()),
                new_password: Zeroizing::new(NEW_PASSWORD.into()),
                confirmation: Zeroizing::new(NEW_PASSWORD.into()),
                key_file: save::CredentialKeyFileChange::Replace { reference: key },
            },
        )
        .unwrap();
    let (events, _) = f.run(save.reply);
    assert!(events.contains(&Event::Save(save::Event::CredentialsSaved {
        reference: save.reference
    })));
    assert_eq!(
        events.contains(&Event::Save(save::Event::RecentSaveFailed)),
        recent_store_fails,
    );
    let id = f.core.access_view().target.unwrap().id;
    f.run(f.core.lock());
    f.unlock(&id, NEW_PASSWORD);
    assert_eq!(f.core.access_view().phase, AccessPhase::Unlocked);
}

#[test]
fn original_hash_or_identity_mismatch_does_not_replace() {
    for replace_identity in [false, true] {
        let (mut f, session) = fixture(1);
        let revision = edit(&f.core, &session);
        let original = f.core.request_draft_save(&session, &revision).unwrap();
        if replace_identity {
            let same = f.platform.file_bytes(PATH).unwrap().to_vec();
            f.platform.add_file(PATH, &same, true);
        } else {
            f.platform.rewrite(PATH, b"external synthetic rewrite");
        }
        let changed = f.platform.file_bytes(PATH).unwrap().to_vec();
        fail(&f.run(original).0, save::Error::ExternalModification);
        assert!(f.platform.file_bytes(PATH) == Some(changed.as_slice()));
        assert_dirty(&f.core, &session);
        assert_eq!(
            f.core.request_draft_save(&session, &revision).err(),
            Some(save::Error::ExternalModification)
        );
    }
}

#[test]
fn reload_after_save_block_accepts_external_replacement_without_weakening_normal_unlock() {
    let (mut f, _) = fixture(1);
    let id = f.core.access_view().target.unwrap().id;
    let encrypted = f.platform.file_bytes(PATH).unwrap().to_vec();
    f.platform.add_file(PATH, &encrypted, true);
    f.run(f.core.lock());
    f.unlock(&id, PASSWORD);
    assert_eq!(
        f.core.access_view().issue.unwrap().kind,
        AccessIssueKind::DifferentFile
    );
    f.run(f.core.submit_access(AccessIntent::Retry(id)));
    assert_eq!(
        f.core.access_view().issue.unwrap().kind,
        AccessIssueKind::DifferentFile
    );

    for (block, latest_title) in [
        (save::SaveBlockKind::ExternalModification, "Before"),
        (save::SaveBlockKind::OutcomeUncertain, "After"),
    ] {
        let (mut f, session) = fixture(1);
        let id = f.core.access_view().target.unwrap().id;
        let revision = edit(&f.core, &session);
        match block {
            save::SaveBlockKind::ExternalModification => {
                let encrypted = f.platform.file_bytes(PATH).unwrap().to_vec();
                f.platform.add_file(PATH, &encrypted, true);
                let request = f.core.request_draft_save(&session, &revision).unwrap();
                fail(&f.run(request).0, save::Error::ExternalModification);
            }
            save::SaveBlockKind::OutcomeUncertain => {
                let replace = emit_replace(&mut f, &session, &revision);
                assert!(f.core.claim_effect(token(&replace)));
                f.platform.write_uncertain = true;
                let receipt = execute_effect(&mut f.platform, replace).0.unwrap();
                let readback = f.core.report(receipt, 0);
                fail(&f.run(readback).0, save::Error::OutcomeUncertain);
            }
        }
        assert_eq!(f.core.save_block_kind(), Some(block));
        assert_dirty(&f.core, &session);
        assert!(matches!(
            f.core.request_close("close".into(), CloseScope::Process),
            CloseReply::Confirm { can_save: false },
        ));
        assert!(matches!(
            f.core
                .choose_close("close", keelune_core::close::Decision::Discard),
            CloseReply::Allow(_),
        ));
        assert!(f.core.resume_draft(&session).unwrap().is_none());
        let revision = edit(&f.core, &session);
        f.core.discard_draft(&session, &revision).unwrap();
        assert!(f.core.resume_draft(&session).unwrap().is_none());
        let _ = edit(&f.core, &session);
        let reload = f.core.reload_after_save_block(&session).unwrap();
        assert!(
            reload
                .events
                .contains(&Event::Locked(keelune_core::LockReason::Manual))
        );
        f.run(reload);
        assert_eq!(f.core.access_view().target.unwrap().id, id);
        assert!(f.core.save_block_kind().is_none());
        f.unlock(&id, PASSWORD);
        let reopened = f.core.workspace_start(1).unwrap().session;
        assert_ne!(reopened, session);
        assert!(f.core.resume_draft(&reopened).unwrap().is_none());
        let rows = entries(&f.core, &reopened, &Scope::All).unwrap();
        assert!(
            rows.iter()
                .any(|row| row.title.as_deref() == Some(latest_title))
        );
    }
}

#[test]
fn replacement_requires_one_claim_and_reports_prepublication_failures() {
    for error in [FileError::PermissionDenied, FileError::Io] {
        let (mut f, session) = fixture(0);
        let revision = edit(&f.core, &session);
        let replace = emit_replace(&mut f, &session, &revision);
        let token = token(&replace);
        let receipt = || Outcome::FileReplaced {
            token,
            result: Err(error),
        };
        assert_eq!(f.core.report(receipt(), 0), Reply::default());
        assert!(f.core.claim_effect(token));
        assert!(!f.core.claim_effect(token));
        let before = f.platform.file_bytes(PATH).unwrap().to_vec();
        fail(
            &f.core.report(receipt(), 0).events,
            save::Error::Publish(error),
        );
        assert_eq!(f.core.report(receipt(), 0), Reply::default());
        assert!(f.platform.file_bytes(PATH) == Some(before.as_slice()));
        assert_dirty(&f.core, &session);
    }
}

#[test]
fn uncertain_publication_distinguishes_original_candidate_and_third_state() {
    for state in 0..3 {
        let (mut f, session) = fixture(1);
        let revision = edit(&f.core, &session);
        let replace = emit_replace(&mut f, &session, &revision);
        let token = token(&replace);
        assert!(f.core.claim_effect(token));
        let outcome = match state {
            0 => Outcome::FileReplaced {
                token,
                result: Err(FileError::OutcomeUncertain),
            },
            1 => {
                f.platform.write_uncertain = true;
                execute_effect(&mut f.platform, replace).0.unwrap()
            }
            _ => {
                f.platform.rewrite(PATH, b"external synthetic rewrite");
                Outcome::FileReplaced {
                    token,
                    result: Err(FileError::OutcomeUncertain),
                }
            }
        };
        let reply = f.core.report(outcome, 0);
        let expected = match state {
            0 => save::Error::Publish(FileError::Io),
            1 => save::Error::OutcomeUncertain,
            _ => save::Error::ExternalModification,
        };
        fail(&f.run(reply).0, expected);
        assert_dirty(&f.core, &session);
        let retry = f.core.request_draft_save(&session, &revision);
        match state {
            0 => assert!(matches!(
                retry.unwrap().effects.as_slice(),
                [Effect::ReadFile { .. }]
            )),
            1 => assert_eq!(retry.err(), Some(save::Error::OutcomeUncertain)),
            _ => assert_eq!(retry.err(), Some(save::Error::ExternalModification)),
        }
    }
}

#[test]
fn unreadable_readback_can_only_retry_verification() {
    let (mut f, session) = fixture(1);
    let revision = edit(&f.core, &session);
    let replace = emit_replace(&mut f, &session, &revision);
    assert!(f.core.claim_effect(token(&replace)));
    f.platform.write_uncertain = true;
    let outcome = execute_effect(&mut f.platform, replace).0.unwrap();
    let reply = f.core.report(outcome, 0);
    let [Effect::ReadFile { token, .. }] = reply.effects.as_slice() else {
        panic!("expected readback")
    };
    fail(
        &f.core
            .report(
                Outcome::FileRead {
                    token: *token,
                    result: Err(FileError::Io),
                },
                0,
            )
            .events,
        save::Error::ReadbackUnavailable,
    );
    assert_dirty(&f.core, &session);
    let retry = f.core.request_draft_save(&session, &revision).unwrap();
    assert!(matches!(
        retry.effects.as_slice(),
        [Effect::ReadFile { .. }]
    ));
    fail(&f.run(retry).0, save::Error::OutcomeUncertain);
    assert_dirty(&f.core, &session);
}

#[test]
fn uncertain_new_file_is_not_registered() {
    let mut f = Fixture::new();
    f.platform.next_save = Some("/syn/uncertain.kdbx".into());
    f.platform.write_uncertain = true;
    let reply = f.core.create_vault("Synthetic", PASSWORD, false);
    let (events, _) = f.run(reply);
    assert!(events.contains(&Event::CreateFailed {
        error: OpenError::OutcomeUncertain,
        key_file: None
    }));
    assert!(!events.contains(&Event::Created));
    assert!(f.core.access_view().recent.is_empty());
    assert!(f.platform.file_bytes("/syn/uncertain.kdbx").is_some());
}

#[test]
fn close_waits_for_save_and_revoked_receipt_does_not_publish() {
    let (mut f, session) = fixture(1);
    let revision = edit(&f.core, &session);
    let replace = emit_replace(&mut f, &session, &revision);
    let token = token(&replace);
    assert!(f.core.claim_effect(token));
    let close = || f.core.request_close("window".into(), CloseScope::Window);
    assert!(matches!(close(), CloseReply::WaitForSave));
    assert!(matches!(close(), CloseReply::WaitForSave));
    let outcome = execute_effect(&mut f.platform, replace).0.unwrap();
    let readback = f.core.report(outcome, 0);
    f.run(readback);
    assert!(matches!(
        f.core.request_close("window".into(), CloseScope::Window),
        CloseReply::Allow(_)
    ));
    assert_eq!(f.core.access_view().phase, AccessPhase::Locked);

    let (mut f, session) = fixture(1);
    let revision = edit(&f.core, &session);
    let replace = emit_replace(&mut f, &session, &revision);
    let token = self::token(&replace);
    assert!(f.core.claim_effect(token));
    f.run(f.core.lock());
    let outcome = execute_effect(&mut f.platform, replace).0.unwrap();
    let late = f.core.report(outcome, 0);
    assert!(late.events.is_empty());
    f.run(late);
    f.platform.add_file(
        "/syn/another.kdbx",
        &super::support::synthetic_vault(),
        true,
    );
    let id = f.open("/syn/another.kdbx");
    f.run(f.core.submit_access(AccessIntent::UnlockWithPassword {
        id,
        secret: Zeroizing::new(PASSWORD.into()),
    }));
    assert_eq!(f.core.access_view().phase, AccessPhase::Unlocked);
}
