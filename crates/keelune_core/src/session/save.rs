//! Submit one accepted vault mutation through an explicitly capable file adapter.
use std::fs::File;

use keepass::Database;
use zeroize::Zeroizing;

use super::commit_recovery::staging::{Evidence, StagingReservation};
use super::commit_recovery::{self, Record};
use super::{
    Core, FileError, FileIdentity, FileResult, State, Token, draft, structure, workspace,
    workspace_media,
};
use crate::kdbx::writer::{PreparedCandidate, WriteError};

pub(super) mod credential_picker;
mod credential_recovery;
mod credentials;
mod operation;
mod readback;
mod recover;
mod settings;
mod staging;
mod types;
pub use credential_picker::{CredentialKeyFileSelection, CredentialPickerReply};
use credentials::Credentials;
pub use credentials::{CredentialChange, CredentialKeyFileChange, CredentialSaveRequest};
use operation::Operation;
use recover::Recovery;
pub(super) use settings::SettingsPreview;
pub use settings::{LibrarySettings, LibrarySettingsEdit, LibrarySettingsPreview};
pub use types::*;

#[derive(Clone, Copy, PartialEq, Eq)]
enum ReadPurpose {
    SelectedKeyFile,
    Original,
    RecoveryStage,
    Published,
}

enum Phase {
    Leasing(ReadPurpose),
    Opening(ReadPurpose),
    Reading(ReadPurpose),
    Planning {
        candidate: PreparedCandidate,
        operation_id: String,
    },
    Staging(PreparedCandidate),
    Recording,
    InspectingStage,
    Discarding(Option<Error>),
    Publishing,
    Unresolved,
}

struct Staged {
    file: PreparedFile,
    version: FileVersion,
}

pub(super) struct ExternalModification {
    reference: Token,
    pub(super) exit_accepted: bool,
}

pub(super) struct Pending {
    id: Token,
    session: String,
    operation: Operation,
    original: FileVersion,
    reference: String,
    readback_reference: Option<String>,
    library: String,
    epoch: u64,
    token: Token,
    phase: Phase,
    claimed: bool,
    lease: Option<String>,
    _execution: File,
    reservation: Option<StagingReservation>,
    staged: Option<Staged>,
    record: Option<Record>,
    publication_uncertain: Option<bool>,
}

struct ReadTask {
    file: File,
    purpose: ReadPurpose,
    identity: FileIdentity,
    original: FileVersion,
    expected: FileVersion,
    session: String,
    operation: Operation,
    publication_uncertain: bool,
    record: Option<Record>,
}

enum ReadValue {
    SelectedKeyFileVerified,
    RecoveryStageVerified,
    Candidate(PreparedCandidate),
    Verified {
        model: Option<Box<VerifiedModel>>,
        version: FileVersion,
    },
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

    pub(super) fn can_wait_for_result(&self) -> bool {
        !matches!(self.phase, Phase::Unresolved)
    }

    pub(super) fn uses_reference(&self, reference: &str) -> bool {
        self.reference == reference
            || self.readback_reference.as_deref() == Some(reference)
            || self.operation.new_key_file_reference() == Some(reference)
            || self.reservation.as_ref().is_some_and(|reservation| {
                reservation.slot_reference == reference
                    || reservation.location_reference == reference
            })
            || self.staged.as_ref().is_some_and(|staged| {
                staged.file.location_reference == reference || staged.file.reference == reference
            })
    }

    pub(super) fn revoke_secrets(&mut self) {
        match &mut self.operation {
            Operation::Credentials(credentials) => credentials.revoke(),
            Operation::Recovery(recovery) => recovery.revoke(),
            _ => {}
        }
    }

    pub(super) fn blocks_changes_to(&self, state: &State, session: &str) -> bool {
        self.session == session
            || (self.publication_uncertain.is_some()
                && state
                    .access
                    .target
                    .as_ref()
                    .is_some_and(|target| target.id == self.library))
    }

    fn end_access(&mut self, reply: &mut Reply) {
        if let Some(lease) = self.lease.take() {
            reply.effects.push(Effect::EndAccess { lease });
        }
    }

    fn cleanup(mut self, reply: &mut Reply) {
        self.end_access(reply);
        if let Some(reference) = self
            .readback_reference
            .filter(|reference| reference != &self.reference)
        {
            reply.effects.push(Effect::ReleaseReference { reference });
        }
    }

