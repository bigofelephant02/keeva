//! Bounded group projections and private staged creation, no platform types.
use super::*;
use keepass::db::GroupId;
pub(super) fn group(document: &KdbxDocument, id: Option<&str>) -> Result<GroupId, CoreError> {
    match id {
        None => Ok(document.database.root().id()),
        Some(value) => {
            let id = GroupId::from_uuid(value.parse().map_err(|_| CoreError::InvalidArgument)?);
            document
                .database
                .group(id)
                .map(|g| g.id())
                .ok_or(CoreError::NotFound)
        }
    }
}

pub(super) fn group_name_target(
    document: &KdbxDocument,
    id: Option<&str>,
    name: &str,
) -> Result<(GroupId, usize), CoreError> {
    if vault_domain::group_edit::check_name(name) != vault_domain::group_edit::NameCheck::Valid {
        return Err(CoreError::InvalidArgument);
    }
    let id = group(document, id)?;
    recycle::require_not_recycled(&document.database, id)?;
    Ok((id, name.len()))
}

pub(super) fn validate_entry_move(
    database: &Database,
    id: keepass::db::EntryId,
    destination: GroupId,
) -> Result<(), CoreError> {
    let parent = database.entry(id).ok_or(CoreError::NotFound)?.parent().id();
    if parent == destination {
        return Err(CoreError::InvalidArgument);
    }
    recycle::check_move(database, parent, destination)
}

pub(super) fn validate_group_move(
    database: &Database,
    id: GroupId,
    destination: GroupId,
) -> Result<(), CoreError> {
    let source = database.group(id).ok_or(CoreError::NotFound)?;
    if source.parent().is_none_or(|parent| parent.id() == destination)
        || recycle::under(database, destination, id)
    {
        return Err(CoreError::InvalidArgument);
    }
    recycle::check_move(database, id, destination)
}

#[cfg(feature = "local-write")]
fn move_entry(
    database: &mut Database,
    id: EntryId,
    destination: GroupId,
) -> Result<(), CoreError> {
    validate_entry_move(database, id, destination)?;
    let mut entry = database.entry_mut(id).ok_or(CoreError::NotFound)?;
    entry
        .move_to(destination)
        .map_err(|_| CoreError::InvalidArgument)?;
    entry.times.location_changed = Some(keepass::db::Times::now());
    Ok(())
}

#[cfg(feature = "local-write")]
fn move_group(database: &mut Database, id: GroupId, destination: GroupId) -> Result<(), CoreError> {
    validate_group_move(database, id, destination)?;
    database
        .group_mut(id)
        .ok_or(CoreError::NotFound)?
        .track_changes()
        .move_to(destination)
        .map_err(|_| CoreError::InvalidArgument)
}
pub(super) fn groups(
    document: &KdbxDocument,
    offset: u64,
    limit: u32,
) -> Result<(u64, Vec<vault_domain::GroupSummary>), CoreError> {
    let root_id = document.database.root().id();
    let root_name = document.database.root().name.clone();
    let mut stack = vec![(root_id, 0u32, root_name)];
    let mut total = 0u64;
    let mut result = Vec::new();
    let bin = recycle::bin(&document.database);
    while let Some((id, depth, path)) = stack.pop() {
        if total >= 100_000 {
            return Err(CoreError::ResourceLimit);
        }
        let g = document.database.group(id).ok_or(CoreError::Internal)?;
        if g.name.len() > 4096 || path.len() > 64 * 1024 {
            return Err(CoreError::ResourceLimit);
        }
        if total >= offset && result.len() < limit as usize {
            let recycled = bin.is_some_and(|bin| recycle::under(&document.database, id, bin));
            result.push(vault_domain::GroupSummary {
                id: id.uuid().to_string(),
                parent: g.parent().map(|p| p.id().uuid().to_string()),
                name: g.name.clone(),
                path: path.clone(),
                depth,
                has_children: g.group_ids().next().is_some(),
                entries: g.entry_ids().count() as u64,
                recycle_bin: bin == Some(id),
                recycled,
                recycle_origin: bin
                    .filter(|bin| *bin != id && recycled)
                    .map(|bin| {
                        recycle::origin(
                            &document.database,
                            recycle::group_original_parent(&g, bin),
                            bin,
                        )
                    })
                    .transpose()?,
            });
        }
        total += 1;
        let start = stack.len();
        stack.extend(g.group_ids().map(|id| {
            let name = document
                .database
                .group(id)
                .map(|g| g.name.clone())
                .unwrap_or_default();
            (id, depth + 1, format!("{path}/{name}"))
        }));
        stack[start..].reverse();
    }
    Ok((total, result))
}
/// Tags available to the live workspace. Recycled entries retain their tags.
pub(super) fn tag_catalog(document: &KdbxDocument) -> Result<Vec<String>, CoreError> {
    let mut tags = std::collections::BTreeSet::new();
    for id in &document.order {
        let entry = document.database.entry(*id).ok_or(CoreError::Internal)?;
        if entry.tags.is_empty() || recycle::is_recycled(&document.database, entry.parent().id()) {
            continue;
        }
        for tag in &entry.tags {
            if !tag.is_empty() && tag.len() <= vault_domain::input_policy::MAX_TAG_BYTES {
                tags.insert(tag.clone());
                if tags.len() > 4096 {
                    return Err(CoreError::ResourceLimit);
                }
            }
        }
    }
    Ok(tags.into_iter().collect())
}

pub(super) fn entries_by_tag(
    document: &KdbxDocument,
    tag: &str,
    scope: Option<&str>,
    offset: u64,
    limit: u32,
) -> Result<(u64, Vec<EntrySummary>), CoreError> {
    let scope = scope.map(|id| group(document, Some(id))).transpose()?;
    let mut total = 0;
    let mut entries = Vec::new();
    for id in &document.order {
        let entry = document.database.entry(*id).ok_or(CoreError::Internal)?;
        if !entry.tags.iter().any(|value| value == tag) {
            continue;
        }
        let parent = entry.parent().id();
        let in_scope = match scope {
            Some(group) => parent == group,
            None => !recycle::is_recycled(&document.database, parent),
        };
        if !in_scope {
            continue;
        }
        if total >= offset && entries.len() < limit as usize {
            entries.push(EntrySummary {
                id: id.uuid().to_string(),
                title: summary_field(entry.fields.get(fields::TITLE)),
                username: summary_field(entry.fields.get(fields::USERNAME)),
                icon_index: match entry.icon() {
                    Some(keepass::db::Icon::BuiltIn(index)) => u32::try_from(*index).ok(),
                    _ => None,
                },
                entry_type: summary_field(entry.fields.get("Keeplune.Type")),
                created_at: entry.times.creation.map(|time| time.and_utc().timestamp()),
                modified_at: entry
                    .times
                    .last_modification
                    .map(|time| time.and_utc().timestamp()),
                recycle_origin: None,
            });
        }
        total += 1;
    }
    Ok((total, entries))
}

