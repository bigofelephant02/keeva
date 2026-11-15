//! One typed draft, one durable candidate, one authoritative accepted identity.
use super::*;
use crate::api::{BridgeEntryWorkspace, BridgeSafeSaveRequest};
use vault_domain::NewAttachment;

pub(crate) fn commit_entry_workspace_typed(
    request: &BridgeSafeSaveRequest,
    expected: u64,
    mut input: zeroize::Zeroizing<BridgeEntryWorkspace>,
) -> Result<(SaveStatus, String), Status> {
    let fields = crate::entry_workspace_flow::workspace_fields(&mut input)?;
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
        let mut original_scope = unsafe { OriginalScope::borrow(vault)? };
        read_checked_original(&c, &mut original_scope, r.authority, expected)?;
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
        let result = crate::entry_workspace_flow::prepare_workspace(
            &c.host, c.token, c.binding, expected, &input, &fields,
            &removals, &additions, c.id, &tracked,
        );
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
