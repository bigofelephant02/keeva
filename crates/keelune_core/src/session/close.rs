//! Keep the original system close request pending while a save runs.
use super::{Core, LockReason, Reply, State, Token, save, workspace};

const MAX_COMPLETED_REQUESTS: usize = 32;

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
    // Reserved for existing facade bindings; close no longer requests authentication.
    CancelAuthentication(Reply),
    Confirm { can_save: bool },
    Authenticate(Reply),
    StartSave(save::Reply),
    WaitForSave,
}

pub(super) struct PendingClose {
    request: String,
    scope: Scope,
    epoch: u64,
    phase: Phase,
}

enum Phase {
    Confirm,
    WaitForSave {
        id: Token,
        then: AfterSave,
        finished: Option<bool>,
    },
}

#[derive(Clone, Copy)]
enum AfterSave {
    Confirm,
    Discard,
    Save,
}

impl PendingClose {
    fn new(request: String, scope: Scope, epoch: u64) -> Self {
        Self {
            request,
            scope,
            epoch,
            phase: Phase::Confirm,
        }
    }

    fn wait_for_save(mut self, id: Token, then: AfterSave, state: &mut State) {
        self.phase = Phase::WaitForSave {
            id,
            then,
            finished: None,
        };
        state.close_request = Some(self);
    }

