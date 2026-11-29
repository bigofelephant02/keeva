mod support;

use keelune_core::{
    Core,
    save::{Effect, Error, Event, Reply},
    structure::{Action, CommandError, Decision, Destination, Intent, ObjectRef},
    workspace::Scope,
};
use keelune_platform::{drive_save, run_save_effect};
use keepass::{
    Database, DatabaseKey,
    config::KdfConfig,
    db::{Value, fields},
};
use support::{Fixture, PASSWORD, entries};

const PATH: &str = "/syn/a.kdbx";

fn open(fixture: &mut Fixture) -> keelune_core::workspace::Start {
    let id = fixture.open(PATH);
    fixture.unlock(&id, PASSWORD);
    fixture.core.workspace_start(3).unwrap()
}

fn submit(fixture: &mut Fixture, reply: Reply) -> Vec<Event> {
    drive_save(&fixture.core, &mut fixture.platform, reply)
}

fn until_publish(fixture: &mut Fixture, mut reply: Reply) -> Effect {
    loop {
        assert!(reply.events.is_empty());
        let mut next = Reply::default();
        for effect in reply.effects {
            if matches!(effect, Effect::Publish { .. }) {
                return effect;
            }
            let mut reply = run_save_effect(&fixture.core, &mut fixture.platform, effect);
            next.effects.append(&mut reply.effects);
            next.events.append(&mut reply.events);
        }
        assert!(!next.effects.is_empty());
        reply = next;
    }
}

#[test]
fn structure_appears_only_after_verified_readback_and_invalidates_prior_confirmations() {
    let mut fixture = Fixture::with_core(Core::with_conditional_publication);
    let start = open(&mut fixture);
    let initial = start.groups.children.len();
    let original = fixture.platform.files[PATH].clone();
    let preview = fixture
        .core
        .preview_structure(
            &start.session,
            Intent::CreateGroup {
                parent: &start.groups.id,
                name: "Synthetic new group",
            },
        )
        .unwrap();
    let reply = fixture
        .core
        .request_structure_save(&start.session, preview.reference, Decision::default())
        .unwrap();
    let publish = until_publish(&mut fixture, reply);
    assert!(fixture.platform.files[PATH] == original);
    let verification = run_save_effect(&fixture.core, &mut fixture.platform, publish);
    assert!(fixture.platform.files[PATH] != original);
    assert_eq!(
        fixture
            .core
            .workspace_start(3)
            .unwrap()
            .groups
            .children
            .len(),
        initial
    );
    let events = submit(&mut fixture, verification);
    let [
        Event::StructureSaved {
            reference,
            action: Action::CreateGroup,
            entry: None,
            group: Some(group),
        },
    ] = events.as_slice()
    else {
        panic!("expected readback of the created group");
    };
    assert_eq!(*reference, preview.reference);
    let view = fixture.core.workspace_start(3).unwrap();
    assert_eq!(view.groups.children.len(), initial + 1);
    assert!(view.groups.children.iter().any(|node| node.id == *group));
    assert_eq!(
        fixture
            .core
            .request_structure_save(&start.session, preview.reference, Decision::default())
            .err(),
        Some(Error::Structure(
            keelune_core::structure::CommandError::Expired
        ))
    );
}

#[test]
fn conflicting_source_keeps_original_tree_and_never_fires_saved() {
    let mut fixture = Fixture::with_core(Core::with_conditional_publication);
    let start = open(&mut fixture);
    let group = &start.groups.children[0];
    let preview = fixture
        .core
        .preview_structure(
            &start.session,
            Intent::RenameGroup {
                group: &group.id,
                name: "Synthetic pending rename",
            },
        )
        .unwrap();
    let reply = fixture
        .core
        .request_structure_save(&start.session, preview.reference, Decision::default())
        .unwrap();
    let publish = until_publish(&mut fixture, reply);
    let original = fixture.platform.files[PATH].clone();
    fixture.platform.identities.get_mut(PATH).unwrap().value = "external replacement".to_owned();
    let verification = run_save_effect(&fixture.core, &mut fixture.platform, publish);
    assert_eq!(
        submit(&mut fixture, verification),
        [Event::Failed(Error::Conflict)]
    );
    assert!(fixture.platform.files[PATH] == original);
    let view = fixture.core.workspace_start(3).unwrap();
    assert_eq!(view.groups.children[0].name, group.name);
    assert_eq!(
        fixture
            .core
            .preview_structure(&start.session, Intent::Move(ObjectRef::Group(&group.id)))
            .unwrap()
            .action,
        Action::Move
    );
}

