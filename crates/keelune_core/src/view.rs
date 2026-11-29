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
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FieldView {
    pub key: String,
    pub protected: bool,
    pub value: Option<String>,
}

/// 条目详情。时间为 UTC Unix 秒。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct EntryDetail {
    pub id: String,
    pub fields: Vec<FieldView>,
    pub tags: Vec<String>,
    /// 备注明文；受保护或不存在时为 None。
    pub notes: Option<String>,
    pub created_at: Option<i64>,
    pub modified_at: Option<i64>,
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

pub(crate) fn field_text(e: &EntryRef<'_>, key: &str) -> Result<Zeroizing<String>, OpenError> {
    if otp_config(key) || key == "Keeplune.Type" {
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
        .filter(|(k, _)| !otp_config(k) && k.as_str() != "Keeplune.Type")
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
