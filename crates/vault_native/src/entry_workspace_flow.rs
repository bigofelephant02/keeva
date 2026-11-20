use crate::{Status, api::BridgeEntryWorkspace};
use vault_application::{
    CoreHost, SessionToken,
    save::{RecoveryId, RecoveryStore, SavePlan},
};
use vault_domain::{CoreError, EntryEdit, FieldEdit, NewAttachment, VaultMutation};

pub(crate) fn workspace_fields(input: &mut BridgeEntryWorkspace) -> Result<Vec<FieldEdit>, Status> {
    crate::draft_submission::validate_workspace(input)?;
    Ok(input.fields.iter_mut().map(|field| FieldEdit {
        protected: (field.name == "otp" && !field.remove).then_some(true).or(field.protected),
        name: std::mem::take(&mut field.name),
        value: std::mem::take(&mut field.value),
        remove: field.remove,
    }).collect())
}

#[allow(clippy::too_many_arguments)]
pub(crate) fn prepare_workspace(
    host: &CoreHost,
    token: SessionToken,
    binding: u64,
    expected: u64,
    input: &BridgeEntryWorkspace,
    fields: &[FieldEdit],
    removals: &[&str],
    additions: &[NewAttachment<'_>],
    recovery_id: RecoveryId,
    store: &dyn RecoveryStore,
) -> Result<(SavePlan, String), CoreError> {
    let group_only = input.id.is_some()
        && input.group.is_some()
        && fields.is_empty()
        && input.tags.is_none()
        && removals.is_empty()
        && additions.is_empty();
    if let (true, Some(id), Some(group)) = (group_only, &input.id, &input.group) {
        // A workspace containing only a move remains the existing
        // reversible structural transaction, without an entry-history copy.
        host.mutate_recoverable_revision(
            token,
            binding,
            VaultMutation::MoveEntry { id, group },
            recovery_id,
            store,
            expected,
        )
        .map(|plan| (plan, id.clone()))
    } else if let Some(id) = &input.id {
        host.edit_prepare_recoverable_with_attachments(
            token,
            binding,
            expected,
            EntryEdit {
                id,
                fields,
                group: input.group.as_deref(),
                tags: input.tags.as_deref(),
                remove_attachments: removals,
                add_attachments: additions,
            },
            recovery_id,
            store,
        )
        .map(|plan| (plan, id.clone()))
    } else {
        host.create_entry_recoverable_revision(
            token,
            binding,
            VaultMutation::CreateEntry {
                group: input.group.as_deref(),
                fields,
                tags: input.tags.as_deref().unwrap_or(&[]),
                attachments: additions,
            },
            recovery_id,
            store,
            expected,
        )
    }
}

pub(crate) fn commit(
    request: &crate::api::BridgeSafeSaveRequest,
    expected: u64,
    mut input: zeroize::Zeroizing<BridgeEntryWorkspace>,
) -> Result<(vault_application::save::SaveStatus, String), Status> {
    use crate::mutation_admission::{Admission, with_mutation_scope};
    let fields = workspace_fields(&mut input)?;
    if !crate::attachment_handoff::workspace_attachment_count_allowed(input.attachment_tokens.len()) {
        return Err(Status::ResourceLimit);
    }
    #[cfg(unix)]
    let lease = crate::local::borrow_attachments(request, &input.attachment_tokens)?;
    #[cfg(windows)]
    let lease = crate::attachment_stage_store::borrow(request, &input.attachment_tokens, || {
        crate::document_entry::windows_save_scope::validate_attachment_request(request)
    })?;
    let additions: Vec<_> = lease
        .items
        .iter()
        .map(|a| NewAttachment {
            name: &a.name,
            data: &a.bytes,
        })
        .collect();
    let removals: Vec<_> = input
        .remove_attachments
        .iter()
        .map(String::as_str)
        .collect();
    let result = with_mutation_scope(
        request,
        expected,
        None,
        Admission::CleanWorkspace,
        |flow, id, store| {
            let accepted = prepare_workspace(
                flow.host,
                flow.token,
                flow.binding,
                expected,
                &input,
                &fields,
                &removals,
                &additions,
                id,
                store,
            )?;
            // Recovery publication consumes the attachment even if returning the receipt fails.
            lease.consume();
            Ok(accepted)
        },
    )?;
    if result.1.is_empty()
        || result.1.len() > 128
        || input.id.as_ref().is_some_and(|id| id != &result.1)
    {
        return Err(Status::CommitUncertain);
    }
    Ok(result)
}