fn commit(
    fixture: &mut Fixture,
    session: &str,
    intent: Intent<'_>,
    decision: Decision<'_>,
) -> Event {
    let preview = fixture.core.preview_structure(session, intent).unwrap();
    let reply = fixture
        .core
        .request_structure_save(session, preview.reference, decision)
        .unwrap();
    let mut result = submit(fixture, reply);
    assert_eq!(result.len(), 1);
    result.pop().unwrap()
}

#[test]
fn group_and_entry_commands_share_confirmed_publication_and_restore_destinations() {
    let mut fixture = Fixture::with_core(Core::with_conditional_publication);
    let start = open(&mut fixture);
    let session = &start.session;
    let work = start.groups.children[0].id.clone();
    let Event::StructureSaved {
        group: Some(destination),
        action: Action::CreateGroup,
        ..
    } = commit(
        &mut fixture,
        session,
        Intent::CreateGroup {
            parent: &start.groups.id,
            name: "Synthetic destination",
        },
        Decision::default(),
    )
    else {
        panic!("missing new group");
    };
    assert!(matches!(
        commit(&mut fixture, session, Intent::RenameGroup { group: &work, name: "Synthetic renamed work" }, Decision::default()),
        Event::StructureSaved { action: Action::RenameGroup, group: Some(group), .. } if group == work
    ));
    assert!(matches!(
        commit(&mut fixture, session, Intent::Move(ObjectRef::Group(&work)), Decision { destination: Some(&destination), ..Default::default() }),
        Event::StructureSaved { action: Action::Move, group: Some(group), .. } if group == work
    ));
    let view = fixture.core.workspace_start(3).unwrap();
    let parent = view
        .groups
        .children
        .iter()
        .find(|node| node.id == destination)
        .unwrap();
    assert!(parent.children.iter().any(|node| node.id == work));

    let preview = fixture
        .core
        .preview_structure(session, Intent::Remove(ObjectRef::Group(&work)))
        .unwrap();
    assert_eq!(
        fixture
            .core
            .request_structure_save(session, preview.reference, Decision::default())
            .err(),
        Some(Error::Structure(CommandError::ConfirmationRequired))
    );
    let confirmed = || Decision {
        confirmed: true,
        ..Default::default()
    };
    let reply = fixture
        .core
        .request_structure_save(session, preview.reference, confirmed())
        .unwrap();
    assert!(matches!(
        submit(&mut fixture, reply).as_slice(),
        [Event::StructureSaved {
            action: Action::Trash,
            ..
        }]
    ));
    let recycled = entries(&fixture.core, session, &Scope::Group(work.clone())).unwrap();
    assert_eq!(recycled.len(), 1);
    assert!(recycled[0].recycled);
    let entry = recycled[0].id.clone();
    let preview = fixture
        .core
        .preview_structure(session, Intent::Restore(ObjectRef::Group(&work)))
        .unwrap();
    assert!(
        matches!(preview.destination, Destination::Fixed(ref group) if group.id == destination)
    );
    let reply = fixture
        .core
        .request_structure_save(session, preview.reference, Decision::default())
        .unwrap();
    assert!(
        matches!(submit(&mut fixture, reply).as_slice(), [Event::StructureSaved { action: Action::Restore, group: Some(group), .. }] if group == &work)
    );

    assert!(matches!(
        commit(&mut fixture, session, Intent::Move(ObjectRef::Entry(&entry)), Decision { destination: Some(&start.groups.id), ..Default::default() }),
        Event::StructureSaved { action: Action::Move, entry: Some(moved), group: Some(parent), .. } if moved == entry && parent == start.groups.id
    ));
    assert!(matches!(
        commit(
            &mut fixture,
            session,
            Intent::Remove(ObjectRef::Entry(&entry)),
            Decision::default()
        ),
        Event::StructureSaved {
            action: Action::Trash,
            ..
        }
    ));
    assert!(matches!(
        commit(&mut fixture, session, Intent::Restore(ObjectRef::Entry(&entry)), Decision::default()),
        Event::StructureSaved { action: Action::Restore, entry: Some(restored), .. } if restored == entry
    ));
    commit(
        &mut fixture,
        session,
        Intent::Remove(ObjectRef::Entry(&entry)),
        Decision::default(),
    );
    assert!(matches!(
        commit(
            &mut fixture,
            session,
            Intent::Remove(ObjectRef::Entry(&entry)),
            confirmed()
        ),
        Event::StructureSaved {
            action: Action::DeletePermanently,
            entry: None,
            group: None,
            ..
        }
    ));
    commit(
        &mut fixture,
        session,
        Intent::Remove(ObjectRef::Group(&work)),
        Decision::default(),
    );
    assert!(matches!(
        commit(&mut fixture, session, Intent::EmptyRecycle, confirmed()),
        Event::StructureSaved {
            action: Action::EmptyRecycle,
            ..
        }
    ));
    assert!(fixture.core.workspace_entry(session, &entry).is_err());
    assert!(
        entries(&fixture.core, session, &Scope::Recycle)
            .unwrap()
            .is_empty()
    );
    let history = fixture.core.structure_undo_state(session).unwrap();
    assert!(!history.can_undo && !history.can_redo);
    let disk = keelune_core::read(&fixture.platform.files[PATH], PASSWORD).unwrap();
    assert!(
        !disk
            .iter_all_groups()
            .any(|group| group.id().uuid().to_string() == work)
    );
}

