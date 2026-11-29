//! Use the actual target descriptor before exposing a saved workspace snapshot.
use std::io::Read;

use keepass::db::EntryId;

use super::*;
use crate::kdbx::{self, MAX_DATABASE_BYTES};

impl Core {
    pub(super) fn read_save_file(&self, task: ReadTask) -> Result<ReadValue, Error> {
        let mut encrypted = Zeroizing::new(Vec::new());
        task.file
            .take(MAX_DATABASE_BYTES as u64 + 1)
            .read_to_end(&mut encrypted)
            .map_err(|_| Error::Read(FileError::Io))?;
        if encrypted.len() > MAX_DATABASE_BYTES {
            return Err(Error::Limit);
        }
        let observed = FileVersion::observed(task.identity, &encrypted);
        if observed != task.expected {
            if task.publication_uncertain && observed == task.original {
                return Err(Error::Publish(FileError::Io));
            }
            return Err(Error::Conflict);
        }
        if task.purpose == ReadPurpose::Original {
            return Ok(ReadValue::Candidate(self.prepare_draft_candidate(
                &task.session,
                &task.revision,
                &observed.identity,
                &encrypted,
            )?));
        }

        let factors = self.with(|state| {
            let live = workspace::unlocked(state, &task.session).ok()?;
            let auth = live.draft_auth.as_ref()?;
            let key_file = auth
                .authorized_source_factor(&task.original.identity, &task.original.digest)
                .ok()?;
            Some((live.digest.clone(), key_file))
        });
        let model = if let Some((digest, key_file)) = factors {
            let key_file = key_file.as_deref().map(String::as_str);
            let database = kdbx::read_with_canonical_factors(&encrypted, &digest, key_file)
                .map_err(|_| Error::ReadbackUnavailable)?;
            let draft_auth = self.draft_salt.as_ref().and_then(|salt| {
                draft::Authenticated::derive(
                    salt,
                    observed.identity.clone(),
                    &encrypted,
                    &digest,
                    key_file,
                )
            });
            Some(Box::new(VerifiedModel {
                database,
                draft_auth,
            }))
        } else {
            None
        };
        Ok(ReadValue::Verified {
            model,
            version: observed,
        })
    }

    pub(super) fn complete_save_read(
        &self,
        state: &mut State,
        token: Token,
        outcome: Result<ReadValue, Error>,
        reply: &mut Reply,
    ) {
        let Some(save) = state.pending_save.as_ref() else {
            return;
        };
        if save.token != token {
            return;
        }
        let Phase::Reading(purpose) = save.phase else {
            return;
        };
        let Some(mut save) = state.pending_save.take() else {
            return;
        };
        save.end_access(reply);
        if !save.can_continue(state) {
            return;
        }
        match outcome {
            Ok(ReadValue::Candidate(candidate))
                if candidate.source_sha256() == &save.original.digest =>
            {
                let token = save.queue(state, Phase::Staging(candidate));
                reply.effects.push(Effect::Stage {
                    token,
                    reference: save.reference.clone(),
                });
                state.pending_save = Some(save);
            }
            Ok(ReadValue::Candidate(_)) => save.finish(reply, Some(Error::Conflict)),
            Ok(ReadValue::Verified { model, version }) => {
                let current = save.epoch == state.epoch;
                let (keep_reference, recent_saved) =
                    self.record_published_identity(state, &save, &version);
                state.drafts.complete_saved(
                    &save.revision,
                    &save.original.identity,
                    save.original.digest,
                );
                if let Some(model) = model.filter(|_| current) {
                    let group = model
                        .database
                        .entry(EntryId::from_uuid(save.entry))
                        .map(|entry| entry.parent().id().uuid().to_string());
                    let snapshot = state.token();
                    if let (Some(group), Some(live)) = (group, state.unlocked.as_mut()) {
                        live.database = model.database;
                        live.draft_auth = model.draft_auth;
                        live.snapshot = snapshot;
                        reply.events.push(Event::Saved {
                            entry: format!("{}/{}", save.session, save.entry),
                            group,
                        });
                        if !recent_saved {
                            reply.events.push(Event::RecentSaveFailed);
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
                save.finish(reply, None);
            }
            Err(Error::Read(_) | Error::Limit | Error::ReadbackUnavailable)
                if purpose == ReadPurpose::Published =>
            {
                save.mark_unresolved(state, reply);
            }
            Err(error) => {
                let current = save.epoch == state.epoch;
                save.finish(reply, current.then_some(error));
            }
        }
    }

    fn record_published_identity(
        &self,
        state: &mut State,
        save: &Pending,
        version: &FileVersion,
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
        if let Some(target) = selected {
            target.identity = Some(version.identity.clone());
            target.reference = reference.clone();
        }
        let recent_persisted = self.recent().is_some_and(|recent| {
            let Some(mut target) = recent.all_entries().into_iter().find(matches_original) else {
                return false;
            };
            target.identity = Some(version.identity.clone());
            target.reference = reference.clone();
            recent.store_entry(target, false).is_ok()
        });
        (
            selected_owns_reference || recent_persisted,
            recent_persisted,
        )
    }
}
