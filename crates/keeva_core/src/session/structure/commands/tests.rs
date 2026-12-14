use super::*;
use crate::session::tests::{PASSWORD, unlock_fixture};
use keepass::{DatabaseKey, config::KdfConfig};

fn fixture(db: &Database, writable: bool) -> (Core, String) {
    let mut database = db.clone();
    database.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    let mut encrypted = Vec::new();
    database
        .save(&mut encrypted, DatabaseKey::new().with_password(PASSWORD))
        .unwrap();
    let core = Core::new();
    let dir = crate::recent::tests::temp_dir();
    core.start(dir.clone());
    unlock_fixture(&core, &dir, &encrypted, PASSWORD, 0);
    std::fs::remove_dir_all(dir).unwrap();
    let session = core.workspace_start(1).unwrap().session;
    if !writable {
        core.with(|state| unlocked_mut(state, &session).unwrap().draft_auth = None);
    }
    (core, session)
}

#[test]
fn preview_counts_deep_group_descendants_and_revokes_previous_selection() {
    let mut db = Database::new();
    let group = db.root_mut().add_group().id();
    let mut child = group;
    for _ in 0..4 {
        child = db.group_mut(child).unwrap().add_group().id();
    }
    db.group_mut(child).unwrap().add_entry();
    let group = group.uuid().to_string();
    let root = db.root().id().uuid().to_string();
    let (core, session) = fixture(&db, true);
    let preview = core
        .preview_structure(&session, Intent::Remove(ObjectRef::Group(&group)))
        .unwrap();
    assert_eq!(preview.action, Action::Trash);
    assert_eq!(
        preview.impact,
        Some(Impact {
            groups: 4,
            entries: 1
        })
    );
    assert!(preview.needs_confirmation);
    assert_eq!(
        core.validate_structure_command(&session, preview.reference, Decision::default())
            .err(),
        Some(CommandError::ConfirmationRequired)
    );
    core.preview_structure(
        &session,
        Intent::CreateGroup {
            parent: &root,
            name: "new group",
        },
    )
    .unwrap();
    assert_eq!(
        core.validate_structure_command(
            &session,
            preview.reference,
            Decision {
                confirmed: true,
                ..Default::default()
            }
        )
        .err(),
        Some(CommandError::Expired)
    );
}

#[test]
fn chooser_walks_real_tree_and_rejects_current_parent_recycle_and_cycles() {
    let mut db = Database::new();
    let moving = db.root_mut().add_group().id();
    let child = db.group_mut(moving).unwrap().add_group().id();
    let branch = db.root_mut().add_group().id();
    let mut deep = branch;
    for _ in 0..5 {
        deep = db.group_mut(deep).unwrap().add_group().id();
    }
    let recycle = db.root_mut().add_group().id();
    db.meta.recyclebin_uuid = Some(recycle.uuid());
    let (core, session) = fixture(&db, true);
    let moving_id = moving.uuid().to_string();
    let preview = core
        .preview_structure(&session, Intent::Move(ObjectRef::Group(&moving_id)))
        .unwrap();
    assert!(matches!(preview.destination, Destination::Choose));
    let page = core
        .structure_destinations(&session, preview.reference, None)
        .unwrap();
    assert!(page.current.is_root);
    assert!(!page.current.can_select);
    assert_eq!(page.children.len(), 1);
    assert_eq!(page.children[0].id, branch.uuid().to_string());
    assert!(page.children[0].has_children);
    for group in [moving, child, recycle] {
        let id = group.uuid().to_string();
        assert_eq!(
            core.structure_destinations(&session, preview.reference, Some(&id))
                .err(),
            Some(CommandError::IllegalDestination)
        );
        assert_eq!(
            core.validate_structure_command(
                &session,
                preview.reference,
                Decision {
                    destination: Some(&id),
                    ..Default::default()
                }
            )
            .err(),
            Some(CommandError::IllegalDestination)
        );
    }
    assert_eq!(
        core.validate_structure_command(
            &session,
            preview.reference,
            Decision {
                destination: Some(&page.current.id),
                ..Default::default()
            }
        )
        .err(),
        Some(CommandError::NoChanges)
    );
    let deep_id = deep.uuid().to_string();
    let deep_page = core
        .structure_destinations(&session, preview.reference, Some(&deep_id))
        .unwrap();
    assert!(!deep_page.current.has_children);
    assert!(deep_page.current.can_select);
    let accepted = core
        .validate_structure_command(
            &session,
            preview.reference,
            Decision {
                destination: Some(&deep_id),
                ..Default::default()
            },
        )
        .unwrap();
    assert_eq!(accepted.action, Action::Move);
    assert_eq!(accepted.destination.unwrap().id, deep_id);
    core.with(|state| {
        let db = &state.unlocked.as_ref().unwrap().database;
        assert_eq!(
            db.group(moving).unwrap().parent().unwrap().id(),
            db.root().id()
        );
    });
}