#[test]
fn history_commit_deletes_only_the_confirmed_version_and_revokes_its_reference() {
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    let id = {
        let mut root = db.root_mut();
        let mut entry = root.add_entry();
        for content in ["synthetic oldest", "synthetic target", "synthetic newest"] {
            entry.set_protected(fields::PASSWORD, content);
            let history = entry.history.take();
            let copy = (*entry).clone();
            entry.history = history;
            entry.history.get_or_insert_default().append_entry(copy);
        }
        entry.set_protected(fields::PASSWORD, "synthetic current");
        entry.add_attachment("synthetic.bin", Value::protected(vec![1, 2, 3]));
        entry.id()
    };
    let mut bytes = Vec::new();
    db.save(&mut bytes, DatabaseKey::new().with_password(PASSWORD))
        .unwrap();
    let mut fixture = Fixture::with_core(Core::with_conditional_publication);
    fixture.platform.files.insert(PATH.to_owned(), bytes);
    let view = open(&mut fixture);
    let session = &view.session;
    let entry = format!("{session}/{}", id.uuid());
    let versions = fixture.core.workspace_history(session, &entry).unwrap();
    let version = &versions[1].id;
    assert_eq!(
        fixture
            .core
            .request_history_deletion(session, &entry, version, false)
            .err(),
        Some(Error::HistoryConfirmationRequired)
    );
    let reply = fixture
        .core
        .request_history_deletion(session, &entry, version, true)
        .unwrap();
    let publish = until_publish(&mut fixture, reply);
    let readback = run_save_effect(&fixture.core, &mut fixture.platform, publish);
    assert_eq!(
        fixture
            .core
            .workspace_history(session, &entry)
            .unwrap()
            .len(),
        3
    );
    assert_eq!(
        submit(&mut fixture, readback),
        [Event::HistoryDeleted {
            entry: entry.clone(),
            version: version.clone()
        }]
    );
    assert_eq!(
        fixture
            .core
            .workspace_history(session, &entry)
            .unwrap()
            .len(),
        2
    );
    assert_eq!(
        fixture
            .core
            .request_history_deletion(session, &entry, version, true)
            .err(),
        Some(Error::HistoryUnavailable)
    );
    let disk = keelune_core::read(&fixture.platform.files[PATH], PASSWORD).unwrap();
    let entry = disk.entry(id).unwrap();
    assert!(entry.fields[fields::PASSWORD].get() == "synthetic current");
    assert!(entry.fields[fields::PASSWORD].is_protected());
    assert!(entry.historical(0).unwrap().fields[fields::PASSWORD].get() == "synthetic oldest");
    assert!(entry.historical(1).unwrap().fields[fields::PASSWORD].get() == "synthetic newest");
    assert!(
        entry
            .attachment_data_by_name("synthetic.bin")
            .unwrap()
            .get()
            .as_slice()
            == [1, 2, 3]
    );
}

