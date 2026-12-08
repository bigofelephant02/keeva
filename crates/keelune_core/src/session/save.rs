//! Authenticated vault writes using precheck, atomic replace, and readback verification.
use keepass::Database;
use zeroize::Zeroizing;

use super::{
    Core, Effect, Event as SessionEvent, FileError, FileIdentity, Outcome, Reply, State,
    SystemErrorDetail, Token, draft, kdbx, structure, workspace, workspace_media,
};
use crate::diagnostics::{
    DiagnosticEvent, DiagnosticLevel, DiagnosticOp, DiagnosticOutcome, DiagnosticReason,
    DiagnosticStage, identity_fingerprint, reason_from_file_error,
};
use crate::kdbx::writer::WriteError;
use crate::remote::{SourceRead, SourceSelection, VaultSource};

pub(super) mod credential_picker;
mod credentials;
mod operation;
mod readback;
mod settings;
mod types;
mod web_totp;
pub use credential_picker::CredentialKeyFileSelection;
use credentials::Credentials;
pub use credentials::{CredentialChange, CredentialKeyFileChange, CredentialSaveRequest};
use operation::Operation;
pub(super) use settings::SettingsPreview;
pub use settings::{LibrarySettings, LibrarySettingsEdit, LibrarySettingsPreview};
pub use types::*;
pub(crate) use web_totp::VerifiedWebTotpSave;
pub(super) use web_totp::{WebTotpBindOperation, WebTotpTarget};

enum SaveReceipt {
    Read {
        token: Token,
        result: Result<SourceRead, FileError>,
    },
    Replaced {
        token: Token,
        result: Result<Option<FileIdentity>, FileError>,
    },
}

pub(super) struct SaveBlock {
    pub(super) library: String,
    pub(super) kind: SaveBlockKind,
}

enum Phase {
    ReadingKeyFile,
    ReadingOriginal,
    Replacing {
        expected_digest: [u8; 32],
        factors: SaveFactors,
        claimed: bool,
    },
    ReadingPublished {
        expected_digest: [u8; 32],
        expected_identity: Option<FileIdentity>,
        factors: SaveFactors,
        uncertain: bool,
    },
    Unresolved {
        expected_digest: [u8; 32],
        expected_identity: Option<FileIdentity>,
        factors: SaveFactors,
        uncertain: bool,
    },
}

pub(super) struct Pending {
    id: Token,
    op_id: u64,
    session: String,
    operation: Operation,
    original: FileVersion,
    source: VaultSource,
    library: String,
    epoch: u64,
    token: Token,
    phase: Phase,
}

pub(super) struct VerifiedModel {
    pub(super) database: Database,
    pub(super) draft_auth: Option<draft::Authenticated>,
    pub(super) digest: Zeroizing<[u8; 32]>,
}

#[derive(Clone)]
struct SaveFactors {
    digest: Zeroizing<[u8; 32]>,
    key_file: Option<Zeroizing<String>>,
}

fn source_factors(vault: &super::Unlocked, version: &FileVersion) -> Result<SaveFactors, Error> {
    let auth = vault.draft_auth.as_ref().ok_or(Error::Unavailable)?;
    if auth.authenticated_source() != *version {
        return Err(Error::Conflict);
    }
    let key_file = auth
        .authorized_source_factor(&version.identity, &version.digest)
        .map_err(|_| Error::Conflict)?;
    Ok(SaveFactors {
        digest: vault.digest.clone(),
        key_file,
    })
}

impl Pending {
    pub(super) fn id(&self) -> Token {
        self.id
    }
    pub(super) fn receipt_token(&self) -> Token {
        self.token
    }
    pub(super) fn can_wait_for_result(&self) -> bool {
        !self.is_unresolved()
    }
    pub(super) fn is_unresolved(&self) -> bool {
        matches!(self.phase, Phase::Unresolved { .. })
    }

    pub(super) fn uses_reference(&self, reference: &str) -> bool {
        self.source.local_reference() == Some(reference)
            || self.operation.new_key_file_reference() == Some(reference)
    }

