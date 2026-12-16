pub(crate) mod attachment;
pub(crate) mod autotype;
pub(crate) mod color;
pub(crate) mod custom_data;
pub(crate) mod entry;
pub(crate) mod group;
pub(crate) mod history;
pub(crate) mod icon;
pub(crate) mod meta;
mod resource_charge;
#[cfg(feature = "save_kdbx4")]
mod structural;
pub(crate) mod times;
pub(crate) mod value;

use std::collections::{HashMap, HashSet};

pub use attachment::{Attachment, AttachmentId, AttachmentMut, AttachmentRef};
pub use autotype::{AutoType, AutoTypeAssociation, DataTransferObfuscation};
pub use color::{Color, ParseColorError};
pub use custom_data::{CustomDataItem, CustomDataValue};
pub use entry::{DestinationGroupNotFoundError, Entry, EntryId, EntryMut, EntryRef, EntryTrack};
pub use group::{
    DuplicateEntryIdError, DuplicateGroupIdError, Group, GroupId, GroupMut, GroupRef, GroupTrack,
    MoveGroupError,
};
pub use history::History;
pub use icon::{CustomIcon, CustomIconId, CustomIconMut, CustomIconNotFoundError, CustomIconRef, Icon};
pub use meta::{MemoryProtection, Meta};
pub use times::Times;
pub use value::Value;

use crate::config::DatabaseConfig;

use chrono::NaiveDateTime;
use uuid::Uuid;

/// A decrypted KeePass database
#[derive(Debug, Clone, PartialEq, Eq)]
#[cfg_attr(feature = "serialization", derive(serde::Serialize))]
pub struct Database {
    /// Configuration settings of the database such as encryption and compression algorithms
    pub config: DatabaseConfig,

    /// Metadata of the KeePass database
    pub meta: Meta,

    /// Root node of the KeePass database
    pub(crate) root: GroupId,

    /// All attachments in the database, stored in a flat HashMap
    pub(crate) attachments: HashMap<AttachmentId, Attachment>,

    /// All custom icons in the database, stored in a flat HashMap
    pub(crate) custom_icons: HashMap<CustomIconId, CustomIcon>,

    /// All entries in the database, stored in a flat HashMap
    pub(crate) entries: HashMap<EntryId, Entry>,

    /// All groups in the database, stored in a flat HashMap
    pub(crate) groups: HashMap<GroupId, Group>,

    /// References to previously-deleted objects and their deletion times.
    pub deleted_objects: HashMap<Uuid, Option<NaiveDateTime>>,
}

impl Database {
    /// Create a new database with a single root group and no entries, groups, or attachments.
    ///
    /// The root group will be assigned a new random UUID.
    #[allow(clippy::new_without_default)]
    pub fn new() -> Self {
        Self::new_with_root_id(GroupId::new())
    }

    /// Create a new database with the given configuration and a single root group.
    ///
    /// The root group will be assigned a new random UUID.
    pub fn with_config(config: DatabaseConfig) -> Self {
        Self::with_data(config, GroupId::new())
    }

    /// Create a new database with the given group UUID
    pub fn new_with_root_id(root_id: GroupId) -> Self {
        let root = Group::with_id(root_id, None);

        let mut groups = HashMap::new();
        groups.insert(root_id, root);

        Database {
            config: DatabaseConfig::default(),
            meta: Meta::default(),
            root: root_id,
            attachments: HashMap::new(),
            custom_icons: HashMap::new(),
            entries: HashMap::new(),
            groups,
            deleted_objects: HashMap::new(),
        }
    }

    pub(crate) fn with_data(config: DatabaseConfig, root_id: GroupId) -> Self {
        let root = Group::with_id(root_id, None);

        let mut groups = HashMap::new();
        groups.insert(root_id, root);

        Database {
            config,
            meta: Meta::default(),
            root: root_id,
            attachments: HashMap::new(),
            custom_icons: HashMap::new(),
            entries: HashMap::new(),
            groups,
            deleted_objects: HashMap::new(),
        }
    }