#[test]
fn an_unsupported_host_does_not_offer_a_structure_or_history_write() {
    let mut fixture = Fixture::new();
    let start = open(&mut fixture);
    let original = fixture.platform.files[PATH].clone();
    assert_eq!(
        fixture
            .core
            .request_structure_save(&start.session, 42, Decision::default())
            .err(),
        Some(Error::Unavailable)
    );
    assert_eq!(
        fixture
            .core
            .request_history_deletion(&start.session, "synthetic entry", "synthetic version", true)
            .err(),
        Some(Error::Unavailable)
    );
    assert!(fixture.platform.files[PATH] == original);
}

#[test]
fn failed_undo_keeps_cursor_and_redo_waits_for_authenticated_readback() {
    use keelune_core::structure::Direction;

    let mut fixture = Fixture::with_core(Core::with_conditional_publication);
    let start = open(&mut fixture);
    let session = &start.session;
    let group = &start.groups.children[0];
    assert!(matches!(
        commit(
            &mut fixture,
            session,
            Intent::RenameGroup {
                group: &group.id,
                name: "Synthetic reversible rename"
            },
            Decision::default()
        ),
        Event::StructureSaved {
            action: Action::RenameGroup,
            ..
        }
    ));
    let history = fixture.core.structure_undo_state(session).unwrap();
    assert!(history.can_undo);
    assert!(!history.can_redo);
    let undo = fixture
        .core
        .request_structure_undo(session, history.reference, Direction::Undo)
        .unwrap();
    let publish = until_publish(&mut fixture, undo);
    let original_identity = fixture.platform.identities[PATH].clone();
    fixture.platform.identities.get_mut(PATH).unwrap().value =
        "synthetic external replacement".to_owned();
    let readback = run_save_effect(&fixture.core, &mut fixture.platform, publish);
    assert_eq!(
        submit(&mut fixture, readback),
        [Event::Failed(Error::Conflict)]
    );
    fixture
        .platform
        .identities
        .insert(PATH.to_owned(), original_identity);
    let unchanged = fixture.core.structure_undo_state(session).unwrap();
    assert!(unchanged.can_undo);
    assert!(!unchanged.can_redo);
    assert_eq!(unchanged.reference, history.reference);

    let undo = fixture
        .core
        .request_structure_undo(session, unchanged.reference, Direction::Undo)
        .unwrap();
    let publish = until_publish(&mut fixture, undo);
    let readback = run_save_effect(&fixture.core, &mut fixture.platform, publish);
    let busy = fixture.core.structure_undo_state(session).unwrap();
    assert!(!busy.can_undo && !busy.can_redo);
    assert!(matches!(
        submit(&mut fixture, readback).as_slice(),
        [Event::StructureSaved {
            action: Action::Undo,
            ..
        }]
    ));
    let history = fixture.core.structure_undo_state(session).unwrap();
    assert!(!history.can_undo);
    assert!(history.can_redo);
    assert!(fixture.core.workspace_start(3).unwrap().groups.children[0].name == group.name);
    let redo = fixture
        .core
        .request_structure_undo(session, history.reference, Direction::Redo)
        .unwrap();
    assert!(matches!(
        submit(&mut fixture, redo).as_slice(),
        [Event::StructureSaved {
            action: Action::Redo,
            ..
        }]
    ));
    let history = fixture.core.structure_undo_state(session).unwrap();
    assert!(history.can_undo && !history.can_redo);
}

#[test]
fn undoing_creation_after_rename_restores_the_same_group_on_redo() {
    use keelune_core::structure::Direction;

    let mut fixture = Fixture::with_core(Core::with_conditional_publication);
    let start = open(&mut fixture);
    let session = &start.session;
    let Event::StructureSaved {
        group: Some(group), ..
    } = commit(
        &mut fixture,
        session,
        Intent::CreateGroup {
            parent: &start.groups.id,
            name: "Synthetic created",
        },
        Decision::default(),
    )
    else {
        panic!("missing new group");
    };
    commit(
        &mut fixture,
        session,
        Intent::RenameGroup {
            group: &group,
            name: "Synthetic after rename",
        },
        Decision::default(),
    );
    for _ in 0..2 {
        let history = fixture.core.structure_undo_state(session).unwrap();
        assert!(history.can_undo);
        let reply = fixture
            .core
            .request_structure_undo(session, history.reference, Direction::Undo)
            .unwrap();
        assert!(matches!(
            submit(&mut fixture, reply).as_slice(),
            [Event::StructureSaved {
                action: Action::Undo,
                ..
            }]
        ));
    }
    assert!(
        !fixture
            .core
            .workspace_start(3)
            .unwrap()
            .groups
            .children
            .iter()
            .any(|node| node.id == group)
    );
    let history = fixture.core.structure_undo_state(session).unwrap();
    let reply = fixture
        .core
        .request_structure_undo(session, history.reference, Direction::Redo)
        .unwrap();
    assert!(matches!(
        submit(&mut fixture, reply).as_slice(),
        [Event::StructureSaved { action: Action::Redo, group: Some(recreated), .. }] if recreated == &group
    ));
    let view = fixture.core.workspace_start(3).unwrap();
    let restored = view
        .groups
        .children
        .iter()
        .find(|node| node.id == group)
        .unwrap();
    assert!(restored.name == "Synthetic created");
}