    pub(super) fn blocks_changes_to(&self, state: &State, session: &str) -> bool {
        self.session == session
            || (self.is_unresolved()
                && state
                    .access
                    .target
                    .as_ref()
                    .is_some_and(|t| t.id == self.library))
    }

    fn verify_factors(&self) -> Option<SaveFactors> {
        match &self.phase {
            Phase::ReadingPublished { factors, .. } | Phase::Unresolved { factors, .. } => {
                Some(factors.clone())
            }
            _ => None,
        }
    }

    fn can_continue(&self, state: &State) -> bool {
        self.epoch == state.epoch
            && workspace::unlocked(state, &self.session).is_ok_and(|vault| {
                workspace::write_restriction(state, vault).is_none()
                    && self.operation.is_current(vault)
            })
    }

    fn unresolved_operation(&self, state: &State, session: &str) -> Option<&Operation> {
        (self.session == session && self.is_unresolved() && self.can_continue(state))
            .then_some(&self.operation)
    }

    fn queue_read(
        &mut self,
        core: &Core,
        state: &mut State,
        phase: Phase,
    ) -> Result<Effect, Error> {
        let token = state.token();
        self.token = token;
        let reference = if matches!(phase, Phase::ReadingKeyFile) {
            Some((
                self.operation
                    .new_key_file_reference()
                    .expect("key-file read requires selection")
                    .to_owned(),
                kdbx::MAX_KEYFILE_BYTES as u64,
            ))
        } else {
            self.source
                .local_reference()
                .map(|reference| (reference.to_owned(), kdbx::MAX_DATABASE_BYTES as u64))
        };
        self.phase = phase;
        if let Some((reference, max_bytes)) = reference {
            Ok(Effect::ReadFile {
                token,
                reference,
                max_bytes,
            })
        } else {
            core.queue_remote_save_read(state, token, self.source.clone())
                .map_err(|error| Error::Read(super::remote::file_error(error)))
        }
    }

    fn note_web_totp_failure(&self, state: &mut State, reason: &'static str) {
        if self.epoch == state.epoch
            && let Operation::WebTotpBind(operation) = &self.operation
        {
            state.verified_web_totp_save = None;
            state.failed_web_totp_save = Some((operation.bind_id.clone(), reason));
        }
    }

    fn finish(self, state: &mut State, reply: &mut Reply, error: Option<Error>) {
        state.close_save_finished(self.id, false);
        let error = match error {
            Some(Error::ExternalModification) if self.epoch != state.epoch => None,
            Some(Error::ExternalModification) => {
                state.note_save_block(&self.library, SaveBlockKind::ExternalModification);
                Some(Error::ExternalModification)
            }
            Some(Error::OutcomeUncertain) if self.epoch != state.epoch => None,
            Some(Error::OutcomeUncertain) => {
                state.note_save_block(&self.library, SaveBlockKind::OutcomeUncertain);
                Some(Error::OutcomeUncertain)
            }
            other => other,
        };
        if let Some(error) = error {
            let reason = if matches!(error, Error::OutcomeUncertain | Error::ReadbackUnavailable) {
                "readbackUncertain"
            } else {
                "saveFailed"
            };
            self.note_web_totp_failure(state, reason);
            reply.events.push(SessionEvent::Save(Event::Failed(error)));
        }
    }

    fn finish_verified(self, state: &mut State, reply: &mut Reply) {
        if let Operation::WebTotpBind(operation) = &self.operation
            && !state
                .verified_web_totp_save
                .as_ref()
                .is_some_and(|verified| {
                    verified.bind_id == operation.bind_id && verified.epoch == self.epoch
                })
        {
            self.note_web_totp_failure(state, "saveFailed");
        }
        state.close_save_finished(self.id, true);
        let _ = reply;
    }

    fn mark_unresolved(mut self, state: &mut State, reply: &mut Reply) {
        if let Phase::ReadingPublished {
            expected_digest,
            expected_identity,
            factors,
            uncertain,
        } = self.phase
        {
            self.phase = Phase::Unresolved {
                expected_digest,
                expected_identity,
                factors,
                uncertain,
            };
        }
        if self.epoch == state.epoch {
            self.note_web_totp_failure(state, "readbackUncertain");
            reply.events.push(SessionEvent::Save(Event::Failed(
                Error::ReadbackUnavailable,
            )));
        }
        state.close_save_finished(self.id, false);
        state.pending_save = Some(self);
    }
}