    fn finish(self, state: &mut State, reply: &mut Reply, error: Option<Error>) {
        state.close_save_finished(self.id, false);
        let error = match error {
            Some(Error::ExternalModification) if self.epoch != state.epoch => None,
            Some(Error::ExternalModification) => {
                state.note_external_modification();
                Some(Error::ExternalModification)
            }
            other => other,
        };
        self.cleanup(reply);
        if let Some(error) = error {
            reply.events.push(Event::Failed(error));
        }
    }

    fn finish_verified(self, state: &mut State, reply: &mut Reply) {
        state.close_save_finished(self.id, true);
        self.cleanup(reply);
    }

    fn queue(&mut self, state: &mut State, phase: Phase) -> Token {
        self.token = state.token();
        self.phase = phase;
        self.claimed = false;
        self.token
    }

    fn staged_record(&self) -> Option<Record> {
        let staged = self.staged.as_ref()?;
        Some(Record {
            library: self.library.clone(),
            location_reference: staged.file.location_reference.clone(),
            original: self.original.clone(),
            staged_reference: staged.file.reference.clone(),
            staged: staged.version.clone(),
            changes_credentials: self
                .reservation
                .as_ref()
                .is_some_and(|reservation| reservation.changes_credentials),
            discarding: false,
        })
    }

    fn read(&mut self, state: &mut State, purpose: ReadPurpose) -> Effect {
        let token = self.queue(state, Phase::Leasing(purpose));
        let reference = match purpose {
            ReadPurpose::SelectedKeyFile => self
                .operation
                .new_key_file_reference()
                .expect("replacement file phase requires a selected key"),
            ReadPurpose::Original => &self.reference,
            ReadPurpose::RecoveryStage => {
                &self
                    .staged
                    .as_ref()
                    .expect("recovery requires a staged object")
                    .file
                    .reference
            }
            ReadPurpose::Published => self
                .readback_reference
                .as_deref()
                .unwrap_or(&self.reference),
        };
        Effect::BeginAccess {
            token,
            reference: reference.to_owned(),
        }
    }

    fn can_continue(&self, state: &State) -> bool {
        if let Operation::Recovery(recovery) = &self.operation {
            return recovery.factors.is_some()
                && self.epoch == state.epoch
                && state.unlocked.is_none()
                && !state.access.stopped
                && state
                    .access
                    .target
                    .as_ref()
                    .is_some_and(|target| target.id == self.library && !target.read_only);
        }
        self.publication_uncertain.is_some()
            || (self.epoch == state.epoch
                && workspace::unlocked(state, &self.session).is_ok_and(|vault| {
                    workspace::write_restriction(state, vault).is_none()
                        && self.operation.is_current(vault)
                }))
    }

    fn publish(&mut self, state: &mut State) -> Effect {
        let record = self
            .record
            .as_ref()
            .expect("publication requires a durable record");
        let reference = record.location_reference.clone();
        let expected = record.original.clone();
        let prepared = self
            .staged
            .as_ref()
            .expect("publication requires a prepared file")
            .file
            .clone();
        let prepared_digest = record.staged.digest;
        let token = self.queue(state, Phase::Publishing);
        Effect::Publish {
            token,
            reference,
            expected,
            prepared,
            prepared_digest,
        }
    }

