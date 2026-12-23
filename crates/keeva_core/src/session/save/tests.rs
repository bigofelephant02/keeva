use super::*;
use crate::kdbx::MAX_PARSE_BYTES;
use crate::session::Effect;
use crate::session::draft::{Change, Target};
use crate::session::tests::{PASSWORD, fixture, unlock_fixture};
use crate::session::workspace::{Order, Query, Scope};
use crate::{FileRead, Outcome};
use keepass::db::fields;
use uuid::Uuid;

fn drive_local_save(
    core: &Core,
    bytes: &mut Vec<u8>,
    identity_seq: &mut u64,
    mut reply: Reply,
) -> Vec<SessionEvent> {
    let mut events = Vec::new();
    let id_value = |seq: u64| {
        if seq == 0 {
            "fixture".to_owned()
        } else {
            format!("published-{seq}")
        }
    };
    loop {
        events.append(&mut reply.events);
        if reply.effects.is_empty() {
            break;
        }
        let effect = reply.effects.remove(0);
        match effect {
            Effect::ReadFile { token, .. } => {
                let outcome = Outcome::FileRead {
                    token,
                    result: Ok(FileRead {
                        bytes: Zeroizing::new(bytes.clone()),
                        identity: Some(FileIdentity {
                            scope: "test".into(),
                            value: id_value(*identity_seq),
                        }),
                        writable: Some(true),
                    }),
                };
                reply.append(core.report(outcome, 0));
            }
            Effect::AtomicReplace {
                token,
                bytes: new_bytes,
                ..
            } => {
                assert!(core.claim_effect(token));
                *bytes = new_bytes.to_vec();
                *identity_seq += 1;
                let outcome = Outcome::FileReplaced {
                    token,
                    result: Ok(Some(FileIdentity {
                        scope: "test".into(),
                        value: id_value(*identity_seq),
                    })),
                };
                reply.append(core.report(outcome, 0));
            }
            _ => {}
        }
    }
    events
}

fn setup_local() -> (tempfile::TempDir, Core, String, Vec<u8>) {
    let dir = tempfile::tempdir().unwrap();
    let core = Core::new();
    core.start(dir.path().to_owned());
    let initial = fixture();
    unlock_fixture(&core, dir.path(), &initial, PASSWORD, 0);
    let session = core.workspace_start(1).unwrap().session;
    (dir, core, session, initial)
}

fn exceed_resident_budget(core: &Core) {
    core.with(|state| {
        state
            .unlocked
            .as_mut()
            .unwrap()
            .database
            .meta
            .database_description = Some(String::with_capacity(MAX_PARSE_BYTES - 1024));
    });
}

