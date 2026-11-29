//! Plans metadata changes against an authenticated, immutable KDBX source.
use keepass::db::{EntryId, Times};

use super::{CertifiedSource, PreparedCandidate, WriteError, history::HistoryLimits};

const MAX_NAME_BYTES: usize = 4096;

#[derive(Clone, Copy, Default)]
struct SettingsEdit<'a> {
    name: Option<&'a str>,
    history_max_items: Option<i64>,
    history_max_size: Option<i64>,
    recycle_enabled: Option<bool>,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
struct PruneImpact {
    entries: usize,
    versions: usize,
}

struct SettingsPlan<'a> {
    source_sha256: [u8; 32],
    name: Option<&'a str>,
    history_max_items: Option<isize>,
    history_max_size: Option<isize>,
    recycle_enabled: Option<bool>,
    prune: Vec<(EntryId, usize)>,
    impact: PruneImpact,
}

impl SettingsPlan<'_> {
    fn impact(&self) -> PruneImpact {
        self.impact
    }
}

#[derive(Debug, PartialEq, Eq)]
enum SettingsError {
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

impl CertifiedSource {
    fn plan_settings<'a>(&self, edit: SettingsEdit<'a>) -> Result<SettingsPlan<'a>, SettingsError> {
        if edit.name.is_some_and(|name| {
            name.trim().is_empty()
                || name.len() > MAX_NAME_BYTES
                || name.chars().any(char::is_control)
        }) {
            return Err(SettingsError::InvalidName);
        }

        let db = &self.database;
        let meta = &db.meta;
        let name = edit
            .name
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
            if target.tighter_than(&HistoryLimits::read(db)?) {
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

        Ok(SettingsPlan {
            source_sha256: self.source_sha256,
            name,
            history_max_items,
            history_max_size,
            recycle_enabled,
            prune,
            impact,
        })
    }

    fn prepare_settings(
        self,
        plan: &SettingsPlan<'_>,
        confirm_pruning: bool,
    ) -> Result<PreparedCandidate, SettingsError> {
        if self.source_sha256 != plan.source_sha256 {
            return Err(WriteError::SourceChanged.into());
        }
        if plan.impact().versions != 0 && !confirm_pruning {
            return Err(SettingsError::ConfirmationRequired);
        }
        Ok(self.prepare(|db| {
            for &(entry, count) in &plan.prune {
                if !db.prune_entry_history_oldest(entry, count) {
                    return Err(WriteError::Edit);
                }
            }
            let now = Some(Times::now());
            let meta = &mut db.meta;
            if let Some(name) = plan.name {
                meta.database_name = Some(name.to_owned());
                meta.database_name_changed = now;
            }
            if let Some(items) = plan.history_max_items {
                meta.history_max_items = Some(items);
            }
            if let Some(size) = plan.history_max_size {
                meta.history_max_size = Some(size);
            }
            if let Some(enabled) = plan.recycle_enabled {
                meta.recyclebin_enabled = Some(enabled);
                meta.recyclebin_changed = now;
            }
            meta.settings_changed = now;
            Ok(())
        })?)
    }
}

#[cfg(test)]
mod tests;
