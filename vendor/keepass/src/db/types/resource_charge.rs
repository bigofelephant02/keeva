//! Opt-in allocation charging for the pinned model layout. Not allocator RSS.
//! Strings/vectors charge capacity; hash/index containers include conservative
//! bucket/control/alignment allowance. No field contents are copied or emitted.
use super::*;
use crate::config::{DatabaseConfig, VariantDictionaryValue};
use std::{collections::HashMap, mem::size_of};

fn add(total: &mut usize, bytes: usize) -> Option<()> {
    *total = total.checked_add(bytes)?;
    Some(())
}
fn array<T>(capacity: usize) -> Option<usize> {
    capacity.checked_mul(size_of::<T>())
}
fn table<T>(capacity: usize) -> Option<usize> {
    // Capacity need not equal bucket count. Reserve twice the payload plus 32
    // bytes per reported slot for control bytes, padding and small-table slack.
    capacity.checked_mul(size_of::<T>().checked_mul(2)?.checked_add(32)?)
}
fn string(value: &Option<String>) -> usize {
    value.as_ref().map_or(0, String::capacity)
}
fn custom(items: &HashMap<String, CustomDataItem>) -> Option<usize> {
    let mut bytes = table::<(String, CustomDataItem)>(items.capacity())?;
    for (key, item) in items {
        add(&mut bytes, key.capacity())?;
        match &item.value {
            Some(CustomDataValue::String(value)) => add(&mut bytes, value.capacity())?,
            Some(CustomDataValue::Binary(value)) => add(&mut bytes, value.capacity())?,
            None => (),
        }
    }
    Some(bytes)
}
fn tags(items: &Vec<String>) -> Option<usize> {
    let mut bytes = array::<String>(items.capacity())?;
    for item in items {
        add(&mut bytes, item.capacity())?;
    }
    Some(bytes)
}
fn entry_heap(entry: &Entry, history: bool, depth: usize) -> Option<usize> {
    if depth > 64 {
        return None;
    }
    let Entry {
        id: _,
        parent: _,
        fields,
        autotype,
        tags: labels,
        times: _,
        custom_data,
        icon: _,
        custom_icon_fallback: _,
        foreground_color: _,
        background_color: _,
        override_url,
        quality_check: _,
        attachments,
        previous_parent_group: _,
        history: versions,
    } = entry;
    let mut bytes = table::<(String, Value<String>)>(fields.capacity())?;
    for (key, value) in fields {
        add(&mut bytes, key.capacity())?;
        add(&mut bytes, value.get().capacity())?;
        if value.is_protected() {
            add(&mut bytes, size_of::<String>())?;
        }
    }
    add(&mut bytes, tags(labels)?)?;
    add(&mut bytes, custom(custom_data)?)?;
    add(&mut bytes, string(override_url))?;
    add(
        &mut bytes,
        table::<(String, AttachmentId)>(attachments.capacity())?,
    )?;
    for name in attachments.keys() {
        add(&mut bytes, name.capacity())?;
    }
    if let Some(auto) = autotype {
        add(&mut bytes, string(&auto.default_sequence))?;
        add(
            &mut bytes,
            array::<AutoTypeAssociation>(auto.associations.capacity())?,
        )?;
        for association in &auto.associations {
            add(&mut bytes, association.window.capacity())?;
            add(&mut bytes, association.sequence.capacity())?;
        }
    }
    if history {
        if let Some(versions) = versions {
            add(&mut bytes, array::<Entry>(versions.entries.capacity())?)?;
            for version in &versions.entries {
                add(&mut bytes, entry_heap(version, true, depth + 1)?)?;
            }
        }
    }
    Some(bytes)
}
impl Database {
    /// Conservative capacity-based heap charge for the pinned model, including
    /// historical fields, pooled binaries, reverse references and metadata.
    /// Excludes the inline Database object, allocator bookkeeping and RSS.
    /// Returns None on overflow or excessive nested history; never serializes.
    pub fn heap_allocation_charge(&self) -> Option<usize> {
        let Database {
            config,
            meta,
            root: _,
            attachments,
            custom_icons,
            entries,
            groups,
            deleted_objects,
        } = self;
        let DatabaseConfig {
            version: _,
            outer_cipher_config: _,
            compression_config: _,
            inner_cipher_config: _,
            kdf_config: _,
            public_custom_data,
        } = config;
        let mut bytes = table::<(EntryId, Entry)>(entries.capacity())?;
        for entry in entries.values() {
            add(&mut bytes, entry_heap(entry, true, 0)?)?;
        }
        add(&mut bytes, table::<(GroupId, Group)>(groups.capacity())?)?;
        for group in groups.values() {
            let Group {
                id: _,
                parent: _,
                name,
                notes,
                tags: labels,
                icon: _,
                custom_icon_fallback: _,
                groups,
                entries,
                times: _,
                custom_data,
                is_expanded: _,
                default_autotype_sequence,
                enable_autotype: _,
                enable_searching: _,
                last_top_visible_entry: _,
                previous_parent_group: _,
            } = group;
            add(&mut bytes, name.capacity())?;
            add(&mut bytes, string(notes))?;
            add(&mut bytes, tags(labels)?)?;
            add(&mut bytes, custom(custom_data)?)?;
            add(&mut bytes, string(default_autotype_sequence))?;
            // IndexSet stores ordered buckets plus a separate index table.
            add(
                &mut bytes,
                table::<(GroupId, usize)>(groups.capacity())?.checked_mul(2)?,
            )?;
            add(
                &mut bytes,
                table::<(EntryId, usize)>(entries.capacity())?.checked_mul(2)?,
            )?;
        }
        add(
            &mut bytes,
            table::<(AttachmentId, Attachment)>(attachments.capacity())?,
        )?;
        for attachment in attachments.values() {
            add(&mut bytes, attachment.data.get().capacity())?;
            if attachment.data.is_protected() {
                add(&mut bytes, size_of::<Vec<u8>>())?;
            }
            add(
                &mut bytes,
                table::<(EntryId, Option<usize>)>(attachment.entries.capacity())?,
            )?;
        }
        add(
            &mut bytes,
            table::<(CustomIconId, CustomIcon)>(custom_icons.capacity())?,
        )?;
        for icon in custom_icons.values() {
            add(&mut bytes, icon.data.capacity())?;
            add(&mut bytes, string(&icon.name))?;
            add(
                &mut bytes,
                table::<(EntryId, Option<usize>)>(icon.entries.capacity())?,
            )?;
            add(&mut bytes, table::<GroupId>(icon.groups.capacity())?)?;
        }
        add(
            &mut bytes,
            table::<(uuid::Uuid, Option<chrono::NaiveDateTime>)>(deleted_objects.capacity())?,
        )?;
        let Meta {
            generator,
            database_name,
            database_name_changed: _,
            database_description,
            database_description_changed: _,
            default_username,
            default_username_changed: _,
            maintenance_history_days: _,
            color: _,
            master_key_changed: _,
            master_key_change_rec: _,
            master_key_change_force: _,
            master_key_change_force_once: _,
            memory_protection: _,
            recyclebin_enabled: _,
            recyclebin_uuid: _,
            recyclebin_changed: _,
            entry_templates_group: _,
            entry_templates_group_changed: _,
            last_selected_group: _,
            last_top_visible_group: _,
            history_max_items: _,
            history_max_size: _,
            settings_changed: _,
            custom_data,
        } = meta;
        for text in [
            generator,
            database_name,
            database_description,
            default_username,
        ] {
            add(&mut bytes, string(text))?;
        }
        add(&mut bytes, custom(custom_data)?)?;
        if let Some(dictionary) = public_custom_data {
            add(
                &mut bytes,
                table::<(String, VariantDictionaryValue)>(dictionary.capacity())?,
            )?;
            for (key, value) in dictionary.iter() {
                add(&mut bytes, key.capacity())?;
                match value {
                    VariantDictionaryValue::String(value) => add(&mut bytes, value.capacity())?,
                    VariantDictionaryValue::ByteArray(value) => add(&mut bytes, value.capacity())?,
                    VariantDictionaryValue::UInt32(_)
                    | VariantDictionaryValue::UInt64(_)
                    | VariantDictionaryValue::Bool(_)
                    | VariantDictionaryValue::Int32(_)
                    | VariantDictionaryValue::Int64(_) => (),
                }
            }
        }
        Some(bytes)
    }
}
impl Entry {
    /// Extra charge to reserve BEFORE the synthetic adapter clones this entry
    /// without history, replaces Title, and appends the old snapshot. Includes
    /// full new history/field-table allocations before old buffers are freed.
    #[cfg(feature = "save_kdbx4")]
    pub fn title_edit_allocation_charge(&self, title_bytes: usize) -> Option<usize> {
        self.field_edit_allocation_charge(title_bytes, 1)
    }
    /// Prospective current-entry snapshot/history and replacement key/value fee.
    #[cfg(feature = "save_kdbx4")]
    pub fn field_edit_allocation_charge(
        &self,
        replacement_bytes: usize,
        count: usize,
    ) -> Option<usize> {
        let mut bytes = entry_heap(self, false, 0)?.checked_add(size_of::<Entry>())?;
        let history_capacity = self
            .history
            .as_ref()
            .map_or(0, |history| history.entries.capacity());
        add(
            &mut bytes,
            array::<Entry>(history_capacity.checked_mul(2)?.checked_add(8)?)?,
        )?;
        add(
            &mut bytes,
            table::<(String, Value<String>)>(
                self.fields
                    .capacity()
                    .checked_mul(2)?
                    .checked_add(count)?
                    .checked_add(8)?,
            )?,
        )?;
        add(
            &mut bytes,
            replacement_bytes
                .checked_add(count.checked_mul(size_of::<String>().checked_add(64)?)?)?,
        )?;
        Some(bytes)
    }
}

