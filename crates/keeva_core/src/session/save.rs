//! Authenticated vault writes using precheck, atomic replace, and readback verification.
use keepass::Database;
use zeroize::Zeroizing;

use super::{
    Core, Event as SessionEvent, FileIdentity, Reply, State, Token, draft, kdbx, structure,
    workspace, workspace_media,
};
use crate::diagnostics::{
    DiagnosticEvent, DiagnosticLevel, DiagnosticOp, DiagnosticOutcome, DiagnosticStage,
};
use crate::kdbx::writer::WriteError;
use crate::remote::{SourceSelection, VaultSource};

pub(super) mod credential_picker;
mod credentials;
mod operation;
mod passkey;
mod pending;
mod readback;
mod receipts;
mod settings;
#[cfg(test)]
mod tests;
mod types;
mod web_totp;

pub use credential_picker::CredentialKeyFileSelection;
use credentials::Credentials;
pub use credentials::{CredentialChange, CredentialKeyFileChange, CredentialSaveRequest};
use operation::Operation;
pub(crate) use passkey::VerifiedPasskeySave;
pub(super) use passkey::{PasskeyCreateOperation, PasskeySaveTarget};
pub(super) use pending::{Pending, SaveBlock};
use pending::{Phase, SaveFactors, VerifiedModel, source_factors};
pub(super) use settings::SettingsPreview;
pub use settings::{LibrarySettings, LibrarySettingsEdit, LibrarySettingsPreview};
pub use types::*;
pub(crate) use web_totp::VerifiedWebTotpSave;
pub(super) use web_totp::{WebTotpBindOperation, WebTotpTarget};

