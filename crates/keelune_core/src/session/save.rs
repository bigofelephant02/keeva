//! Submit one accepted draft through an explicitly capable file adapter.
use std::fs::File;

use keepass::Database;
use uuid::Uuid;
use zeroize::Zeroizing;

use super::{Core, FileError, FileIdentity, FileResult, State, Token, draft, workspace};
use crate::kdbx::writer::{PreparedCandidate, WriteError};

mod readback;
mod types;
pub use types::*;

#[derive(Clone, Copy, PartialEq, Eq)]
enum ReadPurpose {
    Original,
    Published,
}

enum Phase {
    Leasing(ReadPurpose),
    Opening(ReadPurpose),
    Reading(ReadPurpose),
    Staging(PreparedCandidate),
    Publishing,
    Unresolved,
}

struct Staged {
    file: PreparedFile,
    version: FileVersion,
}

pub(super) struct Pending {
    session: String,
    revision: draft::Revision,
    original: FileVersion,
    reference: String,
    readback_reference: Option<String>,
    library: String,
    entry: Uuid,
    epoch: u64,
    token: Token,
    phase: Phase,
    claimed: bool,
    lease: Option<String>,
    staged: Option<Staged>,
    publication_uncertain: Option<bool>,
}

struct ReadTask {
    file: File,
    purpose: ReadPurpose,
    identity: FileIdentity,
    original: FileVersion,
    expected: FileVersion,
    session: String,
    revision: draft::Revision,
    publication_uncertain: bool,
}

enum ReadValue {
    Candidate(PreparedCandidate),
    Verified {
        model: Option<Box<VerifiedModel>>,
        version: FileVersion,
    },
}

struct VerifiedModel {
    database: Database,
    draft_auth: Option<draft::Authenticated>,
}

impl Pending {
    pub(super) fn revision(&self) -> &draft::Revision {
        &self.revision
    }

    pub(super) fn can_wait_for_result(&self) -> bool {
        !matches!(self.phase, Phase::Unresolved)
    }

