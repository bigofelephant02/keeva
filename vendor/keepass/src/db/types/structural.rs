//! Narrow structural primitives used by the adapter's witnessed inverse commands.
//! No undo stack, transport policy, or saved database snapshots live here.
use super::*;
use sha2::{Digest, Sha256};
use std::collections::HashSet;

struct Fingerprint(Sha256);
impl Fingerprint {
    fn new(domain: &[u8]) -> Self {
        let mut result = Self(Sha256::new());
        result.bytes(domain);
        result
    }
    fn bytes(&mut self, value: &[u8]) {
        self.0.update((value.len() as u64).to_le_bytes());
        self.0.update(value);
    }
    fn text(&mut self, value: &str) {
        self.bytes(value.as_bytes());
    }
    fn optional_text(&mut self, value: Option<&str>) {
        self.bytes(&[u8::from(value.is_some())]);
        if let Some(value) = value {
            self.text(value);
        }
    }
    fn boolean(&mut self, value: Option<bool>) {
        self.bytes(&[match value {
            None => 0,
            Some(false) => 1,
            Some(true) => 2,
        }]);
    }
    fn date(&mut self, value: Option<chrono::NaiveDateTime>) {
        self.bytes(&[u8::from(value.is_some())]);
        if let Some(value) = value {
            self.bytes(&value.and_utc().timestamp().to_le_bytes());
        }
    }
    fn tags(&mut self, values: &[String]) {
        self.bytes(&(values.len() as u64).to_le_bytes());
        for value in values {
            self.text(value);
        }
    }
    fn custom(&mut self, values: &HashMap<String, CustomDataItem>) {
        let mut keys: Vec<_> = values.keys().collect();
        keys.sort_unstable();
        self.bytes(&(keys.len() as u64).to_le_bytes());
        for key in keys {
            self.text(key);
            let item = &values[key];
            self.date(item.last_modification_time);
            match &item.value {
                None => self.bytes(&[0]),
                Some(CustomDataValue::String(value)) => {
                    self.bytes(&[1]);
                    self.text(value);
                }
                Some(CustomDataValue::Binary(value)) => {
                    self.bytes(&[2]);
                    self.bytes(value);
                }
            }
        }
    }
    fn icon(&mut self, db: &Database, value: Option<&Icon>, fallback: Option<usize>) -> Option<()> {
        match value {
            None => self.bytes(&[0]),
            Some(Icon::BuiltIn(index)) => {
                self.bytes(&[1]);
                self.bytes(&(*index as u64).to_le_bytes());
            }
            Some(Icon::Custom(id)) => {
                self.bytes(&[2]);
                self.bytes(id.uuid().as_bytes());
                let icon = db.custom_icons.get(id)?;
                self.optional_text(icon.name.as_deref());
                self.date(icon.last_modification_time);
                self.bytes(&icon.data);
            }
        }
        self.bytes(&[u8::from(fallback.is_some())]);
        if let Some(value) = fallback {
            self.bytes(&(value as u64).to_le_bytes());
        }
        Some(())
    }
    fn color(&mut self, value: Option<&Color>) {
        self.bytes(&[u8::from(value.is_some())]);
        if let Some(value) = value {
            self.bytes(&[value.r, value.g, value.b]);
        }
    }
    fn finish(self) -> [u8; 32] {
        self.0.finalize().into()
    }
}

impl Database {
    /// Restore the recorded previous parent of a node returned to the recycle bin.
    pub fn restore_entry_previous_parent(&mut self, id: EntryId, previous: Option<GroupId>) {
        let previous = previous.filter(|parent| self.groups.contains_key(parent));
        if let Some(entry) = self.entries.get_mut(&id) {
            entry.previous_parent_group = previous;
        }
    }