impl From<draft::write::CandidateError> for Error {
    fn from(error: draft::write::CandidateError) -> Self {
        use draft::{Error as DraftError, write::CandidateError::*};
        match error {
            NoChanges => Self::NoChanges,
            Draft(DraftError::Busy) => Self::Busy,
            Draft(DraftError::BaseChanged) | Write(WriteError::SourceChanged) => Self::Conflict,
            Draft(DraftError::StaleSession | DraftError::StaleRevision | DraftError::NoDraft) => {
                Self::Stale
            }
            Draft(DraftError::Unavailable) => Self::Unavailable,
            Draft(DraftError::TitleRequired) => Self::TitleRequired,
            Draft(DraftError::Limit) | Write(WriteError::ResourceLimit) => Self::Limit,
            Write(WriteError::Restricted(_)) => Self::Unsupported,
            _ => Self::Candidate,
        }
    }
}

impl Core {
    pub fn save_block_kind(&self) -> Option<SaveBlockKind> {
        self.with(|state| state.active_save_block().map(|block| block.kind))
    }

    pub fn reload_after_save_block(&self, session: &str) -> Result<Reply, Error> {
        let mut reply = self.with(|state| {
            workspace::unlocked(state, session).map_err(|_| Error::Stale)?;
            if state.active_save_block().is_none() {
                return Err(Error::NoChanges);
            }
            if state.pending_save.is_some() {
                return Err(Error::Busy);
            }
            let file = state
                .access
                .target
                .as_ref()
                .map(SourceSelection::from)
                .ok_or(Error::Unavailable)?;
            let mut reply = Reply::default();
            self.lock_state(state, &mut reply, super::LockReason::Manual);
            self.begin_reload(state, file, &mut reply);
            Ok(reply)
        })?;
        self.autofill_session_changed(&mut reply);
        Ok(reply)
    }

    pub fn request_draft_save(
        &self,
        session: &str,
        revision: &draft::Revision,
    ) -> Result<Reply, Error> {
        self.with(|state| self.start_draft_save(state, session, revision))
    }

    pub(super) fn start_draft_save(
        &self,
        state: &mut State,
        session: &str,
        revision: &draft::Revision,
    ) -> Result<Reply, Error> {
        save_workspace(state, session)?;
        if let Some(reply) = self.retry_save(
            state,
            session,
            |op| matches!(op, Operation::Draft { revision: r, .. } if *r == *revision),
        )? {
            return Ok(reply);
        }
        let vault = save_workspace(state, session)?;
        let auth = vault.draft_auth.as_ref().ok_or(Error::Unavailable)?;
        let (original, entry) = vault.drafts.save_source(session, auth, revision)?;
        self.start_save(
            state,
            session,
            Operation::Draft {
                revision: revision.clone(),
                entry,
            },
            original,
        )
    }

    pub fn request_structure_save(
        &self,
        session: &str,
        reference: Token,
        decision: structure::Decision<'_>,
    ) -> Result<Reply, Error> {
        self.with(|state| {
            save_workspace(state, session)?;
            if let Some(reply) = self.retry_save(
                state,
                session,
                |op| matches!(op, Operation::Structure(c) if c.reference == reference),
            )? {
                return Ok(reply);
            }
            let original = state.non_draft_source(session)?;
            let command = structure::approve(state, session, reference, decision)
                .map_err(Error::Structure)?;
            let reply = self.start_save(state, session, Operation::Structure(command), original)?;
            workspace::unlocked_mut(state, session)
                .map_err(|_| Error::Stale)?
                .structure_command = None;
            Ok(reply)
        })
    }

