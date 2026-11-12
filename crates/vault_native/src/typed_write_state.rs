//! Pure read projection, usable by read-only sessions without platform scopes.
use crate::api::{BridgeReadError, BridgeReadOnlyReason, BridgeSessionWriteState};
use std::sync::Arc;
use vault_application::SessionToken;
#[cfg(test)]
thread_local! {static AFTER_READ:std::cell::RefCell<Option<Box<dyn FnOnce()>>>=const{std::cell::RefCell::new(None)};}
pub(crate) fn query(
    owner: u64,
    session: u64,
    epoch: u64,
) -> Result<BridgeSessionWriteState, BridgeReadError> {
    let host = crate::hosts().get(owner).map_err(BridgeReadError::from)?;
    let token = SessionToken {
        handle: session,
        epoch,
    };
    let snapshot = host
        .session_write_state(token)
        .map_err(BridgeReadError::from)?;
    #[cfg(test)]
    if let Some(inject) = AFTER_READ.with(|hook| hook.borrow_mut().take()) {
        inject();
    }
    // Revision alone is insufficient: completion/revocation can change these
    // flags without a new edit. Never publish a mixed/old same-revision state.
    if host
        .session_write_state(token)
        .map_err(BridgeReadError::from)?
        != snapshot
    {
        return Err(BridgeReadError::Conflict);
    }
    let current = crate::hosts().get(owner).map_err(BridgeReadError::from)?;
    if !Arc::ptr_eq(&host, &current) {
        return Err(BridgeReadError::InvalidHandle);
    }
    use vault_domain::ReadOnlyReason as R;
    let status = snapshot.status;
    Ok(BridgeSessionWriteState {
        epoch: status.epoch,
        revision: status.revision,
        dirty: snapshot.dirty,
        can_save: status.can_save,
        can_edit_group_tags: snapshot.can_edit_group_tags,
        needs_recovery: snapshot.needs_recovery,
        read_only_reasons: status
            .read_only_reasons
            .into_iter()
            .map(|reason| match reason {
                R::WriterUnavailable => BridgeReadOnlyReason::WriterUnavailable,
                R::FormatNotFullyValidated => BridgeReadOnlyReason::FormatNotFullyValidated,
                R::UnmodeledData => BridgeReadOnlyReason::UnmodeledData,
                R::AmbiguousKeys => BridgeReadOnlyReason::AmbiguousKeys,
                R::UnresolvedReferences => BridgeReadOnlyReason::UnresolvedReferences,
                R::NoStorageSource => BridgeReadOnlyReason::NoStorageSource,
                R::ReadOnlySource => BridgeReadOnlyReason::ReadOnlySource,
                R::WritePermissionRequired => BridgeReadOnlyReason::WritePermissionRequired,
            })
            .collect(),
    })
}
#[cfg(test)]
#[path = "typed_write_state_tests.rs"]
mod tests;