pub(super) fn page(
    document: &KdbxDocument,
    id: &str,
    offset: u64,
    limit: u32,
) -> Result<(u64, Vec<EntrySummary>), CoreError> {
    let group = group(document, Some(id))?;
    let mut total = 0;
    let mut entries = Vec::new();
    for id in &document.order {
        let entry = document.database.entry(*id).ok_or(CoreError::Internal)?;
        if entry.parent().id() == group {
            if total >= offset && entries.len() < limit as usize {
                entries.push(EntrySummary {
                    id: id.uuid().to_string(),
                    title: summary_field(entry.fields.get(fields::TITLE)),
                    username: summary_field(entry.fields.get(fields::USERNAME)),
                    icon_index: match entry.icon() {
                        Some(keepass::db::Icon::BuiltIn(index)) => u32::try_from(*index).ok(),
                        _ => None,
                    },
                    entry_type: summary_field(entry.fields.get("Keeplune.Type")),
                    created_at: entry.times.creation.map(|time| time.and_utc().timestamp()),
                    modified_at: entry
                        .times
                        .last_modification
                        .map(|time| time.and_utc().timestamp()),
                    recycle_origin: None,
                });
            }
            total += 1;
        }
    }
    Ok((total, entries))
}
#[cfg(feature = "local-write")]
pub(super) fn stage(
    document: &KdbxDocument,
    mutation: vault_domain::VaultMutation<'_>,
) -> Result<vault_application::StagedEdit, CoreError> {
    let staged = stage_model(document, mutation)?;
    let encrypted = session_codec::encode(&staged)?;
    Ok(vault_application::StagedEdit {
        document: Box::new(staged),
        encrypted,
    })
}
#[cfg(feature = "local-write")]
pub(super) fn stage_model(
    document: &KdbxDocument,
    mutation: vault_domain::VaultMutation<'_>,
) -> Result<KdbxDocument, CoreError> {
    stage_model_capturing_creation(document, mutation, &mut None)
}
#[cfg(feature = "local-write")]
pub(super) fn stage_create_entry(
    document: &KdbxDocument,
    mutation: vault_domain::VaultMutation<'_>,
) -> Result<(vault_application::StagedEdit, String), CoreError> {
    if !matches!(&mutation, vault_domain::VaultMutation::CreateEntry { .. }) {
        return Err(CoreError::InvalidArgument);
    }
    let mut created = None;
    let staged = stage_model_capturing_creation(document, mutation, &mut created)?;
    let encrypted = session_codec::encode(&staged)?;
    Ok((
        vault_application::StagedEdit {
            document: Box::new(staged),
            encrypted,
        },
        created.ok_or(CoreError::Internal)?,
    ))
}
#[cfg(feature = "local-write")]
pub(super) fn batch_targets<'a>(operations: &[vault_domain::VaultMutation<'a>]) -> Result<Vec<&'a str>, CoreError> {
    use vault_domain::VaultMutation as Mutation;
    if operations.is_empty() || operations.len() > vault_domain::MAX_BATCH_MUTATIONS {
        return Err(CoreError::InvalidArgument);
    }
    let mut seen = std::collections::BTreeSet::new();
    operations.iter().map(|operation| {
        let id = match *operation {
            Mutation::TrashEntry { id }
            | Mutation::RestoreEntry { id, .. }
            | Mutation::DeleteEntry { id }
            | Mutation::TrashGroup { id }
            | Mutation::RestoreGroup { id, .. }
            | Mutation::DeleteGroup { id }
            | Mutation::MoveEntry { id, .. }
            | Mutation::CopyEntry { id }
            | Mutation::MoveGroup { id, .. }
            | Mutation::AddTags { id, .. }
            | Mutation::RemoveTags { id, .. } => id,
            _ => return Err(CoreError::InvalidArgument),
        };
        let identity = keepass::db::EntryId::from_uuid(id.parse().map_err(|_| CoreError::InvalidArgument)?).uuid();
        if !seen.insert(identity) {
            return Err(CoreError::InvalidArgument);
        }
        Ok(id)
    }).collect()
}

