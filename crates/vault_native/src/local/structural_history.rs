//! Exact-session structural history transport. Core owns receipts and stack state.
use super::*;
use crate::api::BridgeSafeSaveRequest;
use vault_application::save::StructuralHistoryState;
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
