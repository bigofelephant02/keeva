//! Keep the original system close request pending while a save runs.
use super::{CloseScope as Scope, Core, Event, LockReason, Reply, State, Token, workspace};
use crate::diagnostics::{
    DiagnosticEvent, DiagnosticLevel, DiagnosticMeta, DiagnosticOp, DiagnosticOutcome,
    DiagnosticReason, DiagnosticStage,
};

const MAX_COMPLETED_REQUESTS: usize = 32;

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Decision {
    Continue,
    Discard,
    Save,
}

pub enum CloseReply {
    Allow(Reply),
    Cancel,
    Confirm { can_save: bool },
    StartSave(Reply),
    WaitForSave,
}

pub(super) struct PendingClose {
    request: String,
    scope: Scope,
    epoch: u64,
    op_id: u64,
    phase: Phase,
    unsubmitted: bool,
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
    fn new(request: String, scope: Scope, epoch: u64, op_id: u64) -> Self {
        Self {
            request,
            scope,
            epoch,
            op_id,
            phase: Phase::Confirm,
            unsubmitted: false,
        }
    }

    fn op(&self) -> DiagnosticOp {
        match self.scope {
            Scope::Window => DiagnosticOp::CloseWindow,
            Scope::Process => DiagnosticOp::Quit,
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

    fn allow(self, core: &Core, state: &mut State) -> CloseReply {
        let op = self.op();
        let op_id = self.op_id;
        let vault_id = state.access.target.as_ref().map(|v| v.id.clone());
        let mut reply = Reply::default();
        if self.scope == Scope::Window {
            core.lock_state(state, &mut reply, LockReason::Manual);
            // Closing the welcome window also discards the UI's unsubmitted creation form.
            if !reply
                .events
                .iter()
                .any(|event| matches!(event, Event::Locked(_)))
            {
                reply.events.push(Event::Locked(LockReason::Manual));
            }
            reply.effects.push(super::Effect::HideWindow);
        }
        core.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::INFO,
                op,
                DiagnosticStage::FinalAllow,
                DiagnosticOutcome::Allowed,
                op_id,
            )
            .vault(vault_id),
        );
        self.finish(state);
        CloseReply::Allow(reply)
    }

