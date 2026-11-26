//! Automatic backup retention policy, independent of file paths or platform IO.
//!
//! The caller supplies encrypted backup points and receives the sequence
//! numbers to keep. Retention prioritises the newest high-risk protection point, the
//! newest overall point, recent daily points, then older weekly points, and
//! finally recency. It never keeps more than the configured limit.
pub mod workflow;

use crate::CoreError;
use serde::{Deserialize, Serialize};

pub const MAX_LIMIT: usize = 100;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum BackupKind {
    Automatic,
    HighRisk,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct BackupPoint {
    pub sequence: u64,
    pub unix_seconds: u64,
    pub kind: BackupKind,
}

/// Return the sequence numbers to retain, newest-first priority resolved by
/// `rank`. A zero limit retains no points.
pub fn rotation_keep(points: &[BackupPoint], limit: usize, now: u64) -> Vec<u64> {
    let limit = limit.min(MAX_LIMIT);
    if limit == 0 {
        return Vec::new();
    }
    let mut candidates = points.to_vec();
    candidates.sort_unstable_by_key(|point| (point.unix_seconds, point.sequence));
    if candidates.is_empty() {
        return Vec::new();
    }
    let now_day = now / 86_400;
    let mut selected = Vec::with_capacity(limit);
    let mut seen = std::collections::BTreeSet::new();
    let mut push = |point: BackupPoint| {
        if selected.len() < limit && seen.insert(point.sequence) {
            selected.push(point.sequence);
        }
    };
    // The newest high-risk point is the protection point for the operation that
    // just happened and must survive the rotation even when it is the oldest.
    if let Some(point) = candidates
        .iter()
        .rev()
        .find(|point| point.kind == BackupKind::HighRisk)
    {
        push(*point);
    }
    // Always retain the newest point, regardless of kind.
    push(*candidates.last().expect("nonempty"));
    // Recent daily points: newest per UTC day within the last seven days.
    let mut daily_seen = std::collections::BTreeSet::new();
    for point in candidates.iter().rev() {
        let day = point.unix_seconds / 86_400;
        if day <= now_day && now_day - day < 7 && daily_seen.insert(day) {
            push(*point);
        }
    }
    // Older weekly points: newest per seven-day epoch bucket.
    let mut weekly_seen = std::collections::BTreeSet::new();
    for point in candidates.iter().rev() {
        let day = point.unix_seconds / 86_400;
        if day <= now_day && now_day - day >= 7 && weekly_seen.insert(day / 7) {
            push(*point);
        }
    }
    // Fill remaining slots by recency.
    for point in candidates.iter().rev() {
        push(*point);
    }
    selected
}

pub const MAX_BACKUP_NAME_BYTES: usize = 180;
pub const MAX_INDEX_BYTES: usize = 64 * 1024;

/// Persisted metadata for automatic and high-risk backup points.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BackupIndex {
    version: u8,
    vault_id: String,
    limit: usize,
    entries: Vec<BackupDescriptor>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BackupPlanError {
    Capacity,
    InvalidDescriptor,
}

impl BackupIndex {
    pub fn reopen(
        bytes: &[u8],
        vault_id: &str,
        limit: usize,
        legacy: bool,
    ) -> Result<Self, CoreError> {
        let stored = Self::decode(bytes)?;
        Self::new(stored.vault_id(), stored.limit())?;
        let mut current = Self::new(vault_id, limit)?;
        if stored.vault_id() == vault_id {
            for descriptor in stored.entries {
                current.add(descriptor)?;
            }
        } else if !legacy {
            return Err(CoreError::InvalidArgument);
        }
        Ok(current)
    }
    pub fn next_descriptor(
        &self,
        kind: BackupKind,
        now: u64,
    ) -> Result<BackupDescriptor, CoreError> {
        let sequence = self
            .entries
            .iter()
            .map(|entry| entry.sequence)
            .max()
            .unwrap_or(0)
            .checked_add(1)
            .ok_or(CoreError::ResourceLimit)?;
        Ok(BackupDescriptor {
            vault_id: self.vault_id.clone(),
            unix_seconds: now,
            kind,
            sequence,
        })
    }
    fn latest_snapshot_on_utc_day(&self, now: u64) -> Option<&BackupDescriptor> {
        self.entries()
            .iter()
            .filter(|entry| entry.unix_seconds / 86_400 == now / 86_400)
            .max_by_key(|entry| (entry.unix_seconds, entry.sequence))
    }

    pub fn reusable_snapshot(&self, kind: BackupKind, now: u64) -> Option<&BackupDescriptor> {
        if kind == BackupKind::Automatic {
            self.latest_snapshot_on_utc_day(now)
        } else {
            None
        }
    }

    /// Updates the proposed index and returns the old points that may be
    /// retired only after the caller publishes that index.
    pub fn plan_snapshot(
        &mut self,
        descriptor: &BackupDescriptor,
        require_retained: bool,
    ) -> Result<Vec<BackupDescriptor>, BackupPlanError> {
        use BackupPlanError::*;
        let now = descriptor.unix_seconds;
        if require_retained
            && descriptor.kind == BackupKind::Automatic
            && !self.retains_candidate(descriptor, now)
        {
            return Err(Capacity);
        }
        self.add(descriptor.clone())
            .map_err(|_| InvalidDescriptor)?;
        if descriptor.kind == BackupKind::HighRisk {
            self.prune_with_new_high_risk(descriptor, now)
                .map_err(|_| InvalidDescriptor)
        } else {
            Ok(self.prune(now))
        }
    }

    pub fn new(vault_id: &str, limit: usize) -> Result<Self, CoreError> {
        let probe = BackupDescriptor {
            vault_id: vault_id.to_owned(),
            unix_seconds: 0,
            kind: BackupKind::Automatic,
            sequence: 0,
        };
        probe.file_name()?;
        Ok(Self {
            version: 1,
            vault_id: vault_id.to_owned(),
            limit: limit.min(MAX_LIMIT),
            entries: Vec::new(),
        })
    }

    pub fn add(&mut self, descriptor: BackupDescriptor) -> Result<(), CoreError> {
        if descriptor.vault_id != self.vault_id
            || self
                .entries
                .iter()
                .any(|entry| entry.sequence == descriptor.sequence)
        {
            return Err(CoreError::InvalidArgument);
        }
        descriptor.file_name()?;
        self.entries.push(descriptor);
        self.entries
            .sort_unstable_by_key(|entry| (entry.unix_seconds, entry.sequence));
        Ok(())
    }

    fn retains_candidate(&self, candidate: &BackupDescriptor, now: u64) -> bool {
        let points: Vec<_> = self
            .entries
            .iter()
            .chain(std::iter::once(candidate))
            .map(|entry| BackupPoint {
                sequence: entry.sequence,
                unix_seconds: entry.unix_seconds,
                kind: entry.kind,
            })
            .collect();
        rotation_keep(&points, self.limit, now).contains(&candidate.sequence)
    }

    fn prune_with_new_high_risk(
        &mut self,
        required: &BackupDescriptor,
        now: u64,
    ) -> Result<Vec<BackupDescriptor>, CoreError> {
        let points: Vec<_> = self
            .entries()
            .iter()
            .map(|entry| BackupPoint {
                sequence: entry.sequence,
                unix_seconds: entry.unix_seconds,
                kind: entry.kind,
            })
            .collect();
        let mut keep = rotation_keep(&points, self.limit(), now);
        if !keep.contains(&required.sequence) {
            if keep.len() >= self.limit() {
                keep.pop();
            }
            keep.push(required.sequence);
        }
        let mut retained = BackupIndex::new(self.vault_id(), self.limit())?;
        let mut removed = Vec::new();
        for entry in self.entries() {
            if keep.contains(&entry.sequence) {
                retained.add(entry.clone())?;
            } else {
                removed.push(entry.clone());
            }
        }
        *self = retained;
        Ok(removed)
    }

    fn prune(&mut self, now: u64) -> Vec<BackupDescriptor> {
        let points: Vec<_> = self
            .entries
            .iter()
            .map(|entry| BackupPoint {
                sequence: entry.sequence,
                unix_seconds: entry.unix_seconds,
                kind: entry.kind,
            })
            .collect();
        let keep: std::collections::BTreeSet<_> = rotation_keep(&points, self.limit, now)
            .into_iter()
            .collect();
        let mut removed = Vec::new();
        self.entries.retain(|entry| {
            if keep.contains(&entry.sequence) {
                true
            } else {
                removed.push(entry.clone());
                false
            }
        });
        removed
    }

    pub fn entries(&self) -> &[BackupDescriptor] {
        &self.entries
    }

    pub fn vault_id(&self) -> &str {
        &self.vault_id
    }

    pub fn limit(&self) -> usize {
        self.limit
    }

    pub fn encode(&self) -> Result<Vec<u8>, CoreError> {
        let bytes = serde_json::to_vec(self).map_err(|_| CoreError::Internal)?;
        if bytes.len() > MAX_INDEX_BYTES {
            return Err(CoreError::ResourceLimit);
        }
        Ok(bytes)
    }

    pub fn decode(bytes: &[u8]) -> Result<Self, CoreError> {
        if bytes.len() > MAX_INDEX_BYTES {
            return Err(CoreError::ResourceLimit);
        }
        let index: Self = serde_json::from_slice(bytes).map_err(|_| CoreError::InvalidDatabase)?;
        if index.version != 1 || index.limit > MAX_LIMIT || index.entries.len() > 1024 {
            return Err(CoreError::InvalidDatabase);
        }
        let mut sequences = std::collections::BTreeSet::new();
        for entry in &index.entries {
            if entry.vault_id != index.vault_id || !sequences.insert(entry.sequence) {
                return Err(CoreError::InvalidDatabase);
            }
            entry.file_name()?;
        }
        Ok(index)
    }
}

/// Stable, path-free metadata for an automatic backup file. `vault_id` is a
/// short lowercase hex identity chosen by the storage layer; it is not a path.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BackupDescriptor {
    pub vault_id: String,
    pub unix_seconds: u64,
    pub kind: BackupKind,
    pub sequence: u64,
}

