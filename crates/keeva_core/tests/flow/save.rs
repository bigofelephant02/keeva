//! Save flow contracts exercised with synthetic databases and the shared platform fake.
use super::support::{Fixture, PASSWORD, entries};
use keepass::{
    Database, DatabaseKey,
    config::{DatabaseVersion, KdfConfig},
    db::fields,
};
use keeva_core::{
    AccessIntent, AccessIssueKind, AccessPhase, CloseScope, Core, Effect, Event, FileError,
    OpenError, Outcome, Reply, Zeroizing, close::CloseReply, draft, save, structure,
    workspace::Scope,
};
use keeva_platform::execute_effect;

const PATH: &str = "/syn/save.kdbx";

fn fixture(minor: u16) -> (Fixture, String) {
    fixture_with(minor, |_| {})
}

fn fixture_with(minor: u16, configure: impl FnOnce(&mut Database)) -> (Fixture, String) {
    let mut f = Fixture::new();
    f.run(f.core.start(f.dir.path().into()));
    let mut db = Database::new();
    db.config.version = DatabaseVersion::KDB4(minor);
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    db.root_mut()
        .add_entry()
        .set_unprotected(fields::TITLE, "Before");
    configure(&mut db);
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
    replace_after_read(f, read)
}

fn replace_after_read(f: &mut Fixture, read: Reply) -> Effect {
    let [effect] = read.effects.try_into().expect("one original read");
    assert!(matches!(effect, Effect::ReadFile { .. }));
    let (outcome, _) = execute_effect(&f.platform, effect);
    let reply = f.core.report(outcome.unwrap(), 0);
    let [replace] = reply.effects.try_into().expect("one replace");
    assert!(matches!(replace, Effect::AtomicReplace { .. }));
    replace
}

fn readback_effect(reply: Reply) -> Effect {
    assert!(!reply.events.iter().any(|e| matches!(e, Event::Save(_))));
    let [effect] = reply.effects.try_into().expect("one readback");
    assert!(matches!(effect, Effect::ReadFile { .. }));
    effect
}

