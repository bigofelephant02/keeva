//! Candidate-specific work inside the common authenticated save transaction.
use keepass::db::EntryId;
use uuid::Uuid;

use super::super::Unlocked;
use super::*;
use crate::kdbx::writer::{CertifiedSource, PreparedCandidate};

#[derive(Clone)]
pub(super) enum Operation {
    Draft {
        revision: draft::Revision,
        entry: Uuid,
    },
    Structure(structure::Approved),
    DeleteHistory(workspace_media::Deletion),
    Replay(structure::Replay),
    Settings(SettingsPreview),
    Credentials(Credentials),
    WebTotpBind(WebTotpBindOperation),
    PasskeyCreate(PasskeyCreateOperation),
    Import(super::super::transfer::ImportOperation),
}

impl Operation {
    pub(super) fn new_key_file_reference(&self) -> Option<&str> {
        match self {
            Self::Credentials(credentials) => credentials.new_key_file_reference(),
            _ => None,
        }
    }

    pub(super) fn update_recent(&self, target: &mut crate::recent::RecentVault) -> Option<String> {
        match self {
            Self::Settings(settings) => {
                if let Some(name) = settings.plan.name_change() {
                    target.display_name = Some(name.to_owned());
                }
                None
            }
            Self::Credentials(credentials) => credentials.update_recent(target),
            _ => None,
        }
    }

    pub(super) fn is_current(&self, vault: &Unlocked) -> bool {
        match self {
            Self::Draft { revision, .. } => vault
                .draft_auth
                .as_ref()
                .is_some_and(|auth| vault.drafts.is_current(&vault.workspace, auth, revision)),
            Self::Structure(command) => vault.snapshot == command.snapshot,
            Self::DeleteHistory(deletion) => vault.snapshot == deletion.snapshot,
            Self::Replay(replay) => vault.snapshot == replay.reference,
            Self::Settings(settings) => vault.snapshot == settings.snapshot,
            Self::Credentials(credentials) => vault.snapshot == credentials.snapshot,
            Self::WebTotpBind(operation) => operation.is_current(vault),
            Self::PasskeyCreate(operation) => operation.is_current(vault),
            Self::Import(import) => import.is_current(vault),
        }
    }

    pub(super) fn update_history(
        &self,
        history: &mut structure::Ledger,
        current: &Database,
        readback: &Database,
        original: &FileVersion,
        published: &FileVersion,
    ) {
        match self {
            Self::Draft { .. }
            | Self::WebTotpBind(_)
            | Self::PasskeyCreate(_)
            | Self::Import(_) => history.clear(),
            Self::DeleteHistory(_) | Self::Settings(_) | Self::Credentials(_) => {
                history.advance(original.digest, published.digest)
            }
            Self::Structure(command) => {
                if let Some(change) = command.reversible(current, readback) {
                    history.record(original.digest, published.digest, change);
                } else {
                    history.clear();
                }
            }
            Self::Replay(replay) => {
                history.replay_verified(replay, original.digest, published.digest)
            }
        }
    }

    pub(super) fn complete(&self, vault: &mut Unlocked, original: &FileVersion) {
        if let Self::Draft { revision, .. } = self {
            vault.drafts.complete_saved(
                revision,
                &original.identity,
                original.digest,
                original.remote_version.as_ref(),
            );
        } else if let Self::Credentials(_) = self {
            vault.credential_picker.clear_selected_without_release();
        } else if let Self::Import(_) = self {
            vault.pending_import = None;
        }
    }

