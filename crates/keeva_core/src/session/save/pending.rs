use keepass::Database;
use zeroize::Zeroizing;

use super::super::{
    Core, Effect, Event as SessionEvent, Reply, State, Token, draft, kdbx, workspace,
};
use super::{Error, Event, FileIdentity, FileVersion, Operation, readback};
use crate::kdbx::writer::WriteError;
use crate::remote::VaultSource;

pub(in crate::session) struct SaveBlock {
    pub(in crate::session) library: String,
    pub(in crate::session) kind: super::SaveBlockKind,
}

pub(super) enum Phase {
    ReadingKeyFile,
    ReadingOriginal,
    Replacing {
        expected_digest: [u8; 32],
        factors: SaveFactors,
        claimed: bool,
        verified: Option<Box<Database>>,
    },
    ReadingPublished {
        expected_digest: [u8; 32],
        expected_identity: Option<FileIdentity>,
        factors: SaveFactors,
        uncertain: bool,
        verified: Option<Box<Database>>,
    },
    Unresolved {
        expected_digest: [u8; 32],
        expected_identity: Option<FileIdentity>,
        factors: SaveFactors,
        uncertain: bool,
    },
}

pub(in crate::session) struct Pending {
    pub(super) id: Token,
    pub(super) op_id: u64,
    pub(super) session: String,
    pub(super) operation: Operation,
    pub(super) original: FileVersion,
    pub(super) source: VaultSource,
    pub(super) library: String,
    pub(super) epoch: u64,
    pub(super) token: Token,
    pub(super) phase: Phase,
}

pub(super) struct VerifiedModel {
    pub(super) database: Database,
    pub(super) draft_auth: Option<draft::Authenticated>,
    pub(super) digest: Zeroizing<[u8; 32]>,
    pub(super) key_file: Option<Zeroizing<String>>,
}

#[derive(Clone)]
pub(super) struct SaveFactors {
    pub(super) digest: Zeroizing<[u8; 32]>,
    pub(super) key_file: Option<Zeroizing<String>>,
    /// KDF output of the source or candidate. A stale value is only a cache miss.
    pub(super) kdf_key: Option<crate::kdbx::Kdbx4TransformedKey>,
}

pub(super) fn source_factors(
    vault: &super::super::Unlocked,
    version: &FileVersion,
) -> Result<SaveFactors, Error> {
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
        kdf_key: auth.kdf_key().cloned(),
    })
}

impl Pending {
    pub(in crate::session) fn id(&self) -> Token {
        self.id
    }

    pub(in crate::session) fn can_wait_for_result(&self) -> bool {
        !self.is_unresolved()
    }

    pub(in crate::session) fn is_unresolved(&self) -> bool {
        matches!(self.phase, Phase::Unresolved { .. })
    }

    pub(in crate::session) fn uses_reference(&self, reference: &str) -> bool {
        self.source.local_reference() == Some(reference)
            || self.operation.new_key_file_reference() == Some(reference)
    }

    pub(in crate::session) fn blocks_changes_to(&self, state: &State, session: &str) -> bool {
        self.session == session
            || (self.is_unresolved()
                && state
                    .access
                    .target
                    .as_ref()
                    .is_some_and(|t| t.id == self.library))
    }

    pub(super) fn read_kind(&self) -> Option<readback::ReadKind> {
        match &self.phase {
            Phase::ReadingKeyFile => Some(readback::ReadKind::KeyFile),
            Phase::ReadingOriginal => Some(readback::ReadKind::Original),
            Phase::ReadingPublished { .. } => Some(readback::ReadKind::Published),
            _ => None,
        }
    }

    pub(super) fn is_uncertain_readback(&self) -> bool {
        matches!(
            self.phase,
            Phase::ReadingPublished {
                uncertain: true,
                ..
            }
        )
    }

    pub(super) fn published_expectation(&self) -> (Option<[u8; 32]>, Option<FileIdentity>, bool) {
        match &self.phase {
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
        }
    }

    pub(super) fn collect_release_refs(&self, release: &mut Vec<String>) {
        release.extend(
            self.operation
                .new_key_file_reference()
                .map(ToOwned::to_owned),
        );
        release.extend(self.source.local_reference().map(str::to_owned));
    }

    pub(super) fn queue_published_read(
        mut self,
        core: &Core,
        state: &mut State,
        phase: Phase,
        reply: &mut Reply,
    ) {
        match self.queue_read(core, state, phase) {
            Ok(next_reply) => {
                reply.append(next_reply);
                state.save.pending = Some(self);
            }
            Err(error) => self.finish(state, reply, Some(error)),
        }
    }

    pub(super) fn verify_factors(&self) -> Option<SaveFactors> {
        match &self.phase {
            Phase::ReadingPublished { factors, .. } | Phase::Unresolved { factors, .. } => {
                Some(factors.clone())
            }
            _ => None,
        }
    }

    pub(super) fn take_verified_database(
        &mut self,
        observed_digest: &[u8; 32],
    ) -> Option<Box<Database>> {
        match &mut self.phase {
            Phase::ReadingPublished {
                expected_digest,
                verified,
                ..
            } if expected_digest == observed_digest => verified.take(),
            _ => None,
        }
    }

    pub(super) fn can_continue(&self, state: &State) -> bool {
        self.epoch == state.epoch
            && workspace::unlocked(state, &self.session).is_ok_and(|vault| {
                workspace::write_restriction(state, vault).is_none()
                    && self.operation.is_current(vault)
            })
    }

