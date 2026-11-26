//! History metadata and explicitly requested values; never return a full entry.
use super::*;
#[cfg(any(feature = "local-write", feature = "dev-fixtures"))]
fn snapshot_size(entry: keepass::db::EntryRef<'_>) -> Result<usize, CoreError> {
    use keepass::db::CustomDataValue;
    // KDBX XML history size: UTF-8 keys/values, decoded binary bytes and a
    // fixed allowance for remaining entry metadata. Never use file size.
    let mut size = 128usize;
    let mut add = |bytes: usize| {
        size = size.checked_add(bytes).ok_or(CoreError::ResourceLimit)?;
        Ok::<(), CoreError>(())
    };
    for (key, value) in &entry.fields {
        add(key.len())?;
        add(value.get().len())?;
    }
    for (key, value) in &entry.custom_data {
        add(key.len())?;
        if let Some(value) = &value.value {
            add(match value {
                CustomDataValue::String(value) => value.len(),
                CustomDataValue::Binary(value) => value.len(),
            })?;
        }
    }
    for (name, binary) in entry.attachments_named() {
        add(name.len())?;
        add(binary.data.get().len())?;
    }
    for tag in &entry.tags {
        add(tag.len())?;
    }
    if !entry.tags.is_empty() {
        add(entry.tags.len() - 1)?; // KDBX semicolon separators
    }
    if let Some(url) = &entry.override_url {
        add(url.len())?;
    }
    if let Some(auto) = &entry.autotype {
        if let Some(sequence) = &auto.default_sequence {
            add(sequence.len())?;
        }
        for association in &auto.associations {
            add(association.window.len())?;
            add(association.sequence.len())?;
        }
    }
    Ok(size)
}

#[cfg(any(feature = "local-write", feature = "dev-fixtures"))]
pub(super) fn enforce_limits(database: &mut Database, id: EntryId) -> Result<(), CoreError> {
    let items = match database.meta.history_max_items {
        None | Some(-1) => None,
        Some(value) if value >= 0 => Some(value as usize),
        _ => return Err(CoreError::UnsupportedFormat),
    };
    let bytes = match database.meta.history_max_size {
        None | Some(-1) => None,
        Some(value) if value >= 0 => Some(value as usize),
        _ => return Err(CoreError::UnsupportedFormat),
    };
    let entry = database.entry(id).ok_or(CoreError::NotFound)?;
    let count = entry
        .history
        .as_ref()
        .map_or(0, |history| history.get_entries().len());
    let mut sizes = Vec::with_capacity(count);
    let mut total = 0usize;
    for index in 0..count {
        let size = snapshot_size(entry.historical(index).ok_or(CoreError::Internal)?)?;
        total = total.checked_add(size).ok_or(CoreError::ResourceLimit)?;
        sizes.push(size);
    }
    let mut remove = 0;
    while remove < count
        && (items.is_some_and(|limit| count - remove > limit)
            || bytes.is_some_and(|limit| total > limit))
    {
        total -= sizes[remove];
        remove += 1;
    }
    if !database.prune_entry_history_oldest(id, remove) {
        return Err(CoreError::Internal);
    }
    Ok(())
}
#[cfg(any(feature = "local-write", feature = "dev-fixtures"))]
pub(super) fn prune_scratch_charge(database: &Database, id: EntryId) -> Result<usize, CoreError> {
    let history = database
        .entry(id)
        .ok_or(CoreError::NotFound)?
        .history
        .as_ref()
        .map_or(0, |history| history.get_entries().len());
    history
        .checked_add(1)
        .and_then(|n| n.checked_mul(std::mem::size_of::<usize>()))
        .and_then(|n| {
            database
                .num_attachments()
                .checked_mul(512)
                .and_then(|m| n.checked_add(m))
        })
        .and_then(|n| n.checked_add(4096))
        .ok_or(CoreError::ResourceLimit)
}
pub(super) fn selected<'a>(
    document: &'a KdbxDocument,
    id: &str,
    index: u64,
) -> Result<keepass::db::EntryRef<'a>, CoreError> {
    document
        .selected_entry(id)?
        .historical(usize::try_from(index).map_err(|_| CoreError::NotFound)?)
        .ok_or(CoreError::NotFound)
}
pub(super) fn fields(
    entry: keepass::db::EntryRef<'_>,
) -> Result<Vec<vault_domain::EntryField>, CoreError> {
    if entry.fields.len() > 256 || entry.fields.keys().any(|name| name.len() > 4096) {
        return Err(CoreError::ResourceLimit);
    }
    let mut result: Vec<_> = entry
        .fields
        .iter()
        .map(|(name, value)| vault_domain::EntryField {
            name: name.clone(),
            protected: value.is_protected() || name == fields::PASSWORD,
            empty: value.get().is_empty(),
        })
        .collect();
    let rank = |name: &str| match name {
        fields::TITLE => 0,
        fields::USERNAME => 1,
        fields::PASSWORD => 2,
        fields::URL => 3,
        fields::NOTES => 4,
        _ => 5,
    };
    result.sort_by(|a, b| {
        rank(&a.name)
            .cmp(&rank(&b.name))
            .then_with(|| a.name.cmp(&b.name))
    });
    Ok(result)
}
pub(super) fn page(
    document: &KdbxDocument,
    id: &str,
    offset: u64,
    limit: u32,
) -> Result<(u64, Vec<vault_domain::HistorySummary>), CoreError> {
    let entry = document.selected_entry(id)?;
    let Some(history) = &entry.history else {
        return Ok((0, vec![]));
    };
    let total = history.get_entries().len();
    let items = history
        .get_entries()
        .iter()
        .enumerate()
        .rev()
        .skip(usize::try_from(offset).unwrap_or(usize::MAX))
        .take(limit as usize)
        .map(|(index, entry)| vault_domain::HistorySummary {
            index: index as u64,
            modified: entry
                .times
                .last_modification
                .map(|time| time.format("%Y-%m-%dT%H:%M:%SZ").to_string()),
            fields: entry.fields.len() as u64,
            attachments: entry.historical_attachment_count(),
        })
        .collect();
    Ok((total as u64, items))
}

