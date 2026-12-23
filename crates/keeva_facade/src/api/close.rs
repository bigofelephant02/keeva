//! Per-window close request commands. Multi-window coordination lives in `HostRuntime`.
use super::session::core;
use super::ui::CommandResultView;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CloseScopeView {
    Window,
    Process,
    SecondaryWindow,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CloseDecisionView {
    ContinueEditing,
    Discard,
    Save,
}

pub enum CloseReplyView {
    Allow { result: CommandResultView },
    Cancel,
    Confirm { can_save: bool },
    StartSave { result: CommandResultView },
    WaitForSave,
}

#[flutter_rust_bridge::frb(sync)]
pub fn request_close(
    request_id: String,
    scope: CloseScopeView,
    unsubmitted: Option<bool>,
) -> CloseReplyView {
    core()
        .request_close_with_input(request_id, scope.into(), unsubmitted.unwrap_or(false))
        .into()
}

#[flutter_rust_bridge::frb(sync)]
pub fn decide_close(request_id: String, decision: CloseDecisionView) -> CloseReplyView {
    core().choose_close(&request_id, decision.into()).into()
}

#[flutter_rust_bridge::frb(sync)]
pub fn close_request_active(request_id: String) -> bool {
    core().close_request_active(&request_id)
}

#[cfg(test)]
mod tests {
    use keeva_core::{CloseScope, Core, close};

    #[test]
    fn close_request_and_decision_delegate_to_core() {
        let local = Core::new();
        assert!(matches!(
            local.request_close_with_input("req-1".into(), CloseScope::Window, true),
            close::CloseReply::Confirm { can_save: false }
        ));
        assert!(local.close_request_active("req-1"));
        assert!(matches!(
            local.choose_close("req-1", close::Decision::Continue),
            close::CloseReply::Cancel
        ));
        assert!(!local.close_request_active("req-1"));
    }
}