#[cfg(feature = "local-write")]
fn stage_model_capturing_creation(
    document: &KdbxDocument,
    mutation: vault_domain::VaultMutation<'_>,
    created: &mut Option<String>,
) -> Result<KdbxDocument, CoreError> {
    use vault_domain::VaultMutation;
    if document.session_key.is_none() {
        return Err(CoreError::UnsupportedFormat);
    }
    if let VaultMutation::Batch { operations } = &mutation {
        for (operation, id) in operations.iter().zip(batch_targets(operations)?) {
            match operation {
                VaultMutation::TrashEntry { .. }
                | VaultMutation::RestoreEntry { .. }
                | VaultMutation::DeleteEntry { .. } => {
                    document.selected_entry(id)?;
                }
                VaultMutation::CopyEntry { .. } => {
                    let source = document.selected_entry(id)?;
                    if recycle::is_recycled(&document.database, source.parent().id()) {
                        return Err(CoreError::InvalidArgument);
                    }
                }
                VaultMutation::TrashGroup { .. }
                | VaultMutation::RestoreGroup { .. }
                | VaultMutation::DeleteGroup { .. } => {
                    group(document, Some(id))?;
                }
                VaultMutation::MoveEntry {
                    group: destination, ..
                } => {
                    let entry = document.selected_entry(id)?;
                    let destination = group(document, Some(destination))?;
                    recycle::check_move(&document.database, entry.parent().id(), destination)?;
                }
                VaultMutation::MoveGroup {
                    id: source, parent, ..
                } => {
                    let source = group(document, Some(source))?;
                    if source == document.database.root().id() {
                        return Err(CoreError::InvalidArgument);
                    }
                    let destination = group(document, Some(parent))?;
                    recycle::check_move(&document.database, source, destination)?;
                }
                VaultMutation::AddTags { id, tags } | VaultMutation::RemoveTags { id, tags } => {
                    editing::entry_for_edit(document, id)?;
                    check_tags(tags)?;
                }
                _ => return Err(CoreError::InvalidArgument),
            }
        }
    }
    let history_target = match &mutation {
        VaultMutation::RemoveField { id, .. }
        | VaultMutation::AddAttachment { id, .. }
        | VaultMutation::RemoveAttachment { id, .. }
        | VaultMutation::RestoreHistory { id, .. } => Some(document.selected_entry(id)?.id()),
        _ => None,
    };
    let attachment_fee = match &mutation {
        VaultMutation::CreateEntry { attachments, .. } => {
            attachments::creation_charge(document, attachments)?
        }
        _ => attachments::fee(document, &mutation)?,
    };
    let history_fee = match &mutation {
        VaultMutation::RemoveField { id, name, .. } => {
            if name.is_empty()
                || name.len() > 4096
                || matches!(
                    *name,
                    fields::TITLE
                        | fields::USERNAME
                        | fields::PASSWORD
                        | fields::URL
                        | fields::NOTES
                )
            {
                return Err(CoreError::InvalidArgument);
            }
            let entry = editing::entry_for_edit(document, id)?;
            if !entry.fields.contains_key(*name) {
                return Err(CoreError::NotFound);
            }
            entry
                .field_edit_allocation_charge(0, 0)
                .ok_or(CoreError::ResourceLimit)?
        }
        VaultMutation::DeleteHistory { id, index, .. } => {
            // Validate original index before clone/IO. Deletion must not append
            // current history or enforce unrelated history limits.
            let entry = editing::entry_for_edit(document, id)?;
            history::selected(document, id, *index)?;
            history::prune_scratch_charge(&document.database, entry.id())?
        }
        VaultMutation::RestoreHistory { id, index, .. } => editing::entry_for_edit(document, id)?
            .history_restore_allocation_charge(
                usize::try_from(*index).map_err(|_| CoreError::NotFound)?,
            )
            .ok_or(CoreError::NotFound)?,
        _ => 0,
    };
    let (target, input_bytes) = match &mutation {
        VaultMutation::EditMetadata { edit, .. } => {
            metadata::validate(edit)?;
            (document.database.root().id(), edit.name.map_or(0, str::len))
        }

        VaultMutation::RemoveField { id, name, .. } => {
            (document.database.root().id(), id.len() + name.len())
        }
        VaultMutation::AddAttachment { id, name, .. }
        | VaultMutation::RemoveAttachment { id, name, .. } => {
            (document.database.root().id(), id.len() + name.len())
        }
        VaultMutation::RestoreHistory { id, .. } | VaultMutation::DeleteHistory { id, .. } => {
            (document.database.root().id(), id.len())
        }
        VaultMutation::TrashEntry { id } | VaultMutation::DeleteEntry { id } => {
            document.selected_entry(id)?;
            (document.database.root().id(), id.len())
        }
        VaultMutation::TrashGroup { id } | VaultMutation::DeleteGroup { id } => {
            (group(document, Some(id))?, id.len())
        }
        VaultMutation::RestoreEntry { id, destination } => {
            document.selected_entry(id)?;
            (
                document.database.root().id(),
                id.len() + destination.map_or(0, str::len),
            )
        }
        VaultMutation::RestoreGroup { id, destination } => (
            group(document, Some(id))?,
            id.len() + destination.map_or(0, str::len),
        ),
        VaultMutation::EmptyRecycleBin => (document.database.root().id(), 0),
        VaultMutation::MoveEntry {
            id,
            group: destination,
        } => {
            document.selected_entry(id)?;
            (
                group(document, Some(destination))?,
                id.len() + destination.len(),
            )
        }
        VaultMutation::CopyEntry { .. } => return Err(CoreError::InvalidArgument),
        VaultMutation::MoveGroup { id, parent } => {
            let source = group(document, Some(id))?;
            if source == document.database.root().id() {
                return Err(CoreError::InvalidArgument);
            }
            (group(document, Some(parent))?, id.len() + parent.len())
        }
        VaultMutation::CreateGroup { parent, name } => {
            group_name_target(document, *parent, name)?
        }
        VaultMutation::RenameGroup { id, name } => {
            group_name_target(document, Some(id), name)?
        }
        VaultMutation::AddTags { id, tags } | VaultMutation::RemoveTags { id, tags } => {
            editing::entry_for_edit(document, id)?;
            let bytes = id.len()
                + tags.iter().try_fold(0usize, |bytes, tag| {
                    bytes
                        .checked_add(tag.len() + 1)
                        .ok_or(CoreError::ResourceLimit)
                })?;
            (document.database.root().id(), bytes)
        }
        VaultMutation::Batch { operations } => {
            let bytes = operations.iter().try_fold(0usize, |bytes, operation| {
                let add = match operation {
                    VaultMutation::TrashEntry { id }
                    | VaultMutation::DeleteEntry { id }
                    | VaultMutation::TrashGroup { id }
                    | VaultMutation::DeleteGroup { id } => id.len(),
                    VaultMutation::RestoreEntry { id, destination }
                    | VaultMutation::RestoreGroup { id, destination } => {
                        id.len() + destination.map_or(0, str::len)
                    }
                    VaultMutation::MoveEntry { id, group } => id.len() + group.len(),
                    VaultMutation::CopyEntry { id } => id.len(),
                    VaultMutation::MoveGroup { id, parent } => id.len() + parent.len(),
                    VaultMutation::AddTags { id, tags }
                    | VaultMutation::RemoveTags { id, tags } => {
                        id.len()
                            + tags.iter().try_fold(0usize, |bytes, tag| {
                                bytes
                                    .checked_add(tag.len() + 1)
                                    .ok_or(CoreError::ResourceLimit)
                            })?
                    }
                    _ => return Err(CoreError::InvalidArgument),
                };
                bytes.checked_add(add).ok_or(CoreError::ResourceLimit)
            })?;
            (document.database.root().id(), bytes)
        }
        VaultMutation::CreateEntry {
            group: parent,
            fields,
            tags,
            ..
        } => {
            if fields.len() > 256 {
                return Err(CoreError::InvalidArgument);
            }
            let mut names = std::collections::BTreeSet::new();
            let mut bytes = 0usize;
            for field in *fields {
                if field.name.is_empty()
                    || field.name.len() > 4096
                    || field.value.len() > 1024 * 1024
                    || !names.insert(field.name.as_str())
                {
                    return Err(CoreError::InvalidArgument);
                }
                bytes = bytes
                    .checked_add(field.name.len())
                    .and_then(|b| b.checked_add(field.value.len()))
                    .filter(|b| *b <= 4 * 1024 * 1024)
                    .ok_or(CoreError::ResourceLimit)?;
            }
            (
                group(document, *parent)?,
                bytes + vault_domain::input_policy::checked_tags(tags)?,
            )
        }
    };
    if matches!(&mutation, VaultMutation::CreateEntry { .. }) {
        recycle::require_not_recycled(&document.database, target)?;
    }
    let entries = document.database.iter_all_entries().count();
    let groups = document.database.iter_all_groups().count();
    let (copies, copy_fee) = if let VaultMutation::Batch { operations } = &mutation {
        operations
            .iter()
            .try_fold((0usize, 0usize), |(count, fee), operation| {
                if let VaultMutation::CopyEntry { id } = operation {
                    let entry = document.selected_entry(id)?;
                    let attachment_bytes =
                        entry
                            .attachments_named()
                            .try_fold(0usize, |n, (name, attachment)| {
                                n.checked_add(name.len())
                                    .and_then(|n| n.checked_add(attachment.data.get().len()))
                                    .ok_or(CoreError::ResourceLimit)
                            })?;
                    let bytes = entry
                        .attachment_edit_allocation_charge(0, attachment_bytes)
                        .ok_or(CoreError::ResourceLimit)?;
                    Ok::<_, CoreError>((
                        count + 1,
                        fee.checked_add(bytes).ok_or(CoreError::ResourceLimit)?,
                    ))
                } else {
                    Ok((count, fee))
                }
            })?
    } else {
        (0, 0)
    };
    let history_scratch = match &mutation {
        VaultMutation::EditMetadata { edit, .. }
            if edit.history_max_items.is_some() || edit.history_max_size.is_some() =>
        {
            metadata::prune_charge(document)?
        }
        _ => history_target
            .map(|id| history::prune_scratch_charge(&document.database, id))
            .transpose()?
            .unwrap_or(0),
    };
    if entries + groups >= 100_000
        && matches!(
            &mutation,
            VaultMutation::CreateGroup { .. } | VaultMutation::CreateEntry { .. }
        )
    {
        return Err(CoreError::ResourceLimit);
    }
    if entries
        .checked_add(groups)
        .and_then(|n| n.checked_add(copies))
        .filter(|n| *n <= 100_000)
        .is_none()
    {
        return Err(CoreError::ResourceLimit);
    }
    // Before cloning or growing any vendor map/set/index: reserve worst-case
    // doubling of node-table and child-index buckets plus command text/objects.
    // A factor4 covers load-factor/control bytes and simultaneous old/new tables.
    let growth = entries
        .checked_mul(std::mem::size_of::<keepass::db::Entry>() + 128)
        .and_then(|n| {
            groups
                .checked_mul(std::mem::size_of::<keepass::db::Group>() + 128)
                .and_then(|g| n.checked_add(g))
        })
        .and_then(|n| n.checked_mul(4))
        .and_then(|n| input_bytes.checked_mul(8).and_then(|b| n.checked_add(b)))
        .and_then(|n| {
            // Prepay tombstone-map growth, traversal sets and simultaneous buckets.
            if matches!(
                &mutation,
                VaultMutation::DeleteEntry { .. }
                    | VaultMutation::DeleteGroup { .. }
                    | VaultMutation::EmptyRecycleBin
            ) || matches!(&mutation, VaultMutation::Batch { operations }
                if operations.iter().any(|operation| matches!(operation,
                    VaultMutation::DeleteEntry { .. } | VaultMutation::DeleteGroup { .. } | VaultMutation::EmptyRecycleBin))) {
                document
                    .database
                    .deleted_objects
                    .len()
                    .checked_add(entries)?
                    .checked_add(groups)?
                    .checked_mul(512)?
                    .checked_add(document.database.num_attachments().checked_mul(256)?)?
                    .checked_add(n)
            } else {
                Some(n)
            }
        })
        .and_then(|n| n.checked_add(history_fee))
        .and_then(|n| n.checked_add(history_scratch))
        .and_then(|n| n.checked_add(attachment_fee))
        .and_then(|n| n.checked_add(copy_fee))
        .and_then(|n| n.checked_add(65536))
        .ok_or(CoreError::ResourceLimit)?;
    let mut lease = document._resident.fork()?;
    lease.grow(growth)?;
    let mut staged = KdbxDocument {
        authentication: authentication::Authentication::default(),
        database: document.database.clone(),
        session_key: document.session_key.as_ref().map(|k| k.fork_for_edit()),
        order: document.order.clone(),
        restrictions: document.restrictions.clone(),
        #[cfg(feature = "dev-fixtures")]
        fixture_mode: None,
        _resident: lease,
    };
    match mutation {
        VaultMutation::EditMetadata { edit, .. } => metadata::apply(&mut staged.database, edit)?,
        VaultMutation::RemoveField { id, name, .. } => {
            let id = document.selected_entry(id)?.id();
            let mut entry = staged.database.entry_mut(id).ok_or(CoreError::NotFound)?;
            let history = entry.history.take();
            let previous = (*entry).clone();
            entry.history = history;
            if entry.fields.remove(name).is_none() {
                return Err(CoreError::NotFound);
            }
            entry.times.last_modification = Some(keepass::db::Times::now());
            entry.history.get_or_insert_default().append_entry(previous);
        }
        command
        @ (VaultMutation::AddAttachment { .. } | VaultMutation::RemoveAttachment { .. }) => {
            attachments::apply(&mut staged.database, command)?
        }
        VaultMutation::DeleteHistory { id, index, .. } => {
            let id = document.selected_entry(id)?.id();
            if !staged
                .database
                .remove_entry_history(id, usize::try_from(index).map_err(|_| CoreError::NotFound)?)
            {
                return Err(CoreError::NotFound);
            }
        }
        VaultMutation::RestoreHistory { id, index, .. } => {
            let id = document.selected_entry(id)?.id();
            if !staged
                .database
                .restore_entry_history(id, usize::try_from(index).map_err(|_| CoreError::NotFound)?)
            {
                return Err(CoreError::InvalidArgument);
            }
        }
        command @ (VaultMutation::TrashEntry { .. }
        | VaultMutation::TrashGroup { .. }
        | VaultMutation::RestoreEntry { .. }
        | VaultMutation::RestoreGroup { .. }
        | VaultMutation::DeleteEntry { .. }
        | VaultMutation::DeleteGroup { .. }
        | VaultMutation::EmptyRecycleBin) => recycle::apply(&mut staged.database, command)?,
        VaultMutation::MoveEntry { id, .. } => {
            let id = document.selected_entry(id)?.id();
            move_entry(&mut staged.database, id, target)?;
        }
        VaultMutation::CopyEntry { .. } => return Err(CoreError::InvalidArgument),
        VaultMutation::MoveGroup { id, .. } => {
            let id = group(document, Some(id))?;
            move_group(&mut staged.database, id, target)?;
        }
        VaultMutation::CreateGroup { name, .. } => {
            staged
                .database
                .group_mut(target)
                .ok_or(CoreError::NotFound)?
                .add_group()
                .name = name.to_owned();
        }
        VaultMutation::RenameGroup { name, .. } => {
            let mut g = staged
                .database
                .group_mut(target)
                .ok_or(CoreError::NotFound)?;
            g.name = name.to_owned();
            g.times.last_modification = Some(keepass::db::Times::now());
        }
        VaultMutation::AddTags { id, tags } => {
            let entry_id = document.selected_entry(id)?.id();
            let changed = {
                let mut entry = staged
                    .database
                    .entry_mut(entry_id)
                    .ok_or(CoreError::NotFound)?;
                let additions: Vec<_> = tags
                    .iter()
                    .filter(|tag| !entry.tags.iter().any(|existing| existing == *tag))
                    .cloned()
                    .collect();
                if additions.is_empty() {
                    false
                } else {
                    vault_domain::input_policy::tag_payload(
                        entry.tags.iter().chain(&additions).map(String::as_str),
                    )?;
                    let history = entry.history.take();
                    let previous = (*entry).clone();
                    entry.history = history;
                    entry.tags.extend(additions);
                    entry.times.last_modification = Some(keepass::db::Times::now());
                    entry.history.get_or_insert_default().append_entry(previous);
                    true
                }
            };
            if changed {
                history::enforce_limits(&mut staged.database, entry_id)?;
            }
        }
        VaultMutation::RemoveTags { id, tags } => {
            let entry_id = document.selected_entry(id)?.id();
            let changed = {
                let mut entry = staged
                    .database
                    .entry_mut(entry_id)
                    .ok_or(CoreError::NotFound)?;
                if !entry.tags.iter().any(|tag| tags.contains(tag)) {
                    false
                } else {
                    let history = entry.history.take();
                    let previous = (*entry).clone();
                    entry.history = history;
                    entry.tags.retain(|tag| !tags.contains(tag));
                    entry.times.last_modification = Some(keepass::db::Times::now());
                    entry.history.get_or_insert_default().append_entry(previous);
                    true
                }
            };
            if changed {
                history::enforce_limits(&mut staged.database, entry_id)?;
            }
        }
        VaultMutation::Batch { operations } => {
            let mut tag_history = Vec::new();
            for operation in operations {
                match operation {
                    recycle_operation @ (VaultMutation::TrashEntry { .. }
                    | VaultMutation::RestoreEntry { .. }
                    | VaultMutation::DeleteEntry { .. }
                    | VaultMutation::TrashGroup { .. }
                    | VaultMutation::RestoreGroup { .. }
                    | VaultMutation::DeleteGroup { .. }) => {
                        recycle::apply(&mut staged.database, *recycle_operation)?;
                    }
                    VaultMutation::MoveEntry {
                        id,
                        group: destination,
                    } => {
                        let id = document.selected_entry(id)?.id();
                        let destination = group(document, Some(destination))?;
                        move_entry(&mut staged.database, id, destination)?;
                    }
                    VaultMutation::CopyEntry { id } => {
                        let source = document.selected_entry(id)?;
                        let parent = source.parent().id();
                        if recycle::is_recycled(&staged.database, parent) {
                            return Err(CoreError::InvalidArgument);
                        }
                        if !staged.database.copy_current_entry_with_id(
                            source.id(),
                            parent,
                            keepass::db::EntryId::new(),
                        ) {
                            return Err(CoreError::Conflict);
                        }
                    }
                    VaultMutation::MoveGroup { id, parent } => {
                        let source = group(document, Some(id))?;
                        let destination = group(document, Some(parent))?;
                        move_group(&mut staged.database, source, destination)?;
                    }
                    VaultMutation::AddTags { id, tags } => {
                        let entry_id = editing::entry_for_edit(&staged, id)?.id();
                        let mut entry = staged
                            .database
                            .entry_mut(entry_id)
                            .ok_or(CoreError::NotFound)?;
                        let additions: Vec<_> = tags
                            .iter()
                            .filter(|tag| !entry.tags.iter().any(|existing| existing == *tag))
                            .cloned()
                            .collect();
                        if additions.is_empty() {
                            continue;
                        }
                        vault_domain::input_policy::tag_payload(
                            entry.tags.iter().chain(&additions).map(String::as_str),
                        )?;
                        let history = entry.history.take();
                        let previous = (*entry).clone();
                        entry.history = history;
                        entry.tags.extend(additions);
                        entry.times.last_modification = Some(keepass::db::Times::now());
                        entry.history.get_or_insert_default().append_entry(previous);
                        tag_history.push(entry_id);
                    }
                    VaultMutation::RemoveTags { id, tags } => {
                        let entry_id = editing::entry_for_edit(&staged, id)?.id();
                        let mut entry = staged
                            .database
                            .entry_mut(entry_id)
                            .ok_or(CoreError::NotFound)?;
                        if !entry.tags.iter().any(|tag| tags.contains(tag)) {
                            continue;
                        }
                        let history = entry.history.take();
                        let previous = (*entry).clone();
                        entry.history = history;
                        entry.tags.retain(|tag| !tags.contains(tag));
                        entry.times.last_modification = Some(keepass::db::Times::now());
                        entry.history.get_or_insert_default().append_entry(previous);
                        tag_history.push(entry_id);
                    }
                    _ => return Err(CoreError::InvalidArgument),
                }
            }
            for entry in tag_history {
                history::enforce_limits(&mut staged.database, entry)?;
            }
        }
        VaultMutation::CreateEntry {
            fields: changes,
            tags,
            attachments,
            ..
        } => {
            let defaults = staged
                .database
                .meta
                .memory_protection
                .clone()
                .unwrap_or_default();
            let mut g = staged
                .database
                .group_mut(target)
                .ok_or(CoreError::NotFound)?;
            let mut entry = g.add_entry();
            *created = Some(entry.id().uuid().to_string());
            for change in changes {
                if change.name == "Keeplune.Icon" && !change.remove {
                    let index = change
                        .value
                        .parse::<usize>()
                        .map_err(|_| CoreError::InvalidArgument)?;
                    if index > 68 || change.protected == Some(true) {
                        return Err(CoreError::InvalidArgument);
                    }
                    entry.set_icon_builtin(index);
                }
                if change.name == "Keeplune.Type"
                    && !change.remove
                    && (![
                        "generic",
                        "login",
                        "secureNote",
                        "bankCard",
                        "identity",
                        "server",
                    ]
                    .contains(&change.value.as_str())
                        || change.protected == Some(true))
                {
                    return Err(CoreError::InvalidArgument);
                }
                let protected = change.name == fields::PASSWORD
                    || change.protected.unwrap_or(match change.name.as_str() {
                        fields::TITLE => defaults.protect_title,
                        fields::USERNAME => defaults.protect_username,
                        fields::URL => defaults.protect_url,
                        fields::NOTES => defaults.protect_notes,
                        _ => false,
                    });
                if protected {
                    entry.set_protected(&change.name, &change.value);
                } else {
                    entry.set_unprotected(&change.name, &change.value);
                }
            }
            entry.tags = tags.to_vec();
            for attachment in attachments {
                entry.add_attachment(attachment.name, Value::protected(attachment.data.to_vec()));
            }
        }
    }
    if let Some(id) = history_target {
        history::enforce_limits(&mut staged.database, id)?;
    }
    staged.order = staged
        .database
        .iter_all_entries()
        .map(|entry| entry.id())
        .collect();
    staged.order.sort_unstable_by_key(|id| id.uuid());
    let actual = document_charge(&staged)?;
    if actual > staged._resident.charged() {
        return Err(CoreError::Internal);
    }
    staged._resident.shrink(actual)?;
    Ok(staged)
}
#[cfg(feature = "local-write")]
fn check_tags(tags: &[String]) -> Result<(), CoreError> {
    if tags.is_empty() || tags.len() > vault_domain::input_policy::MAX_ENTRY_TAGS {
        return Err(CoreError::InvalidArgument);
    }
    vault_domain::input_policy::checked_tags(tags).map(|_| ())
}
#[cfg(all(test, feature = "local-write"))]
mod tests {
    use super::*;
    use vault_domain::{FieldEdit, VaultMutation};
    fn document() -> KdbxDocument {
        let mut database = Database::new();
        database.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        database.meta.memory_protection = Some(keepass::db::MemoryProtection {
            protect_title: false,
            protect_username: true,
            protect_password: true,
            protect_url: true,
            protect_notes: true,
        });
        let mut bytes = Vec::new();
        database
            .save(
                &mut bytes,
                DatabaseKey::new().with_password("synthetic-structure-only"),
            )
            .unwrap();
        let mut doc = decode_document(
            &bytes,
            UnlockCredentials {
                password: Some("synthetic-structure-only"),
                keyfile: None,
            },
        )
        .unwrap();
        doc.session_key = Some(
            session_codec::SessionKey::new(&UnlockCredentials {
                password: Some("synthetic-structure-only"),
                keyfile: None,
            })
            .unwrap(),
        );
        doc
    }
    #[test]
    fn interactive_field_limits_refuse_without_truncating_stored_values() {
        let mut document = document();
        let limit = vault_domain::MAX_INTERACTIVE_FIELD_BYTES;
        let entry_id = {
            let mut root = document.database.root_mut();
            let mut entry = root.add_entry();
            entry.set_protected("At limit", "x".repeat(limit));
            entry.set_protected("Over limit", "x".repeat(limit + 1));
            entry.id()
        };
        document.order.push(entry_id);
        let actual = document_charge(&document).unwrap();
        document
            ._resident
            .grow(actual.saturating_sub(document._resident.charged()))
            .unwrap();
        let id = entry_id.uuid().to_string();
        assert_eq!(document.field_value(&id, "At limit").unwrap().len(), limit);
        assert_eq!(
            document.field_value(&id, "Over limit"),
            Err(CoreError::ResourceLimit)
        );
        let bytes = session_codec::encode(&document).unwrap();
        let reopened = document
            .session_key
            .as_ref()
            .unwrap()
            .decode(&bytes)
            .unwrap();
        let entry = reopened.selected_entry(&id).unwrap();
        assert_eq!(
            entry.fields.get("Over limit").unwrap().get().len(),
            limit + 1
        );
        assert!(entry.fields.get("Over limit").unwrap().is_protected());
    }
    #[test]
    fn removing_custom_field_preserves_history_protection_and_original_model() {
        let mut document = document();
        let entry_id = {
            let mut root = document.database.root_mut();
            let mut entry = root.add_entry();
            entry.set_unprotected(fields::TITLE, "synthetic title");
            entry.set_protected("CustomSecret", "synthetic protected value");
            entry.set_unprotected("CustomPlain", "synthetic plain value");
            entry.id()
        };
        document.order.push(entry_id);
        let actual = document_charge(&document).unwrap();
        document
            ._resident
            .grow(actual.saturating_sub(document._resident.charged()))
            .unwrap();
        let id = entry_id.uuid().to_string();
        let staged = stage(
            &document,
            VaultMutation::RemoveField {
                id: &id,
                name: "CustomSecret",
                revision: 0,
            },
        )
        .unwrap();
        assert!(
            document
                .selected_entry(&id)
                .unwrap()
                .fields
                .contains_key("CustomSecret")
        );
        let reopened = document
            .session_key
            .as_ref()
            .unwrap()
            .decode(&staged.encrypted)
            .unwrap();
        let entry = reopened.selected_entry(&id).unwrap();
        assert!(!entry.fields.contains_key("CustomSecret"));
        assert!(entry.fields.get("CustomPlain").unwrap().get() == "synthetic plain value");
        assert!(!entry.fields.get("CustomPlain").unwrap().is_protected());
        let history = entry.history.as_ref().unwrap().get_entries();
        assert_eq!(history.len(), 1);
        assert!(history[0].history.is_none());
        assert!(
            history[0]
                .fields
                .get("CustomSecret")
                .unwrap()
                .is_protected()
        );
        assert!(
            history[0].fields.get("CustomSecret").unwrap().get() == "synthetic protected value"
        );
        for name in [
            "Title", "UserName", "Password", "URL", "Notes", "", "missing",
        ] {
            assert!(
                stage(
                    &document,
                    VaultMutation::RemoveField {
                        id: &id,
                        name,
                        revision: 0
                    }
                )
                .is_err()
            );
        }
        assert!(
            document
                .selected_entry(&id)
                .unwrap()
                .fields
                .contains_key("CustomSecret")
        );
    }
    #[test]
    fn creation_returns_exact_candidate_identity_through_encrypted_reopen() {
        let document = document();
        let attachments = [vault_domain::NewAttachment {
            name: "synthetic.bin",
            data: &[0, 9, 255],
        }];
        let (staged, identity) = stage_create_entry(
            &document,
            VaultMutation::CreateEntry {
                group: None,
                fields: &[],
                tags: &[],
                attachments: &attachments,
            },
        )
        .unwrap();
        assert!(document.order.is_empty());
        assert_eq!(staged.document.page(0, 1).unwrap().1[0].id, identity);
        let reopened = document
            .session_key
            .as_ref()
            .unwrap()
            .decode(&staged.encrypted)
            .unwrap();
        let entry = reopened.selected_entry(&identity).unwrap();
        assert_eq!(entry.parent().id(), reopened.database.root().id());
        assert_eq!(
            entry
                .history
                .as_ref()
                .map(|h| h.get_entries().len())
                .unwrap_or(0),
            0
        );
        assert_eq!(
            reopened
                .attachment_bytes(&identity, "synthetic.bin")
                .unwrap(),
            &[0, 9, 255]
        );
        assert!(matches!(
            stage_create_entry(
                &document,
                VaultMutation::CreateGroup {
                    parent: None,
                    name: "not an entry"
                }
            ),
            Err(CoreError::InvalidArgument)
        ));
        let (another, other_id) = stage_create_entry(
            &document,
            VaultMutation::CreateEntry {
                group: None,
                fields: &[],
                tags: &[],
                attachments: &[],
            },
        )
        .unwrap();
        assert_ne!(identity, other_id);
        assert_eq!(another.document.page(0, 1).unwrap().1[0].id, other_id);
    }

