//! Close and termination request commands and projections.
use keelune_core::{Core, close};

use super::session::core;
use super::session_views::ReplyView;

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
    Allow { reply: ReplyView },
    Cancel,
    Confirm { can_save: bool },
    StartSave { reply: ReplyView },
    WaitForSave,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CloseCoordinationKindView {
    Window,
    Termination,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum CloseCoordinationStepView {
    PromptWindow {
        request_id: String,
        window_id: String,
        scope: CloseScopeView,
        timeout_ms: u64,
    },
    HideAndPromptNext {
        hide_window_id: String,
        request_id: String,
        next_window_id: String,
        scope: CloseScopeView,
        timeout_ms: u64,
    },
    CommitTerminate {
        close_window_ids: Vec<String>,
    },
    AbortTerminate {
        restore_window_ids: Vec<String>,
    },
    StartQueuedTermination,
    NoOp,
}

impl From<CloseCoordinationKindView> for close::CloseCoordinationKind {
    fn from(value: CloseCoordinationKindView) -> Self {
        match value {
            CloseCoordinationKindView::Window => Self::Window,
            CloseCoordinationKindView::Termination => Self::Termination,
        }
    }
}

impl From<close::CloseCoordinationStep> for CloseCoordinationStepView {
    fn from(value: close::CloseCoordinationStep) -> Self {
        match value {
            close::CloseCoordinationStep::PromptWindow {
                request_id,
                window_id,
                scope,
                timeout_ms,
            } => Self::PromptWindow {
                request_id,
                window_id,
                scope: scope.into(),
                timeout_ms,
            },
            close::CloseCoordinationStep::HideAndPromptNext {
                hide_window_id,
                request_id,
                next_window_id,
                scope,
                timeout_ms,
            } => Self::HideAndPromptNext {
                hide_window_id,
                request_id,
                next_window_id,
                scope: scope.into(),
                timeout_ms,
            },
            close::CloseCoordinationStep::CommitTerminate { close_window_ids } => {
                Self::CommitTerminate { close_window_ids }
            }
            close::CloseCoordinationStep::AbortTerminate { restore_window_ids } => {
                Self::AbortTerminate { restore_window_ids }
            }
            close::CloseCoordinationStep::StartQueuedTermination => Self::StartQueuedTermination,
            close::CloseCoordinationStep::NoOp => Self::NoOp,
        }
    }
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

pub(crate) fn begin_close_coordination_with(
    target: &Core,
    kind: CloseCoordinationKindView,
    open_secondary_ids: Vec<String>,
) -> CloseCoordinationStepView {
    target
        .begin_close_coordination(kind.into(), open_secondary_ids)
        .into()
}

pub(crate) fn advance_close_coordination_with(
    target: &Core,
    request_id: &str,
    approved: bool,
) -> CloseCoordinationStepView {
    target
        .advance_close_coordination(request_id, approved)
        .into()
}

pub(crate) fn timeout_close_coordination_with(
    target: &Core,
    request_id: &str,
) -> CloseCoordinationStepView {
    target.timeout_close_coordination(request_id).into()
}

pub(crate) fn close_request_active_with(target: &Core, request_id: &str) -> bool {
    target.close_request_active(request_id)
}

#[flutter_rust_bridge::frb(sync)]
pub fn begin_close_coordination(
    kind: CloseCoordinationKindView,
    open_secondary_ids: Vec<String>,
) -> CloseCoordinationStepView {
    begin_close_coordination_with(core(), kind, open_secondary_ids)
}

#[flutter_rust_bridge::frb(sync)]
pub fn advance_close_coordination(request_id: String, approved: bool) -> CloseCoordinationStepView {
    advance_close_coordination_with(core(), &request_id, approved)
}

#[flutter_rust_bridge::frb(sync)]
pub fn timeout_close_coordination(request_id: String) -> CloseCoordinationStepView {
    timeout_close_coordination_with(core(), &request_id)
}

#[flutter_rust_bridge::frb(sync)]
pub fn close_request_active(request_id: String) -> bool {
    close_request_active_with(core(), &request_id)
}

#[cfg(test)]
mod tests {
    use super::*;
    use keelune_core::{
        CloseCoordinationKind, CloseCoordinationStep, CloseScope, Core, TERMINATION_STEP_TIMEOUT_MS,
    };

    #[test]
    fn close_coordination_steps_and_wrappers_preserve_core_sequence_without_facade_policy() {
        let local = Core::new();
        let step1 = begin_close_coordination_with(
            &local,
            CloseCoordinationKindView::Termination,
            vec!["settings".into(), "generator".into()],
        );
        let CloseCoordinationStepView::PromptWindow {
            request_id: r1,
            window_id: w1,
            scope: s1,
            timeout_ms: t1,
        } = step1
        else {
            panic!("expected PromptWindow for first secondary window");
        };
        assert_eq!(w1, "settings");
        assert_eq!(s1, CloseScopeView::SecondaryWindow);
        assert_eq!(t1, TERMINATION_STEP_TIMEOUT_MS);

        assert_eq!(
            timeout_close_coordination_with(&local, &r1),
            CloseCoordinationStepView::NoOp
        );

        let step2 = advance_close_coordination_with(&local, &r1, true);
        let CloseCoordinationStepView::HideAndPromptNext {
            hide_window_id: h2,
            request_id: r2,
            next_window_id: w2,
            scope: s2,
            timeout_ms: t2,
        } = step2
        else {
            panic!("expected HideAndPromptNext for second secondary window");
        };
        assert_eq!(h2, "settings");
        assert_eq!(w2, "generator");
        assert_eq!(s2, CloseScopeView::SecondaryWindow);
        assert_eq!(t2, TERMINATION_STEP_TIMEOUT_MS);

        let abort = advance_close_coordination_with(&local, &r2, false);
        assert_eq!(
            abort,
            CloseCoordinationStepView::AbortTerminate {
                restore_window_ids: vec!["settings".into()],
            }
        );

        assert_eq!(
            CloseCoordinationKind::from(CloseCoordinationKindView::Window),
            CloseCoordinationKind::Window
        );
        assert_eq!(
            CloseCoordinationStepView::from(CloseCoordinationStep::CommitTerminate {
                close_window_ids: vec!["settings".into()],
            }),
            CloseCoordinationStepView::CommitTerminate {
                close_window_ids: vec!["settings".into()],
            }
        );
        assert_eq!(
            CloseCoordinationStepView::from(CloseCoordinationStep::StartQueuedTermination),
            CloseCoordinationStepView::StartQueuedTermination
        );
        assert_eq!(
            CloseCoordinationStepView::from(CloseCoordinationStep::PromptWindow {
                request_id: "req".into(),
                window_id: "main".into(),
                scope: CloseScope::Process,
                timeout_ms: TERMINATION_STEP_TIMEOUT_MS,
            }),
            CloseCoordinationStepView::PromptWindow {
                request_id: "req".into(),
                window_id: "main".into(),
                scope: CloseScopeView::Process,
                timeout_ms: TERMINATION_STEP_TIMEOUT_MS,
            }
        );

        let public_noop = timeout_close_coordination("nonexistent-request".into());
        assert_eq!(public_noop, CloseCoordinationStepView::NoOp);
        assert!(!close_request_active("nonexistent-request".into()));
    }

    #[test]
    fn close_request_active_wrappers_reflect_pending_before_and_after_revocation() {
        use keelune_core::{Clock, CoreConfig, close::CloseReply};
        use std::sync::{
            Arc,
            atomic::{AtomicU64, Ordering},
        };

        struct FakeClock(AtomicU64);
        impl Clock for FakeClock {
            fn wall_ms(&self) -> u64 {
                1_700_000_000_000
            }

            fn monotonic_ms(&self) -> u64 {
                self.0.load(Ordering::SeqCst)
            }
        }

        let clock = Arc::new(FakeClock(AtomicU64::new(50_000)));
        let local = Core::with_config_and_clock(CoreConfig::default(), clock.clone());

        // 1. Window close coordination timeout revokes active pending request.
        let CloseCoordinationStepView::PromptWindow {
            request_id: r_win,
            scope,
            ..
        } = begin_close_coordination_with(&local, CloseCoordinationKindView::Window, vec![])
        else {
            panic!("expected Window PromptWindow");
        };
        assert_eq!(scope, CloseScopeView::Window);
        assert!(!close_request_active_with(&local, &r_win));
        assert!(matches!(
            local.request_close_with_input(r_win.clone(), CloseScope::Window, true),
            CloseReply::Confirm { can_save: false }
        ));
        assert!(close_request_active_with(&local, &r_win));
        assert!(!close_request_active_with(&local, "other-request"));

        clock
            .0
            .store(50_000 + TERMINATION_STEP_TIMEOUT_MS - 1, Ordering::SeqCst);
        assert_eq!(
            timeout_close_coordination_with(&local, &r_win),
            CloseCoordinationStepView::NoOp
        );
        assert!(close_request_active_with(&local, &r_win));

        clock
            .0
            .store(50_000 + TERMINATION_STEP_TIMEOUT_MS, Ordering::SeqCst);
        assert_eq!(
            timeout_close_coordination_with(&local, &r_win),
            CloseCoordinationStepView::NoOp
        );
        assert!(!close_request_active_with(&local, &r_win));
        assert!(matches!(
            local.choose_close(&r_win, close::Decision::Discard),
            CloseReply::Cancel
        ));

        // 2. Termination close coordination timeout and negative advance clear active state.
        let CloseCoordinationStepView::PromptWindow {
            request_id: r_sec, ..
        } = begin_close_coordination_with(
            &local,
            CloseCoordinationKindView::Termination,
            vec!["settings".into()],
        )
        else {
            panic!("expected Termination PromptWindow");
        };
        let CloseCoordinationStepView::HideAndPromptNext {
            request_id: r_main, ..
        } = advance_close_coordination_with(&local, &r_sec, true)
        else {
            panic!("expected HideAndPromptNext");
        };
        assert!(matches!(
            local.request_close_with_input(r_main.clone(), CloseScope::Process, true),
            CloseReply::Confirm { can_save: false }
        ));
        assert!(close_request_active_with(&local, &r_main));
        assert_eq!(
            advance_close_coordination_with(&local, &r_main, false),
            CloseCoordinationStepView::AbortTerminate {
                restore_window_ids: vec!["settings".into()],
            }
        );
        assert!(!close_request_active_with(&local, &r_main));
    }
}
