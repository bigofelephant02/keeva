//! Typed pure-password candidate admission; Native supplies capabilities only.
use super::*;
use crate::api::BridgeSafeSaveRequest;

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