    pub fn request_history_deletion(
        &self,
        session: &str,
        entry: &str,
        version: &str,
        confirmed: bool,
    ) -> Result<Reply, Error> {
        self.with(|state| {
            save_workspace(state, session)?;
            if !confirmed { return Err(Error::HistoryConfirmationRequired); }
            if let Some(reply) = self.retry_save(state, session, |op| matches!(op, Operation::DeleteHistory(d) if d.entry == entry && d.version == version))? {
                return Ok(reply);
            }
            let original = state.non_draft_source(session)?;
            let vault = save_workspace(state, session)?;
            let deletion = workspace_media::Deletion::new(vault, entry, version)?;
            self.start_save(state, session, Operation::DeleteHistory(deletion), original)
        })
    }

    pub fn structure_undo_state(&self, session: &str) -> Result<structure::UndoState, Error> {
        self.with(|state| {
            let vault = workspace::unlocked(state, session).map_err(|_| Error::Stale)?;
            Ok(state.structure_history(vault))
        })
    }

    pub fn request_structure_undo(
        &self,
        session: &str,
        reference: Token,
        direction: structure::Direction,
    ) -> Result<Reply, Error> {
        self.with(|state| {
            let vault = save_workspace(state, session)?;
            if vault.snapshot != reference { return Err(Error::Structure(structure::CommandError::Expired)); }
            if let Some(reply) = self.retry_save(state, session, |op| matches!(op, Operation::Replay(r) if r.reference == reference && r.direction == direction))? {
                return Ok(reply);
            }
            let original = state.non_draft_source(session)?;
            let vault = save_workspace(state, session)?;
            let replay = vault.structure_history.plan(reference, original.digest, direction).ok_or(Error::NoChanges)?;
            let reply = self.start_save(state, session, Operation::Replay(replay), original)?;
            workspace::unlocked_mut(state, session).map_err(|_| Error::Stale)?.structure_command = None;
            Ok(reply)
        })
    }

    pub(super) fn report_remote_save_read(
        &self,
        token: Token,
        result: Result<SourceRead, super::RemoteError>,
        now_ms: u64,
    ) -> Reply {
        let mut reply = Reply::default();
        if let Err(error) = &result {
            self.mark_remote_save_unavailable(token, *error, &mut reply);
        }
        reply.append(self.report_save_fact(
            SaveReceipt::Read {
                token,
                result: result.map_err(super::remote::file_error),
            },
            None,
            now_ms,
        ));
        reply
    }

    pub(super) fn report_remote_save_failure(
        &self,
        token: Token,
        error: super::RemoteError,
    ) -> Reply {
        let mut reply = Reply::default();
        self.mark_remote_save_unavailable(token, error, &mut reply);
        self.with(|state| {
            if let Some(save) = state
                .pending_save
                .take_if(|save| save.token == token && save.epoch == state.epoch)
            {
                let reference = save.operation.new_key_file_reference().map(str::to_owned);
                save.finish(
                    state,
                    &mut reply,
                    Some(Error::Publish(super::remote::file_error(error))),
                );
                self.release_access_refs(state, reference.into_iter().collect(), &mut reply);
            }
        });
        reply
    }

