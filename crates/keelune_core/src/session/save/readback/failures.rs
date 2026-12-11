use super::super::super::{Core, Effect, FileError, Reply, State, Token, TokenOwner};
use super::super::{Error, Pending, Phase, SaveFactors};
use super::verify::{PrewriteRead, ReadKind, VerifiedRead};
use crate::diagnostics::{
    DiagnosticEvent, DiagnosticLevel, DiagnosticOp, DiagnosticOutcome, DiagnosticReason,
    DiagnosticStage, reason_from_file_error,
};
use crate::kdbx::writer::PreparedCandidate;
use crate::session::SystemErrorDetail;

enum ReadFailure {
    UncertainOriginal,
    UncertainCandidate,
    Error(Error),
}

fn readback_failure_stage(same_epoch: bool, save: &Pending) -> DiagnosticStage {
    if !same_epoch {
        DiagnosticStage::LateReceipt
    } else if save.is_uncertain_readback() {
        DiagnosticStage::PostUncertainCheck
    } else {
        DiagnosticStage::Readback
    }
}

impl Core {
    pub(in crate::session::save) fn fail_save_read_receipt(
        &self,
        state: &mut State,
        save: Pending,
        phase: ReadKind,
        error: FileError,
        system_error: Option<SystemErrorDetail>,
        reply: &mut Reply,
    ) {
        if phase == ReadKind::Published {
            let stage = if save.is_uncertain_readback() {
                DiagnosticStage::PostUncertainCheck
            } else {
                DiagnosticStage::Readback
            };
            let outcome_kind = if save.epoch == state.epoch {
                DiagnosticOutcome::Unresolved
            } else {
                DiagnosticOutcome::Revoked
            };
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::WARN,
                    DiagnosticOp::SafeSave,
                    stage,
                    outcome_kind,
                    save.op_id,
                )
                .vault(Some(save.library.clone()))
                .reason(Some(reason_from_file_error(error)))
                .system_error(system_error),
            );
            save.mark_unresolved(state, reply);
            return;
        }
        let issue = match (phase, error) {
            (ReadKind::KeyFile, FileError::TooLarge) => Error::CredentialKeyFile,
            (_, FileError::TooLarge) => Error::Limit,
            _ => Error::Read(error),
        };
        let current = save.epoch == state.epoch;
        let (stage, level, outcome_kind) = if current {
            (
                DiagnosticStage::PrewriteCheck,
                DiagnosticLevel::ERROR,
                DiagnosticOutcome::Failed,
            )
        } else {
            (
                DiagnosticStage::LateReceipt,
                DiagnosticLevel::WARN,
                DiagnosticOutcome::Revoked,
            )
        };
        self.diagnostics.record(
            DiagnosticEvent::new(
                level,
                DiagnosticOp::SafeSave,
                stage,
                outcome_kind,
                save.op_id,
            )
            .vault(Some(save.library.clone()))
            .reason(Some(reason_from_file_error(error)))
            .system_error(system_error),
        );
        save.finish(state, reply, current.then_some(issue));
    }

    pub(in crate::session::save) fn complete_save_read(
        &self,
        state: &mut State,
        token: Token,
        outcome: Result<VerifiedRead, Error>,
        reply: &mut Reply,
    ) {
        let Some(save) = state.save.pending.take_if(|pending| pending.token == token) else {
            return;
        };
        let Some(phase) = save.read_kind() else {
            state.save.pending = Some(save);
            return;
        };
        match outcome {
            Ok(VerifiedRead::KeyFile) => {
                self.complete_prewrite_read(state, save, PrewriteRead::KeyFile, reply);
            }
            Ok(VerifiedRead::Candidate {
                candidate,
                expected_digest,
                factors,
            }) => {
                self.complete_prewrite_read(
                    state,
                    save,
                    PrewriteRead::Candidate {
                        candidate,
                        expected_digest,
                        factors,
                    },
                    reply,
                );
            }
            Ok(VerifiedRead::Published { .. }) => {
                unreachable!("published read handled off-lock")
            }
            Ok(VerifiedRead::UncertainOriginal) => {
                self.complete_read_failure(
                    state,
                    save,
                    phase,
                    ReadFailure::UncertainOriginal,
                    reply,
                );
            }
            Ok(VerifiedRead::UncertainCandidate) => {
                self.complete_read_failure(
                    state,
                    save,
                    phase,
                    ReadFailure::UncertainCandidate,
                    reply,
                );
            }
            Err(error) => {
                self.complete_read_failure(state, save, phase, ReadFailure::Error(error), reply);
            }
        }
    }

    fn complete_prewrite_read(
        &self,
        state: &mut State,
        mut save: Pending,
        read: PrewriteRead,
        reply: &mut Reply,
    ) {
        if !save.can_continue(state) {
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::WARN,
                    DiagnosticOp::SafeSave,
                    DiagnosticStage::LateReceipt,
                    DiagnosticOutcome::Revoked,
                    save.op_id,
                )
                .vault(Some(save.library.clone())),
            );
            save.finish(state, reply, None);
            return;
        }
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::INFO,
                DiagnosticOp::SafeSave,
                DiagnosticStage::PrewriteCheck,
                DiagnosticOutcome::Succeeded,
                save.op_id,
            )
            .vault(Some(save.library.clone())),
        );
        match read {
            PrewriteRead::KeyFile => match save.queue_read(self, state, Phase::ReadingOriginal) {
                Ok(next) => {
                    reply.append(next);
                    state.save.pending = Some(save);
                }
                Err(error) => save.finish(state, reply, Some(error)),
            },
            PrewriteRead::Candidate {
                candidate,
                expected_digest,
                factors,
            } => {
                self.queue_atomic_replace(
                    state,
                    save,
                    *candidate,
                    expected_digest,
                    *factors,
                    reply,
                );
            }
        }
    }

    fn queue_atomic_replace(
        &self,
        state: &mut State,
        mut save: Pending,
        candidate: PreparedCandidate,
        expected_digest: [u8; 32],
        factors: SaveFactors,
        reply: &mut Reply,
    ) {
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::INFO,
                DiagnosticOp::SafeSave,
                DiagnosticStage::AtomicReplace,
                DiagnosticOutcome::Started,
                save.op_id,
            )
            .vault(Some(save.library.clone())),
        );
        let bytes = zeroize::Zeroizing::new(candidate.into_encrypted());
        if save.token != 0 {
            state.tokens.remove(save.token);
        }
        let token = state.tokens.issue(TokenOwner::Save);
        save.token = token;
        save.phase = Phase::Replacing {
            expected_digest,
            factors,
            claimed: false,
        };
        let effect = if let Some(reference) = save.source.local_reference().map(str::to_owned) {
            Ok(Reply {
                http_tasks: Vec::new(),
                effects: vec![Effect::AtomicReplace {
                    token,
                    reference,
                    bytes,
                }],
                ..Reply::default()
            })
        } else {
            self.queue_remote_save_write(
                state,
                token,
                save.source.clone(),
                save.original.remote_version.clone(),
                bytes,
            )
        };
        match effect {
            Ok(next_reply) => {
                reply.append(next_reply);
                state.save.pending = Some(save);
            }
            Err(error) => save.finish(state, reply, Some(error)),
        }
    }

    fn complete_read_failure(
        &self,
        state: &mut State,
        save: Pending,
        phase: ReadKind,
        failure: ReadFailure,
        reply: &mut Reply,
    ) {
        let same_epoch = save.epoch == state.epoch;
        match failure {
            ReadFailure::UncertainOriginal => {
                self.record_uncertain_original_failure(state, save, same_epoch, reply);
            }
            ReadFailure::UncertainCandidate => {
                self.record_uncertain_candidate_failure(state, save, same_epoch, reply);
            }
            ReadFailure::Error(Error::OutcomeUncertain) if phase == ReadKind::Published => {
                self.record_published_uncertain_failure(state, save, same_epoch, reply);
            }
            ReadFailure::Error(Error::Read(_) | Error::Limit | Error::ReadbackUnavailable)
                if phase == ReadKind::Published =>
            {
                self.record_published_unavailable_failure(state, save, same_epoch, reply);
            }
            ReadFailure::Error(error) => {
                self.record_save_read_error(state, save, phase, error, same_epoch, reply);
            }
        }
    }

    fn record_uncertain_original_failure(
        &self,
        state: &mut State,
        save: Pending,
        same_epoch: bool,
        reply: &mut Reply,
    ) {
        let (stage, level, outcome_kind) = if same_epoch {
            (
                DiagnosticStage::PostUncertainCheck,
                DiagnosticLevel::ERROR,
                DiagnosticOutcome::Failed,
            )
        } else {
            (
                DiagnosticStage::LateReceipt,
                DiagnosticLevel::WARN,
                DiagnosticOutcome::Revoked,
            )
        };
        self.diagnostics.record(
            DiagnosticEvent::new(
                level,
                DiagnosticOp::SafeSave,
                stage,
                outcome_kind,
                save.op_id,
            )
            .vault(Some(save.library.clone()))
            .reason(Some(DiagnosticReason::UncertainOriginal)),
        );
        save.finish(
            state,
            reply,
            same_epoch.then_some(Error::Publish(FileError::Io)),
        );
    }

    fn record_uncertain_candidate_failure(
        &self,
        state: &mut State,
        save: Pending,
        same_epoch: bool,
        reply: &mut Reply,
    ) {
        let (stage, outcome_kind) = if same_epoch {
            (
                DiagnosticStage::PostUncertainCheck,
                DiagnosticOutcome::Blocked,
            )
        } else {
            (DiagnosticStage::LateReceipt, DiagnosticOutcome::Revoked)
        };
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::WARN,
                DiagnosticOp::SafeSave,
                stage,
                outcome_kind,
                save.op_id,
            )
            .vault(Some(save.library.clone()))
            .reason(Some(DiagnosticReason::UncertainCandidate)),
        );
        // Keep the draft intact and block further writes until the user explicitly reloads or discards.
        save.finish(state, reply, same_epoch.then_some(Error::OutcomeUncertain));
    }

    fn record_published_uncertain_failure(
        &self,
        state: &mut State,
        save: Pending,
        same_epoch: bool,
        reply: &mut Reply,
    ) {
        let stage = readback_failure_stage(same_epoch, &save);
        let outcome_kind = if same_epoch {
            DiagnosticOutcome::Uncertain
        } else {
            DiagnosticOutcome::Revoked
        };
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::WARN,
                DiagnosticOp::SafeSave,
                stage,
                outcome_kind,
                save.op_id,
            )
            .vault(Some(save.library.clone()))
            .reason(Some(DiagnosticReason::OutcomeUncertain)),
        );
        save.finish(state, reply, same_epoch.then_some(Error::OutcomeUncertain));
    }

    fn record_published_unavailable_failure(
        &self,
        state: &mut State,
        save: Pending,
        same_epoch: bool,
        reply: &mut Reply,
    ) {
        let stage = readback_failure_stage(same_epoch, &save);
        let outcome_kind = if same_epoch {
            DiagnosticOutcome::Unresolved
        } else {
            DiagnosticOutcome::Revoked
        };
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::WARN,
                DiagnosticOp::SafeSave,
                stage,
                outcome_kind,
                save.op_id,
            )
            .vault(Some(save.library.clone()))
            .reason(Some(DiagnosticReason::ReadbackUnavailable)),
        );
        save.mark_unresolved(state, reply);
    }

    fn record_save_read_error(
        &self,
        state: &mut State,
        save: Pending,
        phase: ReadKind,
        error: Error,
        same_epoch: bool,
        reply: &mut Reply,
    ) {
        let (stage, level, outcome_kind, reason) = if !same_epoch {
            (
                DiagnosticStage::LateReceipt,
                DiagnosticLevel::WARN,
                DiagnosticOutcome::Revoked,
                None,
            )
        } else if matches!(error, Error::ExternalModification) {
            (
                DiagnosticStage::ExternalModification,
                DiagnosticLevel::WARN,
                DiagnosticOutcome::Blocked,
                Some(DiagnosticReason::ExternalModification),
            )
        } else {
            let stage = match phase {
                ReadKind::KeyFile | ReadKind::Original => DiagnosticStage::PrewriteCheck,
                ReadKind::Published => DiagnosticStage::Readback,
            };
            let reason = match error {
                Error::Conflict => Some(DiagnosticReason::Conflict),
                Error::Publish(FileError::PermissionDenied) => {
                    Some(DiagnosticReason::PermissionDenied)
                }
                Error::Limit => Some(DiagnosticReason::TooLarge),
                Error::Unavailable => Some(DiagnosticReason::IdentityMissing),
                _ => Some(DiagnosticReason::SaveFailed),
            };
            (
                stage,
                DiagnosticLevel::ERROR,
                DiagnosticOutcome::Failed,
                reason,
            )
        };
        self.diagnostics.record(
            DiagnosticEvent::new(
                level,
                DiagnosticOp::SafeSave,
                stage,
                outcome_kind,
                save.op_id,
            )
            .vault(Some(save.library.clone()))
            .reason(reason),
        );
        save.finish(state, reply, same_epoch.then_some(error));
    }
}