    fn mark_unresolved(mut self, state: &mut State, reply: &mut Reply) {
        self.end_access(reply);
        if self.epoch == state.epoch {
            reply.events.push(Event::Failed(Error::ReadbackUnavailable));
        }
        self.phase = Phase::Unresolved;
        self.claimed = false;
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
    pub fn external_modification_conflict(&self) -> Option<Token> {
        self.with(|state| {
            state
                .external_modification
                .as_ref()
                .map(|fault| fault.reference)
        })
    }

    pub fn acknowledge_external_modification_conflict(&self, reference: Token) -> bool {
        self.with(|state| {
            let Some(conflict) = state
                .external_modification
                .as_mut()
                .filter(|conflict| conflict.reference == reference)
            else {
                return false;
            };
            conflict.exit_accepted = true;
            true
        })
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
        if let Some(reply) = state.retry_save(session, |operation| {
            matches!(operation, Operation::Draft { revision: pending, .. } if pending == revision)
        })? {
            return Ok(reply);
        }
        let vault = save_workspace(state, session)?;
        let auth = vault.draft_auth.as_ref().ok_or(Error::Unavailable)?;
        let (identity, digest, entry) = vault.drafts.save_source(session, auth, revision)?;
        self.start_save(
            state,
            session,
            Operation::Draft {
                revision: revision.clone(),
                entry,
            },
            FileVersion { identity, digest },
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
            if let Some(reply) = state.retry_save(session, |operation| {
                matches!(operation, Operation::Structure(command) if command.reference == reference)
            })? {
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
            if !confirmed {
                return Err(Error::HistoryConfirmationRequired);
            }
            if let Some(reply) = state.retry_save(session, |operation| {
                matches!(operation, Operation::DeleteHistory(deletion) if deletion.entry == entry && deletion.version == version)
            })? {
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
            let writable = workspace::write_restriction(state, vault).is_none()
                && state.pending_save.is_none()
                && !vault.drafts.has_draft();
            let version = vault
                .draft_auth
                .as_ref()
                .filter(|_| writable)
                .map(|auth| auth.source_version());
            Ok(vault.structure_history.state(vault.snapshot, version))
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
            if vault.snapshot != reference {
                return Err(Error::Structure(structure::CommandError::Expired));
            }
            if let Some(reply) = state.retry_save(session, |operation| {
                matches!(operation, Operation::Replay(replay) if replay.reference == reference && replay.direction == direction)
            })? {
                return Ok(reply);
            }
            let original = state.non_draft_source(session)?;
            let vault = save_workspace(state, session)?;
            let replay = vault.structure_history.plan(reference, original.digest, direction)
                .ok_or(Error::NoChanges)?;
            let reply = self.start_save(state, session, Operation::Replay(replay), original)?;
            workspace::unlocked_mut(state, session)
                .map_err(|_| Error::Stale)?
                .structure_command = None;
            Ok(reply)
        })
    }

    /// The host must immediately dispatch a successful claim to its system port.
    /// Return Skipped when the caller could not claim the effect.
    pub fn claim_save_effect(&self, token: Token) -> Option<Claim> {
        self.with(|state| {
            let save = state.pending_save.as_ref()?;
            if save.token != token
                || save.claimed
                || (!matches!(save.phase, Phase::Discarding(_)) && !save.can_continue(state))
            {
                return None;
            }
            let claim = match &save.phase {
                Phase::Staging(candidate) => {
                    Claim::Stage(Zeroizing::new(candidate.encrypted_bytes().to_vec()))
                }
                Phase::Leasing(_)
                | Phase::Opening(_)
                | Phase::Planning { .. }
                | Phase::InspectingStage
                | Phase::Discarding(_)
                | Phase::Publishing => Claim::Perform,
                Phase::Reading(_) | Phase::Recording | Phase::Unresolved => return None,
            };
            state.pending_save.as_mut()?.claimed = true;
            Some(claim)
        })
    }

    pub fn report_save(&self, outcome: Outcome) -> Reply {
        let mut reply = Reply::default();
        let token = outcome.token();
        let (task, former_record, recording, recovering, discarding, mut references) =
            self.with(|state| {
                let mut references = Vec::new();
                let mut former_record = None;
                let mut was_staging = false;
                let mut recovering = false;
                let mut discarding = false;
                if let Some(save) = state
                    .pending_save
                    .as_ref()
                    .filter(|save| save.token == token)
                {
                    former_record = save.record.clone();
                    was_staging = matches!(save.phase, Phase::Staging(_));
                    recovering = matches!(&save.operation, Operation::Recovery(_));
                    discarding = matches!(save.phase, Phase::Discarding(_));
                    references.push(save.reference.clone());
                    if recovering
                        && save.claimed
                        && matches!(save.phase, Phase::Publishing)
                        && let Outcome::Published {
                            result:
                                Publication::Published { reference }
                                | Publication::Unknown {
                                    reference: Some(reference),
                                },
                            ..
                        } = &outcome
                        && !save.uses_reference(reference)
                    {
                        references.push(reference.clone());
                    }
                    references.extend(
                        save.operation
                            .new_key_file_reference()
                            .map(ToOwned::to_owned),
                    );
                }
                let task = state.accept_save_receipt(self.recovery(), outcome, &mut reply);
                let recording = state
                    .pending_save
                    .as_ref()
                    .filter(|pending| {
                        was_staging
                            && pending.token == token
                            && matches!(pending.phase, Phase::Recording)
                    })
                    .and_then(|pending| {
                        Some((pending.reservation.clone()?, pending.staged_record()?))
                    });
                (
                    task,
                    former_record,
                    recording,
                    recovering,
                    discarding,
                    references,
                )
            });
        if let Some((reservation, record)) = recording {
            let stored = self
                .recovery()
                .ok_or(commit_recovery::Error::Invalid)
                .and_then(|store| store.promote_staging(&reservation, &record));
            self.with(|state| {
                state.finish_recording(token, record, stored, self.recovery(), &mut reply)
            });
        }
        let retain_recovery_record = if let Some(task) = task {
            let outcome = self.read_save_file(task);
            self.with(|state| self.complete_save_read(state, token, outcome, &mut reply))
        } else {
            true
        };
        if let Some(record) = former_record
            && !discarding
            && !self.with(|state| {
                state.pending_save.as_ref().is_some_and(|pending| {
                    pending.library == record.library && pending.record.is_some()
                })
            })
        {
            let completed_recovery = reply
                .events
                .iter()
                .any(|event| matches!(event, Event::RecoveryCompleted { .. }));
            if retain_recovery_record || (recovering && !completed_recovery) {
                Self::keep_recovery_resources(&record, &mut reply);
                references.retain(|reference| reference != &record.location_reference);
            } else if !recovering {
                self.retire_recovery_record(&record, &mut reply);
            }
        }
        self.release_save_refs(references, &mut reply);
        reply
    }

    fn recovery(&self) -> Option<&commit_recovery::Store> {
        self.local_data.get().map(|data| &data.recovery)
    }

    fn retire_recovery_record(&self, record: &Record, reply: &mut Reply) {
        if self
            .recovery()
            .is_none_or(|store| store.clear(record).is_err())
        {
            Self::keep_recovery_resources(record, reply);
        } else {
            self.release_save_refs(
                vec![
                    record.staged_reference.clone(),
                    record.location_reference.clone(),
                ],
                reply,
            );
        }
    }

    fn keep_recovery_resources(record: &Record, reply: &mut Reply) {
        reply.effects.retain(|effect| match effect {
            Effect::ReleaseReference { reference } => {
                reference != &record.location_reference && reference != &record.staged_reference
            }
            _ => true,
        });
    }

    fn release_save_refs(&self, references: Vec<String>, reply: &mut Reply) {
        if references.is_empty() {
            return;
        }
        let mut retired = super::Reply::default();
        self.with(|state| self.release_access_refs(state, references, &mut retired));
        for effect in retired.effects {
            if let super::Effect::ReleaseReference { reference } = effect
                && !reply.effects.iter().any(|effect| matches!(effect, Effect::ReleaseReference { reference: queued } if queued == &reference))
            {
                reply.effects.push(Effect::ReleaseReference { reference });
            }
        }
    }

    fn start_save(
        &self,
        state: &mut State,
        session: &str,
        operation: Operation,
        original: FileVersion,
    ) -> Result<Reply, Error> {
        let library = &state.access.target.as_ref().ok_or(Error::Unavailable)?.id;
        let recovery = self.recovery().ok_or(Error::RecoveryStorage)?;
        let execution = recovery
            .acquire_execution(library)
            .map_err(|error| match error {
                commit_recovery::Error::Busy => Error::Busy,
                _ => Error::RecoveryStorage,
            })?;
        if recovery
            .evidence(library)
            .map_err(|_| Error::RecoveryStorage)?
            .is_some()
        {
            return Err(Error::RecoveryPending);
        }
        state.begin_save(session, operation, original, execution)
    }
}

fn save_workspace<'a>(state: &'a State, session: &str) -> Result<&'a super::Unlocked, Error> {
    let vault = workspace::unlocked(state, session).map_err(|_| Error::Stale)?;
    if state.external_modification.is_some() {
        return Err(Error::ExternalModification);
    }
    if workspace::write_restriction(state, vault).is_some() {
        return Err(Error::Unavailable);
    }
    Ok(vault)
}