    pub(super) fn uses_reference(&self, reference: &str) -> bool {
        self.reference == reference || self.readback_reference.as_deref() == Some(reference)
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

    fn finish(mut self, reply: &mut Reply, error: Option<Error>) {
        self.end_access(reply);
        if let Some(staged) = self.staged {
            reply.effects.push(Effect::Discard {
                prepared: staged.file,
            });
        }
        if let Some(reference) = self
            .readback_reference
            .filter(|reference| reference != &self.reference)
        {
            reply.effects.push(Effect::ReleaseReference { reference });
        }
        if let Some(error) = error {
            reply.events.push(Event::Failed(error));
        }
    }

    fn queue(&mut self, state: &mut State, phase: Phase) -> Token {
        self.token = state.token();
        self.phase = phase;
        self.claimed = false;
        self.token
    }

    fn read(&mut self, state: &mut State, purpose: ReadPurpose) -> Effect {
        let token = self.queue(state, Phase::Leasing(purpose));
        Effect::BeginAccess {
            token,
            reference: self
                .readback_reference
                .as_ref()
                .unwrap_or(&self.reference)
                .clone(),
        }
    }

    fn can_continue(&self, state: &State) -> bool {
        self.publication_uncertain.is_some()
            || (self.epoch == state.epoch
                && workspace::unlocked(state, &self.session)
                    .is_ok_and(|vault| state.drafts.is_current(vault, &self.revision)))
    }

    fn mark_unresolved(mut self, state: &mut State, reply: &mut Reply) {
        self.end_access(reply);
        if self.epoch == state.epoch {
            reply.events.push(Event::Failed(Error::ReadbackUnavailable));
        }
        self.phase = Phase::Unresolved;
        self.claimed = false;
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
    pub fn request_draft_save(
        &self,
        session: &str,
        revision: &draft::Revision,
    ) -> Result<Reply, Error> {
        self.with(|state| {
            if workspace::write_restriction(
                state,
                workspace::unlocked(state, session).map_err(|_| Error::Stale)?,
            )
            .is_some()
            {
                return Err(Error::Unavailable);
            }
            if let Some(mut save) = state.pending_save.take() {
                if save.session != session || &save.revision != revision {
                    state.pending_save = Some(save);
                    return Err(Error::Busy);
                }
                let mut reply = Reply::default();
                if matches!(save.phase, Phase::Unresolved) {
                    if save.readback_reference.is_none() {
                        state.pending_save = Some(save);
                        return Err(Error::ReadbackUnavailable);
                    }
                    reply.effects.push(save.read(state, ReadPurpose::Published));
                }
                state.pending_save = Some(save);
                return Ok(reply);
            }
            let vault = workspace::unlocked(state, session).map_err(|_| Error::Stale)?;
            let (identity, digest, entry) = state.drafts.save_source(vault, revision)?;
            let target = state.access.target.as_ref().ok_or(Error::Unavailable)?;
            if target.identity.as_ref() != Some(&identity) {
                return Err(Error::Conflict);
            }
            let reference = target.reference.clone();
            let library = target.id.clone();
            let token = state.token();
            state.pending_save = Some(Pending {
                session: session.to_owned(),
                revision: revision.clone(),
                original: FileVersion { identity, digest },
                reference: reference.clone(),
                readback_reference: None,
                library,
                entry,
                epoch: state.epoch,
                token,
                phase: Phase::Leasing(ReadPurpose::Original),
                claimed: false,
                lease: None,
                staged: None,
                publication_uncertain: None,
            });
            Ok(Reply {
                effects: vec![Effect::BeginAccess { token, reference }],
                events: Vec::new(),
            })
        })
    }

    /// The host must immediately dispatch a successful claim to its system port.
    /// Return Skipped when the caller could not claim the effect.
    pub fn claim_save_effect(&self, token: Token) -> Option<Claim> {
        self.with(|state| {
            let save = state.pending_save.as_ref()?;
            if save.token != token || !save.can_continue(state) || save.claimed {
                return None;
            }
            let claim = match &save.phase {
                Phase::Staging(candidate) => {
                    Claim::Stage(Zeroizing::new(candidate.encrypted_bytes().to_vec()))
                }
                Phase::Leasing(_) | Phase::Opening(_) | Phase::Publishing => Claim::Perform,
                Phase::Reading(_) | Phase::Unresolved => return None,
            };
            state.pending_save.as_mut()?.claimed = true;
            Some(claim)
        })
    }

    pub fn report_save(&self, outcome: Outcome) -> Reply {
        let mut reply = Reply::default();
        let token = outcome.token();
        let (task, original_reference) = self.with(|state| {
            let reference = state
                .pending_save
                .as_ref()
                .filter(|save| save.token == token)
                .map(|save| save.reference.clone());
            (state.accept_save_receipt(outcome, &mut reply), reference)
        });
        if let Some(task) = task {
            let outcome = self.read_save_file(task);
            self.with(|state| self.complete_save_read(state, token, outcome, &mut reply));
        }
        if let Some(reference) = original_reference {
            let mut retired = super::Reply::default();
            self.with(|state| self.release_access_refs(state, vec![reference], &mut retired));
            reply.effects.extend(
                retired
                    .effects
                    .into_iter()
                    .filter_map(|effect| match effect {
                        super::Effect::ReleaseReference { reference } => {
                            Some(Effect::ReleaseReference { reference })
                        }
                        _ => None,
                    }),
            );
        }
        reply
    }
}

impl State {
    fn accept_save_receipt(&mut self, outcome: Outcome, reply: &mut Reply) -> Option<ReadTask> {
        let save = self.pending_save.as_ref()?;
        if save.token != outcome.token()
            || matches!(save.phase, Phase::Reading(_) | Phase::Unresolved)
        {
            return None;
        }
        let skipped = matches!(outcome, Outcome::Skipped { .. });
        if save.claimed == skipped {
            return None;
        }
        let mut save = self.pending_save.take()?;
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
                Outcome::Staged {
                    result: Ok(prepared),
                    ..
                } if matches!(save.phase, Phase::Staging(_)) => {
                    reply.effects.push(Effect::Discard { prepared });
                }
                _ => {}
            }
            save.finish(reply, None);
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
                    if purpose == ReadPurpose::Published {
                        save.mark_unresolved(self, reply);
                    } else {
                        save.finish(reply, Some(Error::Conflict));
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
                    revision: save.revision.clone(),
                    publication_uncertain: save.publication_uncertain.unwrap_or(false),
                };
                save.phase = Phase::Reading(purpose);
                self.pending_save = Some(save);
                return Some(task);
            }
            (
                Phase::Leasing(ReadPurpose::Published) | Phase::Opening(ReadPurpose::Published),
                Outcome::Access {
                    result: FileResult::Failed(_),
                    ..
                },
            ) => {
                save.mark_unresolved(self, reply);
                return None;
            }
            (
                Phase::Leasing(_) | Phase::Opening(_),
                Outcome::Access {
                    result: FileResult::Failed(error),
                    ..
                },
            ) => {
                save.finish(reply, Some(Error::Read(error)));
                return None;
            }
            (
                Phase::Staging(candidate),
                Outcome::Staged {
                    result: Ok(prepared),
                    ..
                },
            ) => {
                if prepared.reference.is_empty()
                    || prepared.identity.scope.is_empty()
                    || prepared.identity.value.is_empty()
                    || prepared.identity == save.original.identity
                {
                    reply.effects.push(Effect::Discard { prepared });
                    save.finish(reply, Some(Error::Stage));
                    return None;
                }
                let version =
                    FileVersion::observed(prepared.identity.clone(), candidate.encrypted_bytes());
                let prepared_digest = version.digest;
                save.staged = Some(Staged {
                    file: prepared.clone(),
                    version,
                });
                let token = save.queue(self, Phase::Publishing);
                reply.effects.push(Effect::Publish {
                    token,
                    reference: save.reference.clone(),
                    expected: save.original.clone(),
                    prepared,
                    prepared_digest,
                });
            }
            (Phase::Staging(_), Outcome::Staged { result: Err(_), .. }) => {
                save.finish(reply, Some(Error::Stage));
                return None;
            }
            (Phase::Publishing, Outcome::Published { result, .. }) => {
                let (reference, uncertain) = match result {
                    Publication::Published { reference } => (Some(reference), false),
                    Publication::Unknown { reference } => (reference, true),
                    other => {
                        let error = match other {
                            Publication::ConditionFailed => Error::Conflict,
                            Publication::Unsupported => Error::Unsupported,
                            Publication::NotPublished(error) => Error::Publish(error),
                            _ => unreachable!(),
                        };
                        let current = save.epoch == self.epoch;
                        save.finish(reply, current.then_some(error));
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
