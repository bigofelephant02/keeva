//! Shared model edit implementation, no fixture credentials or platform state.
use super::*;

pub(super) fn checked_tags(tags: &[String]) -> Result<usize, CoreError> {
    if tags.len() > 64 {
        return Err(CoreError::ResourceLimit);
    }
    let mut total = 0usize;
    let mut seen = std::collections::BTreeSet::new();
    for tag in tags {
        if tag.is_empty()
            || tag.len() > 128
            || tag.contains(';')
            || tag.chars().any(char::is_control)
            || !seen.insert(tag.as_str())
        {
            return Err(CoreError::InvalidArgument);
        }
        total = total
            .checked_add(tag.len() + 1)
            .filter(|total| *total <= 2048)
            .ok_or(CoreError::ResourceLimit)?;
    }
    Ok(total)
}
pub(super) fn edit_title(
    document: &mut KdbxDocument,
    entry: &str,
    title: &str,
) -> Result<(), CoreError> {
    if title.len() > MAX_SUMMARY_FIELD_BYTES || entry.len() > 256 {
        return Err(CoreError::ResourceLimit);
    }
    let uuid = entry.parse().map_err(|_| CoreError::InvalidArgument)?;
    let position = document
        .order
        .binary_search_by_key(&uuid, |id| id.uuid())
        .map_err(|_| CoreError::NotFound)?;
    let entry_id = document.order[position];
    let scratch = history::prune_scratch_charge(&document.database, entry_id)?;
    let additional = document
        .database
        .entry(entry_id)
        .ok_or(CoreError::NotFound)?
        .title_edit_allocation_charge(title.len())
        .and_then(|n| n.checked_add(scratch))
        .ok_or(CoreError::ResourceLimit)?;
    document._resident.grow(additional)?;
    let mut entry = document
        .database
        .entry_mut(entry_id)
        .ok_or(CoreError::NotFound)?;
    let protected = entry
        .fields
        .get(fields::TITLE)
        .is_some_and(Value::is_protected);
    // Snapshot the current entry once without cloning its entire history. The
    // upstream track_changes API prepends; KeePass requires chronological append.
    let had_history = entry.history.is_some();
    let history = entry.history.take();
    let previous = (*entry).clone();
    entry.history = history;
    if protected {
        entry.set_protected(fields::TITLE, title);
    } else {
        entry.set_unprotected(fields::TITLE, title);
    }
    entry.times.last_modification = Some(keepass::db::Times::now());
    entry.history.get_or_insert_default().append_entry(previous);
    let mut failure = CoreError::Internal;
    if let Ok(actual) = document_charge(document)
        && actual <= document._resident.charged()
    {
        match history::enforce_limits(&mut document.database, entry_id) {
            Ok(()) => {
                // Retain the pre-trim charge conservatively until the next edit.
                document._resident.shrink(actual)?;
                return Ok(());
            }
            Err(error) => failure = error,
        }
    }
    // A charging-invariant failure must not leave an untracked user edit. Restore
    // the exact pre-edit fields/history before reporting failure to Core. The
    // conservative reservation also pays for retained vector capacity on undo.
    let mut entry = document
        .database
        .entry_mut(entry_id)
        .ok_or(CoreError::Internal)?;
    let mut previous = entry
        .history
        .as_mut()
        .and_then(|history| history.pop_latest_entry())
        .ok_or(CoreError::Internal)?;
    previous.history = if had_history {
        entry.history.take()
    } else {
        None
    };
    *entry = previous;
    document._resident.shrink(document_charge(document)?)?;
    Err(failure)
}

#[cfg(feature = "local-write")]
pub(super) fn stage_fields(
    document: &KdbxDocument,
    id: &str,
    changes: &[vault_domain::FieldEdit],
    destination: Option<&str>,
    tags: Option<&[String]>,
    remove_attachments: &[&str],
) -> Result<vault_application::StagedEdit, CoreError> {
    stage_entry(
        document,
        vault_domain::EntryEdit {
            id,
            fields: changes,
            group: destination,
            tags,
            remove_attachments,
            add_attachments: &[],
        },
    )
}

