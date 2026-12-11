//! Pure import/export codec layer for CSV, Bitwarden JSON, and KDBX 4.x.
use std::fmt;

use keepass::Database;
use uuid::Uuid;
use zeroize::Zeroizing;

use crate::kdbx::{ReadError, writer::WriteError};

mod bitwarden;
mod csv;
mod kdbx_transfer;

pub use kdbx_transfer::{
    export_csv, export_kdbx4, is_kdbx_magic, parse_import_kdbx, preflight_import_kdbx,
};

pub const MAX_IMPORT_TEXT_BYTES: usize = 16 * 1024 * 1024;
pub const MAX_IMPORT_ENTRIES: usize = 20_000;
pub const MAX_IMPORT_GROUPS: usize = 2_000;
pub const MAX_IMPORT_DEPTH: usize = 32;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ImportFormat {
    Csv,
    BitwardenJson,
    Kdbx,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ImportSourceHint {
    Generic,
    KeePassXc,
    Bitwarden,
    OnePassword,
    Safari,
    Chrome,
    Firefox,
    Kdbx,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ExportFormat {
    Kdbx,
    Csv,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TransferError {
    UnrecognizedFormat,
    EmptySource,
    EncryptedJsonUnsupported,
    TooLarge,
    TooManyItems,
    Corrupted,
    NotUtf8,
    WrongPassword,
    InvalidKeyFile,
    UnsupportedVersion,
    ResourceLimit,
    EncodeFailed,
}

impl From<ReadError> for TransferError {
    fn from(error: ReadError) -> Self {
        match error {
            ReadError::TooLarge => Self::TooLarge,
            ReadError::PasswordTooLong | ReadError::ResourceLimit => Self::ResourceLimit,
            ReadError::NotKdbx => Self::UnrecognizedFormat,
            ReadError::UnsupportedVersion => Self::UnsupportedVersion,
            ReadError::WrongPassword => Self::WrongPassword,
            ReadError::InvalidKeyFile => Self::InvalidKeyFile,
            ReadError::Corrupted => Self::Corrupted,
        }
    }
}

#[derive(Clone, PartialEq, Eq)]
pub struct ImportedField {
    pub name: String,
    pub value: Zeroizing<String>,
    pub protected: bool,
}

impl fmt::Debug for ImportedField {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("ImportedField")
            .field("protected", &self.protected)
            .finish_non_exhaustive()
    }
}

#[derive(Clone, PartialEq, Eq)]
pub struct ImportedAttachment {
    pub name: String,
    pub bytes: Zeroizing<Vec<u8>>,
}

impl fmt::Debug for ImportedAttachment {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("ImportedAttachment")
            .field("byte_len", &self.bytes.len())
            .finish_non_exhaustive()
    }
}

#[derive(Clone, Default, PartialEq, Eq)]
pub struct ImportedEntry {
    pub title: String,
    pub username: String,
    pub password: Zeroizing<String>,
    pub url: String,
    pub notes: Zeroizing<String>,
    pub totp: Option<Zeroizing<String>>,
    pub tags: Vec<String>,
    pub fields: Vec<ImportedField>,
    pub attachments: Vec<ImportedAttachment>,
}

impl fmt::Debug for ImportedEntry {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("ImportedEntry")
            .field("field_count", &self.fields.len())
            .field("attachment_count", &self.attachments.len())
            .field("tag_count", &self.tags.len())
            .field("has_totp", &self.totp.is_some())
            .finish_non_exhaustive()
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct ImportedGroup {
    pub name: String,
    pub entries: Vec<ImportedEntry>,
    pub groups: Vec<ImportedGroup>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ParsedImport {
    pub format: ImportFormat,
    pub hint: ImportSourceHint,
    pub root_entries: Vec<ImportedEntry>,
    pub groups: Vec<ImportedGroup>,
    pub skipped_rows: usize,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ImportPreview {
    pub format: ImportFormat,
    pub hint: ImportSourceHint,
    pub entry_count: usize,
    pub group_count: usize,
    pub attachment_count: usize,
    pub skipped_rows: usize,
}

impl ParsedImport {
    pub fn entry_count(&self) -> usize {
        fn count_group(group: &ImportedGroup) -> usize {
            group.entries.len() + group.groups.iter().map(count_group).sum::<usize>()
        }
        self.root_entries.len() + self.groups.iter().map(count_group).sum::<usize>()
    }

    pub fn group_count(&self) -> usize {
        fn count_group(group: &ImportedGroup) -> usize {
            1 + group.groups.iter().map(count_group).sum::<usize>()
        }
        self.groups.iter().map(count_group).sum()
    }

    pub fn attachment_count(&self) -> usize {
        fn count_entries(entries: &[ImportedEntry]) -> usize {
            entries.iter().map(|entry| entry.attachments.len()).sum()
        }
        fn count_group(group: &ImportedGroup) -> usize {
            count_entries(&group.entries) + group.groups.iter().map(count_group).sum::<usize>()
        }
        count_entries(&self.root_entries) + self.groups.iter().map(count_group).sum::<usize>()
    }

    pub fn preview(&self) -> ImportPreview {
        ImportPreview {
            format: self.format,
            hint: self.hint,
            entry_count: self.entry_count(),
            group_count: self.group_count(),
            attachment_count: self.attachment_count(),
            skipped_rows: self.skipped_rows,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ImportPlan {
    pub target_group_name: String,
    pub parsed: ParsedImport,
}

impl ImportPlan {
    pub fn entry_count(&self) -> usize {
        self.parsed.entry_count()
    }

    pub fn group_count(&self) -> usize {
        self.parsed.group_count()
    }

    pub fn apply(&self, db: &mut Database) -> Result<Uuid, WriteError> {
        kdbx_transfer::apply_import_plan(self, db)
    }
}

pub fn parse_plaintext_import(
    bytes: &[u8],
    file_name: Option<&str>,
) -> Result<ParsedImport, TransferError> {
    if bytes.len() > MAX_IMPORT_TEXT_BYTES {
        return Err(TransferError::TooLarge);
    }
    let text = std::str::from_utf8(bytes).map_err(|_| TransferError::NotUtf8)?;
    let text = text.strip_prefix('\u{FEFF}').unwrap_or(text);
    let trimmed = text.trim();
    if trimmed.is_empty() {
        return Err(TransferError::EmptySource);
    }
    if trimmed.starts_with('{') {
        bitwarden::parse(trimmed)
    } else {
        csv::parse(text, file_name)
    }
}

pub fn format_utc_date(wall_ms: u64) -> String {
    let days = (wall_ms / 86_400_000) as i64;
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097) as u64;
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365;
    let y = (yoe as i64) + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = y + i64::from(m <= 2);
    format!("{y:04}-{m:02}-{d:02}")
}

pub fn unique_import_group_name(db: &Database, wall_ms: u64) -> String {
    let base = format!("导入 · {}", format_utc_date(wall_ms));
    let taken = |candidate: &str| db.root().groups().any(|group| group.name == candidate);
    if !taken(&base) {
        return base;
    }
    for n in 2usize.. {
        let candidate = format!("{base} ({n})");
        if !taken(&candidate) {
            return candidate;
        }
    }
    unreachable!("unbounded suffix search always finds a free name")
}

pub fn constant_time_eq_32(a: &[u8; 32], b: &[u8; 32]) -> bool {
    let mut diff = 0u8;
    for i in 0..32 {
        diff |= a[i] ^ b[i];
    }
    std::hint::black_box(diff) == 0
}

pub(super) struct GroupTreeBuilder {
    pub(super) root_entries: Vec<ImportedEntry>,
    pub(super) groups: Vec<ImportedGroup>,
    total_entries: usize,
    total_groups: usize,
}

impl GroupTreeBuilder {
    pub(super) fn new() -> Self {
        Self {
            root_entries: Vec::new(),
            groups: Vec::new(),
            total_entries: 0,
            total_groups: 0,
        }
    }

    pub(super) fn push(
        &mut self,
        group_path: Option<&str>,
        entry: ImportedEntry,
    ) -> Result<(), TransferError> {
        if self.total_entries >= MAX_IMPORT_ENTRIES {
            return Err(TransferError::TooManyItems);
        }
        let segments: Vec<&str> = group_path
            .unwrap_or_default()
            .split('/')
            .map(str::trim)
            .filter(|segment| !segment.is_empty())
            .collect();
        if segments.len() > MAX_IMPORT_DEPTH {
            return Err(TransferError::ResourceLimit);
        }
        if segments.is_empty() {
            self.root_entries.push(entry);
            self.total_entries += 1;
            return Ok(());
        }
        let mut current = &mut self.groups;
        let last_index = segments.len() - 1;
        for (idx, segment) in segments.into_iter().enumerate() {
            let pos = if let Some(pos) = current.iter().position(|group| group.name == segment) {
                pos
            } else {
                if self.total_groups >= MAX_IMPORT_GROUPS {
                    return Err(TransferError::TooManyItems);
                }
                self.total_groups += 1;
                current.push(ImportedGroup {
                    name: segment.to_owned(),
                    entries: Vec::new(),
                    groups: Vec::new(),
                });
                current.len() - 1
            };
            if idx == last_index {
                current[pos].entries.push(entry);
                self.total_entries += 1;
                return Ok(());
            }
            current = &mut current[pos].groups;
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn utc_date_formats_epoch_leap_days_and_century_boundaries() {
        assert_eq!(format_utc_date(0), "1970-01-01");
        // 2000-02-29 23:59:59.999 UTC (11016 days * 86400s + 86399s)
        assert_eq!(
            format_utc_date(11_016 * 86_400_000 + 86_399_999),
            "2000-02-29"
        );
        // 2024-02-29 (leap year)
        assert_eq!(format_utc_date(19_782 * 86_400_000), "2024-02-29");
        // 2100-03-01 (non-leap century year: 47541 days since 1970-01-01)
        assert_eq!(format_utc_date(47_541 * 86_400_000), "2100-03-01");
        // 2026-12-10
        assert_eq!(format_utc_date(20_797 * 86_400_000), "2026-12-10");
    }

    #[test]
    fn unique_import_group_name_disambiguates_direct_root_children_only() {
        let mut db = Database::new();
        let wall_ms = 20_797 * 86_400_000; // 2026-12-10
        assert_eq!(unique_import_group_name(&db, wall_ms), "导入 · 2026-12-10");

        // Nested child with the same name must not cause collision at root.
        {
            let mut root = db.root_mut();
            let mut parent = root.add_group();
            parent.name = "Other".to_owned();
            let mut nested = parent.add_group();
            nested.name = "导入 · 2026-12-10".to_owned();
        }
        assert_eq!(unique_import_group_name(&db, wall_ms), "导入 · 2026-12-10");

        // Direct root children collide and increment (2), (3).
        {
            let mut root = db.root_mut();
            let mut g1 = root.add_group();
            g1.name = "导入 · 2026-12-10".to_owned();
        }
        assert_eq!(
            unique_import_group_name(&db, wall_ms),
            "导入 · 2026-12-10 (2)"
        );
        {
            let mut root = db.root_mut();
            let mut g2 = root.add_group();
            g2.name = "导入 · 2026-12-10 (2)".to_owned();
        }
        assert_eq!(
            unique_import_group_name(&db, wall_ms),
            "导入 · 2026-12-10 (3)"
        );
    }

    #[test]
    fn constant_time_eq_32_compares_all_bytes() {
        let a = [0x5Au8; 32];
        assert!(constant_time_eq_32(&a, &[0x5Au8; 32]));
        for i in 0..32 {
            let mut b = a;
            b[i] ^= 1;
            assert!(!constant_time_eq_32(&a, &b));
        }
    }

    #[test]
    fn parsed_import_counts_and_preview_sum_recursively() {
        let entry_with_att = ImportedEntry {
            title: "e1".into(),
            attachments: vec![ImportedAttachment {
                name: "a.bin".into(),
                bytes: Zeroizing::new(vec![1, 2]),
            }],
            ..Default::default()
        };
        let parsed = ParsedImport {
            format: ImportFormat::Kdbx,
            hint: ImportSourceHint::Kdbx,
            root_entries: vec![entry_with_att.clone()],
            groups: vec![ImportedGroup {
                name: "G1".into(),
                entries: vec![ImportedEntry::default()],
                groups: vec![ImportedGroup {
                    name: "G2".into(),
                    entries: vec![entry_with_att],
                    groups: vec![],
                }],
            }],
            skipped_rows: 2,
        };
        assert_eq!(parsed.entry_count(), 3);
        assert_eq!(parsed.group_count(), 2);
        assert_eq!(parsed.attachment_count(), 2);
        assert_eq!(
            parsed.preview(),
            ImportPreview {
                format: ImportFormat::Kdbx,
                hint: ImportSourceHint::Kdbx,
                entry_count: 3,
                group_count: 2,
                attachment_count: 2,
                skipped_rows: 2,
            }
        );
    }

    #[test]
    fn debug_redacts_secrets_and_field_values() {
        let entry = ImportedEntry {
            title: "Synthetic Title".into(),
            username: "synthetic-user".into(),
            password: Zeroizing::new("SYNTHETIC_SECRET_PW".into()),
            url: "https://example.invalid".into(),
            notes: Zeroizing::new("SYNTHETIC_SECRET_NOTE".into()),
            totp: Some(Zeroizing::new("SYNTHETIC_SECRET_TOTP".into())),
            tags: vec!["tag".into()],
            fields: vec![ImportedField {
                name: "SecretKey".into(),
                value: Zeroizing::new("SYNTHETIC_CUSTOM_SECRET".into()),
                protected: true,
            }],
            attachments: vec![ImportedAttachment {
                name: "secret.txt".into(),
                bytes: Zeroizing::new(b"SYNTHETIC_ATT_BYTES".to_vec()),
            }],
        };
        let dbg = format!("{entry:?}");
        for leaked in [
            "SYNTHETIC_SECRET_PW",
            "SYNTHETIC_SECRET_NOTE",
            "SYNTHETIC_SECRET_TOTP",
            "SYNTHETIC_CUSTOM_SECRET",
            "SYNTHETIC_ATT_BYTES",
        ] {
            assert!(!dbg.contains(leaked));
        }
    }

    #[test]
    fn plaintext_import_enforces_size_utf8_and_empty_checks() {
        let huge = vec![b'a'; MAX_IMPORT_TEXT_BYTES + 1];
        assert_eq!(
            parse_plaintext_import(&huge, None).err(),
            Some(TransferError::TooLarge)
        );
        assert_eq!(
            parse_plaintext_import(&[0xFF, 0xFE, 0x00], None).err(),
            Some(TransferError::NotUtf8)
        );
        assert_eq!(
            parse_plaintext_import(b"\xEF\xBB\xBF   \r\n\t ", None).err(),
            Some(TransferError::EmptySource)
        );
    }
}