fn published_readback(f: &mut Fixture, replace: Effect) -> Effect {
    let receipt = super::support::run_effect(&f.core, &mut f.platform, replace)
        .0
        .unwrap();
    assert!(matches!(
        receipt,
        Outcome::FileReplaced { result: Ok(_), .. }
    ));
    readback_effect(f.core.report(receipt, 0))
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
        assert_eq!(keeva_core::inspect_header(&encrypted).unwrap(), minor);
        let db = keeva_core::read(&encrypted, PASSWORD).unwrap();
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
        let menu = f.core.menu_snapshot(keeva_core::menu::Context {
            window: "main".into(),
            session: Some(session.clone()),
            ..Default::default()
        });
        let command = match direction {
            structure::Direction::Undo => "undo",
            structure::Direction::Redo => "redo",
        };
        assert!(
            menu.items
                .iter()
                .any(|item| item.id == command && item.enabled)
        );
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
                history_enabled: None,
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
    f.platform.set_next_open(Some("/syn/key.bin"));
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
fn credential_removal_without_password_change_still_checks_for_no_changes() {
    let (mut f, session) = fixture(1);
    let request = f
        .core
        .request_credentials_save(
            &session,
            save::CredentialChange {
                current_password: Zeroizing::new(PASSWORD.into()),
                new_password: Zeroizing::new(String::new()),
                confirmation: Zeroizing::new(String::new()),
                key_file: save::CredentialKeyFileChange::Remove,
            },
        )
        .expect("accept a retained password");
    fail(&f.run(request.reply).0, save::Error::NoChanges);
}

#[test]
fn generated_credential_factor_unlocks_with_retained_or_new_password() {
    const KEY: &str = "/syn/generated.keyx";
    for password in ["", "synthetic-new-password"] {
        let (mut f, session) = fixture(1);
        let pick = f.core.generate_credential_key_file(&session).unwrap();
        assert!(matches!(pick.effects.as_slice(),
            [Effect::PickSaveFile { suggested_name, extensions, .. }]
            if suggested_name == "save.keyx" && extensions == &["keyx"]));
        f.platform.set_next_save(Some(KEY));
        let reference = f
            .run(pick)
            .0
            .into_iter()
            .find_map(|event| match event {
                Event::Save(save::Event::CredentialKeyFilePicked(key))
                    if key.display_name.as_deref() == Some("generated.keyx") =>
                {
                    Some(key.reference)
                }
                _ => None,
            })
            .expect("verified selection");
        let save = f
            .core
            .request_credentials_save(
                &session,
                save::CredentialChange {
                    current_password: Zeroizing::new(PASSWORD.into()),
                    new_password: Zeroizing::new(password.into()),
                    confirmation: Zeroizing::new(password.into()),
                    key_file: save::CredentialKeyFileChange::Replace { reference },
                },
            )
            .unwrap();
        assert!(
            f.run(save.reply)
                .0
                .contains(&Event::Save(save::Event::CredentialsSaved {
                    reference: save.reference,
                }))
        );
        let id = f.core.access_view().target.unwrap().id;
        f.run(f.core.lock());
        f.unlock(
            &id,
            if password.is_empty() {
                PASSWORD
            } else {
                password
            },
        );
        assert_eq!(f.core.access_view().phase, AccessPhase::Unlocked);
    }
}

const GENERATED_KEY: &str = "/syn/generated.keyx";

fn credential_change(
    current: &str,
    key_file: save::CredentialKeyFileChange,
) -> save::CredentialChange {
    save::CredentialChange {
        current_password: Zeroizing::new(current.into()),
        new_password: Zeroizing::new(String::new()),
        confirmation: Zeroizing::new(String::new()),
        key_file,
    }
}

fn picked_key(events: Vec<Event>) -> u64 {
    events
        .into_iter()
        .find_map(|event| match event {
            Event::Save(save::Event::CredentialKeyFilePicked(key)) => Some(key.reference),
            _ => None,
        })
        .expect("verified selection")
}

fn assert_key_failure(events: &[Event], error: save::Error) {
    assert!(events.contains(&Event::Save(save::Event::CredentialKeyFileFailed(error))));
    assert!(
        !events
            .iter()
            .any(|e| matches!(e, Event::Save(save::Event::CredentialKeyFilePicked(_))))
    );
}

fn credential_pick_receipt(f: &mut Fixture, reply: Reply) -> (u64, keeva_core::SaveGrant) {
    f.platform.set_next_save(Some(GENERATED_KEY));
    let [pick] = reply.effects.try_into().expect("one save picker");
    let Some(Outcome::SaveFilePicked {
        token,
        result: Ok(Some(grant)),
    }) = execute_effect(&f.platform, pick).0
    else {
        panic!("expected destination grant");
    };
    (token, grant)
}

fn report_credential_grant(f: &Fixture, token: u64, grant: &keeva_core::SaveGrant) -> Reply {
    f.core.report(
        Outcome::SaveFilePicked {
            token,
            result: Ok(Some(grant.clone())),
        },
        0,
    )
}

#[test]
fn retained_password_authenticates_replacement_and_removal_before_writing() {
    let (mut f, session) = fixture(1);
    f.platform.set_next_save(Some(GENERATED_KEY));
    let generated = f.core.generate_credential_key_file(&session).unwrap();
    let reference = picked_key(f.run(generated).0);
    use save::CredentialKeyFileChange::{Keep, Remove, Replace};
    let replace = Replace { reference };
    let original = f.platform.file_bytes(PATH).unwrap().to_vec();
    let wrong = f
        .core
        .request_credentials_save(&session, credential_change("incorrect", replace))
        .unwrap();
    fail(
        &f.run(wrong.reply).0,
        save::Error::CredentialCurrentRejected,
    );
    assert!(f.platform.file_bytes(PATH).as_deref() == Some(original.as_slice()));

    assert_eq!(
        f.core
            .request_credentials_save(&session, credential_change(PASSWORD, Keep))
            .err(),
        Some(save::Error::CredentialEmptyPassword)
    );
    let mut mismatch = credential_change(PASSWORD, Remove);
    mismatch.confirmation.push('a');
    assert_eq!(
        f.core.request_credentials_save(&session, mismatch).err(),
        Some(save::Error::CredentialConfirmationMismatch)
    );
    let mut too_long = credential_change(PASSWORD, Remove);
    too_long.confirmation.extend(std::iter::repeat_n('a', 4097));
    assert_eq!(
        f.core.request_credentials_save(&session, too_long).err(),
        Some(save::Error::CredentialPasswordTooLong)
    );

    let first = f
        .core
        .request_credentials_save(&session, credential_change(PASSWORD, replace))
        .unwrap();
    assert!(
        f.run(first.reply)
            .0
            .contains(&Event::Save(save::Event::CredentialsSaved {
                reference: first.reference
            }))
    );
    f.platform.add_file("/syn/other.key", &[31; 32], false);
    f.platform.set_next_open(Some("/syn/other.key"));
    let pick = f.core.pick_credential_key_file(&session).unwrap();
    let reference = picked_key(f.run(pick).0);
    let replace = f
        .core
        .request_credentials_save(&session, credential_change(PASSWORD, Replace { reference }))
        .unwrap();
    assert!(
        f.run(replace.reply)
            .0
            .contains(&Event::Save(save::Event::CredentialsSaved {
                reference: replace.reference
            }))
    );
    assert_eq!(
        f.core
            .access_view()
            .target
            .as_ref()
            .unwrap()
            .key_file_name
            .as_deref(),
        Some("other.key")
    );
    let remove = f
        .core
        .request_credentials_save(&session, credential_change(PASSWORD, Remove))
        .unwrap();
    assert!(
        f.run(remove.reply)
            .0
            .contains(&Event::Save(save::Event::CredentialsSaved {
                reference: remove.reference
            }))
    );
    let target = f.core.access_view().target.unwrap();
    assert!(target.key_file_name.is_none());
    f.run(f.core.lock());
    f.unlock(&target.id, PASSWORD);
    assert_eq!(f.core.access_view().phase, AccessPhase::Unlocked);
}

#[test]
fn generator_cancel_existing_destination_and_uncertain_write_preserve_state() {
    let (mut f, session) = fixture(1);
    let generate = f.core.generate_credential_key_file(&session).unwrap();
    assert!(f.run(generate).0.is_empty());
    assert!(f.platform.save_grants_are_empty());
    assert!(f.platform.file_bytes(GENERATED_KEY).is_none());

    f.platform
        .add_file(GENERATED_KEY, b"original synthetic key", false);
    f.platform.set_next_save(Some(GENERATED_KEY));
    let generate = f.core.generate_credential_key_file(&session).unwrap();
    assert_key_failure(
        &f.run(generate).0,
        save::Error::Publish(FileError::AlreadyExists),
    );
    assert!(f.platform.file_bytes(GENERATED_KEY).as_deref() == Some(b"original synthetic key"));

    let uncertain = "/syn/uncertain.keyx";
    f.platform.set_next_save(Some(uncertain));
    f.platform.set_write_uncertain(true);
    let generate = f.core.generate_credential_key_file(&session).unwrap();
    assert_key_failure(&f.run(generate).0, save::Error::OutcomeUncertain);
    assert!(f.platform.file_bytes(uncertain).is_some());
    assert!(f.core.save_block_kind().is_none());
    assert!(f.platform.save_grants_are_empty());
}

#[test]
fn generated_file_readback_rejects_corruption_changed_identity_and_original_identity() {
    for mutation in [
        "contents",
        "identity",
        "missing-receipt-identity",
        "original-identity",
    ] {
        let (mut f, session) = fixture(1);
        let generate = f.core.generate_credential_key_file(&session).unwrap();
        let (picker, grant) = credential_pick_receipt(&mut f, generate);
        let write = report_credential_grant(&f, picker, &grant);
        let [effect] = write.effects.try_into().expect("one new-file write");
        let Effect::WriteNewFile { token, .. } = effect else {
            panic!("new-file write");
        };
        assert!(f.core.claim_effect(token));
        assert!(!f.core.claim_effect(token));
        let Some(Outcome::NewFileWritten {
            result: Ok(mut file),
            ..
        }) = execute_effect(&f.platform, effect).0
        else {
            panic!("written file receipt");
        };
        if mutation == "missing-receipt-identity" {
            file.identity = None;
        }
        if mutation == "original-identity" {
            use keeva_platform::Platform as _;
            let source = f
                .platform
                .references()
                .iter()
                .find(|(_, path)| path.as_str() == PATH)
                .unwrap()
                .0
                .clone();
            file.identity = f.platform.read_file(&source, u64::MAX).unwrap().identity;
        }
        let read = f.core.report(
            Outcome::NewFileWritten {
                token,
                result: Ok(file.clone()),
            },
            0,
        );
        if mutation == "contents" {
            f.platform.rewrite(GENERATED_KEY, b"synthetic corruption");
        }
        if mutation == "identity" {
            let same = f.platform.file_bytes(GENERATED_KEY).unwrap().to_vec();
            f.platform.add_file(GENERATED_KEY, &same, true);
        }
        let events = if mutation == "original-identity" {
            let [effect] = read.effects.try_into().expect("one key readback");
            let Some(Outcome::FileRead {
                token,
                result: Ok(mut read),
            }) = execute_effect(&f.platform, effect).0
            else {
                panic!("key read receipt");
            };
            read.identity = file.identity;
            let reply = f.core.report(
                Outcome::FileRead {
                    token,
                    result: Ok(read),
                },
                0,
            );
            f.run(reply).0
        } else {
            f.run(read).0
        };
        assert_key_failure(&events, save::Error::OutcomeUncertain);
        assert!(f.platform.file_bytes(GENERATED_KEY).is_some());
        assert!(!f.platform.references().values().any(|p| p == GENERATED_KEY));
    }
}

#[test]
fn choosing_existing_vault_as_key_rejects_same_file() {
    let (mut f, session) = fixture(1);
    f.platform.set_next_open(Some(PATH));
    let pick = f.core.pick_credential_key_file(&session).unwrap();
    assert_key_failure(&f.run(pick).0, save::Error::CredentialSameFile);
    assert_eq!(
        f.platform
            .references()
            .values()
            .filter(|p| p.as_str() == PATH)
            .count(),
        1
    );
}

#[test]
fn credential_generation_blocks_other_saves_until_verified_or_cancelled() {
    let (mut f, session) = fixture(1);
    let generate = f.core.generate_credential_key_file(&session).unwrap();
    let check = |f: &Fixture| {
        assert_eq!(
            f.core
                .request_credentials_save(
                    &session,
                    credential_change(PASSWORD, save::CredentialKeyFileChange::Remove)
                )
                .err(),
            Some(save::Error::Busy)
        );
    };
    check(&f);
    let (picker, grant) = credential_pick_receipt(&mut f, generate);
    let write = report_credential_grant(&f, picker, &grant);
    check(&f);
    let [effect] = write.effects.try_into().expect("one key write");
    let receipt = super::support::run_effect(&f.core, &mut f.platform, effect)
        .0
        .unwrap();
    let read = f.core.report(receipt, 0);
    check(&f);
    picked_key(f.run(read).0);
    assert!(
        f.core
            .request_credentials_save(
                &session,
                credential_change(PASSWORD, save::CredentialKeyFileChange::Remove)
            )
            .is_ok()
    );
}

#[test]
fn lock_releases_unclaimed_generation_and_ignores_claimed_late_success() {
    for claimed in [false, true] {
        let (mut f, session) = fixture(1);
        let generate = f.core.generate_credential_key_file(&session).unwrap();
        let (picker, grant) = credential_pick_receipt(&mut f, generate);
        let [write] = report_credential_grant(&f, picker, &grant)
            .effects
            .try_into()
            .expect("one key write");
        let Effect::WriteNewFile { token, .. } = write else {
            panic!("expected key write");
        };
        let duplicate = report_credential_grant(&f, picker, &grant);
        assert!(duplicate.effects.is_empty());
        if claimed {
            assert!(f.core.claim_effect(token));
        }
        let locked = f.core.lock();
        assert_eq!(
            locked.effects.contains(&Effect::DiscardSaveGrant {
                grant: grant.token.clone()
            }),
            !claimed
        );
        f.run(locked);
        assert!(!f.core.claim_effect(token));
        if claimed {
            assert!(
                report_credential_grant(&f, picker, &grant)
                    .effects
                    .is_empty()
            );
            let receipt = execute_effect(&f.platform, write).0.unwrap();
            let reply = f.core.report(receipt, 0);
            assert!(reply.events.is_empty());
            assert!(
                reply
                    .effects
                    .iter()
                    .any(|e| matches!(e, Effect::ReleaseReference { .. }))
            );
            f.run(reply);
            assert!(f.platform.file_bytes(GENERATED_KEY).is_some());
        } else {
            assert!(f.platform.file_bytes(GENERATED_KEY).is_none());
        }
        assert!(f.platform.save_grants_are_empty());
        assert!(!f.platform.references().values().any(|p| p == GENERATED_KEY));
    }
}

#[test]
fn lock_releases_written_key_reference_and_ignores_late_readback() {
    let (mut f, session) = fixture(1);
    let generate = f.core.generate_credential_key_file(&session).unwrap();
    let (picker, grant) = credential_pick_receipt(&mut f, generate);
    let [write] = report_credential_grant(&f, picker, &grant)
        .effects
        .try_into()
        .expect("one key write");
    let receipt = super::support::run_effect(&f.core, &mut f.platform, write)
        .0
        .unwrap();
    let [read] = f
        .core
        .report(receipt, 0)
        .effects
        .try_into()
        .expect("one key readback");
    let receipt = execute_effect(&f.platform, read).0.unwrap();
    f.run(f.core.lock());
    assert!(!f.platform.references().values().any(|p| p == GENERATED_KEY));
    let late = f.core.report(receipt, 0);
    assert!(late.events.is_empty());
    assert!(f.platform.file_bytes(GENERATED_KEY).is_some());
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
        assert!(f.platform.file_bytes(PATH).as_deref() == Some(changed.as_slice()));
        assert_dirty(&f.core, &session);
        assert_eq!(
            f.core.request_draft_save(&session, &revision).err(),
            Some(save::Error::ExternalModification)
        );
    }
}

