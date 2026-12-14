//! Vault metadata and retention changes use the same publication as entry saves.
use std::sync::Arc;

use crate::kdbx::writer::vault_settings::{self, SettingsEdit, SettingsError, SettingsPlan};

use super::super::Unlocked;
use super::*;

pub struct LibrarySettings {
    pub name: Option<String>,
    pub history_enabled: bool,
    pub history_max_items: Option<i64>,
    pub history_max_size: Option<i64>,
    pub recycle_enabled: bool,
    pub pending_settings_readback: Option<Token>,
    pub pending_credentials_readback: Option<Token>,
}

impl LibrarySettings {
    /// Formats an optional history item-count limit for presentation (`""` when unset or `<= 0`).
    pub fn format_history_count(count: Option<i64>) -> String {
        count
            .map(vault_settings::format_history_count)
            .unwrap_or_default()
    }

    /// Parses a user-entered history item-count limit, rejecting anything outside `1..=i64::MAX`.
    pub fn parse_history_count(input: &str) -> Result<i64, Error> {
        vault_settings::parse_history_count(input).ok_or(Error::SettingsInvalidHistoryLimit)
    }
}

pub struct LibrarySettingsEdit {
    pub name: Option<String>,
    pub history_enabled: Option<bool>,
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

impl Unlocked {
    pub(in crate::session) fn remember_history_limits(&mut self) {
        let meta = &self.database.meta;
        if let Some(items) = meta.history_max_items.filter(|items| *items > 0) {
            self.last_positive_history_items = Some(items);
        }
        if let Some(bytes) = meta.history_max_size.filter(|bytes| *bytes > 0) {
            self.last_positive_history_size = Some(bytes);
        }
    }
}

impl LibrarySettingsEdit {
    fn resolve(&self, vault: &Unlocked) -> Result<SettingsEdit<'_>, Error> {
        let (items, size) = match self.history_enabled {
            None => (self.history_max_items, self.history_max_size),
            Some(_) if self.history_max_items.is_some() || self.history_max_size.is_some() => {
                return Err(Error::SettingsInvalidHistoryLimit);
            }
            Some(false) => (Some(0), Some(0)),
            Some(true) => {
                let meta = &vault.database.meta;
                let restore = |current, last: Option<isize>, default| {
                    (current == Some(0)).then(|| last.unwrap_or(default) as i64)
                };
                (
                    restore(
                        meta.history_max_items,
                        vault.last_positive_history_items,
                        kdbx::DEFAULT_HISTORY_MAX_ITEMS,
                    ),
                    restore(
                        meta.history_max_size,
                        vault.last_positive_history_size,
                        kdbx::DEFAULT_HISTORY_MAX_SIZE,
                    ),
                )
            }
        };
        Ok(SettingsEdit {
            name: self.name.as_deref(),
            history_max_items: items,
            history_max_size: size,
            recycle_enabled: self.recycle_enabled,
        })
    }
}

impl Core {
    pub fn library_settings(&self, session: &str) -> Result<LibrarySettings, Error> {
        self.with(|state| {
            let vault = workspace::unlocked(state, session).map_err(|_| Error::Stale)?;
            let pending = state
                .save
                .pending
                .as_ref()
                .and_then(|save| save.unresolved_operation(state, session));
            let (pending_settings_readback, pending_credentials_readback) = match pending {
                Some(Operation::Settings(settings)) => (Some(settings.reference), None),
                Some(Operation::Credentials(credentials)) => (None, Some(credentials.reference)),
                _ => (None, None),
            };
            let meta = &vault.database.meta;
            Ok(LibrarySettings {
                name: meta.database_name.clone(),
                history_enabled: meta.history_max_items != Some(0)
                    && meta.history_max_size != Some(0),
                history_max_items: meta.history_max_items.map(|value| value as i64),
                history_max_size: meta.history_max_size.map(|value| value as i64),
                recycle_enabled: meta.recyclebin_enabled != Some(false),
                pending_settings_readback,
                pending_credentials_readback,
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
            if state.save.pending.is_some() {
                return Err(Error::Busy);
            }
            let original = state.non_draft_source(session)?;
            let vault = save_workspace(state, session)?;
            let snapshot = vault.snapshot;
            let plan = SettingsPlan::new(&vault.database, original.digest, edit.resolve(vault)?)?;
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
            if let Some(reply) = self.retry_save(state, session, |operation| {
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