#[cfg(feature = "save_kdbx4")]
impl EntryRef<'_> {
    /// Extra snapshots, history-vector growth and rebuilt current/history binary
    /// and icon reference sets. Does not copy values; caller prepays before clone.
    pub fn attachment_edit_allocation_charge(
        &self,
        name_bytes: usize,
        data_bytes: usize,
    ) -> Option<usize> {
        let mut charge = self.field_edit_allocation_charge(0, 0)?;
        add(&mut charge, name_bytes.checked_mul(8)?)?;
        add(&mut charge, data_bytes.checked_mul(4)?)?;
        add(
            &mut charge,
            self.attachments.len().checked_add(8)?.checked_mul(512)?,
        )?;
        add(
            &mut charge,
            self.database()
                .attachments
                .len()
                .checked_add(8)?
                .checked_mul(512)?,
        )?;
        let versions =
            std::iter::once(&**self).chain(self.history.iter().flat_map(|h| h.entries.iter()));
        let mut references = self.attachments.len().checked_add(2)?;
        for version in versions {
            references = references
                .checked_add(version.attachments.len())?
                .checked_add(1)?;
        }
        add(&mut charge, references.checked_mul(512)?)?;
        Some(charge)
    }
    /// Allocation fee for restoring a complete selected historic snapshot.
    pub fn history_restore_allocation_charge(&self, index: usize) -> Option<usize> {
        let selected = self.historical(index)?;
        let mut charge = self
            .field_edit_allocation_charge(0, 0)?
            .checked_add(selected.field_edit_allocation_charge(0, 0)?)?;
        let versions =
            std::iter::once(&**self).chain(self.history.iter().flat_map(|h| h.entries.iter()));
        let mut references = selected.attachments.len().checked_add(1)?;
        for version in versions {
            references = references
                .checked_add(version.attachments.len())?
                .checked_add(1)?;
        }
        charge = charge.checked_add(references.checked_mul(256)?)?;
        Some(charge)
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used)]
mod keeplune_tests {
    use super::*;
    #[test]
    fn keeplune_charge_counts_capacity_protection_history_and_pooled_attachment_once() {
        let mut db = Database::new();
        let base = db.heap_allocation_charge().unwrap();
        let mut text = String::with_capacity(4096);
        text.push_str("synthetic");
        db.meta.database_description = Some(text);
        assert_eq!(db.heap_allocation_charge().unwrap() - base, 4096);
        let id = db.root_mut().add_entry().id();
        db.entry_mut(id)
            .unwrap()
            .set_protected("Title", "synthetic");
        db.entry_mut(id)
            .unwrap()
            .set_protected("Large", "x".repeat(4096));
        db.entry_mut(id)
            .unwrap()
            .add_attachment("fixture", Value::protected(vec![7; 4096]));
        let before = db.heap_allocation_charge().unwrap();
        let entry = db.entries.get(&id).unwrap();
        let bound = entry.title_edit_allocation_charge(17).unwrap();
        let mut previous = entry.clone();
        previous.history = None;
        let mut entry = db.entry_mut(id).unwrap();
        entry.set_protected("Title", "synthetic changed");
        entry.history.get_or_insert_default().append_entry(previous);
        drop(entry);
        let after = db.heap_allocation_charge().unwrap();
        assert!(after >= before + 4096 && after <= before + bound);
        // History clones references, not the shared binary data.
        assert_eq!(db.num_attachments(), 1);
        assert_eq!(table::<Entry>(usize::MAX), None);
        assert_eq!(array::<Entry>(usize::MAX), None);
    }
    #[test]
    fn keeplune_charge_covers_other_metadata_and_retained_container_capacity() {
        fn text() -> String {
            "x".repeat(4096)
        }
        fn custom_value(binary: bool) -> CustomDataItem {
            CustomDataItem {
                value: Some(if binary {
                    CustomDataValue::Binary(vec![7; 4096])
                } else {
                    CustomDataValue::String(text())
                }),
                last_modification_time: None,
            }
        }
        let mut db = Database::new();
        let id = db.root_mut().add_entry().id();
        for category in 0..22 {
            let before = db.heap_allocation_charge().unwrap();
            match category {
                0 => db
                    .config
                    .public_custom_data
                    .get_or_insert_default()
                    .insert("String".into(), VariantDictionaryValue::String(text()))
                    .map(|_| ())
                    .unwrap_or(()),
                1 => db
                    .config
                    .public_custom_data
                    .as_mut()
                    .unwrap()
                    .insert(
                        "Binary".into(),
                        VariantDictionaryValue::ByteArray(vec![7; 4096]),
                    )
                    .map(|_| ())
                    .unwrap_or(()),
                2 => {
                    db.meta
                        .custom_data
                        .insert("Binary".into(), custom_value(true));
                }
                3 => {
                    db.meta
                        .custom_data
                        .insert("String".into(), custom_value(false));
                }
                4 => db.meta.generator = Some(text()),
                5 => db.meta.database_name = Some(text()),
                6 => db.meta.default_username = Some(text()),
                7 => db.root_mut().notes = Some(text()),
                8 => db.root_mut().tags.push(text()),
                9 => {
                    db.root_mut()
                        .custom_data
                        .insert("String".into(), custom_value(false));
                }
                10 => db.root_mut().default_autotype_sequence = Some(text()),
                11 => db.entry_mut(id).unwrap().tags.push(text()),
                12 => {
                    db.entry_mut(id)
                        .unwrap()
                        .custom_data
                        .insert("Binary".into(), custom_value(true));
                }
                13 => db.entry_mut(id).unwrap().override_url = Some(text()),
                14 => {
                    db.entry_mut(id).unwrap().autotype = Some(AutoType {
                        default_sequence: Some(text()),
                        ..Default::default()
                    })
                }
                15 => db
                    .entry_mut(id)
                    .unwrap()
                    .autotype
                    .as_mut()
                    .unwrap()
                    .associations
                    .push(AutoTypeAssociation {
                        window: text(),
                        sequence: String::new(),
                    }),
                16 => {
                    db.entry_mut(id)
                        .unwrap()
                        .autotype
                        .as_mut()
                        .unwrap()
                        .associations[0]
                        .sequence = text()
                }
                17 => {
                    db.entry_mut(id).unwrap().set_icon_custom_new(vec![7; 4096]);
                }
                18 => db.custom_icons.values_mut().next().unwrap().name = Some(text()),
                19 => db
                    .custom_icons
                    .values_mut()
                    .next()
                    .unwrap()
                    .entries
                    .reserve(1024),
                20 => db.groups.get_mut(&db.root).unwrap().entries.reserve(1024),
                _ => db.deleted_objects.reserve(1024),
            }
            assert!(db.heap_allocation_charge().unwrap() >= before + 4096);
        }
    }
}