    #[test]
    fn creation_is_private_protected_by_policy_and_has_no_fake_history() {
        let document = document();
        let fields = [
            FieldEdit {
                name: "Title".into(),
                value: "synthetic-new".into(),
                protected: None,
                remove: false,
            },
            FieldEdit {
                name: "Password".into(),
                value: "synthetic-secret".into(),
                protected: Some(false),
                remove: false,
            },
            FieldEdit {
                name: "UserName".into(),
                value: "synthetic-user".into(),
                protected: None,
                remove: false,
            },
        ];
        let staged = stage(
            &document,
            VaultMutation::CreateEntry {
                group: None,
                fields: &fields,
                tags: &[],
                attachments: &[],
            },
        )
        .unwrap();
        assert!(document.order.is_empty());
        let page = staged.document.page(0, 100).unwrap();
        assert_eq!(page.0, 1);
        let id = &page.1[0].id;
        let info = staged.document.entry_fields(id).unwrap();
        assert!(info.iter().any(|f| f.name == "Password" && f.protected));
        assert!(info.iter().any(|f| f.name == "UserName" && f.protected));
        let reopened = document
            .session_key
            .as_ref()
            .unwrap()
            .decode(&staged.encrypted)
            .unwrap();
        let entry = reopened.selected_entry(id).unwrap();
        assert_eq!(
            entry
                .history
                .as_ref()
                .map(|h| h.get_entries().len())
                .unwrap_or(0),
            0
        );
    }
    #[test]
    fn standard_template_fields_can_all_be_removed_and_empty_entries_created() {
        let document = document();
        let fields: Vec<_> = ["Title", "UserName", "Password", "URL", "Notes"]
            .into_iter()
            .map(|name| FieldEdit {
                name: name.into(),
                value: "synthetic value".into(),
                protected: None,
                remove: false,
            })
            .collect();
        let created = stage(
            &document,
            VaultMutation::CreateEntry {
                group: None,
                fields: &fields,
                tags: &[],
                attachments: &[],
            },
        )
        .unwrap();
        let id = created.document.page(0, 1).unwrap().1[0].id.clone();
        let removals: Vec<_> = fields
            .iter()
            .map(|field| FieldEdit {
                name: field.name.clone(),
                value: String::new(),
                protected: None,
                remove: true,
            })
            .collect();
        let edited = created
            .document
            .stage_entry_edit(vault_domain::EntryEdit {
                id: &id,
                fields: &removals,
                group: None,
                tags: None,
                remove_attachments: &[],
                add_attachments: &[],
            })
            .unwrap();
        let reopened = document
            .session_key
            .as_ref()
            .unwrap()
            .decode(&edited.encrypted)
            .unwrap();
        let entry = reopened.selected_entry(&id).unwrap();
        assert!(entry.fields.is_empty());
        assert_eq!(entry.history.as_ref().unwrap().get_entries().len(), 1);
        let previous = entry.historical(0).unwrap();
        assert_eq!(previous.fields.len(), 5);
        assert!(previous.fields["Password"].is_protected());
        assert!(edited.document.page(0, 1).unwrap().1[0].title.is_none());
        assert_eq!(created.document.entry_fields(&id).unwrap().len(), 5);
        let empty = stage(
            &document,
            VaultMutation::CreateEntry {
                group: None,
                fields: &[],
                tags: &[],
                attachments: &[],
            },
        )
        .unwrap();
        assert!(empty.document.page(0, 1).unwrap().1[0].title.is_none());
    }
    #[test]
    fn group_creation_rename_and_direct_page_survive_authenticated_reopen() {
        let document = document();
        let created = stage(
            &document,
            VaultMutation::CreateGroup {
                parent: None,
                name: "合成新分组",
            },
        )
        .unwrap();
        assert_eq!(groups(&document, 0, 100).unwrap().0, 1);
        let g = created.document.groups(0, 100).unwrap();
        assert_eq!(g.0, 2);
        assert!(g.1[0].has_children);
        assert!(!g.1[1].has_children);
        let id = &g.1[1].id;
        let renamed = created
            .document
            .stage_mutation(VaultMutation::RenameGroup {
                id,
                name: "合成改名",
            })
            .unwrap();
        assert_eq!(
            renamed.document.groups(0, 100).unwrap().1[1].name,
            "合成改名"
        );
        assert_eq!(renamed.document.page_in_group(id, 0, 100).unwrap().0, 0);
        assert_eq!(
            document
                .session_key
                .as_ref()
                .unwrap()
                .decode(&renamed.encrypted)
                .unwrap()
                .database
                .iter_all_groups()
                .count(),
            2
        );
    }
    #[test]
    fn group_projection_keeps_deep_parent_links_without_truncation() {
        let mut document = document();
        let mut parent = document.database.root().id();
        for depth in 1..=80 {
            let mut parent_node = document.database.group_mut(parent).unwrap();
            let mut node = parent_node.add_group();
            node.name = format!("Synthetic depth {depth}");
            parent = node.id();
        }
        let (total, page) = groups(&document, 0, 100).unwrap();
        assert_eq!(total, 81);
        assert_eq!(page[80].depth, 80);
        assert_eq!(page[80].parent.as_deref(), Some(page[79].id.as_str()));
        assert!(page[79].has_children);
        assert!(!page[80].has_children);
        let mut encrypted = Vec::new();
        document
            .database
            .save(
                &mut encrypted,
                DatabaseKey::new().with_password("synthetic-deep-only"),
            )
            .unwrap();
        let reopened = decode_document(
            &encrypted,
            UnlockCredentials {
                password: Some("synthetic-deep-only"),
                keyfile: None,
            },
        )
        .unwrap();
        let reopened_groups = reopened.groups(0, 100).unwrap().1;
        assert_eq!(reopened_groups[80].parent, page[80].parent);
    }
    #[test]
    fn invalid_inputs_do_not_change_original_and_no_key_means_no_mutation() {
        let mut document = document();
        for name in ["", "  ", "bad\0name"] {
            assert!(stage(&document, VaultMutation::CreateGroup { parent: None, name }).is_err());
        }
        let fields = [
            FieldEdit {
                name: "Title".into(),
                value: "one".into(),
                protected: None,
                remove: false,
            },
            FieldEdit {
                name: "Title".into(),
                value: "two".into(),
                protected: None,
                remove: false,
            },
        ];
        assert!(
            stage(
                &document,
                VaultMutation::CreateEntry {
                    group: None,
                    fields: &fields,
                    tags: &[],
                    attachments: &[],
                }
            )
            .is_err()
        );
        assert_eq!(groups(&document, 0, 100).unwrap().0, 1);
        assert!(document.order.is_empty());
        document.session_key = None;
        assert!(matches!(
            stage(
                &document,
                VaultMutation::CreateGroup {
                    parent: None,
                    name: "synthetic"
                }
            ),
            Err(CoreError::UnsupportedFormat)
        ));
    }
    fn movement_document() -> (
        KdbxDocument,
        GroupId,
        GroupId,
        GroupId,
        keepass::db::EntryId,
    ) {
        let mut doc = document();
        let root = doc.database.root().id();
        let left = doc.database.group_mut(root).unwrap().add_group().id();
        let right = doc.database.group_mut(root).unwrap().add_group().id();
        let child = doc.database.group_mut(left).unwrap().add_group().id();
        let id = {
            let mut group = doc.database.group_mut(left).unwrap();
            let mut entry = group.add_entry();
            entry.set_protected("Password", "synthetic move only");
            entry
                .track_changes()
                .set_unprotected("Title", "synthetic move");
            entry.id()
        };
        doc.order.push(id);
        (doc, left, right, child, id)
    }
    #[test]
    fn batch_copy_creates_new_id_with_current_content_and_no_old_history() {
        let mut doc = document();
        let root = doc.database.root().id();
        let first = {
            let mut group = doc.database.group_mut(root).unwrap();
            let mut entry = group.add_entry();
            entry.set_unprotected("Title", "synthetic copy");
            entry.set_protected("Password", "synthetic copy secret");
            entry.tags.push("synthetic-tag".into());
            entry.add_attachment(
                "synthetic.bin",
                keepass::db::Value::protected(vec![1, 2, 3]),
            );
            entry
                .track_changes()
                .set_unprotected("Title", "synthetic copy current");
            entry.id()
        };
        let second = {
            let mut group = doc.database.group_mut(root).unwrap();
            let mut entry = group.add_entry();
            entry.set_unprotected("Title", "synthetic second");
            entry.id()
        };
        doc.order.extend([first, second]);
        doc.order.sort_unstable_by_key(|id| id.uuid());
        let first_id = first.uuid().to_string();
        let second_id = second.uuid().to_string();
        let operations = [
            VaultMutation::CopyEntry { id: &first_id },
            VaultMutation::CopyEntry { id: &second_id },
        ];
        let staged = stage(
            &doc,
            VaultMutation::Batch {
                operations: &operations,
            },
        )
        .unwrap();
        assert_eq!(doc.database.iter_all_entries().count(), 2);
        let reopened = doc
            .session_key
            .as_ref()
            .unwrap()
            .decode(&staged.encrypted)
            .unwrap();
        assert_eq!(reopened.database.iter_all_entries().count(), 4);
        let copied = reopened
            .database
            .iter_all_entries()
            .find(|entry| {
                entry.id() != first
                    && entry.id() != second
                    && entry.get("Title") == Some("synthetic copy current")
            })
            .unwrap();
        assert_eq!(copied.parent().id(), root);
        assert!(copied.fields.get("Password").unwrap().is_protected());
        assert_eq!(copied.tags, ["synthetic-tag"]);
        assert_eq!(copied.history.as_ref().unwrap().get_entries().len(), 0);
        let attachment = copied.attachment_by_name("synthetic.bin").unwrap();
        assert!(attachment.data.is_protected());
        assert_eq!(attachment.data.get(), &[1, 2, 3]);
        assert!(
            !reopened
                .database
                .entry(first)
                .unwrap()
                .history
                .as_ref()
                .unwrap()
                .get_entries()
                .is_empty()
        );
        let repeated = [
            VaultMutation::CopyEntry { id: &first_id },
            VaultMutation::CopyEntry { id: &first_id },
        ];
        assert!(
            stage(
                &doc,
                VaultMutation::Batch {
                    operations: &repeated
                }
            )
            .is_err()
        );
    }
    #[test]
    fn batch_remove_tags_preserves_unselected_tags_and_original() {
        let mut doc = document();
        let root = doc.database.root().id();
        let first = {
            let mut group = doc.database.group_mut(root).unwrap();
            let mut entry = group.add_entry();
            entry.set_unprotected("Title", "synthetic first");
            entry.tags = vec!["shared".into(), "first-only".into()];
            entry.id()
        };
        let second = {
            let mut group = doc.database.group_mut(root).unwrap();
            let mut entry = group.add_entry();
            entry.set_unprotected("Title", "synthetic second");
            entry.tags = vec!["shared".into(), "second-only".into()];
            entry.id()
        };
        doc.order.extend([first, second]);
        doc.order.sort_by_key(|id| id.uuid());
        let first_id = first.uuid().to_string();
        let second_id = second.uuid().to_string();
        let removed = vec!["shared".to_owned()];
        let operations = [
            VaultMutation::RemoveTags {
                id: &first_id,
                tags: &removed,
            },
            VaultMutation::RemoveTags {
                id: &second_id,
                tags: &removed,
            },
        ];
        let staged = stage(
            &doc,
            VaultMutation::Batch {
                operations: &operations,
            },
        )
        .unwrap();
        assert_eq!(
            doc.database.entry(first).unwrap().tags,
            ["shared", "first-only"]
        );
        assert_eq!(
            doc.database.entry(second).unwrap().tags,
            ["shared", "second-only"]
        );
        let reopened = doc
            .session_key
            .as_ref()
            .unwrap()
            .decode(&staged.encrypted)
            .unwrap();
        assert_eq!(reopened.database.entry(first).unwrap().tags, ["first-only"]);
        assert_eq!(
            reopened.database.entry(second).unwrap().tags,
            ["second-only"]
        );
        assert_eq!(
            reopened
                .database
                .entry(first)
                .unwrap()
                .history
                .as_ref()
                .unwrap()
                .get_entries()
                .len(),
            1
        );
        assert_eq!(
            reopened
                .database
                .entry(second)
                .unwrap()
                .history
                .as_ref()
                .unwrap()
                .get_entries()
                .len(),
            1
        );
        let duplicate = [
            VaultMutation::RemoveTags {
                id: &first_id,
                tags: &removed,
            },
            VaultMutation::RemoveTags {
                id: &first_id,
                tags: &removed,
            },
        ];
        assert!(
            stage(
                &doc,
                VaultMutation::Batch {
                    operations: &duplicate
                }
            )
            .is_err()
        );
    }
    #[test]
    fn moves_preserve_identity_fields_history_and_original_until_authenticated_reopen() {
        let (doc, left, right, child, id) = movement_document();
        let original = doc.database.entry(id).unwrap();
        let fields = original.fields.clone();
        let history = original.history.clone();
        let modification = original.times.last_modification;
        let staged = stage(
            &doc,
            VaultMutation::MoveEntry {
                id: &id.uuid().to_string(),
                group: &right.uuid().to_string(),
            },
        )
        .unwrap();
        assert_eq!(doc.database.entry(id).unwrap().parent().id(), left);
        let reopened = doc
            .session_key
            .as_ref()
            .unwrap()
            .decode(&staged.encrypted)
            .unwrap();
        let moved = reopened.database.entry(id).unwrap();
        assert_eq!(moved.parent().id(), right);
        assert_eq!(moved.previous_parent().unwrap().id(), left);
        assert!(moved.fields == fields);
        let expected = history.as_ref().unwrap().get_entries();
        let actual = moved.history.as_ref().unwrap().get_entries();
        assert_eq!(actual.len(), expected.len());
        for (a, b) in actual.iter().zip(expected) {
            // Parent is implicit in KDBX history XML, not a historical field.
            assert!(a.fields == b.fields && a.times == b.times);
        }
        assert_eq!(moved.times.last_modification, modification);
        assert!(moved.times.location_changed.is_some());
        let staged = stage(
            &doc,
            VaultMutation::MoveGroup {
                id: &left.uuid().to_string(),
                parent: &right.uuid().to_string(),
            },
        )
        .unwrap();
        let reopened = doc
            .session_key
            .as_ref()
            .unwrap()
            .decode(&staged.encrypted)
            .unwrap();
        assert_eq!(
            reopened
                .database
                .group(left)
                .unwrap()
                .parent()
                .unwrap()
                .id(),
            right
        );
        assert_eq!(
            reopened
                .database
                .group(left)
                .unwrap()
                .previous_parent()
                .unwrap()
                .id(),
            doc.database.root().id()
        );
        assert_eq!(
            reopened
                .database
                .group(child)
                .unwrap()
                .parent()
                .unwrap()
                .id(),
            left
        );
        assert_eq!(reopened.database.entry(id).unwrap().parent().id(), left);
    }
    #[test]
    fn root_cycles_missing_and_unchanged_moves_fail_without_mutating_source() {
        let (doc, left, right, child, entry) = movement_document();
        let root = doc.database.root().id();
        for (id, target) in [(root, right), (left, left), (left, child), (left, root)] {
            assert!(
                stage(
                    &doc,
                    VaultMutation::MoveGroup {
                        id: &id.uuid().to_string(),
                        parent: &target.uuid().to_string()
                    }
                )
                .is_err()
            );
        }
        assert!(
            stage(
                &doc,
                VaultMutation::MoveEntry {
                    id: &entry.uuid().to_string(),
                    group: &left.uuid().to_string()
                }
            )
            .is_err()
        );
        assert!(
            stage(
                &doc,
                VaultMutation::MoveEntry {
                    id: "missing",
                    group: &right.uuid().to_string()
                }
            )
            .is_err()
        );
        assert_eq!(
            doc.database.group(left).unwrap().parent().unwrap().id(),
            root
        );
        assert_eq!(doc.database.entry(entry).unwrap().parent().id(), left);
    }

