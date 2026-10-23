//! Prospective charges for the pinned save DTO conversion. Counts capacities
//! and layout allowances without copying fields. Not allocator/RSS accounting.
use super::{entry, group, KeePassFile};
use crate::db::{self, Database};
use std::{collections::HashMap, mem::size_of};

fn add(total: &mut usize, bytes: usize) -> Option<()> {
    *total = total.checked_add(bytes)?;
    Some(())
}
fn array<T>(count: usize) -> Option<usize> { count.checked_mul(size_of::<T>()) }
fn table<T>(capacity: usize) -> Option<usize> {
    capacity.checked_mul(size_of::<T>().checked_mul(2)?.checked_add(32)?)
}
fn base64(bytes: usize) -> Option<usize> { bytes.checked_add(2)?.checked_div(3)?.checked_mul(4) }
fn text(total: &mut usize, value: &Option<String>, copies: usize) -> Option<()> {
    add(total, value.as_ref().map_or(0, String::capacity).checked_mul(copies)?)
}
fn tags(total: &mut usize, values: &[String]) -> Option<()> {
    // Join delimiter and an extra complete joined buffer allowance.
    add(total, values.len().checked_mul(2)?)?;
    for value in values { add(total, value.capacity().checked_mul(2)?)?; }
    Some(())
}
fn custom(values: &HashMap<String, db::CustomDataItem>) -> Option<usize> {
    // Current conversion clones the map/values, then forms the XML item Vec.
    // Six copies cover Meta's additional intermediate map/list conversions.
    let mut bytes = table::<(String, db::CustomDataItem)>(values.capacity())?.checked_mul(3)?;
    add(&mut bytes, array::<(String, db::CustomDataItem)>(values.len().checked_mul(4)?.checked_add(4)?)?)?;
    for (key, value) in values {
        add(&mut bytes, key.capacity().checked_mul(6)?)?;
        match &value.value {
            Some(db::CustomDataValue::String(value)) => add(&mut bytes, value.capacity().checked_mul(6)?)?,
            Some(db::CustomDataValue::Binary(value)) => {
                add(&mut bytes, value.capacity().checked_mul(6)?)?;
                add(&mut bytes, base64(value.len())?.checked_mul(2)?)?;
            }
            None => (),
        }
    }
    Some(bytes)
}
fn entry(value: &db::Entry, depth: usize) -> Option<usize> {
    if depth > 64 { return None; }
    // Parent/group/history Vec growth, overlapping allocation during growth,
    // local DTO descriptor, and bounded scalar/date/UUID formatter allowance.
    let mut bytes = size_of::<entry::Entry>().checked_add(size_of::<group::GroupOrEntry>())?
        .checked_mul(4)?.checked_add(1024)?;
    add(&mut bytes, array::<entry::StringField>(value.fields.len())?)?;
    for (key, field) in &value.fields {
        add(&mut bytes, key.capacity().checked_mul(2)?)?;
        if field.is_protected() {
            // Inner cipher copies the source; base64 holds the encoded result.
            add(&mut bytes, field.get().capacity())?;
            add(&mut bytes, base64(field.len())?.checked_mul(2)?)?;
        } else {
            add(&mut bytes, field.get().capacity().checked_mul(2)?)?;
        }
    }
    add(&mut bytes, array::<entry::BinaryField>(value.attachments.len())?)?;
    for name in value.attachments.keys() { add(&mut bytes, name.capacity().checked_mul(2)?)?; }
    tags(&mut bytes, &value.tags)?;
    text(&mut bytes, &value.override_url, 2)?;
    add(&mut bytes, custom(&value.custom_data)?)?;
    if let Some(auto) = &value.autotype {
        text(&mut bytes, &auto.default_sequence, 2)?;
        add(&mut bytes, array::<entry::AutoTypeAssociation>(auto.associations.len().checked_mul(4)?.checked_add(4)?)?)?;
        for association in &auto.associations {
            add(&mut bytes, association.window.capacity().checked_mul(2)?)?;
            add(&mut bytes, association.sequence.capacity().checked_mul(2)?)?;
        }
    }
    if let Some(history) = &value.history {
        for version in &history.entries { add(&mut bytes, entry(version, depth + 1)?)?; }
    }
    Some(bytes)
}
impl Database {
    /// Prospective capacity charge for limited-save XML DTO conversion and its
    /// serializer temporaries. Covers histories, protected base64, tags, custom
    /// data, icons and vector growth; borrowed pooled attachment bytes excluded.
    /// Does not include XML/payload/compression/KDF/output buffers or allocator
    /// RSS. Returns None on overflow/deep history; never serializes/logs values.
    pub fn xml_write_allocation_charge(&self) -> Option<usize> {
        let mut bytes = size_of::<KeePassFile>().checked_mul(4)?.checked_add(64 * 1024)?;
        // Sorted metadata and resulting borrowed list overlap, not binary data.
        add(&mut bytes, array::<(usize, &db::Value<Vec<u8>>)>(self.attachments.len())?.checked_mul(2)?)?;
        for value in self.entries.values() { add(&mut bytes, entry(value, 0)?)?; }
        for value in self.groups.values() {
            add(&mut bytes, size_of::<group::GroupOrEntry>().checked_mul(4)?.checked_add(1024)?)?;
            add(&mut bytes, value.name.capacity().checked_mul(2)?)?;
            text(&mut bytes, &value.notes, 2)?;
            text(&mut bytes, &value.default_autotype_sequence, 2)?;
            tags(&mut bytes, &value.tags)?;
            add(&mut bytes, custom(&value.custom_data)?)?;
        }
        for value in [
            &self.meta.generator, &self.meta.database_name,
            &self.meta.database_description, &self.meta.default_username,
        ] { text(&mut bytes, value, 4)?; }
        add(&mut bytes, custom(&self.meta.custom_data)?)?;
        add(&mut bytes, array::<super::meta::Icon>(self.custom_icons.len().checked_mul(4)?.checked_add(4)?)?)?;
        for icon in self.custom_icons.values() {
            text(&mut bytes, &icon.name, 4)?;
            add(&mut bytes, icon.data.capacity().checked_mul(3)?)?;
            add(&mut bytes, base64(icon.data.len())?.checked_mul(2)?)?;
            add(&mut bytes, table::<(db::EntryId, Option<usize>)>(icon.entries.capacity())?)?;
            add(&mut bytes, table::<db::GroupId>(icon.groups.capacity())?)?;
        }
        add(&mut bytes, array::<super::DeletedObject>(self.deleted_objects.len().checked_mul(4)?.checked_add(4)?)?)?;
        Some(bytes)
    }
}

