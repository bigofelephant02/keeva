//! Core entrypoints for Android passkey assertion and creation sessions.

use keepass::db::EntryId;
use zeroize::Zeroizing;

use super::{Core, Reply, State, autofill_connection, save, workspace};
use crate::autofill::passkey_session::{
    PasskeyAssertQueryResult, PasskeyAssertSignOutcome, PasskeyBeginCreateStatus,
    PasskeyBlockReason, PasskeyCreateConfirm, PasskeyCreatePreview, PasskeyCreateTarget,
    PasskeyRequestContext, PasskeySessionError,
};
use crate::passkey::{create_passkey_artifact, has_excluded_credential, read_summary};

pub(in crate::session) fn write_block_reason(
    state: &State,
    vault: &super::Unlocked,
) -> Option<PasskeyBlockReason> {
    if state.active_save_block().is_some() {
        return Some(PasskeyBlockReason::SaveBlocked);
    }
    if let Some(restriction) = workspace::write_restriction(state, vault) {
        return Some(match restriction {
            workspace::WriteRestriction::OfflineCache => PasskeyBlockReason::OfflineCache,
            workspace::WriteRestriction::FilePermission
            | workspace::WriteRestriction::SafePublicationUnavailable => {
                PasskeyBlockReason::ReadOnly
            }
        });
    }
    if vault.drafts.has_draft() {
        return Some(PasskeyBlockReason::DraftActive);
    }
    None
}

impl Core {
    pub fn passkey_query_assert(
        &self,
        request: &PasskeyRequestContext,
        now_ms: u64,
    ) -> PasskeyAssertQueryResult {
        self.with(|s| {
            let vault = autofill_connection::vault_parts(&s.access, s.unlocked.as_ref(), s.epoch);
            s.passkey_session.query_assert(request, vault, now_ms)
        })
    }

    pub fn passkey_confirm_assert(
        &self,
        token: &str,
        now_ms: u64,
    ) -> Result<String, PasskeySessionError> {
        self.with(|s| {
            let vault = autofill_connection::vault_parts(&s.access, s.unlocked.as_ref(), s.epoch);
            s.passkey_session.confirm_assert(token, vault, now_ms)
        })
    }

    pub fn passkey_sign_assert(
        &self,
        token: &str,
        confirmation_token: Option<&str>,
        now_ms: u64,
    ) -> Result<PasskeyAssertSignOutcome, PasskeySessionError> {
        self.with(|s| {
            let vault = autofill_connection::vault_parts(&s.access, s.unlocked.as_ref(), s.epoch);
            s.passkey_session
                .sign_assert(token, confirmation_token, vault, now_ms)
        })
    }

    pub fn passkey_begin_create_status(
        &self,
        request: &PasskeyRequestContext,
        now_ms: u64,
    ) -> PasskeyBeginCreateStatus {
        self.with(|s| {
            let block = s
                .unlocked
                .as_ref()
                .and_then(|open| write_block_reason(s, open));
            let vault = autofill_connection::vault_parts(&s.access, s.unlocked.as_ref(), s.epoch);
            s.passkey_session
                .begin_create_status(request, vault, block, now_ms)
        })
    }

    pub fn passkey_prepare_create(
        &self,
        request: &PasskeyRequestContext,
        now_ms: u64,
    ) -> Result<PasskeyCreatePreview, PasskeySessionError> {
        self.with(|s| {
            let Some(open) = s.unlocked.as_ref() else {
                return Err(PasskeySessionError::Locked);
            };
            let session_name = open.workspace.clone();
            let block = write_block_reason(s, open);
            let vault = autofill_connection::vault_parts(&s.access, s.unlocked.as_ref(), s.epoch);
            s.passkey_session
                .prepare_create(request, vault, &session_name, block, now_ms)
        })
    }