    /// Get an immutable reference to the root group of the database.
    pub fn root(&self) -> GroupRef<'_> {
        GroupRef::new(self, self.root)
    }

    /// Get a mutable reference to the root group of the database.
    pub fn root_mut(&mut self) -> GroupMut<'_> {
        GroupMut::new(self, self.root)
    }

    /// Get an immutable reference to the recycle bin group, if it exists
    pub fn recycle_bin(&self) -> Option<GroupRef<'_>> {
        let recyclebin_id = self.meta.recyclebin_uuid.map(GroupId::from_uuid)?;
        self.group(recyclebin_id)
    }

    /// Get a mutable reference to the recycle bin group, if it exists
    pub fn recycle_bin_mut(&mut self) -> Option<GroupMut<'_>> {
        let recyclebin_id = self.meta.recyclebin_uuid.map(GroupId::from_uuid)?;
        self.group_mut(recyclebin_id)
    }

    /// The IDs of every attachment that any version of an entry refers to,
    /// its current version and its history alike.
    pub(crate) fn entry_attachment_ids(&self, entry_id: EntryId) -> Vec<AttachmentId> {
        let Some(entry) = self.entries.get(&entry_id) else {
            return Vec::new();
        };
        let mut ids: Vec<AttachmentId> = entry.attachments.values().copied().collect();
        if let Some(history) = &entry.history {
            for version in &history.entries {
                ids.extend(version.attachments.values().copied());
            }
        }
        ids.sort_by_key(|id| id.id());
        ids.dedup();
        ids
    }

    /// Bring one entry's back-references on the given attachments in line
    /// with what the versions of that entry refer to now, and remove any of
    /// those attachments that nothing refers to any more.
    ///
    /// The references are read from the entry itself rather than adjusted one
    /// by one, so they stay right however the entry's history has shifted.
    pub(crate) fn sync_attachment_refs(
        &mut self,
        entry_id: EntryId,
        attachment_ids: impl IntoIterator<Item = AttachmentId>,
    ) {
        let mut refs: HashSet<(AttachmentId, Option<usize>)> = HashSet::new();
        if let Some(entry) = self.entries.get(&entry_id) {
            refs.extend(entry.attachments.values().map(|&id| (id, None)));
            if let Some(history) = &entry.history {
                for (index, version) in history.entries.iter().enumerate() {
                    refs.extend(version.attachments.values().map(|&id| (id, Some(index))));
                }
            }
        }

        for attachment_id in attachment_ids {
            let Some(attachment) = self.attachments.get_mut(&attachment_id) else {
                continue;
            };
            attachment.entries.retain(|&(id, _)| id != entry_id);
            attachment.entries.extend(
                refs.iter()
                    .filter(|&&(id, _)| id == attachment_id)
                    .map(|&(_, history_index)| (entry_id, history_index)),
            );
            if attachment.entries.is_empty() {
                self.attachments.remove(&attachment_id);
            }
        }
    }

    /// True when the attachment IDs are exactly 0..n, as a file stores them.
    #[cfg(feature = "save_kdbx4")]
    pub(crate) fn has_dense_attachment_ids(&self) -> bool {
        (0..self.attachments.len()).all(|i| self.attachments.contains_key(&AttachmentId::new(i)))
    }

    /// A copy of the database whose attachment IDs run 0..n in their current
    /// order, with every reference to them (entries and their history)
    /// updated. Removing an attachment leaves a gap in the IDs, while a file
    /// refers to attachments by their position in the inner header: without
    /// this, every attachment after the gap would be read back as the next
    /// one's data.
    #[cfg(feature = "save_kdbx4")]
    pub(crate) fn with_dense_attachment_ids(&self) -> Database {
        let mut ids: Vec<AttachmentId> = self.attachments.keys().copied().collect();
        ids.sort_by_key(|id| id.id());
        let renumbered: HashMap<AttachmentId, AttachmentId> = ids
            .iter()
            .enumerate()
            .map(|(i, id)| (*id, AttachmentId::new(i)))
            .collect();
        let new_id = |id: &AttachmentId| renumbered.get(id).copied().unwrap_or(*id);

        let mut db = self.clone();
        db.attachments = self
            .attachments
            .values()
            .map(|attachment| {
                let mut attachment = attachment.clone();
                attachment.id = new_id(&attachment.id);
                (attachment.id, attachment)
            })
            .collect();
        for entry in db.entries.values_mut() {
            for id in entry.attachments.values_mut() {
                *id = new_id(id);
            }
            if let Some(history) = entry.history.as_mut() {
                for version in history.entries.iter_mut() {
                    for id in version.attachments.values_mut() {
                        *id = new_id(id);
                    }
                }
            }
        }
        db
    }

    /// Rebuilds each attachment's references from the entries and their
    /// history as they are now, and removes the attachments that nothing
    /// refers to any more. Returns how many were removed.
    ///
    /// Replacing an entry's history directly (to trim it, say) leaves the
    /// attachments only the dropped versions used in the database, where
    /// saving would still write them, and leaves references to history
    /// positions that no longer hold the same version. This puts both right.
    pub fn remove_unused_attachments(&mut self) -> usize {
        for attachment in self.attachments.values_mut() {
            attachment.entries.clear();
        }
        for entry in self.entries.values() {
            let versions = entry.history.iter().flat_map(|h| h.entries.iter().enumerate());
            let uses = std::iter::once((None, entry))
                .chain(versions.map(|(i, version)| (Some(i), version)))
                .flat_map(|(index, version)| version.attachments.values().map(move |id| (index, *id)));
            for (index, id) in uses {
                if let Some(attachment) = self.attachments.get_mut(&id) {
                    attachment.entries.insert((entry.id, index));
                }
            }
        }
        let before = self.attachments.len();
        self.attachments
            .retain(|_, attachment| !attachment.entries.is_empty());
        before - self.attachments.len()
    }

    /// Get the number of attachments in the database
    pub fn num_attachments(&self) -> usize {
        self.attachments.len()
    }

    /// Get the number of custom icons in the database
    pub fn num_custom_icons(&self) -> usize {
        self.custom_icons.len()
    }

    /// Get the number of entries in the database
    pub fn num_entries(&self) -> usize {
        self.entries.len()
    }

    /// Get the number of groups in the database, including the root group and the recycle bin (if it exists)
    pub fn num_groups(&self) -> usize {
        self.groups.len()
    }

    /// Iterate over all attachments with immutable access.
    pub fn iter_all_attachments(&self) -> impl Iterator<Item = AttachmentRef<'_>> + '_ {
        self.attachments
            .keys()
            .map(move |id| AttachmentRef::new(self, *id))
    }

    /// Iterate over all attachments with mutable access. The provided closure is
    /// called for each `AttachmentMut` and borrows are limited to the closure body.
    pub fn foreach_attachment_mut<F>(&mut self, mut f: F)
    where
        F: FnMut(AttachmentMut<'_>),
    {
        let ids: Vec<AttachmentId> = self.attachments.keys().copied().collect();
        for id in ids {
            f(AttachmentMut::new(self, id));
        }
    }

    /// Iterate over all entries with immutable access.
    pub fn iter_all_entries(&self) -> impl Iterator<Item = EntryRef<'_>> + '_ {
        self.entries.keys().map(move |id| EntryRef::new(self, *id))
    }

    /// Iterate over all entries with mutable access. The provided closure is
    /// called for each `EntryMut` and borrows are limited to the closure body.
    pub fn foreach_entry_mut<F>(&mut self, mut f: F)
    where
        F: FnMut(EntryMut<'_>),
    {
        let ids: Vec<EntryId> = self.entries.keys().copied().collect();
        for id in ids {
            f(EntryMut::new(self, id));
        }
    }

    /// Iterate over all custom icons with immutable access.
    pub fn iter_all_custom_icons(&self) -> impl Iterator<Item = CustomIconRef<'_>> + '_ {
        self.custom_icons
            .keys()
            .map(move |id| CustomIconRef::new(self, *id))
    }

    /// Iterate over all custom icons with mutable access. The provided closure is
    /// called for each `CustomIconMut` and borrows are limited to the closure body.
    pub fn foreach_custom_icon_mut<F>(&mut self, mut f: F)
    where
        F: FnMut(CustomIconMut<'_>),
    {
        let ids: Vec<CustomIconId> = self.custom_icons.keys().copied().collect();
        for id in ids {
            f(CustomIconMut::new(self, id));
        }
    }

    /// Iterate over all groups with immutable access. This includes the root group and the recycle
    /// bin (if it exists).
    pub fn iter_all_groups(&self) -> impl Iterator<Item = GroupRef<'_>> + '_ {
        self.groups.keys().map(move |id| GroupRef::new(self, *id))
    }

    /// Iterate over all groups with mutable access. The provided closure is
    /// called for each `GroupMut` and borrows are limited to the closure body.
    pub fn foreach_group_mut<F>(&mut self, mut f: F)
    where
        F: FnMut(GroupMut<'_>),
    {
        let ids: Vec<GroupId> = self.groups.keys().copied().collect();
        for id in ids {
            f(GroupMut::new(self, id));
        }
    }

    /// Get an immutable reference to the attachment with the given ID, if it exists
    pub fn attachment(&self, id: AttachmentId) -> Option<AttachmentRef<'_>> {
        self.attachments
            .contains_key(&id)
            .then(move || AttachmentRef::new(self, id))
    }

    /// Get a mutable reference to the attachment with the given ID, if it exists
    pub fn attachment_mut(&mut self, id: AttachmentId) -> Option<AttachmentMut<'_>> {
        self.attachments
            .contains_key(&id)
            .then(move || AttachmentMut::new(self, id))
    }

    /// Get an immutable reference to the custom icon with the given ID, if it exists
    pub fn custom_icon(&self, id: CustomIconId) -> Option<CustomIconRef<'_>> {
        self.custom_icons
            .contains_key(&id)
            .then(move || CustomIconRef::new(self, id))
    }

    /// Get a mutable reference to the custom icon with the given ID, if it exists
    pub fn custom_icon_mut(&mut self, id: CustomIconId) -> Option<CustomIconMut<'_>> {
        self.custom_icons
            .contains_key(&id)
            .then(move || CustomIconMut::new(self, id))
    }

    /// Get an immutable reference to the entry with the given ID, if it exists
    pub fn entry(&self, id: EntryId) -> Option<EntryRef<'_>> {
        self.entries
            .contains_key(&id)
            .then(move || EntryRef::new(self, id))
    }

    /// Get a mutable reference to the entry with the given ID, if it exists
    pub fn entry_mut(&mut self, id: EntryId) -> Option<EntryMut<'_>> {
        self.entries
            .contains_key(&id)
            .then(move || EntryMut::new(self, id))
    }

    /// Get an immutable reference to the group with the given ID, if it exists
    pub fn group(&self, id: GroupId) -> Option<GroupRef<'_>> {
        self.groups
            .contains_key(&id)
            .then(move || GroupRef::new(self, id))
    }

    /// Get a mutable reference to the group with the given ID, if it exists
    pub fn group_mut(&mut self, id: GroupId) -> Option<GroupMut<'_>> {
        self.groups
            .contains_key(&id)
            .then(move || GroupMut::new(self, id))
    }
}

