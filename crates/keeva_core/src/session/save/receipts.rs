use super::super::{
    Core, FileError, FileIdentity, Outcome, Reply, State, SystemErrorDetail, Token,
};
use super::{Error, Pending, Phase, SaveFactors, readback};
use crate::diagnostics::{
    DiagnosticEvent, DiagnosticLevel, DiagnosticOp, DiagnosticOutcome, DiagnosticStage,
    identity_fingerprint, reason_from_file_error,
};
use crate::remote::SourceRead;

impl Core {
    pub(in crate::session) fn report_remote_save_read(
        &self,
        token: Token,
        result: Result<SourceRead, super::super::RemoteError>,
        now_ms: u64,
    ) -> Reply {
        let mut reply = Reply::default();
        if let Err(error) = &result {
            self.mark_remote_save_unavailable(token, *error, &mut reply);
        }
        reply.append(self.accept_save_read_receipt(
            token,
            result.map_err(super::super::remote::file_error),
            None,
            now_ms,
        ));
        reply
    }

    pub(in crate::session) fn report_remote_save_failure(
        &self,
        token: Token,
        error: super::super::RemoteError,
    ) -> Reply {
        let mut reply = Reply::default();
        self.mark_remote_save_unavailable(token, error, &mut reply);
        self.with(|state| {
            if let Some(save) = state
                .save
                .pending
                .take_if(|save| save.token == token && save.epoch == state.epoch)
            {
                let reference = save.operation.new_key_file_reference().map(str::to_owned);
                save.finish(
                    state,
                    &mut reply,
                    Some(Error::Publish(super::super::remote::file_error(error))),
                );
                self.release_access_refs(state, reference.into_iter().collect(), &mut reply);
            }
        });
        reply
    }

    fn mark_remote_save_unavailable(
        &self,
        token: Token,
        error: super::super::RemoteError,
        reply: &mut Reply,
    ) {
        let reason = match error {
            super::super::RemoteError::AuthExpired => crate::UnavailableReason::AuthExpired,
            super::super::RemoteError::NetworkUnavailable => {
                crate::UnavailableReason::NetworkUnavailable
            }
            _ => return,
        };
        self.with(|state| {
            if !state
                .save
                .pending
                .as_ref()
                .is_some_and(|save| save.token == token && save.epoch == state.epoch)
            {
                return;
            }
            if let Some(target) = state
                .access
                .target
                .as_mut()
                .filter(|target| target.source.connection_id().is_some())
            {
                target.unavailable_reason = Some(reason);
                self.mark_recent(&target.id, Some(reason), reply);
            }
        });
    }

    pub(in crate::session) fn report_remote_save_write(
        &self,
        token: Token,
        result: Result<(), crate::remote::RemoteWriteError>,
        _now_ms: u64,
    ) -> Reply {
        use crate::remote::RemoteWriteError;
        if result == Err(RemoteWriteError::Conflict) {
            return self.with(|state| {
                let mut reply = Reply::default();
                if let Some(save) = state.save.pending.take_if(|save| {
                    save.token == token
                        && save.epoch == state.epoch
                        && matches!(save.phase, Phase::Replacing { claimed: true, .. })
                }) {
                    let reference = save.operation.new_key_file_reference().map(str::to_owned);
                    save.finish(state, &mut reply, Some(Error::ExternalModification));
                    self.release_access_refs(state, reference.into_iter().collect(), &mut reply);
                }
                reply
            });
        }
        let mut reply = Reply::default();
        let result = match result {
            Ok(()) => self
                .with(|state| {
                    state
                        .save
                        .pending
                        .as_ref()
                        .filter(|save| save.token == token)
                        .map(|save| Some(save.original.identity.clone()))
                })
                .ok_or(FileError::Io),
            Err(RemoteWriteError::OutcomeUncertain) => Err(FileError::OutcomeUncertain),
            Err(RemoteWriteError::Failed(error)) => {
                self.mark_remote_save_unavailable(token, error, &mut reply);
                Err(super::super::remote::file_error(error))
            }
            Err(RemoteWriteError::Conflict) => unreachable!("conflict handled before replacement"),
        };
        reply.append(self.accept_save_replaced_receipt(token, result, None));
        reply
    }

