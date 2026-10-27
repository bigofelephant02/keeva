//! Automatic backup retention policy, independent of file paths or platform IO.
//!
//! Manual backups never enter this selector. The caller supplies already
//! created encrypted backup points; this module returns the sequence numbers to
//! keep. Retention prioritises the newest high-risk protection point, the
//! newest overall point, recent daily points, then older weekly points, and
//! finally recency. It never keeps more than the configured limit.
use serde::Serialize;

pub const DEFAULT_LIMIT: usize = 12;
pub const MAX_LIMIT: usize = 100;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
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
}
