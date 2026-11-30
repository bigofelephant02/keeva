//! Use the actual target descriptor before exposing a saved workspace snapshot.
use std::io::Read;

use super::*;
use crate::kdbx::writer::CertifiedSource;
use crate::kdbx::{self, MAX_DATABASE_BYTES, MAX_KEYFILE_BYTES};

impl Core {
    pub(super) fn read_save_file(&self, task: ReadTask) -> Result<ReadValue, Error> {
        let mut encrypted = Zeroizing::new(Vec::new());
        let selecting_key = task.purpose == ReadPurpose::SelectedKeyFile;
        let limit = if selecting_key {
            MAX_KEYFILE_BYTES
        } else {
            MAX_DATABASE_BYTES
        };
        task.file
            .take(limit as u64 + 1)
            .read_to_end(&mut encrypted)
            .map_err(|_| {
                if selecting_key {
                    Error::CredentialKeyFile
                } else {
                    Error::Read(FileError::Io)
                }
            })?;
        if selecting_key {
            if task.identity == task.original.identity {
                return Err(Error::CredentialSameFile);
            }
            match &task.operation {
                Operation::Credentials(credentials) => {
                    credentials.verify_selected_file(&encrypted)?
                }
                Operation::Recovery(recovery) => {
                    if task
                        .record
                        .as_ref()
                        .is_some_and(|record| task.identity == record.staged.identity)
                    {
                        return Err(Error::CredentialSameFile);
                    }
                    let expected = recovery
                        .factors
                        .as_ref()
                        .and_then(|factors| factors.key_file.as_ref())
                        .ok_or(Error::CredentialExpired)?;
                    let observed = kdbx::canonical_keyfile(&encrypted)
                        .map_err(|_| Error::CredentialKeyFile)?;
                    if observed != *expected {
                        return Err(Error::CredentialKeyFile);
                    }
                }
                _ => return Err(Error::CredentialExpired),
            }
            return Ok(ReadValue::SelectedKeyFileVerified);
        }
        if encrypted.len() > limit {
            return Err(Error::Limit);
        }
        let observed = FileVersion::observed(task.identity, &encrypted);
        let matches = if task.purpose == ReadPurpose::Published
            && let Some(record) = &task.record
        {
            record.reconcile(Some(&observed), None) == commit_recovery::Decision::Finish
        } else {
            observed == task.expected
        };
        if !matches {
            if task.publication_uncertain && observed == task.original {
                return Err(Error::Publish(FileError::Io));
            }
            return Err(Error::ExternalModification);
        }
        if task.purpose == ReadPurpose::Original {
            return Ok(ReadValue::Candidate(self.prepare_operation(
                &task.operation,
                &task.session,
                &observed,
                &encrypted,
            )?));
        }
        if let Operation::Recovery(recovery) = &task.operation {
            let factors = recovery
                .factors
                .as_ref()
                .ok_or(Error::ReadbackUnavailable)?;
            if task.purpose == ReadPurpose::RecoveryStage {
                let key_file = factors.key_file.as_deref().map(String::as_str);
                CertifiedSource::open(&encrypted, &factors.digest, key_file).map_err(|error| {
                    if error == WriteError::Read(crate::ReadError::WrongPassword) {
                        Error::Candidate
                    } else {
                        Error::Stage
                    }
                })?;
                return Ok(ReadValue::RecoveryStageVerified);
            }
            return Ok(ReadValue::Verified {
                model: Some(Box::new(
                    self.authenticated_save_model(&encrypted, &observed, factors)?,
                )),
                version: observed,
            });
        }

        let factors = self.with(|state| -> Result<Option<SaveFactors>, Error> {
            let Ok(live) = workspace::unlocked(state, &task.session) else {
                return Ok(None);
            };
            let mut factors =
                source_factors(live, &task.original).map_err(|_| Error::ReadbackUnavailable)?;
            if let Operation::Credentials(credentials) = &task.operation {
                factors = credentials.verify_factors(factors)?;
            }
            Ok(Some(factors))
        })?;
        let model = factors
            .as_ref()
            .map(|factors| self.authenticated_save_model(&encrypted, &observed, factors))
            .transpose()?
            .map(Box::new);
        Ok(ReadValue::Verified {
            model,
            version: observed,
        })
    }

    fn authenticated_save_model(
        &self,
        encrypted: &[u8],
        observed: &FileVersion,
        factors: &SaveFactors,
    ) -> Result<VerifiedModel, Error> {
        let key_file = factors.key_file.as_deref().map(String::as_str);
        let digest = &factors.digest;
        let database = kdbx::read_with_canonical_factors(encrypted, digest, key_file)
            .map_err(|_| Error::ReadbackUnavailable)?;
        let draft_auth = if self.supports_safe_save {
            draft::Authenticated::new(observed.identity.clone(), encrypted, digest, key_file)
        } else {
            None
        };
        Ok(VerifiedModel {
            database,
            draft_auth,
            digest: digest.clone(),
        })
    }

