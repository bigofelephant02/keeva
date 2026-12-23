//! UI subscription hub pushing state updates to attached Flutter engines
//! and buffering consumable notices while the main engine is destroyed.

use std::collections::{HashMap, VecDeque};
use std::sync::Mutex;
use std::sync::atomic::{AtomicU64, Ordering};

use crate::api::session_views::EventView;

const MAX_PENDING_NOTICES: usize = 16;
pub(crate) const MAIN_WINDOW_ID: &str = "main";

#[cfg_attr(target_os = "android", allow(dead_code))]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum UiLaunchIntent {
    OpenMain,
    OpenGenerator,
}

#[derive(Clone)]
pub(crate) struct UiUpdate {
    pub(crate) state_seq: u64,
    pub(crate) changed: bool,
    pub(crate) events: Vec<EventView>,
    pub(crate) intent: Option<UiLaunchIntent>,
}

pub(crate) struct UiBootstrap {
    pub(crate) state_seq: u64,
    pub(crate) initial_intent: Option<UiLaunchIntent>,
    pub(crate) pending_notices: Vec<EventView>,
    pub(crate) is_reattach: bool,
}

pub(crate) type UiSink = Box<dyn Fn(UiUpdate) -> bool + Send + Sync>;

struct Inner {
    sinks: HashMap<String, UiSink>,
    pending_notices: VecDeque<EventView>,
    pending_intent: Option<UiLaunchIntent>,
    has_ever_attached_main: bool,
}

pub(crate) struct UiSubscriptionHub {
    state_seq: AtomicU64,
    inner: Mutex<Inner>,
}

fn is_bufferable_notice(event: &EventView) -> bool {
    matches!(
        event,
        EventView::Locked { .. }
            | EventView::ClipboardCleared
            | EventView::RecentSaveFailed
            | EventView::ConnectionFailed { .. }
    )
}

impl UiSubscriptionHub {
    pub(crate) fn new() -> Self {
        Self {
            state_seq: AtomicU64::new(0),
            inner: Mutex::new(Inner {
                sinks: HashMap::new(),
                pending_notices: VecDeque::new(),
                pending_intent: None,
                has_ever_attached_main: false,
            }),
        }
    }

    pub(crate) fn current_seq(&self) -> u64 {
        self.state_seq.load(Ordering::Acquire)
    }

    pub(crate) fn is_main_attached(&self) -> bool {
        self.inner
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .sinks
            .contains_key(MAIN_WINDOW_ID)
    }

    pub(crate) fn attach(&self, window_id: String, sink: UiSink) {
        let mut guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        guard.sinks.insert(window_id, sink);
    }

    pub(crate) fn take_bootstrap(&self, window_id: &str) -> UiBootstrap {
        let mut guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        let is_main = window_id == MAIN_WINDOW_ID;
        let is_reattach = is_main && guard.has_ever_attached_main;
        if is_main {
            guard.has_ever_attached_main = true;
        }
        let (initial_intent, pending_notices) = if is_main {
            (
                guard.pending_intent.take(),
                guard.pending_notices.drain(..).collect(),
            )
        } else {
            (None, Vec::new())
        };
        UiBootstrap {
            state_seq: self.current_seq(),
            initial_intent,
            pending_notices,
            is_reattach,
        }
    }

    pub(crate) fn detach(&self, window_id: &str) {
        self.inner
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .sinks
            .remove(window_id);
    }

    #[cfg_attr(target_os = "android", allow(dead_code))]
    pub(crate) fn set_launch_intent(&self, intent: UiLaunchIntent) {
        let mut guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        if guard.sinks.contains_key(MAIN_WINDOW_ID) {
            let seq = self.state_seq.fetch_add(1, Ordering::AcqRel) + 1;
            let update = UiUpdate {
                state_seq: seq,
                changed: false,
                events: Vec::new(),
                intent: Some(intent),
            };
            if let Some(sink) = guard.sinks.get(MAIN_WINDOW_ID)
                && !sink(update)
            {
                guard.sinks.remove(MAIN_WINDOW_ID);
                guard.pending_intent = Some(intent);
            }
        } else {
            guard.pending_intent = Some(intent);
        }
    }

    pub(crate) fn publish(&self, changed: bool, events: Vec<EventView>) -> u64 {
        if !changed && events.is_empty() {
            return self.current_seq();
        }
        let seq = self.state_seq.fetch_add(1, Ordering::AcqRel) + 1;
        let mut guard = self.inner.lock().unwrap_or_else(|e| e.into_inner());
        if !guard.sinks.contains_key(MAIN_WINDOW_ID) {
            for event in &events {
                if is_bufferable_notice(event) {
                    if guard.pending_notices.len() >= MAX_PENDING_NOTICES {
                        guard.pending_notices.pop_front();
                    }
                    guard.pending_notices.push_back(event.clone());
                }
            }
        }
        if !guard.sinks.is_empty() {
            let update = UiUpdate {
                state_seq: seq,
                changed,
                events,
                intent: None,
            };
            guard.sinks.retain(|_, sink| sink(update.clone()));
        }
        seq
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::api::session_views::LockReasonView;
    use std::sync::Arc;

    #[test]
    fn buffers_notices_and_intent_while_main_is_detached_and_flags_reattach() {
        let hub = UiSubscriptionHub::new();
        let received = Arc::new(Mutex::new(Vec::<UiUpdate>::new()));
        let rec1 = Arc::clone(&received);
        hub.attach(
            MAIN_WINDOW_ID.to_owned(),
            Box::new(move |u| {
                rec1.lock().unwrap().push(u);
                true
            }),
        );
        let b1 = hub.take_bootstrap(MAIN_WINDOW_ID);
        assert!(!b1.is_reattach);
        assert!(b1.initial_intent.is_none());
        assert!(b1.pending_notices.is_empty());

        hub.detach(MAIN_WINDOW_ID);
        assert!(!hub.is_main_attached());

        hub.publish(
            true,
            vec![
                EventView::Locked {
                    reason: LockReasonView::Idle,
                },
                EventView::ClipboardCleared,
            ],
        );
        hub.set_launch_intent(UiLaunchIntent::OpenGenerator);

        hub.attach(MAIN_WINDOW_ID.to_owned(), Box::new(|_| true));
        let b2 = hub.take_bootstrap(MAIN_WINDOW_ID);
        assert!(b2.is_reattach);
        assert_eq!(b2.initial_intent, Some(UiLaunchIntent::OpenGenerator));
        assert_eq!(b2.pending_notices.len(), 2);
        assert!(matches!(
            b2.pending_notices[0],
            EventView::Locked {
                reason: LockReasonView::Idle
            }
        ));
        assert!(matches!(b2.pending_notices[1], EventView::ClipboardCleared));

        hub.attach("settings".to_owned(), Box::new(|_| false));
        let b3 = hub.take_bootstrap("settings");
        assert!(!b3.is_reattach);
        hub.publish(true, vec![]);
        hub.detach("settings");
    }
}