#[test]
fn library_settings_require_the_witnessed_pruning_count_and_share_readback() {
    use keelune_core::save::LibrarySettingsEdit;

    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    db.meta.database_name = Some("Synthetic original name".to_owned());
    let recycle = db.root_mut().add_group().id();
    db.meta.recyclebin_uuid = Some(recycle.uuid());
    db.meta.recyclebin_enabled = Some(true);
    let mut root = db.root_mut();
    let mut entry = root.add_entry();
    for number in 0..2 {
        entry.set_unprotected(fields::TITLE, format!("Synthetic previous {number}"));
        let history = entry.history.take();
        let previous = (*entry).clone();
        entry.history = history;
        entry.history.get_or_insert_default().append_entry(previous);
    }
    let entry_id = entry.id();
    let mut bytes = Vec::new();
    db.save(&mut bytes, DatabaseKey::new().with_password(PASSWORD))
        .unwrap();
    let mut fixture = Fixture::with_core(Core::with_conditional_publication);
    fixture.platform.files.insert(PATH.to_owned(), bytes);
    let start = open(&mut fixture);
    let session = &start.session;
    let old_name = fixture.core.library_settings(session).unwrap().name;
    let preview = fixture
        .core
        .preview_library_settings(
            session,
            LibrarySettingsEdit {
                name: Some("Synthetic revised name".to_owned()),
                history_max_items: Some(0),
                history_max_size: None,
                recycle_enabled: Some(false),
            },
        )
        .unwrap();
    assert_eq!(preview.affected_entries, 1);
    assert_eq!(preview.removed_versions, 2);
    assert_eq!(
        fixture
            .core
            .request_library_settings_save(session, preview.reference, false)
            .err(),
        Some(Error::SettingsConfirmationRequired)
    );
    let reply = fixture
        .core
        .request_library_settings_save(session, preview.reference, true)
        .unwrap();
    let publish = until_publish(&mut fixture, reply);
    let readback = run_save_effect(&fixture.core, &mut fixture.platform, publish);
    assert!(fixture.core.library_settings(session).unwrap().name == old_name);
    assert_eq!(
        submit(&mut fixture, readback),
        [Event::LibrarySettingsSaved {
            reference: preview.reference
        }]
    );
    let saved = fixture.core.library_settings(session).unwrap();
    assert!(saved.name.as_deref() == Some("Synthetic revised name"));
    assert_eq!(saved.history_max_items, Some(0));
    assert!(!saved.recycle_enabled);
    let disk = keelune_core::read(&fixture.platform.files[PATH], PASSWORD).unwrap();
    assert_eq!(disk.meta.recyclebin_uuid, Some(recycle.uuid()));
    assert!(disk.entry(entry_id).unwrap().historical(0).is_none());
    assert_eq!(
        fixture
            .core
            .request_library_settings_save(session, preview.reference, true)
            .err(),
        Some(Error::SettingsExpired)
    );
}