    #[test]
    fn ordinary_moves_cannot_enter_or_leave_the_recycle_tree() {
        let (mut doc, left, right, child, entry) = movement_document();
        let root = doc.database.root().id();
        let right_id = right.uuid().to_string();
        let child_id = child.uuid().to_string();
        let entry_id = entry.uuid().to_string();
        let operations = [
            VaultMutation::MoveEntry {
                id: &entry_id,
                group: &right_id,
            },
            VaultMutation::MoveGroup {
                id: &child_id,
                parent: &right_id,
            },
        ];
        for bin in [left, right] {
            doc.database.meta.recyclebin_uuid = Some(bin.uuid());
            doc.database.meta.recyclebin_enabled = Some(false);
            for operation in operations {
                assert!(matches!(
                    stage(&doc, operation),
                    Err(CoreError::InvalidArgument)
                ));
                assert!(matches!(
                    stage(
                        &doc,
                        VaultMutation::Batch {
                            operations: std::slice::from_ref(&operation),
                        },
                    ),
                    Err(CoreError::InvalidArgument)
                ));
            }
            assert_eq!(doc.database.entry(entry).unwrap().parent().id(), left);
            assert_eq!(
                doc.database.group(child).unwrap().parent().unwrap().id(),
                left
            );
            assert_eq!(
                doc.database.group(right).unwrap().parent().unwrap().id(),
                root
            );
        }
    }