#[cfg(all(test, feature = "save_kdbx4"))]
mod keeva_history_prune_tests {
    use super::*;

    #[test]
    fn keeva_draft_attachment_edits_keep_one_snapshot_and_rebuild_old_references() {
        let mut db = Database::new();
        let id = db.root_mut().add_entry().id();
        let old = db.entry_mut(id).unwrap().add_attachment("old", Value::unprotected(vec![7])).id();
        let previous = db.entries[&id].clone();
        db.entries.get_mut(&id).unwrap().history.get_or_insert_default().append_entry(previous);
        db.attachments.get_mut(&old).unwrap().entries.clear();
        assert!(!db.edit_entry_attachments_without_history(id, &["missing"], &[("new", &[1])]));
        assert!(db.entry(id).unwrap().attachment_data_by_name("new").is_none());
        assert!(db.edit_entry_attachments_without_history(id, &["old"], &[("old", &[9]), ("empty", &[])]));
        assert_eq!(db.entries[&id].history.as_ref().unwrap().get_entries().len(), 1);
        assert!(db.attachments[&old].entries.contains(&(id, Some(0))));
        assert!(!db.attachments[&old].entries.contains(&(id, None)));
        assert_eq!(db.entry(id).unwrap().attachment_data_by_name("old").unwrap().get(), &[9]);
        assert_eq!(db.entry(id).unwrap().historical(0).unwrap().attachment_data_by_name("old").unwrap().get(), &[7]);
    }