    pub(in crate::session) fn report_save_receipt(
        &self,
        outcome: Outcome,
        system_error: Option<SystemErrorDetail>,
    ) -> Reply {
        match outcome {
            Outcome::FileRead { token, result } => {
                self.accept_save_read_receipt(token, result.map(SourceRead::from), system_error, 0)
            }
            Outcome::FileReplaced { token, result } => {
                self.accept_save_replaced_receipt(token, result, system_error)
            }
            _ => Reply::default(),
        }
    }

    fn accept_save_read_receipt(
        &self,
        token: Token,
        result: Result<SourceRead, FileError>,
        system_error: Option<SystemErrorDetail>,
        now_ms: u64,
    ) -> Reply {
        let mut reply = Reply::default();
        let (task, mut release) = self.with(|state| {
            self.prepare_save_read_task(state, token, result, system_error, now_ms, &mut reply)
        });
        if let Some(task) = task {
            let token = task.token;
            match self.process_save_read(task) {
                Ok(readback::VerifiedRead::Published {
                    model,
                    version,
                    ciphertext,
                    updated_at_ms,
                }) => {
                    self.finish_published_save_read(
                        token,
                        readback::PublishedRead {
                            model,
                            version,
                            ciphertext,
                            updated_at_ms,
                        },
                        release,
                        &mut reply,
                    );
                }
                verified => {
                    self.with(|state| {
                        if let Some(save) = state.save.pending.as_ref().filter(|s| s.token == token)
                        {
                            save.collect_release_refs(&mut release);
                        }
                        self.complete_save_read(state, token, verified, &mut reply);
                        self.release_access_refs(state, release, &mut reply);
                    });
                }
            }
        } else if !release.is_empty() {
            self.with(|state| self.release_access_refs(state, release, &mut reply));
        }
        reply
    }

    fn prepare_save_read_task(
        &self,
        state: &mut State,
        token: Token,
        result: Result<SourceRead, FileError>,
        system_error: Option<SystemErrorDetail>,
        now_ms: u64,
        reply: &mut Reply,
    ) -> (Option<readback::SaveRead>, Vec<String>) {
        let mut release = Vec::new();
        let Some(save) = state.save.pending.as_ref().filter(|s| s.token == token) else {
            self.release_late_file_receipt(
                state,
                token,
                Outcome::FileRead {
                    token,
                    result: result.map(|read| read.file),
                },
                system_error,
                reply,
            );
            return (None, release);
        };
        let Some(phase) = save.read_kind() else {
            return (None, release);
        };
        match result {
            Ok(read) => {
                let (expected_digest, expected_identity, uncertain) = save.published_expectation();
                (
                    Some(readback::SaveRead {
                        token,
                        phase,
                        session: save.session.clone(),
                        operation: save.operation.clone(),
                        original: save.original.clone(),
                        expected_digest,
                        expected_identity,
                        uncertain,
                        read,
                        now_ms,
                    }),
                    release,
                )
            }
            Err(error) => {
                let save = state.save.pending.take().expect("checked");
                save.collect_release_refs(&mut release);
                self.fail_save_read_receipt(state, save, phase, error, system_error, reply);
                (None, release)
            }
        }
    }

    fn accept_save_replaced_receipt(
        &self,
        token: Token,
        result: Result<Option<FileIdentity>, FileError>,
        system_error: Option<SystemErrorDetail>,
    ) -> Reply {
        let mut reply = Reply::default();
        self.with(|state| {
            let Some(mut save) = state.save.pending.take_if(|s| {
                s.token == token && matches!(s.phase, Phase::Replacing { claimed: true, .. })
            }) else {
                self.release_late_file_receipt(
                    state,
                    token,
                    Outcome::FileReplaced { token, result },
                    system_error,
                    &mut reply,
                );
                return;
            };
            let (expected_digest, factors, verified) = match &mut save.phase {
                Phase::Replacing {
                    expected_digest,
                    factors,
                    verified,
                    ..
                } => (*expected_digest, factors.clone(), verified.take()),
                _ => unreachable!(),
            };
            if save.epoch != state.epoch {
                self.revoke_late_replaced_receipt(state, save, system_error, &mut reply);
                return;
            }
            match result {
                Ok(expected_identity) => self.handle_replaced_ok(
                    state,
                    save,
                    expected_digest,
                    expected_identity,
                    factors,
                    verified,
                    &mut reply,
                ),
                Err(error @ (FileError::OutcomeUncertain | FileError::Unexpected)) => self
                    .handle_replaced_uncertain(
                        state,
                        save,
                        expected_digest,
                        factors,
                        verified,
                        error,
                        system_error,
                        &mut reply,
                    ),
                Err(error) => {
                    self.handle_replaced_failed(state, save, error, system_error, &mut reply)
                }
            }
        });
        reply
    }

