//! KDBX history retention shared by draft and library settings candidates.
use keepass::{
    Database,
    db::{CustomDataValue, EntryId, EntryRef},
};

use super::WriteError;

pub(crate) struct HistoryLimits {
    items: Option<usize>,
    bytes: Option<usize>,
}

impl HistoryLimits {
    pub(crate) fn read(database: &Database) -> Result<Self, WriteError> {
        Self::from_raw(
            database.meta.history_max_items,
            database.meta.history_max_size,
        )
    }

    pub(super) fn from_raw(items: Option<isize>, bytes: Option<isize>) -> Result<Self, WriteError> {
        fn limit(value: Option<isize>) -> Result<Option<usize>, WriteError> {
            match value {
                None | Some(-1) => Ok(None),
                Some(n) => usize::try_from(n).map(Some).map_err(|_| WriteError::Edit),
            }
        }
        Ok(Self {
            items: limit(items)?,
            bytes: limit(bytes)?,
        })
    }

    #[cfg(test)]
    pub(super) fn tighter_than(&self, existing: &Self) -> bool {
        let tighter = |target: Option<usize>, current: Option<usize>| {
            target.is_some_and(|target| current.is_none_or(|current| target < current))
        };
        tighter(self.items, existing.items) || tighter(self.bytes, existing.bytes)
    }

    pub(crate) fn trim(&self, database: &mut Database, id: EntryId) -> Result<(), WriteError> {
        let entry = database.entry(id).ok_or(WriteError::Edit)?;
        let remove = self.removal_count(&entry)?;
        if !database.prune_entry_history_oldest(id, remove) {
            return Err(WriteError::Edit);
        }
        Ok(())
    }

    pub(super) fn removal_count(&self, entry: &EntryRef<'_>) -> Result<usize, WriteError> {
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
        Ok(count - kept)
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