#[cfg(feature = "local-write")]
pub(super) fn stage_entry(
    document: &KdbxDocument,
    edit: vault_domain::EntryEdit<'_>,
) -> Result<vault_application::StagedEdit, CoreError> {
    let vault_domain::EntryEdit {
        id,
        fields: changes,
        group: destination,
        tags,
        remove_attachments,
        add_attachments,
    } = edit;
    if document.session_key.is_none() {
        return Err(CoreError::UnsupportedFormat);
    }
    if changes.len() > 256
        || (changes.is_empty()
            && destination.is_none()
            && tags.is_none()
            && remove_attachments.is_empty()
            && add_attachments.is_empty())
    {
        return Err(CoreError::InvalidArgument);
    }
    if let Some(tags) = tags {
        if tags.len() > 64 {
            return Err(CoreError::ResourceLimit);
        }
        let mut total = 0usize;
        let mut seen = std::collections::BTreeSet::new();
        for tag in tags {
            if tag.is_empty()
                || tag.len() > 128
                || tag.contains(';')
                || tag.chars().any(char::is_control)
                || !seen.insert(tag.as_str())
            {
                return Err(CoreError::InvalidArgument);
            }
            total = total
                .checked_add(tag.len() + 1)
                .filter(|total| *total <= 2048)
                .ok_or(CoreError::ResourceLimit)?;
        }
    }
    let mut names = std::collections::BTreeSet::new();
    let mut bytes = 0usize;
    for change in changes {
        if change.name.is_empty() || change.name.len() > 4096 || change.value.len() > 1024 * 1024 {
            return Err(CoreError::ResourceLimit);
        }
        if change.remove && (!change.value.is_empty() || change.protected.is_some()) {
            return Err(CoreError::InvalidArgument);
        }
        if !names.insert(change.name.as_str()) {
            return Err(CoreError::InvalidArgument);
        }
        bytes = bytes
            .checked_add(change.name.len())
            .and_then(|n| n.checked_add(change.value.len()))
            .filter(|n| *n <= 4 * 1024 * 1024)
            .ok_or(CoreError::ResourceLimit)?;
    }
    let uuid = id.parse().map_err(|_| CoreError::InvalidArgument)?;
    let position = document
        .order
        .binary_search_by_key(&uuid, |id| id.uuid())
        .map_err(|_| CoreError::NotFound)?;
    let entry_id = document.order[position];
    let entry = document
        .database
        .entry(entry_id)
        .ok_or(CoreError::NotFound)?;
    let added_charge = attachments::creation_charge(document, add_attachments)?;
    if !add_attachments.is_empty() {
        if recycle::is_recycled(&document.database, entry.parent().id()) {
            return Err(CoreError::InvalidArgument);
        }
        for attachment in add_attachments {
            if entry.attachment_data_by_name(attachment.name).is_some()
                && !remove_attachments.contains(&attachment.name)
            {
                return Err(CoreError::Conflict);
            }
        }
    }
    if changes.iter().any(|change| change.remove) {
        if recycle::is_recycled(&document.database, entry.parent().id()) {
            return Err(CoreError::InvalidArgument);
        }
        if changes
            .iter()
            .any(|change| change.remove && !entry.fields.contains_key(&change.name))
        {
            return Err(CoreError::NotFound);
        }
    }
    let additional_fields = changes
        .iter()
        .filter(|f| !f.remove && !entry.fields.contains_key(&f.name))
        .count();
    if entry.fields.len().saturating_add(additional_fields) > 256 {
        return Err(CoreError::ResourceLimit);
    }
    let destination = destination
        .map(|value| {
            let id = keepass::db::GroupId::from_uuid(
                value.parse().map_err(|_| CoreError::InvalidArgument)?,
            );
            if document
                .database
                .iter_all_groups()
                .all(|group| group.id() != id)
            {
                return Err(CoreError::NotFound);
            }
            if recycle::is_recycled(&document.database, id) {
                return Err(CoreError::InvalidArgument);
            }
            Ok(id)
        })
        .transpose()?;
    if destination.is_some() && recycle::is_recycled(&document.database, entry.parent().id()) {
        return Err(CoreError::InvalidArgument);
    }
    if !remove_attachments.is_empty() {
        if remove_attachments.len() > 1024
            || recycle::is_recycled(&document.database, entry.parent().id())
        {
            return Err(CoreError::InvalidArgument);
        }
        let mut seen = std::collections::BTreeSet::new();
        for name in remove_attachments {
            if name.is_empty()
                || name.len() > 255
                || name.contains('/')
                || name.contains('\\')
                || name.chars().any(char::is_control)
                || *name == "."
                || *name == ".."
                || !seen.insert(*name)
            {
                return Err(CoreError::InvalidArgument);
            }
            if entry.attachment_data_by_name(name).is_none() {
                return Err(CoreError::NotFound);
            }
        }
    }
    let attachment_bytes = remove_attachments.iter().try_fold(0usize, |total, name| {
        total
            .checked_add(name.len() + 1)
            .ok_or(CoreError::ResourceLimit)
    })?;
    let scratch = history::prune_scratch_charge(&document.database, entry_id)?;
    let references = if remove_attachments.is_empty() && add_attachments.is_empty() {
        0
    } else {
        entry
            .attachment_edit_allocation_charge(0, 0)
            .ok_or(CoreError::ResourceLimit)?
    };
    let additional = entry
        .field_edit_allocation_charge(bytes, changes.len())
        .and_then(|n| n.checked_add(scratch))
        .and_then(|n| n.checked_add(if destination.is_some() { 64 * 1024 } else { 0 }))
        .and_then(|n| n.checked_add(if tags.is_some() { 4096 } else { 0 }))
        .and_then(|n| n.checked_add(attachment_bytes * 8))
        .and_then(|n| n.checked_add(added_charge))
        .and_then(|n| n.checked_add(references))
        .ok_or(CoreError::ResourceLimit)?;
    // Pay the full model clone BEFORE cloning, in the original model's pool.
    // Original and staged model own distinct leases; no cancellation returns
    // credit while actual work or an older reader still owns either model.
    let mut lease = document._resident.fork()?;
    lease.grow(additional)?;
    let mut staged = KdbxDocument {
        authentication: authentication::Authentication::default(),
        database: document.database.clone(),
        session_key: document.session_key.as_ref().map(|key| key.fork_for_edit()),
        order: document.order.clone(),
        restrictions: document.restrictions.clone(),
        #[cfg(feature = "dev-fixtures")]
        fixture_mode: None,
        _resident: lease,
    };
    {
        let defaults = staged
            .database
            .meta
            .memory_protection
            .clone()
            .unwrap_or_default();
        let mut entry = staged
            .database
            .entry_mut(entry_id)
            .ok_or(CoreError::Internal)?;
        let history = entry.history.take();
        let previous = (*entry).clone();
        entry.history = history;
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
            if change.name == "Keeplune.Type" && !change.remove {
                if ![
                    "generic",
                    "login",
                    "secureNote",
                    "bankCard",
                    "identity",
                    "server",
                ]
                .contains(&change.value.as_str())
                    || change.protected == Some(true)
                {
                    return Err(CoreError::InvalidArgument);
                }
            }
            if change.remove {
                if entry.fields.remove(&change.name).is_none() {
                    return Err(CoreError::Internal);
                }
                continue;
            }
            let protected = change.name == fields::PASSWORD
                || change.protected.unwrap_or_else(|| {
                    entry
                        .fields
                        .get(&change.name)
                        .map(Value::is_protected)
                        .unwrap_or(match change.name.as_str() {
                            fields::TITLE => defaults.protect_title,
                            fields::USERNAME => defaults.protect_username,
                            fields::URL => defaults.protect_url,
                            fields::NOTES => defaults.protect_notes,
                            _ => false,
                        })
                });
            if protected {
                entry.set_protected(&change.name, &change.value);
            } else {
                entry.set_unprotected(&change.name, &change.value);
            }
        }
        entry.times.last_modification = Some(keepass::db::Times::now());
        entry.history.get_or_insert_default().append_entry(previous);
        if let Some(tags) = tags {
            entry.tags = tags.to_vec();
        }
    }
    if !remove_attachments.is_empty() || !add_attachments.is_empty() {
        let additions: Vec<_> = add_attachments
            .iter()
            .map(|attachment| (attachment.name, attachment.data))
            .collect();
        if !staged.database.edit_entry_attachments_without_history(
            entry_id,
            remove_attachments,
            &additions,
        ) {
            return Err(CoreError::Internal);
        }
        let mut entry = staged
            .database
            .entry_mut(entry_id)
            .ok_or(CoreError::Internal)?;
        entry.times.last_modification = Some(keepass::db::Times::now());
    }
    if let Some(target) = destination {
        let current = staged
            .database
            .entry(entry_id)
            .ok_or(CoreError::Internal)?
            .parent()
            .id();
        if current != target {
            let mut entry = staged
                .database
                .entry_mut(entry_id)
                .ok_or(CoreError::Internal)?;
            entry
                .move_to(target)
                .map_err(|_| CoreError::InvalidArgument)?;
            entry.times.location_changed = Some(keepass::db::Times::now());
        }
    }
    history::enforce_limits(&mut staged.database, entry_id)?;
    let actual = document_charge(&staged)?;
    if actual > staged._resident.charged() {
        return Err(CoreError::Internal);
    }
    staged._resident.shrink(actual)?;
    let encrypted = session_codec::encode(&staged)?;
    Ok(vault_application::StagedEdit {
        document: Box::new(staged),
        encrypted,
    })
}
