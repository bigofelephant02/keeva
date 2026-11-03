//! One typed draft, one durable candidate, one authoritative accepted identity.
use super::*;
use crate::api::{BridgeEntryWorkspace, BridgeSafeSaveRequest};
use vault_domain::{EntryEdit, FieldEdit, NewAttachment, VaultMutation};

fn identifier(value: &str) -> Result<(), Status> {
    if value.is_empty() || value.len() > 256 || value.contains('\0') {
        Err(Status::InvalidArgument)
    } else {
        Ok(())
    }
}
pub(crate) fn commit_entry_workspace_typed(
    request: &BridgeSafeSaveRequest,
    expected: u64,
    mut input: zeroize::Zeroizing<BridgeEntryWorkspace>,
) -> Result<(SaveStatus, String), Status> {
    if input.fields.len() > 256 || input.remove_attachments.len() > 1024 {
        return Err(Status::ResourceLimit);
    }
    if let Some(id) = &input.id {
        identifier(id)?;
    }
    if let Some(group) = &input.group {
        identifier(group)?;
    }
    if let Some(tags) = &input.tags
        && (tags.len() > 64
            || tags
                .iter()
                .any(|s| s.trim().is_empty() || s.len() > 4096 || s.contains('\0')))
    {
        return Err(Status::InvalidArgument);
    }
    let mut names = std::collections::BTreeSet::new();
    let mut fields = Vec::with_capacity(input.fields.len());
    let mut total = 0usize;
    let creating = input.id.is_none();
    // Product creation requires an explicit supported type. Legacy entries can
    // remain unclassified and are never rewritten merely by being opened.
    if creating && !input.fields.iter().any(|field|
        field.name == "Keeplune.Type" && field.value == "login"
            && field.protected != Some(true) && !field.remove)
    {
        return Err(Status::InvalidArgument);
    }
    for field in &mut input.fields {
        if field.name.is_empty()
            || field.name.len() > 4096
            || field.name.contains('\0')
            || !names.insert(field.name.clone())
            || field.value.len() > vault_domain::MAX_INTERACTIVE_FIELD_BYTES
            || (creating && field.remove)
        {
            return Err(Status::InvalidArgument);
        }
        total = total
            .checked_add(field.name.len() + field.value.len())
            .ok_or(Status::ResourceLimit)?;
        if total > 4 * 1024 * 1024 {
            return Err(Status::ResourceLimit);
        }
        fields.push(FieldEdit {
            name: std::mem::take(&mut field.name),
            value: std::mem::take(&mut field.value),
            protected: field.protected,
            remove: field.remove,
        });
    }
    for name in &input.remove_attachments {
        attachment_staging::name_valid(name)?;
    }
    if input.id.is_none() && !input.remove_attachments.is_empty() {
        return Err(Status::InvalidArgument);
    }
    let lease = attachment_staging::borrow(request, &input.attachment_tokens)?;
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
    let r = exact_registration(request)?;
    let c = validate(&r)?;
    if c.host
        .save_status(c.binding)
        .map_err(Status::from)?
        .revision
        != expected
    {
        return Err(Status::Conflict);
    }
    let mut accepted = None;
    invoke(&r, 3, true, |vault, recovery, _| {
        let (fd, mut fence) = unsafe { scope(vault)? };
        fence.preliminary = Some((c.host.clone(), c.token, c.binding, r.authority, expected));
        let original = c
            .file
            .bind(fd, &fence)
            .map_err(storage)?
            .read_snapshot(&c.name)
            .map_err(storage)?;
        c.host
            .save_check_base(c.binding, &original)
            .map_err(Status::from)?;
        drop(original);
        #[cfg(test)]
        if let Some(inject) = BEFORE_PREPARE.with(|hook| hook.borrow_mut().take()) {
            inject();
        }
        let (fd, fence) = unsafe { scope(recovery)? };
        let store = c.recovery.bind(fd, &fence).map_err(storage)?;
        let tracked = Tracked {
            inner: &store,
            error: AtomicU32::new(0),
        };
        let group_only = input.id.is_some()
            && input.group.is_some()
            && fields.is_empty()
            && input.tags.is_none()
            && removals.is_empty()
            && additions.is_empty();
        let result = if let (true, Some(id), Some(group)) = (group_only, &input.id, &input.group) {
            // A workspace containing only a move remains the existing
            // reversible structural transaction, without an entry-history copy.
            c.host
                .mutate_recoverable_revision(
                    c.token,
                    c.binding,
                    VaultMutation::MoveEntry { id, group },
                    c.id,
                    &tracked,
                    expected,
                )
                .map(|plan| (plan, id.clone()))
        } else if let Some(id) = &input.id {
            c.host
                .edit_prepare_recoverable_with_attachments(
                    c.token,
                    c.binding,
                    expected,
                    EntryEdit {
                        id,
                        fields: &fields,
                        group: input.group.as_deref(),
                        tags: input.tags.as_deref(),
                        remove_attachments: &removals,
                        add_attachments: &additions,
                    },
                    c.id,
                    &tracked,
                )
                .map(|plan| (plan, id.clone()))
        } else {
            c.host.create_entry_recoverable_revision(
                c.token,
                c.binding,
                VaultMutation::CreateEntry {
                    group: input.group.as_deref(),
                    fields: &fields,
                    tags: input.tags.as_deref().unwrap_or(&[]),
                    attachments: &additions,
                },
                c.id,
                &tracked,
                expected,
            )
        };
        let (plan, id) = result.map_err(|error| match tracked.error.load(Ordering::Relaxed) {
            0 => fence.error(Status::from(error)),
            9 => Status::ResourceLimit,
            10 => Status::Conflict,
            _ => fence.error(Status::RecoveryRequired),
        })?;
        // Durable acceptance has happened. Consuming before transport/cancel
        // prevents retrying the same attachment into a second candidate.
        lease.consume();
        let state = c
            .host
            .save_cancel_prepared_status(plan.ticket)
            .map_err(|_| Status::CommitUncertain)?;
        accepted = Some((state, id));
        Ok(())
    })?;
    validate(&r).map_err(|_| Status::CommitUncertain)?;
    let (state, id) = accepted.ok_or(Status::CommitUncertain)?;
    if state.phase != SavePhase::Dirty
        || state.revision != expected.checked_add(1).ok_or(Status::ResourceLimit)?
    {
        return Err(Status::CommitUncertain);
    }
    Ok((state, id))
}
pub(crate) fn add_entry_attachment_typed(
    request: &BridgeSafeSaveRequest,
    expected: u64,
    id: &str,
    token: String,
) -> Result<SaveStatus, Status> {
    commit_entry_workspace_typed(
        request,
        expected,
        zeroize::Zeroizing::new(BridgeEntryWorkspace {
            id: Some(id.into()),
            group: None,
            tags: None,
            fields: Vec::new(),
            remove_attachments: Vec::new(),
            attachment_tokens: vec![token],
        }),
    )
    .map(|(state, _)| state)
}
pub(crate) fn discard_staged_attachments_typed(
    request: &BridgeSafeSaveRequest,
    tokens: &[String],
) -> Result<(), Status> {
    attachment_staging::discard(request, tokens)
}
