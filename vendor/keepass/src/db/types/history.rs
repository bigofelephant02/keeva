use crate::db::Entry;

/// An entry's history
#[derive(Debug, Default, Eq, PartialEq, Clone)]
#[cfg_attr(feature = "serialization", derive(serde::Serialize))]
pub struct History {
    pub(crate) entries: Vec<Entry>,
}

impl History {
    /// Add a new entry to the history
    pub fn add_entry(&mut self, mut entry: Entry) {
        // DISCUSS: should we make sure that the last modification time is not the same
        // or older than the entry at the top of the history?

        // Remove the history from the new history entry to avoid having
        // an exponential number of history entries.
        entry.history.take();

        self.entries.insert(0, entry);
    }

    /// Append a pre-edit snapshot in KeePass chronological order. Opt-in:
    /// existing add_entry callers retain their original prepend behavior.
    pub fn append_entry(&mut self, mut entry: Entry) {
        entry.history.take();
        self.entries.push(entry);
    }

    /// Remove the most recently appended snapshot for transactional rollback.
    /// Existing prepend APIs and their order are unchanged.
    pub fn pop_latest_entry(&mut self) -> Option<Entry> {
        self.entries.pop()
    }

    /// Get the history entries
    pub fn get_entries(&self) -> &Vec<Entry> {
        &self.entries
    }
}

#[cfg(test)]
mod keeplune_tests {
    use super::*;
    use crate::db::{fields, GroupId, Value};

    #[test]
    fn keeplune_append_keeps_chronology_without_nested_history() {
        let parent = GroupId::new();
        let mut first = Entry::new(parent);
        first
            .fields
            .insert(fields::TITLE.into(), Value::unprotected("first"));
        first.history = Some(History::default());
        let mut second = Entry::new(parent);
        second
            .fields
            .insert(fields::TITLE.into(), Value::unprotected("second"));
        let mut history = History::default();
        history.append_entry(first);
        history.append_entry(second);
        assert_eq!(history.get_entries().len(), 2);
        assert!(history.get_entries()[0]
            .fields
            .get(fields::TITLE)
            .is_some_and(|value| value.get() == "first"));
        assert!(history.get_entries()[1]
            .fields
            .get(fields::TITLE)
            .is_some_and(|value| value.get() == "second"));
        assert!(history
            .get_entries()
            .iter()
            .all(|entry| entry.history.is_none()));
        let latest = history.pop_latest_entry().unwrap();
        assert!(latest.get_title() == Some("second"));
        assert_eq!(history.get_entries().len(), 1);
        assert!(history.get_entries()[0].get_title() == Some("first"));
    }
}