    /// Group counterpart of restoring the previous parent for a recycled entry.
    pub fn restore_group_previous_parent(&mut self, id: GroupId, previous: Option<GroupId>) {
        let previous = previous.filter(|parent| self.groups.contains_key(parent));
        if let Some(group) = self.groups.get_mut(&id) {
            group.previous_parent_group = previous;
        }
    }

    /// Digest only the exact current copyable payload. History, identity,
    /// parent/previous-parent and volatile audit times deliberately do not enter
    /// the receipt; expiry policy, private icon fallback and resource bytes do.
    pub fn current_entry_payload_digest(&self, id: EntryId) -> Option<[u8; 32]> {
        let entry = self.entries.get(&id)?;
        let mut out = Fingerprint::new(b"keeplune-current-entry-v1");
        let mut keys: Vec<_> = entry.fields.keys().collect();
        keys.sort_unstable();
        out.bytes(&(keys.len() as u64).to_le_bytes());
        for key in keys {
            let value = &entry.fields[key];
            out.text(key);
            out.boolean(Some(value.is_protected()));
            out.text(value.get());
        }
        out.tags(&entry.tags);
        out.custom(&entry.custom_data);
        out.icon(self, entry.icon.as_ref(), entry.custom_icon_fallback)?;
        out.color(entry.foreground_color.as_ref());
        out.color(entry.background_color.as_ref());
        out.optional_text(entry.override_url.as_deref());
        out.boolean(Some(entry.quality_check));
        out.date(Some(entry.times.expiry));
        out.boolean(entry.times.expires);
        out.boolean(Some(entry.autotype.is_some()));
        if let Some(autotype) = &entry.autotype {
            out.boolean(Some(autotype.enabled));
            out.optional_text(autotype.default_sequence.as_deref());
            out.bytes(&[match &autotype.data_transfer_obfuscation {
                DataTransferObfuscation::None => 0,
                DataTransferObfuscation::UseClipboard => 1,
            }]);
            out.bytes(&(autotype.associations.len() as u64).to_le_bytes());
            for association in &autotype.associations {
                out.text(&association.window);
                out.text(&association.sequence);
            }
        }
        let mut names: Vec<_> = entry.attachments.keys().collect();
        names.sort_unstable();
        out.bytes(&(names.len() as u64).to_le_bytes());
        for name in names {
            let attachment = self.attachments.get(&entry.attachments[name])?;
            out.text(name);
            out.boolean(Some(attachment.data.is_protected()));
            out.bytes(attachment.data.get());
        }
        Some(out.finish())
    }

    /// An empty created group's payload witness excludes audit/position and
    /// children. Callers must independently require that both child sets are empty.
    pub fn current_group_payload_digest(&self, id: GroupId) -> Option<[u8; 32]> {
        let group = self.groups.get(&id)?;
        let mut out = Fingerprint::new(b"keeplune-current-group-v1");
        out.text(&group.name);
        out.optional_text(group.notes.as_deref());
        out.tags(&group.tags);
        out.custom(&group.custom_data);
        out.icon(self, group.icon.as_ref(), group.custom_icon_fallback)?;
        out.date(Some(group.times.expiry));
        out.boolean(group.times.expires);
        out.boolean(Some(group.is_expanded));
        out.optional_text(group.default_autotype_sequence.as_deref());
        out.boolean(group.enable_autotype);
        out.boolean(group.enable_searching);
        out.bytes(&[u8::from(group.last_top_visible_entry.is_some())]);
        if let Some(entry) = group.last_top_visible_entry {
            out.bytes(entry.uuid().as_bytes());
        }
        Some(out.finish())
    }