    fn revoke_late_replaced_receipt(
        &self,
        state: &mut State,
        save: Pending,
        system_error: Option<SystemErrorDetail>,
        reply: &mut Reply,
    ) {
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::WARN,
                DiagnosticOp::SafeSave,
                DiagnosticStage::LateReceipt,
                DiagnosticOutcome::Revoked,
                save.op_id,
            )
            .vault(Some(save.library.clone()))
            .system_error(system_error),
        );
        let mut release = Vec::new();
        save.collect_release_refs(&mut release);
        save.finish(state, reply, None);
        self.release_access_refs(state, release, reply);
    }

    #[allow(clippy::too_many_arguments)]
    fn handle_replaced_ok(
        &self,
        state: &mut State,
        save: Pending,
        expected_digest: [u8; 32],
        expected_identity: Option<FileIdentity>,
        factors: SaveFactors,
        verified: Option<Box<keepass::Database>>,
        reply: &mut Reply,
    ) {
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::INFO,
                DiagnosticOp::SafeSave,
                DiagnosticStage::AtomicReplace,
                DiagnosticOutcome::Succeeded,
                save.op_id,
            )
            .vault(Some(save.library.clone()))
            .fingerprint(expected_identity.as_ref().and_then(identity_fingerprint)),
        );
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::INFO,
                DiagnosticOp::SafeSave,
                DiagnosticStage::Readback,
                DiagnosticOutcome::Started,
                save.op_id,
            )
            .vault(Some(save.library.clone())),
        );
        save.queue_published_read(
            self,
            state,
            Phase::ReadingPublished {
                expected_digest,
                expected_identity,
                factors,
                uncertain: false,
                verified,
            },
            reply,
        );
    }

    #[allow(clippy::too_many_arguments)]
    fn handle_replaced_uncertain(
        &self,
        state: &mut State,
        save: Pending,
        expected_digest: [u8; 32],
        factors: SaveFactors,
        verified: Option<Box<keepass::Database>>,
        error: FileError,
        system_error: Option<SystemErrorDetail>,
        reply: &mut Reply,
    ) {
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::WARN,
                DiagnosticOp::SafeSave,
                DiagnosticStage::AtomicReplace,
                DiagnosticOutcome::Uncertain,
                save.op_id,
            )
            .vault(Some(save.library.clone()))
            .reason(Some(reason_from_file_error(error)))
            .system_error(system_error),
        );
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::INFO,
                DiagnosticOp::SafeSave,
                DiagnosticStage::PostUncertainCheck,
                DiagnosticOutcome::Started,
                save.op_id,
            )
            .vault(Some(save.library.clone())),
        );
        save.queue_published_read(
            self,
            state,
            Phase::ReadingPublished {
                expected_digest,
                expected_identity: None,
                factors,
                uncertain: true,
                verified,
            },
            reply,
        );
    }

    fn handle_replaced_failed(
        &self,
        state: &mut State,
        save: Pending,
        error: FileError,
        system_error: Option<SystemErrorDetail>,
        reply: &mut Reply,
    ) {
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::ERROR,
                DiagnosticOp::SafeSave,
                DiagnosticStage::AtomicReplace,
                DiagnosticOutcome::Failed,
                save.op_id,
            )
            .vault(Some(save.library.clone()))
            .reason(Some(reason_from_file_error(error)))
            .system_error(system_error),
        );
        let mut release = Vec::new();
        save.collect_release_refs(&mut release);
        save.finish(state, reply, Some(Error::Publish(error)));
        self.release_access_refs(state, release, reply);
    }
}
