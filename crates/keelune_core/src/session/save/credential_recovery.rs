//! Authenticate the staged result of a previously submitted credential change.
use super::super::{Effect as AccessEffect, FileSelection, Reply as AccessReply, password_digest};
use super::*;
use crate::kdbx::MAX_PASSWORD_BYTES;

#[derive(Clone)]
pub(super) struct Challenge {
    reference: Token,
    pub(super) original_key: Option<(FileSelection, Zeroizing<String>)>,
    pub(super) submitted_key: Option<FileSelection>,
    issue: Option<RecoveryHold>,
}

impl Core {
    pub fn credential_recovery_challenge(&self) -> Option<CredentialRecoveryChallenge> {
        self.with(|state| {
            let save = state
                .access
                .credential_recovery
                .as_ref()
                .or(state.pending_save.as_ref())?;
            let challenge = save.current_challenge(state)?;
            Some(CredentialRecoveryChallenge {
                reference: challenge.reference,
                original_key_file_name: challenge
                    .original_key
                    .as_ref()
                    .map(|(file, _)| file.file_name.clone()),
                busy: state.pending_save.is_some() || state.credential_picker.is_picking(),
                issue: challenge.issue,
            })
        })
    }

    pub fn submit_credential_recovery(
        &self,
        challenge: Token,
        password: Zeroizing<String>,
        key_file: RecoveryKeyFile,
    ) -> Result<Reply, Error> {
        if password.is_empty() {
            return Err(Error::CredentialEmptyPassword);
        }
        if password.len() > MAX_PASSWORD_BYTES {
            return Err(Error::CredentialPasswordTooLong);
        }
        let digest = Zeroizing::new(password_digest(&password));
        drop(password);
        self.with(|state| {
            let pending = state.waiting_credential_recovery(challenge)?;
            if state.pending_save.is_some() || state.credential_picker.is_picking() {
                return Err(Error::Busy);
            }
            let authorized = pending
                .current_challenge(state)
                .ok_or(Error::CredentialExpired)?;
            let selected_key = match key_file {
                RecoveryKeyFile::None => None,
                RecoveryKeyFile::Original => Some(
                    authorized
                        .original_key
                        .clone()
                        .ok_or(Error::CredentialKeyFile)?,
                ),
                RecoveryKeyFile::Selected { reference } => {
                    let (file, factor) =
                        credential_picker::recovery_key(state, challenge, reference)?;
                    Some((file.clone(), factor.clone()))
                }
            };
            let record = pending.record.as_ref().ok_or(Error::RecoveryStorage)?;
            let stored = self
                .recovery()
                .ok_or(Error::RecoveryStorage)?
                .get(&record.library)
                .map_err(|_| Error::RecoveryStorage)?;
            if stored.as_ref() != Some(record) {
                return Err(Error::RecoveryStorage);
            }
            let mut save = state
                .access
                .credential_recovery
                .take()
                .ok_or(Error::CredentialExpired)?;
            let Operation::Recovery(recovery) = &mut save.operation else {
                unreachable!("a credential challenge belongs to recovery")
            };
            let challenge = recovery
                .challenge
                .as_mut()
                .expect("a submitted challenge is pending");
            let (selection, factor) = selected_key.unzip();
            challenge.submitted_key = selection;
            challenge.issue = None;
            recovery.factors = Some(SaveFactors {
                digest,
                key_file: factor,
            });
            let purpose = if challenge.submitted_key.is_some() {
                ReadPurpose::SelectedKeyFile
            } else {
                ReadPurpose::RecoveryStage
            };
            let effect = save.read(state, purpose);
            state.clear_credential_recovery_issue();
            state.pending_save = Some(save);
            Ok(Reply {
                effects: vec![effect],
                events: Vec::new(),
            })
        })
    }

    pub fn cancel_credential_recovery(&self, challenge: Token) -> Result<AccessReply, Error> {
        self.with(|state| {
            state.waiting_credential_recovery(challenge)?;
            state.access.credential_recovery = None;
            state.clear_credential_recovery_issue();
            let mut reply = AccessReply::default();
            self.clear_recovery_key_picker(state, &mut reply);
            reply.events.push(super::super::Event::AccessChanged);
            Ok(reply)
        })
    }

    pub(super) fn clear_recovery_key_picker(&self, state: &mut State, reply: &mut AccessReply) {
        if let Some(reference) = state.discard_credential_key_after_save() {
            self.release_access_refs(state, vec![reference], reply);
        }
        if state.credential_picker.is_picking() {
            state.clear_credential_picker_on_lock(reply);
        }
    }
}

impl State {
    pub(super) fn waiting_credential_recovery(&self, reference: Token) -> Result<&Pending, Error> {
        if self
            .pending_save
            .as_ref()
            .and_then(|save| save.current_challenge(self))
            .is_some_and(|challenge| challenge.reference == reference)
        {
            return Err(Error::Busy);
        }
        self.access
            .credential_recovery
            .as_ref()
            .filter(|save| {
                save.current_challenge(self)
                    .is_some_and(|challenge| challenge.reference == reference)
            })
            .ok_or(Error::CredentialExpired)
    }
}

impl Pending {
    fn current_challenge(&self, state: &State) -> Option<&Challenge> {
        let Operation::Recovery(recovery) = &self.operation else {
            return None;
        };
        (self.epoch == state.epoch
            && !state.access.stopped
            && state.unlocked.is_none()
            && state.external_modification.is_none()
            && state.access.target.as_ref().is_some_and(|target| {
                target.id == self.library
                    && !target.read_only
                    && target.identity.as_ref() == Some(&self.original.identity)
            }))
        .then_some(recovery.challenge.as_ref())
        .flatten()
    }

    pub(super) fn await_recovery_credentials(mut self, state: &mut State, reply: &mut Reply) {
        let Operation::Recovery(recovery) = &mut self.operation else {
            unreachable!("only a recovery operation can wait for credentials")
        };
        let factors = recovery.factors.take();
        let issue = RecoveryHold::CandidateAuthentication;
        if let Some(challenge) = &mut recovery.challenge {
            challenge.submitted_key = None;
            challenge.issue = Some(issue);
        } else {
            recovery.challenge = Some(Challenge {
                reference: state.token(),
                original_key: state
                    .access
                    .key
                    .clone()
                    .zip(factors.and_then(|factors| factors.key_file)),
                submitted_key: None,
                issue: None,
            });
        }
        self.end_access(reply);
        state.close_save_finished(self.id, false);
        state.access.credential_recovery = Some(self);
        state.hold_commit_recovery(issue);
        reply.events.push(Event::RecoveryHeld(issue));
    }

    pub(super) fn clear_recovery_key_after_failure(&self, state: &mut State, reply: &mut Reply) {
        if matches!(&self.operation, Operation::Recovery(recovery) if recovery.challenge.is_some())
        {
            let mut access = AccessReply::default();
            state.clear_credential_picker_on_lock(&mut access);
            reply.effects.extend(
                access
                    .effects
                    .into_iter()
                    .filter_map(|effect| match effect {
                        AccessEffect::EndAccess { lease } => Some(Effect::EndAccess { lease }),
                        AccessEffect::ReleaseReference { reference } => {
                            Some(Effect::ReleaseReference { reference })
                        }
                        _ => None,
                    }),
            );
        }
    }
}