    fn mark_remote_save_unavailable(
        &self,
        token: Token,
        error: super::RemoteError,
        reply: &mut Reply,
    ) {
        let reason = match error {
            super::RemoteError::AuthExpired => crate::UnavailableReason::AuthExpired,
            super::RemoteError::NetworkUnavailable => crate::UnavailableReason::NetworkUnavailable,
            _ => return,
        };
        self.with(|state| {
            if !state
                .pending_save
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

    pub(super) fn report_remote_save_write(
        &self,
        token: Token,
        result: Result<(), crate::remote::RemoteWriteError>,
        now_ms: u64,
    ) -> Reply {
        use crate::remote::RemoteWriteError;
        if result == Err(RemoteWriteError::Conflict) {
            return self.with(|state| {
                let mut reply = Reply::default();
                if let Some(save) = state.pending_save.take_if(|save| {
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
                        .pending_save
                        .as_ref()
                        .filter(|save| save.token == token)
                        .map(|save| Some(save.original.identity.clone()))
                })
                .ok_or(FileError::Io),
            Err(RemoteWriteError::OutcomeUncertain) => Err(FileError::OutcomeUncertain),
            Err(RemoteWriteError::Failed(error)) => {
                self.mark_remote_save_unavailable(token, error, &mut reply);
                Err(super::remote::file_error(error))
            }
            Err(RemoteWriteError::Conflict) => unreachable!("conflict handled before replacement"),
        };
        reply.append(self.report_save_fact(SaveReceipt::Replaced { token, result }, None, now_ms));
        reply
    }

    pub(super) fn report_save_receipt(
        &self,
        outcome: Outcome,
        system_error: Option<SystemErrorDetail>,
    ) -> Reply {
        let receipt = match outcome {
            Outcome::FileRead { token, result } => SaveReceipt::Read {
                token,
                result: result.map(SourceRead::from),
            },
            Outcome::FileReplaced { token, result } => SaveReceipt::Replaced { token, result },
            _ => return Reply::default(),
        };
        self.report_save_fact(receipt, system_error, 0)
    }

    fn report_save_fact(
        &self,
        receipt: SaveReceipt,
        system_error: Option<SystemErrorDetail>,
        now_ms: u64,
    ) -> Reply {
        let mut reply = Reply::default();
        let mut release = Vec::new();
        let task = self.with(|state| match receipt {
            SaveReceipt::Read { token, result } => {
                let Some(save) = state.pending_save.as_ref().filter(|s| s.token == token) else {
                    self.release_late_file_receipt(
                        state,
                        token,
                        Outcome::FileRead {
                            token,
                            result: result.map(|read| read.file),
                        },
                        system_error,
                        &mut reply,
                    );
                    return None;
                };
                let phase = match &save.phase {
                    Phase::ReadingKeyFile => readback::ReadKind::KeyFile,
                    Phase::ReadingOriginal => readback::ReadKind::Original,
                    Phase::ReadingPublished { .. } => readback::ReadKind::Published,
                    _ => return None,
                };
                match result {
                    Ok(read) => {
                        let (expected_digest, expected_identity, uncertain) = match &save.phase {
                            Phase::ReadingPublished {
                                expected_digest,
                                expected_identity,
                                uncertain,
                                ..
                            } => (
                                Some(*expected_digest),
                                expected_identity.clone(),
                                *uncertain,
                            ),
                            _ => (None, None, false),
                        };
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
                        })
                    }
                    Err(error) => {
                        let save = state.pending_save.take().expect("checked");
                        let op_id = save.op_id;
                        let library = save.library.clone();
                        let uncertain = matches!(
                            save.phase,
                            Phase::ReadingPublished {
                                uncertain: true,
                                ..
                            }
                        );
                        release.extend(
                            save.operation
                                .new_key_file_reference()
                                .map(ToOwned::to_owned),
                        );
                        release.extend(save.source.local_reference().map(str::to_owned));
                        if phase == readback::ReadKind::Published {
                            let stage = if uncertain {
                                DiagnosticStage::PostUncertainCheck
                            } else {
                                DiagnosticStage::Readback
                            };
                            let (outcome_kind, level) = if save.epoch == state.epoch {
                                (DiagnosticOutcome::Unresolved, DiagnosticLevel::WARN)
                            } else {
                                (DiagnosticOutcome::Revoked, DiagnosticLevel::WARN)
                            };
                            self.diagnostics.record(
                                DiagnosticEvent::new(
                                    level,
                                    DiagnosticOp::SafeSave,
                                    stage,
                                    outcome_kind,
                                    op_id,
                                )
                                .vault(Some(library))
                                .reason(Some(reason_from_file_error(error)))
                                .system_error(system_error),
                            );
                            save.mark_unresolved(state, &mut reply);
                        } else {
                            let issue = match (phase, error) {
                                (readback::ReadKind::KeyFile, FileError::TooLarge) => {
                                    Error::CredentialKeyFile
                                }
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
                                    op_id,
                                )
                                .vault(Some(library))
                                .reason(Some(reason_from_file_error(error)))
                                .system_error(system_error),
                            );
                            save.finish(state, &mut reply, current.then_some(issue));
                        }
                        None
                    }
                }
            }
            SaveReceipt::Replaced { token, result } => {
                let Some(mut save) = state.pending_save.take_if(|s| {
                    s.token == token && matches!(s.phase, Phase::Replacing { claimed: true, .. })
                }) else {
                    self.release_late_file_receipt(
                        state,
                        token,
                        Outcome::FileReplaced { token, result },
                        system_error,
                        &mut reply,
                    );
                    return None;
                };
                let Phase::Replacing {
                    expected_digest,
                    ref factors,
                    ..
                } = save.phase
                else {
                    unreachable!()
                };
                let factors = factors.clone();
                let op_id = save.op_id;
                let library = save.library.clone();
                if save.epoch != state.epoch {
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::WARN,
                            DiagnosticOp::SafeSave,
                            DiagnosticStage::LateReceipt,
                            DiagnosticOutcome::Revoked,
                            op_id,
                        )
                        .vault(Some(library))
                        .system_error(system_error),
                    );
                    release.extend(
                        save.operation
                            .new_key_file_reference()
                            .map(ToOwned::to_owned),
                    );
                    release.extend(save.source.local_reference().map(str::to_owned));
                    save.finish(state, &mut reply, None);
                    return None;
                }
                match result {
                    Ok(expected_identity) => {
                        self.diagnostics.record(
                            DiagnosticEvent::new(
                                DiagnosticLevel::INFO,
                                DiagnosticOp::SafeSave,
                                DiagnosticStage::AtomicReplace,
                                DiagnosticOutcome::Succeeded,
                                op_id,
                            )
                            .vault(Some(library.clone()))
                            .fingerprint(expected_identity.as_ref().and_then(identity_fingerprint)),
                        );
                        self.diagnostics.record(
                            DiagnosticEvent::new(
                                DiagnosticLevel::INFO,
                                DiagnosticOp::SafeSave,
                                DiagnosticStage::Readback,
                                DiagnosticOutcome::Started,
                                op_id,
                            )
                            .vault(Some(library)),
                        );
                        let effect = save.queue_read(
                            self,
                            state,
                            Phase::ReadingPublished {
                                expected_digest,
                                expected_identity,
                                factors,
                                uncertain: false,
                            },
                        );
                        match effect {
                            Ok(effect) => {
                                reply.effects.push(effect);
                                state.pending_save = Some(save);
                            }
                            Err(error) => save.finish(state, &mut reply, Some(error)),
                        }
                    }
                    Err(FileError::OutcomeUncertain) => {
                        self.diagnostics.record(
                            DiagnosticEvent::new(
                                DiagnosticLevel::WARN,
                                DiagnosticOp::SafeSave,
                                DiagnosticStage::AtomicReplace,
                                DiagnosticOutcome::Uncertain,
                                op_id,
                            )
                            .vault(Some(library.clone()))
                            .reason(Some(DiagnosticReason::OutcomeUncertain))
                            .system_error(system_error),
                        );
                        self.diagnostics.record(
                            DiagnosticEvent::new(
                                DiagnosticLevel::INFO,
                                DiagnosticOp::SafeSave,
                                DiagnosticStage::PostUncertainCheck,
                                DiagnosticOutcome::Started,
                                op_id,
                            )
                            .vault(Some(library)),
                        );
                        let effect = save.queue_read(
                            self,
                            state,
                            Phase::ReadingPublished {
                                expected_digest,
                                expected_identity: None,
                                factors,
                                uncertain: true,
                            },
                        );
                        match effect {
                            Ok(effect) => {
                                reply.effects.push(effect);
                                state.pending_save = Some(save);
                            }
                            Err(error) => save.finish(state, &mut reply, Some(error)),
                        }
                    }
                    Err(error) => {
                        self.diagnostics.record(
                            DiagnosticEvent::new(
                                DiagnosticLevel::ERROR,
                                DiagnosticOp::SafeSave,
                                DiagnosticStage::AtomicReplace,
                                DiagnosticOutcome::Failed,
                                op_id,
                            )
                            .vault(Some(library))
                            .reason(Some(reason_from_file_error(error)))
                            .system_error(system_error),
                        );
                        release.extend(
                            save.operation
                                .new_key_file_reference()
                                .map(ToOwned::to_owned),
                        );
                        release.extend(save.source.local_reference().map(str::to_owned));
                        save.finish(state, &mut reply, Some(Error::Publish(error)));
                    }
                }
                None
            }
        });
        if let Some(task) = task {
            let token = task.token;
            let verified = self.process_save_read(task);
            self.with(|state| {
                if let Some(save) = state.pending_save.as_ref().filter(|s| s.token == token) {
                    release.extend(
                        save.operation
                            .new_key_file_reference()
                            .map(ToOwned::to_owned),
                    );
                    release.extend(save.source.local_reference().map(str::to_owned));
                }
                self.complete_save_read(state, token, verified, &mut reply);
                self.release_access_refs(state, release, &mut reply);
            });
        } else if !release.is_empty() {
            self.with(|state| self.release_access_refs(state, release, &mut reply));
        }
        reply
    }

