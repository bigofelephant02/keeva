use super::{Core, LockReason, Reply, State, draft::Revision};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Scope {
    Window,
    Process,
}

pub enum CloseReply {
    Allow(Reply),
    Cancel,
    Confirm,
    WaitForSave,
}

pub(super) struct PendingClose {
    request: String,
    scope: Scope,
    saving: Option<Revision>,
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
            let previous = state.close_request.take();
            if previous
                .as_ref()
                .is_some_and(|pending| pending.request != request || pending.scope != scope)
            {
                state.close_request = previous;
                return CloseReply::Cancel;
            }
            if let Some(save) = &state.pending_save {
                if !save.can_wait_for_result() {
                    return CloseReply::Cancel;
                }
                state.close_request = Some(PendingClose {
                    request,
                    scope,
                    saving: Some(save.revision().clone()),
                });
                return CloseReply::WaitForSave;
            }
            if previous
                .and_then(|pending| pending.saving)
                .is_some_and(|revision| state.drafts.contains_revision(&revision))
            {
                return CloseReply::Cancel;
            }
            if !state.drafts.has_dirty() {
                return allow(state, scope);
            }
            state.close_request = Some(PendingClose {
                request,
                scope,
                saving: None,
            });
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
            let can_discard = pending.saving.is_none() && state.pending_save.is_none();
            state.close_request = None;
            if !discard || !can_discard {
                return CloseReply::Cancel;
            }
            state.drafts.clear();
            allow(state, scope)
        })
    }
}