    pub(super) fn unresolved_operation(&self, state: &State, session: &str) -> Option<&Operation> {
        (self.session == session && self.is_unresolved() && self.can_continue(state))
            .then_some(&self.operation)
    }

    pub(super) fn queue_read(
        &mut self,
        core: &Core,
        state: &mut State,
        phase: Phase,
    ) -> Result<Reply, Error> {
        if self.token != 0 {
            state.tokens.remove(self.token);
        }
        let token = state.tokens.issue(super::super::TokenOwner::Save);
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
            Ok(Reply {
                http_tasks: Vec::new(),
                effects: vec![Effect::ReadFile {
                    token,
                    reference,
                    max_bytes,
                }],
                ..Reply::default()
            })
        } else {
            let reply = core
                .queue_remote_save_read(state, token, self.source.clone())
                .map_err(|error| Error::Read(super::super::remote::file_error(error)));
            if reply.is_err() {
                state.tokens.remove(token);
                self.token = 0;
            }
            reply
        }
    }

    fn note_web_totp_failure(&self, state: &mut State, reason: crate::WebTotpBindError) {
        if self.epoch == state.epoch
            && let Operation::WebTotpBind(operation) = &self.operation
        {
            state.save.verified_web_totp = None;
            state.save.failed_web_totp = Some((operation.bind_id.clone(), reason));
        }
    }

    fn note_passkey_failure(&self, state: &mut State, reason: crate::PasskeySessionError) {
        if self.epoch == state.epoch
            && let Operation::PasskeyCreate(operation) = &self.operation
        {
            state.save.verified_passkey_create = None;
            state.save.failed_passkey_create = Some((operation.session_id.clone(), reason));
        }
    }

    pub(super) fn finish(self, state: &mut State, reply: &mut Reply, error: Option<Error>) {
        if self.token != 0 {
            state.tokens.remove(self.token);
        }
        if let Some(request_id) = state.close_save_finished(self.id, false) {
            reply
                .events
                .push(SessionEvent::CloseSaveSettled { request_id });
        }
        let error = match error {
            Some(Error::ExternalModification) if self.epoch != state.epoch => None,
            Some(Error::ExternalModification) => {
                state.note_save_block(&self.library, super::SaveBlockKind::ExternalModification);
                Some(Error::ExternalModification)
            }
            Some(Error::Conflict) if self.epoch != state.epoch => None,
            Some(Error::Conflict) => {
                state.note_save_block(&self.library, super::SaveBlockKind::Conflict);
                Some(Error::Conflict)
            }
            Some(Error::OutcomeUncertain) if self.epoch != state.epoch => None,
            Some(Error::OutcomeUncertain) => {
                state.note_save_block(&self.library, super::SaveBlockKind::OutcomeUncertain);
                Some(Error::OutcomeUncertain)
            }
            other => other,
        };
        if let Some(error) = error {
            let reason = if matches!(error, Error::OutcomeUncertain | Error::ReadbackUnavailable) {
                crate::WebTotpBindError::ReadbackUncertain
            } else {
                crate::WebTotpBindError::SaveFailed
            };
            self.note_web_totp_failure(state, reason);
            self.note_passkey_failure(state, super::Core::passkey_error_from_save(&error));
            reply.events.push(SessionEvent::Save(Event::Failed(error)));
        }
        if self.epoch == state.epoch && matches!(self.operation, Operation::Import(_)) {
            reply.events.push(SessionEvent::ImportChanged);
        }
    }

    pub(super) fn finish_verified(self, state: &mut State, reply: &mut Reply) {
        if self.token != 0 {
            state.tokens.remove(self.token);
        }
        if let Operation::WebTotpBind(operation) = &self.operation
            && !state
                .save
                .verified_web_totp
                .as_ref()
                .is_some_and(|verified| {
                    verified.bind_id == operation.bind_id && verified.epoch == self.epoch
                })
        {
            self.note_web_totp_failure(state, crate::WebTotpBindError::SaveFailed);
        }
        if let Operation::PasskeyCreate(operation) = &self.operation
            && !state
                .save
                .verified_passkey_create
                .as_ref()
                .is_some_and(|verified| {
                    verified.session_id == operation.session_id && verified.epoch == self.epoch
                })
        {
            self.note_passkey_failure(state, crate::PasskeySessionError::SaveFailed);
        }
        if let Some(request_id) = state.close_save_finished(self.id, true) {
            reply
                .events
                .push(SessionEvent::CloseSaveSettled { request_id });
        }
    }

    pub(super) fn mark_unresolved(mut self, state: &mut State, reply: &mut Reply) {
        if self.token != 0 {
            state.tokens.remove(self.token);
            self.token = 0;
        }
        if let Phase::ReadingPublished {
            expected_digest,
            expected_identity,
            factors,
            uncertain,
            verified: _,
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
            self.note_web_totp_failure(state, crate::WebTotpBindError::ReadbackUncertain);
            self.note_passkey_failure(state, crate::PasskeySessionError::ReadbackUncertain);
            reply.events.push(SessionEvent::Save(Event::Failed(
                Error::ReadbackUnavailable,
            )));
            if matches!(self.operation, Operation::Import(_)) {
                reply.events.push(SessionEvent::ImportChanged);
            }
        }
        if let Some(request_id) = state.close_save_finished(self.id, false) {
            reply
                .events
                .push(SessionEvent::CloseSaveSettled { request_id });
        }
        state.save.pending = Some(self);
    }
}

impl Phase {
    pub(super) fn clone_unresolved(&self) -> Self {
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
