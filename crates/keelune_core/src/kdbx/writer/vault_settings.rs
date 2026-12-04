//! Plans metadata changes against an authenticated, immutable KDBX source.
use keepass::{
    Database,
    db::{EntryId, Times},
};

#[cfg(test)]
use super::{CertifiedSource, PreparedCandidate};
use super::{WriteError, history::HistoryLimits};

use crate::kdbx::normalized_name;

#[derive(Clone, Copy, Default)]
pub(crate) struct SettingsEdit<'a> {
    pub name: Option<&'a str>,
    pub history_max_items: Option<i64>,
    pub history_max_size: Option<i64>,
    pub recycle_enabled: Option<bool>,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub(crate) struct PruneImpact {
    pub entries: usize,
    pub versions: usize,
}

pub(crate) struct SettingsPlan {
    source_sha256: [u8; 32],
    name: Option<String>,
    history_max_items: Option<isize>,
    history_max_size: Option<isize>,
    recycle_enabled: Option<bool>,
    prune: Vec<(EntryId, usize)>,
    impact: PruneImpact,
}

#[derive(Debug, PartialEq, Eq)]
pub(crate) enum SettingsError {
    InvalidName,
    InvalidHistoryLimit,
    NoChanges,
    ConfirmationRequired,
    Write(WriteError),
}

impl From<WriteError> for SettingsError {
    fn from(error: WriteError) -> Self {
        Self::Write(error)
    }
}

fn history_limit(value: Option<i64>) -> Result<Option<isize>, SettingsError> {
    value
        .map(|value| {
            isize::try_from(value)
                .ok()
                .filter(|n| *n >= -1)
                .ok_or(SettingsError::InvalidHistoryLimit)
        })
        .transpose()
}

impl SettingsPlan {
    pub(crate) fn new(
        db: &Database,
        source_sha256: [u8; 32],
        edit: SettingsEdit<'_>,
    ) -> Result<Self, SettingsError> {
        let meta = &db.meta;
        let name = edit
            .name
            .map(|name| normalized_name(name).ok_or(SettingsError::InvalidName))
            .transpose()?
            .filter(|name| meta.database_name.as_deref() != Some(name));
        let history_max_items = history_limit(edit.history_max_items)?
            .filter(|value| meta.history_max_items != Some(*value));
        let history_max_size = history_limit(edit.history_max_size)?
            .filter(|value| meta.history_max_size != Some(*value));
        let recycle_enabled = edit
            .recycle_enabled
            .filter(|value| meta.recyclebin_enabled != Some(*value));
        if name.is_none()
            && history_max_items.is_none()
            && history_max_size.is_none()
            && recycle_enabled.is_none()
        {
            return Err(SettingsError::NoChanges);
        }

        let mut prune = Vec::new();
        let mut impact = PruneImpact::default();
        if history_max_items.is_some() || history_max_size.is_some() {
            let target = HistoryLimits::from_raw(
                history_max_items.or(meta.history_max_items),
                history_max_size.or(meta.history_max_size),
            )?;
            // An invalid old limit has no known retention policy. Treat that
            // dimension as unlimited when deciding if the repair may prune.
            let existing = HistoryLimits::from_raw(
                meta.history_max_items.filter(|value| *value >= -1),
                meta.history_max_size.filter(|value| *value >= -1),
            )?;
            if target.tighter_than(&existing) {
                for entry in db.iter_all_entries() {
                    let count = target.removal_count(&entry)?;
                    if count != 0 {
                        prune
                            .try_reserve(1)
                            .map_err(|_| WriteError::ResourceLimit)?;
                        prune.push((entry.id(), count));
                        impact.versions = impact
                            .versions
                            .checked_add(count)
                            .ok_or(WriteError::ResourceLimit)?;
                    }
                }
                impact.entries = prune.len();
            }
        }

        Ok(Self {
            source_sha256,
            name: name.map(ToOwned::to_owned),
            history_max_items,
            history_max_size,
            recycle_enabled,
            prune,
            impact,
        })
    }

    pub(crate) fn impact(&self) -> PruneImpact {
        self.impact
    }

    pub(crate) fn name_change(&self) -> Option<&str> {
        self.name.as_deref()
    }

    pub(crate) fn authorize(
        &self,
        source_sha256: [u8; 32],
        confirm_pruning: bool,
    ) -> Result<(), SettingsError> {
        if self.source_sha256 != source_sha256 {
            return Err(WriteError::SourceChanged.into());
        }
        if self.impact().versions != 0 && !confirm_pruning {
            return Err(SettingsError::ConfirmationRequired);
        }
        Ok(())
    }

    pub(crate) fn apply(&self, db: &mut Database) -> Result<(), WriteError> {
        for &(entry, count) in &self.prune {
            if !db.prune_entry_history_oldest(entry, count) {
                return Err(WriteError::Edit);
            }
        }
        let now = Some(Times::now());
        let meta = &mut db.meta;
        if let Some(name) = &self.name {
            meta.database_name = Some(name.clone());
            meta.database_name_changed = now;
        }
        if let Some(items) = self.history_max_items {
            meta.history_max_items = Some(items);
        }
        if let Some(size) = self.history_max_size {
            meta.history_max_size = Some(size);
        }
        if let Some(enabled) = self.recycle_enabled {
            meta.recyclebin_enabled = Some(enabled);
            meta.recyclebin_changed = now;
        }
        meta.settings_changed = now;
        Ok(())
    }
}

#[cfg(test)]
impl CertifiedSource {
    fn plan_settings(&self, edit: SettingsEdit<'_>) -> Result<SettingsPlan, SettingsError> {
        SettingsPlan::new(&self.database, self.source_sha256, edit)
    }

    fn prepare_settings(
        self,
        plan: &SettingsPlan,
        confirm_pruning: bool,
    ) -> Result<PreparedCandidate, SettingsError> {
        plan.authorize(self.source_sha256, confirm_pruning)?;
        Ok(self.prepare(|db| plan.apply(db))?)
    }
}

#[cfg(test)]
mod tests;
