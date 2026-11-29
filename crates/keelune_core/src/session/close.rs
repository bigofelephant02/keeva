//! Keep the original system close request pending through authentication and save.
use super::{Core, Event, LockReason, Reply, State, Token, draft, save};
use crate::recent::RecentVault;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Scope {
    Window,
    Process,
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Decision {
    Continue,
    Discard,
    Save,
}

pub enum CloseReply {
    Allow(Reply),
    Cancel,
    CancelAuthentication(Reply),
    Confirm { can_save: bool },
    Authenticate(Reply),
    StartSave(save::Reply),
    WaitForSave,
}

pub(super) struct PendingClose {
    request: String,
    scope: Scope,
    phase: Phase,
}

enum Phase {
    Confirm,
    Authenticate {
        draft: draft::CloseDraft,
        target: String,
    },
    WaitForSave {
        id: Token,
        chose_save: bool,
        finished: Option<bool>,
    },
}

impl PendingClose {
    pub(super) fn authentication_target(&self) -> Option<&str> {
        match &self.phase {
            Phase::Authenticate { target, .. } => Some(target),
            _ => None,
        }
    }

    fn wait_for_save(&mut self, id: Token, chose_save: bool) {
        self.phase = Phase::WaitForSave {
            id,
            chose_save,
            finished: None,
        };
    }

    fn finish(self, state: &mut State) {
        state.completed_close_requests.insert(self.request);
    }

    fn allow(self, state: &mut State) -> CloseReply {
        let mut reply = Reply::default();
        if self.scope == Scope::Window {
            state.lock(&mut reply, LockReason::Manual);
        }
        self.finish(state);
        CloseReply::Allow(reply)
    }

    fn cancel(self, state: &mut State) -> CloseReply {
        if matches!(self.phase, Phase::Authenticate { .. }) {
            let mut reply = Reply::default();
            state.lock(&mut reply, LockReason::Manual);
            reply.events.push(Event::AccessChanged);
            self.finish(state);
            CloseReply::CancelAuthentication(reply)
        } else {
            self.finish(state);
            CloseReply::Cancel
        }
    }
}

impl State {
    pub(super) fn close_save_finished(&mut self, id: Token, success: bool) {
        if let Some(close) = &mut self.close_request
            && let Phase::WaitForSave {
                id: pending,
                finished,
                ..
            } = &mut close.phase
            && *pending == id
            && finished.is_none()
        {
            *finished = Some(success);
        }
    }

    pub(super) fn close_authentication_cancelled(&mut self, id: &str) {
        if self
            .close_request
            .as_ref()
            .and_then(PendingClose::authentication_target)
            == Some(id)
            && let Some(close) = self.close_request.take()
        {
            close.finish(self);
        }
    }
}

impl Core {
    pub fn request_close(&self, request: String, scope: Scope) -> CloseReply {
        self.with(|state| {
            if state.access.stopped || state.completed_close_requests.contains(&request) {
                return CloseReply::Cancel;
            }
            if let Some(conflict) = &state.external_modification {
                let allow = conflict.exit_accepted && scope == Scope::Process;
                if let Some(pending) = state.close_request.take() {
                    pending.finish(state);
                }
                let close = PendingClose {
                    request,
                    scope,
                    phase: Phase::Confirm,
                };
                return if allow {
                    close.allow(state)
                } else {
                    close.cancel(state)
                };
            }
            let mut close = match state.close_request.take() {
                Some(close) if close.request == request && close.scope == scope => close,
                Some(close) => {
                    state.close_request = Some(close);
                    return CloseReply::Cancel;
                }
                None => PendingClose {
                    request,
                    scope,
                    phase: Phase::Confirm,
                },
            };
            if let Some(save) = &state.pending_save {
                if !save.can_wait_for_result() {
                    return close.cancel(state);
                }
                if matches!(close.phase, Phase::Confirm) {
                    close.wait_for_save(save.id(), false);
                }
            }
            match close.phase {
                Phase::Authenticate { .. } => self.continue_close_authentication(state, close),
                Phase::WaitForSave {
                    finished: Some(false),
                    ..
                } => close.cancel(state),
                Phase::WaitForSave {
                    finished: Some(true),
                    chose_save: true,
                    ..
                } => self.save_remaining_drafts(state, close),
                Phase::WaitForSave { finished: None, .. } => {
                    state.close_request = Some(close);
                    CloseReply::WaitForSave
                }
                _ => self.confirm_close(state, close),
            }
        })
    }

    pub fn choose_close(&self, request: &str, decision: Decision) -> CloseReply {
        self.with(|state| {
            let Some(mut close) = state.close_request.take() else {
                return CloseReply::Cancel;
            };
            if close.request != request {
                state.close_request = Some(close);
                return CloseReply::Cancel;
            }
            if state.external_modification.is_some() {
                return close.cancel(state);
            }
            if decision == Decision::Continue {
                return close.cancel(state);
            }
            if !matches!(close.phase, Phase::Confirm) {
                state.close_request = Some(close);
                return CloseReply::Cancel;
            }
            if let Some(save) = &state.pending_save {
                if !save.can_wait_for_result() {
                    return close.cancel(state);
                }
                close.wait_for_save(save.id(), decision == Decision::Save);
                state.close_request = Some(close);
                return CloseReply::WaitForSave;
            }
            match decision {
                Decision::Continue => unreachable!(),
                Decision::Discard => {
                    state.drafts.clear();
                    close.allow(state)
                }
                Decision::Save => self.save_remaining_drafts(state, close),
            }
        })
    }

    pub fn decide_close(&self, request: &str, discard: bool) -> CloseReply {
        self.choose_close(
            request,
            if discard {
                Decision::Discard
            } else {
                Decision::Continue
            },
        )
    }

    fn confirm_close(&self, state: &mut State, mut close: PendingClose) -> CloseReply {
        if !state.drafts.has_dirty() {
            return close.allow(state);
        }
        let can_save = self.close_plan(state).is_some();
        close.phase = Phase::Confirm;
        state.close_request = Some(close);
        CloseReply::Confirm { can_save }
    }

    fn close_plan(&self, state: &State) -> Option<(draft::CloseDraft, RecentVault)> {
        self.draft_salt.as_ref()?;
        let current = state.access.target.as_ref();
        let draft = state
            .drafts
            .next_to_close(current.and_then(|target| target.identity.as_ref()))?;
        let matches = |target: &RecentVault| target.identity.as_ref() == Some(draft.identity());
        let target = current
            .filter(|target| matches(target))
            .cloned()
            .or_else(|| {
                self.recent()
                    .and_then(|recent| recent.all_entries().into_iter().find(matches))
            })?;
        if target.read_only
            || target.unavailable_reason.is_some_and(|reason| {
                reason
                    .actions()
                    .iter()
                    .all(|action| matches!(action, crate::recent::RecoveryAction::ChooseOther))
            })
        {
            return None;
        }
        if current.is_some_and(|selected| selected.id == target.id)
            && state
                .unlocked
                .as_ref()
                .is_some_and(|unlocked| state.drafts.close_revision(&draft, unlocked).is_none())
        {
            return None;
        }
        Some((draft, target))
    }

    fn save_remaining_drafts(&self, state: &mut State, mut close: PendingClose) -> CloseReply {
        if !state.drafts.has_dirty() {
            return close.allow(state);
        }
        let Some((draft, target)) = self.close_plan(state) else {
            return close.cancel(state);
        };
        if let Some(revision) = state
            .unlocked
            .as_ref()
            .and_then(|unlocked| state.drafts.close_revision(&draft, unlocked))
        {
            return self.start_close_save(state, close, revision);
        }
        let selected = state
            .access
            .target
            .as_ref()
            .map(|current| current.id.as_str());
        let mut reply = Reply::default();
        close.phase = Phase::Authenticate {
            draft,
            target: target.id.clone(),
        };
        if selected != Some(target.id.as_str()) {
            self.select(state, target, &mut reply);
        }
        if reply.events.is_empty() {
            reply.events.push(Event::AccessChanged);
        }
        state.close_request = Some(close);
        CloseReply::Authenticate(reply)
    }

    fn continue_close_authentication(&self, state: &mut State, close: PendingClose) -> CloseReply {
        let Phase::Authenticate { draft, target } = &close.phase else {
            return close.cancel(state);
        };
        if state
            .access
            .target
            .as_ref()
            .is_none_or(|selected| &selected.id != target)
        {
            return close.cancel(state);
        }
        let Some(unlocked) = state.unlocked.as_ref() else {
            state.close_request = Some(close);
            return CloseReply::Authenticate(Reply::default());
        };
        let Some(revision) = state.drafts.close_revision(draft, unlocked) else {
            return close.cancel(state);
        };
        self.start_close_save(state, close, revision)
    }

    fn start_close_save(
        &self,
        state: &mut State,
        mut close: PendingClose,
        revision: draft::Revision,
    ) -> CloseReply {
        let Some(session) = state
            .unlocked
            .as_ref()
            .map(|unlocked| unlocked.workspace.clone())
        else {
            return close.cancel(state);
        };
        let reply = match self.start_draft_save(state, &session, &revision) {
            Ok(reply) => reply,
            Err(error) => {
                close.finish(state);
                return CloseReply::StartSave(save::Reply {
                    effects: Vec::new(),
                    events: vec![save::Event::Failed(error)],
                });
            }
        };
        let Some(save) = state.pending_save.as_ref() else {
            return close.cancel(state);
        };
        close.wait_for_save(save.id(), true);
        state.close_request = Some(close);
        CloseReply::StartSave(reply)
    }
}
