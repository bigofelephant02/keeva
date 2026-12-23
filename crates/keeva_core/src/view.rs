//! 只读视图：分组树、条目列表、条目详情、显示与复制字段。
//! 此模块只构建可读投影。工作区负责核对来源、访问范围和会话。

use keepass::Database;
use keepass::db::{EntryRef, GroupId, Value};
use zeroize::Zeroizing;

use crate::session::OpenError;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RemoveMenuKind {
    MoveToRecycle,
    DeletePermanently,
}

impl RemoveMenuKind {
    pub(crate) fn from_state(in_trash: bool, recycle_enabled: bool) -> Self {
        if in_trash || !recycle_enabled {
            Self::DeletePermanently
        } else {
            Self::MoveToRecycle
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum EntryGlyphKind {
    Key,
    Note,
    Card,
    Identity,
    Terminal,
    Wifi,
}

pub(crate) fn entry_glyph(
    template: Option<crate::template::Template>,
    safe_note: bool,
    icon_id: Option<u32>,
) -> EntryGlyphKind {
    use crate::template::Template;
    if let Some(template) = template {
        return match template {
            Template::SecureNote => EntryGlyphKind::Note,
            Template::BankCard => EntryGlyphKind::Card,
            Template::Identity => EntryGlyphKind::Identity,
            Template::Server => EntryGlyphKind::Terminal,
            Template::Login => EntryGlyphKind::Key,
        };
    }
    if safe_note {
        return EntryGlyphKind::Note;
    }
    match icon_id {
        Some(3 | 18 | 23 | 29 | 30) => EntryGlyphKind::Terminal,
        Some(5 | 9 | 58) => EntryGlyphKind::Identity,
        Some(7 | 10 | 22 | 41 | 44 | 56) => EntryGlyphKind::Note,
        Some(37 | 66) => EntryGlyphKind::Card,
        Some(8 | 12 | 35) => EntryGlyphKind::Wifi,
        _ => EntryGlyphKind::Key,
    }
}

pub(crate) fn entry_tone_slot(raw_id: &str) -> u8 {
    let mut hash: u64 = 0;
    for unit in raw_id.encode_utf16() {
        hash = (hash * 31 + u64::from(unit)) & 0x7fff_ffff;
    }
    (hash % 3) as u8
}

/// 分组树节点。`entry_count` 只计本分组直接包含的条目。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct GroupNode {
    pub id: String,
    pub name: String,
    pub children: Vec<GroupNode>,
    pub entry_count: u32,
    pub remove_menu: RemoveMenuKind,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FieldRole {
    Title,
    Username,
    Password,
    Url,
    Notes,
    Custom,
}

impl FieldRole {
    pub fn from_name(name: &str) -> Self {
        use keepass::db::fields;
        match name {
            fields::TITLE => Self::Title,
            fields::USERNAME => Self::Username,
            fields::PASSWORD => Self::Password,
            fields::URL => Self::Url,
            fields::NOTES => Self::Notes,
            _ => Self::Custom,
        }
    }

    pub(crate) fn sort_rank(self) -> u8 {
        match self {
            Self::Title => 0,
            Self::Username => 1,
            Self::Password => 2,
            Self::Url => 3,
            Self::Custom => 4,
            Self::Notes => 5,
        }
    }
}

pub(crate) fn compare_field_names(a: &str, b: &str) -> std::cmp::Ordering {
    FieldRole::from_name(a)
        .sort_rank()
        .cmp(&FieldRole::from_name(b).sort_rank())
        .then_with(|| a.cmp(b))
}

pub(crate) fn is_group_in_recycle_bin(db: &Database, group_id: GroupId) -> bool {
    let Some(bin_id) = bin(db) else {
        return false;
    };
    let mut current = Some(group_id);
    while let Some(id) = current {
        if id == bin_id {
            return true;
        }
        current = db
            .group(id)
            .and_then(|group| group.parent().map(|parent| parent.id()));
    }
    false
}

/// 字段。`protected` 为 true 时 `value` 为 None。
#[derive(Clone, PartialEq, Eq)]
pub struct FieldView {
    pub key: String,
    pub protected: bool,
    pub value: Option<String>,
}

impl FieldView {
    pub fn role(&self) -> FieldRole {
        FieldRole::from_name(&self.key)
    }
}

/// 条目详情。时间为 UTC Unix 秒。
#[derive(Clone, PartialEq, Eq)]
pub struct EntryDetail {
    pub id: String,
    pub fields: Vec<FieldView>,
    pub tags: Vec<String>,
    /// 备注明文；受保护或不存在时为 None。
    pub notes: Option<String>,
    pub passkey: Option<crate::passkey::PasskeySummary>,
    pub totp_only: bool,
    pub created_at: Option<i64>,
    pub modified_at: Option<i64>,
}

impl std::fmt::Debug for FieldView {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("FieldView").finish_non_exhaustive()
    }
}

impl std::fmt::Debug for EntryDetail {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("EntryDetail")
            .field("field_count", &self.fields.len())
            .finish_non_exhaustive()
    }
}

pub(crate) fn bin(db: &Database) -> Option<GroupId> {
    db.meta
        .recyclebin_uuid
        .map(GroupId::from_uuid)
        .filter(|id| *id != db.root().id() && db.group(*id).is_some())
}

pub(crate) fn plain(value: Option<&Value<String>>) -> Option<String> {
    match value {
        Some(v) if !v.is_protected() => Some(v.get().clone()),
        _ => None,
    }
}

pub(crate) fn otp_config(name: &str) -> bool {
    let name = name.to_ascii_lowercase();
    matches!(
        name.as_str(),
        "otp"
            | "totp"
            | "otpseed"
            | "otp seed"
            | "totp seed"
            | "otp settings"
            | "totp settings"
            | "timeotp-secret"
            | "timeotp-secret-base32"
            | "timeotp-secret-hex"
            | "timeotp-secret-base64"
            | "timeotp-length"
            | "timeotp-period"
            | "timeotp-algorithm"
            | "hmacotp-secret"
            | "hmacotp-secret-hex"
            | "hmacotp-secret-base32"
            | "hmacotp-secret-base64"
            | "hmacotp-counter"
    )
}

pub(crate) fn reserved_field(name: &str) -> bool {
    otp_config(name)
        || crate::passkey::is_passkey_field(name)
        || name.eq_ignore_ascii_case("Keeva.Type")
        || name.eq_ignore_ascii_case("Keeva.Icon")
}

pub(crate) fn field_text(e: &EntryRef<'_>, key: &str) -> Result<Zeroizing<String>, OpenError> {
    if reserved_field(key) {
        return Err(OpenError::NoSuchItem);
    }
    e.fields
        .get(key)
        .map(|v| Zeroizing::new(v.get().clone()))
        .ok_or(OpenError::NoSuchItem)
}

pub(crate) fn entry_detail(e: &EntryRef<'_>) -> EntryDetail {
    let mut fields: Vec<FieldView> = e
        .fields
        .iter()
        .filter(|(k, _)| !reserved_field(k))
        .map(|(k, v)| FieldView {
            key: k.clone(),
            protected: v.is_protected() || k.eq_ignore_ascii_case("password"),
            value: if k.eq_ignore_ascii_case("password") {
                None
            } else {
                plain(Some(v))
            },
        })
        .collect();
    fields.sort_by(|a, b| compare_field_names(&a.key, &b.key));
    let template = crate::template::Template::from_entry(e);
    let has_valid_totp = e
        .fields
        .get("otp")
        .is_some_and(|v| crate::totp::accepts_configuration(v.get()));
    let has_other_data = e.fields.iter().any(|(k, v)| {
        if reserved_field(k)
            || k == keepass::db::fields::TITLE
            || k == keepass::db::fields::USERNAME
        {
            return false;
        }
        !v.get().trim().is_empty()
    });
    let has_attachments = e.attachments_named().next().is_some();
    let totp_only = matches!(template, None | Some(crate::template::Template::Login))
        && has_valid_totp
        && !has_other_data
        && !has_attachments;
    EntryDetail {
        id: e.id().uuid().to_string(),
        fields,
        tags: e.tags.clone(),
        notes: plain(e.fields.get(keepass::db::fields::NOTES)),
        passkey: crate::passkey::read_summary(e),
        totp_only,
        created_at: e.times.creation.map(|t| t.and_utc().timestamp()),
        modified_at: e.times.last_modification.map(|t| t.and_utc().timestamp()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use keepass::db::fields;

    #[test]
    fn detail_and_field_debug_omit_plaintext() {
        let mut db = Database::new();
        let id = {
            let mut root = db.root_mut();
            let mut entry = root.add_entry();
            entry.set_unprotected(fields::USERNAME, "synthetic-secret-field");
            entry.set_unprotected(fields::NOTES, "synthetic-secret-note");
            entry.tags.push("synthetic-secret-tag".into());
            entry.id()
        };
        let entry = db.entry(id).unwrap();
        let detail = entry_detail(&entry);
        assert!(!format!("{detail:?}").contains("synthetic-secret-"));
        assert!(!format!("{:?}", detail.fields[0]).contains("synthetic-secret-"));
    }

    #[test]
    fn internal_fields_cannot_be_listed_or_revealed_in_any_case() {
        let mut db = Database::new();
        let names = [
            "kEeVa.tYpE",
            "KEEVA FIELD",
            "kEeVa.iCoN",
            "kpex_passkey_private_key_pem",
            "KPEX_PASSKEY_RELYING_PARTY",
        ];
        let id = {
            let mut root = db.root_mut();
            let mut entry = root.add_entry();
            for name in names {
                entry.set_unprotected(name, "synthetic-fixture-value");
            }
            entry.id()
        };
        let entry = db.entry(id).unwrap();
        let detail = entry_detail(&entry);
        for name in [names[0], names[2], names[3], names[4]] {
            assert!(!detail.fields.iter().any(|field| field.key == name));
            assert_eq!(field_text(&entry, name).err(), Some(OpenError::NoSuchItem));
        }
        assert!(detail.fields.iter().any(|field| field.key == names[1]));
    }

    #[test]
    fn tone_slot_and_glyph_and_field_order_match_canonical_rules() {
        assert_eq!(entry_tone_slot("e-0"), 2);
        assert_eq!(entry_tone_slot("e-1"), 0);
        assert_eq!(entry_tone_slot("e-2"), 1);

        assert_eq!(
            entry_glyph(Some(crate::template::Template::BankCard), false, Some(0)),
            EntryGlyphKind::Card
        );
        assert_eq!(entry_glyph(None, true, Some(0)), EntryGlyphKind::Note);
        assert_eq!(entry_glyph(None, false, Some(18)), EntryGlyphKind::Terminal);
        assert_eq!(entry_glyph(None, false, Some(58)), EntryGlyphKind::Identity);
        assert_eq!(entry_glyph(None, false, Some(22)), EntryGlyphKind::Note);
        assert_eq!(entry_glyph(None, false, Some(37)), EntryGlyphKind::Card);
        assert_eq!(entry_glyph(None, false, Some(35)), EntryGlyphKind::Wifi);
        assert_eq!(entry_glyph(None, false, None), EntryGlyphKind::Key);

        let mut db = Database::new();
        let id = {
            let mut root = db.root_mut();
            let mut entry = root.add_entry();
            entry.set_unprotected(fields::NOTES, "n");
            entry.set_unprotected("Zeta", "z");
            entry.set_unprotected(fields::URL, "https://example.invalid");
            entry.set_protected(fields::PASSWORD, "p");
            entry.set_unprotected("Alpha", "a");
            entry.set_unprotected(fields::USERNAME, "u");
            entry.set_unprotected(fields::TITLE, "t");
            entry.id()
        };
        let entry = db.entry(id).unwrap();
        let detail = entry_detail(&entry);
        let roles: Vec<_> = detail.fields.iter().map(FieldView::role).collect();
        assert!(
            roles
                == [
                    FieldRole::Title,
                    FieldRole::Username,
                    FieldRole::Password,
                    FieldRole::Url,
                    FieldRole::Custom,
                    FieldRole::Custom,
                    FieldRole::Notes,
                ]
        );
        let custom_pos = detail
            .fields
            .iter()
            .position(|f| f.role() == FieldRole::Custom)
            .unwrap();
        assert!(detail.fields[custom_pos].key < detail.fields[custom_pos + 1].key);
    }
}
