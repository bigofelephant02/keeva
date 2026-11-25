//! Attachment metadata/read ports and independently staged, history-bearing edits.
use super::*;
use vault_domain::AttachmentSummary;
#[cfg(feature = "local-write")]
use vault_domain::VaultMutation;
pub(super) fn page(
    document: &KdbxDocument,
    id: &str,
    offset: u64,
    limit: u32,
) -> Result<(u64, Vec<AttachmentSummary>), CoreError> {
    let entry = document.selected_entry(id)?;
    let count = entry.attachments().count();
    if count > 1024 {
        return Err(CoreError::ResourceLimit);
    }
    let charge = entry
        .attachments_named()
        .try_fold(65536usize, |n, (name, _)| {
            n.checked_add(256)
                .and_then(|n| name.len().checked_mul(4).and_then(|m| n.checked_add(m)))
                .ok_or(CoreError::ResourceLimit)
        })?;
    let _lease = resident::shared().reserve(charge)?;
    // Metadata only, bounded by the existing binary/name schema limits.
    let mut items: Vec<_> = entry
        .attachments_named()
        .map(|(name, binary)| {
            if name.len() > 4096 {
                return Err(CoreError::ResourceLimit);
            }
            Ok(AttachmentSummary {
                name: name.to_owned(),
                bytes: binary.data.get().len() as u64,
            })
        })
        .collect::<Result<_, _>>()?;
    items.sort_by(|a, b| a.name.cmp(&b.name));
    let total = items.len() as u64;
    let selected = items
        .into_iter()
        .skip(usize::try_from(offset).unwrap_or(usize::MAX))
        .take(limit as usize)
        .collect();
    Ok((total, selected))
}
#[cfg(feature = "local-write")]
pub(super) fn creation_charge(
    document: &KdbxDocument,
    attachments: &[vault_domain::NewAttachment<'_>],
) -> Result<usize, CoreError> {
    if attachments.is_empty() {
        return Ok(0);
    }
    if attachments.len() > 1024 || document.database.num_attachments() + attachments.len() > 1024 {
        return Err(CoreError::ResourceLimit);
    }
    let mut names = std::collections::BTreeSet::new();
    let mut bytes = 0usize;
    let mut charge = (document.database.num_attachments() + attachments.len())
        .checked_mul(1024)
        .ok_or(CoreError::ResourceLimit)?;
    for attachment in attachments {
        vault_domain::input_policy::validate_attachment_name(attachment.name)?;
        if !names.insert(attachment.name) {
            return Err(CoreError::Conflict);
        }
        bytes = bytes
            .checked_add(attachment.data.len())
            .ok_or(CoreError::ResourceLimit)?;
        charge = attachment
            .data
            .len()
            .checked_mul(4)
            .and_then(|n| {
                attachment
                    .name
                    .len()
                    .checked_mul(8)
                    .and_then(|name| n.checked_add(name))
            })
            .and_then(|n| charge.checked_add(n))
            .ok_or(CoreError::ResourceLimit)?;
    }
    let total = document
        .database
        .iter_all_attachments()
        .try_fold(bytes, |n, binary| {
            n.checked_add(binary.data.get().len())
                .ok_or(CoreError::ResourceLimit)
        })?;
    if total > payload::MAX_BINARY_BYTES {
        return Err(CoreError::ResourceLimit);
    }
    Ok(charge)
}

pub(super) fn validate_removal(
    entry: &keepass::db::EntryRef<'_>,
    name: &str,
) -> Result<(), CoreError> {
    entry
        .attachment_data_by_name(name)
        .map(|_| ())
        .ok_or(CoreError::NotFound)
}

pub(super) fn addition_conflicts(
    entry: &keepass::db::EntryRef<'_>,
    name: &str,
    removals: &[&str],
) -> bool {
    entry.attachment_data_by_name(name).is_some() && !removals.contains(&name)
}

#[cfg(feature = "local-write")]
pub(super) fn fee(
    document: &KdbxDocument,
    mutation: &VaultMutation<'_>,
) -> Result<usize, CoreError> {
    let (id, name, data) = match mutation {
        VaultMutation::AddAttachment { id, name, data, .. } => (*id, *name, Some(*data)),
        VaultMutation::RemoveAttachment { id, name, .. } => (*id, *name, None),
        _ => return Ok(0),
    };
    let entry = document.entry_for_edit(id)?;
    if let Some(data) = data {
        vault_domain::input_policy::validate_attachment_name(name)?;
        if addition_conflicts(&entry, name, &[]) {
            return Err(CoreError::Conflict);
        }
        let total =
            document
                .database
                .iter_all_attachments()
                .try_fold(data.len(), |n, binary| {
                    n.checked_add(binary.data.get().len())
                        .ok_or(CoreError::ResourceLimit)
                })?;
        if total > payload::MAX_BINARY_BYTES || document.database.num_attachments() >= 1024 {
            return Err(CoreError::ResourceLimit);
        }
    } else {
        validate_removal(&entry, name)?;
    }
    entry
        .attachment_edit_allocation_charge(name.len(), data.map_or(0, <[u8]>::len))
        .ok_or(CoreError::ResourceLimit)
}
#[cfg(feature = "local-write")]
pub(super) fn apply(database: &mut Database, mutation: VaultMutation<'_>) -> Result<(), CoreError> {
    let (id, name, data) = match mutation {
        VaultMutation::AddAttachment { id, name, data, .. } => (id, name, Some(data)),
        VaultMutation::RemoveAttachment { id, name, .. } => (id, name, None),
        _ => return Err(CoreError::InvalidArgument),
    };
    let id = EntryId::from_uuid(id.parse().map_err(|_| CoreError::InvalidArgument)?);
    if !database.change_entry_attachment(id, name, data) {
        return Err(CoreError::Conflict);
    }
    Ok(())
}

#[cfg(all(test, feature = "local-write"))]
mod tests {
    use super::*;
    use std::sync::Arc;
    fn open(bytes: &[u8]) -> KdbxDocument {
        let credentials = UnlockCredentials {
            password: Some("synthetic attachment only"),
            keyfile: None,
        };
        let key = session_codec::SessionKey::new(&credentials).unwrap();
        let mut doc = decode_document(bytes, credentials).unwrap();
        doc.session_key = Some(key);
        doc
    }
    fn fixture() -> (KdbxDocument, String) {
        let mut db = Database::new();
        db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        let id = {
            let mut group = db.root_mut();
            let mut entry = group.add_entry();
            entry.set_protected("Password", "synthetic secret");
            entry.add_attachment("old.bin", Value::Unprotected(vec![7, 0, 255]));
            entry.id().uuid().to_string()
        };
        let mut bytes = Vec::new();
        db.save(
            &mut bytes,
            DatabaseKey::new().with_password("synthetic attachment only"),
        )
        .unwrap();
        (open(&bytes), id)
    }
    fn changed(doc: &KdbxDocument, command: VaultMutation<'_>) -> KdbxDocument {
        open(&structure::stage(doc, command).unwrap().encrypted)
    }
    #[test]
    fn attachment_over_sixteen_mib_uses_document_budget_and_roundtrips() {
        let (doc, id) = fixture();
        let data = vec![19u8; 17 * 1024 * 1024];
        let edited = changed(
            &doc,
            VaultMutation::AddAttachment {
                id: &id,
                name: "large.bin",
                data: &data,
                revision: 0,
            },
        );
        assert_eq!(edited.attachment_bytes(&id, "large.bin").unwrap(), data);
        assert_eq!(doc.attachments(&id, 0, 100).unwrap().0, 1);
    }

    #[test]
    fn creation_stages_fields_tags_and_protected_attachments_together_without_history() {
        let (original, old_id) = fixture();
        let fields = [vault_domain::FieldEdit {
            name: "Title".into(),
            value: "synthetic attachment creation".into(),
            protected: None,
            remove: false,
        }];
        let attachments = [
            vault_domain::NewAttachment {
                name: "new.bin",
                data: &[9, 0, 253],
            },
            vault_domain::NewAttachment {
                name: "empty.bin",
                data: &[],
            },
        ];
        let tags = ["synthetic-tag".to_owned()];
        let created = changed(
            &original,
            VaultMutation::CreateEntry {
                group: None,
                fields: &fields,
                tags: &tags,
                attachments: &attachments,
            },
        );
        assert_eq!(original.order.len(), 1);
        assert_eq!(original.database.num_attachments(), 1);
        assert_eq!(created.order.len(), 2);
        let id = created
            .order
            .iter()
            .find(|id| id.uuid().to_string() != old_id)
            .unwrap()
            .uuid()
            .to_string();
        let entry = created.selected_entry(&id).unwrap();
        assert_eq!(entry.tags, tags);
        assert!(
            entry
                .history
                .as_ref()
                .is_none_or(|h| h.get_entries().is_empty())
        );
        assert_eq!(
            created.attachment_bytes(&id, "new.bin").unwrap(),
            &[9, 0, 253]
        );
        assert!(
            created
                .attachment_bytes(&id, "empty.bin")
                .unwrap()
                .is_empty()
        );
        assert!(
            entry
                .attachment_data_by_name("new.bin")
                .unwrap()
                .is_protected()
        );
        assert_eq!(
            created.attachment_bytes(&old_id, "old.bin").unwrap(),
            &[7, 0, 255]
        );
    }

    #[test]
    fn creation_rejects_invalid_attachment_batch_without_partial_entry() {
        use vault_domain::NewAttachment;
        let (original, old_id) = fixture();
        let fields = [vault_domain::FieldEdit {
            name: "Title".into(),
            value: "synthetic rejected creation".into(),
            protected: None,
            remove: false,
        }];
        for attachments in [
            vec![
                NewAttachment {
                    name: "valid.bin",
                    data: &[1],
                },
                NewAttachment {
                    name: "../bad",
                    data: &[],
                },
            ],
            vec![
                NewAttachment {
                    name: "same.bin",
                    data: &[1],
                },
                NewAttachment {
                    name: "same.bin",
                    data: &[2],
                },
            ],
            vec![
                NewAttachment {
                    name: "many.bin",
                    data: &[]
                };
                1025
            ],
        ] {
            assert!(
                structure::stage(
                    &original,
                    VaultMutation::CreateEntry {
                        group: None,
                        fields: &fields,
                        tags: &[],
                        attachments: &attachments,
                    }
                )
                .is_err()
            );
        }
        let too_big = vec![0; payload::MAX_BINARY_BYTES + 1];
        assert!(matches!(
            structure::stage(
                &original,
                VaultMutation::CreateEntry {
                    group: None,
                    fields: &fields,
                    tags: &[],
                    attachments: &[NewAttachment {
                        name: "oversize.bin",
                        data: &too_big
                    }],
                }
            ),
            Err(CoreError::ResourceLimit)
        ));
        assert_eq!(original.order.len(), 1);
        assert_eq!(original.database.num_attachments(), 1);
        assert_eq!(
            original.attachment_bytes(&old_id, "old.bin").unwrap(),
            &[7, 0, 255]
        );
    }
    #[test]
    fn staged_field_edit_removes_named_attachment_in_one_candidate() {
        let (original, id) = fixture();
        let staged =
            super::editing::stage_fields(&original, &id, &[], None, None, &["old.bin"]).unwrap();
        let changed = open(&staged.encrypted);
        assert_eq!(changed.attachments(&id, 0, 100).unwrap().0, 0);
        assert_eq!(changed.history_page(&id, 0, 100).unwrap().0, 1);
        assert_eq!(original.attachments(&id, 0, 100).unwrap().0, 1);
        assert!(matches!(
            super::editing::stage_fields(&original, &id, &[], None, None, &["missing.bin"]),
            Err(vault_domain::CoreError::NotFound)
        ));
    }
    #[test]
    fn entry_draft_combines_fields_tags_attachment_replace_and_one_history() {
        let (original, id) = fixture();
        let changes = [vault_domain::FieldEdit {
            name: "Title".into(),
            value: "synthetic atomic edit".into(),
            protected: None,
            remove: false,
        }];
        let additions = [
            vault_domain::NewAttachment {
                name: "old.bin",
                data: &[3, 2, 1],
            },
            vault_domain::NewAttachment {
                name: "empty.bin",
                data: &[],
            },
        ];
        let tags = ["synthetic-edit".to_owned()];
        let staged = super::editing::stage_entry(
            &original,
            vault_domain::EntryEdit {
                id: &id,
                fields: &changes,
                group: None,
                tags: Some(&tags),
                remove_attachments: &["old.bin"],
                add_attachments: &additions,
            },
        )
        .unwrap();
        let edited = open(&staged.encrypted);
        assert_eq!(edited.history_page(&id, 0, 100).unwrap().0, 1);
        assert_eq!(edited.attachment_bytes(&id, "old.bin").unwrap(), &[3, 2, 1]);
        assert!(
            edited
                .attachment_bytes(&id, "empty.bin")
                .unwrap()
                .is_empty()
        );
        let entry = edited.selected_entry(&id).unwrap();
        assert_eq!(
            entry.fields.get("Title").unwrap().get(),
            "synthetic atomic edit"
        );
        assert_eq!(entry.tags, tags);
        assert!(
            entry
                .attachment_data_by_name("old.bin")
                .unwrap()
                .is_protected()
        );
        let previous = entry.historical(0).unwrap();
        assert_eq!(
            previous.attachment_data_by_name("old.bin").unwrap().get(),
            &[7, 0, 255]
        );
        assert!(previous.attachment_data_by_name("empty.bin").is_none());
        assert!(!previous.fields.contains_key("Title"));
        assert_eq!(
            original.attachment_bytes(&id, "old.bin").unwrap(),
            &[7, 0, 255]
        );
        assert_eq!(original.history_page(&id, 0, 100).unwrap().0, 0);
    }
    #[test]
    fn invalid_added_attachment_rejects_whole_entry_draft_and_attachment_only_edit_works() {
        let (original, id) = fixture();
        let changes = [vault_domain::FieldEdit {
            name: "Title".into(),
            value: "synthetic rejected edit".into(),
            protected: None,
            remove: false,
        }];
        let edit = vault_domain::EntryEdit {
            id: &id,
            fields: &changes,
            group: None,
            tags: None,
            remove_attachments: &[],
            add_attachments: &[],
        };
        for name in ["old.bin", "../bad"] {
            assert!(
                super::editing::stage_entry(
                    &original,
                    vault_domain::EntryEdit {
                        add_attachments: &[vault_domain::NewAttachment { name, data: &[1] }],
                        ..edit
                    }
                )
                .is_err()
            );
        }
        let staged = super::editing::stage_entry(
            &original,
            vault_domain::EntryEdit {
                fields: &[],
                add_attachments: &[vault_domain::NewAttachment {
                    name: "new.bin",
                    data: &[1],
                }],
                ..edit
            },
        )
        .unwrap();
        let edited = open(&staged.encrypted);
        assert_eq!(edited.history_page(&id, 0, 100).unwrap().0, 1);
        assert_eq!(edited.attachment_bytes(&id, "new.bin").unwrap(), &[1]);
        assert_eq!(
            edited.attachment_bytes(&id, "old.bin").unwrap(),
            &[7, 0, 255]
        );
        assert_eq!(original.history_page(&id, 0, 100).unwrap().0, 0);
        assert!(
            !original
                .selected_entry(&id)
                .unwrap()
                .fields
                .contains_key("Title")
        );
    }
    #[test]
    fn add_remove_and_history_restore_preserve_binary_bytes_protection_and_previous_model() {
        let (original, id) = fixture();
        let added = changed(
            &original,
            VaultMutation::AddAttachment {
                id: &id,
                name: "new.bin",
                data: &[9, 0, 253],
                revision: 0,
            },
        );
        assert_eq!(original.attachments(&id, 0, 100).unwrap().0, 1);
        assert_eq!(
            added.attachment_bytes(&id, "new.bin").unwrap(),
            &[9, 0, 253]
        );
        assert!(
            added
                .selected_entry(&id)
                .unwrap()
                .attachment_data_by_name("new.bin")
                .unwrap()
                .is_protected()
        );
        let removed = changed(
            &added,
            VaultMutation::RemoveAttachment {
                id: &id,
                name: "old.bin",
                revision: 1,
            },
        );
        assert!(matches!(
            removed.attachment_bytes(&id, "old.bin"),
            Err(CoreError::NotFound)
        ));
        assert_eq!(removed.database.num_attachments(), 2);
        assert_eq!(
            removed
                .selected_entry(&id)
                .unwrap()
                .historical(1)
                .unwrap()
                .attachment_data_by_name("old.bin")
                .unwrap()
                .get(),
            &[7, 0, 255]
        );
        let restored = changed(
            &removed,
            VaultMutation::RestoreHistory {
                id: &id,
                index: 0,
                revision: 2,
            },
        );
        assert_eq!(
            restored.attachment_bytes(&id, "old.bin").unwrap(),
            &[7, 0, 255]
        );
        assert_eq!(restored.history_page(&id, 0, 100).unwrap().0, 3);
        assert_eq!(restored.database.num_attachments(), 2);
    }
    #[test]
    fn empty_binary_is_valid_but_duplicate_unsafe_names_and_oversize_are_refused_without_changes() {
        let (doc, id) = fixture();
        let empty = changed(
            &doc,
            VaultMutation::AddAttachment {
                id: &id,
                name: "empty.bin",
                data: &[],
                revision: 0,
            },
        );
        assert!(empty.attachment_bytes(&id, "empty.bin").unwrap().is_empty());
        assert!(matches!(
            structure::stage(
                &doc,
                VaultMutation::AddAttachment {
                    id: &id,
                    name: "old.bin",
                    data: &[1],
                    revision: 0
                }
            ),
            Err(CoreError::Conflict)
        ));
        for name in ["../outside", ".", "..", "", "bad\\name", "bad\nname"] {
            assert!(matches!(
                structure::stage(
                    &doc,
                    VaultMutation::AddAttachment {
                        id: &id,
                        name,
                        data: &[],
                        revision: 0
                    }
                ),
                Err(CoreError::InvalidArgument)
            ));
        }
        assert!(matches!(
            structure::stage(
                &doc,
                VaultMutation::RemoveAttachment {
                    id: &id,
                    name: "absent",
                    revision: 0
                }
            ),
            Err(CoreError::NotFound)
        ));
        let too_big = vec![0; payload::MAX_BINARY_BYTES + 1];
        assert!(matches!(
            structure::stage(
                &doc,
                VaultMutation::AddAttachment {
                    id: &id,
                    name: "oversize.bin",
                    data: &too_big,
                    revision: 0
                }
            ),
            Err(CoreError::ResourceLimit)
        ));
        assert_eq!(doc.attachments(&id, 0, 100).unwrap().0, 1);
    }
    #[test]
    fn prospective_binary_and_history_reservation_refuses_before_any_model_copy() {
        let (doc, id) = fixture();
        let encoded = session_codec::encode(&doc).unwrap();
        let credentials = UnlockCredentials {
            password: Some("synthetic attachment only"),
            keyfile: None,
        };
        let pool = Arc::new(resident::Budget::new(256 * 1024, 256 * 1024));
        let key = session_codec::SessionKey::new(&credentials).unwrap();
        let mut doc = decode_document_with_budget(&encoded, credentials, pool.clone()).unwrap();
        doc.session_key = Some(key);
        let blocker = pool.reserve(256 * 1024 - doc._resident.charged()).unwrap();
        assert!(matches!(
            structure::stage(
                &doc,
                VaultMutation::AddAttachment {
                    id: &id,
                    name: "new.bin",
                    data: &[1, 2],
                    revision: 0
                }
            ),
            Err(CoreError::ResourceLimit)
        ));
        assert_eq!(doc.attachments(&id, 0, 100).unwrap().0, 1);
        drop(blocker);
        assert!(
            structure::stage(
                &doc,
                VaultMutation::AddAttachment {
                    id: &id,
                    name: "new.bin",
                    data: &[1, 2],
                    revision: 0
                }
            )
            .is_ok()
        );
    }
}