    #[test]
    fn trimming_history_removes_only_newly_orphaned_binaries() {
        let mut db = Database::new();
        let id = db.root_mut().add_entry().id();
        let binary = db.entry_mut(id).unwrap().add_attachment("old", Value::unprotected(vec![7])).id();
        let shared = db.root_mut().add_entry().id();
        db.entries.get_mut(&shared).unwrap().attachments.insert("shared".into(), binary);
        assert!(db.change_entry_attachment(id, "old", None));
        assert!(db.prune_entry_history_oldest(id, 1));
        assert!(db.attachment(binary).is_some());
        assert!(db.entry(id).unwrap().history.as_ref().unwrap().get_entries().is_empty());
        assert_eq!(db.attachments[&binary].entries.len(), 1);

        let isolated = db.root_mut().add_entry().id();
        let orphan = db.entry_mut(isolated).unwrap().add_attachment("orphan", Value::unprotected(vec![8])).id();
        assert!(db.change_entry_attachment(isolated, "orphan", None));
        // A parsed database may have empty derived reverse-reference sets.
        db.attachments.get_mut(&orphan).unwrap().entries.clear();
        assert!(db.prune_entry_history_oldest(isolated, 1));
        assert!(db.attachment(orphan).is_none());
        assert!(db.attachment(binary).is_some());
    }
    #[test]
    fn batch_prune_cleans_unreferenced_and_keeps_still_referenced_attachments() {
        let mut db = Database::new();
        let a = db.root_mut().add_entry().id();
        let b = db.root_mut().add_entry().id();
        let orphan = db.entry_mut(a).unwrap().add_attachment("orphan", Value::unprotected(vec![1])).id();
        let kept = db.entry_mut(b).unwrap().add_attachment("kept", Value::unprotected(vec![2])).id();
        assert!(db.change_entry_attachment(a, "orphan", None));
        // Entry b keeps `kept` in its current version after history is pruned.
        let snapshot = db.entries[&b].clone();
        db.entries.get_mut(&b).unwrap().history.get_or_insert_default().append_entry(snapshot);
        db.entries.get_mut(&a).unwrap().history.as_mut().unwrap().entries[0]
            .attachments.insert("kept".into(), kept);
        assert!(db.prune_entries_history_oldest(&[(a, 1), (b, 1)]));
        assert!(db.attachment(orphan).is_none());
        assert!(db.attachment(kept).is_some());
        assert!(db.attachments[&kept].entries.contains(&(b, None)));
        assert!(db.entry(a).unwrap().history.as_ref().unwrap().get_entries().is_empty());
        assert!(db.entry(b).unwrap().history.as_ref().unwrap().get_entries().is_empty());
        assert!(db.prune_entries_history_oldest(&[]));
        assert!(!db.prune_entries_history_oldest(&[(a, 5)]));
    }
    #[test]
    fn deleting_one_history_preserves_other_versions_and_unknown_resource_pool() {
        let mut db = Database::new();
        let id = db.root_mut().add_entry().id();
        let orphan = db.entry_mut(id).unwrap().add_attachment("orphan", Value::unprotected(vec![1])).id();
        let shared = db.entry_mut(id).unwrap().add_attachment("shared", Value::unprotected(vec![2])).id();
        let removed = db.entries[&id].clone();
        db.entries.get_mut(&id).unwrap().attachments.remove("orphan");
        let kept = db.entries[&id].clone();
        let history = db.entries.get_mut(&id).unwrap().history.get_or_insert_default();
        history.append_entry(kept.clone()); history.append_entry(removed); history.append_entry(kept);
        let other = db.root_mut().add_entry().id();
        db.entries.get_mut(&other).unwrap().attachments.insert("shared".into(), shared);
        let unknown = db.entry_mut(other).unwrap().add_attachment("unknown", Value::unprotected(vec![3])).id();
        db.entries.get_mut(&other).unwrap().attachments.remove("unknown");
        for attachment in db.attachments.values_mut() { attachment.entries.clear(); }
        let fields = db.entries[&id].fields.clone(); let times = db.entries[&id].times.clone();
        assert!(!db.remove_entry_history(id, usize::MAX));
        assert!(!db.remove_entry_history(id, 3));
        assert_eq!(db.entries[&id].history.as_ref().unwrap().get_entries().len(), 3);
        assert!(db.remove_entry_history(id, 1));
        assert_eq!(db.entries[&id].history.as_ref().unwrap().get_entries().len(), 2);
        assert!(db.entries[&id].fields == fields, "current fields changed"); assert!(db.entries[&id].times == times, "current times changed");
        assert!(db.attachment(orphan).is_none());
        assert!(db.attachment(unknown).is_some());
        assert!(db.attachments[&shared].entries.contains(&(id, None)));
        assert!(db.attachments[&shared].entries.contains(&(id, Some(0))));
        assert!(db.attachments[&shared].entries.contains(&(id, Some(1))));
        assert!(db.attachments[&shared].entries.contains(&(other, None)));
    }

}