#[cfg(all(test, feature = "local-write"))]
mod tests {
    use super::*;
    use vault_domain::{FieldEdit, VaultMutation};
    fn open(bytes: &[u8]) -> KdbxDocument {
        let credentials = UnlockCredentials {
            password: Some("synthetic history only"),
            keyfile: None,
        };
        let key = session_codec::SessionKey::new(&credentials).unwrap();
        let mut document = decode_document(bytes, credentials).unwrap();
        document.session_key = Some(key);
        document
    }
    fn fixture(large: bool) -> (KdbxDocument, String) {
        let mut db = Database::new();
        db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        let id = {
            let mut group = db.root_mut();
            let mut entry = group.add_entry();
            entry.set_unprotected("Title", "synthetic previous");
            entry.set_protected("Password", "synthetic history secret");
            entry.set_unprotected(
                "Notes",
                if large {
                    "x".repeat(8193)
                } else {
                    "synthetic notes".into()
                },
            );
            entry.add_attachment("old.bin", Value::Unprotected(vec![1, 7, 255]));
            entry.tags.push("old".into());
            let previous = (*entry).clone();
            entry.history.get_or_insert_default().append_entry(previous);
            entry.set_unprotected("Title", "synthetic current");
            entry.set_unprotected("New only", "synthetic current only");
            entry.set_protected("Password", "synthetic current secret");
            entry.add_attachment("new.bin", Value::Unprotected(vec![2, 7]));
            entry.tags = vec!["current".into()];
            entry.id()
        };
        let root = db.root().id();
        let destination = db.group_mut(root).unwrap().add_group().id();
        db.entry_mut(id).unwrap().move_to(destination).unwrap();
        let mut bytes = Vec::new();
        db.save(
            &mut bytes,
            DatabaseKey::new().with_password("synthetic history only"),
        )
        .unwrap();
        (open(&bytes), id.uuid().to_string())
    }
    fn rename(doc: &KdbxDocument, id: &str) -> KdbxDocument {
        let change = [FieldEdit {
            name: "Title".into(),
            value: "synthetic next".into(),
            protected: None,
            remove: false,
        }];
        open(
            &editing::stage_fields(doc, id, &change, None, None, &[])
                .unwrap()
                .encrypted,
        )
    }
    #[test]
    fn edited_history_obeys_existing_count_size_and_disabled_values() {
        let (mut counted, id) = fixture(false);
        counted.database.meta.history_max_items = Some(1);
        counted.database.meta.history_max_size = Some(-1);
        let counted = rename(&counted, &id);
        let current = counted.selected_entry(&id).unwrap();
        assert_eq!(current.history.as_ref().unwrap().get_entries().len(), 1);
        assert_eq!(
            current.historical(0).unwrap().get_title(),
            Some("synthetic current")
        );
        assert_eq!(counted.database.meta.history_max_items, Some(1));
        assert_eq!(counted.database.meta.history_max_size, Some(-1));

        let (mut sized, id) = fixture(false);
        sized.database.meta.history_max_items = Some(-1);
        let current_size = snapshot_size(sized.selected_entry(&id).unwrap()).unwrap();
        sized.database.meta.history_max_size = Some(current_size as isize);
        let sized = rename(&sized, &id);
        let current = sized.selected_entry(&id).unwrap();
        assert_eq!(current.history.as_ref().unwrap().get_entries().len(), 1);
        assert_eq!(
            current.historical(0).unwrap().get_title(),
            Some("synthetic current")
        );
        assert_eq!(
            sized.database.meta.history_max_size,
            Some(current_size as isize)
        );

        let (mut disabled, id) = fixture(false);
        disabled.database.meta.history_max_items = Some(0);
        disabled.database.meta.history_max_size = Some(-1);
        let disabled = rename(&disabled, &id);
        assert!(
            disabled
                .selected_entry(&id)
                .unwrap()
                .history
                .as_ref()
                .unwrap()
                .get_entries()
                .is_empty()
        );
    }
    #[test]
    fn attachment_edit_with_disabled_history_discards_only_orphaned_binary() {
        let (mut doc, id) = fixture(false);
        doc.database.meta.history_max_items = Some(0);
        doc.database.meta.history_max_size = Some(-1);
        let staged = structure::stage(
            &doc,
            VaultMutation::RemoveAttachment {
                id: &id,
                name: "new.bin",
                revision: 0,
            },
        )
        .unwrap();
        let reopened = open(&staged.encrypted);
        let current = reopened.selected_entry(&id).unwrap();
        assert!(current.history.as_ref().unwrap().get_entries().is_empty());
        assert!(current.attachment_data_by_name("new.bin").is_none());
        assert!(current.attachment_data_by_name("old.bin").is_some());
        assert_eq!(reopened.database.num_attachments(), 1);
        assert_eq!(reopened.database.meta.history_max_items, Some(0));
    }
    #[test]
    fn in_place_title_edit_also_obeys_history_policy() {
        let (mut doc, id) = fixture(false);
        doc.database.meta.history_max_items = Some(0);
        doc.database.meta.history_max_size = Some(-1);
        editing::edit_title(&mut doc, &id, "synthetic changed").unwrap();
        let entry = doc.selected_entry(&id).unwrap();
        assert_eq!(entry.get_title(), Some("synthetic changed"));
        assert!(entry.history.as_ref().unwrap().get_entries().is_empty());

        let (mut invalid, id) = fixture(false);
        invalid.database.meta.history_max_items = Some(-2);
        assert!(matches!(
            editing::edit_title(&mut invalid, &id, "synthetic rejected"),
            Err(CoreError::UnsupportedFormat)
        ));
        let entry = invalid.selected_entry(&id).unwrap();
        assert_eq!(entry.get_title(), Some("synthetic current"));
        assert_eq!(entry.history.as_ref().unwrap().get_entries().len(), 1);
    }
    #[test]
    fn history_metadata_is_separate_from_values_and_limits_are_not_silent_truncation() {
        let (doc, id) = fixture(true);
        let (total, items) = doc.history_page(&id, 0, 100).unwrap();
        assert_eq!(total, 1);
        assert_eq!(items[0].attachments, 1);
        let metadata = doc.history_fields(&id, 0).unwrap();
        assert!(metadata.iter().any(|f| f.name == "Password" && f.protected));
        assert!(doc.history_value(&id, 0, "Password").unwrap() == "synthetic history secret");
        assert!(matches!(
            doc.history_value(&id, 0, "Notes"),
            Err(CoreError::ResourceLimit)
        ));
        assert!(doc.history_fields(&id, 99).is_err());
        assert_eq!(doc.history_page(&id, 99, 100).unwrap().1.len(), 0);
    }
    #[test]
    fn restore_is_complete_preserves_location_and_appends_current_snapshot() {
        let (doc, id) = fixture(false);
        let before = doc.selected_entry(&id).unwrap();
        let staged = structure::stage(
            &doc,
            VaultMutation::RestoreHistory {
                id: &id,
                index: 0,
                revision: 0,
            },
        )
        .unwrap();
        let reopened = open(&staged.encrypted);
        let restored = reopened.selected_entry(&id).unwrap();
        assert_eq!(before.parent().id(), restored.parent().id());
        assert_eq!(
            before.previous_parent().unwrap().id(),
            restored.previous_parent().unwrap().id()
        );
        assert_eq!(
            before.times.location_changed,
            restored.times.location_changed
        );
        assert_eq!(restored.history.as_ref().unwrap().get_entries().len(), 2);
        assert!(restored.fields == before.historical(0).unwrap().fields);
        assert!(restored.tags == before.historical(0).unwrap().tags);
        assert_eq!(restored.attachments().count(), 1);
        assert_eq!(reopened.database.num_attachments(), 2);
        let backup = restored.historical(1).unwrap();
        assert!(backup.fields == before.fields);
        assert_eq!(backup.attachments().count(), 2);
        assert_eq!(restored.times.usage_count, Some(1));
        assert_eq!(restored.times.last_access, restored.times.last_modification);
        let undo = structure::stage(
            &reopened,
            VaultMutation::RestoreHistory {
                id: &id,
                index: 1,
                revision: 1,
            },
        )
        .unwrap();
        let undo = open(&undo.encrypted);
        assert!(undo.selected_entry(&id).unwrap().fields == before.fields);
        assert_eq!(
            undo.selected_entry(&id)
                .unwrap()
                .history
                .as_ref()
                .unwrap()
                .get_entries()
                .len(),
            3
        );
        assert_eq!(
            doc.selected_entry(&id)
                .unwrap()
                .history
                .as_ref()
                .unwrap()
                .get_entries()
                .len(),
            1
        );
    }
    #[test]
    fn manual_history_delete_roundtrips_only_selected_index_without_pruning_or_current_snapshot() {
        let (doc, id) = fixture(false);
        let doc = rename(&rename(&doc, &id), &id);
        let mut document = doc;
        // An opened file may exceed its configured history limit. Manual delete
        // must not silently prune the remaining history to that limit.
        document.database.meta.history_max_items = Some(0);
        document.database.meta.history_max_size = Some(1);
        let target = document.selected_entry(&id).unwrap().id();
        document
            .database
            .entry_mut(target)
            .unwrap()
            .custom_data
            .insert(
                "unknown.plugin".into(),
                keepass::db::CustomDataItem {
                    value: Some(keepass::db::CustomDataValue::String("preserve".into())),
                    ..Default::default()
                },
            );
        // Real opened-file baseline: XML custom-data values carry no String vs
        // Binary discriminator. The vendor parser recognizes base64 strings
        // (including this deliberately ambiguous value) on the FIRST read.
        // Compare deletion against that parsed encrypted baseline, not a model
        // assembled after parsing that has never passed through serialization.
        let baseline = document.encode_session().unwrap();
        let document = open(&baseline);
        let before = document.selected_entry(&id).unwrap();
        assert_eq!(before.history.as_ref().unwrap().get_entries().len(), 3);
        let staged = structure::stage(
            &document,
            VaultMutation::DeleteHistory {
                id: &id,
                index: 1,
                revision: 9,
            },
        )
        .unwrap();
        let reopened = open(&staged.encrypted);
        let after = reopened.selected_entry(&id).unwrap();
        assert_eq!(after.history.as_ref().unwrap().get_entries().len(), 2);
        assert!(after.fields == before.fields, "current fields changed");
        assert!(after.times == before.times, "current times changed");
        assert!(after.tags == before.tags, "current tags changed");
        assert!(
            after.custom_data == before.custom_data,
            "current custom data changed"
        );
        assert_eq!(after.parent().id(), before.parent().id());
        assert_eq!(
            after.historical_attachment_count(),
            before.historical_attachment_count()
        );
        for (new, old) in [(0, 0), (1, 2)] {
            let kept = after.historical(new).unwrap();
            let original = before.historical(old).unwrap();
            assert!(
                kept.fields == original.fields,
                "retained history fields changed"
            );
            assert!(
                kept.times == original.times,
                "retained history times changed"
            );
            assert!(kept.tags == original.tags, "retained history tags changed");
            assert!(
                kept.custom_data == original.custom_data,
                "retained history custom data changed"
            );
            assert_eq!(
                kept.historical_attachment_count(),
                original.historical_attachment_count()
            );
        }
        assert_eq!(reopened.database.meta.history_max_items, Some(0));
        assert_eq!(reopened.database.meta.history_max_size, Some(1));
        assert_eq!(
            reopened.database.num_attachments(),
            document.database.num_attachments()
        );
        assert_eq!(before.history.as_ref().unwrap().get_entries().len(), 3);
    }
    #[test]
    fn manual_history_delete_out_of_range_does_not_change_source_or_candidate() {
        let (doc, id) = fixture(false);
        let before = doc.selected_entry(&id).unwrap();
        for index in [1, u64::MAX] {
            assert!(matches!(
                structure::stage(
                    &doc,
                    VaultMutation::DeleteHistory {
                        id: &id,
                        index,
                        revision: 0
                    }
                ),
                Err(CoreError::NotFound)
            ));
        }
        let after = doc.selected_entry(&id).unwrap();
        assert!(after.fields == before.fields, "current fields changed");
        assert!(after.times == before.times, "current times changed");
        assert_eq!(after.history.as_ref().unwrap().get_entries().len(), 1);
        let removed = open(
            &structure::stage(
                &doc,
                VaultMutation::DeleteHistory {
                    id: &id,
                    index: 0,
                    revision: 0,
                },
            )
            .unwrap()
            .encrypted,
        );
        let current = removed.selected_entry(&id).unwrap();
        assert!(current.history.as_ref().unwrap().get_entries().is_empty());
        assert!(current.fields == before.fields, "current fields changed");
        assert!(current.times == before.times, "current times changed");
    }
    #[test]
    fn restored_long_fields_remain_complete_even_when_view_requires_a_larger_reader() {
        let (doc, id) = fixture(true);
        let staged = structure::stage(
            &doc,
            VaultMutation::RestoreHistory {
                id: &id,
                index: 0,
                revision: 0,
            },
        )
        .unwrap();
        let reopened = open(&staged.encrypted);
        assert_eq!(
            reopened.selected_entry(&id).unwrap().fields["Notes"]
                .get()
                .len(),
            8193
        );
    }
    #[test]
    fn restore_quota_is_reserved_before_copy_and_refusal_keeps_original() {
        let (doc, id) = fixture(false);
        let bytes = session_codec::encode(&doc).unwrap();
        let pool = std::sync::Arc::new(resident::Budget::new(256 * 1024, 256 * 1024));
        let credentials = UnlockCredentials {
            password: Some("synthetic history only"),
            keyfile: None,
        };
        let key = session_codec::SessionKey::new(&credentials).unwrap();
        let mut doc = decode_document_with_budget(&bytes, credentials, pool.clone()).unwrap();
        doc.session_key = Some(key);
        let blocker = pool.reserve(256 * 1024 - doc._resident.charged()).unwrap();
        assert!(matches!(
            structure::stage(
                &doc,
                VaultMutation::RestoreHistory {
                    id: &id,
                    index: 0,
                    revision: 0
                }
            ),
            Err(CoreError::ResourceLimit)
        ));
        assert_eq!(
            doc.selected_entry(&id)
                .unwrap()
                .history
                .as_ref()
                .unwrap()
                .get_entries()
                .len(),
            1
        );
        drop(blocker);
        assert!(
            structure::stage(
                &doc,
                VaultMutation::RestoreHistory {
                    id: &id,
                    index: 0,
                    revision: 0
                }
            )
            .is_ok()
        );
    }
}