fn save_workspace<'a>(state: &'a State, session: &str) -> Result<&'a super::Unlocked, Error> {
    Core::save_workspace(state, session)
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
            if state.save.pending.is_some() {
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

    pub(in crate::session) fn start_import_save(
        &self,
        state: &mut State,
        session: &str,
        import: super::transfer::ImportOperation,
    ) -> Result<Reply, Error> {
        save_workspace(state, session)?;
        if let Some(reply) =
            self.retry_save(state, session, |op| matches!(op, Operation::Import(_)))?
        {
            return Ok(reply);
        }
        if state.save_in_progress() {
            return Err(Error::Busy);
        }
        let original = state.non_draft_source(session)?;
        self.start_save(state, session, Operation::Import(import), original)
    }

    pub(in crate::session) fn retry_import_save(
        &self,
        state: &mut State,
        session: &str,
    ) -> Result<Option<Reply>, Error> {
        save_workspace(state, session)?;
        self.retry_save(state, session, |op| matches!(op, Operation::Import(_)))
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
            if !confirmed {
                return Err(Error::HistoryConfirmationRequired);
            }
            if let Some(reply) = self.retry_save(state, session, |op| {
                matches!(op, Operation::DeleteHistory(d) if d.entry == entry && d.version == version)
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
            if vault.snapshot != reference {
                return Err(Error::Structure(structure::CommandError::Expired));
            }
            if let Some(reply) = self.retry_save(state, session, |op| {
                matches!(op, Operation::Replay(r) if r.reference == reference && r.direction == direction)
            })? {
                return Ok(reply);
            }
            let original = state.non_draft_source(session)?;
            let vault = save_workspace(state, session)?;
            let replay = vault
                .structure_history
                .plan(reference, original.digest, direction)
                .ok_or(Error::NoChanges)?;
            let reply = self.start_save(state, session, Operation::Replay(replay), original)?;
            workspace::unlocked_mut(state, session)
                .map_err(|_| Error::Stale)?
                .structure_command = None;
            Ok(reply)
        })
    }

    fn retry_save(
        &self,
        state: &mut State,
        session: &str,
        matches: impl FnOnce(&Operation) -> bool,
    ) -> Result<Option<Reply>, Error> {
        let Some(mut save) = state.save.pending.take() else {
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
                    verified: None,
                },
            );
            effect.map(Some)
        } else {
            Ok(Some(Reply::default()))
        };
        state.save.pending = Some(save);
        result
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
        let reply = save.queue_read(self, state, phase)?;
        state.save.pending = Some(save);
        Ok(reply)
    }

    pub(super) fn save_workspace<'a>(
        state: &'a State,
        session: &str,
    ) -> Result<&'a super::Unlocked, Error> {
        let vault = workspace::unlocked(state, session).map_err(|_| Error::Stale)?;
        if let Some(block) = state.active_save_block() {
            return Err(match block.kind {
                SaveBlockKind::ExternalModification => Error::ExternalModification,
                SaveBlockKind::Conflict => Error::Conflict,
                SaveBlockKind::OutcomeUncertain => Error::OutcomeUncertain,
            });
        }
        if workspace::write_restriction(state, vault).is_some() {
            return Err(Error::Unavailable);
        }
        Ok(vault)
    }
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
        self.save.pending.as_ref().is_some_and(|pending| {
            pending.is_unresolved()
                && matches!(
                    &pending.operation,
                    Operation::WebTotpBind(op) if op.bind_id == bind_id
                )
        })
    }

    pub(super) fn save_in_progress(&self) -> bool {
        self.save.pending.is_some()
            || self
                .unlocked
                .as_ref()
                .is_some_and(|v| v.credential_picker.generating())
    }

    pub(in crate::session) fn import_save_state(&self, session: &str) -> (bool, bool) {
        match &self.save.pending {
            Some(pending)
                if pending.session == session
                    && matches!(pending.operation, Operation::Import(_)) =>
            {
                (true, !pending.is_unresolved())
            }
            _ => (false, false),
        }
    }

    pub(super) fn active_save_block(&self) -> Option<&SaveBlock> {
        let current = self.access.target.as_ref().map(|t| t.id.as_str());
        self.save
            .block
            .as_ref()
            .filter(|block| current == Some(block.library.as_str()))
    }

    pub(super) fn note_save_block(&mut self, library: &str, kind: SaveBlockKind) {
        if self.active_save_block().is_none() {
            self.save.block = Some(SaveBlock {
                library: library.to_owned(),
                kind,
            });
        }
    }

    pub(super) fn claim_save_effect(&mut self, token: Token) -> bool {
        let Some(save) = self.save.pending.as_ref().filter(|s| s.token == token) else {
            return false;
        };
        if !save.can_continue(self) {
            return false;
        }
        let Some(save) = self.save.pending.as_mut() else {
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
            .save
            .pending
            .as_ref()
            .filter(|save| save.token == token)
        else {
            return false;
        };
        if !save.can_continue(self) {
            return false;
        }
        if let Some(save) = self.save.pending.as_mut()
            && let Phase::Replacing { claimed, .. } = &mut save.phase
            && *claimed
        {
            *claimed = false;
            return true;
        }
        false
    }

    pub(super) fn revoke_save(&mut self, reply: &mut Reply) {
        if let Some(mut save) = self.save.pending.take() {
            let keep = save.source.local_reference().is_some()
                && matches!(
                    save.phase,
                    Phase::Replacing { claimed: true, .. } | Phase::ReadingPublished { .. }
                );
            if let Operation::Credentials(credentials) = &mut save.operation {
                credentials.revoke();
            } else if let Operation::WebTotpBind(operation) = &mut save.operation {
                operation.revoke();
            } else if let Operation::PasskeyCreate(operation) = &mut save.operation {
                operation.revoke();
            }
            if let Phase::Replacing { verified, .. } | Phase::ReadingPublished { verified, .. } =
                &mut save.phase
            {
                *verified = None;
            }
            if keep {
                self.save.pending = Some(save);
            } else {
                if !save.is_unresolved() {
                    self.files.receipt_diagnostics.remember(
                        save.token,
                        DiagnosticOp::SafeSave,
                        save.op_id,
                        Some(save.library),
                    );
                    if save.source.local_reference().is_some()
                        && matches!(save.phase, Phase::ReadingKeyFile | Phase::ReadingOriginal)
                    {
                        self.tokens
                            .retire(save.token, super::TokenOwner::RetiredFile);
                    } else if save.token != 0 {
                        self.tokens.remove(save.token);
                    }
                }
                if let Some(request_id) = self.close_save_finished(save.id, false) {
                    reply
                        .events
                        .push(SessionEvent::CloseSaveSettled { request_id });
                }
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
