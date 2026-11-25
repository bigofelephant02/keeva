//! Sensitive clipboard lifetime (design.md, user decision 2026-11-25). Rust
//! owns the deadline; the platform only writes, reports an opaque ownership
//! token, and clears when that token is still the pasteboard owner. The UI
//! schedules wake-ups and asks Rust what is due.

use std::sync::Mutex;

#[derive(Debug, Clone, PartialEq, Eq)]
enum State {
    Idle,
    Owned { token: String, not_after: u64 },
    Cleared { at: u64 },
}

static STATE: Mutex<State> = Mutex::new(State::Idle);
/// The "cleared" notice stays visible this long.
pub const CLEARED_NOTICE_SECONDS: u64 = 2;
const MAX_TOKEN: usize = 128;

fn with<T>(action: impl FnOnce(&mut State) -> T) -> T {
    let mut state = STATE.lock().unwrap_or_else(|e| e.into_inner());
    action(&mut state)
}

/// A new protected write replaces any earlier ownership.
pub fn written(token: String, not_after: u64) -> bool {
    if token.is_empty() || token.len() > MAX_TOKEN || not_after == 0 {
        return false;
    }
    with(|s| *s = State::Owned { token, not_after });
    true
}

/// Token whose deadline has passed, if any. The UI asks the platform to clear it.
pub fn due(now: u64) -> Option<String> {
    with(|s| match s {
        State::Owned { token, not_after } if now >= *not_after => Some(token.clone()),
        _ => None,
    })
}

/// Seconds until clearing; 0 while showing the cleared notice; None otherwise.
pub fn remaining(now: u64) -> Option<u64> {
    with(|s| match s {
        State::Owned { not_after, .. } => Some(not_after.saturating_sub(now).max(1)),
        State::Cleared { at } if now < at.saturating_add(CLEARED_NOTICE_SECONDS) => Some(0),
        _ => None,
    })
}

/// The platform cleared (or no longer owns) this token. A stale token from an
/// earlier write cannot end a newer ownership.
pub fn cleared(token: &str, owned_by_us: bool, now: u64) {
    with(|s| {
        if let State::Owned { token: current, .. } = s
            && current == token
        {
            *s = if owned_by_us {
                State::Cleared { at: now }
            } else {
                State::Idle
            };
        }
    });
}

/// Lock or explicit withdrawal: forget the deadline without a notice.
pub fn forget() {
    with(|s| *s = State::Idle);
}

/// Effect flow (design.md 4.x, user decision 1): the UI submits
/// `clipboardExpiry` with `now`; Rust decides whether a token is due and, if
/// so, asks the platform to clear exactly that token.
pub struct ExpiryFlow {
    token: Option<String>,
    now: u64,
}

impl ExpiryFlow {
    pub fn boxed() -> Box<dyn crate::effect::Flow> {
        Box::new(Self {
            token: None,
            now: 0,
        })
    }
}

impl crate::effect::Flow for ExpiryFlow {
    fn start(
        &mut self,
        args: &serde_json::Value,
    ) -> Result<crate::effect::FlowReply, crate::effect::EffectError> {
        use crate::effect::{Capability, EffectError, FlowReply};
        self.now = args
            .get("now")
            .and_then(serde_json::Value::as_u64)
            .ok_or(EffectError::InvalidArgument)?;
        Ok(match due(self.now) {
            Some(token) => {
                self.token = Some(token.clone());
                FlowReply::Effects(vec![(
                    Capability::ClipboardClearIfToken,
                    serde_json::json!({ "token": token }),
                )])
            }
            None => FlowReply::Done(serde_json::json!({ "remaining": remaining(self.now) })),
        })
    }

    fn resume(
        &mut self,
        _: crate::effect::Capability,
        outcome: &crate::effect::Outcome,
    ) -> Result<crate::effect::FlowReply, crate::effect::EffectError> {
        use crate::effect::{FlowReply, Outcome};
        if let (Some(token), Outcome::Ok { value }) = (&self.token, outcome) {
            let owned = value.get("wasOwned").and_then(serde_json::Value::as_bool) == Some(true);
            if value.get("done").and_then(serde_json::Value::as_bool) == Some(true) {
                cleared(token, owned, self.now);
            }
        }
        // Not done or unimplemented: still due in Rust; the next wake-up retries.
        Ok(FlowReply::Done(
            serde_json::json!({ "remaining": remaining(self.now) }),
        ))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn gate() -> std::sync::MutexGuard<'static, ()> {
        static GATE: Mutex<()> = Mutex::new(());
        GATE.lock().unwrap_or_else(|e| e.into_inner())
    }

    // Q1: a copied secret is due exactly at its Rust deadline, not before.
    #[test]
    fn deadline_is_decided_by_rust() {
        let _g = gate();
        forget();
        assert!(written("a".into(), 130));
        assert_eq!(due(129), None);
        assert_eq!(remaining(100), Some(30));
        assert_eq!(due(130), Some("a".into()));
        forget();
    }

    // Q1: clearing an older token cannot end a newer copy's lifetime.
    #[test]
    fn stale_clear_does_not_end_newer_ownership() {
        let _g = gate();
        forget();
        written("old".into(), 110);
        written("new".into(), 140);
        cleared("old", true, 120);
        assert_eq!(due(140), Some("new".into()));
        forget();
    }

    // UI notice: cleared state is shown briefly, then disappears.
    #[test]
    fn cleared_notice_is_bounded() {
        let _g = gate();
        forget();
        written("t".into(), 100);
        cleared("t", true, 100);
        assert_eq!(remaining(101), Some(0));
        assert_eq!(remaining(100 + CLEARED_NOTICE_SECONDS), None);
        assert_eq!(due(200), None);
        forget();
    }

    // Another app replaced the pasteboard: no cleared notice, nothing due.
    #[test]
    fn lost_ownership_ends_quietly() {
        let _g = gate();
        forget();
        written("t".into(), 100);
        cleared("t", false, 100);
        assert_eq!(remaining(100), None);
        assert_eq!(due(200), None);
    }

    #[test]
    fn invalid_writes_are_rejected() {
        let _g = gate();
        assert!(!written(String::new(), 100));
        assert!(!written("x".repeat(MAX_TOKEN + 1), 100));
        assert!(!written("t".into(), 0));
    }
}
