//! Shared typed mutation conversion and risk classification.
use crate::mutation_flow::{
    attachment_removal_name, entry_high_risk, entry_operations, group_mutation, text,
};
use crate::{Status, api::*};
use vault_application::save::SaveStatus;
use vault_domain::VaultMutation;

fn perform(
    request: &BridgeSafeSaveRequest,
    expected_revision: u64,
    policy: &BridgeSafeSavePolicy,
    mutation: VaultMutation<'_>,
    high_risk: bool,
) -> Result<SaveStatus, Status> {
    use crate::mutation_admission::{Admission, with_mutation_scope};
    let operations = match &mutation {
        VaultMutation::Batch { operations } => *operations,
        _ => std::slice::from_ref(&mutation),
    };
    let removals: Vec<_> = operations.iter().filter_map(VaultMutation::recycle_removal).collect();
    let restores: Vec<_> = operations.iter().filter_map(VaultMutation::recycle_restore).collect();
    let admission = match &mutation {
        VaultMutation::RestoreHistory { id, index, .. } => Admission::History {
            id: *id,
            index: *index,
            deleting: false,
        },
        VaultMutation::DeleteHistory { id, index, .. } => Admission::History {
            id: *id,
            index: *index,
            deleting: true,
        },
        VaultMutation::AddAttachment { id, .. } => {
            Admission::Attachment { id: *id }
        }
        VaultMutation::RemoveAttachment { id, name, .. } => {
            Admission::AttachmentRemoval { id, name }
        }
        VaultMutation::EmptyRecycleBin => Admission::EmptyRecycleBin,
        _ if !removals.is_empty() || !restores.is_empty() => Admission::Recycle {
            removals: &removals,
            restores: &restores,
            high_risk,
        },
        _ if high_risk => Admission::HighRisk,
        _ => Admission::Ordinary,
    };
    with_mutation_scope(
        request,
        expected_revision,
        Some(policy),
        admission,
        |flow, id, store| {
            flow.host
                .mutate_recoverable_revision(
                    flow.token,
                    flow.binding,
                    mutation,
                    id,
                    store,
                    expected_revision,
                )
                .map(|plan| (plan, ()))
        },
    )
    .map(|(state, ())| state)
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
    perform(
        request,
        expected_revision,
        policy,
        group_mutation(input)?,
        input.kind == BridgeGroupMutationKind::Delete,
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
    if input
        .name
        .as_deref()
        .is_some_and(|name| !crate::interaction_policy::valid_vault_name(name))
    {
        return Err(Status::InvalidArgument);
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
    use BridgeEntryContentMutationKind as Kind;
    let mutation = match input.kind {
        Kind::RestoreHistory | Kind::DeleteHistory => {
            text(&input.id, 256)?;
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
        Kind::RemoveAttachment => {
            VaultMutation::RemoveAttachment {
                id: &input.id,
                name: attachment_removal_name(input)?,
                revision: expected_revision,
            }
        }
    };
    perform(
        request,
        expected_revision,
        policy,
        mutation,
        false,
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
        false,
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
        let mut invalid_tags = entry(Kind::AddTags, "two");
        invalid_tags.tags = vec!["same".into(), "same".into()];
        assert!(matches!(
            entry_operations(&[entry(Kind::Copy, "one"), invalid_tags]),
            Err(Status::InvalidArgument)
        ));
        assert!(matches!(
            entry_operations(&[entry(Kind::Copy, "one")]).unwrap()[0],
            VaultMutation::CopyEntry { .. }
        ));
    }
}