impl Database {
    /// Opt-in permanent deletion with tombstones and one pass over reference
    /// owners. Returns false for missing entries. Callers prepay working memory.
    pub fn delete_entry_permanently(&mut self, id: EntryId) -> bool {
        if !self.entries.contains_key(&id) {
            return false;
        }
        self.delete_objects([id].iter().copied().collect(), Default::default());
        true
    }

    /// Delete a complete subtree, including history/attachment ownership.
    /// The root group and missing identifiers are refused without changes.
    pub fn delete_group_permanently(&mut self, id: GroupId) -> bool {
        self.delete_group_objects(id, false)
    }

    /// Delete the contents of a group while retaining its identity and metadata.
    /// The root and missing identifiers are refused without changes.
    pub fn delete_group_contents_permanently(&mut self, id: GroupId) -> bool {
        self.delete_group_objects(id, true)
    }

    fn delete_group_objects(&mut self, id: GroupId, contents_only: bool) -> bool {
        if id == self.root || !self.groups.contains_key(&id) {
            return false;
        }
        let mut groups = std::collections::HashSet::new();
        let mut entries = std::collections::HashSet::new();
        let mut stack = vec![id];
        while let Some(next) = stack.pop() {
            if !groups.insert(next) {
                continue;
            }
            if let Some(group) = self.groups.get(&next) {
                stack.extend(group.groups.iter().copied());
                entries.extend(group.entries.iter().copied());
            }
        }
        if contents_only {
            groups.remove(&id);
        }
        self.delete_objects(entries, groups);
        true
    }