impl BackupDescriptor {
    pub fn file_name(&self) -> Result<String, CoreError> {
        if self.vault_id.len() != 16
            || !self
                .vault_id
                .bytes()
                .all(|byte| byte.is_ascii_hexdigit() && !byte.is_ascii_uppercase())
            || self.unix_seconds > i64::MAX as u64
            || self.sequence > i64::MAX as u64
        {
            return Err(CoreError::InvalidArgument);
        }
        let kind = match self.kind {
            BackupKind::Automatic => 'a',
            BackupKind::HighRisk => 'h',
        };
        let name = format!(
            "keeplune-backup-{}-{}-{}-{}.kdbx",
            self.vault_id, self.unix_seconds, kind, self.sequence
        );
        if name.len() > MAX_BACKUP_NAME_BYTES {
            return Err(CoreError::ResourceLimit);
        }
        Ok(name)
    }
}

/// Parse only the canonical automatic/high-risk names produced by
/// `BackupDescriptor::file_name`. Manual names are rejected from automatic
/// rotation.
pub fn parse_backup_name(name: &str) -> Result<BackupDescriptor, CoreError> {
    if name.len() > MAX_BACKUP_NAME_BYTES || name.contains('/') || name.contains('\\') {
        return Err(CoreError::InvalidArgument);
    }
    let rest = name
        .strip_prefix("keeplune-backup-")
        .and_then(|value| value.strip_suffix(".kdbx"))
        .ok_or(CoreError::InvalidArgument)?;
    let mut parts = rest.split('-');
    let vault_id = parts.next().ok_or(CoreError::InvalidArgument)?;
    let unix_seconds = parts
        .next()
        .ok_or(CoreError::InvalidArgument)?
        .parse()
        .map_err(|_| CoreError::InvalidArgument)?;
    let kind = match parts.next().ok_or(CoreError::InvalidArgument)? {
        "a" => BackupKind::Automatic,
        "h" => BackupKind::HighRisk,
        _ => return Err(CoreError::InvalidArgument),
    };
    let sequence = parts
        .next()
        .ok_or(CoreError::InvalidArgument)?
        .parse()
        .map_err(|_| CoreError::InvalidArgument)?;
    if parts.next().is_some() {
        return Err(CoreError::InvalidArgument);
    }
    let descriptor = BackupDescriptor {
        vault_id: vault_id.to_owned(),
        unix_seconds,
        kind,
        sequence,
    };
    if descriptor.file_name()? != name {
        return Err(CoreError::InvalidArgument);
    }
    Ok(descriptor)
}

