//! Recycle metadata and opt-in mutations, entirely inside the KDBX adapter.
use super::*;
use keepass::db::GroupId;
pub(super) fn bin(database: &Database) -> Option<GroupId> {
    database
        .meta
        .recyclebin_uuid
        .map(GroupId::from_uuid)
        .filter(|id| *id != database.root().id() && database.group(*id).is_some())
}
fn under(database: &Database, mut id: GroupId, ancestor: GroupId) -> bool {
    // Match the authenticated document's existing node envelope. Real KDBX
    // trees may be deeper than 64; stop at the root instead of misclassifying
    // deeper recycled descendants (or a recycle container's ancestors).
    for _ in 0..100_000 {
        if id == ancestor {
            return true;
        }
        match database.group(id).and_then(|g| g.parent().map(|p| p.id())) {
            Some(parent) => id = parent,
            None => return false,
        }
    }
    false
}
pub(super) fn is_recycled(database: &Database, id: GroupId) -> bool {
    bin(database).is_some_and(|bin| under(database, id, bin))
}
#[cfg(feature = "local-write")]
fn ensure_bin(database: &mut Database) -> Result<GroupId, CoreError> {
    // A trash request is never consent to override an existing disabled policy,
    // nor consent to permanently delete the selected content.
    if database.meta.recyclebin_enabled == Some(false) {
        return Err(CoreError::InvalidArgument);
    }
    if database.meta.recyclebin_uuid == Some(database.root().id().uuid()) {
        return Err(CoreError::UnsupportedFormat);
    }
    let id = if let Some(id) = bin(database) {
        id
    } else {
        if database.iter_all_entries().count() + database.iter_all_groups().count() >= 100_000 {
            return Err(CoreError::ResourceLimit);
        }
        let root = database.root().id();
        let mut parent = database.group_mut(root).ok_or(CoreError::Internal)?;
        let mut group = parent.add_group();
        group.name = "回收站".into();
        group.id()
    };
    if database.meta.recyclebin_uuid != Some(id.uuid())
        || database.meta.recyclebin_enabled != Some(true)
    {
        database.meta.recyclebin_uuid = Some(id.uuid());
        database.meta.recyclebin_enabled = Some(true);
        database.meta.recyclebin_changed = Some(keepass::db::Times::now());
    }
    Ok(id)
}
#[cfg(feature = "local-write")]
pub(super) fn apply(
    database: &mut Database,
    mutation: vault_domain::VaultMutation<'_>,
) -> Result<(), CoreError> {
    use vault_domain::VaultMutation as M;
    match mutation {
        M::TrashEntry { id } | M::RestoreEntry { id } | M::DeleteEntry { id } => {
            let id = EntryId::from_uuid(id.parse().map_err(|_| CoreError::InvalidArgument)?);
            let selected = database.entry(id).ok_or(CoreError::NotFound)?;
            let recycled = is_recycled(database, selected.parent().id());
            let target = match mutation {
                M::TrashEntry { .. } => {
                    if recycled {
                        return Err(CoreError::InvalidArgument);
                    }
                    ensure_bin(database)?
                }
                M::RestoreEntry { .. } => {
                    if !recycled {
                        return Err(CoreError::InvalidArgument);
                    }
                    selected
                        .previous_parent()
                        .map(|g| g.id())
                        .filter(|g| !is_recycled(database, *g))
                        .unwrap_or(database.root().id())
                }
                M::DeleteEntry { .. } => {
                    if (!recycled && database.meta.recyclebin_enabled != Some(false))
                        || !database.delete_entry_permanently(id)
                    {
                        return Err(CoreError::InvalidArgument);
                    }
                    return Ok(());
                }
                _ => return Err(CoreError::Internal),
            };
            let mut entry = database.entry_mut(id).ok_or(CoreError::NotFound)?;
            entry
                .move_to(target)
                .map_err(|_| CoreError::InvalidArgument)?;
            entry.times.location_changed = Some(keepass::db::Times::now());
        }
        M::TrashGroup { id } | M::RestoreGroup { id } | M::DeleteGroup { id } => {
            let id = GroupId::from_uuid(id.parse().map_err(|_| CoreError::InvalidArgument)?);
            let selected = database.group(id).ok_or(CoreError::NotFound)?;
            if id == database.root().id() || bin(database) == Some(id) {
                return Err(CoreError::InvalidArgument);
            }
            let recycled = is_recycled(database, id);
            let target = match mutation {
                M::TrashGroup { .. } => {
                    if recycled || bin(database).is_some_and(|b| under(database, b, id)) {
                        return Err(CoreError::InvalidArgument);
                    }
                    ensure_bin(database)?
                }
                M::RestoreGroup { .. } => {
                    if !recycled {
                        return Err(CoreError::InvalidArgument);
                    }
                    selected
                        .previous_parent()
                        .map(|g| g.id())
                        .filter(|g| !is_recycled(database, *g) && !under(database, *g, id))
                        .unwrap_or(database.root().id())
                }
                M::DeleteGroup { .. } => {
                    if bin(database).is_some_and(|b| under(database, b, id)) {
                        return Err(CoreError::InvalidArgument);
                    }
                    if (!recycled && database.meta.recyclebin_enabled != Some(false))
                        || !database.delete_group_permanently(id)
                    {
                        return Err(CoreError::InvalidArgument);
                    }
                    return Ok(());
                }
                _ => return Err(CoreError::Internal),
            };
            database
                .group_mut(id)
                .ok_or(CoreError::NotFound)?
                .track_changes()
                .move_to(target)
                .map_err(|_| CoreError::InvalidArgument)?;
        }
        M::EmptyRecycleBin => {
            let id = bin(database).ok_or(CoreError::NotFound)?;
            let group = database.group(id).ok_or(CoreError::NotFound)?;
            if group.entry_ids().next().is_none() && group.group_ids().next().is_none() {
                return Err(CoreError::InvalidArgument);
            }
            if !database.delete_group_contents_permanently(id) {
                return Err(CoreError::InvalidArgument);
            }
        }
        _ => return Err(CoreError::InvalidArgument),
    }
    Ok(())
}

