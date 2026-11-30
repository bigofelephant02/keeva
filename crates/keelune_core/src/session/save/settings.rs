//! Vault metadata and retention changes use the same publication as entry saves.
use std::sync::Arc;

use crate::kdbx::writer::vault_settings::{SettingsEdit, SettingsError, SettingsPlan};

use super::*;

pub struct LibrarySettings {
    pub name: Option<String>,
    pub history_max_items: Option<i64>,
    pub history_max_size: Option<i64>,
    pub recycle_enabled: bool,
}

pub struct LibrarySettingsEdit {
    pub name: Option<String>,
    pub history_max_items: Option<i64>,
    pub history_max_size: Option<i64>,
    pub recycle_enabled: Option<bool>,
}

pub struct LibrarySettingsPreview {
    pub reference: Token,
    pub affected_entries: u64,
    pub removed_versions: u64,
}

#[derive(Clone)]
pub(in crate::session) struct SettingsPreview {
    pub reference: Token,
    pub snapshot: Token,
    pub plan: Arc<SettingsPlan>,
}

impl From<SettingsError> for Error {
    fn from(error: SettingsError) -> Self {
        match error {
            SettingsError::InvalidName => Self::SettingsInvalidName,
            SettingsError::InvalidHistoryLimit => Self::SettingsInvalidHistoryLimit,
            SettingsError::ConfirmationRequired => Self::SettingsConfirmationRequired,
            SettingsError::NoChanges => Self::NoChanges,
            SettingsError::Write(WriteError::ResourceLimit) => Self::Limit,
            SettingsError::Write(WriteError::SourceChanged) => Self::SettingsExpired,
            SettingsError::Write(_) => Self::Candidate,
        }
    }
}

impl Core {
    pub fn library_settings(&self, session: &str) -> Result<LibrarySettings, Error> {
        self.with(|state| {
            let vault = workspace::unlocked(state, session).map_err(|_| Error::Stale)?;
            let meta = &vault.database.meta;
            Ok(LibrarySettings {
                name: meta.database_name.clone(),
                history_max_items: meta.history_max_items.map(|value| value as i64),
                history_max_size: meta.history_max_size.map(|value| value as i64),
                recycle_enabled: meta.recyclebin_enabled != Some(false),
            })
        })
    }

    pub fn preview_library_settings(
        &self,
        session: &str,
        edit: LibrarySettingsEdit,
    ) -> Result<LibrarySettingsPreview, Error> {
        self.with(|state| {
            save_workspace(state, session)?;
            workspace::unlocked_mut(state, session)
                .map_err(|_| Error::Stale)?
                .settings_preview = None;
            if state.pending_save.is_some() {
                return Err(Error::Busy);
            }
            let original = state.non_draft_source(session)?;
            let vault = save_workspace(state, session)?;
            let snapshot = vault.snapshot;
            let plan = SettingsPlan::new(
                &vault.database,
                original.digest,
                SettingsEdit {
                    name: edit.name.as_deref(),
                    history_max_items: edit.history_max_items,
                    history_max_size: edit.history_max_size,
                    recycle_enabled: edit.recycle_enabled,
                },
            )?;
            let impact = plan.impact();
            let reference = state.token();
            workspace::unlocked_mut(state, session)
                .map_err(|_| Error::Stale)?
                .settings_preview = Some(SettingsPreview {
                reference,
                snapshot,
                plan: Arc::new(plan),
            });
            Ok(LibrarySettingsPreview {
                reference,
                affected_entries: impact.entries as u64,
                removed_versions: impact.versions as u64,
            })
        })
    }

    pub fn cancel_library_settings_preview(
        &self,
        session: &str,
        reference: Token,
    ) -> Result<(), Error> {
        self.with(|state| {
            let vault = workspace::unlocked_mut(state, session).map_err(|_| Error::Stale)?;
            if vault
                .settings_preview
                .as_ref()
                .is_none_or(|preview| preview.reference != reference)
            {
                return Err(Error::SettingsExpired);
            }
            vault.settings_preview = None;
            Ok(())
        })
    }

    pub fn request_library_settings_save(
        &self,
        session: &str,
        reference: Token,
        confirmed: bool,
    ) -> Result<super::super::Reply, Error> {
        self.with(|state| {
            let snapshot = save_workspace(state, session)?.snapshot;
            if let Some(reply) = state.retry_save(session, |operation| {
                matches!(operation, Operation::Settings(settings) if settings.reference == reference)
            })? {
                return Ok(reply);
            }
            let original = state.non_draft_source(session)?;
            let vault = save_workspace(state, session)?;
            let preview = vault.settings_preview.as_ref()
                .filter(|preview| preview.snapshot == snapshot && preview.reference == reference)
                .ok_or(Error::SettingsExpired)?;
            preview.plan.authorize(original.digest, confirmed)?;
            let reply = self.start_save(state, session, Operation::Settings(preview.clone()), original)?;
            workspace::unlocked_mut(state, session)
                .map_err(|_| Error::Stale)?
                .settings_preview = None;
            Ok(reply)
        })
    }
}