    fn delete_objects(
        &mut self,
        entries: std::collections::HashSet<EntryId>,
        groups: std::collections::HashSet<GroupId>,
    ) {
        let now = Some(Times::now());
        for id in &entries {
            self.deleted_objects.insert(id.uuid(), now);
        }
        for id in &groups {
            self.deleted_objects.insert(id.uuid(), now);
        }
        fn attachment_ids(entry: &Entry, result: &mut std::collections::HashSet<AttachmentId>) {
            result.extend(entry.attachments.values().copied());
            if let Some(history) = &entry.history {
                for version in &history.entries { attachment_ids(version, result); }
            }
        }
        // Parsed databases can lack derived binary back-reference sets. Use
        // actual current/history references, never trust that cache for deletion.
        let mut affected = std::collections::HashSet::new();
        for id in &entries {
            if let Some(entry) = self.entries.get(id) { attachment_ids(entry, &mut affected); }
        }
        self.entries.retain(|id, _| !entries.contains(id));
        self.groups.retain(|id, _| !groups.contains(id));
        let mut surviving = std::collections::HashSet::new();
        for entry in self.entries.values() { attachment_ids(entry, &mut surviving); }
        // Remove only binaries orphaned by this operation. Preserve preexisting
        // unreferenced pool members and shared current/history attachments.
        self.attachments.retain(|id, attachment| {
            attachment.entries.retain(|(entry, _)| !entries.contains(entry));
            !affected.contains(id) || surviving.contains(id)
        });
        for icon in self.custom_icons.values_mut() {
            icon.entries.retain(|(id, _)| !entries.contains(id));
            icon.groups.retain(|id| !groups.contains(id));
        }
        for group in self.groups.values_mut() {
            group.groups.retain(|id| !groups.contains(id));
            group.entries.retain(|id| !entries.contains(id));
            if group
                .last_top_visible_entry
                .is_some_and(|id| entries.contains(&id))
            {
                group.last_top_visible_entry = None;
            }
            if group
                .previous_parent_group
                .is_some_and(|id| groups.contains(&id))
            {
                group.previous_parent_group = None;
            }
        }
        fn clear_previous(entry: &mut Entry, groups: &std::collections::HashSet<GroupId>) {
            if entry
                .previous_parent_group
                .is_some_and(|id| groups.contains(&id))
            {
                entry.previous_parent_group = None;
            }
            if let Some(history) = &mut entry.history {
                for version in &mut history.entries {
                    clear_previous(version, groups);
                }
            }
        }
        for entry in self.entries.values_mut() {
            clear_previous(entry, &groups);
        }
        let removed = |uuid: Option<Uuid>| {
            uuid.is_some_and(|uuid| groups.contains(&GroupId::from_uuid(uuid)))
        };
        if removed(self.meta.recyclebin_uuid) {
            self.meta.recyclebin_uuid = None;
            self.meta.recyclebin_changed = now;
        }
        if removed(self.meta.entry_templates_group) {
            self.meta.entry_templates_group = None;
            self.meta.entry_templates_group_changed = now;
        }
        if removed(self.meta.last_selected_group) {
            self.meta.last_selected_group = None;
        }
        if removed(self.meta.last_top_visible_group) {
            self.meta.last_top_visible_group = None;
        }
    }
}

#[cfg(test)]
mod keeva_deletion_tests {
    use super::*;
    #[test]
    fn keeva_bulk_delete_preserves_survivors_clears_references_and_records_every_tombstone() {
        let mut db = Database::new();
        let root = db.root().id();
        let deleted = db.group_mut(root).unwrap().add_group().id();
        let child = db.group_mut(deleted).unwrap().add_group().id();
        let victim = db.group_mut(child).unwrap().add_entry().id();
        let survivor_group = db.group_mut(deleted).unwrap().add_group().id();
        db.group_mut(survivor_group).unwrap().move_to(root).unwrap();
        let survivor = db.group_mut(deleted).unwrap().add_entry().id();
        db.entry_mut(survivor).unwrap().move_to(root).unwrap();
        db.entry_mut(survivor)
            .unwrap()
            .track_changes()
            .set_protected("Password", "synthetic only");
        db.meta.last_selected_group = Some(child.uuid());
        db.meta.entry_templates_group = Some(child.uuid());
        db.entry_mut(victim)
            .unwrap()
            .add_attachment("synthetic orphan", Value::Unprotected(vec![1, 2, 3]));
        assert!(db.delete_group_permanently(deleted));
        assert!(
            db.group(deleted).is_none() && db.group(child).is_none() && db.entry(victim).is_none()
        );
        assert_eq!(db.attachments.len(), 0);
        assert_eq!(db.deleted_objects.len(), 3);
        assert!(db.deleted_objects.contains_key(&victim.uuid()));
        assert!(db.entry(survivor).unwrap().previous_parent().is_none());
        assert!(db
            .group(survivor_group)
            .unwrap()
            .previous_parent()
            .is_none());
        assert!(db.entries[&survivor]
            .history
            .as_ref()
            .unwrap()
            .entries
            .iter()
            .all(|e| e.previous_parent_group.is_none()));
        assert!(db.meta.last_selected_group.is_none() && db.meta.entry_templates_group.is_none());
        assert!(!db.delete_group_permanently(root));
        assert!(db.entry(survivor).unwrap().fields.contains_key("Password"));
    }
    #[test]
    fn keeva_empty_group_keeps_container_and_shared_history_binary_owners() {
        let mut db = Database::new();
        let root = db.root().id();
        let bin = db.group_mut(root).unwrap().add_group().id();
        let victim = db.group_mut(bin).unwrap().add_entry().id();
        let survivor = db.group_mut(root).unwrap().add_entry().id();
        let binary = db
            .entry_mut(victim)
            .unwrap()
            .add_attachment("shared", Value::Unprotected(vec![7]))
            .id();
        // Internal fixture records a shared historical owner using existing IDs.
        db.entries
            .get_mut(&survivor)
            .unwrap()
            .attachments
            .insert("shared".into(), binary);
        db.attachments
            .get_mut(&binary)
            .unwrap()
            .entries
            .insert((survivor, None));
        db.entry_mut(survivor)
            .unwrap()
            .track_changes()
            .set_unprotected("Title", "synthetic only");
        db.meta.recyclebin_uuid = Some(bin.uuid());
        // Match parsed DTOs whose derived back-reference sets may be empty.
        for attachment in db.attachments.values_mut() { attachment.entries.clear(); }
        assert!(db.delete_group_contents_permanently(bin));
        assert!(db.group(bin).is_some());
        assert_eq!(db.meta.recyclebin_uuid, Some(bin.uuid()));
        assert!(db.attachment(binary).is_some());
        assert!(db.delete_entry_permanently(survivor));
        assert!(db.attachment(binary).is_none());
        assert_eq!(db.deleted_objects.len(), 2);
        assert!(!db.deleted_objects.contains_key(&bin.uuid()));
    }
}