#[cfg(all(test, feature = "local-write"))]
mod tests {
    use super::*;
    use vault_domain::VaultMutation as M;
    fn open(bytes: &[u8]) -> KdbxDocument {
        let credentials = UnlockCredentials {
            password: Some("synthetic recycle only"),
            keyfile: None,
        };
        let key = session_codec::SessionKey::new(&credentials).unwrap();
        let mut document = decode_document(bytes, credentials).unwrap();
        document.session_key = Some(key);
        document
    }
    fn fixture() -> (KdbxDocument, String, String, String) {
        let mut database = Database::new();
        database.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        let root = database.root().id();
        let parent = {
            let mut root = database.group_mut(root).unwrap();
            let mut group = root.add_group();
            group.name = "synthetic parent".into();
            group.id()
        };
        let child = {
            let mut parent = database.group_mut(parent).unwrap();
            let mut group = parent.add_group();
            group.name = "synthetic child".into();
            group.id()
        };
        let entry = {
            let mut parent = database.group_mut(parent).unwrap();
            let mut entry = parent.add_entry();
            entry.set_unprotected("Title", "synthetic active");
            entry.set_protected("Password", "synthetic protected only");
            entry.add_attachment("synthetic.bin", Value::Unprotected(vec![7, 0, 255]));
            entry
                .track_changes()
                .set_unprotected("Notes", "synthetic changed");
            entry.id()
        };
        let mut bytes = Vec::new();
        database
            .save(
                &mut bytes,
                DatabaseKey::new().with_password("synthetic recycle only"),
            )
            .unwrap();
        (
            open(&bytes),
            parent.uuid().to_string(),
            child.uuid().to_string(),
            entry.uuid().to_string(),
        )
    }
    fn changed(document: &KdbxDocument, command: M<'_>) -> KdbxDocument {
        open(&structure::stage(document, command).unwrap().encrypted)
    }
    fn reopened_database(database: &Database) -> KdbxDocument {
        let mut bytes = Vec::new();
        database
            .save(
                &mut bytes,
                DatabaseKey::new().with_password("synthetic recycle only"),
            )
            .unwrap();
        open(&bytes)
    }
    fn chain(database: &mut Database, mut parent: GroupId, count: usize) -> (GroupId, GroupId) {
        let mut first = None;
        for _ in 0..count {
            let mut owner = database.group_mut(parent).unwrap();
            let mut child = owner.add_group();
            child.name = "Synthetic deep recycle policy".into();
            parent = child.id();
            first.get_or_insert(parent);
        }
        (first.unwrap(), parent)
    }
    #[test]
    fn deeply_nested_recycled_content_remains_recycled_and_restorable() {
        let (original, _, _, entry) = fixture();
        let mut document = changed(&original, M::TrashEntry { id: &entry });
        let recycle = bin(&document.database).unwrap();
        let (_, deep) = chain(&mut document.database, recycle, 84);
        document
            .database
            .entry_mut(EntryId::from_uuid(entry.parse().unwrap()))
            .unwrap()
            .move_to(deep)
            .unwrap();
        let document = reopened_database(&document.database);
        assert!(document.entry_location(&entry).unwrap().unwrap().recycled);
        assert_eq!(document.search("", 0, 100).unwrap().0, 0);
        assert!(structure::stage(&document, M::TrashEntry { id: &entry }).is_err());
        let restored = changed(&document, M::RestoreEntry { id: &entry });
        assert!(!restored.entry_location(&entry).unwrap().unwrap().recycled);
        assert_eq!(
            restored
                .selected_entry(&entry)
                .unwrap()
                .attachments_named()
                .count(),
            1
        );
    }
    #[test]
    fn disabled_policy_protects_deep_recycle_ancestors_and_active_deep_restore_path() {
        let (mut document, _, _, entry) = fixture();
        let root = document.database.root().id();
        let (first, deep) = chain(&mut document.database, root, 84);
        document
            .database
            .entry_mut(EntryId::from_uuid(entry.parse().unwrap()))
            .unwrap()
            .move_to(deep)
            .unwrap();
        let document = reopened_database(&document.database);
        assert!(!document.entry_location(&entry).unwrap().unwrap().recycled);
        let mut trashed = changed(&document, M::TrashEntry { id: &entry });
        assert!(trashed.entry_location(&entry).unwrap().unwrap().recycled);
        let restored = changed(&trashed, M::RestoreEntry { id: &entry });
        assert_eq!(
            restored.entry_location(&entry).unwrap().unwrap().group,
            deep.uuid().to_string()
        );
        assert!(!restored.entry_location(&entry).unwrap().unwrap().recycled);
        // Place the existing recycle container below the same >80-level path.
        let recycle = bin(&trashed.database).unwrap();
        trashed
            .database
            .group_mut(recycle)
            .unwrap()
            .track_changes()
            .move_to(deep)
            .unwrap();
        trashed.database.meta.recyclebin_enabled = Some(false);
        let trashed = reopened_database(&trashed.database);
        assert!(trashed.entry_location(&entry).unwrap().unwrap().recycled);
        assert!(matches!(
            structure::stage(
                &trashed,
                M::DeleteGroup {
                    id: &first.uuid().to_string()
                }
            ),
            Err(CoreError::InvalidArgument)
        ));
        assert_eq!(bin(&trashed.database), Some(recycle));
        assert!(trashed.database.deleted_objects.is_empty());
    }
    #[test]
    fn trash_restore_retains_secret_history_attachment_and_hides_from_active_search() {
        let (original, parent, _, id) = fixture();
        let before = original.selected_entry(&id).unwrap();
        let history = before.history.as_ref().unwrap().get_entries().len();
        let trashed = changed(&original, M::TrashEntry { id: &id });
        assert!(!original.entry_location(&id).unwrap().unwrap().recycled);
        assert!(trashed.entry_location(&id).unwrap().unwrap().recycled);
        assert_eq!(trashed.search("", 0, 100).unwrap().0, 0);
        assert_eq!(trashed.page(0, 100).unwrap().0, 1); // Full reader remains explicit.
        let bin = bin(&trashed.database).unwrap();
        assert_eq!(
            trashed
                .page_in_group(&bin.uuid().to_string(), 0, 100)
                .unwrap()
                .0,
            1
        );
        let restored = changed(&trashed, M::RestoreEntry { id: &id });
        assert!(!restored.entry_location(&id).unwrap().unwrap().recycled);
        assert!(restored.entry_location(&id).unwrap().unwrap().group == parent);
        let entry = restored.selected_entry(&id).unwrap();
        assert!(entry.fields == before.fields);
        assert_eq!(entry.history.as_ref().unwrap().get_entries().len(), history);
        assert_eq!(
            restored.database.num_attachments(),
            original.database.num_attachments()
        );
        assert_eq!(restored.search("active", 0, 100).unwrap().0, 1);
    }
    #[test]
    fn group_trash_marks_descendants_restore_preserves_tree_and_rejects_root_container() {
        let (original, parent, child, id) = fixture();
        let trashed = changed(&original, M::TrashGroup { id: &parent });
        let projected = trashed.groups(0, 100).unwrap().1;
        assert!(
            projected
                .iter()
                .filter(|g| g.id == parent || g.id == child)
                .all(|g| g.recycled)
        );
        assert!(trashed.entry_location(&id).unwrap().unwrap().recycled);
        let root = original.database.root().id().uuid().to_string();
        let recycle = bin(&trashed.database).unwrap().uuid().to_string();
        for command in [
            M::TrashGroup { id: &root },
            M::DeleteGroup { id: &root },
            M::TrashGroup { id: &recycle },
            M::DeleteGroup { id: &recycle },
            M::RestoreGroup { id: &recycle },
        ] {
            assert!(structure::stage(&trashed, command).is_err());
        }
        let restored = changed(&trashed, M::RestoreGroup { id: &parent });
        assert!(!restored.entry_location(&id).unwrap().unwrap().recycled);
        assert_eq!(restored.database.iter_all_groups().count(), 4);
    }
    #[test]
    fn deleting_original_parent_clears_previous_refs_and_restoration_falls_back_to_root() {
        let (original, parent, _, id) = fixture();
        let trashed_entry = changed(&original, M::TrashEntry { id: &id });
        let trashed_group = changed(&trashed_entry, M::TrashGroup { id: &parent });
        let deleted = changed(&trashed_group, M::DeleteGroup { id: &parent });
        assert!(
            deleted
                .selected_entry(&id)
                .unwrap()
                .previous_parent()
                .is_none()
        );
        assert_eq!(deleted.database.deleted_objects.len(), 2);
        let restored = changed(&deleted, M::RestoreEntry { id: &id });
        assert!(
            restored.entry_location(&id).unwrap().unwrap().group
                == original.database.root().id().uuid().to_string()
        );
        assert_eq!(
            restored.database.num_attachments(),
            original.database.num_attachments()
        );
    }
    #[test]
    fn permanent_entry_deletion_removes_history_binary_owner_and_records_tombstone() {
        let (original, _, _, id) = fixture();
        assert!(structure::stage(&original, M::DeleteEntry { id: &id }).is_err());
        assert!(structure::stage(&original, M::RestoreEntry { id: &id }).is_err());
        let trashed = changed(&original, M::TrashEntry { id: &id });
        let deleted = changed(&trashed, M::DeleteEntry { id: &id });
        assert!(deleted.selected_entry(&id).is_err());
        assert_eq!(deleted.database.num_attachments(), 0);
        assert_eq!(deleted.database.deleted_objects.len(), 1);
        assert!(bin(&deleted.database).is_some());
        assert!(trashed.selected_entry(&id).is_ok());
    }
    #[test]
    fn disabled_policy_rejects_group_trash_without_mutating_content() {
        let (mut original, parent, child, entry) = fixture();
        original.database.meta.recyclebin_enabled = Some(false);
        let groups = original.database.iter_all_groups().count();
        for id in [&parent, &child] {
            assert!(matches!(
                structure::stage(&original, M::TrashGroup { id }),
                Err(CoreError::InvalidArgument)
            ));
        }
        assert_eq!(original.database.iter_all_groups().count(), groups);
        assert_eq!(
            original.entry_location(&entry).unwrap().unwrap().group,
            parent
        );
        assert_eq!(original.database.meta.recyclebin_enabled, Some(false));
        assert_eq!(bin(&original.database), None);
        assert_eq!(original.database.num_attachments(), 1);
        assert!(original.database.deleted_objects.is_empty());
    }
    #[test]
    fn explicit_permanent_delete_can_remove_active_content_only_when_recycle_disabled() {
        let (mut original, parent, _, id) = fixture();
        assert!(structure::stage(&original, M::DeleteEntry { id: &id }).is_err());
        assert!(structure::stage(&original, M::DeleteGroup { id: &parent }).is_err());
        original.database.meta.recyclebin_enabled = Some(false);
        let deleted = changed(&original, M::DeleteEntry { id: &id });
        assert!(deleted.selected_entry(&id).is_err());
        assert_eq!(deleted.database.deleted_objects.len(), 1);
        assert_eq!(deleted.database.num_attachments(), 0);
        assert_eq!(deleted.database.meta.recyclebin_enabled, Some(false));
        let deleted = changed(&original, M::DeleteGroup { id: &parent });
        assert!(deleted.selected_entry(&id).is_err());
        assert_eq!(deleted.database.iter_all_groups().count(), 1);
        assert_eq!(deleted.database.deleted_objects.len(), 3);
        assert_eq!(deleted.database.num_attachments(), 0);
        assert!(original.selected_entry(&id).is_ok());
    }
    #[test]
    fn disabled_policy_does_not_allow_deleting_an_ancestor_of_the_recycle_container() {
        let (original, parent, _, entry) = fixture();
        let mut document = changed(&original, M::TrashEntry { id: &entry });
        let recycle = bin(&document.database).unwrap();
        let parent_id = GroupId::from_uuid(parent.parse().unwrap());
        document
            .database
            .group_mut(recycle)
            .unwrap()
            .track_changes()
            .move_to(parent_id)
            .unwrap();
        document.database.meta.recyclebin_enabled = Some(false);
        assert!(matches!(
            structure::stage(&document, M::DeleteGroup { id: &parent }),
            Err(CoreError::InvalidArgument)
        ));
        assert_eq!(bin(&document.database), Some(recycle));
        assert!(document.selected_entry(&entry).is_ok());
        assert!(document.database.deleted_objects.is_empty());
    }
    #[test]
    fn empty_bin_deletes_subtree_only_and_rejects_new_content_in_recycle() {
        let (original, parent, _, id) = fixture();
        let trashed = changed(&original, M::TrashGroup { id: &parent });
        let recycle = bin(&trashed.database).unwrap().uuid().to_string();
        assert!(
            structure::stage(
                &trashed,
                M::CreateGroup {
                    parent: Some(&recycle),
                    name: "synthetic"
                }
            )
            .is_err()
        );
        let empty = changed(&trashed, M::EmptyRecycleBin);
        assert!(empty.selected_entry(&id).is_err());
        assert_eq!(empty.database.iter_all_groups().count(), 2);
        assert_eq!(empty.database.deleted_objects.len(), 3);
        assert_eq!(empty.database.num_attachments(), 0);
        assert!(bin(&empty.database).is_some());
        assert!(structure::stage(&empty, M::EmptyRecycleBin).is_err());
    }
    #[test]
    fn restore_to_trashed_parent_falls_back_and_disabled_bin_is_not_reenabled() {
        let (original, parent, _, id) = fixture();
        let mut trashed = changed(&original, M::TrashEntry { id: &id });
        let recycle = bin(&trashed.database);
        let trashed_parent = changed(&trashed, M::TrashGroup { id: &parent });
        let restored = changed(&trashed_parent, M::RestoreEntry { id: &id });
        assert!(!restored.entry_location(&id).unwrap().unwrap().recycled);
        assert!(
            restored.entry_location(&id).unwrap().unwrap().group
                == original.database.root().id().uuid().to_string()
        );
        trashed.database.meta.recyclebin_enabled = Some(false);
        let restored = changed(&trashed, M::RestoreEntry { id: &id });
        assert!(matches!(
            structure::stage(&restored, M::TrashEntry { id: &id }),
            Err(CoreError::InvalidArgument)
        ));
        assert_eq!(bin(&restored.database), recycle);
        assert_eq!(restored.database.meta.recyclebin_enabled, Some(false));
    }
}
