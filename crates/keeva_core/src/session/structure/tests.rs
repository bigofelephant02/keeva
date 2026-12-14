use super::*;
use keepass::{
    DatabaseKey,
    config::KdfConfig,
    db::{Value, fields},
};

const VERSION: [u8; 32] = [7; 32];

fn delete(db: &mut Database, target: Object, confirmed: bool) -> Result<(), Error> {
    let plan = preview_removal(db, VERSION, Some(target))?;
    apply_removal(db, VERSION, plan, confirmed)
}

#[test]
fn deep_group_moves_and_renames_preserve_real_tree_and_reject_cycles() {
    let mut db = Database::new();
    let root = db.root().id();
    let branch = GroupId::new();
    create_group(&mut db, branch, root, "分组").unwrap();
    let mut leaf = branch;
    for _ in 0..7 {
        let id = GroupId::new();
        create_group(&mut db, id, leaf, "下级").unwrap();
        leaf = id;
    }
    let other = db.root_mut().add_group().id();
    let id = db.group_mut(leaf).unwrap().add_entry().id();
    assert_eq!(rename_group(&mut db, branch, "  "), Err(Error::InvalidName));
    assert_eq!(rename_group(&mut db, branch, "开发"), Ok(true));
    assert_eq!(rename_group(&mut db, branch, "开发"), Ok(false));
    assert_eq!(
        move_object(&mut db, Object::Group(branch), leaf),
        Err(Error::IllegalDestination)
    );
    assert_eq!(
        move_object(&mut db, Object::Group(root), other),
        Err(Error::ProtectedGroup)
    );
    assert_eq!(move_object(&mut db, Object::Group(branch), root), Ok(false));
    assert_eq!(move_object(&mut db, Object::Group(branch), other), Ok(true));
    assert!(under(&db, leaf, other));
    assert_eq!(db.entry(id).unwrap().parent().id(), leaf);
    assert_eq!(move_object(&mut db, Object::Entry(id), leaf), Ok(false));
}

#[test]
fn group_trash_counts_every_descendant_and_rejects_same_size_replacement() {
    let mut db = Database::new();
    let root = db.root().id();
    let branch = db.root_mut().add_group().id();
    let mut leaf = branch;
    for _ in 0..6 {
        leaf = db.group_mut(leaf).unwrap().add_group().id();
    }
    let id = db.group_mut(leaf).unwrap().add_entry().id();
    let before = preview_removal(&db, VERSION, Some(Object::Group(branch))).unwrap();
    assert_eq!(
        before.impact,
        Impact {
            entries: 1,
            groups: 6
        }
    );
    assert!(before.needs_confirmation);
    assert_eq!(
        delete(&mut db, Object::Group(branch), false),
        Err(Error::ConfirmationRequired)
    );

    assert!(db.delete_entry_permanently(id));
    let replacement = db.group_mut(leaf).unwrap().add_entry().id();
    assert_eq!(
        apply_removal(&mut db, VERSION, before, true),
        Err(Error::Changed)
    );
    let before = preview_removal(&db, VERSION, Some(Object::Group(branch))).unwrap();
    assert_eq!(
        apply_removal(&mut db, [4; 32], before, true),
        Err(Error::Changed)
    );
    delete(&mut db, Object::Group(branch), true).unwrap();
    let bin = bin(&db).unwrap();
    assert!(under(&db, leaf, bin));
    assert_eq!(restore_location(&db, Object::Group(branch)), Ok(Some(root)));
    assert_eq!(restore_location(&db, Object::Entry(replacement)), Ok(None));
    assert_eq!(rename_group(&mut db, leaf, "回收"), Err(Error::Recycled));
    assert_eq!(
        move_object(&mut db, Object::Group(branch), root),
        Err(Error::Recycled)
    );
    assert_eq!(
        restore(&mut db, Object::Group(branch), Some(leaf)),
        Err(Error::UnexpectedDestination)
    );
    restore(&mut db, Object::Group(branch), None).unwrap();
    assert!(under(&db, leaf, branch));
    assert_eq!(db.entry(replacement).unwrap().parent().id(), leaf);
    assert!(!is_recycled(&db, leaf));
}

