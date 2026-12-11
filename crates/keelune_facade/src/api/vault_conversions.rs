use super::vault::{
    AppSettingsView, AppearanceModeView, ClipboardTimeoutView, ColorStyleView,
    DropboxSupportErrorView, EntryDetailView, EntryGlyphKindView, FieldRoleView, FieldViewDto,
    GroupNodeView, IconPackView, IdleTimeoutView, KdfKindView, RemoveMenuKindView,
    SettingsProjectionView, SurfaceMaterialView, UnavailableReasonView,
};
use keelune_core::{
    AppearanceMode, ClipboardTimeout, ColorStyle, DropboxSupportError, EntryDetail, GroupNode,
    IconPack, IdleTimeout, KdfKind, SettingsProjection, SurfaceMaterial, UnavailableReason,
    workspace::{EntryGlyphKind, FieldRole, RemoveMenuKind},
};

impl From<RemoveMenuKind> for RemoveMenuKindView {
    fn from(value: RemoveMenuKind) -> Self {
        match value {
            RemoveMenuKind::MoveToRecycle => Self::MoveToRecycle,
            RemoveMenuKind::DeletePermanently => Self::DeletePermanently,
        }
    }
}

impl From<EntryGlyphKind> for EntryGlyphKindView {
    fn from(value: EntryGlyphKind) -> Self {
        match value {
            EntryGlyphKind::Key => Self::Key,
            EntryGlyphKind::Note => Self::Note,
            EntryGlyphKind::Card => Self::Card,
            EntryGlyphKind::Identity => Self::Identity,
            EntryGlyphKind::Terminal => Self::Terminal,
            EntryGlyphKind::Wifi => Self::Wifi,
        }
    }
}

impl From<FieldRole> for FieldRoleView {
    fn from(value: FieldRole) -> Self {
        match value {
            FieldRole::Title => Self::Title,
            FieldRole::Username => Self::Username,
            FieldRole::Password => Self::Password,
            FieldRole::Url => Self::Url,
            FieldRole::Notes => Self::Notes,
            FieldRole::Custom => Self::Custom,
        }
    }
}

impl From<GroupNode> for GroupNodeView {
    fn from(g: GroupNode) -> Self {
        Self {
            id: g.id,
            name: g.name,
            children: g.children.into_iter().map(Into::into).collect(),
            entry_count: g.entry_count,
            remove_menu: g.remove_menu.into(),
        }
    }
}

impl From<EntryDetail> for EntryDetailView {
    fn from(d: EntryDetail) -> Self {
        Self {
            id: d.id,
            fields: d
                .fields
                .into_iter()
                .map(|f| {
                    let role = f.role().into();
                    FieldViewDto {
                        key: f.key,
                        role,
                        protected: f.protected,
                        value: f.value,
                    }
                })
                .collect(),
            tags: d.tags,
            notes: d.notes,
            created_at: d.created_at,
            modified_at: d.modified_at,
        }
    }
}

impl From<UnavailableReason> for UnavailableReasonView {
    fn from(r: UnavailableReason) -> Self {
        match r {
            UnavailableReason::NotFound => Self::NotFound,
            UnavailableReason::PermissionDenied => Self::PermissionDenied,
            UnavailableReason::Unreadable => Self::Unreadable,
            UnavailableReason::AuthExpired => Self::AuthExpired,
            UnavailableReason::NetworkUnavailable => Self::NetworkUnavailable,
        }
    }
}

impl From<UnavailableReasonView> for UnavailableReason {
    fn from(r: UnavailableReasonView) -> Self {
        match r {
            UnavailableReasonView::NotFound => Self::NotFound,
            UnavailableReasonView::PermissionDenied => Self::PermissionDenied,
            UnavailableReasonView::Unreadable => Self::Unreadable,
            UnavailableReasonView::AuthExpired => Self::AuthExpired,
            UnavailableReasonView::NetworkUnavailable => Self::NetworkUnavailable,
        }
    }
}