#[test]
fn change_password_reauthenticates_and_pauses_quick_unlock_after_verified_readback() {
    use keelune_core::{
        AccessActionKind, AccessIntent, AccessPhase, Zeroizing,
        save::{CredentialChange, CredentialKeyFileChange},
    };
    const NEW: &str = "synthetic replacement for transaction test";
    let mut fixture = Fixture::with_core(Core::with_conditional_publication);
    let start = open(&mut fixture);
    let id = fixture.core.access_view().target.unwrap().id;
    fixture.run(fixture.core.set_quick_unlock(&id, true, 0));
    assert!(!fixture.platform.keychain.is_empty());
    let edit = |current: &str| CredentialChange {
        current_password: Zeroizing::new(current.to_owned()),
        new_password: Zeroizing::new(NEW.to_owned()),
        confirmation: Zeroizing::new(NEW.to_owned()),
        key_file: CredentialKeyFileChange::Keep,
    };
    let original = fixture.platform.files[PATH].clone();
    let rejected = fixture
        .core
        .request_credentials_save(&start.session, edit("synthetic wrong password"))
        .unwrap();
    assert_eq!(
        submit(&mut fixture, rejected.reply),
        [Event::Failed(Error::CredentialCurrentRejected)]
    );
    assert!(fixture.platform.files[PATH] == original);
    let accepted = fixture
        .core
        .request_credentials_save(&start.session, edit(PASSWORD))
        .unwrap();
    let publish = until_publish(&mut fixture, accepted.reply);
    let readback = run_save_effect(&fixture.core, &mut fixture.platform, publish);
    assert!(readback.events.is_empty());
    assert!(keelune_core::read(&fixture.platform.files[PATH], NEW).is_ok());
    assert!(keelune_core::read(&fixture.platform.files[PATH], PASSWORD).is_err());
    assert_eq!(
        submit(&mut fixture, readback),
        [Event::CredentialsSaved {
            reference: accepted.reference
        }]
    );

    assert!(matches!(
        commit(
            &mut fixture,
            &start.session,
            Intent::CreateGroup {
                parent: &start.groups.id,
                name: "Synthetic after credential change"
            },
            Decision::default()
        ),
        Event::StructureSaved {
            action: Action::CreateGroup,
            ..
        }
    ));
    fixture.run(fixture.core.lock());
    assert!(
        !fixture
            .core
            .access_view()
            .actions
            .iter()
            .any(|action| action.kind == AccessActionKind::QuickUnlock && action.enabled)
    );
    fixture.run(
        fixture
            .core
            .submit_access(AccessIntent::QuickUnlock(id.clone())),
    );
    assert_eq!(fixture.core.access_view().phase, AccessPhase::Locked);
    fixture.unlock(&id, NEW);
    assert_eq!(fixture.core.access_view().phase, AccessPhase::Unlocked);
}

#[test]
fn removing_a_key_file_reauthenticates_compound_source_and_retires_the_old_grant() {
    use keelune_core::{
        AccessIntent, AccessPhase, Zeroizing,
        save::{CredentialChange, CredentialKeyFileChange},
    };
    const KEY_PATH: &str = "/syn/former.key";
    const KEY: [u8; 32] = [11; 32];
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    let mut bytes = Vec::new();
    db.save(
        &mut bytes,
        DatabaseKey::new()
            .with_password(PASSWORD)
            .with_keyfile(&mut KEY.as_slice())
            .unwrap(),
    )
    .unwrap();
    let mut fixture = Fixture::with_core(Core::with_conditional_publication);
    fixture.platform.files.insert(PATH.to_owned(), bytes);
    fixture
        .platform
        .files
        .insert(KEY_PATH.to_owned(), KEY.to_vec());
    let id = fixture.open(PATH);
    fixture.platform.next_pick = Some(KEY_PATH.to_owned());
    fixture.run(
        fixture
            .core
            .submit_access(AccessIntent::ChooseKeyFile(id.clone())),
    );
    fixture.unlock(&id, PASSWORD);
    let session = fixture.core.workspace_start(0).unwrap().session;
    assert!(
        fixture
            .platform
            .references
            .values()
            .any(|path| path == KEY_PATH)
    );
    let change = fixture
        .core
        .request_credentials_save(
            &session,
            CredentialChange {
                current_password: Zeroizing::new(PASSWORD.to_owned()),
                new_password: Zeroizing::new(PASSWORD.to_owned()),
                confirmation: Zeroizing::new(PASSWORD.to_owned()),
                key_file: CredentialKeyFileChange::Remove,
            },
        )
        .unwrap();
    assert_eq!(
        submit(&mut fixture, change.reply),
        [Event::CredentialsSaved {
            reference: change.reference
        }]
    );
    assert!(keelune_core::read(&fixture.platform.files[PATH], PASSWORD).is_ok());
    assert!(
        !fixture
            .platform
            .references
            .values()
            .any(|path| path == KEY_PATH)
    );
    fixture.run(fixture.core.lock());
    fixture.unlock(&id, PASSWORD);
    assert_eq!(fixture.core.access_view().phase, AccessPhase::Unlocked);
}