    fn start_save(
        &self,
        state: &mut State,
        session: &str,
        operation: Operation,
        original: FileVersion,
    ) -> Result<Reply, Error> {
        if state.save_in_progress() {
            return Err(Error::Busy);
        }
        let (source, library) = {
            let target = state.access.target.as_ref().ok_or(Error::Unavailable)?;
            if target.identity.as_ref() != Some(&original.identity) {
                return Err(Error::Conflict);
            }
            if !matches!(
                target.source,
                VaultSource::Local { .. }
                    | VaultSource::WebDav { .. }
                    | VaultSource::Dropbox { .. }
            ) {
                return Err(Error::Unsupported);
            }
            (target.source.clone(), target.id.clone())
        };
        let phase = if operation.new_key_file_reference().is_some() {
            Phase::ReadingKeyFile
        } else {
            Phase::ReadingOriginal
        };
        let id = state.token();
        let op_id = self.diagnostics.next_op_id();
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::INFO,
                DiagnosticOp::SafeSave,
                DiagnosticStage::PrewriteCheck,
                DiagnosticOutcome::Started,
                op_id,
            )
            .vault(Some(library.clone())),
        );
        let mut save = Pending {
            id,
            op_id,
            session: session.to_owned(),
            operation,
            original,
            source,
            library,
            epoch: state.epoch,
            token: 0,
            phase: Phase::ReadingOriginal,
        };
        let effect = save.queue_read(self, state, phase)?;
        state.pending_save = Some(save);
        Ok(Reply {
            effects: vec![effect],
            events: vec![],
        })
    }
}