#[test]
fn move_chooser_starts_in_the_original_parent_for_entries_and_groups() {
    let mut db = Database::new();
    let root = db.root().id().uuid().to_string();
    let mut root_group = db.root_mut();
    let mut parent = root_group.add_group();
    let group = parent.add_group().id().uuid().to_string();
    let sibling = parent.add_group().id().uuid().to_string();
    let entry = parent.add_entry().id().uuid().to_string();
    let parent = parent.id().uuid().to_string();
    let (core, session) = fixture(&db, true);
    let entry = format!("{session}/{entry}");

    for target in [ObjectRef::Entry(&entry), ObjectRef::Group(&group)] {
        let preview = core
            .preview_structure(&session, Intent::Move(target))
            .unwrap();
        let page = core
            .structure_destinations(&session, preview.reference, None)
            .unwrap();
        assert_eq!(page.current.id, parent);
        assert_eq!(page.parent.as_deref(), Some(root.as_str()));
        assert!(!page.current.can_select);
        assert!(page.children.iter().any(|choice| choice.id == sibling));
        assert_eq!(
            core.validate_structure_command(
                &session,
                preview.reference,
                Decision {
                    destination: Some(&parent),
                    ..Default::default()
                }
            )
            .err(),
            Some(CommandError::NoChanges)
        );
        let root_page = core
            .structure_destinations(&session, preview.reference, Some(&root))
            .unwrap();
        assert_eq!(root_page.current.id, root);
        assert!(root_page.current.can_select);
    }
}

#[test]
fn restore_selects_the_original_parent_only_while_it_is_valid() {
    let mut db = Database::new();
    let original = db.root_mut().add_group().id();
    let bin = db.root_mut().add_group().id();
    db.meta.recyclebin_uuid = Some(bin.uuid());
    db.meta.recyclebin_enabled = Some(false);
    let restored = db.group_mut(original).unwrap().add_entry().id();
    db.entry_mut(restored).unwrap().move_to(bin).unwrap();
    let orphan = db.group_mut(bin).unwrap().add_entry().id();
    let (core, session) = fixture(&db, true);
    let selected = format!("{session}/{}", restored.uuid());
    let preview = core
        .preview_structure(&session, Intent::Restore(ObjectRef::Entry(&selected)))
        .unwrap();
    let Destination::Fixed(destination) = preview.destination else {
        panic!("valid previous group must be the fixed restore destination");
    };
    assert_eq!(destination.id, original.uuid().to_string());
    assert_eq!(
        core.validate_structure_command(
            &session,
            preview.reference,
            Decision {
                destination: Some(&destination.id),
                ..Default::default()
            }
        )
        .err(),
        Some(CommandError::UnexpectedDestination)
    );
    assert_eq!(
        core.validate_structure_command(&session, preview.reference, Decision::default())
            .unwrap()
            .destination
            .unwrap()
            .id,
        destination.id
    );
    let selected = format!("{session}/{}", orphan.uuid());
    let preview = core
        .preview_structure(&session, Intent::Restore(ObjectRef::Entry(&selected)))
        .unwrap();
    assert!(matches!(preview.destination, Destination::Choose));
    assert_eq!(
        core.validate_structure_command(&session, preview.reference, Decision::default())
            .err(),
        Some(CommandError::ChooseDestination)
    );
    let root = core
        .structure_destinations(&session, preview.reference, None)
        .unwrap();
    assert!(root.current.is_root);
    assert!(root.current.can_select);
}