impl State {
    pub(in crate::session) fn note_external_modification(&mut self) {
        if self.external_modification.is_none() {
            self.external_modification = Some(ExternalModification {
                reference: self.token(),
                exit_accepted: false,
            });
        }
    }

    fn finish_recording(
        &mut self,
        token: Token,
        record: Record,
        result: Result<(), commit_recovery::Error>,
        store: Option<&commit_recovery::Store>,
        reply: &mut Reply,
    ) {
        let Some(mut save) = self
            .pending_save
            .take_if(|pending| pending.token == token && matches!(pending.phase, Phase::Recording))
        else {
            return;
        };
        match result {
            Ok(()) if !save.can_continue(self) => {
                save.reservation = None;
                save.record = Some(record);
                save.discard_stage(self, store, reply, None);
            }
            Ok(()) => {
                save.reservation = None;
                save.record = Some(record);
                reply.effects.push(save.publish(self));
                self.pending_save = Some(save);
            }
            Err(_) => {
                let error = (save.epoch == self.epoch).then_some(Error::RecoveryStorage);
                save.finish(self, reply, error);
            }
        }
    }

    fn non_draft_source(&self, session: &str) -> Result<FileVersion, Error> {
        let vault = save_workspace(self, session)?;
        if vault.drafts.has_draft() {
            return Err(Error::Busy);
        }
        let auth = vault.draft_auth.as_ref().ok_or(Error::Unavailable)?;
        let identity = self
            .access
            .target
            .as_ref()
            .and_then(|target| target.identity.clone())
            .ok_or(Error::Conflict)?;
        Ok(FileVersion {
            identity,
            digest: auth.source_version(),
        })
    }