#[cfg(test)]
mod keeplune_tests {
    use super::*;
    #[test]
    fn keeplune_conversion_charge_covers_saved_categories_but_not_borrowed_binary_bytes() {
        fn text() -> String { "x".repeat(4096) }
        fn binary() -> db::CustomDataItem {
            db::CustomDataItem { value: Some(db::CustomDataValue::Binary(vec![7; 4096])), last_modification_time: None }
        }
        assert!(base64(usize::MAX).is_none());
        assert!(array::<u64>(usize::MAX).is_none());
        let mut database = Database::new();
        let id = database.root_mut().add_entry().id();
        for category in 0..12 {
            let before = database.xml_write_allocation_charge().unwrap();
            match category {
                0 => { database.entry_mut(id).unwrap().set_unprotected("Plain", text()); }
                1 => { database.entry_mut(id).unwrap().set_protected("Protected", text()); }
                2 => {
                    let snapshot = database.entries[&id].clone();
                    database.entry_mut(id).unwrap().history.get_or_insert_default().append_entry(snapshot);
                }
                3 => database.entry_mut(id).unwrap().tags.push(text()),
                4 => { database.entry_mut(id).unwrap().custom_data.insert("Binary".into(), binary()); }
                5 => {
                    database.entry_mut(id).unwrap().autotype = Some(db::AutoType {
                        default_sequence: Some(text()),
                        associations: vec![db::AutoTypeAssociation { window: text(), sequence: text() }],
                        ..Default::default()
                    });
                }
                6 => { database.root_mut().notes = Some(text()); database.root_mut().tags.push(text()); }
                7 => database.meta.database_description = Some(text()),
                8 => { database.meta.custom_data.insert("Binary".into(), binary()); }
                9 => { database.entry_mut(id).unwrap().set_icon_custom_new(vec![7; 4096]); }
                10 => database.custom_icons.values_mut().next().unwrap().name = Some(text()),
                _ => { database.deleted_objects.insert(uuid::Uuid::nil(), None); }
            }
            assert!(database.xml_write_allocation_charge().unwrap() > before);
        }
        let before = database.xml_write_allocation_charge().unwrap();
        database.entry_mut(id).unwrap().add_attachment("pooled", db::Value::protected(vec![7; 512 * 1024]));
        let after = database.xml_write_allocation_charge().unwrap();
        assert!(after > before && after - before < 4096);
    }
}