/// True when the first automatic snapshot for the current UTC day has not been
/// taken yet. A future or missing timestamp is treated as due.
pub fn daily_snapshot_due(last_snapshot: Option<u64>, now: u64) -> bool {
    last_snapshot.is_none_or(|last| last > now || last / 86_400 != now / 86_400)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn automatic(sequence: u64, day: u64) -> BackupPoint {
        BackupPoint {
            sequence,
            unix_seconds: day * 86_400,
            kind: BackupKind::Automatic,
        }
    }

    #[test]
    fn zero_limit_retains_no_backups() {
        let points = [automatic(1, 10)];
        assert!(rotation_keep(&points, 0, 12 * 86_400).is_empty());
        assert_eq!(rotation_keep(&points, 12, 12 * 86_400), vec![1]);
    }

    #[test]
    fn newest_high_risk_and_newest_point_survive_a_full_limit() {
        let mut points: Vec<_> = (0..30).map(|day| automatic(day, day)).collect();
        points.push(BackupPoint {
            sequence: 100,
            unix_seconds: 3 * 86_400,
            kind: BackupKind::HighRisk,
        });
        let keep = rotation_keep(&points, 12, 30 * 86_400);
        assert_eq!(keep.len(), 12);
        assert!(keep.contains(&100), "newest high-risk point must survive");
        assert!(keep.contains(&29), "newest point must survive");
        assert!(!keep.contains(&0), "oldest point should rotate out");
        let mut unique = keep.clone();
        unique.sort_unstable();
        unique.dedup();
        assert_eq!(unique.len(), keep.len());
    }

    #[test]
    fn retention_spreads_recent_daily_and_older_weekly_points() {
        let points: Vec<_> = (0..60).map(|day| automatic(day, day)).collect();
        let keep = rotation_keep(&points, 12, 60 * 86_400);
        // Newest daily points cover the recent week.
        for day in 54..60 {
            assert!(keep.contains(&day), "missing recent daily point {day}");
        }
        // Older points are weekly representatives, not the last twelve writes.
        assert!(keep.iter().any(|sequence| *sequence < 40));
        assert!(keep.len() <= 12);
    }

    #[test]
    fn high_risk_point_is_not_dropped_when_limit_is_one() {
        let points = [
            BackupPoint {
                sequence: 7,
                unix_seconds: 86_400,
                kind: BackupKind::HighRisk,
            },
            automatic(8, 2),
            automatic(9, 3),
        ];
        assert_eq!(rotation_keep(&points, 1, 4 * 86_400), vec![7]);
    }

    #[test]
    fn backup_names_roundtrip_and_reject_paths_or_manual_names() {
        let descriptor = BackupDescriptor {
            vault_id: "0123456789abcdef".into(),
            unix_seconds: 1_700_000_000,
            kind: BackupKind::HighRisk,
            sequence: 42,
        };
        let name = descriptor.file_name().unwrap();
        assert!(name.starts_with("keeplune-backup-0123456789abcdef-"));
        assert_eq!(parse_backup_name(&name).unwrap(), descriptor);
        assert!(parse_backup_name("keeplune-backup-0123456789abcdef-1700000000-m-1.kdbx").is_err());
        assert!(
            parse_backup_name("../keeplune-backup-0123456789abcdef-1700000000-a-1.kdbx").is_err()
        );
        assert!(parse_backup_name("keeplune-backup-0123456789ABCDEF-1700000000-a-1.kdbx").is_err());
        assert!(
            parse_backup_name("keeplune-backup-0123456789abcdef-1700000000-a-1.kdbx.extra")
                .is_err()
        );
    }

    #[test]
    fn daily_snapshot_is_due_once_per_utc_day() {
        let day = 20_000 * 86_400;
        assert!(daily_snapshot_due(None, day + 10));
        assert!(daily_snapshot_due(Some(day - 1), day + 10));
        assert!(!daily_snapshot_due(Some(day + 1), day + 10));
        assert!(daily_snapshot_due(Some(day + 20), day + 10));
        assert!(daily_snapshot_due(Some(day), day + 86_400));
    }

    #[test]
    fn index_roundtrips_prunes_and_keeps_high_risk() {
        let mut index = BackupIndex::new("0123456789abcdef", 4).unwrap();
        for day in 0..10 {
            index
                .add(BackupDescriptor {
                    vault_id: "0123456789abcdef".into(),
                    unix_seconds: day * 86_400,
                    kind: BackupKind::Automatic,
                    sequence: day,
                })
                .unwrap();
        }
        index
            .add(BackupDescriptor {
                vault_id: "0123456789abcdef".into(),
                unix_seconds: 3 * 86_400,
                kind: BackupKind::HighRisk,
                sequence: 99,
            })
            .unwrap();
        let encoded = index.encode().unwrap();
        let mut decoded = BackupIndex::decode(&encoded).unwrap();
        let removed = decoded.prune(10 * 86_400);
        assert!(!removed.is_empty());
        assert!(decoded.entries().iter().any(|entry| entry.sequence == 99));
        assert!(decoded.entries().len() <= 4);
    }

    #[test]
    fn common_plan_controls_daily_reuse_and_preserves_a_new_high_risk_point() {
        let mut index = BackupIndex::new("0123456789abcdef", 1).unwrap();
        let automatic = index.next_descriptor(BackupKind::Automatic, 1).unwrap();
        assert!(index.plan_snapshot(&automatic, true).unwrap().is_empty());
        assert_eq!(
            index.reusable_snapshot(BackupKind::Automatic, 2),
            Some(&automatic)
        );
        assert_eq!(index.reusable_snapshot(BackupKind::HighRisk, 2), None);
        let risky = index.next_descriptor(BackupKind::HighRisk, 2).unwrap();
        assert_eq!(index.plan_snapshot(&risky, true).unwrap(), [automatic]);
        assert_eq!(index.entries(), &[risky]);

        let mut disabled = BackupIndex::new("0123456789abcdef", 0).unwrap();
        let point = disabled.next_descriptor(BackupKind::Automatic, 1).unwrap();
        assert_eq!(
            disabled.plan_snapshot(&point, true),
            Err(BackupPlanError::Capacity)
        );
        assert!(disabled.entries().is_empty());
    }

    #[test]
    fn index_rejects_manual_duplicate_mismatched_or_tampered_entries() {
        let mut index = BackupIndex::new("0123456789abcdef", 12).unwrap();
        let automatic = BackupDescriptor {
            vault_id: "0123456789abcdef".into(),
            unix_seconds: 1,
            kind: BackupKind::Automatic,
            sequence: 1,
        };
        index.add(automatic.clone()).unwrap();
        assert!(index.add(automatic).is_err());
        assert!(
            index
                .add(BackupDescriptor {
                    vault_id: "fedcba9876543210".into(),
                    unix_seconds: 2,
                    kind: BackupKind::Automatic,
                    sequence: 2,
                })
                .is_err()
        );
        let manual = br#"{"version":1,"vault_id":"0123456789abcdef","limit":12,"entries":[{"vault_id":"0123456789abcdef","unix_seconds":3,"kind":"Manual","sequence":3}]}"#;
        assert!(BackupIndex::decode(manual).is_err());
        assert!(BackupIndex::decode(b"not json").is_err());
        let tampered = br#"{"version":1,"vault_id":"0123456789abcdef","limit":12,"entries":[{"vault_id":"0123456789abcdef","unix_seconds":1,"kind":"Automatic","sequence":1},{"vault_id":"0123456789abcdef","unix_seconds":1,"kind":"Automatic","sequence":1}]}"#;
        assert!(BackupIndex::decode(tampered).is_err());
    }
}
