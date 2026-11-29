//! Exercises draft candidate preparation without exposing a publish command.
use keepass::db::{CustomDataValue, Entry, EntryId, EntryRef, Times, Value, fields};

use super::{model::reserved, *};
use crate::kdbx::{MAX_DATABASE_BYTES, MAX_PARSE_BYTES, writer::*};

#[derive(Debug, PartialEq, Eq)]
enum CandidateError {
    Draft(Error),
    NoChanges,
    Write(WriteError),
}

impl From<Error> for CandidateError {
    fn from(error: Error) -> Self {
        Self::Draft(error)
    }
}

impl From<WriteError> for CandidateError {
    fn from(error: WriteError) -> Self {
        Self::Write(error)
    }
}

impl Core {
    fn prepare_draft_candidate(
        &self,
        session: &str,
        revision: &Revision,
        identity: &FileIdentity,
        encrypted: &[u8],
    ) -> Result<PreparedCandidate, CandidateError> {
        if encrypted.len() > MAX_DATABASE_BYTES {
            return Err(WriteError::ResourceLimit.into());
        }
        let base: [u8; 32] = Sha256::digest(encrypted).into();
        let (binding, form, digest, key_file) = self.with(|state| {
            let unlocked = authorized(state.unlocked.as_ref(), session)?;
            let (auth, index) = state.drafts.check(unlocked, revision)?;
            let record = &state.drafts.sealed[index];
            if record.binding.version != revision.version {
                return Err(Error::StaleRevision.into());
            }
            if *identity != auth.identity || base != auth.base {
                return Err(Error::BaseChanged.into());
            }
            if !record.binding.dirty {
                return Err(CandidateError::NoChanges);
            }
            let payload = record.open(auth)?;
            if payload.form.title_required() {
                return Err(Error::TitleRequired.into());
            }
            Ok((
                record.binding.clone(),
                payload.form,
                unlocked.digest.clone(),
                auth.key_file.clone(),
            ))
        })?;

        // Preparation may reauthenticate and re-encrypt. Arm no write here, and
        // release the state lock so a system lock can revoke these results.
        let source =
            CertifiedSource::open(encrypted, &digest, key_file.as_ref().map(|k| k.as_str()))?;
        drop((digest, key_file));
        let candidate = source.prepare(|database| apply(database, &binding, &form))?;
        self.with(|state| {
            let unlocked = authorized(state.unlocked.as_ref(), session)?;
            let (_, index) = state.drafts.check(unlocked, revision)?;
            if state.drafts.sealed[index].binding.version != revision.version {
                return Err(Error::StaleRevision.into());
            }
            Ok(candidate)
        })
    }
}

fn apply(database: &mut Database, binding: &Binding, form: &Form) -> Result<(), WriteError> {
    let group = GroupId::from_uuid(form.group);
    if !editable_group(database, form.group) {
        return Err(WriteError::Edit);
    }
    let Some(uuid) = binding.entry else {
        let template = form.template.ok_or(WriteError::Edit)?;
        let mut parent = database.group_mut(group).ok_or(WriteError::Edit)?;
        // Retry of this exact new draft prepares the same object identifier.
        let mut entry = parent
            .add_entry_with_id(EntryId::from_uuid(binding.draft))
            .map_err(|_| WriteError::Edit)?;
        set_form(&mut entry, form);
        entry.set_unprotected("Keeplune.Type", template.key());
        return Ok(());
    };
    let id = EntryId::from_uuid(uuid);
    let entry = database.entry(id).ok_or(WriteError::Edit)?;
    let previous_parent = entry.parent().id();
    if !editable_group(database, previous_parent.uuid()) {
        return Err(WriteError::Edit);
    }

    let projected_bytes = encode(form).map_err(|_| WriteError::ResourceLimit)?.len();
    let possible_growth = entry
        .field_edit_allocation_charge(projected_bytes, form.fields.len())
        .ok_or(WriteError::ResourceLimit)?;
    if database
        .heap_allocation_charge()
        .and_then(|bytes| bytes.checked_add(possible_growth))
        .is_none_or(|bytes| bytes > MAX_PARSE_BYTES)
    {
        return Err(WriteError::ResourceLimit);
    }

    let limits = HistoryLimits::read(database)?;
    let mut entry = database.entry_mut(id).ok_or(WriteError::Edit)?;
    let history = entry.history.take();
    let previous = (*entry).clone();
    entry.history = history;
    entry.history.get_or_insert_default().append_entry(previous);
    set_form(&mut entry, form);
    entry.times.last_modification = Some(Times::now());
    if previous_parent != group {
        entry.move_to(group).map_err(|_| WriteError::Edit)?;
        entry.times.location_changed = Some(Times::now());
    }
    limits.trim(database, id)
}

