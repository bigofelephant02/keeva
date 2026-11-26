//! 浏览接口与最近列表接口。只暴露 facade 自有的视图类型。

use std::path::PathBuf;
use std::sync::OnceLock;

use keelune_core::{EntryDetail, EntrySummary, GroupNode, RecentVault, RecentVaults};

use super::session::{OpenErrorView, ReplyView, core};

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct GroupNodeView {
    pub id: String,
    pub name: String,
    pub children: Vec<GroupNodeView>,
    pub entry_count: u32,
}

impl From<GroupNode> for GroupNodeView {
    fn from(g: GroupNode) -> Self {
        Self {
            id: g.id,
            name: g.name,
            children: g.children.into_iter().map(Into::into).collect(),
            entry_count: g.entry_count,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct EntrySummaryView {
    pub id: String,
    pub title: Option<String>,
    pub username: Option<String>,
    pub url: Option<String>,
}

impl From<EntrySummary> for EntrySummaryView {
    fn from(e: EntrySummary) -> Self {
        Self {
            id: e.id,
            title: e.title,
            username: e.username,
            url: e.url,
        }
    }
}

/// 受保护字段的 value 为 None；需要时调用 reveal_field。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FieldViewDto {
    pub key: String,
    pub protected: bool,
    pub value: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct EntryDetailView {
    pub id: String,
    pub fields: Vec<FieldViewDto>,
    pub tags: Vec<String>,
    pub notes: Option<String>,
    pub created_at: Option<i64>,
    pub modified_at: Option<i64>,
}

impl From<EntryDetail> for EntryDetailView {
    fn from(d: EntryDetail) -> Self {
        Self {
            id: d.id,
            fields: d
                .fields
                .into_iter()
                .map(|f| FieldViewDto {
                    key: f.key,
                    protected: f.protected,
                    value: f.value,
                })
                .collect(),
            tags: d.tags,
            notes: d.notes,
            created_at: d.created_at,
            modified_at: d.modified_at,
        }
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn list_groups() -> Result<GroupNodeView, OpenErrorView> {
    core().list_groups().map(Into::into).map_err(Into::into)
}

/// group_id 为 None 时列出全部条目（不含回收站）。
#[flutter_rust_bridge::frb(sync)]
pub fn list_entries(group_id: Option<String>) -> Result<Vec<EntrySummaryView>, OpenErrorView> {
    core()
        .list_entries(group_id.as_deref())
        .map(|v| v.into_iter().map(Into::into).collect())
        .map_err(Into::into)
}

#[flutter_rust_bridge::frb(sync)]
pub fn get_entry(id: String) -> Result<EntryDetailView, OpenErrorView> {
    core().get_entry(&id).map(Into::into).map_err(Into::into)
}

/// 明文跨 FFI 后由 UI 持有；Rust 侧副本随 Zeroizing 释放清零。
#[flutter_rust_bridge::frb(sync)]
pub fn reveal_field(id: String, key: String) -> Result<String, OpenErrorView> {
    core()
        .reveal_field(&id, &key)
        .map(|s| s.as_str().to_owned())
        .map_err(Into::into)
}

/// 返回 ClipboardWrite 效果，由宿主执行。
#[flutter_rust_bridge::frb(sync)]
pub fn copy_field(id: String, key: String) -> Result<ReplyView, OpenErrorView> {
    core()
        .copy_field(&id, &key)
        .map(Into::into)
        .map_err(Into::into)
}

// ---- 最近列表 ----

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RecentErrorView {
    /// 尚未调用 init_recent。
    NotInitialized,
    /// 写盘失败；内存列表已更新，下次写盘补上。
    Io,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RecentVaultView {
    pub reference: String,
    pub display_name: Option<String>,
    pub file_name: String,
    pub directory: String,
    pub kdbx_minor: Option<u16>,
    pub unavailable: bool,
}

impl From<RecentVault> for RecentVaultView {
    fn from(v: RecentVault) -> Self {
        Self {
            reference: v.reference,
            display_name: v.display_name,
            file_name: v.file_name,
            directory: v.directory,
            kdbx_minor: v.kdbx_minor,
            unavailable: v.unavailable,
        }
    }
}

impl From<RecentVaultView> for RecentVault {
    fn from(v: RecentVaultView) -> Self {
        Self {
            reference: v.reference,
            display_name: v.display_name,
            file_name: v.file_name,
            directory: v.directory,
            kdbx_minor: v.kdbx_minor,
            unavailable: v.unavailable,
        }
    }
}

static RECENT: OnceLock<RecentVaults> = OnceLock::new();

fn recent() -> Result<&'static RecentVaults, RecentErrorView> {
    RECENT.get().ok_or(RecentErrorView::NotInitialized)
}

/// 从 `dir/recent.json` 加载。返回 true 表示文件损坏、已按空列表处理。
/// 重复调用无效，返回 false。
#[flutter_rust_bridge::frb(sync)]
pub fn init_recent(dir: String) -> bool {
    if RECENT.get().is_some() {
        return false;
    }
    let (r, corrupted) = RecentVaults::load(PathBuf::from(dir));
    RECENT.set(r).is_ok() && corrupted
}

#[flutter_rust_bridge::frb(sync)]
pub fn list_recent() -> Result<Vec<RecentVaultView>, RecentErrorView> {
    Ok(recent()?.list().into_iter().map(Into::into).collect())
}

/// 返回被挤出的 reference，宿主须释放对应的书签。
#[flutter_rust_bridge::frb(sync)]
pub fn record_recent(entry: RecentVaultView) -> Result<Vec<String>, RecentErrorView> {
    recent()?
        .record(entry.into())
        .map_err(|_| RecentErrorView::Io)
}

#[flutter_rust_bridge::frb(sync)]
pub fn forget_recent(reference: String) -> Result<bool, RecentErrorView> {
    recent()?
        .forget(&reference)
        .map_err(|_| RecentErrorView::Io)
}

#[flutter_rust_bridge::frb(sync)]
pub fn mark_recent_unavailable(
    reference: String,
    unavailable: bool,
) -> Result<(), RecentErrorView> {
    recent()?
        .mark_unavailable(&reference, unavailable)
        .map_err(|_| RecentErrorView::Io)
}

/// 读取 KDBX 头部，返回 KDBX 4 次版本号；不解密。
#[flutter_rust_bridge::frb(sync)]
pub fn inspect_header(bytes: Vec<u8>) -> Result<u16, OpenErrorView> {
    keelune_core::inspect_header(&bytes).map_err(|e| keelune_core::OpenError::Read(e).into())
}
