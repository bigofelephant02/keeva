//! 工作区、新建库和应用偏好接口。只暴露 facade 自有的视图类型。

use keelune_core::{
    AppearanceMode, ClipboardTimeout, ColorStyle, EntryDetail, GroupNode, IconPack, IdleTimeout,
    SurfaceMaterial, UnavailableReason,
};

use super::session::{ReplyView, core};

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
            // TODO(Slice 7): expose exact authorization and network reasons.
            UnavailableReason::AuthExpired | UnavailableReason::NetworkUnavailable => {
                Self::Unreadable
            }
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
    Ocean,
    Violet,
    Emerald,
    Terracotta,
    Amber,
    Berry,
}

impl From<ColorStyle> for ColorStyleView {
    fn from(s: ColorStyle) -> Self {
        match s {
            ColorStyle::Ocean => Self::Ocean,
            ColorStyle::Violet => Self::Violet,
            ColorStyle::Emerald => Self::Emerald,
            ColorStyle::Terracotta => Self::Terracotta,
            ColorStyle::Amber => Self::Amber,
            ColorStyle::Berry => Self::Berry,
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

pub enum SurfaceMaterialView {
    Liquid,
    Standard,
}

impl From<SurfaceMaterial> for SurfaceMaterialView {
    fn from(material: SurfaceMaterial) -> Self {
        match material {
            SurfaceMaterial::Liquid => Self::Liquid,
            SurfaceMaterial::Standard => Self::Standard,
        }
    }
}

pub enum IconPackView {
    Mingcute,
    Solar,
    Phosphor,
    Hugeicons,
}

impl From<IconPack> for IconPackView {
    fn from(pack: IconPack) -> Self {
        match pack {
            IconPack::Mingcute => Self::Mingcute,
            IconPack::Solar => Self::Solar,
            IconPack::Phosphor => Self::Phosphor,
            IconPack::Hugeicons => Self::Hugeicons,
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
    pub surface_material: SurfaceMaterialView,
    pub icon_pack: IconPackView,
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
        surface_material: settings.surface_material.into(),
        icon_pack: settings.icon_pack.into(),
        idle_timeout: settings.idle_timeout.into(),
        lock_on_screen_sleep: settings.lock_on_screen_sleep,
        clipboard_timeout: settings.clipboard_timeout.into(),
    }
}

/// 修改配色风格并保存。未初始化或保存失败时返回 false，保留原配色。
#[flutter_rust_bridge::frb(sync)]
pub fn set_color_style(style: ColorStyleView) -> bool {
    core().set_color_style(match style {
        ColorStyleView::Ocean => ColorStyle::Ocean,
        ColorStyleView::Violet => ColorStyle::Violet,
        ColorStyleView::Emerald => ColorStyle::Emerald,
        ColorStyleView::Terracotta => ColorStyle::Terracotta,
        ColorStyleView::Amber => ColorStyle::Amber,
        ColorStyleView::Berry => ColorStyle::Berry,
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
pub fn set_surface_material(material: SurfaceMaterialView) -> bool {
    core().set_surface_material(match material {
        SurfaceMaterialView::Liquid => SurfaceMaterial::Liquid,
        SurfaceMaterialView::Standard => SurfaceMaterial::Standard,
    })
}

#[flutter_rust_bridge::frb(sync)]
pub fn set_icon_pack(pack: IconPackView) -> bool {
    core().set_icon_pack(match pack {
        IconPackView::Mingcute => IconPack::Mingcute,
        IconPackView::Solar => IconPack::Solar,
        IconPackView::Phosphor => IconPack::Phosphor,
        IconPackView::Hugeicons => IconPack::Hugeicons,
    })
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

#[cfg(test)]
mod remote_compatibility_tests {
    use super::*;

    #[test]
    fn remote_unavailability_remains_unreadable_before_binding_update() {
        // TODO(Slice 7): expose explicit network and authorization reasons.
        for reason in [
            UnavailableReason::AuthExpired,
            UnavailableReason::NetworkUnavailable,
        ] {
            assert_eq!(
                UnavailableReasonView::from(reason),
                UnavailableReasonView::Unreadable
            );
        }
    }
}
