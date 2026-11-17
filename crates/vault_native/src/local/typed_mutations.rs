//! Unix directory capability for typed vault mutations.
use super::*;
use crate::api::{BridgeSafeSavePolicy, BridgeSafeSaveRequest};
use vault_domain::VaultMutation;

pub(crate) fn perform_mutation(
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
    if state.revision != expected_revision || (high_risk && !state.is_clean_at(expected_revision)) {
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
        let mut original_scope = unsafe { OriginalScope::borrow(vault)? };
        let original =
            read_checked_original(&c, &mut original_scope, r.authority, expected_revision)?;
        if high_risk {
            unsafe {
                ensure_scoped_backup(
                    backup,
                    &original_scope.fence,
                    c.id,
                    policy.retention_limit as usize,
                    now,
                    vault_application::backup::BackupKind::HighRisk,
                    &original.bytes,
                )
            }?;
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