impl From<KdfKind> for KdfKindView {
    fn from(value: KdfKind) -> Self {
        match value {
            KdfKind::AesKdf => Self::AesKdf,
            KdfKind::Argon2d => Self::Argon2d,
            KdfKind::Argon2id => Self::Argon2id,
        }
    }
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

impl From<ColorStyleView> for ColorStyle {
    fn from(s: ColorStyleView) -> Self {
        match s {
            ColorStyleView::Ocean => Self::Ocean,
            ColorStyleView::Violet => Self::Violet,
            ColorStyleView::Emerald => Self::Emerald,
            ColorStyleView::Terracotta => Self::Terracotta,
            ColorStyleView::Amber => Self::Amber,
            ColorStyleView::Berry => Self::Berry,
        }
    }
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

impl From<AppearanceModeView> for AppearanceMode {
    fn from(mode: AppearanceModeView) -> Self {
        match mode {
            AppearanceModeView::System => Self::System,
            AppearanceModeView::Light => Self::Light,
            AppearanceModeView::Dark => Self::Dark,
        }
    }
}

impl From<SurfaceMaterial> for SurfaceMaterialView {
    fn from(material: SurfaceMaterial) -> Self {
        match material {
            SurfaceMaterial::Liquid => Self::Liquid,
            SurfaceMaterial::Standard => Self::Standard,
        }
    }
}

impl From<SurfaceMaterialView> for SurfaceMaterial {
    fn from(material: SurfaceMaterialView) -> Self {
        match material {
            SurfaceMaterialView::Liquid => Self::Liquid,
            SurfaceMaterialView::Standard => Self::Standard,
        }
    }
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

impl From<IconPackView> for IconPack {
    fn from(pack: IconPackView) -> Self {
        match pack {
            IconPackView::Mingcute => Self::Mingcute,
            IconPackView::Solar => Self::Solar,
            IconPackView::Phosphor => Self::Phosphor,
            IconPackView::Hugeicons => Self::Hugeicons,
        }
    }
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

impl From<IdleTimeoutView> for IdleTimeout {
    fn from(timeout: IdleTimeoutView) -> Self {
        match timeout {
            IdleTimeoutView::OneMinute => Self::OneMinute,
            IdleTimeoutView::FiveMinutes => Self::FiveMinutes,
            IdleTimeoutView::FifteenMinutes => Self::FifteenMinutes,
            IdleTimeoutView::ThirtyMinutes => Self::ThirtyMinutes,
        }
    }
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

impl From<ClipboardTimeoutView> for ClipboardTimeout {
    fn from(timeout: ClipboardTimeoutView) -> Self {
        match timeout {
            ClipboardTimeoutView::FifteenSeconds => Self::FifteenSeconds,
            ClipboardTimeoutView::ThirtySeconds => Self::ThirtySeconds,
            ClipboardTimeoutView::OneMinute => Self::OneMinute,
        }
    }
}

impl From<SettingsProjection> for SettingsProjectionView {
    fn from(projection: SettingsProjection) -> Self {
        Self {
            color_style: projection.color_style.into(),
            appearance_mode: projection.appearance_mode.into(),
            surface_material: projection.surface_material.into(),
            icon_pack: projection.icon_pack.into(),
            idle_timeout: projection.idle_timeout.into(),
            lock_on_screen_sleep: projection.lock_on_screen_sleep,
            clipboard_timeout: projection.clipboard_timeout.into(),
            diagnostic_logging_enabled: projection.diagnostic_logging_enabled,
            dropbox_enabled: projection.dropbox_enabled,
            has_builtin_dropbox_app_key: projection.has_builtin_dropbox_app_key,
            custom_dropbox_app_key: projection.custom_dropbox_app_key,
            can_change_dropbox_app_key: projection.can_change_dropbox_app_key,
            can_reset_dropbox_app_key: projection.can_reset_dropbox_app_key,
            quick_unlock_configured: projection.quick_unlock_configured,
            can_toggle_quick_unlock: projection.can_toggle_quick_unlock,
        }
    }
}

impl From<SettingsProjection> for AppSettingsView {
    fn from(projection: SettingsProjection) -> Self {
        Self {
            color_style: projection.color_style.into(),
            appearance_mode: projection.appearance_mode.into(),
            surface_material: projection.surface_material.into(),
            icon_pack: projection.icon_pack.into(),
            idle_timeout: projection.idle_timeout.into(),
            lock_on_screen_sleep: projection.lock_on_screen_sleep,
            clipboard_timeout: projection.clipboard_timeout.into(),
            dropbox_enabled: projection.dropbox_enabled,
            has_builtin_dropbox_app_key: projection.has_builtin_dropbox_app_key,
            custom_dropbox_app_key: projection.custom_dropbox_app_key.unwrap_or_default(),
            can_change_dropbox_app_key: projection.can_change_dropbox_app_key,
        }
    }
}

impl From<DropboxSupportError> for DropboxSupportErrorView {
    fn from(error: DropboxSupportError) -> Self {
        match error {
            DropboxSupportError::InvalidAppKey => Self::InvalidAppKey,
            DropboxSupportError::ActiveDropboxVault => Self::ActiveDropboxVault,
            DropboxSupportError::Storage => Self::Storage,
        }
    }
}