    fn cancel(
        self,
        core: &Core,
        state: &mut State,
        reason: Option<DiagnosticReason>,
    ) -> CloseReply {
        let op = self.op();
        let op_id = self.op_id;
        let vault_id = state.access.target.as_ref().map(|v| v.id.clone());
        core.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::WARN,
                op,
                DiagnosticStage::Revoke,
                DiagnosticOutcome::Revoked,
                op_id,
            )
            .vault(vault_id)
            .reason(reason),
        );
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
        self.request_close_with_input(request, scope, false)
    }

    /// The host reports only whether input is still local to the editor.
    pub fn request_close_with_input(
        &self,
        request: String,
        scope: Scope,
        unsubmitted: bool,
    ) -> CloseReply {
        let mut result = self.with(|state| {
            let scope_op = match scope {
                Scope::Window => DiagnosticOp::CloseWindow,
                Scope::Process => DiagnosticOp::Quit,
            };
            let vault_id = state.access.target.as_ref().map(|v| v.id.clone());
            if state.access.stopped || state.completed_close_requests.contains(&request) {
                let op_id = self.diagnostics.next_op_id();
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::WARN,
                        scope_op,
                        DiagnosticStage::Request,
                        DiagnosticOutcome::Blocked,
                        op_id,
                    )
                    .vault(vault_id),
                );
                return CloseReply::Cancel;
            }
            let mut close = match state.close_request.take() {
                Some(close) if close.request == request && close.scope == scope => close,
                Some(close) => {
                    let op_id = self.diagnostics.next_op_id();
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::WARN,
                            scope_op,
                            DiagnosticStage::Request,
                            DiagnosticOutcome::Blocked,
                            op_id,
                        )
                        .vault(vault_id)
                        .reason(Some(DiagnosticReason::Busy)),
                    );
                    state.close_request = Some(close);
                    return CloseReply::Cancel;
                }
                None => {
                    let op_id = self.diagnostics.next_op_id();
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::INFO,
                            scope_op,
                            DiagnosticStage::Request,
                            DiagnosticOutcome::Started,
                            op_id,
                        )
                        .vault(vault_id.clone()),
                    );
                    PendingClose::new(request, scope, state.epoch, op_id)
                }
            };
            // A refresh cannot make already reported local edits eligible for a save.
            if unsubmitted && !close.unsubmitted {
                close.unsubmitted = true;
                if let Phase::WaitForSave { then, .. } = &mut close.phase {
                    *then = AfterSave::Confirm;
                }
            }
            // A waited save may finish while locked, but must not close a different session.
            if close.epoch != state.epoch
                && (matches!(close.phase, Phase::Confirm) || state.unlocked.is_some())
            {
                return close.cancel(self, state, Some(DiagnosticReason::StaleSession));
            }
            let then = match close.phase {
                Phase::Confirm => AfterSave::Confirm,
                Phase::WaitForSave {
                    finished: Some(false),
                    ..
                } => return close.cancel(self, state, Some(DiagnosticReason::SaveFailed)),
                Phase::WaitForSave {
                    finished: Some(true),
                    then,
                    ..
                } => then,
                Phase::WaitForSave { finished: None, .. } => {
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::INFO,
                            close.op(),
                            DiagnosticStage::WaitSave,
                            DiagnosticOutcome::Waiting,
                            close.op_id,
                        )
                        .vault(vault_id),
                    );
                    state.close_request = Some(close);
                    return CloseReply::WaitForSave;
                }
            };
            self.advance_close(state, close, then)
        });
        if let CloseReply::Allow(reply) = &mut result {
            self.autofill_session_changed(reply);
        }
        result
    }

    pub fn choose_close(&self, request: &str, decision: Decision) -> CloseReply {
        let mut result = self.with(|state| {
            let Some(close) = state.close_request.take() else {
                return CloseReply::Cancel;
            };
            if close.request != request {
                state.close_request = Some(close);
                return CloseReply::Cancel;
            }
            if close.epoch != state.epoch {
                return close.cancel(self, state, Some(DiagnosticReason::StaleSession));
            }
            if decision == Decision::Continue {
                let op = close.op();
                let op_id = close.op_id;
                let vault_id = state.access.target.as_ref().map(|v| v.id.clone());
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::INFO,
                        op,
                        DiagnosticStage::DraftDecision,
                        DiagnosticOutcome::Cancelled,
                        op_id,
                    )
                    .vault(vault_id)
                    .reason(Some(DiagnosticReason::DecisionContinue)),
                );
                close.finish(state);
                return CloseReply::Cancel;
            }
            if !matches!(close.phase, Phase::Confirm) {
                state.close_request = Some(close);
                return CloseReply::Cancel;
            }
            let then = match decision {
                Decision::Continue => unreachable!(),
                Decision::Discard => {
                    let op = close.op();
                    let op_id = close.op_id;
                    let vault_id = state.access.target.as_ref().map(|v| v.id.clone());
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::INFO,
                            op,
                            DiagnosticStage::DraftDecision,
                            DiagnosticOutcome::Succeeded,
                            op_id,
                        )
                        .vault(vault_id)
                        .reason(Some(DiagnosticReason::DecisionDiscard)),
                    );
                    AfterSave::Discard
                }
                Decision::Save => {
                    let op = close.op();
                    let op_id = close.op_id;
                    let vault_id = state.access.target.as_ref().map(|v| v.id.clone());
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::INFO,
                            op,
                            DiagnosticStage::DraftDecision,
                            DiagnosticOutcome::Succeeded,
                            op_id,
                        )
                        .vault(vault_id)
                        .reason(Some(DiagnosticReason::DecisionSave)),
                    );
                    AfterSave::Save
                }
            };
            self.advance_close(state, close, then)
        });
        if let CloseReply::Allow(reply) = &mut result {
            self.autofill_session_changed(reply);
        }
        result
    }

    fn advance_close(&self, state: &mut State, close: PendingClose, then: AfterSave) -> CloseReply {
        let vault_id = state.access.target.as_ref().map(|v| v.id.clone());
        if let Some(save) = &state.pending_save {
            if !save.can_wait_for_result() {
                return close.cancel(self, state, Some(DiagnosticReason::SaveBlocked));
            }
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    close.op(),
                    DiagnosticStage::WaitSave,
                    DiagnosticOutcome::Waiting,
                    close.op_id,
                )
                .vault(vault_id),
            );
            close.wait_for_save(save.id(), then, state);
            return CloseReply::WaitForSave;
        }
        match then {
            AfterSave::Confirm => self.confirm_close(state, close),
            AfterSave::Discard => self.discard_close(state, close),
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

    fn confirm_close(&self, state: &mut State, mut close: PendingClose) -> CloseReply {
        let draft = state
            .unlocked
            .as_ref()
            .filter(|vault| vault.drafts.has_dirty());
        if draft.is_none() && !close.unsubmitted {
            return close.allow(self, state);
        }
        let can_save = !close.unsubmitted
            && state.active_save_block().is_none()
            && draft.is_some_and(|vault| workspace::write_restriction(state, vault).is_none());
        let vault_id = state.access.target.as_ref().map(|v| v.id.clone());
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::INFO,
                close.op(),
                DiagnosticStage::DraftDecision,
                DiagnosticOutcome::ConfirmRequired,
                close.op_id,
            )
            .vault(vault_id)
            .meta(DiagnosticMeta {
                can_save: Some(can_save),
                ..DiagnosticMeta::default()
            }),
        );
        close.phase = Phase::Confirm;
        state.close_request = Some(close);
        CloseReply::Confirm { can_save }
    }

    fn discard_close(&self, state: &mut State, close: PendingClose) -> CloseReply {
        if let Some(unlocked) = state.unlocked.as_mut() {
            unlocked.drafts.clear();
        }
        close.allow(self, state)
    }

    fn save_close(&self, state: &mut State, close: PendingClose) -> CloseReply {
        if close.unsubmitted {
            return close.cancel(self, state, Some(DiagnosticReason::SaveBlocked));
        }
        let Some(unlocked) = state.unlocked.as_ref() else {
            return close.allow(self, state);
        };
        let Some(revision) = unlocked.drafts.close_revision(&unlocked.workspace) else {
            return close.allow(self, state);
        };
        if state.active_save_block().is_some()
            || workspace::write_restriction(state, unlocked).is_some()
        {
            return close.cancel(self, state, Some(DiagnosticReason::SaveBlocked));
        }
        let session = unlocked.workspace.clone();
        let vault_id = state.access.target.as_ref().map(|v| v.id.clone());
        let reply = match self.start_draft_save(state, &session, &revision) {
            Ok(reply) => reply,
            Err(error) => {
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::ERROR,
                        close.op(),
                        DiagnosticStage::WaitSave,
                        DiagnosticOutcome::Failed,
                        close.op_id,
                    )
                    .vault(vault_id)
                    .reason(Some(DiagnosticReason::SaveFailed)),
                );
                close.finish(state);
                return CloseReply::StartSave(Reply {
                    effects: Vec::new(),
                    events: vec![Event::Save(super::save::Event::Failed(error))],
                });
            }
        };
        let Some(save) = state.pending_save.as_ref() else {
            return close.cancel(self, state, Some(DiagnosticReason::SaveFailed));
        };
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::INFO,
                close.op(),
                DiagnosticStage::WaitSave,
                DiagnosticOutcome::Waiting,
                close.op_id,
            )
            .vault(vault_id),
        );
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
        let core = Core::new();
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
