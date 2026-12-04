//! 只读视图：分组树、条目列表、条目详情、显示与复制字段。
//! 此模块只构建可读投影。工作区负责核对来源、访问范围和会话。

use keepass::Database;
use keepass::db::{EntryRef, GroupId, Value};
use zeroize::Zeroizing;

use crate::session::OpenError;

/// 分组树节点。`entry_count` 只计本分组直接包含的条目。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct GroupNode {
    pub id: String,
    pub name: String,
    pub children: Vec<GroupNode>,
    pub entry_count: u32,
}

/// 字段。`protected` 为 true 时 `value` 为 None。
#[derive(Clone, PartialEq, Eq)]
pub struct FieldView {
    pub key: String,
    pub protected: bool,
    pub value: Option<String>,
}

/// 条目详情。时间为 UTC Unix 秒。
#[derive(Clone, PartialEq, Eq)]
pub struct EntryDetail {
    pub id: String,
    pub fields: Vec<FieldView>,
    pub tags: Vec<String>,
    /// 备注明文；受保护或不存在时为 None。
    pub notes: Option<String>,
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
        || name.eq_ignore_ascii_case("Keeplune.Type")
        || name.eq_ignore_ascii_case("Keeplune.Icon")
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
    fields.sort_by(|a, b| a.key.cmp(&b.key));
    EntryDetail {
        id: e.id().uuid().to_string(),
        fields,
        tags: e.tags.clone(),
        notes: plain(e.fields.get(keepass::db::fields::NOTES)),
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
        let names = ["kEePlUnE.tYpE", "KEEP LUNE", "kEePlUnE.iCoN"];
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
        for name in [names[0], names[2]] {
            assert!(!detail.fields.iter().any(|field| field.key == name));
            assert_eq!(field_text(&entry, name).err(), Some(OpenError::NoSuchItem));
        }
        assert!(detail.fields.iter().any(|field| field.key == names[1]));
    }
}