    pub fn passkey_confirm_create(
        &self,
        confirm: &PasskeyCreateConfirm,
        now_ms: u64,
    ) -> Result<Reply, PasskeySessionError> {
        self.with(|state| {
            if state.unlocked.is_none() {
                return Err(PasskeySessionError::Locked);
            }
            let mut cs = state
                .passkey_session
                .remove_create_session(&confirm.session_id)
                .ok_or(PasskeySessionError::InvalidToken)?;
            let result = self.confirm_passkey_create_session(state, &mut cs, confirm, now_ms);
            if !matches!(
                result,
                Err(PasskeySessionError::Expired | PasskeySessionError::ExcludedCredential)
            ) {
                state
                    .passkey_session
                    .insert_create_session(confirm.session_id.clone(), cs);
            }
            result
        })
    }

    pub(in crate::session) fn confirm_passkey_create_session(
        &self,
        state: &mut State,
        cs: &mut crate::autofill::passkey_session::PasskeyCreateSession,
        confirm: &PasskeyCreateConfirm,
        now_ms: u64,
    ) -> Result<Reply, PasskeySessionError> {
        let Some(open) = state.unlocked.as_ref() else {
            return Err(PasskeySessionError::Locked);
        };
        if let Some(reason) = write_block_reason(state, open) {
            return Err(match reason {
                PasskeyBlockReason::OfflineCache => PasskeySessionError::OfflineCache,
                PasskeyBlockReason::ReadOnly => PasskeySessionError::ReadOnly,
                PasskeyBlockReason::DraftActive => PasskeySessionError::DraftActive,
                PasskeyBlockReason::SaveBlocked | PasskeyBlockReason::ExcludedCredential => {
                    PasskeySessionError::SaveBlocked
                }
            });
        }
        let session_name = open.workspace.clone();
        let snapshot = open.snapshot;
        let library = state
            .access
            .target
            .as_ref()
            .map(|t| t.id.clone())
            .ok_or(PasskeySessionError::Unavailable)?;

        let (caller, parsed, client_data_hash) = {
            if cs.epoch != state.epoch
                || cs.snapshot != snapshot
                || cs.library != library
                || !cs.is_valid(now_ms)
            {
                return Err(PasskeySessionError::Expired);
            }
            if cs.pending_response_json.is_some() {
                return Err(PasskeySessionError::Busy);
            }
            (cs.caller.clone(), cs.parsed.clone(), cs.client_data_hash)
        };

        if has_excluded_credential(
            &open.database,
            &parsed.rp_id,
            &parsed.exclude_credential_ids,
        ) {
            return Err(PasskeySessionError::ExcludedCredential);
        }

        let target = match &confirm.target {
            PasskeyCreateTarget::Existing { entry_id } => {
                let entry = workspace::entry_ref(open, entry_id)
                    .map_err(|_| PasskeySessionError::InvalidRequest)?;
                if crate::autofill::lookup::is_entry_in_recycle_bin(&open.database, &entry) {
                    return Err(PasskeySessionError::InvalidRequest);
                }
                if read_summary(&entry).is_some() && !confirm.overwrite_confirmed {
                    return Err(PasskeySessionError::OverwriteConfirmationRequired);
                }
                save::PasskeySaveTarget::Existing {
                    entry_id: entry.id(),
                }
            }
            PasskeyCreateTarget::NewLogin {
                title,
                username,
                url,
            } => {
                let trimmed_title = title.trim();
                if trimmed_title.is_empty()
                    || trimmed_title.len() > 1024
                    || username.len() > 2048
                    || url.len() > 2048
                    || trimmed_title.chars().any(char::is_control)
                    || username.chars().any(char::is_control)
                    || url.chars().any(char::is_control)
                {
                    return Err(PasskeySessionError::InvalidRequest);
                }
                save::PasskeySaveTarget::NewLogin {
                    entry_id: EntryId::from_uuid(uuid::Uuid::new_v4()),
                    title: trimmed_title.to_owned(),
                    username: username.trim().to_owned(),
                    url: url.trim().to_owned(),
                }
            }
        };

        let target_entry_id = match target {
            save::PasskeySaveTarget::Existing { entry_id }
            | save::PasskeySaveTarget::NewLogin { entry_id, .. } => entry_id,
        };
        let (record, response_json) = create_passkey_artifact(&parsed, &caller, client_data_hash)?;
        let cred_id_b64 = record.credential_id_b64.clone();
        let op = save::PasskeyCreateOperation {
            session_id: confirm.session_id.clone(),
            snapshot,
            target,
            record,
        };

        let reply = self
            .start_passkey_create_save(state, &session_name, op)
            .map_err(|e| Self::passkey_error_from_save(&e))?;

        cs.pending_response_json = Some(response_json);
        cs.pending_entry_id = Some(target_entry_id);
        cs.pending_credential_id_b64 = Some(cred_id_b64);
        Ok(reply)
    }