#[test]
fn external_rewrite_after_successful_replace_blocks_save_and_preserves_draft() {
    let (mut f, session) = fixture(1);
    let revision = edit(&f.core, &session);
    let replace = emit_replace(&mut f, &session, &revision);
    let readback = published_readback(&mut f, replace);
    let external = super::support::synthetic_vault();
    f.platform.rewrite(PATH, &external);
    let receipt = execute_effect(&f.platform, readback).0.unwrap();
    let result = f.core.report(receipt, 0);
    fail(&result.events, save::Error::ExternalModification);
    assert!(result.effects.is_empty());
    assert!(f.platform.file_bytes(PATH).as_deref() == Some(external.as_slice()));
    assert_dirty(&f.core, &session);
    assert_eq!(
        f.core.request_draft_save(&session, &revision).err(),
        Some(save::Error::ExternalModification)
    );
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
    f.run(f.core.submit_access_at(AccessIntent::Retry(id), 0));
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
                f.platform.set_write_uncertain(true);
                let receipt = execute_effect(&f.platform, replace).0.unwrap();
                let readback = f.core.report(receipt, 0);
                fail(&f.run(readback).0, save::Error::OutcomeUncertain);
            }
            save::SaveBlockKind::Conflict => {
                unreachable!("conflict block is covered by session::save::tests")
            }
        }
        assert_eq!(f.core.save_block_kind(), Some(block));
        let context = keeva_core::menu::Context {
            window: "main".into(),
            session: Some(session.clone()),
            ..Default::default()
        };
        let menu = f.core.menu_snapshot(context);
        let enabled = |id| {
            menu.items
                .iter()
                .find(|item| item.id == id)
                .unwrap()
                .enabled
        };
        assert!(!menu.items.iter().any(|item| item.id == "reload"));
        for id in [
            "save",
            "undo",
            "redo",
            "newEntry",
            "recycleEntry",
            "openVault",
        ] {
            assert!(!enabled(id), "{id}");
        }
        assert_dirty(&f.core, &session);
        assert!(matches!(
            f.core.request_close("close".into(), CloseScope::Process),
            CloseReply::Confirm { can_save: false },
        ));
        assert!(matches!(
            f.core
                .choose_close("close", keeva_core::close::Decision::Discard),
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
                .contains(&Event::Locked(keeva_core::LockReason::Manual))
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
        assert!(f.platform.file_bytes(PATH).as_deref() == Some(before.as_slice()));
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
                f.platform.set_write_uncertain(true);
                execute_effect(&f.platform, replace).0.unwrap()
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

fn history_edit(
    enabled: Option<bool>,
    items: Option<i64>,
    bytes: Option<i64>,
) -> save::LibrarySettingsEdit {
    save::LibrarySettingsEdit {
        name: None,
        history_enabled: enabled,
        history_max_items: items,
        history_max_size: bytes,
        recycle_enabled: None,
    }
}

fn apply_history_edit(f: &mut Fixture, session: &str, edit: save::LibrarySettingsEdit) {
    let reference = f
        .core
        .preview_library_settings(session, edit)
        .unwrap()
        .reference;
    let request = f
        .core
        .request_library_settings_save(session, reference, true)
        .unwrap();
    assert!(
        f.run(request)
            .0
            .contains(&Event::Save(save::Event::LibrarySettingsSaved {
                reference
            }))
    );
}

fn assert_history(
    f: &Fixture,
    session: &str,
    enabled: bool,
    items: Option<i64>,
    bytes: Option<i64>,
) {
    let settings = f.core.library_settings(session).unwrap();
    assert_eq!(
        (
            settings.history_enabled,
            settings.history_max_items,
            settings.history_max_size
        ),
        (enabled, items, bytes)
    );
}

#[test]
fn history_switch_remembers_only_committed_positive_limits_in_the_unlocked_session() {
    let (mut f, session) = fixture_with(1, |db| {
        db.meta.history_max_items = Some(23);
        db.meta.history_max_size = Some(12345);
    });
    assert_history(&f, &session, true, Some(23), Some(12345));
    let revision = edit(&f.core, &session);
    f.run(f.core.request_draft_save(&session, &revision).unwrap());
    let disable = f
        .core
        .preview_library_settings(&session, history_edit(Some(false), None, None))
        .unwrap();
    assert_eq!((disable.affected_entries, disable.removed_versions), (1, 1));
    assert_eq!(
        f.core
            .request_library_settings_save(&session, disable.reference, false)
            .err(),
        Some(save::Error::SettingsConfirmationRequired)
    );
    let request = f
        .core
        .request_library_settings_save(&session, disable.reference, true)
        .unwrap();
    assert!(
        f.run(request)
            .0
            .contains(&Event::Save(save::Event::LibrarySettingsSaved {
                reference: disable.reference
            }))
    );
    assert_history(&f, &session, false, Some(0), Some(0));
    apply_history_edit(&mut f, &session, history_edit(Some(true), None, None));
    assert_history(&f, &session, true, Some(23), Some(12345));
    apply_history_edit(&mut f, &session, history_edit(None, Some(37), Some(54321)));
    f.core
        .preview_library_settings(&session, history_edit(None, Some(99), None))
        .unwrap();
    apply_history_edit(&mut f, &session, history_edit(Some(false), None, None));
    apply_history_edit(&mut f, &session, history_edit(Some(true), None, None));
    assert_history(&f, &session, true, Some(37), Some(54321));
    apply_history_edit(&mut f, &session, history_edit(Some(false), None, None));
    f.run(f.core.lock());
    let id = f.open(PATH);
    f.unlock(&id, PASSWORD);
    let fresh = f.core.workspace_start(1).unwrap().session;
    apply_history_edit(&mut f, &fresh, history_edit(Some(true), None, None));
    assert_history(&f, &fresh, true, Some(10), Some(6 * 1024 * 1024));
}

#[test]
fn enabling_history_repairs_only_zero_limits_and_preserves_unlimited_or_absent_values() {
    for (items, bytes, expected_items, expected_bytes) in [
        (Some(0), Some(-1), Some(10), Some(-1)),
        (Some(-1), Some(0), Some(-1), Some(6 * 1024 * 1024)),
        (None, Some(0), None, Some(6 * 1024 * 1024)),
        (Some(0), Some(12345), Some(10), Some(12345)),
    ] {
        let (mut f, session) = fixture_with(1, |db| {
            db.meta.history_max_items = items;
            db.meta.history_max_size = bytes;
        });
        assert!(!f.core.library_settings(&session).unwrap().history_enabled);
        apply_history_edit(&mut f, &session, history_edit(Some(true), None, None));
        assert_history(&f, &session, true, expected_items, expected_bytes);
    }
    let (mut f, session) = fixture_with(1, |db| {
        db.meta.history_max_items = Some(-1);
        db.meta.history_max_size = Some(-1);
    });
    assert_history(&f, &session, true, Some(-1), Some(-1));
    apply_history_edit(&mut f, &session, history_edit(Some(false), None, None));
    apply_history_edit(&mut f, &session, history_edit(Some(true), None, None));
    assert_history(&f, &session, true, Some(10), Some(6 * 1024 * 1024));
}

#[test]
fn history_switch_rejects_explicit_limits_in_the_same_edit() {
    let (f, session) = fixture(1);
    for enabled in [true, false] {
        for (items, bytes) in [(Some(0), None), (None, Some(200))] {
            assert_eq!(
                f.core
                    .preview_library_settings(&session, history_edit(Some(enabled), items, bytes))
                    .err(),
                Some(save::Error::SettingsInvalidHistoryLimit)
            );
        }
    }
}

fn fail_published_read(f: &mut Fixture, request: Reply) {
    let replace = replace_after_read(f, request);
    let readback = published_readback(f, replace);
    fail_readback(f, readback);
}

fn fail_readback(f: &mut Fixture, readback: Effect) {
    f.platform.set_next_file_failure(Some(FileError::Io.into()));
    let receipt = execute_effect(&f.platform, readback).0.unwrap();
    let reply = f.core.report(receipt, 0);
    fail(&reply.events, save::Error::ReadbackUnavailable);
    assert!(reply.effects.is_empty());
}

fn library_readback_refs(
    core: &Core,
    session: &str,
) -> Result<(Option<u64>, Option<u64>), save::Error> {
    core.library_settings(session).map(|view| {
        (
            view.pending_settings_readback,
            view.pending_credentials_readback,
        )
    })
}

#[test]
fn library_settings_projects_only_the_settings_reference_until_verified_or_locked() {
    for lock in [false, true] {
        let (mut f, session) = fixture(1);
        let preview = f
            .core
            .preview_library_settings(
                &session,
                save::LibrarySettingsEdit {
                    name: Some("Synthetic library".into()),
                    history_enabled: None,
                    history_max_items: None,
                    history_max_size: None,
                    recycle_enabled: None,
                },
            )
            .unwrap();
        let request = f
            .core
            .request_library_settings_save(&session, preview.reference, false)
            .unwrap();
        assert_eq!(library_readback_refs(&f.core, &session), Ok((None, None)));
        fail_published_read(&mut f, request);
        let (reference, credentials) = library_readback_refs(&f.core, &session).unwrap();
        assert_eq!((reference, credentials), (Some(preview.reference), None));
        if lock {
            lock_and_check_readback_refs(&mut f, &session, PASSWORD);
        } else {
            let reference = reference.unwrap();
            let retry = f
                .core
                .request_library_settings_save(&session, reference, true)
                .unwrap();
            verify_library_retry(
                &mut f,
                &session,
                retry,
                save::Event::LibrarySettingsSaved { reference },
            );
        }
    }
}

#[test]
fn library_settings_projects_only_the_credentials_reference_until_verified_or_locked() {
    const NEW_PASSWORD: &str = "synthetic replacement";
    for lock in [false, true] {
        let (mut f, session) = fixture(1);
        let mut change = credential_change(PASSWORD, save::CredentialKeyFileChange::Keep);
        change.new_password = Zeroizing::new(NEW_PASSWORD.into());
        change.confirmation = change.new_password.clone();
        let request = f.core.request_credentials_save(&session, change).unwrap();
        assert_eq!(library_readback_refs(&f.core, &session), Ok((None, None)));
        fail_published_read(&mut f, request.reply);
        let (settings, reference) = library_readback_refs(&f.core, &session).unwrap();
        assert_eq!((settings, reference), (None, Some(request.reference)));
        if lock {
            lock_and_check_readback_refs(&mut f, &session, NEW_PASSWORD);
        } else {
            let reference = reference.unwrap();
            let retry = f
                .core
                .retry_credentials_readback(&session, reference)
                .unwrap();
            verify_library_retry(
                &mut f,
                &session,
                retry,
                save::Event::CredentialsSaved { reference },
            );
        }
    }
}

fn verify_library_retry(f: &mut Fixture, session: &str, retry: Reply, saved: save::Event) {
    assert!(matches!(
        retry.effects.as_slice(),
        [Effect::ReadFile { .. }]
    ));
    assert_eq!(library_readback_refs(&f.core, session), Ok((None, None)));
    assert!(f.run(retry).0.contains(&Event::Save(saved)));
    assert_eq!(library_readback_refs(&f.core, session), Ok((None, None)));
}

fn lock_and_check_readback_refs(f: &mut Fixture, session: &str, password: &str) {
    f.run(f.core.lock());
    assert_eq!(
        library_readback_refs(&f.core, session),
        Err(save::Error::Stale)
    );
    let library = f.open(PATH);
    f.unlock(&library, password);
    let fresh = f.core.workspace_start(1).unwrap().session;
    assert_eq!(library_readback_refs(&f.core, &fresh), Ok((None, None)));
}

#[test]
fn unreadable_readback_can_only_retry_verification() {
    let (mut f, session) = fixture(1);
    let revision = edit(&f.core, &session);
    let replace = emit_replace(&mut f, &session, &revision);
    assert!(f.core.claim_effect(token(&replace)));
    f.platform.set_write_uncertain(true);
    let outcome = execute_effect(&f.platform, replace).0.unwrap();
    assert!(matches!(
        outcome,
        Outcome::FileReplaced {
            result: Err(FileError::OutcomeUncertain),
            ..
        }
    ));
    let readback = readback_effect(f.core.report(outcome, 0));
    fail_readback(&mut f, readback);
    assert_eq!(library_readback_refs(&f.core, &session), Ok((None, None)));
    assert_dirty(&f.core, &session);
    let retry = f.core.request_draft_save(&session, &revision).unwrap();
    let receipt = execute_effect(&f.platform, readback_effect(retry))
        .0
        .unwrap();
    let result = f.core.report(receipt, 0);
    fail(&result.events, save::Error::OutcomeUncertain);
    assert!(result.effects.is_empty());
    assert_dirty(&f.core, &session);
    assert_eq!(
        f.core.request_draft_save(&session, &revision).err(),
        Some(save::Error::OutcomeUncertain)
    );
}

#[test]
fn lock_revokes_unclaimed_replace_and_late_draft_readback() {
    let (mut f, session) = fixture(1);
    let revision = edit(&f.core, &session);
    let replace = emit_replace(&mut f, &session, &revision);
    f.run(f.core.lock());
    assert!(!f.core.claim_effect(token(&replace)));

    let (mut f, session) = fixture(1);
    let revision = edit(&f.core, &session);
    let replace = emit_replace(&mut f, &session, &revision);
    let readback = published_readback(&mut f, replace);
    let receipt = execute_effect(&f.platform, readback).0.unwrap();
    assert!(matches!(receipt, Outcome::FileRead { result: Ok(_), .. }));
    f.run(f.core.lock());
    let late = f.core.report(receipt, 0);
    assert!(f.run(late).0.is_empty());
    assert_eq!(f.core.access_view().phase, AccessPhase::Locked);
    assert_eq!(
        f.core.request_draft_save(&session, &revision).err(),
        Some(save::Error::Stale)
    );
}

#[test]
fn uncertain_new_file_is_not_registered() {
    let mut f = Fixture::new();
    f.platform.set_next_save(Some("/syn/uncertain.kdbx"));
    f.platform.set_write_uncertain(true);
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
    let outcome = execute_effect(&f.platform, replace).0.unwrap();
    let readback = f.core.report(outcome, 0);
    f.run(readback);
    let CloseReply::Allow(allow_reply) = f.core.request_close("window".into(), CloseScope::Window)
    else {
        panic!("expected Allow");
    };
    assert!(
        allow_reply
            .effects
            .iter()
            .any(|e| matches!(e, Effect::HideWindow))
    );
    assert!(
        !allow_reply
            .events
            .iter()
            .any(|e| matches!(e, Event::Locked(_)))
    );
    assert_eq!(f.core.access_view().phase, AccessPhase::Unlocked);

    let (mut f, session) = fixture(1);
    let revision = edit(&f.core, &session);
    let replace = emit_replace(&mut f, &session, &revision);
    let token = self::token(&replace);
    assert!(f.core.claim_effect(token));
    f.run(f.core.lock());
    let outcome = execute_effect(&f.platform, replace).0.unwrap();
    let late = f.core.report(outcome, 0);
    assert!(late.events.is_empty());
    f.run(late);
    f.platform.add_file(
        "/syn/another.kdbx",
        &super::support::synthetic_vault(),
        true,
    );
    let id = f.open("/syn/another.kdbx");
    f.run(f.core.submit_access_at(
        AccessIntent::UnlockWithPassword {
            id,
            secret: Zeroizing::new(PASSWORD.into()),
        },
        0,
    ));
    assert_eq!(f.core.access_view().phase, AccessPhase::Unlocked);
}

/// Cached KDF saves must stay readable by an independent parser with no cache.
#[test]
fn cached_kdf_saves_produce_fresh_ciphertext_readable_by_cold_parser() {
    const NEW_PASSWORD: &str = "synthetic-new-password";
    fn cold(bytes: &[u8], password: &str) -> Database {
        Database::parse(bytes, DatabaseKey::new().with_password(password)).unwrap()
    }
    fn titles(db: &Database) -> Vec<String> {
        let mut titles: Vec<_> = db
            .iter_all_entries()
            .map(|entry| entry.fields[fields::TITLE].get().to_string())
            .collect();
        titles.sort();
        titles
    }
    for minor in [0, 1] {
        let (mut f, session) = fixture(minor);
        let mut previous = f.platform.file_bytes(PATH).unwrap().to_vec();
        let mut check = |f: &Fixture, password: &str, expected: &[&str]| {
            let bytes = f.platform.file_bytes(PATH).unwrap().to_vec();
            assert_ne!(bytes, previous, "fresh ciphertext");
            assert_eq!(titles(&cold(&bytes, password)), expected);
            previous = bytes;
        };

        let entry = entries(&f.core, &session, &Scope::All).unwrap().remove(0);
        let preview = f
            .core
            .preview_structure(
                &session,
                structure::Intent::Remove(structure::ObjectRef::Entry(&entry.id)),
            )
            .unwrap();
        let reply = f
            .core
            .request_structure_save(&session, preview.reference, structure::Decision::default())
            .unwrap();
        f.run(reply);
        check(&f, PASSWORD, &["Before"]);

        let undo = f.core.structure_undo_state(&session).unwrap();
        let reply = f
            .core
            .request_structure_undo(&session, undo.reference, structure::Direction::Undo)
            .unwrap();
        f.run(reply);
        check(&f, PASSWORD, &["Before"]);

        let revision = edit(&f.core, &session);
        f.run(f.core.request_draft_save(&session, &revision).unwrap());
        check(&f, PASSWORD, &["After"]);

        let save = f
            .core
            .request_credentials_save(
                &session,
                save::CredentialChange {
                    current_password: Zeroizing::new(PASSWORD.into()),
                    new_password: Zeroizing::new(NEW_PASSWORD.into()),
                    confirmation: Zeroizing::new(NEW_PASSWORD.into()),
                    key_file: save::CredentialKeyFileChange::Keep,
                },
            )
            .unwrap();
        f.run(save.reply);
        check(&f, NEW_PASSWORD, &["After"]);
        assert!(
            Database::parse(
                &f.platform.file_bytes(PATH).unwrap(),
                DatabaseKey::new().with_password(PASSWORD)
            )
            .is_err()
        );
    }
}

#[test]
fn save_error_retryable_and_blocking_classification_matches_save_contract() {
    use save::Error;
    let all_file_errors = [
        FileError::NotFound,
        FileError::PermissionDenied,
        FileError::AlreadyExists,
        FileError::TooLarge,
        FileError::InvalidReference,
        FileError::Unsupported,
        FileError::Io,
        FileError::OutcomeUncertain,
        FileError::Unexpected,
    ];
    for file_error in all_file_errors {
        let read_err = Error::Read(file_error);
        let read_retry = matches!(
            file_error,
            FileError::Io | FileError::InvalidReference | FileError::Unexpected
        );
        assert!(read_err.is_retryable() == read_retry);
        assert!(read_err.blocks_save() == matches!(file_error, FileError::OutcomeUncertain));
        assert!(!(read_err.is_retryable() && read_err.blocks_save()));

        let publish_err = Error::Publish(file_error);
        let publish_retry = matches!(file_error, FileError::Io | FileError::InvalidReference);
        assert!(publish_err.is_retryable() == publish_retry);
        assert!(publish_err.blocks_save() == matches!(file_error, FileError::OutcomeUncertain));
        assert!(!(publish_err.is_retryable() && publish_err.blocks_save()));
    }

    assert!(Error::ReadbackUnavailable.is_retryable());
    assert!(!Error::ReadbackUnavailable.blocks_save());

    for blocking in [
        Error::ExternalModification,
        Error::Conflict,
        Error::OutcomeUncertain,
    ] {
        assert!(!blocking.is_retryable(), "{blocking:?}");
        assert!(blocking.blocks_save(), "{blocking:?}");
    }

    for terminal_non_blocking in [
        Error::Busy,
        Error::Unavailable,
        Error::Stale,
        Error::NoChanges,
        Error::TitleRequired,
        Error::Unsupported,
        Error::Limit,
        Error::Candidate,
        Error::Structure(structure::CommandError::NoChanges),
        Error::HistoryConfirmationRequired,
        Error::HistoryUnavailable,
        Error::SettingsInvalidName,
        Error::SettingsInvalidHistoryLimit,
        Error::SettingsConfirmationRequired,
        Error::SettingsExpired,
        Error::CredentialEmptyPassword,
        Error::CredentialCurrentRequired,
        Error::CredentialPasswordTooLong,
        Error::CredentialConfirmationMismatch,
        Error::CredentialCurrentRejected,
        Error::CredentialKeyFile,
        Error::CredentialSameFile,
        Error::CredentialExpired,
    ] {
        assert!(
            !terminal_non_blocking.is_retryable(),
            "{terminal_non_blocking:?}"
        );
        assert!(
            !terminal_non_blocking.blocks_save(),
            "{terminal_non_blocking:?}"
        );
    }
}

#[test]
fn history_count_parse_and_format_match_settings_bounds() {
    use save::LibrarySettings;
    assert_eq!(LibrarySettings::format_history_count(None), "");
    assert_eq!(LibrarySettings::format_history_count(Some(-1)), "");
    assert_eq!(LibrarySettings::format_history_count(Some(0)), "");
    assert_eq!(LibrarySettings::format_history_count(Some(-2)), "");
    assert_eq!(LibrarySettings::format_history_count(Some(1)), "1");
    assert_eq!(LibrarySettings::format_history_count(Some(10)), "10");
    assert_eq!(
        LibrarySettings::format_history_count(Some(i64::MAX)),
        "9223372036854775807"
    );

    assert_eq!(LibrarySettings::parse_history_count("1"), Ok(1));
    assert_eq!(LibrarySettings::parse_history_count(" 007 "), Ok(7));
    assert_eq!(LibrarySettings::parse_history_count("+42"), Ok(42));
    assert_eq!(
        LibrarySettings::parse_history_count("9223372036854775807"),
        Ok(i64::MAX)
    );

    for invalid in [
        "",
        "   ",
        "+",
        "0",
        "-1",
        "-10",
        "1.5",
        "1e2",
        "1_0",
        "10a",
        "9223372036854775808",
    ] {
        assert_eq!(
            LibrarySettings::parse_history_count(invalid),
            Err(save::Error::SettingsInvalidHistoryLimit),
            "input: {invalid:?}"
        );
    }

    let (mut f, session) = fixture(1);
    let parsed = LibrarySettings::parse_history_count(" 15 ").unwrap();
    let preview = f
        .core
        .preview_library_settings(
            &session,
            save::LibrarySettingsEdit {
                name: None,
                history_enabled: None,
                history_max_items: Some(parsed),
                history_max_size: None,
                recycle_enabled: None,
            },
        )
        .unwrap();
    let reply = f
        .core
        .request_library_settings_save(&session, preview.reference, false)
        .unwrap();
    assert!(
        f.run(reply)
            .0
            .iter()
            .any(|event| matches!(event, Event::Save(save::Event::LibrarySettingsSaved { .. })))
    );
    let settings = f.core.library_settings(&session).unwrap();
    assert_eq!(
        LibrarySettings::format_history_count(settings.history_max_items),
        "15"
    );
    assert_eq!(
        keeva_core::format_history_count(settings.history_max_items.unwrap()),
        "15"
    );
}

#[test]
fn unexpected_on_save_read_is_retryable_while_atomic_replace_promotes_to_uncertain() {
    // 1. Pre-write FileRead returning FileError::Unexpected is retryable without blocking save.
    let (mut f, session) = fixture(1);
    let revision = edit(&f.core, &session);
    let read_reply = f.core.request_draft_save(&session, &revision).unwrap();
    let [
        Effect::ReadFile {
            token: read_token, ..
        },
    ] = read_reply.effects.as_slice()
    else {
        panic!("expected ReadFile");
    };
    let read_fail = f.core.report(
        Outcome::FileRead {
            token: *read_token,
            result: Err(FileError::Unexpected),
        },
        1,
    );
    assert!(matches!(
        read_fail.events.as_slice(),
        [Event::Save(save::Event::Failed(save::Error::Read(
            FileError::Unexpected
        )))]
    ));
    assert!(f.core.save_block_kind().is_none());
    assert_dirty(&f.core, &session);

    // Retry succeeds cleanly.
    let retry_reply = f.core.request_draft_save(&session, &revision).unwrap();
    let (events, _) = f.run(retry_reply);
    assert!(
        events
            .iter()
            .any(|e| matches!(e, Event::Save(save::Event::Saved { .. })))
    );

    // 2. FileReplaced returning FileError::Unexpected when disk unchanged -> UncertainOriginal -> Publish(Io).
    let (mut f, session) = fixture(1);
    let revision = edit(&f.core, &session);
    let replace = emit_replace(&mut f, &session, &revision);
    let replace_token = token(&replace);
    assert!(f.core.claim_effect(replace_token));
    let post = f.core.report(
        Outcome::FileReplaced {
            token: replace_token,
            result: Err(FileError::Unexpected),
        },
        2,
    );
    assert!(matches!(post.effects.as_slice(), [Effect::ReadFile { .. }]));
    let (events, _) = f.run(post);
    fail(&events, save::Error::Publish(FileError::Io));
    assert!(f.core.save_block_kind().is_none());
    assert_dirty(&f.core, &session);

    // 3. FileReplaced returning FileError::Unexpected when local candidate actually landed -> PostUncertainCheck detects UncertainCandidate -> OutcomeUncertain block.
    let (mut f, session) = fixture(1);
    let revision = edit(&f.core, &session);
    let replace = emit_replace(&mut f, &session, &revision);
    let replace_token = token(&replace);
    let Effect::AtomicReplace { bytes, .. } = &replace else {
        panic!("expected replace");
    };
    let candidate_bytes = bytes.clone();
    assert!(f.core.claim_effect(replace_token));
    f.platform.add_file(PATH, &candidate_bytes, true);
    let post = f.core.report(
        Outcome::FileReplaced {
            token: replace_token,
            result: Err(FileError::Unexpected),
        },
        3,
    );
    let (events, _) = f.run(post);
    fail(&events, save::Error::OutcomeUncertain);
    assert!(matches!(
        f.core.save_block_kind(),
        Some(save::SaveBlockKind::OutcomeUncertain)
    ));

    // 4. FileReplaced returning FileError::Unexpected when file was modified externally -> ExternalModification block.
    let (mut f, session) = fixture(1);
    let revision = edit(&f.core, &session);
    let replace = emit_replace(&mut f, &session, &revision);
    let replace_token = token(&replace);
    assert!(f.core.claim_effect(replace_token));
    f.platform
        .add_file(PATH, b"not-original-and-not-candidate", true);
    let post = f.core.report(
        Outcome::FileReplaced {
            token: replace_token,
            result: Err(FileError::Unexpected),
        },
        4,
    );
    let (events, _) = f.run(post);
    fail(&events, save::Error::ExternalModification);
    assert!(matches!(
        f.core.save_block_kind(),
        Some(save::SaveBlockKind::ExternalModification)
    ));

    // 5. Post-uncertain readback failing with FileError::Unexpected leaves save unresolved (ReadbackUnavailable).
    let (mut f, session) = fixture(1);
    let revision = edit(&f.core, &session);
    let replace = emit_replace(&mut f, &session, &revision);
    let replace_token = token(&replace);
    assert!(f.core.claim_effect(replace_token));
    let post = f.core.report(
        Outcome::FileReplaced {
            token: replace_token,
            result: Err(FileError::Unexpected),
        },
        5,
    );
    let [
        Effect::ReadFile {
            token: readback_token,
            ..
        },
    ] = post.effects.as_slice()
    else {
        panic!("expected ReadFile readback");
    };
    let readback_fail = f.core.report(
        Outcome::FileRead {
            token: *readback_token,
            result: Err(FileError::Unexpected),
        },
        6,
    );
    fail(&readback_fail.events, save::Error::ReadbackUnavailable);
}

#[test]
fn close_save_settled_emits_once_across_verified_finish_unresolved_and_cancel() {
    // 1. Verified save finish -> CloseSaveSettled emitted on final verified receipt.
    let (mut f, session) = fixture(1);
    let _revision = edit(&f.core, &session);
    assert!(matches!(
        f.core
            .request_close("close-verified".into(), CloseScope::Process),
        CloseReply::Confirm { can_save: true }
    ));
    let CloseReply::StartSave(save_reply) = f
        .core
        .choose_close("close-verified", keeva_core::close::Decision::Save)
    else {
        panic!("expected StartSave");
    };
    let (events, _) = f.run(save_reply);
    assert_eq!(
        events
            .iter()
            .filter(|e| matches!(e, Event::CloseSaveSettled { request_id } if request_id == "close-verified"))
            .count(),
        1
    );

    // 2. Failed prewrite save (finish) -> CloseSaveSettled emitted once.
    let (f, session) = fixture(1);
    let revision = edit(&f.core, &session);
    let read_reply = f.core.request_draft_save(&session, &revision).unwrap();
    let [
        Effect::ReadFile {
            token: read_token, ..
        },
    ] = read_reply.effects.as_slice()
    else {
        panic!("expected ReadFile");
    };
    assert!(matches!(
        f.core
            .request_close("close-failed".into(), CloseScope::Window),
        CloseReply::WaitForSave
    ));
    let fail_reply = f.core.report(
        Outcome::FileRead {
            token: *read_token,
            result: Err(FileError::Io),
        },
        1,
    );
    assert_eq!(
        fail_reply
            .events
            .iter()
            .filter(|e| matches!(e, Event::CloseSaveSettled { request_id } if request_id == "close-failed"))
            .count(),
        1
    );
    assert!(fail_reply.changed());

    // 3. Unresolved readback (mark_unresolved) emits CloseSaveSettled once; subsequent finish does not duplicate it.
    let (mut f, session) = fixture(1);
    let revision = edit(&f.core, &session);
    let replace = emit_replace(&mut f, &session, &revision);
    assert!(f.core.claim_effect(token(&replace)));
    assert!(matches!(
        f.core
            .request_close("close-unresolved".into(), CloseScope::Process),
        CloseReply::WaitForSave
    ));
    let (replace_outcome, _) = execute_effect(&f.platform, replace);
    let readback_req = f.core.report(replace_outcome.unwrap(), 2);
    let [
        Effect::ReadFile {
            token: rb_token, ..
        },
    ] = readback_req.effects.as_slice()
    else {
        panic!("expected ReadFile readback");
    };
    let unresolved = f.core.report(
        Outcome::FileRead {
            token: *rb_token,
            result: Err(FileError::Io),
        },
        3,
    );
    assert_eq!(
        unresolved
            .events
            .iter()
            .filter(|e| matches!(e, Event::CloseSaveSettled { request_id } if request_id == "close-unresolved"))
            .count(),
        1
    );
    assert!(unresolved.changed());

    // 4. Lock/cancel during prewrite read (revoke_save) -> CloseSaveSettled emitted once.
    let (f, session) = fixture(1);
    let revision = edit(&f.core, &session);
    let _ = f.core.request_draft_save(&session, &revision).unwrap();
    assert!(matches!(
        f.core
            .request_close("close-cancel".into(), CloseScope::SecondaryWindow),
        CloseReply::WaitForSave
    ));
    let locked = f.core.lock();
    assert_eq!(
        locked
            .events
            .iter()
            .filter(|e| matches!(e, Event::CloseSaveSettled { request_id } if request_id == "close-cancel"))
            .count(),
        1
    );
    assert!(locked.changed());
}

#[test]
fn validate_credentials_change_matches_save_preflight_without_side_effects() {
    use save::CredentialKeyFileChange::{Keep, Remove, Replace};

    let (mut f, session) = fixture(1);
    let initial_refs = f.platform.references().len();
    let initial_bytes = f.platform.file_bytes(PATH).unwrap().to_vec();

    // 1. Pure input validation order: TooLong -> Mismatch -> EmptyPassword(&&Keep).
    let mut too_long = credential_change(PASSWORD, Keep);
    too_long.confirmation.extend(std::iter::repeat_n('a', 4097));
    too_long.new_password = Zeroizing::new("mismatch".into());
    assert!(matches!(
        f.core.validate_credentials_change(&session, &too_long),
        Err(save::Error::CredentialPasswordTooLong)
    ));

    let mut mismatch = credential_change(PASSWORD, Keep);
    mismatch.confirmation.push('a');
    assert!(matches!(
        f.core.validate_credentials_change(&session, &mismatch),
        Err(save::Error::CredentialConfirmationMismatch)
    ));

    assert!(matches!(
        f.core
            .validate_credentials_change(&session, &credential_change(PASSWORD, Keep)),
        Err(save::Error::CredentialEmptyPassword)
    ));

    // Empty new password is valid when removing or replacing keyfile; produces zero disk/state/ref/effect changes.
    let before_view = f.core.access_view();
    assert!(
        f.core
            .validate_credentials_change(&session, &credential_change(PASSWORD, Remove))
            .is_ok()
    );
    assert!(f.core.access_view() == before_view);
    assert!(f.platform.references().len() == initial_refs);
    assert!(
        f.platform
            .file_bytes(PATH)
            .is_some_and(|b| b == initial_bytes.as_slice())
    );
    assert!(f.platform.save_grants_are_empty());
    assert!(f.core.save_block_kind().is_none());

    // Empty current password is rejected for a password-protected vault without side effects.
    let mut empty_current = credential_change(PASSWORD, Remove);
    empty_current.current_password = Zeroizing::new(String::new());
    assert!(matches!(
        f.core.validate_credentials_change(&session, &empty_current),
        Err(save::Error::CredentialCurrentRequired)
    ));
    assert!(matches!(
        f.core.request_credentials_save(&session, empty_current),
        Err(save::Error::CredentialCurrentRequired)
    ));
    assert!(f.core.access_view() == before_view);
    assert!(f.platform.references().len() == initial_refs);
    assert!(
        f.platform
            .file_bytes(PATH)
            .is_some_and(|b| b == initial_bytes.as_slice())
    );
    assert!(f.platform.save_grants_are_empty());
    assert!(f.core.save_block_kind().is_none());

    // 2. Replace checks picker selection validity without consuming it.
    assert!(matches!(
        f.core.validate_credentials_change(
            &session,
            &credential_change(PASSWORD, Replace { reference: 999_999 }),
        ),
        Err(save::Error::CredentialExpired)
    ));

    f.platform.set_next_save(Some(GENERATED_KEY));
    let generate = f.core.generate_credential_key_file(&session).unwrap();
    // Keyfile generation in progress rejects with Busy without advancing or mutating picker.
    assert!(matches!(
        f.core
            .validate_credentials_change(&session, &credential_change(PASSWORD, Remove)),
        Err(save::Error::Busy)
    ));
    let reference = picked_key(f.run(generate).0);
    assert!(
        f.core
            .validate_credentials_change(
                &session,
                &credential_change(PASSWORD, Replace { reference })
            )
            .is_ok()
    );

    // 3. Stale session and active dirty draft are rejected cleanly; final request_credentials_save still consumes the unconsumed selection.
    assert!(matches!(
        f.core.validate_credentials_change(
            "missing-session",
            &credential_change(PASSWORD, Replace { reference }),
        ),
        Err(save::Error::Stale)
    ));

    let revision = edit(&f.core, &session);
    assert!(matches!(
        f.core.validate_credentials_change(
            &session,
            &credential_change(PASSWORD, Replace { reference }),
        ),
        Err(save::Error::Busy)
    ));
    f.core.discard_draft(&session, &revision).unwrap();

    // Pending save rejects preflight with Busy.
    let req = f
        .core
        .request_credentials_save(&session, credential_change(PASSWORD, Replace { reference }))
        .unwrap();
    assert!(matches!(
        f.core
            .validate_credentials_change(&session, &credential_change(PASSWORD, Remove)),
        Err(save::Error::Busy)
    ));
    assert!(
        f.run(req.reply)
            .0
            .iter()
            .any(|e| matches!(e, Event::Save(save::Event::CredentialsSaved { reference: r }) if *r == req.reference))
    );
}

#[test]
fn generated_and_picked_credential_key_files_succeed_when_os_omits_display_name() {
    let mut f = Fixture::new();
    f.platform.set_omit_display_name(true);
    f.platform.add_file(
        "/syn/unnamed.kdbx",
        &super::support::synthetic_vault(),
        true,
    );
    let id = f.open("/syn/unnamed.kdbx");
    assert_eq!(f.core.access_view().target.unwrap().file_name, None);
    f.unlock(&id, PASSWORD);
    let session = f.core.workspace_start(1).unwrap().session;

    // When both database_name and target.file_name are missing, suggested_name falls back to KeyFile.keyx.
    let gen_reply = f.core.generate_credential_key_file(&session).unwrap();
    assert!(matches!(
        gen_reply.effects.as_slice(),
        [Effect::PickSaveFile { suggested_name, extensions, .. }]
            if suggested_name == "KeyFile.keyx" && extensions == &["keyx"]
    ));
    f.platform
        .set_next_save(Some("/syn/unnamed-generated.keyx"));
    let picked_event = f
        .run(gen_reply)
        .0
        .into_iter()
        .find_map(|event| match event {
            Event::Save(save::Event::CredentialKeyFilePicked(selection)) => Some(selection),
            _ => None,
        })
        .expect("generated key file selection with missing OS display name");
    assert_eq!(picked_event.display_name, None);

    let save = f
        .core
        .request_credentials_save(
            &session,
            save::CredentialChange {
                current_password: Zeroizing::new(PASSWORD.into()),
                new_password: Zeroizing::new("synthetic-new-password".into()),
                confirmation: Zeroizing::new("synthetic-new-password".into()),
                key_file: save::CredentialKeyFileChange::Replace {
                    reference: picked_event.reference,
                },
            },
        )
        .unwrap();
    assert!(
        f.run(save.reply)
            .0
            .contains(&Event::Save(save::Event::CredentialsSaved {
                reference: save.reference,
            }))
    );
    assert_eq!(f.core.access_view().target.unwrap().key_file_name, None);
    f.run(f.core.lock());
    f.unlock(&id, "synthetic-new-password");
    assert_eq!(f.core.access_view().phase, AccessPhase::Unlocked);
}
