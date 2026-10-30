//! Exact-session structural history transport. Core owns receipts and stack state.
use super::*;
use crate::api::{BridgeSafeSavePolicy, BridgeSafeSaveRequest, BridgeStructuralHistoryDirection};
use vault_application::save::{StructuralDirection, StructuralHistoryState};
#[cfg(test)]
thread_local! {
    pub(super) static AFTER_QUERY_READ: std::cell::RefCell<Option<Box<dyn FnOnce()>>> = const { std::cell::RefCell::new(None) };
}

pub(crate) fn query_structural_history_typed(
    request: &BridgeSafeSaveRequest,
) -> Result<StructuralHistoryState, Status> {
    let r = exact_registration(request)?;
    let c = validate(&r)?;
    let state = c
        .host
        .structural_history_state(c.token, c.binding)
        .map_err(Status::from)?;
    #[cfg(test)]
    if let Some(inject) = AFTER_QUERY_READ.with(|hook| hook.borrow_mut().take()) {
        inject();
    }
    validate(&r)?;
    Ok(state)
}
pub(crate) fn execute_structural_history_typed(
    request: &BridgeSafeSaveRequest,
    expected_revision: u64,
    cursor: u64,
    direction: BridgeStructuralHistoryDirection,
    policy: &BridgeSafeSavePolicy,
) -> Result<SaveStatus, Status> {
    requested_scopes(policy)?;
    let r = exact_registration(request)?;
    let c = validate(&r)?;
    let direction = match direction {
        BridgeStructuralHistoryDirection::Undo => StructuralDirection::Undo,
        BridgeStructuralHistoryDirection::Redo => StructuralDirection::Redo,
    };
    let high_risk = c
        .host
        .structural_history_requires_snapshot(
            c.token,
            c.binding,
            expected_revision,
            direction,
            cursor,
        )
        .map_err(Status::from)?;
    let now = if high_risk {
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map_err(|_| Status::Internal)?
            .as_secs()
    } else {
        0
    };
    let mut accepted = None;
    invoke(
        &r,
        if high_risk { 7 } else { 3 },
        true,
        |vault, recovery, backup| {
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
                let (bfd, mut bfence) =
                    unsafe { scope(backup) }.map_err(|_| Status::BackupFailed)?;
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
            let (rfd, rfence) = unsafe { scope(recovery)? };
            let store = c.recovery.bind(rfd, &rfence).map_err(storage)?;
            let tracked = Tracked {
                inner: &store,
                error: AtomicU32::new(0),
            };
            let plan = c
                .host
                .structural_inverse_recoverable(
                    c.token,
                    c.binding,
                    expected_revision,
                    direction,
                    cursor,
                    c.id,
                    &tracked,
                )
                .map_err(|error| {
                    let io = tracked.error.load(Ordering::Relaxed);
                    if io == 0 {
                        rfence.error(error.into())
                    } else if io == 9 {
                        Status::ResourceLimit
                    } else if io == 10 {
                        Status::Conflict
                    } else {
                        rfence.error(Status::RecoveryRequired)
                    }
                })?;
            accepted = Some(
                c.host
                    .save_cancel_prepared_status(plan.ticket)
                    .map_err(Status::from)?,
            );
            Ok(())
        },
    )?;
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
