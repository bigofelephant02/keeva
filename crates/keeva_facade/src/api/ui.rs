//! Pure-UI FRB subscription and command result types.
//! Dart never executes effects, timers, local IPC, or system events.

use keeva_core::Reply;

use crate::frb_generated::StreamSink;
use crate::runtime::ui_hub::{UiLaunchIntent, UiUpdate};
use crate::runtime::{HostRuntime, shared_core};

use super::session_conversions::map_reply_event;
use super::session_views::EventView;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum UiLaunchIntentView {
    OpenMain,
    OpenGenerator,
}

impl From<UiLaunchIntent> for UiLaunchIntentView {
    fn from(value: UiLaunchIntent) -> Self {
        match value {
            UiLaunchIntent::OpenMain => Self::OpenMain,
            UiLaunchIntent::OpenGenerator => Self::OpenGenerator,
        }
    }
}

pub struct UiUpdateView {
    pub state_seq: u64,
    pub changed: bool,
    pub events: Vec<EventView>,
    pub intent: Option<UiLaunchIntentView>,
}

impl From<UiUpdate> for UiUpdateView {
    fn from(value: UiUpdate) -> Self {
        Self {
            state_seq: value.state_seq,
            changed: value.changed,
            events: value.events,
            intent: value.intent.map(Into::into),
        }
    }
}

pub struct UiBootstrapView {
    pub state_seq: u64,
    pub initial_intent: Option<UiLaunchIntentView>,
    pub pending_notices: Vec<EventView>,
    pub is_reattach: bool,
}

pub struct CommandResultView {
    pub state_seq: u64,
    pub changed: bool,
    pub events: Vec<EventView>,
}

pub(crate) fn dispatch_reply(reply: Reply) -> CommandResultView {
    if let Some(rt) = HostRuntime::global() {
        let res = rt.submit_sync(reply);
        CommandResultView {
            state_seq: res.state_seq,
            changed: res.changed,
            events: res.events,
        }
    } else {
        CommandResultView {
            state_seq: 0,
            changed: reply.changed(),
            events: reply
                .events
                .into_iter()
                .filter_map(map_reply_event)
                .collect(),
        }
    }
}

pub(crate) fn dispatch_reply_wait(reply: Reply) -> CommandResultView {
    if let Some(rt) = HostRuntime::global() {
        let res = rt.submit_and_wait(reply);
        CommandResultView {
            state_seq: res.state_seq,
            changed: res.changed,
            events: res.events,
        }
    } else {
        CommandResultView {
            state_seq: 0,
            changed: reply.changed(),
            events: reply
                .events
                .into_iter()
                .filter_map(map_reply_event)
                .collect(),
        }
    }
}

/// Attaches a Flutter engine UI sink to the persistent in-process `HostRuntime`.
/// Idempotent across engine destroy/recreate cycles.
pub fn attach_ui(window_id: String, sink: StreamSink<UiUpdateView>) {
    let Some(rt) = HostRuntime::global() else {
        let _ = shared_core();
        return;
    };
    rt.attach_ui(
        window_id,
        Box::new(move |update| sink.add(update.into()).is_ok()),
    );
}

/// Synchronously consumes buffered notices, launch intent, and reattach flag for a window.
/// Call immediately after `attach_ui` so no events are missed between detach and attach.
#[flutter_rust_bridge::frb(sync)]
pub fn take_ui_bootstrap(window_id: String) -> UiBootstrapView {
    let Some(rt) = HostRuntime::global() else {
        let _ = shared_core();
        return UiBootstrapView {
            state_seq: 0,
            initial_intent: None,
            pending_notices: Vec::new(),
            is_reattach: false,
        };
    };
    let bootstrap = rt.take_ui_bootstrap(&window_id);
    UiBootstrapView {
        state_seq: bootstrap.state_seq,
        initial_intent: bootstrap.initial_intent.map(Into::into),
        pending_notices: bootstrap.pending_notices,
        is_reattach: bootstrap.is_reattach,
    }
}

/// Detaches a Flutter engine UI sink synchronously during `windowWillClose`.
#[flutter_rust_bridge::frb(sync)]
pub fn detach_ui(window_id: String) {
    if let Some(rt) = HostRuntime::global() {
        rt.detach_ui(&window_id);
    }
}