fn save_workspace<'a>(state: &'a State, session: &str) -> Result<&'a super::Unlocked, Error> {
    let vault = workspace::unlocked(state, session).map_err(|_| Error::Stale)?;
    if let Some(block) = state.active_save_block() {
        return Err(match block.kind {
            SaveBlockKind::ExternalModification => Error::ExternalModification,
            SaveBlockKind::OutcomeUncertain => Error::OutcomeUncertain,
        });
    }
    if workspace::write_restriction(state, vault).is_some() {
        return Err(Error::Unavailable);
    }
    Ok(vault)
}

impl State {
    pub(super) fn structure_history(&self, vault: &super::Unlocked) -> structure::UndoState {
        let writable = self.active_save_block().is_none()
            && workspace::write_restriction(self, vault).is_none()
            && !self.save_in_progress()
            && !vault.drafts.has_draft();
        let version = vault
            .draft_auth
            .as_ref()
            .filter(|_| writable)
            .map(|auth| auth.source_version());
        vault.structure_history.state(vault.snapshot, version)
    }

    /// True only while Core holds the unresolved save of this exact web TOTP bind.
    pub(crate) fn web_totp_bind_unresolved(&self, bind_id: &str) -> bool {
        self.pending_save.as_ref().is_some_and(|pending| {
            pending.is_unresolved()
                && matches!(
                    &pending.operation,
                    Operation::WebTotpBind(op) if op.bind_id == bind_id
                )
        })
    }

    pub(super) fn save_in_progress(&self) -> bool {
        self.pending_save.is_some()
            || self
                .unlocked
                .as_ref()
                .is_some_and(|v| v.credential_picker.generating())
    }

    pub(super) fn active_save_block(&self) -> Option<&SaveBlock> {
        let current = self.access.target.as_ref().map(|t| t.id.as_str());
        self.save_block
            .as_ref()
            .filter(|block| current == Some(block.library.as_str()))
    }