    #[test]
    fn single_and_batch_tag_additions_respect_existing_entry_limits() {
        let by_count = (0..64).map(|index| format!("tag-{index}")).collect::<Vec<_>>();
        let by_bytes = (0..16).map(|index| format!("{index:02}{}", "a".repeat(125))).collect::<Vec<_>>();
        for existing in [by_count, by_bytes] {
            let (mut doc, _, _, _, entry) = movement_document();
            doc.database.entry_mut(entry).unwrap().tags = existing.clone();
            let id = entry.uuid().to_string();
            let addition = ["next".to_owned()];
            let add = VaultMutation::AddTags { id: &id, tags: &addition };
            for operation in [add, VaultMutation::Batch { operations: std::slice::from_ref(&add) }] {
                assert!(matches!(stage(&doc, operation), Err(CoreError::ResourceLimit)));
            }
            assert_eq!(doc.database.entry(entry).unwrap().tags, existing);
            let remove = VaultMutation::RemoveTags { id: &id, tags: &existing[..1] };
            assert!(stage(&doc, remove).is_ok());
        }
    }

    #[test]
    fn ordinary_edits_cannot_modify_recycled_content() {
        let (mut doc, bin, _, nested, entry) = movement_document();
        doc.database.meta.recyclebin_uuid = Some(bin.uuid());
        doc.database.meta.recyclebin_enabled = Some(false);
        let entry_id = entry.uuid().to_string();
        let bin_id = bin.uuid().to_string();
        let nested_id = nested.uuid().to_string();
        let tags = ["synthetic".to_owned()];
        let add_tag = VaultMutation::AddTags {
            id: &entry_id,
            tags: &tags,
        };
        for mutation in [
            VaultMutation::RenameGroup {
                id: &bin_id,
                name: "untouched",
            },
            VaultMutation::RenameGroup {
                id: &nested_id,
                name: "untouched",
            },
            VaultMutation::AddAttachment {
                id: &entry_id,
                name: "synthetic.bin",
                data: b"fixture",
                revision: 0,
            },
            add_tag,
            VaultMutation::Batch {
                operations: std::slice::from_ref(&add_tag),
            },
        ] {
            assert!(matches!(
                stage(&doc, mutation),
                Err(CoreError::InvalidArgument)
            ));
        }
        let fields = [FieldEdit {
            name: fields::TITLE.into(),
            value: "untouched".into(),
            protected: None,
            remove: false,
        }];
        assert!(matches!(
            doc.stage_edit(&entry_id, &fields),
            Err(CoreError::InvalidArgument)
        ));
        assert!(matches!(
            doc.edit_title(&entry_id, "untouched"),
            Err(CoreError::InvalidArgument)
        ));
        assert_eq!(
            doc.selected_entry(&entry_id).unwrap().get(fields::TITLE),
            Some("synthetic move")
        );
    }