#[test]
fn resident_charge_is_enforced_across_draft_settings_credentials_and_readback() {
    let (_dir, core, session, mut bytes) = setup_local();
    let view = core
        .begin_draft(
            &session,
            Target::New {
                template: crate::template::Template::Login,
                group: None,
            },
        )
        .unwrap();
    let edited = core
        .update_draft(
            &session,
            &view.revision,
            1,
            Change::SetValue {
                field: fields::TITLE.into(),
                value: Zeroizing::new("Budget Draft".into()),
                edit_group: None,
            },
        )
        .unwrap();
    exceed_resident_budget(&core);
    let mut seq = 0;
    let reply = core.request_draft_save(&session, &edited.revision).unwrap();
    let events = drive_local_save(&core, &mut bytes, &mut seq, reply);
    assert!(events.contains(&SessionEvent::Save(Event::Failed(Error::Limit))));

    let (_dir, core, session, mut bytes) = setup_local();
    let preview = core
        .preview_library_settings(
            &session,
            LibrarySettingsEdit {
                name: Some("Budget Vault".into()),
                history_enabled: None,
                history_max_items: None,
                history_max_size: None,
                recycle_enabled: None,
            },
        )
        .unwrap();
    exceed_resident_budget(&core);
    let mut seq = 0;
    let reply = core
        .request_library_settings_save(&session, preview.reference, false)
        .unwrap();
    let events = drive_local_save(&core, &mut bytes, &mut seq, reply);
    assert!(events.contains(&SessionEvent::Save(Event::Failed(Error::Limit))));

    let (_dir, core, session, mut bytes) = setup_local();
    let save = core
        .request_credentials_save(
            &session,
            CredentialChange {
                current_password: Zeroizing::new(PASSWORD.into()),
                new_password: Zeroizing::new("synthetic-replacement-pw".into()),
                confirmation: Zeroizing::new("synthetic-replacement-pw".into()),
                key_file: CredentialKeyFileChange::Keep,
            },
        )
        .unwrap();
    exceed_resident_budget(&core);
    let mut seq = 0;
    let events = drive_local_save(&core, &mut bytes, &mut seq, save.reply);
    assert!(events.contains(&SessionEvent::Save(Event::Failed(Error::Limit))));

    let (_dir, core, session, bytes) = setup_local();
    let preview = core
        .preview_library_settings(
            &session,
            LibrarySettingsEdit {
                name: Some("Readback Budget Vault".into()),
                history_enabled: None,
                history_max_items: None,
                history_max_size: None,
                recycle_enabled: None,
            },
        )
        .unwrap();
    let mut reply = core
        .request_library_settings_save(&session, preview.reference, false)
        .unwrap();
    let Effect::ReadFile { token, .. } = reply.effects.remove(0) else {
        panic!("expected prewrite read");
    };
    let replace_reply = core.report(
        Outcome::FileRead {
            token,
            result: Ok(FileRead {
                bytes: Zeroizing::new(bytes),
                identity: Some(FileIdentity {
                    scope: "test".into(),
                    value: "fixture".into(),
                }),
                writable: Some(true),
            }),
        },
        0,
    );
    let Effect::AtomicReplace {
        token,
        bytes: candidate,
        ..
    } = replace_reply.effects.into_iter().next().unwrap()
    else {
        panic!("expected replace");
    };
    assert!(core.claim_effect(token));
    let readback_reply = core.report(
        Outcome::FileReplaced {
            token,
            result: Ok(Some(FileIdentity {
                scope: "test".into(),
                value: "published".into(),
            })),
        },
        0,
    );
    exceed_resident_budget(&core);
    let Effect::ReadFile { token, .. } = readback_reply.effects.into_iter().next().unwrap() else {
        panic!("expected readback read");
    };
    let final_reply = core.report(
        Outcome::FileRead {
            token,
            result: Ok(FileRead {
                bytes: Zeroizing::new(candidate.to_vec()),
                identity: Some(FileIdentity {
                    scope: "test".into(),
                    value: "published".into(),
                }),
                writable: Some(true),
            }),
        },
        0,
    );
    assert!(
        final_reply
            .events
            .contains(&SessionEvent::Save(Event::Failed(
                Error::ReadbackUnavailable
            )))
    );
}