    pub(super) fn event(
        &self,
        db: &Database,
        session: &str,
        draft_outcome: Option<&draft::SaveOutcome>,
    ) -> Option<Event> {
        match self {
            Self::Draft { entry, .. } => {
                if let Some(outcome) = draft_outcome {
                    return Some(Event::Saved {
                        entry: outcome.entry.clone(),
                        group: outcome.group.clone(),
                        newly_created: outcome.newly_created,
                        group_changed: outcome.group_changed,
                        target_scope: outcome.target_scope.clone(),
                        clear_search: outcome.clear_search,
                        remember_scope: outcome.remember_scope,
                    });
                }
                let group = db
                    .entry(EntryId::from_uuid(*entry))?
                    .parent()
                    .id()
                    .uuid()
                    .to_string();
                Some(Event::Saved {
                    entry: format!("{session}/{entry}"),
                    group: group.clone(),
                    newly_created: false,
                    group_changed: false,
                    target_scope: super::super::workspace::Scope::Group(group),
                    clear_search: false,
                    remember_scope: false,
                })
            }
            Self::Structure(command) => {
                let (action, entry, group) = command.saved(db, session);
                Some(Event::StructureSaved {
                    reference: command.reference,
                    action,
                    entry,
                    group,
                })
            }
            Self::WebTotpBind(operation) => operation.event(db, session),
            Self::PasskeyCreate(operation) => operation.event(db, session),
            Self::Import(import) => import.event(db),
            Self::Settings(settings) => Some(Event::LibrarySettingsSaved {
                reference: settings.reference,
            }),
            Self::Credentials(credentials) => Some(Event::CredentialsSaved {
                reference: credentials.reference,
            }),
            Self::DeleteHistory(deletion) => Some(Event::HistoryDeleted {
                entry: deletion.entry.clone(),
                version: deletion.version.clone(),
            }),
            Self::Replay(replay) => {
                let (entry, group) = replay.target(db, session);
                let action = match replay.direction {
                    structure::Direction::Undo => structure::Action::Undo,
                    structure::Direction::Redo => structure::Action::Redo,
                };
                Some(Event::StructureSaved {
                    reference: replay.reference,
                    action,
                    entry,
                    group,
                })
            }
        }
    }
}

pub(super) fn write_error(error: WriteError) -> Error {
    match error {
        WriteError::SourceChanged => Error::Conflict,
        WriteError::ResourceLimit => Error::Limit,
        WriteError::Restricted(_) => Error::Unsupported,
        _ => Error::Candidate,
    }
}

impl Core {
    pub(super) fn prepare_operation(
        &self,
        operation: &Operation,
        session: &str,
        observed: &FileVersion,
        encrypted: &[u8],
    ) -> Result<PreparedCandidate, Error> {
        if let Operation::Draft { revision, .. } = operation {
            return Ok(self.prepare_draft_candidate(
                session,
                revision,
                &observed.identity,
                encrypted,
            )?);
        }
        let (factors, resident_charge) = self.with(|state| {
            let vault = save_workspace(state, session)?;
            if !operation.is_current(vault) {
                return Err(Error::Stale);
            }
            let resident_charge = vault
                .database
                .heap_allocation_charge()
                .ok_or(Error::Limit)?;
            Ok((source_factors(vault, observed)?, resident_charge))
        })?;
        if let Operation::Credentials(credentials) = operation {
            return credentials.prepare(
                encrypted,
                factors.key_file.as_ref(),
                factors.kdf_key.as_ref(),
                resident_charge,
            );
        }
        let source = CertifiedSource::open_cached_with_resident_charge(
            encrypted,
            &factors.digest,
            factors.key_file.as_ref().map(|file| file.as_str()),
            factors.kdf_key.as_ref(),
            resident_charge,
        )
        .map_err(write_error)?;
        drop(factors);
        let mut rejected = None;
        let prepared = source.prepare(|database| {
            let result = match operation {
                Operation::Structure(command) => command.apply(database),
                Operation::Replay(replay) => replay.apply(database),
                Operation::DeleteHistory(deletion) => return deletion.apply(database),
                Operation::Settings(settings) => return settings.plan.apply(database),
                Operation::WebTotpBind(operation) => return operation.apply(database),
                Operation::PasskeyCreate(operation) => return operation.apply(database),
                Operation::Import(import) => return import.apply(database),
                Operation::Draft { .. } | Operation::Credentials(_) => {
                    unreachable!("these operations prepare their own authenticated candidates")
                }
            };
            result.map_err(|error| {
                rejected = Some(error);
                WriteError::Edit
            })
        });
        if let Some(error) = rejected {
            return Err(Error::Structure(error));
        }
        prepared.map_err(write_error)
    }
}
