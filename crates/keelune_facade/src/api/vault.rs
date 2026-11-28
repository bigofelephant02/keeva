//! 浏览接口与最近列表接口。只暴露 facade 自有的视图类型。

use std::path::PathBuf;

use keelune_core::{
    AppearanceMode, ClipboardTimeout, ColorStyle, EntryDetail, EntrySummary, GroupNode,
    IdleTimeout, RecentVault, RecoveryAction, UnavailableReason,
};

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

// ---- 启动与最近列表 ----

/// 最近条目不可用的原因。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum UnavailableReasonView {
    NotFound,
    PermissionDenied,
    Unreadable,
}

impl From<UnavailableReason> for UnavailableReasonView {
    fn from(r: UnavailableReason) -> Self {
        match r {
            UnavailableReason::NotFound => Self::NotFound,
            UnavailableReason::PermissionDenied => Self::PermissionDenied,
            UnavailableReason::Unreadable => Self::Unreadable,
        }
    }
}

/// 条目不可用时的恢复操作，第一个为主操作。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RecoveryActionView {
    Retry,
    Reauthorize,
    ChooseOther,
}

impl From<RecoveryAction> for RecoveryActionView {
    fn from(a: RecoveryAction) -> Self {
        match a {
            RecoveryAction::Retry => Self::Retry,
            RecoveryAction::Reauthorize => Self::Reauthorize,
            RecoveryAction::ChooseOther => Self::ChooseOther,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RecentVaultView {
    pub reference: String,
    pub display_name: Option<String>,
    pub file_name: String,
    pub directory: String,
    pub kdbx_minor: Option<u16>,
    pub unavailable: bool,
    /// `unavailable` 为 true 时的原因；旧记录可能为 None。
    pub unavailable_reason: Option<UnavailableReasonView>,
    /// 写入列表时的时间（Unix 毫秒）；旧记录为 None。
    pub last_opened_ms: Option<u64>,
    pub read_only: bool,
}

/// 条目可用的恢复操作，第一个为主操作。可用或不在列表中时为空；
/// 不可用但原因未知（旧记录）时按「无法读取」处理。
fn actions_for(v: &RecentVault) -> Vec<RecoveryActionView> {
    if !v.unavailable {
        return vec![];
    }
    v.unavailable_reason
        .unwrap_or(UnavailableReason::Unreadable)
        .actions()
        .iter()
        .map(|&a| a.into())
        .collect()
}

/// 主密码强度：score 0（极弱）到 4（很强）。
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct StrengthView {
    pub score: u8,
    pub guesses_log10: f64,
}

/// 评估新主密码强度（新建库强度条）。不保存密码。
#[flutter_rust_bridge::frb(sync)]
pub fn password_strength(password: String) -> StrengthView {
    let password = keelune_core::Zeroizing::new(password);
    let s = keelune_core::password_strength(&password);
    StrengthView {
        score: s.score,
        guesses_log10: s.guesses_log10,
    }
}

/// 密钥派生函数类型。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum KdfKindView {
    AesKdf,
    Argon2d,
    Argon2id,
}

/// 最近列表中某个库已知的 KDF 类型（解锁中提示用）。未知或不在列表中为 None。
#[flutter_rust_bridge::frb(sync)]
pub fn vault_kdf(reference: String) -> Option<KdfKindView> {
    use keelune_core::KdfKind as K;
    core()
        .recent_vaults()
        .iter()
        .find(|v| v.reference == reference)
        .and_then(|v| v.kdf)
        .map(|k| match k {
            K::AesKdf => KdfKindView::AesKdf,
            K::Argon2d => KdfKindView::Argon2d,
            K::Argon2id => KdfKindView::Argon2id,
        })
}

/// 最近列表中某个库的恢复操作（解锁页报错卡片的按钮）。
#[flutter_rust_bridge::frb(sync)]
pub fn recovery_actions(reference: String) -> Vec<RecoveryActionView> {
    core()
        .recent_vaults()
        .iter()
        .find(|v| v.reference == reference)
        .map(actions_for)
        .unwrap_or_default()
}

impl From<RecentVault> for RecentVaultView {
    fn from(v: RecentVault) -> Self {
        Self {
            reference: v.reference,
            // 打开已有文件时库名在加密内层，解锁前不可得；回退为去扩展名的文件名（H5 行只显示库名）。
            display_name: Some(
                v.display_name
                    .filter(|n| !n.trim().is_empty())
                    .unwrap_or_else(|| {
                        std::path::Path::new(&v.file_name)
                            .file_stem()
                            .map(|s| s.to_string_lossy().into_owned())
                            .filter(|s| !s.is_empty())
                            .unwrap_or_else(|| v.file_name.clone())
                    }),
            ),
            file_name: v.file_name,
            directory: v.directory,
            kdbx_minor: v.kdbx_minor,
            unavailable: v.unavailable,
            unavailable_reason: v.unavailable_reason.map(Into::into),
            last_opened_ms: v.last_opened_ms,
            read_only: v.read_only,
        }
    }
}

/// 启动时调用一次。加载 `app_data_dir` 中的最近列表。
/// 返回 true 表示最近列表文件损坏、已按空列表处理。
#[flutter_rust_bridge::frb(sync)]
pub fn init(app_data_dir: String) -> bool {
    core().init(PathBuf::from(app_data_dir))
}

/// 最近列表，最新在前。
#[flutter_rust_bridge::frb(sync)]
pub fn recent_vaults() -> Vec<RecentVaultView> {
    core().recent_vaults().into_iter().map(Into::into).collect()
}

/// 检查刚选中的文件。返回 ReadFile 效果；结果经 report_effect 交回后
/// 发出 Inspected 或 InspectFailed，通过的文件进入最近列表。
#[flutter_rust_bridge::frb(sync)]
/// `writable` 是系统选文件时报告的可写性；不可写的库标为只读，仍可解锁。
pub fn inspect_file(reference: String, path: String, writable: bool) -> ReplyView {
    core().inspect_file_with(&reference, &path, writable).into()
}

/// 该库是否已配置快速解锁（§2.5）。未接入 Keychain 前始终为 false。
#[flutter_rust_bridge::frb(sync)]
pub fn quick_unlock_configured(reference: String) -> bool {
    core().quick_unlock_configured(&reference)
}

/// 重试最近列表中的条目（§2.3）。结果经 report_effect 交回后发出 Inspected 或
/// InspectFailed；失败时记录保留并标为不可用。
#[flutter_rust_bridge::frb(sync)]
pub fn retry_recent(reference: String) -> ReplyView {
    core().retry_recent(&reference).into()
}

/// 启动时预选的库（§2.3）。关闭恢复或列表为空时为 null。不跳过主密码。
#[flutter_rust_bridge::frb(sync)]
pub fn startup_selection() -> Option<String> {
    core().startup_selection()
}

/// 启动恢复：对预选的库读文件检查。返回 ReadFile 效果；无预选时为空。
#[flutter_rust_bridge::frb(sync)]
pub fn restore_startup() -> ReplyView {
    core().restore_startup().into()
}

#[flutter_rust_bridge::frb(sync)]
pub fn restore_last() -> bool {
    core().restore_last()
}

/// 设置启动时是否恢复最近一个库。
#[flutter_rust_bridge::frb(sync)]
pub fn set_restore_last(on: bool) -> ReplyView {
    core().set_restore_last(on).into()
}

/// 在 Finder 中显示最近列表中的库文件。返回 RevealInFileManager 效果。
#[flutter_rust_bridge::frb(sync)]
pub fn reveal_recent(reference: String) -> ReplyView {
    core().reveal_recent(&reference).into()
}

/// 从最近列表删除。返回需要宿主执行的 ReleaseReference 效果。
#[flutter_rust_bridge::frb(sync)]
pub fn forget_recent(reference: String) -> ReplyView {
    core().forget_recent(&reference).into()
}

#[cfg(test)]
mod display_name_tests {
    use super::*;

    fn vault(display_name: Option<&str>, file_name: &str) -> RecentVault {
        RecentVault {
            unavailable_reason: None,
            last_opened_ms: None,
            kdf: None,
            reference: "r".into(),
            display_name: display_name.map(Into::into),
            file_name: file_name.into(),
            directory: "/d".into(),
            kdbx_minor: Some(1),
            unavailable: false,
            read_only: false,
            quick_unlock: None,
        }
    }

    #[test]
    fn missing_name_falls_back_to_file_stem() {
        let v: RecentVaultView = vault(None, "keepass.kdbx").into();
        assert_eq!(v.display_name.as_deref(), Some("keepass"));
        assert_eq!(v.file_name, "keepass.kdbx");
    }

    #[test]
    fn dotfile_keeps_file_name() {
        let v: RecentVaultView = vault(None, ".kdbx").into();
        assert_eq!(v.display_name.as_deref(), Some(".kdbx"));
    }

    #[test]
    fn stored_name_wins() {
        let v: RecentVaultView = vault(Some("密码"), "keepass.kdbx").into();
        assert_eq!(v.display_name.as_deref(), Some("密码"));
    }
}

/// 配色风格（product.md §11 外观）。
pub enum ColorStyleView {
    Standard,
    Vibrant,
}

impl From<keelune_core::ColorStyle> for ColorStyleView {
    fn from(s: ColorStyle) -> Self {
        match s {
            ColorStyle::Standard => Self::Standard,
            ColorStyle::Vibrant => Self::Vibrant,
        }
    }
}

pub enum AppearanceModeView {
    System,
    Light,
    Dark,
}

impl From<AppearanceMode> for AppearanceModeView {
    fn from(mode: AppearanceMode) -> Self {
        match mode {
            AppearanceMode::System => Self::System,
            AppearanceMode::Light => Self::Light,
            AppearanceMode::Dark => Self::Dark,
        }
    }
}

pub enum IdleTimeoutView {
    OneMinute,
    FiveMinutes,
    FifteenMinutes,
    ThirtyMinutes,
}

impl From<IdleTimeout> for IdleTimeoutView {
    fn from(timeout: IdleTimeout) -> Self {
        match timeout {
            IdleTimeout::OneMinute => Self::OneMinute,
            IdleTimeout::FiveMinutes => Self::FiveMinutes,
            IdleTimeout::FifteenMinutes => Self::FifteenMinutes,
            IdleTimeout::ThirtyMinutes => Self::ThirtyMinutes,
        }
    }
}

pub enum ClipboardTimeoutView {
    FifteenSeconds,
    ThirtySeconds,
    OneMinute,
}

impl From<ClipboardTimeout> for ClipboardTimeoutView {
    fn from(timeout: ClipboardTimeout) -> Self {
        match timeout {
            ClipboardTimeout::FifteenSeconds => Self::FifteenSeconds,
            ClipboardTimeout::ThirtySeconds => Self::ThirtySeconds,
            ClipboardTimeout::OneMinute => Self::OneMinute,
        }
    }
}

pub struct AppSettingsView {
    pub color_style: ColorStyleView,
    pub appearance_mode: AppearanceModeView,
    pub restore_on_startup: bool,
    pub idle_timeout: IdleTimeoutView,
    pub lock_on_screen_sleep: bool,
    pub clipboard_timeout: ClipboardTimeoutView,
}

#[flutter_rust_bridge::frb(sync)]
pub fn app_settings() -> AppSettingsView {
    let settings = core().settings();
    AppSettingsView {
        color_style: settings.color_style.into(),
        appearance_mode: settings.appearance_mode.into(),
        restore_on_startup: core().restore_last(),
        idle_timeout: settings.idle_timeout.into(),
        lock_on_screen_sleep: settings.lock_on_screen_sleep,
        clipboard_timeout: settings.clipboard_timeout.into(),
    }
}

/// 当前配色风格。主窗口与设置窗口共用同一个 Core，各自读取。
#[flutter_rust_bridge::frb(sync)]
pub fn color_style() -> ColorStyleView {
    core().color_style().into()
}

/// 修改配色风格并保存；保存失败返回 false（本次运行仍生效）。
#[flutter_rust_bridge::frb(sync)]
pub fn set_color_style(style: ColorStyleView) -> bool {
    core().set_color_style(match style {
        ColorStyleView::Standard => ColorStyle::Standard,
        ColorStyleView::Vibrant => ColorStyle::Vibrant,
    })
}

/// 保存亮度偏好；保存失败时本次运行仍生效。
#[flutter_rust_bridge::frb(sync)]
pub fn set_appearance_mode(mode: AppearanceModeView) -> bool {
    core().set_appearance_mode(match mode {
        AppearanceModeView::System => AppearanceMode::System,
        AppearanceModeView::Light => AppearanceMode::Light,
        AppearanceModeView::Dark => AppearanceMode::Dark,
    })
}

#[flutter_rust_bridge::frb(sync)]
pub fn set_restore_on_startup(enabled: bool) -> bool {
    core().set_restore_on_startup(enabled)
}

#[flutter_rust_bridge::frb(sync)]
pub fn set_idle_timeout(timeout: IdleTimeoutView) -> bool {
    core().set_idle_timeout(match timeout {
        IdleTimeoutView::OneMinute => IdleTimeout::OneMinute,
        IdleTimeoutView::FiveMinutes => IdleTimeout::FiveMinutes,
        IdleTimeoutView::FifteenMinutes => IdleTimeout::FifteenMinutes,
        IdleTimeoutView::ThirtyMinutes => IdleTimeout::ThirtyMinutes,
    })
}

#[flutter_rust_bridge::frb(sync)]
pub fn set_lock_on_screen_sleep(enabled: bool) -> bool {
    core().set_lock_on_screen_sleep(enabled)
}

#[flutter_rust_bridge::frb(sync)]
pub fn set_clipboard_timeout(timeout: ClipboardTimeoutView) -> bool {
    core().set_clipboard_timeout(match timeout {
        ClipboardTimeoutView::FifteenSeconds => ClipboardTimeout::FifteenSeconds,
        ClipboardTimeoutView::ThirtySeconds => ClipboardTimeout::ThirtySeconds,
        ClipboardTimeoutView::OneMinute => ClipboardTimeout::OneMinute,
    })
}

/// 返回超时设置变更后的最早唤醒效果，由活动会话的宿主执行。
#[flutter_rust_bridge::frb(sync)]
pub fn reschedule_settings_timers() -> ReplyView {
    core().reschedule_settings_timers().into()
}