    pub(super) fn note_save_block(&mut self, library: &str, kind: SaveBlockKind) {
        if self.active_save_block().is_none() {
            self.save_block = Some(SaveBlock {
                library: library.to_owned(),
                kind,
            });
        }
    }

    pub(super) fn claim_save_effect(&mut self, token: Token) -> bool {
        let Some(save) = self.pending_save.as_ref().filter(|s| s.token == token) else {
            return false;
        };
        if !save.can_continue(self) {
            return false;
        }
        let Some(save) = self.pending_save.as_mut() else {
            return false;
        };
        match &mut save.phase {
            Phase::Replacing { claimed, .. } if !*claimed => {
                *claimed = true;
                true
            }
            _ => false,
        }
    }

    pub(super) fn prepare_remote_write_retry(&mut self, token: Token) -> bool {
        let Some(save) = self
            .pending_save
            .as_ref()
            .filter(|save| save.token == token)
        else {
            return false;
        };
        if !save.can_continue(self) {
            return false;
        }
        if let Some(save) = self.pending_save.as_mut()
            && let Phase::Replacing { claimed, .. } = &mut save.phase
            && *claimed
        {
            *claimed = false;
            return true;
        }
        false
    }

    pub(super) fn revoke_save(&mut self, reply: &mut Reply) {
        if let Some(mut save) = self.pending_save.take() {
            let keep = save.source.local_reference().is_some()
                && matches!(
                    save.phase,
                    Phase::Replacing { claimed: true, .. } | Phase::ReadingPublished { .. }
                );
            if let Operation::Credentials(credentials) = &mut save.operation {
                credentials.revoke();
            } else if let Operation::WebTotpBind(operation) = &mut save.operation {
                operation.revoke();
            }
            if keep {
                self.pending_save = Some(save);
            } else {
                if !save.is_unresolved() {
                    self.receipt_diagnostics.remember(
                        save.token,
                        DiagnosticOp::SafeSave,
                        save.op_id,
                        Some(save.library),
                    );
                }
                self.close_save_finished(save.id, false);
                let _ = reply;
            }
        }
    }

    fn non_draft_source(&self, session: &str) -> Result<FileVersion, Error> {
        let vault = save_workspace(self, session)?;
        if vault.drafts.has_draft() {
            return Err(Error::Busy);
        }
        let auth = vault.draft_auth.as_ref().ok_or(Error::Unavailable)?;
        Ok(auth.authenticated_source())
    }
}

impl Core {
    fn retry_save(
        &self,
        state: &mut State,
        session: &str,
        matches: impl FnOnce(&Operation) -> bool,
    ) -> Result<Option<Reply>, Error> {
        let Some(mut save) = state.pending_save.take() else {
            return Ok(None);
        };
        let result = if save.session != session || !matches(&save.operation) {
            Err(Error::Busy)
        } else if let Phase::Unresolved {
            expected_digest,
            expected_identity,
            factors,
            uncertain,
        } = save.phase.clone_unresolved()
        {
            let stage = if uncertain {
                DiagnosticStage::PostUncertainCheck
            } else {
                DiagnosticStage::Readback
            };
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::SafeSave,
                    stage,
                    DiagnosticOutcome::Started,
                    save.op_id,
                )
                .vault(Some(save.library.clone())),
            );
            let effect = save.queue_read(
                self,
                state,
                Phase::ReadingPublished {
                    expected_digest,
                    expected_identity,
                    factors,
                    uncertain,
                },
            );
            effect.map(|effect| {
                Some(Reply {
                    effects: vec![effect],
                    events: vec![],
                })
            })
        } else {
            Ok(Some(Reply::default()))
        };
        state.pending_save = Some(save);
        result
    }
}

impl Phase {
    fn clone_unresolved(&self) -> Self {
        match self {
            Self::Unresolved {
                expected_digest,
                expected_identity,
                factors,
                uncertain,
            } => Self::Unresolved {
                expected_digest: *expected_digest,
                expected_identity: expected_identity.clone(),
                factors: factors.clone(),
                uncertain: *uncertain,
            },
            _ => Self::ReadingOriginal,
        }
    }
}
