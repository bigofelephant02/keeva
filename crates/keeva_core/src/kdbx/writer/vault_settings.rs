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
        if !db.prune_entries_history_oldest(&self.prune) {
            return Err(WriteError::Edit);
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

const BYTES_PER_MIB: u128 = 1024 * 1024;

/// Formats a byte-count history limit as a compact MiB decimal string.
pub fn format_history_size_mib(bytes: i64) -> String {
    if bytes <= 0 {
        return String::new();
    }
    let bytes = bytes as u128;
    let whole = bytes / BYTES_PER_MIB;
    let remainder = bytes % BYTES_PER_MIB;
    if remainder == 0 {
        return whole.to_string();
    }
    // 2^20 in the denominator always yields a terminating base-10 fraction of <= 20 digits.
    let fraction = remainder * 5u128.pow(20);
    let formatted = format!("{fraction:020}");
    let trimmed = formatted.trim_end_matches('0');
    format!("{whole}.{trimmed}")
}

/// Parses a user-entered MiB decimal or scientific-notation limit into rounded bytes (`1..=i64::MAX`).
pub fn parse_history_size_mib(input: &str) -> Option<i64> {
    parse_history_size_mib_inner(input).ok()
}

fn parse_history_size_mib_inner(input: &str) -> Result<i64, SettingsError> {
    let text = input.trim().strip_prefix('+').unwrap_or(input.trim());
    let (mantissa, exponent_str) = match text.split_once(['e', 'E']) {
        Some((m, e)) => (m, Some(e)),
        None => (text, None),
    };
    let (whole, fraction) = match mantissa.split_once('.') {
        Some((w, f)) => (w, f),
        None => (mantissa, ""),
    };
    if (whole.is_empty() && fraction.is_empty())
        || !whole.bytes().all(|b| b.is_ascii_digit())
        || !fraction.bytes().all(|b| b.is_ascii_digit())
    {
        return Err(SettingsError::InvalidHistoryLimit);
    }
    let exponent: i64 = match exponent_str {
        Some(raw) if !raw.is_empty() => raw
            .parse::<i64>()
            .map_err(|_| SettingsError::InvalidHistoryLimit)?,
        Some(_) => return Err(SettingsError::InvalidHistoryLimit),
        None => 0,
    };
    let combined = format!("{whole}{fraction}");
    let digits = combined.trim_start_matches('0');
    if digits.is_empty() {
        return Err(SettingsError::InvalidHistoryLimit);
    }
    let position = (digits.len() as i64)
        .checked_sub(fraction.len() as i64)
        .and_then(|v| v.checked_add(exponent))
        .ok_or(SettingsError::InvalidHistoryLimit)?;
    // Less than half a byte rounds to zero; >10^13 MiB exceeds i64::MAX bytes.
    if !(-6..=13).contains(&position) {
        return Err(SettingsError::InvalidHistoryLimit);
    }
    let head = if digits.len() > 24 {
        &digits[..24]
    } else {
        digits
    };
    let scale = (head.len() as i64) - position;
    let value: u128 = head
        .parse()
        .map_err(|_| SettingsError::InvalidHistoryLimit)?;
    let bytes = value * BYTES_PER_MIB;
    let rounded = if scale > 0 {
        let divisor = 10u128.pow(scale as u32);
        let q = bytes / divisor;
        let rem = bytes % divisor;
        let half = divisor / 2;
        if rem >= half { q + 1 } else { q }
    } else {
        bytes * 10u128.pow((-scale) as u32)
    };
    i64::try_from(rounded)
        .ok()
        .filter(|n| *n >= 1)
        .ok_or(SettingsError::InvalidHistoryLimit)
}

/// Formats a positive history item-count limit, or empty when unset/disabled/non-positive.
pub fn format_history_count(count: i64) -> String {
    if count <= 0 {
        return String::new();
    }
    count.to_string()
}

/// Parses a user-entered positive integer history item-count limit (`1..=i64::MAX`).
pub fn parse_history_count(input: &str) -> Option<i64> {
    let trimmed = input.trim();
    let digits = trimmed.strip_prefix('+').unwrap_or(trimmed);
    if digits.is_empty() || !digits.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    digits.parse::<i64>().ok().filter(|n| *n >= 1)
}

#[cfg(test)]
mod tests;