#[test]
fn draft_save_event_resolves_post_save_navigation_via_save_outcome() {
    let (_dir, core, session, mut bytes) = setup_local();
    let mut seq = 0;
    let start = core.workspace_start(2).unwrap();
    let root_id = start.groups.id.clone();

    let sub_preview = core
        .preview_structure(
            &session,
            structure::Intent::CreateGroup {
                parent: &root_id,
                name: "Subgroup",
            },
        )
        .unwrap();
    let sub_reply = core
        .request_structure_save(
            &session,
            sub_preview.reference,
            structure::Decision::default(),
        )
        .unwrap();
    let sub_events = drive_local_save(&core, &mut bytes, &mut seq, sub_reply);
    let sub_id = sub_events
        .into_iter()
        .find_map(|e| match e {
            SessionEvent::Save(Event::StructureSaved {
                group: Some(group), ..
            }) => Some(group),
            _ => None,
        })
        .unwrap();

    let view = core
        .begin_draft(
            &session,
            Target::New {
                template: crate::template::Template::Login,
                group: None,
            },
        )
        .unwrap();
    let edited = core
        .update_draft(
            &session,
            &view.revision,
            1,
            Change::SetValue {
                field: fields::TITLE.into(),
                value: Zeroizing::new("New Tagged".into()),
                edit_group: None,
            },
        )
        .unwrap();
    let edited = core
        .update_draft(
            &session,
            &edited.revision,
            2,
            Change::SetTags(vec![Zeroizing::new("work".into())]),
        )
        .unwrap();
    let events = drive_local_save(
        &core,
        &mut bytes,
        &mut seq,
        core.request_draft_save(&session, &edited.revision).unwrap(),
    );
    let saved = events
        .into_iter()
        .find_map(|e| match e {
            SessionEvent::Save(ev @ Event::Saved { .. }) => Some(ev),
            _ => None,
        })
        .unwrap();
    assert_eq!(
        saved,
        Event::Saved {
            entry: match &saved {
                Event::Saved { entry, .. } => entry.clone(),
                _ => unreachable!(),
            },
            group: root_id.clone(),
            newly_created: true,
            group_changed: false,
            target_scope: Scope::Group(root_id.clone()),
            clear_search: true,
            remember_scope: true,
        }
    );
    let entry_id = match saved {
        Event::Saved { entry, .. } => entry,
        _ => unreachable!(),
    };

    core.workspace_remember(&session, Scope::Tag("work".into()))
        .unwrap();
    let view = core
        .begin_draft(&session, Target::Existing(entry_id.clone()))
        .unwrap();
    let edited = core
        .update_draft(
            &session,
            &view.revision,
            1,
            Change::SetValue {
                field: fields::TITLE.into(),
                value: Zeroizing::new("Still Tagged".into()),
                edit_group: None,
            },
        )
        .unwrap();
    let events = drive_local_save(
        &core,
        &mut bytes,
        &mut seq,
        core.request_draft_save(&session, &edited.revision).unwrap(),
    );
    assert!(events.contains(&SessionEvent::Save(Event::Saved {
        entry: entry_id.clone(),
        group: root_id.clone(),
        newly_created: false,
        group_changed: false,
        target_scope: Scope::Tag("work".into()),
        clear_search: false,
        remember_scope: false,
    })));

    let view = core
        .begin_draft(&session, Target::Existing(entry_id.clone()))
        .unwrap();
    let edited = core
        .update_draft(&session, &view.revision, 1, Change::SetTags(Vec::new()))
        .unwrap();
    let events = drive_local_save(
        &core,
        &mut bytes,
        &mut seq,
        core.request_draft_save(&session, &edited.revision).unwrap(),
    );
    assert!(events.contains(&SessionEvent::Save(Event::Saved {
        entry: entry_id.clone(),
        group: root_id.clone(),
        newly_created: false,
        group_changed: false,
        target_scope: Scope::Group(root_id.clone()),
        clear_search: true,
        remember_scope: true,
    })));

    core.workspace_remember(&session, Scope::All).unwrap();
    let page = core
        .workspace_browse(
            &session,
            Query {
                scope: &Scope::All,
                text: "",
                order: Order::Title,
                descending: false,
                selected: Some(&entry_id),
            },
        )
        .unwrap();
    assert!(page.selected_matches);
    let view = core
        .begin_draft(&session, Target::Existing(entry_id.clone()))
        .unwrap();
    let sub_uuid = Uuid::parse_str(&sub_id).unwrap();
    let edited = core
        .update_draft(&session, &view.revision, 1, Change::SetGroup(sub_uuid))
        .unwrap();
    let events = drive_local_save(
        &core,
        &mut bytes,
        &mut seq,
        core.request_draft_save(&session, &edited.revision).unwrap(),
    );
    assert!(events.contains(&SessionEvent::Save(Event::Saved {
        entry: entry_id,
        group: sub_id.clone(),
        newly_created: false,
        group_changed: true,
        target_scope: Scope::Group(sub_id),
        clear_search: true,
        remember_scope: true,
    })));
}

#[test]
fn conflict_save_failure_sets_save_block_blocks_further_saves_and_clears_on_reload() {
    let (_dir, core, session, _bytes) = setup_local();
    let draft = core
        .begin_draft(
            &session,
            Target::New {
                template: crate::template::Template::Login,
                group: None,
            },
        )
        .unwrap();
    let edited = core
        .update_draft(
            &session,
            &draft.revision,
            1,
            Change::SetValue {
                field: fields::TITLE.into(),
                value: Zeroizing::new("Conflict Test".into()),
                edit_group: None,
            },
        )
        .unwrap();

    // Stale epoch Conflict must not set a save block or emit Failed(Conflict).
    core.request_draft_save(&session, &edited.revision).unwrap();
    let mut stale_reply = Reply::default();
    core.with(|state| {
        let mut pending = state.save.pending.take().unwrap();
        pending.epoch = state.epoch.wrapping_add(1);
        pending.finish(state, &mut stale_reply, Some(Error::Conflict));
    });
    assert!(stale_reply.events.is_empty());
    assert_eq!(core.save_block_kind(), None);

    // Current epoch Conflict sets SaveBlockKind::Conflict, changes visible state,
    // blocks further saves, and clears on reload.
    core.request_draft_save(&session, &edited.revision).unwrap();
    let mut conflict_reply = Reply::default();
    core.with(|state| {
        let pending = state.save.pending.take().unwrap();
        pending.finish(state, &mut conflict_reply, Some(Error::Conflict));
    });
    assert_eq!(
        conflict_reply.events,
        vec![SessionEvent::Save(Event::Failed(Error::Conflict))]
    );
    assert!(conflict_reply.changed());
    assert_eq!(core.save_block_kind(), Some(SaveBlockKind::Conflict));
    assert_eq!(
        core.request_draft_save(&session, &edited.revision).err(),
        Some(Error::Conflict)
    );

    let reload = core.reload_after_save_block(&session).unwrap();
    assert!(
        reload
            .events
            .contains(&SessionEvent::Locked(crate::LockReason::Manual))
    );
    assert_eq!(core.save_block_kind(), None);
}