    fn retry_save(
        &mut self,
        session: &str,
        matches: impl FnOnce(&Operation) -> bool,
    ) -> Result<Option<Reply>, Error> {
        let Some(mut save) = self.pending_save.take() else {
            return Ok(None);
        };
        let result = if save.session != session || !matches(&save.operation) {
            Err(Error::Busy)
        } else if matches!(save.phase, Phase::Unresolved) && save.readback_reference.is_none() {
            Err(Error::ReadbackUnavailable)
        } else {
            let mut reply = Reply::default();
            if matches!(save.phase, Phase::Unresolved) {
                reply.effects.push(save.read(self, ReadPurpose::Published));
            }
            Ok(Some(reply))
        };
        self.pending_save = Some(save);
        result
    }

    fn begin_save(
        &mut self,
        session: &str,
        operation: Operation,
        original: FileVersion,
        execution: File,
    ) -> Result<Reply, Error> {
        let target = self.access.target.as_ref().ok_or(Error::Unavailable)?;
        if target.identity.as_ref() != Some(&original.identity) {
            return Err(Error::Conflict);
        }
        let reference = target.reference.clone();
        let library = target.id.clone();
        let token = self.token();
        let selected_key_file = operation.new_key_file_reference().map(ToOwned::to_owned);
        let purpose = if selected_key_file.is_some() {
            ReadPurpose::SelectedKeyFile
        } else {
            ReadPurpose::Original
        };
        self.pending_save = Some(Pending {
            id: token,
            session: session.to_owned(),
            operation,
            original,
            reference: reference.clone(),
            readback_reference: None,
            library,
            epoch: self.epoch,
            token,
            phase: Phase::Leasing(purpose),
            claimed: false,
            lease: None,
            _execution: execution,
            reservation: None,
            staged: None,
            record: None,
            publication_uncertain: None,
        });
        Ok(Reply {
            effects: vec![Effect::BeginAccess {
                token,
                reference: selected_key_file.unwrap_or(reference),
            }],
            events: Vec::new(),
        })
    }

