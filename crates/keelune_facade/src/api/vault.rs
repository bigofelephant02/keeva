//! 工作区、新建库和应用偏好接口。只暴露 facade 自有的视图类型。

use keelune_core::{
    AppearanceMode, ClipboardTimeout, ColorStyle, EntryDetail, EntrySummary, GroupNode,
    IdleTimeout, UnavailableReason,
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
impl From<keelune_core::KdfKind> for KdfKindView {
    fn from(value: keelune_core::KdfKind) -> Self {
        use keelune_core::KdfKind as K;
        match value {
            K::AesKdf => Self::AesKdf,
            K::Argon2d => Self::Argon2d,
            K::Argon2id => Self::Argon2id,
        }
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
