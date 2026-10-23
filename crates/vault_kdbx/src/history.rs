//! History metadata and explicitly requested values; never return a full entry.
use super::*;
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
    use vault_domain::VaultMutation;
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