impl Database {
    /// Restore one historic snapshot, append the former current snapshot, keep
    /// identity/location and touch modification/access clocks as a new action.
    /// Caller prepays history_restore_allocation_charge before invoking this.
    #[cfg(feature = "save_kdbx4")]
    pub fn restore_entry_history(&mut self, id: EntryId, index: usize) -> bool {
        let selected = match self
            .entries
            .get(&id)
            .and_then(|e| e.history.as_ref())
            .and_then(|h| h.entries.get(index))
        {
            Some(entry) if entry.id == id && entry.history.is_none() => entry,
            _ => return false,
        };
        let usage = match selected.times.usage_count.unwrap_or(0).checked_add(1) {
            Some(value) => value,
            None => return false,
        };
        let mut restored = selected.clone();
        let current = match self.entries.get_mut(&id) {
            Some(entry) => entry,
            None => return false,
        };
        let history = current.history.take();
        let previous = current.clone();
        restored.parent = current.parent;
        restored.previous_parent_group = current.previous_parent_group;
        restored.times.location_changed = current.times.location_changed;
        let now = Some(Times::now());
        restored.times.last_modification = now;
        restored.times.last_access = now;
        restored.times.usage_count = Some(usage);
        restored.history = history;
        restored
            .history
            .get_or_insert_default()
            .append_entry(previous);
        self.entries.insert(id, restored);
        self.rebuild_entry_resource_references(id);
        true
    }

