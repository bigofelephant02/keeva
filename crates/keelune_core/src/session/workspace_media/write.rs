//! One historical version selected in the current workspace snapshot.
use keepass::{Database, db::EntryId};

use crate::{
    kdbx::writer::WriteError,
    session::{Token, draft::editable_group, save},
};

use super::{Unlocked, resolve_version};

#[derive(Clone)]
pub(in crate::session) struct Deletion {
    pub snapshot: Token,
    pub entry: String,
    pub version: String,
    id: EntryId,
    index: usize,
}

impl Deletion {
    pub(in crate::session) fn new(
        vault: &Unlocked,
        entry: &str,
        version: &str,
    ) -> Result<Self, save::Error> {
        let (index, selected) =
            resolve_version(vault, entry, version).map_err(|_| save::Error::HistoryUnavailable)?;
        if !editable_group(&vault.database, selected.parent().id().uuid()) {
            return Err(save::Error::HistoryUnavailable);
        }
        Ok(Self {
            snapshot: vault.snapshot,
            entry: entry.to_owned(),
            version: version.to_owned(),
            id: selected.id(),
            index,
        })
    }

    pub(in crate::session) fn apply(&self, db: &mut Database) -> Result<(), WriteError> {
        if !db.remove_entry_history(self.id, self.index) {
            return Err(WriteError::Edit);
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests;