    fn finish(self, state: &mut State) {
        let completed = &mut state.completed_close_requests;
        if completed.contains(&self.request) {
            return;
        }
        if completed.len() == MAX_COMPLETED_REQUESTS {
            completed.pop_front();
        }
        completed.push_back(self.request);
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
        self.finish(state);
        CloseReply::Cancel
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
                let close = PendingClose::new(request, scope, state.epoch);
                return if allow {
                    close.allow(state)
                } else {
                    close.cancel(state)
                };
            }
            let close = match state.close_request.take() {
                Some(close) if close.request == request && close.scope == scope => close,
                Some(close) => {
                    state.close_request = Some(close);
                    return CloseReply::Cancel;
                }
                None => PendingClose::new(request, scope, state.epoch),
            };
            // A waited save may finish while locked, but must not close a different session.
            if close.epoch != state.epoch
                && (matches!(close.phase, Phase::Confirm) || state.unlocked.is_some())
            {
                return close.cancel(state);
            }
            let then = match close.phase {
                Phase::Confirm => AfterSave::Confirm,
                Phase::WaitForSave {
                    finished: Some(false),
                    ..
                } => return close.cancel(state),
                Phase::WaitForSave {
                    finished: Some(true),
                    then,
                    ..
                } => then,
                Phase::WaitForSave { finished: None, .. } => {
                    state.close_request = Some(close);
                    return CloseReply::WaitForSave;
                }
            };
            self.advance_close(state, close, then)
        })
    }

    pub fn choose_close(&self, request: &str, decision: Decision) -> CloseReply {
        self.with(|state| {
            let Some(close) = state.close_request.take() else {
                return CloseReply::Cancel;
            };
            if close.request != request {
                state.close_request = Some(close);
                return CloseReply::Cancel;
            }
            if close.epoch != state.epoch
                || state.external_modification.is_some()
                || decision == Decision::Continue
            {
                return close.cancel(state);
            }
            if !matches!(close.phase, Phase::Confirm) {
                state.close_request = Some(close);
                return CloseReply::Cancel;
            }
            let then = match decision {
                Decision::Continue => unreachable!(),
                Decision::Discard => AfterSave::Discard,
                Decision::Save => AfterSave::Save,
            };
            self.advance_close(state, close, then)
        })
    }

    fn advance_close(&self, state: &mut State, close: PendingClose, then: AfterSave) -> CloseReply {
        if let Some(save) = &state.pending_save {
            if !save.can_wait_for_result() {
                return close.cancel(state);
            }
            close.wait_for_save(save.id(), then, state);
            return CloseReply::WaitForSave;
        }
        match then {
            AfterSave::Confirm => Self::confirm_close(state, close),
            AfterSave::Discard => Self::discard_close(state, close),
            AfterSave::Save => self.save_close(state, close),
        }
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

    fn confirm_close(state: &mut State, mut close: PendingClose) -> CloseReply {
        let Some(unlocked) = state.unlocked.as_ref() else {
            return close.allow(state);
        };
        if !unlocked.drafts.has_dirty() {
            return close.allow(state);
        }
        let can_save = workspace::write_restriction(state, unlocked).is_none();
        close.phase = Phase::Confirm;
        state.close_request = Some(close);
        CloseReply::Confirm { can_save }
    }

    fn discard_close(state: &mut State, close: PendingClose) -> CloseReply {
        if let Some(unlocked) = state.unlocked.as_mut() {
            unlocked.drafts.clear();
        }
        close.allow(state)
    }

    fn save_close(&self, state: &mut State, close: PendingClose) -> CloseReply {
        let Some(unlocked) = state.unlocked.as_ref() else {
            return close.allow(state);
        };
        let Some(revision) = unlocked.drafts.close_revision(&unlocked.workspace) else {
            return close.allow(state);
        };
        if workspace::write_restriction(state, unlocked).is_some() {
            return close.cancel(state);
        }
        let session = unlocked.workspace.clone();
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
        close.wait_for_save(save.id(), AfterSave::Save, state);
        CloseReply::StartSave(reply)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::session::{
        draft,
        tests::{PASSWORD, fixture, unlock_fixture},
    };
    use keepass::db::fields;
    use zeroize::Zeroizing;

    fn opened_core() -> (Core, tempfile::TempDir) {
        let dir = tempfile::tempdir().unwrap();
        let core = Core::with_conditional_publication();
        core.start(dir.path().to_owned());
        unlock_fixture(&core, dir.path(), &fixture(), PASSWORD, 0);
        (core, dir)
    }

    fn dirty_draft(core: &Core, session: &str) -> draft::Revision {
        let draft = core
            .begin_draft(
                session,
                draft::Target::New {
                    template: draft::Template::Login,
                    group: None,
                },
            )
            .unwrap();
        core.update_draft(
            session,
            &draft.revision,
            1,
            draft::Change::SetValue {
                field: fields::TITLE.into(),
                value: Zeroizing::new("Synthetic change".into()),
                edit_group: None,
            },
        )
        .unwrap()
        .revision
    }

    #[test]
    fn discard_does_not_confirm_again_when_a_waited_save_succeeds() {
        let (core, _dir) = opened_core();
        let session = core.workspace_start(1).unwrap().session;
        let revision = dirty_draft(&core, &session);
        let request = || core.request_close("close".into(), Scope::Process);
        assert!(matches!(request(), CloseReply::Confirm { can_save: true }));
        core.request_draft_save(&session, &revision).unwrap();
        assert!(matches!(
            core.choose_close("close", Decision::Discard),
            CloseReply::WaitForSave
        ));

        // Simulate a save completion that leaves a dirty draft for close to discard.
        core.with(|state| {
            let save = state.pending_save.take().unwrap();
            state.close_save_finished(save.id(), true);
        });

        assert!(matches!(request(), CloseReply::Allow(_)));
        assert!(core.resume_draft(&session).unwrap().is_none());
    }

    #[test]
    fn closing_while_locked_does_not_confirm_or_authenticate() {
        let (core, _dir) = opened_core();
        let session = core.workspace_start(1).unwrap().session;
        dirty_draft(&core, &session);
        core.lock();

        assert!(matches!(
            core.request_close("close".into(), Scope::Process),
            CloseReply::Allow(_)
        ));
    }

    #[test]
    fn stale_confirmation_cannot_discard_a_new_session_draft() {
        let (core, dir) = opened_core();
        let session = core.workspace_start(1).unwrap().session;
        dirty_draft(&core, &session);
        let request = || core.request_close("close".into(), Scope::Process);
        assert!(matches!(request(), CloseReply::Confirm { .. }));

        core.lock();
        unlock_fixture(&core, dir.path(), &fixture(), PASSWORD, 2);
        let session = core.workspace_start(3).unwrap().session;
        let new_revision = dirty_draft(&core, &session);
        assert!(matches!(
            core.choose_close("close", Decision::Discard),
            CloseReply::Cancel
        ));
        assert!(matches!(request(), CloseReply::Cancel));
        assert_eq!(
            core.resume_draft(&session).unwrap().unwrap().revision,
            new_revision
        );
    }
}