    fn accept_save_receipt(
        &mut self,
        store: Option<&commit_recovery::Store>,
        outcome: Outcome,
        reply: &mut Reply,
    ) -> Option<ReadTask> {
        let save = self.pending_save.as_ref()?;
        if save.token != outcome.token()
            || matches!(
                save.phase,
                Phase::Reading(_) | Phase::Recording | Phase::Unresolved
            )
        {
            return None;
        }
        let skipped = matches!(outcome, Outcome::Skipped { .. });
        if save.claimed == skipped {
            return None;
        }
        let mut save = self.pending_save.take()?;
        if matches!(save.phase, Phase::Discarding(_)) {
            let Phase::Discarding(error) = std::mem::replace(&mut save.phase, Phase::Unresolved)
            else {
                unreachable!()
            };
            let confirmed = matches!(outcome, Outcome::StageDiscarded { result: Ok(()), .. });
            save.finish_stage_discard(self, store, reply, error, confirmed);
            return None;
        }
        if skipped && matches!(&save.operation, Operation::Recovery(_)) {
            if matches!(save.phase, Phase::Publishing) {
                save.discard_stage(self, store, reply, None);
            } else {
                save.hold_recovery(self, reply, RecoveryHold::ReadbackUnavailable);
            }
            return None;
        }
        if skipped && save.publication_uncertain.is_some() {
            save.mark_unresolved(self, reply);
            return None;
        }
        let publisher_returned =
            matches!(save.phase, Phase::Publishing) && matches!(outcome, Outcome::Published { .. });
        if skipped || (!save.can_continue(self) && !publisher_returned) {
            match outcome {
                Outcome::Access {
                    result: FileResult::Lease(lease),
                    ..
                } if matches!(save.phase, Phase::Leasing(_)) => {
                    reply.effects.push(Effect::EndAccess { lease });
                }
                Outcome::StagePlanned {
                    result: Ok(slot), ..
                } if matches!(save.phase, Phase::Planning { .. }) => {
                    for reference in [slot.reference, slot.location_reference] {
                        if !reference.is_empty() && reference != save.reference {
                            reply.effects.push(Effect::ReleaseReference { reference });
                        }
                    }
                }
                _ => {}
            }
            if matches!(save.phase, Phase::Staging(_) | Phase::Publishing) {
                save.discard_stage(self, store, reply, None);
            } else {
                save.finish(self, reply, None);
            }
            return None;
        }
        match (&save.phase, outcome) {
            (
                Phase::Leasing(purpose),
                Outcome::Access {
                    result: FileResult::Lease(lease),
                    ..
                },
            ) => {
                save.lease = Some(lease.clone());
                let token = save.queue(self, Phase::Opening(*purpose));
                reply.effects.push(Effect::OpenFile { token, lease });
            }
            (
                Phase::Opening(purpose),
                Outcome::Access {
                    result: FileResult::Opened { file, identity },
                    ..
                },
            ) => {
                let purpose = *purpose;
                let Some(identity) = identity else {
                    if purpose == ReadPurpose::RecoveryStage {
                        save.hold_recovery(self, reply, RecoveryHold::StageUnavailable);
                    } else if purpose == ReadPurpose::Published
                        && matches!(&save.operation, Operation::Recovery(_))
                    {
                        save.hold_recovery(self, reply, RecoveryHold::ReadbackUnavailable);
                    } else if purpose == ReadPurpose::Published {
                        save.mark_unresolved(self, reply);
                    } else if purpose == ReadPurpose::SelectedKeyFile
                        && matches!(&save.operation, Operation::Recovery(_))
                    {
                        save.await_recovery_credentials(self, reply);
                    } else {
                        let error = if purpose == ReadPurpose::SelectedKeyFile {
                            Error::CredentialKeyFile
                        } else {
                            Error::Conflict
                        };
                        save.finish(self, reply, Some(error));
                    }
                    return None;
                };
                let expected = save
                    .staged
                    .as_ref()
                    .map_or(&save.original, |staged| &staged.version)
                    .clone();
                let task = ReadTask {
                    file,
                    purpose,
                    identity,
                    original: save.original.clone(),
                    expected,
                    session: save.session.clone(),
                    operation: save.operation.clone(),
                    publication_uncertain: save.publication_uncertain.unwrap_or(false),
                    record: save.record.clone(),
                };
                save.phase = Phase::Reading(purpose);
                self.pending_save = Some(save);
                return Some(task);
            }
            (
                Phase::Leasing(ReadPurpose::SelectedKeyFile)
                | Phase::Opening(ReadPurpose::SelectedKeyFile),
                Outcome::Access {
                    result: FileResult::Failed(_),
                    ..
                },
            ) => {
                if matches!(&save.operation, Operation::Recovery(_)) {
                    save.await_recovery_credentials(self, reply);
                } else {
                    save.finish(self, reply, Some(Error::CredentialKeyFile));
                }
                return None;
            }
            (
                Phase::Leasing(ReadPurpose::RecoveryStage)
                | Phase::Opening(ReadPurpose::RecoveryStage),
                Outcome::Access {
                    result: FileResult::Failed(_),
                    ..
                },
            ) => {
                save.hold_recovery(self, reply, RecoveryHold::StageUnavailable);
                return None;
            }
            (
                Phase::Leasing(ReadPurpose::Published) | Phase::Opening(ReadPurpose::Published),
                Outcome::Access {
                    result: FileResult::Failed(_),
                    ..
                },
            ) => {
                if matches!(&save.operation, Operation::Recovery(_)) {
                    save.hold_recovery(self, reply, RecoveryHold::ReadbackUnavailable);
                } else {
                    save.mark_unresolved(self, reply);
                }
                return None;
            }
            (
                Phase::Leasing(_) | Phase::Opening(_),
                Outcome::Access {
                    result: FileResult::Failed(error),
                    ..
                },
            ) => {
                save.finish(self, reply, Some(Error::Read(error)));
                return None;
            }
            (Phase::Planning { .. }, Outcome::StagePlanned { result, .. }) => {
                save.accept_stage_slot(self, store, reply, result);
                return None;
            }
            (
                Phase::Staging(_),
                Outcome::Staged {
                    result: Ok(prepared),
                    ..
                },
            ) => {
                if !save.accept_prepared_file(prepared) {
                    save.discard_stage(self, store, reply, Some(Error::Stage));
                    return None;
                }
                save.phase = Phase::Recording;
            }
            (Phase::Staging(_), Outcome::Staged { result: Err(_), .. }) => {
                save.discard_stage(self, store, reply, Some(Error::Stage));
                return None;
            }
            (Phase::InspectingStage, Outcome::StageRecovered { result, .. }) => {
                match result {
                    Ok(Some(file)) if save.accept_prepared_file(file.clone()) => {
                        reply
                            .effects
                            .push(save.read(self, ReadPurpose::RecoveryStage));
                        self.pending_save = Some(save);
                    }
                    Ok(None) => save.finish_stage_discard(self, store, reply, None, true),
                    _ => save.hold_recovery(self, reply, RecoveryHold::StageUnavailable),
                }
                return None;
            }
            (Phase::Publishing, Outcome::Published { result, .. }) => {
                if matches!(&save.operation, Operation::Recovery(_)) {
                    let rejected = match &result {
                        Publication::ConditionFailed => Some(Error::ExternalModification),
                        Publication::Unsupported => Some(Error::Unsupported),
                        Publication::NotPublished(error) => Some(Error::Publish(*error)),
                        _ => None,
                    };
                    if let Some(error) = rejected {
                        save.discard_stage(self, store, reply, Some(error));
                        return None;
                    }
                    match save.resolve_recovery_publication(self, result) {
                        Ok(effect) => {
                            reply.effects.push(effect);
                            self.pending_save = Some(save);
                        }
                        Err(reason) => save.hold_recovery(self, reply, reason),
                    }
                    return None;
                }
                let (reference, uncertain) = match result {
                    Publication::Published { reference } => (Some(reference), false),
                    Publication::Unknown { reference } => (reference, true),
                    other => {
                        let error = match other {
                            Publication::ConditionFailed => Error::ExternalModification,
                            Publication::Unsupported => Error::Unsupported,
                            Publication::NotPublished(error) => Error::Publish(error),
                            _ => unreachable!(),
                        };
                        let current = save.epoch == self.epoch;
                        save.discard_stage(self, store, reply, current.then_some(error));
                        return None;
                    }
                };
                save.publication_uncertain = Some(uncertain);
                let Some(reference) = reference.filter(|reference| !reference.is_empty()) else {
                    save.mark_unresolved(self, reply);
                    return None;
                };
                save.readback_reference = Some(reference);
                reply.effects.push(save.read(self, ReadPurpose::Published));
            }
            _ => {}
        }
        self.pending_save = Some(save);
        None
    }
}
