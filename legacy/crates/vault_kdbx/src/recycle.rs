//! Recycle metadata and opt-in mutations, entirely inside the KDBX adapter.
use super::*;
use keepass::db::{EntryRef, GroupId, GroupRef};
use vault_domain::RecycleOrigin;
pub(super) fn bin(database: &Database) -> Option<GroupId> {
    database
        .meta
        .recyclebin_uuid
        .map(GroupId::from_uuid)
        .filter(|id| *id != database.root().id() && database.group(*id).is_some())
}
pub(super) fn under(database: &Database, mut id: GroupId, ancestor: GroupId) -> bool {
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

pub(super) fn require_not_recycled(database: &Database, id: GroupId) -> Result<(), CoreError> {
    if is_recycled(database, id) {
        return Err(CoreError::InvalidArgument);
    }
    Ok(())
}

/// Only the explicit trash and restore commands may cross this boundary.
#[cfg(feature = "local-write")]
pub(super) fn check_move(
    database: &Database,
    source_group: GroupId,
    destination: GroupId,
) -> Result<(), CoreError> {
    vault_domain::validate_move_recycle_boundary(
        is_recycled(database, source_group),
        is_recycled(database, destination),
    )
}

fn nonempty_bin(database: &Database) -> Result<GroupId, CoreError> {
    let id = bin(database).ok_or(CoreError::NotFound)?;
    let group = database.group(id).ok_or(CoreError::NotFound)?;
    if group.entry_ids().next().is_none() && group.group_ids().next().is_none() {
        return Err(CoreError::InvalidArgument);
    }
    Ok(id)
}

pub(super) fn clearable_entry_count(database: &Database) -> Result<u64, CoreError> {
    let recycle = nonempty_bin(database)?;
    let mut groups = vec![recycle];
    let mut entries = 0u64;
    let mut visited = 0;
    while let Some(id) = groups.pop() {
        visited += 1;
        if visited > 100_000 {
            return Err(CoreError::ResourceLimit);
        }
        let group = database.group(id).ok_or(CoreError::Internal)?;
        entries = entries
            .checked_add(group.entry_ids().count() as u64)
            .ok_or(CoreError::ResourceLimit)?;
        groups.extend(group.group_ids());
    }
    Ok(entries)
}

// Only a direct child of the bin was moved there individually. For content
// inside a recycled group, its current parent is still its original group.
pub(super) fn entry_original_parent(entry: &EntryRef<'_>, bin: GroupId) -> Option<GroupId> {
    let parent = entry.parent().id();
    if parent == bin {
        entry.previous_parent().map(|group| group.id())
    } else {
        Some(parent)
    }
}

pub(super) fn group_original_parent(group: &GroupRef<'_>, bin: GroupId) -> Option<GroupId> {
    let parent = group.parent()?.id();
    if parent == bin {
        group.previous_parent().map(|group| group.id())
    } else {
        Some(parent)
    }
}

pub(super) fn origin(
    database: &Database,
    original: Option<GroupId>,
    bin: GroupId,
) -> Result<RecycleOrigin, CoreError> {
    let available = original.is_some_and(|id| !under(database, id, bin));
    let path = original
        .map(|id| group_path(database, id, Some(bin)))
        .transpose()?;
    Ok(RecycleOrigin { path, available })
}

pub(super) fn group_path(
    database: &Database,
    mut id: GroupId,
    bin: Option<GroupId>,
) -> Result<String, CoreError> {
    let mut names = Vec::new();
    let mut bytes = 0;
    while Some(id) != bin {
        let group = database.group(id).ok_or(CoreError::NotFound)?;
        bytes += group.name.len() + 1;
        if bytes > 64 * 1024 || names.len() >= 100_000 {
            return Err(CoreError::ResourceLimit);
        }
        names.push(group.name.clone());
        let Some(parent) = group.parent() else { break };
        id = parent.id();
    }
    names.reverse();
    Ok(names.join("/"))
}

fn restore_target(
    database: &Database,
    bin: GroupId,
    original: Option<GroupId>,
    destination: Option<&str>,
) -> Result<GroupId, CoreError> {
    let available = original.filter(|id| !under(database, *id, bin));
    use vault_domain::{RecycleRestoreRoute, recycle_restore_route};
    let route = recycle_restore_route(available.is_some(), destination.is_some())
        .map_err(|_| CoreError::InvalidArgument)?;
    match route {
        RecycleRestoreRoute::Original => available.ok_or(CoreError::InvalidArgument),
        RecycleRestoreRoute::Explicit => {
            let destination = destination.ok_or(CoreError::InvalidArgument)?;
            let id = GroupId::from_uuid(
                destination
                    .parse()
                    .map_err(|_| CoreError::InvalidArgument)?,
            );
            if database.group(id).is_none() || under(database, id, bin) {
                return Err(CoreError::InvalidArgument);
            }
            Ok(id)
        }
        RecycleRestoreRoute::ChooseDestination => Err(CoreError::InvalidArgument),
    }
}

pub(super) fn restore_destination(
    database: &Database,
    target: vault_domain::RecycleRestore<'_>,
) -> Result<GroupId, CoreError> {
    let uuid = target.id.parse().map_err(|_| CoreError::InvalidArgument)?;
    let (bin, original) = if target.group {
        let id = GroupId::from_uuid(uuid);
        let group = database.group(id).ok_or(CoreError::NotFound)?;
        let bin = bin(database)
            .filter(|bin| id != *bin && under(database, id, *bin))
            .ok_or(CoreError::InvalidArgument)?;
        (bin, group_original_parent(&group, bin))
    } else {
        let id = keepass::db::EntryId::from_uuid(uuid);
        let entry = database.entry(id).ok_or(CoreError::NotFound)?;
        let bin = bin(database)
            .filter(|bin| under(database, entry.parent().id(), *bin))
            .ok_or(CoreError::InvalidArgument)?;
        (bin, entry_original_parent(&entry, bin))
    };
    restore_target(database, bin, original, target.destination)
}
pub(super) fn validate_removal(
    database: &Database,
    target: vault_domain::RecycleRemoval<'_>,
) -> Result<(), CoreError> {
    let uuid = target.id.parse().map_err(|_| CoreError::InvalidArgument)?;
    let group = if target.group {
        let id = GroupId::from_uuid(uuid);
        database.group(id).ok_or(CoreError::NotFound)?;
        if id == database.root().id() || bin(database).is_some_and(|bin| under(database, bin, id)) {
            return Err(CoreError::InvalidArgument);
        }
        id
    } else {
        database
            .entry(keepass::db::EntryId::from_uuid(uuid))
            .ok_or(CoreError::NotFound)?
            .parent()
            .id()
    };
    let recycled = is_recycled(database, group);
    if target.permanent {
        if !recycled && database.meta.recyclebin_enabled != Some(false) {
            return Err(CoreError::InvalidArgument);
        }
    } else {
        if recycled || database.meta.recyclebin_enabled == Some(false) {
            return Err(CoreError::InvalidArgument);
        }
        if database.meta.recyclebin_uuid == Some(database.root().id().uuid()) {
            return Err(CoreError::UnsupportedFormat);
        }
    }
    Ok(())
}

#[cfg(feature = "local-write")]
fn ensure_bin(database: &mut Database) -> Result<GroupId, CoreError> {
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
    if let Some(target) = mutation.recycle_removal() {
        validate_removal(database, target)?;
    }
    match mutation {
        M::TrashEntry { id } | M::RestoreEntry { id, .. } | M::DeleteEntry { id } => {
            let id = EntryId::from_uuid(id.parse().map_err(|_| CoreError::InvalidArgument)?);
            let target = match mutation {
                M::TrashEntry { .. } => ensure_bin(database)?,
                M::RestoreEntry { id, destination } => restore_destination(
                    database,
                    vault_domain::RecycleRestore {
                        id,
                        group: false,
                        destination,
                    },
                )?,
                M::DeleteEntry { .. } => {
                    if !database.delete_entry_permanently(id) {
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
        M::TrashGroup { id } | M::RestoreGroup { id, .. } | M::DeleteGroup { id } => {
            let id = GroupId::from_uuid(id.parse().map_err(|_| CoreError::InvalidArgument)?);
            let target = match mutation {
                M::TrashGroup { .. } => ensure_bin(database)?,
                M::RestoreGroup { id, destination } => restore_destination(
                    database,
                    vault_domain::RecycleRestore {
                        id,
                        group: true,
                        destination,
                    },
                )?,
                M::DeleteGroup { .. } => {
                    if !database.delete_group_permanently(id) {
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
            let id = nonempty_bin(database)?;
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
        let (original, original_parent, _, entry) = fixture();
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
        assert_eq!(document.search("", None, 0, 100).unwrap().0, 0);
        assert!(structure::stage(&document, M::TrashEntry { id: &entry }).is_err());
        assert!(matches!(
            structure::stage(
                &document,
                M::RestoreEntry {
                    id: &entry,
                    destination: None
                }
            ),
            Err(CoreError::InvalidArgument)
        ));
        let restored = changed(
            &document,
            M::RestoreEntry {
                id: &entry,
                destination: Some(&original_parent),
            },
        );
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
        let restored = changed(
            &trashed,
            M::RestoreEntry {
                id: &entry,
                destination: None,
            },
        );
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
        assert_eq!(trashed.search("", None, 0, 100).unwrap().0, 0);
        assert_eq!(trashed.page(0, 100).unwrap().0, 1); // Full reader remains explicit.
        let bin = bin(&trashed.database).unwrap();
        assert_eq!(
            trashed
                .page_in_group(&bin.uuid().to_string(), 0, 100)
                .unwrap()
                .0,
            1
        );
        let restored = changed(
            &trashed,
            M::RestoreEntry {
                id: &id,
                destination: None,
            },
        );
        assert!(!restored.entry_location(&id).unwrap().unwrap().recycled);
        assert!(restored.entry_location(&id).unwrap().unwrap().group == parent);
        let entry = restored.selected_entry(&id).unwrap();
        assert!(entry.fields == before.fields);
        assert_eq!(entry.history.as_ref().unwrap().get_entries().len(), history);
        assert_eq!(
            restored.database.num_attachments(),
            original.database.num_attachments()
        );
        assert_eq!(restored.search("active", None, 0, 100).unwrap().0, 1);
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
            M::RestoreGroup {
                id: &recycle,
                destination: None,
            },
        ] {
            assert!(structure::stage(&trashed, command).is_err());
        }
        let restored = changed(
            &trashed,
            M::RestoreGroup {
                id: &parent,
                destination: None,
            },
        );
        assert!(!restored.entry_location(&id).unwrap().unwrap().recycled);
        assert_eq!(restored.database.iter_all_groups().count(), 4);
    }
    #[test]
    fn deleting_original_parent_requires_an_explicit_restore_destination() {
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
        let location = deleted.entry_location(&id).unwrap().unwrap();
        let origin = location.recycle_origin.unwrap();
        assert!(!origin.available && origin.path.is_none());
        assert!(
            structure::stage(
                &deleted,
                M::RestoreEntry {
                    id: &id,
                    destination: None
                }
            )
            .is_err()
        );
        let root = original.database.root().id().uuid().to_string();
        let restored = changed(
            &deleted,
            M::RestoreEntry {
                id: &id,
                destination: Some(&root),
            },
        );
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
        assert!(
            structure::stage(
                &original,
                M::RestoreEntry {
                    id: &id,
                    destination: None
                }
            )
            .is_err()
        );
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
        assert_eq!(clearable_entry_count(&trashed.database).unwrap(), 1);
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
        assert_eq!(
            clearable_entry_count(&empty.database),
            Err(CoreError::InvalidArgument)
        );
        assert!(empty.selected_entry(&id).is_err());
        assert_eq!(empty.database.iter_all_groups().count(), 2);
        assert_eq!(empty.database.deleted_objects.len(), 3);
        assert_eq!(empty.database.num_attachments(), 0);
        assert!(bin(&empty.database).is_some());
        assert!(structure::stage(&empty, M::EmptyRecycleBin).is_err());
    }
    #[test]
    fn a_trashed_origin_is_visible_but_cannot_receive_restored_content() {
        let (original, parent, child, id) = fixture();
        let mut trashed = changed(&original, M::TrashEntry { id: &id });
        let recycle = bin(&trashed.database);
        let trashed_parent = changed(&trashed, M::TrashGroup { id: &parent });
        let origin = trashed_parent
            .entry_location(&id)
            .unwrap()
            .unwrap()
            .recycle_origin
            .unwrap();
        assert!(!origin.available);
        assert_eq!(origin.path.as_deref(), Some("synthetic parent"));
        for destination in [None, Some(parent.as_str()), Some(child.as_str())] {
            assert!(
                structure::stage(
                    &trashed_parent,
                    M::RestoreEntry {
                        id: &id,
                        destination
                    }
                )
                .is_err()
            );
        }
        let root = original.database.root().id().uuid().to_string();
        let restored = changed(
            &trashed_parent,
            M::RestoreEntry {
                id: &id,
                destination: Some(&root),
            },
        );
        assert!(!restored.entry_location(&id).unwrap().unwrap().recycled);
        assert!(
            restored.entry_location(&id).unwrap().unwrap().group
                == original.database.root().id().uuid().to_string()
        );
        trashed.database.meta.recyclebin_enabled = Some(false);
        assert!(
            structure::stage(
                &trashed,
                M::RestoreEntry {
                    id: &id,
                    destination: Some(&root)
                }
            )
            .is_err()
        );
        let restored = changed(
            &trashed,
            M::RestoreEntry {
                id: &id,
                destination: None,
            },
        );
        assert!(matches!(
            structure::stage(&restored, M::TrashEntry { id: &id }),
            Err(CoreError::InvalidArgument)
        ));
        assert_eq!(bin(&restored.database), recycle);
        assert_eq!(restored.database.meta.recyclebin_enabled, Some(false));
    }

    #[test]
    fn restoring_nested_group_requires_an_active_destination_and_moves_the_subtree() {
        let (original, parent, child, _) = fixture();
        let trashed = changed(&original, M::TrashGroup { id: &parent });
        let (_, groups) = structure::groups(&trashed, 0, 100).unwrap();
        let origin = groups
            .iter()
            .find(|item| item.id == child)
            .unwrap()
            .recycle_origin
            .as_ref()
            .unwrap();
        assert!(!origin.available);
        assert_eq!(origin.path.as_deref(), Some("synthetic parent"));
        assert!(
            structure::stage(
                &trashed,
                M::RestoreGroup {
                    id: &child,
                    destination: None
                }
            )
            .is_err()
        );
        assert!(
            structure::stage(
                &trashed,
                M::RestoreGroup {
                    id: &child,
                    destination: Some(&child)
                }
            )
            .is_err()
        );
        let root = original.database.root().id().uuid().to_string();
        let restored = changed(
            &trashed,
            M::RestoreGroup {
                id: &child,
                destination: Some(&root),
            },
        );
        let (_, groups) = structure::groups(&restored, 0, 100).unwrap();
        assert!(groups.iter().any(|item| item.id == child
            && !item.recycled
            && item.parent.as_deref() == Some(root.as_str())));
    }
}