    pub(super) fn complete_save_read(
        &self,
        state: &mut State,
        token: Token,
        outcome: Result<ReadValue, Error>,
        reply: &mut Reply,
    ) -> bool {
        let Some(save) = state.pending_save.as_ref() else {
            return true;
        };
        if save.token != token {
            return true;
        }
        let Phase::Reading(purpose) = save.phase else {
            return true;
        };
        let Some(mut save) = state.pending_save.take() else {
            return true;
        };
        save.end_access(reply);
        if !save.can_continue(state) {
            save.finish(state, reply, None);
            return true;
        }
        if matches!(&save.operation, Operation::Recovery(_)) {
            return self.finish_recovery_read(state, save, purpose, outcome, reply);
        }
        match outcome {
            Ok(ReadValue::RecoveryStageVerified) => {
                unreachable!("stage verification is for recovery")
            }
            Ok(ReadValue::SelectedKeyFileVerified) => {
                reply.effects.push(save.read(state, ReadPurpose::Original));
                state.pending_save = Some(save);
            }
            Ok(ReadValue::Candidate(candidate))
                if candidate.source_sha256() == &save.original.digest =>
            {
                reply.effects.push(save.plan_stage(state, candidate));
                state.pending_save = Some(save);
            }
            Ok(ReadValue::Candidate(_)) => save.finish(state, reply, Some(Error::Conflict)),
            Ok(ReadValue::Verified { model, version }) => {
                let current = save.epoch == state.epoch;
                let (keep_reference, recent_saved) =
                    self.record_published_identity(state, &save, &version, reply);
                if current {
                    let snapshot = model.as_ref().map(|_| state.token());
                    if let Ok(live) = workspace::unlocked_mut(state, &save.session) {
                        save.operation.complete(live, &save.original);
                        if let Some((model, snapshot)) = model.zip(snapshot)
                            && let Some(event) =
                                save.operation.event(&model.database, &save.session)
                        {
                            save.operation.update_history(
                                &mut live.structure_history,
                                &live.database,
                                &model.database,
                                &save.original,
                                &version,
                            );
                            live.database = model.database;
                            live.draft_auth = model.draft_auth;
                            live.digest = model.digest;
                            live.snapshot = snapshot;
                            live.structure_command = None;
                            live.settings_preview = None;
                            reply.events.push(event);
                            if !recent_saved {
                                reply.events.push(Event::RecentSaveFailed);
                            }
                        }
                    }
                }
                if keep_reference
                    && save
                        .readback_reference
                        .as_ref()
                        .is_some_and(|reference| reference != &save.reference)
                {
                    save.readback_reference = None;
                }
                save.finish_verified(state, reply);
                return !recent_saved;
            }
            Err(Error::Read(_) | Error::Limit | Error::ReadbackUnavailable)
                if purpose == ReadPurpose::Published =>
            {
                save.mark_unresolved(state, reply);
            }
            Err(error) => {
                let current = save.epoch == state.epoch;
                save.finish(state, reply, current.then_some(error));
            }
        }
        true
    }

    fn record_published_identity(
        &self,
        state: &mut State,
        save: &Pending,
        version: &FileVersion,
        reply: &mut Reply,
    ) -> (bool, bool) {
        let Some(reference) = save.readback_reference.as_ref() else {
            return (false, false);
        };
        let matches_original = |target: &crate::recent::RecentVault| {
            target.id == save.library
                && target.reference == save.reference
                && target.identity.as_ref() == Some(&save.original.identity)
        };
        let selected = state.access.target.as_mut().filter(|target| {
            (state.unlocked.is_none() || state.epoch == save.epoch) && matches_original(target)
        });
        let selected_owns_reference = selected.is_some();
        let mut retired_refs = Vec::new();
        let selected_key = selected.map(|target| {
            target.identity = Some(version.identity.clone());
            target.reference = reference.clone();
            retired_refs.extend(save.operation.update_recent(target));
            target.key_file.clone()
        });
        if matches!(save.operation, Operation::Credentials(_)) {
            state.access.suspended.insert(save.library.clone());
            if let Some(key_file) = selected_key {
                state.revoke_quick();
                retired_refs.extend(state.access.accept_saved_key_file(key_file));
            }
        }
        let recent_persisted = self.recent().is_some_and(|recent| {
            let Some(mut target) = recent.all_entries().into_iter().find(matches_original) else {
                return false;
            };
            target.identity = Some(version.identity.clone());
            target.reference = reference.clone();
            let old_key = save.operation.update_recent(&mut target);
            match recent.store_entry(target, false) {
                Ok(_) => {
                    retired_refs.extend(old_key);
                    true
                }
                Err(_) => false,
            }
        });
        let mut retired = super::super::Reply::default();
        if save.epoch == state.epoch {
            retired_refs.extend(state.discard_credential_key_after_save());
        }
        self.release_access_refs(state, retired_refs, &mut retired);
        reply
            .effects
            .extend(retired.effects.into_iter().filter_map(|effect| {
                if let super::super::Effect::ReleaseReference { reference } = effect {
                    Some(Effect::ReleaseReference { reference })
                } else {
                    None
                }
            }));
        (
            selected_owns_reference || recent_persisted,
            recent_persisted,
        )
    }
}
