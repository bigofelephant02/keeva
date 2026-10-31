//! Automatic backup retention policy, independent of file paths or platform IO.
//!
//! Manual backups never enter this selector. The caller supplies already
//! created encrypted backup points; this module returns the sequence numbers to
//! keep. Retention prioritises the newest high-risk protection point, the
//! newest overall point, recent daily points, then older weekly points, and
//! finally recency. It never keeps more than the configured limit.
use crate::CoreError;
use serde::{Deserialize, Serialize};

pub const DEFAULT_LIMIT: usize = 12;
pub const MAX_LIMIT: usize = 100;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum BackupKind {
    Automatic,
    HighRisk,
    Manual,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct BackupPoint {
    pub sequence: u64,
    pub unix_seconds: u64,
    pub kind: BackupKind,
}

/// Return the sequence numbers to retain, newest-first priority resolved by
/// `rank`. Manual points and zero limits are excluded.
pub fn rotation_keep(points: &[BackupPoint], limit: usize, now: u64) -> Vec<u64> {
    let limit = limit.min(MAX_LIMIT);
    if limit == 0 {
        return Vec::new();
    }
    let mut candidates: Vec<BackupPoint> = points
        .iter()
        .copied()
        .filter(|point| point.kind != BackupKind::Manual)
        .collect();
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

/// Persisted automatic-backup metadata. Manual backups are never stored here.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct BackupIndex {
    version: u8,
    vault_id: String,
    limit: usize,
    entries: Vec<BackupDescriptor>,
}

impl BackupIndex {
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
            || descriptor.kind == BackupKind::Manual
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

    pub fn prune(&mut self, now: u64) -> Vec<BackupDescriptor> {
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
            if entry.vault_id != index.vault_id
                || entry.kind == BackupKind::Manual
                || !sequences.insert(entry.sequence)
            {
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
            BackupKind::Manual => 'm',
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
    fn zero_limit_and_manual_backups_are_never_retained() {
        let points = [
            automatic(1, 10),
            BackupPoint {
                sequence: 2,
                unix_seconds: 11 * 86_400,
                kind: BackupKind::Manual,
            },
        ];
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
        assert!(
            index
                .add(BackupDescriptor {
                    vault_id: "0123456789abcdef".into(),
                    unix_seconds: 3,
                    kind: BackupKind::Manual,
                    sequence: 3,
                })
                .is_err()
        );
        assert!(BackupIndex::decode(b"not json").is_err());
        let tampered = br#"{"version":1,"vault_id":"0123456789abcdef","limit":12,"entries":[{"vault_id":"0123456789abcdef","unix_seconds":1,"kind":"Automatic","sequence":1},{"vault_id":"0123456789abcdef","unix_seconds":1,"kind":"Automatic","sequence":1}]}"#;
        assert!(BackupIndex::decode(tampered).is_err());
    }
}

/// Source identity for read-only backup capabilities. Platform paths and writer
/// handles never enter this witness.
#[derive(Clone, Copy, PartialEq, Eq)]
pub struct BackupReadWitness {
    pub generation: u64,
    pub source_epoch: u64,
}
pub struct BackupVerification {
    pub name: Option<String>,
    pub total: u64,
}
impl crate::CoreHost {
    pub fn backup_read_witness(
        &self,
        source: u64,
        session: Option<crate::SessionToken>,
    ) -> Result<BackupReadWitness, CoreError> {
        let state = self.state()?;
        let registered = state.sources.get(&source).ok_or(CoreError::InvalidHandle)?;
        if !registered.has_snapshot || registered.pending.is_some() {
            return Err(CoreError::Conflict);
        }
        if let Some(token) = session {
            let current = state
                .sessions
                .get(&token.handle)
                .ok_or(CoreError::InvalidHandle)?;
            if current.epoch != token.epoch {
                return Err(CoreError::StaleEpoch);
            }
            if current.document.is_none() {
                return Err(CoreError::Locked);
            }
            if current.source != Some(source) {
                return Err(CoreError::InvalidHandle);
            }
        }
        if session.is_none()
            && state
                .sessions
                .values()
                .any(|current| current.source == Some(source) && current.document.is_some())
        {
            return Err(CoreError::Conflict);
        }
        Ok(BackupReadWitness {
            generation: state.generation,
            source_epoch: registered.epoch,
        })
    }
    /// Transient authenticated summary under this host's existing unlock budget;
    /// no second host/session or decrypted state is published.
    pub fn verify_backup_snapshot(
        &self,
        codec: &dyn crate::VaultCodec,
        encrypted: &[u8],
        credentials: crate::UnlockCredentials<'_>,
    ) -> Result<BackupVerification, CoreError> {
        if encrypted.len() > crate::storage::MAX_SNAPSHOT_BYTES {
            return Err(CoreError::ResourceLimit);
        }
        let permit = self.begin_unlock()?;
        let outcome = (|| {
            let model = codec.unlock_with_credentials(encrypted, credentials)?;
            let name = model.vault_name().filter(|name| !name.trim().is_empty());
            if name.is_some_and(|name| name.len() > 4096) {
                return Err(CoreError::ResourceLimit);
            }
            let total = model.page(0, 1)?.0;
            Ok(BackupVerification {
                name: name.map(str::to_owned),
                total,
            })
        })();
        if self.state()?.generation != permit.generation {
            return Err(CoreError::StaleEpoch);
        }
        outcome
    }
}
