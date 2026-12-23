//! 工作区、新建库和应用偏好接口。只暴露 facade 自有的视图类型。

use super::session::core;
use super::ui::{CommandResultView, dispatch_reply, dispatch_reply_wait};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RemoveMenuKindView {
    MoveToRecycle,
    DeletePermanently,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum EntryGlyphKindView {
    Key,
    Note,
    Card,
    Identity,
    Terminal,
    Wifi,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FieldRoleView {
    Title,
    Username,
    Password,
    Url,
    Notes,
    Custom,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct GroupNodeView {
    pub id: String,
    pub name: String,
    pub children: Vec<GroupNodeView>,
    pub entry_count: u32,
    pub remove_menu: RemoveMenuKindView,
}

/// 受保护字段的 value 为 None；需要时调用 reveal_field。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FieldViewDto {
    pub key: String,
    pub role: FieldRoleView,
    pub protected: bool,
    pub value: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PasskeySummaryView {
    pub rp_id: String,
    pub username: String,
    pub user_display_name: Option<String>,
    pub credential_id: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct EntryDetailView {
    pub id: String,
    pub fields: Vec<FieldViewDto>,
    pub tags: Vec<String>,
    pub notes: Option<String>,
    pub passkey: Option<PasskeySummaryView>,
    pub totp_only: bool,
    pub created_at: Option<i64>,
    pub modified_at: Option<i64>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum UnavailableReasonView {
    NotFound,
    PermissionDenied,
    Unreadable,
    AuthExpired,
    NetworkUnavailable,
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
    let password = keeva_core::Zeroizing::new(password);
    let s = keeva_core::password_strength(&password);
    StrengthView {
        score: s.score,
        guesses_log10: s.guesses_log10,
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ColorStyleView {
    Ocean,
    Violet,
    Emerald,
    Terracotta,
    Amber,
    Berry,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AppearanceModeView {
    System,
    Light,
    Dark,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SurfaceMaterialView {
    Liquid,
    Standard,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum IconPackView {
    Mingcute,
    Solar,
    Phosphor,
    Hugeicons,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum UnlockLandingView {
    All,
    Totp,
    LastSection,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum IdleTimeoutView {
    OneMinute,
    FiveMinutes,
    FifteenMinutes,
    ThirtyMinutes,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ClipboardTimeoutView {
    FifteenSeconds,
    ThirtySeconds,
    OneMinute,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DropboxAppKeyBlockReasonView {
    ActiveDropboxVault,
    Unavailable,
}

#[derive(Clone, PartialEq, Eq)]
pub struct SettingsProjectionView {
    pub color_style: ColorStyleView,
    pub appearance_mode: AppearanceModeView,
    pub surface_material: SurfaceMaterialView,
    pub icon_pack: IconPackView,
    pub unlock_landing: UnlockLandingView,
    pub idle_timeout: IdleTimeoutView,
    pub lock_on_screen_sleep: bool,
    pub clipboard_timeout: ClipboardTimeoutView,
    pub diagnostic_logging_enabled: bool,
    pub dropbox_enabled: bool,
    pub has_builtin_dropbox_app_key: bool,
    pub custom_dropbox_app_key: Option<String>,
    pub can_change_dropbox_app_key: bool,
    pub dropbox_app_key_block_reason: Option<DropboxAppKeyBlockReasonView>,
    pub can_reset_dropbox_app_key: bool,
    pub quick_unlock_configured: bool,
    pub can_toggle_quick_unlock: bool,
}

impl std::fmt::Debug for SettingsProjectionView {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("SettingsProjectionView")
            .field("color_style", &self.color_style)
            .field("appearance_mode", &self.appearance_mode)
            .field("surface_material", &self.surface_material)
            .field("icon_pack", &self.icon_pack)
            .field("unlock_landing", &self.unlock_landing)
            .field("idle_timeout", &self.idle_timeout)
            .field("lock_on_screen_sleep", &self.lock_on_screen_sleep)
            .field("clipboard_timeout", &self.clipboard_timeout)
            .field(
                "diagnostic_logging_enabled",
                &self.diagnostic_logging_enabled,
            )
            .field("dropbox_enabled", &self.dropbox_enabled)
            .field(
                "has_builtin_dropbox_app_key",
                &self.has_builtin_dropbox_app_key,
            )
            .field(
                "has_custom_dropbox_app_key",
                &self.custom_dropbox_app_key.is_some(),
            )
            .field(
                "can_change_dropbox_app_key",
                &self.can_change_dropbox_app_key,
            )
            .field(
                "dropbox_app_key_block_reason",
                &self.dropbox_app_key_block_reason,
            )
            .field("can_reset_dropbox_app_key", &self.can_reset_dropbox_app_key)
            .field("quick_unlock_configured", &self.quick_unlock_configured)
            .field("can_toggle_quick_unlock", &self.can_toggle_quick_unlock)
            .finish_non_exhaustive()
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn dropbox_redirect_uri() -> String {
    keeva_core::DROPBOX_REDIRECT_URI.to_owned()
}

#[flutter_rust_bridge::frb(sync)]
pub fn copy_dropbox_redirect_uri() -> CommandResultView {
    dispatch_reply(core().copy_dropbox_redirect_uri())
}

#[flutter_rust_bridge::frb(sync)]
pub fn settings_projection() -> SettingsProjectionView {
    core().settings_projection().into()
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DropboxSupportErrorView {
    InvalidAppKey,
    ActiveDropboxVault,
    Storage,
}

pub fn set_custom_dropbox_app_key(
    app_key: Option<String>,
) -> Result<CommandResultView, DropboxSupportErrorView> {
    core()
        .set_custom_dropbox_app_key(app_key.as_deref())
        .map(dispatch_reply_wait)
        .map_err(Into::into)
}

/// 修改配色风格并保存。未初始化或保存失败时返回 false，保留原配色。
pub fn set_color_style(style: ColorStyleView) -> bool {
    core().set_color_style(style.into())
}

pub fn set_appearance_mode(mode: AppearanceModeView) -> bool {
    core().set_appearance_mode(mode.into())
}

pub fn set_surface_material(material: SurfaceMaterialView) -> bool {
    core().set_surface_material(material.into())
}

pub fn set_icon_pack(pack: IconPackView) -> bool {
    core().set_icon_pack(pack.into())
}

pub fn set_unlock_landing(landing: UnlockLandingView) -> bool {
    core().set_unlock_landing(landing.into())
}

pub fn set_idle_timeout(timeout: IdleTimeoutView) -> bool {
    core().set_idle_timeout(timeout.into())
}

pub fn set_lock_on_screen_sleep(enabled: bool) -> bool {
    core().set_lock_on_screen_sleep(enabled)
}

pub fn set_clipboard_timeout(timeout: ClipboardTimeoutView) -> bool {
    core().set_clipboard_timeout(timeout.into())
}

/// 重新安排超时设置变更后的唤醒期限。
#[flutter_rust_bridge::frb(sync)]
pub fn reschedule_settings_timers() -> CommandResultView {
    dispatch_reply(core().reschedule_settings_timers())
}

#[cfg(test)]
mod remote_projection_tests {
    use super::*;
    use keeva_core::{
        AppearanceMode, ClipboardTimeout, ColorStyle, DropboxAppKeyBlockReason, EntryDetail,
        GroupNode, IconPack, IdleTimeout, SettingsProjection, SurfaceMaterial, UnavailableReason,
        UnlockLanding,
        workspace::{EntryGlyphKind, FieldRole, RemoveMenuKind},
    };

    fn sample_projection(
        dropbox_enabled: bool,
        has_builtin_dropbox_app_key: bool,
        custom_dropbox_app_key: Option<String>,
        dropbox_app_key_block_reason: Option<DropboxAppKeyBlockReason>,
    ) -> SettingsProjection {
        let can_change_dropbox_app_key = dropbox_app_key_block_reason.is_none();
        SettingsProjection {
            color_style: ColorStyle::Ocean,
            appearance_mode: AppearanceMode::System,
            surface_material: SurfaceMaterial::Liquid,
            icon_pack: IconPack::Mingcute,
            unlock_landing: UnlockLanding::All,
            idle_timeout: IdleTimeout::FiveMinutes,
            lock_on_screen_sleep: true,
            clipboard_timeout: ClipboardTimeout::ThirtySeconds,
            diagnostic_logging_enabled: false,
            dropbox_enabled,
            has_builtin_dropbox_app_key,
            can_reset_dropbox_app_key: can_change_dropbox_app_key
                && custom_dropbox_app_key.is_some(),
            custom_dropbox_app_key,
            can_change_dropbox_app_key,
            dropbox_app_key_block_reason,
            quick_unlock_configured: false,
            can_toggle_quick_unlock: false,
        }
    }

    #[test]
    fn dropbox_settings_projection_preserves_builtin_custom_and_domain_availability() {
        let unconfigured_core = sample_projection(false, false, None, None);
        let unconfigured_view = SettingsProjectionView::from(unconfigured_core);
        assert!(
            !unconfigured_view.dropbox_enabled
                && !unconfigured_view.has_builtin_dropbox_app_key
                && unconfigured_view.can_change_dropbox_app_key
                && unconfigured_view.dropbox_app_key_block_reason.is_none()
                && !unconfigured_view.can_reset_dropbox_app_key
                && unconfigured_view.custom_dropbox_app_key.is_none(),
            "unconfigured projection must report no built-in key and no custom override"
        );

        let builtin_core = sample_projection(true, true, None, None);
        let builtin_only = SettingsProjectionView::from(builtin_core);
        assert!(
            builtin_only.dropbox_enabled
                && builtin_only.has_builtin_dropbox_app_key
                && builtin_only.custom_dropbox_app_key.is_none()
                && builtin_only.can_change_dropbox_app_key
                && builtin_only.dropbox_app_key_block_reason.is_none(),
            "built-in Dropbox key must enable Dropbox while keeping custom override empty"
        );

        let custom_core = sample_projection(
            true,
            true,
            Some("synthetic-custom-key".into()),
            Some(DropboxAppKeyBlockReason::ActiveDropboxVault),
        );
        let custom_view = SettingsProjectionView::from(custom_core);
        let custom_debug = format!("{custom_view:?}");
        let custom_alt_debug = format!("{custom_view:#?}");
        assert!(!custom_debug.contains("synthetic-custom-key"));
        assert!(!custom_alt_debug.contains("synthetic-custom-key"));
        assert!(custom_debug.contains("has_custom_dropbox_app_key: true"));
        assert!(
            custom_view.dropbox_enabled
                && custom_view.has_builtin_dropbox_app_key
                && !custom_view.can_change_dropbox_app_key
                && custom_view.dropbox_app_key_block_reason
                    == Some(DropboxAppKeyBlockReasonView::ActiveDropboxVault)
                && custom_view.custom_dropbox_app_key.as_deref() == Some("synthetic-custom-key")
                && !custom_view.can_reset_dropbox_app_key,
            "the facade must project custom override and unlocked-vault lock state"
        );

        let unavailable_view = SettingsProjectionView::from(sample_projection(
            false,
            false,
            None,
            Some(DropboxAppKeyBlockReason::Unavailable),
        ));
        assert!(!unavailable_view.can_change_dropbox_app_key);
        assert_eq!(
            unavailable_view.dropbox_app_key_block_reason,
            Some(DropboxAppKeyBlockReasonView::Unavailable)
        );
    }

    #[test]
    fn settings_projection_preserves_redirect_copy_and_role_glyph_remove_enums() {
        let reply = copy_dropbox_redirect_uri();
        assert!(!reply.changed);
        assert_eq!(
            FieldRoleView::from(FieldRole::Password),
            FieldRoleView::Password
        );
        assert_eq!(
            EntryGlyphKindView::from(EntryGlyphKind::Terminal),
            EntryGlyphKindView::Terminal
        );
        assert_eq!(
            RemoveMenuKindView::from(RemoveMenuKind::MoveToRecycle),
            RemoveMenuKindView::MoveToRecycle
        );
        assert_eq!(
            RemoveMenuKindView::from(RemoveMenuKind::DeletePermanently),
            RemoveMenuKindView::DeletePermanently
        );

        let group = GroupNodeView::from(GroupNode {
            id: "g-1".into(),
            name: "Group".into(),
            children: Vec::new(),
            entry_count: 2,
            remove_menu: RemoveMenuKind::MoveToRecycle,
        });
        assert_eq!(group.remove_menu, RemoveMenuKindView::MoveToRecycle);

        let detail = EntryDetailView::from(EntryDetail {
            id: "e-1".into(),
            fields: vec![
                keeva_core::FieldView {
                    key: "Title".into(),
                    protected: false,
                    value: Some("Example".into()),
                },
                keeva_core::FieldView {
                    key: "Password".into(),
                    protected: true,
                    value: None,
                },
                keeva_core::FieldView {
                    key: "CustomKey".into(),
                    protected: false,
                    value: Some("Val".into()),
                },
            ],
            tags: Vec::new(),
            notes: None,
            passkey: None,
            totp_only: false,
            created_at: None,
            modified_at: None,
        });
        assert_eq!(detail.fields[0].role, FieldRoleView::Title);
        assert_eq!(detail.fields[1].role, FieldRoleView::Password);
        assert_eq!(detail.fields[2].role, FieldRoleView::Custom);
    }

    #[test]
    fn dropbox_settings_errors_preserve_domain_failure_categories() {
        for (domain, matches) in [
            (keeva_core::DropboxSupportError::InvalidAppKey, 0),
            (keeva_core::DropboxSupportError::ActiveDropboxVault, 1),
            (keeva_core::DropboxSupportError::Storage, 2),
        ] {
            let view = DropboxSupportErrorView::from(domain);
            assert!(
                matches!(
                    (matches, view),
                    (0, DropboxSupportErrorView::InvalidAppKey)
                        | (1, DropboxSupportErrorView::ActiveDropboxVault)
                        | (2, DropboxSupportErrorView::Storage)
                ),
                "the facade must not merge distinct Dropbox settings failures"
            );
        }
    }

    #[test]
    fn remote_unavailability_preserves_the_core_recovery_reason() {
        assert_eq!(
            UnavailableReasonView::from(UnavailableReason::AuthExpired),
            UnavailableReasonView::AuthExpired
        );
        assert_eq!(
            UnavailableReasonView::from(UnavailableReason::NetworkUnavailable),
            UnavailableReasonView::NetworkUnavailable
        );
    }
}
