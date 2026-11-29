use super::{Core, LockReason, Reply, State};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Scope {
    Window,
    Process,
}

pub enum CloseReply {
    Allow(Reply),
    Cancel,
    Confirm,
}

pub(super) struct PendingClose {
    request: String,
    scope: Scope,
}

fn allow(state: &mut State, scope: Scope) -> CloseReply {
    let mut reply = Reply::default();
    if scope == Scope::Window {
        state.lock(&mut reply, LockReason::Manual);
    }
    CloseReply::Allow(reply)
}

impl Core {
    pub fn request_close(&self, request: String, scope: Scope) -> CloseReply {
        self.with(|state| {
            if let Some(pending) = &state.close_request {
                return if pending.request == request && pending.scope == scope {
                    CloseReply::Confirm
                } else {
                    CloseReply::Cancel
                };
            }
            if !state.drafts.has_dirty() {
                return allow(state, scope);
            }
            state.close_request = Some(PendingClose { request, scope });
            CloseReply::Confirm
        })
    }

    pub fn decide_close(&self, request: &str, discard: bool) -> CloseReply {
        self.with(|state| {
            let Some(pending) = state
                .close_request
                .as_ref()
                .filter(|p| p.request == request)
            else {
                return CloseReply::Cancel;
            };
            let scope = pending.scope;
            state.close_request = None;
            if !discard {
                return CloseReply::Cancel;
            }
            state.drafts.clear();
            allow(state, scope)
        })
    }
}