#[test]
fn confirmation_expires_on_cancel_snapshot_change_or_lock() {
    let mut db = Database::new();
    let group = db.root_mut().add_group().id().uuid().to_string();
    db.meta.recyclebin_enabled = Some(false);
    let (core, session) = fixture(&db, true);
    let removal = || {
        core.preview_structure(&session, Intent::Remove(ObjectRef::Group(&group)))
            .unwrap()
    };
    let confirm = |reference| {
        core.validate_structure_command(
            &session,
            reference,
            Decision {
                confirmed: true,
                ..Default::default()
            },
        )
    };
    let older = removal();
    let current = removal();
    assert_eq!(older.action, Action::DeletePermanently);
    assert_eq!(
        core.cancel_structure_preview(&session, older.reference),
        Err(CommandError::Expired)
    );
    assert!(confirm(current.reference).is_ok());
    assert_eq!(
        core.cancel_structure_preview(&session, current.reference),
        Ok(())
    );
    assert_eq!(
        confirm(current.reference).err(),
        Some(CommandError::Expired)
    );
    let prior_snapshot = removal();
    core.with(|state| {
        let snapshot = state.token();
        state.unlocked.as_mut().unwrap().snapshot = snapshot;
    });
    assert_eq!(
        confirm(prior_snapshot.reference).err(),
        Some(CommandError::Expired)
    );
    let before_lock = removal();
    core.lock();
    assert_eq!(
        confirm(before_lock.reference).err(),
        Some(CommandError::Access(OpenError::StaleSession))
    );
}

#[test]
fn structural_confirmation_rechecks_objects_even_when_the_count_matches() {
    let mut db = Database::new();
    let mut root = db.root_mut();
    let mut target = root.add_group();
    let group = target.id();
    let entry = target.add_entry().id();
    let (core, session) = fixture(&db, true);
    let id = group.uuid().to_string();
    let preview = core
        .preview_structure(&session, Intent::Remove(ObjectRef::Group(&id)))
        .unwrap();
    core.with(|state| {
        let db = &mut state.unlocked.as_mut().unwrap().database;
        db.delete_entry_permanently(entry);
        db.group_mut(group).unwrap().add_entry();
    });
    assert_eq!(
        core.validate_structure_command(
            &session,
            preview.reference,
            Decision {
                confirmed: true,
                ..Default::default()
            }
        )
        .err(),
        Some(CommandError::Expired)
    );
}

#[test]
fn read_only_vault_cannot_hold_a_structural_preview() {
    let db = Database::new();
    let root = db.root().id().uuid().to_string();
    let intent = || Intent::CreateGroup {
        parent: &root,
        name: "synthetic group",
    };
    let (core, session) = fixture(&db, false);
    assert_eq!(
        core.preview_structure(&session, intent()).err(),
        Some(CommandError::WriteRestricted(
            WriteRestriction::SafePublicationUnavailable
        ))
    );
    let (core, session) = fixture(&db, true);
    core.with(|state| state.access.target.as_mut().unwrap().read_only = true);
    assert_eq!(
        core.preview_structure(&session, intent()).err(),
        Some(CommandError::WriteRestricted(
            WriteRestriction::FilePermission
        ))
    );
    core.with(|state| {
        assert!(
            unlocked(state, &session)
                .unwrap()
                .structure_command
                .is_none()
        )
    });
}