fn set_form(entry: &mut Entry, form: &Form) {
    entry.fields.retain(|name, _| {
        reserved(name) || form.fields.iter().any(|field| name == field.name.as_str())
    });
    for field in &form.fields {
        let name = field.name.as_str();
        let value = field.value.as_str();
        let unchanged = entry.fields.get(name).is_some_and(|stored| {
            stored.get() == value && stored.is_protected() == field.protected
        });
        if !unchanged {
            let value = if field.protected {
                Value::protected(value)
            } else {
                Value::unprotected(value)
            };
            entry.set(name, value);
        }
    }
    if !entry
        .tags
        .iter()
        .map(String::as_str)
        .eq(form.tags.iter().map(|tag| tag.as_str()))
    {
        entry.tags = form
            .tags
            .iter()
            .map(|tag| tag.as_str().to_owned())
            .collect();
    }
}

struct HistoryLimits {
    items: Option<usize>,
    bytes: Option<usize>,
}

impl HistoryLimits {
    fn read(database: &Database) -> Result<Self, WriteError> {
        fn limit(value: Option<isize>) -> Result<Option<usize>, WriteError> {
            match value {
                None | Some(-1) => Ok(None),
                Some(n) => usize::try_from(n).map(Some).map_err(|_| WriteError::Edit),
            }
        }
        Ok(Self {
            items: limit(database.meta.history_max_items)?,
            bytes: limit(database.meta.history_max_size)?,
        })
    }

    fn trim(&self, database: &mut Database, id: EntryId) -> Result<(), WriteError> {
        let entry = database.entry(id).ok_or(WriteError::Edit)?;
        let count = entry.history.as_ref().map_or(0, |h| h.get_entries().len());
        let mut kept = 0;
        let mut bytes = 0_usize;
        for i in (0..count).rev().take(self.items.unwrap_or(usize::MAX)) {
            if let Some(limit) = self.bytes {
                let version = entry.historical(i).ok_or(WriteError::Edit)?;
                bytes = bytes.saturating_add(snapshot_size(&version));
                if bytes > limit {
                    break;
                }
            }
            kept += 1;
        }
        if !database.prune_entry_history_oldest(id, count - kept) {
            return Err(WriteError::Edit);
        }
        Ok(())
    }
}

fn snapshot_size(entry: &EntryRef<'_>) -> usize {
    // Match the legacy KDBX history limits, using decoded resource sizes.
    let field_bytes = entry
        .fields
        .iter()
        .map(|(name, value)| name.len() + value.get().len());
    let custom_bytes = entry.custom_data.iter().map(|(name, item)| {
        name.len()
            + match &item.value {
                Some(CustomDataValue::String(value)) => value.len(),
                Some(CustomDataValue::Binary(value)) => value.len(),
                None => 0,
            }
    });
    let attachments = entry
        .attachments_named()
        .map(|(name, binary)| name.len() + binary.data.get().len());
    let tags = entry.tags.iter().map(String::len);
    let auto_type = entry.autotype.iter().flat_map(|auto| {
        auto.default_sequence.iter().map(String::len).chain(
            auto.associations
                .iter()
                .map(|association| association.window.len() + association.sequence.len()),
        )
    });
    field_bytes
        .chain(custom_bytes)
        .chain(attachments)
        .chain(tags)
        .chain(auto_type)
        .fold(
            128 + entry.tags.len().saturating_sub(1)
                + entry.override_url.as_ref().map_or(0, String::len),
            usize::saturating_add,
        )
}

#[cfg(test)]
mod tests;