    /// Precisely clone current content without transiently cloning secret history.
    /// The exhaustive Entry pattern makes future fields an explicit copy decision.
    /// Caller supplies a globally fresh UUID and prepays allocations.
    pub fn copy_current_entry_with_id(
        &mut self,
        source: EntryId,
        parent: GroupId,
        id: EntryId,
    ) -> bool {
        if self.entries.contains_key(&id)
            || self.groups.contains_key(&GroupId::from_uuid(id.uuid()))
            || self.deleted_objects.contains_key(&id.uuid())
            || !self.groups.contains_key(&parent)
        {
            return false;
        }
        let Some(source) = self.entries.get(&source) else {
            return false;
        };
        let Entry {
            id: _,
            parent: _,
            fields,
            autotype,
            tags,
            times,
            custom_data,
            icon,
            custom_icon_fallback,
            foreground_color,
            background_color,
            override_url,
            quality_check,
            attachments,
            previous_parent_group: _,
            history: _,
        } = source;
        let mut fresh = Times::new();
        fresh.expiry = times.expiry;
        fresh.expires = times.expires;
        let copy = Entry {
            id,
            parent,
            fields: fields.clone(),
            autotype: autotype.clone(),
            tags: tags.clone(),
            times: fresh,
            custom_data: custom_data.clone(),
            icon: icon.clone(),
            custom_icon_fallback: *custom_icon_fallback,
            foreground_color: foreground_color.clone(),
            background_color: background_color.clone(),
            override_url: override_url.clone(),
            quality_check: *quality_check,
            attachments: attachments.clone(),
            previous_parent_group: None,
            history: None,
        };
        self.entries.insert(id, copy);
        if let Some(group) = self.groups.get_mut(&parent) {
            group.entries.insert(id);
        }
        self.rebuild_entry_resource_references(id);
        true
    }

    /// Relocate a set atomically after validating every parent/slot. Slots are
    /// absolute entry indexes; all targets are detached before ascending insertion.
    pub fn place_entries_exact(
        &mut self,
        placements: &[(EntryId, GroupId, usize)],
        newly_created: &[EntryId],
    ) -> bool {
        let mut targets = HashSet::new();
        for &(id, parent, _) in placements {
            if !targets.insert(id)
                || !self.entries.contains_key(&id)
                || !self.groups.contains_key(&parent)
            {
                return false;
            }
        }
        let mut ordered = placements.to_vec();
        ordered.sort_by_key(|&(id, parent, slot)| (parent.uuid(), slot, id.uuid()));
        if ordered
            .windows(2)
            .any(|w| w[0].1 == w[1].1 && w[0].2 == w[1].2)
        {
            return false;
        }
        let mut inserted = std::collections::HashMap::new();
        for &(_, parent, slot) in &ordered {
            let Some(group) = self.groups.get(&parent) else {
                return false;
            };
            let remaining = group
                .entries
                .iter()
                .filter(|id| !targets.contains(id))
                .count();
            let count = inserted.entry(parent).or_insert(0usize);
            if slot > remaining + *count {
                return false;
            }
            *count += 1;
        }
        for &(id, _, _) in &ordered {
            let Some(entry) = self.entries.get(&id) else {
                return false;
            };
            if let Some(group) = self.groups.get_mut(&entry.parent) {
                group.entries.shift_remove(&id);
            }
        }
        for (id, parent, slot) in ordered {
            let Some(entry) = self.entries.get_mut(&id) else {
                return false;
            };
            if !newly_created.contains(&id) {
                entry.previous_parent_group = Some(entry.parent);
                entry.times.location_changed = Some(Times::now());
            }
            entry.parent = parent;
            if let Some(group) = self.groups.get_mut(&parent) {
                group.entries.shift_insert(slot, id);
            }
        }
        true
    }

