//! Typed pure-password candidate admission; Native supplies capabilities only.
use super::*;
use crate::api::{BridgeSafeSavePolicy, BridgeSafeSaveRequest};

#[cfg(test)]
thread_local! {
    pub(super) static AFTER_SAVE_STATE_READ: std::cell::RefCell<Option<Box<dyn FnOnce()>>> = const { std::cell::RefCell::new(None) };
}
pub(crate) fn query_save_state_typed(
    request: &BridgeSafeSaveRequest,
) -> Result<SaveStatus, Status> {
    let r = exact_registration(request)?;
    let c = validate(&r)?;
    let state = c.host.save_status(c.binding).map_err(Status::from)?;
    #[cfg(test)]
    if let Some(inject) = AFTER_SAVE_STATE_READ.with(|hook| hook.borrow_mut().take()) {
        inject();
    }
    validate(&r)?;
    Ok(state)
}
pub(crate) fn change_master_password_typed(
    request: &BridgeSafeSaveRequest,
    expected_revision: u64,
    password: &str,
    policy: &BridgeSafeSavePolicy,
) -> Result<SaveStatus, Status> {
    if password.is_empty() {
        return Err(Status::InvalidArgument);
    }
    if password.len() > MAX_PASSWORD_BYTES {
        return Err(Status::ResourceLimit);
    }
    requested_scopes(policy)?;
    let r = exact_registration(request)?;
    let c = validate(&r)?;
    let state = c.host.save_status(c.binding).map_err(Status::from)?;
    if state.phase != SavePhase::Clean
        || state.revision != expected_revision
        || state.saved_revision != expected_revision
    {
        return Err(Status::Conflict);
    }
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_err(|_| Status::Internal)?
        .as_secs();
    let mut accepted = None;
    invoke(&r, 7, true, |vault, recovery, backup| {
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
        // Clean and base are checked again under one Core lock before the
        // mandatory snapshot. The later candidate admission binds this same
        // expected revision atomically with Encoding, including epoch/revoke.
        c.host
            .save_confirm_clean(
                c.token,
                c.binding,
                r.authority,
                expected_revision,
                &original,
            )
            .map_err(Status::from)?;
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
        drop(workspace);
        drop(original);
        #[cfg(test)]
        if let Some(inject) = BEFORE_PREPARE.with(|hook| hook.borrow_mut().take()) {
            inject();
        }
        accepted = Some(unsafe {
            credentials::change_credentials_scoped(
                &c,
                recovery,
                UnlockCredentials {
                    password: Some(password),
                    keyfile: None,
                },
                expected_revision,
            )
        }?);
        Ok(())
    })?;
    validate(&r).map_err(|_| Status::CommitUncertain)?;
    let state = accepted.ok_or(Status::CommitUncertain)?;
    if state.phase != SavePhase::Dirty
        || state.revision
            != expected_revision
                .checked_add(1)
                .ok_or(Status::ResourceLimit)?
    {
        return Err(Status::CommitUncertain);
    }
    Ok(state)
}