    #[test]
    fn structure_clone_prepays_growth_and_refuses_original_budget_exhaustion() {
        let database = document();
        let bytes = session_codec::encode(&database).unwrap();
        let pool = std::sync::Arc::new(resident::Budget::new(256 * 1024, 256 * 1024));
        let mut document = decode_document_with_budget(
            &bytes,
            UnlockCredentials {
                password: Some("synthetic-structure-only"),
                keyfile: None,
            },
            pool.clone(),
        )
        .unwrap();
        document.session_key = Some(
            session_codec::SessionKey::new(&UnlockCredentials {
                password: Some("synthetic-structure-only"),
                keyfile: None,
            })
            .unwrap(),
        );
        let blocker = pool
            .reserve(256 * 1024 - document._resident.charged())
            .unwrap();
        assert!(matches!(
            stage(
                &document,
                VaultMutation::CreateGroup {
                    parent: None,
                    name: "synthetic"
                }
            ),
            Err(CoreError::ResourceLimit)
        ));
        drop(blocker);
        assert_eq!(groups(&document, 0, 100).unwrap().0, 1);
        assert!(
            stage(
                &document,
                VaultMutation::CreateGroup {
                    parent: None,
                    name: "synthetic"
                }
            )
            .is_ok()
        );
    }
}