#[test]
fn missing_parent_requires_a_choice_even_with_recycle_policy_disabled() {
    let mut db = Database::new();
    let root = db.root().id();
    let group = db.root_mut().add_group().id();
    let id = db.group_mut(group).unwrap().add_entry().id();
    let entry = Object::Entry(id);
    delete(&mut db, entry, false).unwrap();
    let bin = bin(&db).unwrap();
    assert_eq!(restore_location(&db, entry), Ok(Some(group)));

    db.meta.recyclebin_enabled = Some(false);
    assert_eq!(
        delete(&mut db, Object::Group(group), false),
        Err(Error::ConfirmationRequired)
    );
    delete(&mut db, Object::Group(group), true).unwrap();
    assert!(db.deleted_objects.contains_key(&group.uuid()));
    assert_eq!(restore(&mut db, entry, None), Err(Error::ChooseDestination));
    assert_eq!(
        restore(&mut db, entry, Some(bin)),
        Err(Error::IllegalDestination)
    );
    restore(&mut db, entry, Some(root)).unwrap();
    assert_eq!(db.entry(id).unwrap().parent().id(), root);

    assert_eq!(
        delete(&mut db, entry, false),
        Err(Error::ConfirmationRequired)
    );
    delete(&mut db, entry, true).unwrap();
    assert!(db.entry(id).is_none());
    assert!(db.deleted_objects.contains_key(&id.uuid()));
    assert_eq!(db.meta.recyclebin_enabled, Some(false));
    assert!(db.group(bin).is_some());
}

#[test]
fn clearing_bin_round_trips_and_keeps_other_groups_and_binaries() {
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    let survivor = {
        let mut root = db.root_mut();
        let mut entry = root.add_entry();
        entry.add_attachment("keep.txt", Value::unprotected(vec![1, 2, 3]));
        entry.id()
    };
    let trash = {
        let mut root = db.root_mut();
        let mut entry = root.add_entry();
        entry.set_unprotected(fields::TITLE, "Synthetic archived record");
        entry.add_attachment("remove.txt", Value::unprotected(vec![2, 3, 4]));
        entry.id()
    };
    delete(&mut db, Object::Entry(trash), false).unwrap();
    let bin = bin(&db).unwrap();
    assert_eq!(
        preview_removal(&db, VERSION, Some(Object::Group(bin))),
        Err(Error::ProtectedGroup)
    );

    use crate::kdbx::writer::{CertifiedSource, WriteError};
    let password = "synthetic-structure";
    let key = DatabaseKey::new().with_password(password);
    let mut encrypted = Vec::new();
    db.save(&mut encrypted, key).unwrap();
    let version = Sha256::digest(&encrypted).into();
    let credential = Sha256::digest(password.as_bytes()).into();
    let plan = preview_removal(&db, version, None).unwrap();
    assert_eq!(
        plan.impact,
        Impact {
            entries: 1,
            groups: 0
        }
    );
    let source = CertifiedSource::open(&encrypted, &credential, None).unwrap();
    let candidate = source
        .prepare(|database| {
            apply_removal(database, version, plan, true).map_err(|_| WriteError::Edit)
        })
        .unwrap();
    let reopened = crate::kdbx::read(candidate.encrypted_bytes(), password).unwrap();
    assert!(reopened.group(bin).is_some());
    assert!(reopened.entry(trash).is_none());
    assert!(
        reopened
            .entry(survivor)
            .unwrap()
            .attachment_by_name("keep.txt")
            .is_some()
    );
    assert_eq!(reopened.num_attachments(), 1);
    assert!(reopened.deleted_objects.contains_key(&trash.uuid()));
    assert_eq!(preview_removal(&reopened, VERSION, None), Err(Error::Empty));
    let original = crate::kdbx::read(&encrypted, password).unwrap();
    assert!(original.entry(trash).is_some());
}