    #[cfg(feature = "save_kdbx4")]
    fn rebuild_entry_resource_references(&mut self, id: EntryId) {
        for attachment in self.attachments.values_mut() {
            attachment.entries.retain(|(entry, _)| *entry != id);
        }
        for icon in self.custom_icons.values_mut() {
            icon.entries.retain(|(entry, _)| *entry != id);
        }
        if let Some(entry) = self.entries.get(&id) {
            let versions = std::iter::once((None, entry)).chain(
                entry
                    .history
                    .iter()
                    .flat_map(|h| h.entries.iter().enumerate())
                    .map(|(i, e)| (Some(i), e)),
            );
            for (index, version) in versions {
                for attachment in version.attachments.values() {
                    if let Some(binary) = self.attachments.get_mut(attachment) {
                        binary.entries.insert((id, index));
                    }
                }
                if let Some(Icon::Custom(icon)) = version.icon {
                    if let Some(icon) = self.custom_icons.get_mut(&icon) {
                        icon.entries.insert((id, index));
                    }
                }
            }
        }
    }
    /// Drop the oldest snapshots after the adapter applies KDBX history limits.
    /// Rebuild derived references and remove only binaries orphaned by this trim.
    #[cfg(feature = "save_kdbx4")]
    pub fn prune_entry_history_oldest(&mut self, id: EntryId, count: usize) -> bool {
        self.remove_entry_history_range(id, 0..count)
    }
    /// Remove exactly one history version. Adds no current snapshot, does not
    /// prune other history, and preserves unknown/unreferenced resource pools.
    #[cfg(feature = "save_kdbx4")]
    pub fn remove_entry_history(&mut self, id: EntryId, index: usize) -> bool {
        let Some(end) = index.checked_add(1) else { return false };
        self.remove_entry_history_range(id, index..end)
    }
    #[cfg(feature = "save_kdbx4")]
    fn remove_entry_history_range(&mut self, id: EntryId, range: std::ops::Range<usize>) -> bool {
        let mut affected = std::collections::HashSet::new();
        if !self.drain_entry_history_range(id, range, &mut affected) { return false; }
        self.refresh_affected_attachments(&affected);
        true
    }
    /// Prune the oldest `count` snapshots of each listed entry with one pass over
    /// all entries. Stops at the first invalid item; earlier items stay pruned.
    #[cfg(feature = "save_kdbx4")]
    pub fn prune_entries_history_oldest(&mut self, items: &[(EntryId, usize)]) -> bool {
        let mut affected = std::collections::HashSet::new();
        let mut ok = true;
        for &(id, count) in items {
            if !self.drain_entry_history_range(id, 0..count, &mut affected) { ok = false; break; }
        }
        self.refresh_affected_attachments(&affected);
        ok
    }
    /// Drain one history range and rebuild that entry's references. Collects the
    /// attachments the range referenced; the caller finishes with `refresh_affected_attachments`.
    #[cfg(feature = "save_kdbx4")]
    fn drain_entry_history_range(
        &mut self,
        id: EntryId,
        range: std::ops::Range<usize>,
        affected: &mut std::collections::HashSet<AttachmentId>,
    ) -> bool {
        let Some(entry) = self.entries.get_mut(&id) else { return false };
        let Some(history) = entry.history.as_mut() else { return range.is_empty() && range.start == 0 };
        if range.start > range.end || range.end > history.entries.len() { return false; }
        if range.is_empty() { return true; }
        affected.extend(history.entries[range.clone()]
            .iter().flat_map(|entry| entry.attachments.values().copied()));
        history.entries.drain(range);
        self.rebuild_entry_resource_references(id);
        true
    }
    #[cfg(feature = "save_kdbx4")]
    fn refresh_affected_attachments(&mut self, affected: &std::collections::HashSet<AttachmentId>) {
        if affected.is_empty() { return; }
        for binary in affected {
            if let Some(value) = self.attachments.get_mut(binary) { value.entries.clear(); }
        }
        for (entry_id, entry) in &self.entries {
            let versions = std::iter::once((None, entry)).chain(entry.history.iter()
                .flat_map(|history| history.entries.iter().enumerate())
                .map(|(index, version)| (Some(index), version)));
            for (index, version) in versions {
                for binary in version.attachments.values() {
                    if affected.contains(binary) {
                        if let Some(value) = self.attachments.get_mut(binary) {
                            value.entries.insert((*entry_id, index));
                        }
                    }
                }
            }
        }
        self.attachments.retain(|id, value| !affected.contains(id) || !value.entries.is_empty());
    }
    /// Apply one adapter-owned draft after its caller snapshots the entry once.
    /// Caller prepays binary/map/reference growth; this method adds no history.
    /// Validate all names first and retain binaries referenced by prior history.
    #[cfg(feature = "save_kdbx4")]
    pub fn edit_entry_attachments_without_history(
        &mut self,
        id: EntryId,
        removals: &[&str],
        additions: &[(&str, &[u8])],
    ) -> bool {
        let Some(entry) = self.entries.get(&id) else { return false; };
        if removals.iter().enumerate().any(|(index, name)|
            !entry.attachments.contains_key(*name) || removals[..index].contains(name))
            || additions.iter().enumerate().any(|(index, (name, _))|
                additions[..index].iter().any(|(previous, _)| previous == name)
                || (entry.attachments.contains_key(*name) && !removals.contains(name))) {
            return false;
        }
        let entry = self.entries.get_mut(&id).expect("validated entry");
        for name in removals { entry.attachments.remove(*name); }
        for (name, data) in additions {
            self.entry_mut(id).expect("validated entry")
                .add_attachment(*name, Value::protected(data.to_vec()));
        }
        self.rebuild_entry_resource_references(id);
        true
    }
    /// Caller prepays the snapshot, input binary, bucket growth and ref rebuild.
    /// Existing binary pool contents remain referenced by the new history record.
    #[cfg(feature = "save_kdbx4")]
    pub fn change_entry_attachment(
        &mut self,
        id: EntryId,
        name: &str,
        data: Option<&[u8]>,
    ) -> bool {
        let current = match self.entries.get_mut(&id) {
            Some(entry) => entry,
            None => return false,
        };
        if current.attachments.contains_key(name) == data.is_some() {
            return false;
        }
        let history = current.history.take();
        let previous = current.clone();
        current.history = history;
        current
            .history
            .get_or_insert_default()
            .append_entry(previous);
        current.times.last_modification = Some(Times::now());
        if let Some(data) = data {
            self.entry_mut(id)
                .expect("validated entry")
                .add_attachment(name, Value::protected(data.to_vec()));
        } else {
            // Do not call upstream removal: parsed reverse sets can be empty and
            // the binary must survive in the just-appended historic snapshot.
            self.entries
                .get_mut(&id)
                .expect("validated entry")
                .attachments
                .remove(name);
        }
        self.rebuild_entry_resource_references(id);
        true
    }
}
