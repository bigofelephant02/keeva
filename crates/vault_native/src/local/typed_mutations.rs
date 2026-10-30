//! Typed command conversion and snapshot admission. No platform business policy.
use super::*;
use crate::api::*;
use vault_domain::VaultMutation;

fn text(value: &str, maximum: usize) -> Result<(), Status> {
    if value.trim().is_empty() || value.len() > maximum || value.contains('\0') {
        Err(Status::InvalidArgument)
    } else {
        Ok(())
    }
}
fn tags(values: &[String], allow_empty: bool) -> Result<(), Status> {
    if values.len() > 64 || (!allow_empty && values.is_empty()) {
        return Err(Status::InvalidArgument);
    }
    for value in values {
        text(value, 4096)?;
    }
    Ok(())
}
fn entry_operations(input: &[BridgeEntryMutation]) -> Result<Vec<VaultMutation<'_>>, Status> {
    if input.is_empty() || input.len() > 100 {
        return Err(Status::InvalidArgument);
    }
    let mut seen = std::collections::BTreeSet::new();
    input
        .iter()
        .map(|operation| {
            text(&operation.id, 256)?;
            if !seen.insert(&operation.id) {
                return Err(Status::InvalidArgument);
            }
            use BridgeEntryMutationKind as Kind;
            if operation.kind != Kind::Move && operation.target_group.is_some() {
                return Err(Status::InvalidArgument);
            }
            if !matches!(operation.kind, Kind::AddTags | Kind::RemoveTags)
                && !operation.tags.is_empty()
            {
                return Err(Status::InvalidArgument);
            }
            let id = operation.id.as_str();
            Ok(match operation.kind {
                Kind::Copy => VaultMutation::CopyEntry { id },
                Kind::Move => {
                    let group = operation
                        .target_group
                        .as_deref()
                        .ok_or(Status::InvalidArgument)?;
                    text(group, 256)?;
                    VaultMutation::MoveEntry { id, group }
                }
                Kind::AddTags => {
                    tags(&operation.tags, false)?;
                    VaultMutation::AddTags {
                        id,
                        tags: &operation.tags,
                    }
                }
                Kind::RemoveTags => {
                    tags(&operation.tags, false)?;
                    VaultMutation::RemoveTags {
                        id,
                        tags: &operation.tags,
                    }
                }
                Kind::Trash => VaultMutation::TrashEntry { id },
                Kind::Restore => VaultMutation::RestoreEntry { id },
                Kind::Delete => VaultMutation::DeleteEntry { id },
            })
        })
        .collect()
}
fn entry_high_risk(input: &[BridgeEntryMutation]) -> bool {
    input
        .iter()
        .any(|op| op.kind == BridgeEntryMutationKind::Delete)
        || (input.len() >= 2
            && input
                .iter()
                .any(|op| op.kind == BridgeEntryMutationKind::Trash))
}
fn perform(
    request: &BridgeSafeSaveRequest,
    expected_revision: u64,
    policy: &BridgeSafeSavePolicy,
    mutation: VaultMutation<'_>,
    high_risk: bool,
) -> Result<SaveStatus, Status> {
    requested_scopes(policy)?;
    let r = exact_registration(request)?;
    let c = validate(&r)?;
    let state = c.host.save_status(c.binding).map_err(Status::from)?;
    if state.revision != expected_revision
        || (high_risk
            && (state.phase != SavePhase::Clean || state.revision != state.saved_revision))
    {
        return Err(Status::Conflict);
    }
    let mask = if high_risk { 7 } else { 3 };
    let now = if high_risk {
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map_err(|_| Status::Internal)?
            .as_secs()
    } else {
        0
    };
    let mut accepted = None;
    invoke(&r, mask, true, |vault, recovery, backup| {
        let (fd, mut fence) = unsafe { scope(vault)? };
        fence.preliminary = Some((
            c.host.clone(),
            c.token,
            c.binding,
            r.authority,
            expected_revision,
        ));
        let original = c
            .file
            .bind(fd, &fence)
            .map_err(storage)?
            .read_snapshot(&c.name)
            .map_err(storage)?;
        c.host
            .save_check_base(c.binding, &original)
            .map_err(Status::from)?;
        if high_risk {
            let (bfd, mut bfence) = unsafe { scope(backup) }.map_err(|_| Status::BackupFailed)?;
            bfence.preliminary = Some((
                c.host.clone(),
                c.token,
                c.binding,
                r.authority,
                expected_revision,
            ));
            let id = backup_vault_id(c.id);
            let workspace = vault_storage::backup::BackupWorkspace::bind(
                bfd,
                &bfence,
                &id,
                policy.retention_limit as usize,
            )
            .map_err(|_| Status::BackupFailed)?;
            workspace
                .ensure_snapshot(
                    now,
                    vault_application::backup::BackupKind::HighRisk,
                    &original.bytes,
                )
                .map_err(|_| Status::BackupFailed)?;
            bfence.check().map_err(|_| Status::StaleEpoch)?;
        }
        drop(original);
        #[cfg(test)]
        if let Some(inject) = BEFORE_PREPARE.with(|hook| hook.borrow_mut().take()) {
            inject();
        }
        // Core compares the caller's revision in the very lock that reserves
        // Encoding, before staging/encrypting/publishing the durable candidate.
        accepted = Some(unsafe { mutate_scoped(&c, recovery, mutation, Some(expected_revision)) }?);
        Ok(())
    })?;
    validate(&r).map_err(|_| Status::CommitUncertain)?;
    let accepted = accepted.ok_or(Status::CommitUncertain)?;
    if accepted.revision
        != expected_revision
            .checked_add(1)
            .ok_or(Status::ResourceLimit)?
        || accepted.phase != SavePhase::Dirty
    {
        return Err(Status::CommitUncertain);
    }
    Ok(accepted)
}
pub(crate) fn mutate_entries_typed(
    request: &BridgeSafeSaveRequest,
    expected_revision: u64,
    input: &[BridgeEntryMutation],
    policy: &BridgeSafeSavePolicy,
) -> Result<SaveStatus, Status> {
    let operations = entry_operations(input)?;
    perform(
        request,
        expected_revision,
        policy,
        VaultMutation::Batch {
            operations: &operations,
        },
        entry_high_risk(input),
    )
}
pub(crate) fn mutate_group_typed(
    request: &BridgeSafeSaveRequest,
    expected_revision: u64,
    input: &BridgeGroupMutation,
    policy: &BridgeSafeSavePolicy,
) -> Result<SaveStatus, Status> {
    use BridgeGroupMutationKind as Kind;
    if input.kind != Kind::Create && input.id.is_none() {
        return Err(Status::InvalidArgument);
    }
    if let Some(id) = &input.id {
        text(id, 256)?;
    }
    if let Some(parent) = &input.parent {
        text(parent, 256)?;
    }
    if let Some(name) = &input.name {
        text(name, 4096)?;
    }
    if let Some(values) = &input.tags {
        tags(values, true)?;
    }
    let id = input.id.as_deref().unwrap_or_default();
    let mutation = match input.kind {
        Kind::Create => {
            if input.id.is_some() || input.tags.is_some() {
                return Err(Status::InvalidArgument);
            }
            VaultMutation::CreateGroup {
                parent: input.parent.as_deref(),
                name: input.name.as_deref().ok_or(Status::InvalidArgument)?,
            }
        }
        Kind::Rename => {
            if input.parent.is_some() {
                return Err(Status::InvalidArgument);
            }
            VaultMutation::RenameGroup {
                id,
                name: input.name.as_deref().ok_or(Status::InvalidArgument)?,
                tags: input.tags.as_deref(),
            }
        }
        Kind::Move => {
            if input.name.is_some() || input.tags.is_some() {
                return Err(Status::InvalidArgument);
            }
            VaultMutation::MoveGroup {
                id,
                parent: input.parent.as_deref().ok_or(Status::InvalidArgument)?,
            }
        }
        kind => {
            if input.parent.is_some() || input.name.is_some() || input.tags.is_some() {
                return Err(Status::InvalidArgument);
            }
            match kind {
                Kind::Trash => VaultMutation::TrashGroup { id },
                Kind::Restore => VaultMutation::RestoreGroup { id },
                Kind::Delete => VaultMutation::DeleteGroup { id },
                _ => unreachable!(),
            }
        }
    };
    perform(
        request,
        expected_revision,
        policy,
        mutation,
        input.kind == Kind::Delete,
    )
}
pub(crate) fn mutate_metadata_typed(
    request: &BridgeSafeSaveRequest,
    expected_revision: u64,
    input: &BridgeVaultMetadataMutation,
    policy: &BridgeSafeSavePolicy,
) -> Result<SaveStatus, Status> {
    if input.name.is_none()
        && input.history_max_items.is_none()
        && input.history_max_size.is_none()
        && input.recycle_bin_enabled.is_none()
    {
        return Err(Status::InvalidArgument);
    }
    if let Some(name) = &input.name {
        text(name, 4096)?;
    }
    let high_risk = input.history_max_items.is_some() || input.history_max_size.is_some();
    if high_risk && !input.confirm_history_pruning {
        return Err(Status::InvalidArgument);
    }
    perform(
        request,
        expected_revision,
        policy,
        VaultMutation::EditMetadata {
            revision: expected_revision,
            edit: vault_domain::VaultMetadataEdit {
                name: input.name.as_deref(),
                history_max_items: input.history_max_items,
                history_max_size: input.history_max_size,
                recycle_bin_enabled: input.recycle_bin_enabled,
                confirm_history_pruning: input.confirm_history_pruning,
            },
        },
        high_risk,
    )
}
pub(crate) fn mutate_entry_content_typed(
    request: &BridgeSafeSaveRequest,
    expected_revision: u64,
    input: &BridgeEntryContentMutation,
    policy: &BridgeSafeSavePolicy,
) -> Result<SaveStatus, Status> {
    text(&input.id, 256)?;
    use BridgeEntryContentMutationKind as Kind;
    let mutation = match input.kind {
        Kind::RestoreHistory | Kind::DeleteHistory => {
            if input.name.is_some() {
                return Err(Status::InvalidArgument);
            }
            let index = input.index.ok_or(Status::InvalidArgument)?;
            if input.kind == Kind::DeleteHistory {
                VaultMutation::DeleteHistory {
                    id: &input.id,
                    index,
                    revision: expected_revision,
                }
            } else {
                VaultMutation::RestoreHistory {
                    id: &input.id,
                    index,
                    revision: expected_revision,
                }
            }
        }
        kind => {
            if input.index.is_some() {
                return Err(Status::InvalidArgument);
            }
            let name = input.name.as_deref().ok_or(Status::InvalidArgument)?;
            text(name, 4096)?;
            match kind {
                Kind::RemoveAttachment => VaultMutation::RemoveAttachment {
                    id: &input.id,
                    name,
                    revision: expected_revision,
                },
                Kind::RemoveField => VaultMutation::RemoveField {
                    id: &input.id,
                    name,
                    revision: expected_revision,
                },
                _ => unreachable!(),
            }
        }
    };
    perform(
        request,
        expected_revision,
        policy,
        mutation,
        input.kind == Kind::DeleteHistory,
    )
}
pub(crate) fn empty_recycle_bin_typed(
    request: &BridgeSafeSaveRequest,
    expected_revision: u64,
    policy: &BridgeSafeSavePolicy,
) -> Result<SaveStatus, Status> {
    perform(
        request,
        expected_revision,
        policy,
        VaultMutation::EmptyRecycleBin,
        true,
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    fn entry(kind: BridgeEntryMutationKind, id: &str) -> BridgeEntryMutation {
        BridgeEntryMutation {
            kind,
            id: id.into(),
            target_group: None,
            tags: vec![],
        }
    }
    #[test]
    fn rust_owns_destructive_risk_even_with_daily_backup_disabled() {
        use BridgeEntryMutationKind as Kind;
        assert!(entry_high_risk(&[entry(Kind::Delete, "one")]));
        assert!(!entry_high_risk(&[entry(Kind::Trash, "one")]));
        assert!(entry_high_risk(&[
            entry(Kind::Trash, "one"),
            entry(Kind::Trash, "two")
        ]));
        for kind in [
            Kind::Copy,
            Kind::Move,
            Kind::AddTags,
            Kind::RemoveTags,
            Kind::Restore,
        ] {
            assert!(!entry_high_risk(&[entry(kind, "one"), entry(kind, "two")]));
        }
    }
    #[test]
    fn typed_batch_rejects_duplicates_and_irrelevant_fields_before_io() {
        use BridgeEntryMutationKind as Kind;
        assert!(entry_operations(&[]).is_err());
        assert!(entry_operations(&[entry(Kind::Delete, "one"), entry(Kind::Copy, "one")]).is_err());
        let mut wrong = entry(Kind::Trash, "one");
        wrong.tags.push("unexpected".into());
        assert!(entry_operations(&[wrong]).is_err());
        assert!(matches!(
            entry_operations(&[entry(Kind::Copy, "one")]).unwrap()[0],
            VaultMutation::CopyEntry { .. }
        ));
    }
}