    /// Releases the registration JSON ONLY after authenticated readback verified persistence.
    pub fn passkey_take_create_response(
        &self,
        session_id: &str,
        now_ms: u64,
    ) -> Result<Zeroizing<String>, PasskeySessionError> {
        self.with(|state| {
            let Some(open) = state.unlocked.as_ref() else {
                state.passkey_session.clear();
                return Err(PasskeySessionError::Locked);
            };
            if let Some((failed_id, reason)) = state.save.failed_passkey_create.as_ref()
                && failed_id == session_id
            {
                let reason = *reason;
                state.save.failed_passkey_create = None;
                state.passkey_session.remove_create_session(session_id);
                return Err(reason);
            }
            let Some(verified) = state
                .save
                .verified_passkey_create
                .as_ref()
                .filter(|v| v.session_id == session_id)
            else {
                return Err(PasskeySessionError::ReadbackUncertain);
            };
            let current_library = state.access.target.as_ref().map(|t| t.id.as_str());
            if state.access.stopped
                || now_ms >= open.lock_at_ms
                || state.epoch != verified.epoch
                || current_library != Some(verified.library.as_str())
                || open.snapshot != verified.new_snapshot
            {
                state.save.verified_passkey_create = None;
                state.passkey_session.remove_create_session(session_id);
                return Err(PasskeySessionError::Expired);
            }
            let cs = state
                .passkey_session
                .remove_create_session(session_id)
                .ok_or(PasskeySessionError::InvalidToken)?;
            if cs.epoch != verified.epoch
                || cs.snapshot != verified.old_snapshot
                || cs.library != verified.library
                || !cs.is_valid(now_ms)
                || cs.pending_entry_id != Some(verified.entry_id)
                || cs.pending_credential_id_b64.as_deref()
                    != Some(verified.credential_id_b64.as_str())
            {
                state.save.verified_passkey_create = None;
                return Err(PasskeySessionError::Expired);
            }
            let entry = open
                .database
                .entry(verified.entry_id)
                .ok_or(PasskeySessionError::ReadbackUncertain)?;
            let summary = read_summary(&entry).ok_or(PasskeySessionError::ReadbackUncertain)?;
            if summary.credential_id != verified.credential_id_b64 {
                return Err(PasskeySessionError::ReadbackUncertain);
            }
            state.save.verified_passkey_create = None;
            cs.pending_response_json
                .ok_or(PasskeySessionError::InvalidToken)
        })
    }

    pub fn passkey_cancel_create(&self, session_id: &str) {
        self.with(|state| {
            state.passkey_session.remove_create_session(session_id);
            if state
                .save
                .verified_passkey_create
                .as_ref()
                .is_some_and(|v| v.session_id == session_id)
            {
                state.save.verified_passkey_create = None;
            }
            if state
                .save
                .failed_passkey_create
                .as_ref()
                .is_some_and(|(id, _)| id == session_id)
            {
                state.save.failed_passkey_create = None;
            }
        });
    }

    pub fn passkey_clear(&self) {
        self.with(|state| {
            state.passkey_session.clear();
            state.save.verified_passkey_create = None;
            state.save.failed_passkey_create = None;
        });
    }
}