    /// Group counterpart. The effective recycle bin is excluded from logical
    /// positions; cycle checks use the final simultaneous parent graph.
    pub fn place_groups_exact(
        &mut self,
        placements: &[(GroupId, GroupId, usize)],
        excluded: Option<GroupId>,
        newly_created: &[GroupId],
    ) -> bool {
        let mut targets = HashSet::new();
        for &(id, parent, _) in placements {
            if id == self.root
                || Some(id) == excluded
                || !targets.insert(id)
                || !self.groups.contains_key(&id)
                || !self.groups.contains_key(&parent)
            {
                return false;
            }
        }
        for &(id, parent, _) in placements {
            let mut current = Some(parent);
            let mut count = 0;
            while let Some(next) = current {
                if next == id || count >= self.groups.len() {
                    return false;
                }
                count += 1;
                current = placements
                    .iter()
                    .find(|p| p.0 == next)
                    .map(|p| p.1)
                    .or_else(|| self.groups.get(&next).and_then(|g| g.parent));
            }
        }
        let mut ordered = placements.to_vec();
        ordered.sort_by_key(|&(id, parent, slot)| (parent.uuid(), slot, id.uuid()));
        if ordered
            .windows(2)
            .any(|w| w[0].1 == w[1].1 && w[0].2 == w[1].2)
        {
            return false;
        }
        let mut inserted = std::collections::HashMap::new();
        for &(_, parent, slot) in &ordered {
            let Some(group) = self.groups.get(&parent) else {
                return false;
            };
            let remaining = group
                .groups
                .iter()
                .filter(|id| !targets.contains(id) && Some(**id) != excluded)
                .count();
            let count = inserted.entry(parent).or_insert(0usize);
            if slot > remaining + *count {
                return false;
            }
            *count += 1;
        }
        for &(id, _, _) in &ordered {
            let old = self.groups.get(&id).and_then(|g| g.parent);
            if let Some(old) = old.and_then(|p| self.groups.get_mut(&p)) {
                old.groups.shift_remove(&id);
            }
        }
        for (id, parent, slot) in ordered {
            let Some(group) = self.groups.get_mut(&id) else {
                return false;
            };
            if !newly_created.contains(&id) {
                group.previous_parent_group = group.parent;
                group.times.location_changed = Some(Times::now());
            }
            group.parent = Some(parent);
            let Some(parent) = self.groups.get_mut(&parent) else {
                return false;
            };
            let physical = parent
                .groups
                .iter()
                .enumerate()
                .filter(|(_, id)| Some(**id) != excluded)
                .nth(slot)
                .map_or(parent.groups.len(), |(index, _)| index);
            parent.groups.shift_insert(physical, id);
        }
        true
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn keeplune_exact_current_copy_preserves_private_icon_fallback_and_shared_history_resources() {
        let mut db = Database::new();
        let root = db.root;
        let source = db.root_mut().add_entry().id();
        let icon = db
            .entry_mut(source)
            .unwrap()
            .set_icon_custom_new(vec![1, 2, 3])
            .id();
        db.entries.get_mut(&source).unwrap().custom_icon_fallback = Some(23);
        let binary = db
            .entry_mut(source)
            .unwrap()
            .add_attachment("shared", Value::protected(vec![1, 0, 255]))
            .id();
        db.entry_mut(source)
            .unwrap()
            .set_protected("secret", "synthetic-only");
        let snapshot = db.entries[&source].clone();
        db.entries
            .get_mut(&source)
            .unwrap()
            .history
            .get_or_insert_default()
            .append_entry(snapshot);
        let target = EntryId::new();
        assert!(db.copy_current_entry_with_id(source, root, target));
        assert!(db.entries[&target].icon == Some(Icon::Custom(icon)));
        assert!(db.entries[&target].custom_icon_fallback == Some(23));
        assert!(db.entries[&target].history.is_none());
        assert!(db.current_entry_payload_digest(source) == db.current_entry_payload_digest(target));
        assert!(db.attachments[&binary].entries.contains(&(target, None)));
        // A removed copy may own audit-history-only resources; drop only its
        // newly orphaned payload, keeping shared source and unknown pool data.
        let unique = db
            .entry_mut(target)
            .unwrap()
            .add_attachment("unique", Value::unprotected(vec![42]))
            .id();
        let audit = db.entries[&target].clone();
        db.entries
            .get_mut(&target)
            .unwrap()
            .history
            .get_or_insert_default()
            .append_entry(audit);
        db.entries
            .get_mut(&target)
            .unwrap()
            .attachments
            .remove("unique");
        let unknown = db
            .entry_mut(source)
            .unwrap()
            .add_attachment("unknown", Value::unprotected(vec![77]))
            .id();
        db.entries
            .get_mut(&source)
            .unwrap()
            .attachments
            .remove("unknown");
        assert!(db.delete_entry_permanently(target));
        assert!(db.attachments.contains_key(&binary));
        assert!(!db.attachments.contains_key(&unique));
        assert!(db.attachments.contains_key(&unknown));
        assert!(
            db.entries[&source]
                .history
                .as_ref()
                .unwrap()
                .get_entries()
                .len()
                == 1
        );
        assert!(db.current_entry_payload_digest(source).is_some());
    }
    #[test]
    fn keeplune_exact_placements_preflight_slots_cycles_and_leave_failure_unchanged() {
        let mut db = Database::new();
        let root = db.root;
        let left = db.root_mut().add_group().id();
        let right = db.root_mut().add_group().id();
        let child = db.group_mut(left).unwrap().add_group().id();
        let one = db.group_mut(left).unwrap().add_entry().id();
        let two = db.group_mut(left).unwrap().add_entry().id();
        let three = db.group_mut(left).unwrap().add_entry().id();
        let before = db.clone();
        assert!(!db.place_entries_exact(&[(one, right, 1)], &[]));
        assert!(db == before);
        assert!(!db.place_groups_exact(&[(left, child, 0)], None, &[]));
        assert!(db == before);
        assert!(!db.place_entries_exact(&[(one, right, 0), (three, right, 0)], &[]));
        assert!(db == before);
        assert!(db.place_entries_exact(&[(one, right, 0), (three, right, 1)], &[]));
        assert!(db.place_entries_exact(&[(three, left, 2), (one, left, 0)], &[]));
        assert!(db.groups[&left].entry_ids().collect::<Vec<_>>() == [one, two, three]);
        assert!(db.entries[&one].previous_parent_group == Some(right));
        let copy = EntryId::new();
        assert!(db.copy_current_entry_with_id(one, left, copy));
        assert!(db.place_entries_exact(&[(copy, left, 1)], &[copy]));
        assert!(db.entries[&copy].previous_parent_group.is_none());
        assert!(db.groups[&root].group_ids().collect::<Vec<_>>() == [left, right]);
    }
    #[test]
    fn keeplune_payload_witness_excludes_audit_history_but_checks_protection_expiry_and_binary_bytes()
     {
        let mut db = Database::new();
        let id = db.root_mut().add_entry().id();
        db.entry_mut(id)
            .unwrap()
            .set_protected("secret", "synthetic-only");
        let initial = db.current_entry_payload_digest(id).unwrap();
        let snapshot = db.entries[&id].clone();
        let entry = db.entries.get_mut(&id).unwrap();
        entry.history.get_or_insert_default().append_entry(snapshot);
        entry.times.last_modification = Some(Times::epoch());
        entry.times.location_changed = Some(Times::epoch());
        assert!(db.current_entry_payload_digest(id) == Some(initial));
        db.entries.get_mut(&id).unwrap().times.expires = Some(true);
        assert!(db.current_entry_payload_digest(id) != Some(initial));
        db.entries.get_mut(&id).unwrap().times.expires = Some(false);
        db.entry_mut(id)
            .unwrap()
            .set_unprotected("secret", "synthetic-only");
        assert!(db.current_entry_payload_digest(id) != Some(initial));
        db.entry_mut(id)
            .unwrap()
            .set_protected("secret", "synthetic-only");
        assert!(db.current_entry_payload_digest(id) == Some(initial));
        db.entry_mut(id)
            .unwrap()
            .add_attachment("new", Value::unprotected(vec![2]));
        assert!(db.current_entry_payload_digest(id) != Some(initial));
    }
}
