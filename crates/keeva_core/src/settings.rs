//! 应用设置（product.md §11）。持久化到 `dir/settings.json`，与最近列表同目录。
//! 文件缺失或损坏时用默认值；未知字段忽略，便于以后增加设置项。

use crate::storage::write_json;
use std::fs;
use std::io;
use std::path::PathBuf;
use std::sync::{Mutex, MutexGuard};

use serde::{Deserialize, Serialize};

const FILE_NAME: &str = "settings.json";

/// 配色风格（design/tokens.json styles）。
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ColorStyle {
    #[default]
    Ocean,
    Violet,
    Emerald,
    Terracotta,
    Amber,
    Berry,
}

/// 应用亮度偏好。跟随系统时由宿主提供当前亮度。
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AppearanceMode {
    #[default]
    System,
    Light,
    Dark,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SurfaceMaterial {
    #[default]
    Liquid,
    Standard,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum IconPack {
    #[default]
    Mingcute,
    Solar,
    Phosphor,
    Hugeicons,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum UnlockLanding {
    #[default]
    All,
    Totp,
    LastSection,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum StableSection {
    #[default]
    All,
    Favorites,
    Totp,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum IdleTimeout {
    OneMinute,
    #[default]
    FiveMinutes,
    FifteenMinutes,
    ThirtyMinutes,
}

impl IdleTimeout {
    pub(crate) const fn as_ms(self) -> u64 {
        let minutes = match self {
            Self::OneMinute => 1,
            Self::FiveMinutes => 5,
            Self::FifteenMinutes => 15,
            Self::ThirtyMinutes => 30,
        };
        minutes * 60_000
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ClipboardTimeout {
    FifteenSeconds,
    #[default]
    ThirtySeconds,
    OneMinute,
}

impl ClipboardTimeout {
    pub(crate) const fn as_ms(self) -> u64 {
        let seconds = match self {
            Self::FifteenSeconds => 15,
            Self::ThirtySeconds => 30,
            Self::OneMinute => 60,
        };
        seconds * 1000
    }
}

#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct SettingsSnapshot {
    #[serde(deserialize_with = "deserialize_preference")]
    pub color_style: ColorStyle,
    pub appearance_mode: AppearanceMode,
    #[serde(deserialize_with = "deserialize_preference")]
    pub surface_material: SurfaceMaterial,
    #[serde(deserialize_with = "deserialize_preference")]
    pub icon_pack: IconPack,
    #[serde(deserialize_with = "deserialize_preference")]
    pub unlock_landing: UnlockLanding,
    #[serde(deserialize_with = "deserialize_preference")]
    pub last_stable_section: StableSection,
    pub idle_timeout: IdleTimeout,
    pub lock_on_screen_sleep: bool,
    pub clipboard_timeout: ClipboardTimeout,
    #[serde(default)]
    pub diagnostic_logging_enabled: bool,
    #[serde(default)]
    pub dropbox_app_key: Option<String>,
}

impl std::fmt::Debug for SettingsSnapshot {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("SettingsSnapshot")
            .field("color_style", &self.color_style)
            .field("appearance_mode", &self.appearance_mode)
            .field("surface_material", &self.surface_material)
            .field("icon_pack", &self.icon_pack)
            .field("unlock_landing", &self.unlock_landing)
            .field("last_stable_section", &self.last_stable_section)
            .field("idle_timeout", &self.idle_timeout)
            .field("lock_on_screen_sleep", &self.lock_on_screen_sleep)
            .field("clipboard_timeout", &self.clipboard_timeout)
            .field(
                "diagnostic_logging_enabled",
                &self.diagnostic_logging_enabled,
            )
            .field("dropbox_app_key_present", &self.dropbox_app_key.is_some())
            .finish()
    }
}

impl SettingsSnapshot {
    pub fn custom_dropbox_app_key(&self) -> Option<&str> {
        self.dropbox_app_key
            .as_deref()
            .and_then(crate::remote::sanitize_dropbox_app_key)
    }

    pub fn effective_dropbox_app_key<'a>(&'a self, builtin: Option<&'a str>) -> Option<&'a str> {
        self.custom_dropbox_app_key()
            .or_else(|| builtin.and_then(crate::remote::sanitize_dropbox_app_key))
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DropboxSupportError {
    InvalidAppKey,
    ActiveDropboxVault,
    Storage,
}

impl std::fmt::Display for DropboxSupportError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(match self {
            Self::InvalidAppKey => "Dropbox application key is invalid",
            Self::ActiveDropboxVault => {
                "an unlocked Dropbox vault prevents changing the Dropbox application key"
            }
            Self::Storage => "Dropbox application settings could not be saved",
        })
    }
}

impl std::error::Error for DropboxSupportError {}

impl From<io::Error> for DropboxSupportError {
    fn from(_: io::Error) -> Self {
        Self::Storage
    }
}

// Read the whole field before applying the fallback so other settings survive.
fn deserialize_preference<'de, D, T>(deserializer: D) -> Result<T, D::Error>
where
    T: serde::de::DeserializeOwned + Default,
    D: serde::Deserializer<'de>,
{
    let value = serde_json::Value::deserialize(deserializer)?;
    Ok(T::deserialize(value).unwrap_or_default())
}

impl Default for SettingsSnapshot {
    fn default() -> Self {
        Self {
            color_style: ColorStyle::default(),
            appearance_mode: AppearanceMode::default(),
            surface_material: SurfaceMaterial::default(),
            icon_pack: IconPack::default(),
            unlock_landing: UnlockLanding::default(),
            last_stable_section: StableSection::default(),
            idle_timeout: IdleTimeout::default(),
            lock_on_screen_sleep: true,
            clipboard_timeout: ClipboardTimeout::default(),
            diagnostic_logging_enabled: false,
            dropbox_app_key: None,
        }
    }
}

pub struct AppSettings {
    dir: PathBuf,
    state: Mutex<SettingsSnapshot>,
}

impl AppSettings {
    /// 读取 `dir/settings.json`；缺失或损坏时用默认值。
    pub fn load(dir: PathBuf) -> Self {
        let state = fs::read(dir.join(FILE_NAME))
            .ok()
            .and_then(|b| serde_json::from_slice::<SettingsSnapshot>(&b).ok())
            .unwrap_or_default();
        Self {
            dir,
            state: Mutex::new(state),
        }
    }

    pub fn color_style(&self) -> ColorStyle {
        self.snapshot().color_style
    }

    pub fn snapshot(&self) -> SettingsSnapshot {
        self.lock().clone()
    }

    /// 仅在保存成功后发布新设置。
    pub fn set_color_style(&self, style: ColorStyle) -> io::Result<()> {
        self.update(|s| s.color_style = style)
    }

    pub(crate) fn update(&self, change: impl FnOnce(&mut SettingsSnapshot)) -> io::Result<()> {
        self.update_then(change, || {})
    }

    pub(crate) fn update_then(
        &self,
        change: impl FnOnce(&mut SettingsSnapshot),
        after_commit: impl FnOnce(),
    ) -> io::Result<()> {
        let mut current = self.lock();
        let mut next = current.clone();
        change(&mut next);
        write_json(&self.dir.join(FILE_NAME), &next)?;
        *current = next;
        // Runtime changes must follow the order of committed settings.
        after_commit();
        Ok(())
    }

    /// Hold settings before the session guard through validation, persistence and publication.
    pub(crate) fn update_guarded<G, R>(
        &self,
        acquire: impl FnOnce() -> G,
        change: impl FnOnce(&mut SettingsSnapshot, &mut G) -> Result<(), DropboxSupportError>,
        after_commit: impl FnOnce(&SettingsSnapshot, &mut G) -> R,
    ) -> Result<R, DropboxSupportError> {
        let mut current = self.lock();
        let mut guard = acquire();
        let mut next = current.clone();
        change(&mut next, &mut guard)?;
        write_json(&self.dir.join(FILE_NAME), &next)?;
        *current = next;
        Ok(after_commit(&current, &mut guard))
    }

    fn lock(&self) -> MutexGuard<'_, SettingsSnapshot> {
        self.state.lock().unwrap_or_else(|e| e.into_inner())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn builtin_dropbox_app_key_is_active_before_and_after_loading_app_data() {
        for invalid in [None, Some("   ".into()), Some("synthetic\nkey".into())] {
            let unconfigured = crate::Core::with_config(crate::remote::CoreConfig {
                dropbox_client_id: invalid,
            });
            assert!(!unconfigured.has_builtin_dropbox_app_key());
            assert!(!unconfigured.is_dropbox_enabled());
            assert!(unconfigured.active_dropbox_app_key().is_none());
            assert!(unconfigured.custom_dropbox_app_key().is_none());
        }

        let dir = tempfile::tempdir().unwrap();
        let core = crate::Core::with_config(crate::remote::CoreConfig {
            dropbox_client_id: Some("  synthetic-build-client-id  ".into()),
        });
        assert!(core.has_builtin_dropbox_app_key());
        assert!(core.is_dropbox_enabled());
        assert_eq!(
            core.active_dropbox_app_key().as_deref(),
            Some("synthetic-build-client-id")
        );
        assert!(core.custom_dropbox_app_key().is_none());

        core.start(dir.path().to_owned());
        assert!(core.has_builtin_dropbox_app_key());
        assert!(core.is_dropbox_enabled());
        assert_eq!(
            core.active_dropbox_app_key().as_deref(),
            Some("synthetic-build-client-id")
        );
        let auth = core.begin_dropbox_auth().unwrap();
        let [
            keeva_platform::Effect::WakeAt { .. },
            keeva_platform::Effect::OpenWebAuth { auth_url, .. },
        ] = auth.effects.as_slice()
        else {
            panic!(
                "Dropbox auth must schedule a wake timer before opening web auth with the built-in client_id"
            );
        };
        let parsed = url::Url::parse(auth_url).unwrap();
        assert_eq!(
            parsed
                .query_pairs()
                .find(|(k, _)| k == "client_id")
                .map(|(_, v)| v.into_owned())
                .as_deref(),
            Some("synthetic-build-client-id")
        );
    }

    #[test]
    fn custom_dropbox_app_key_overrides_builtin_validates_and_clears_back_to_builtin() {
        let dir = tempfile::tempdir().unwrap();
        let builtin_config = crate::remote::CoreConfig {
            dropbox_client_id: Some("synthetic-builtin-id".into()),
        };
        let core = crate::Core::with_config(builtin_config.clone());
        core.start(dir.path().to_owned());

        for invalid in [
            "synthetic\nkey",
            "synthetic\tkey",
            "synthetic\rkey",
            "synthetic\u{7f}key",
            "\n",
        ] {
            assert_eq!(
                core.set_custom_dropbox_app_key(Some(invalid)),
                Err(DropboxSupportError::InvalidAppKey)
            );
        }
        let oversized = "x".repeat(257);
        assert_eq!(
            core.set_custom_dropbox_app_key(Some(&oversized)),
            Err(DropboxSupportError::InvalidAppKey)
        );
        assert_eq!(
            core.set_custom_dropbox_app_key(Some(&format!("  {oversized}  "))),
            Err(DropboxSupportError::InvalidAppKey)
        );
        assert_eq!(
            core.active_dropbox_app_key().as_deref(),
            Some("synthetic-builtin-id")
        );

        let max_len_key = "k".repeat(256);
        core.set_custom_dropbox_app_key(Some(&format!("  {max_len_key}  ")))
            .unwrap();
        assert_eq!(
            core.custom_dropbox_app_key().as_deref(),
            Some(max_len_key.as_str())
        );
        assert_eq!(
            core.active_dropbox_app_key().as_deref(),
            Some(max_len_key.as_str())
        );

        core.set_custom_dropbox_app_key(Some("  synthetic-custom-id  "))
            .unwrap();
        assert!(core.is_dropbox_enabled());
        assert!(core.has_builtin_dropbox_app_key());
        assert_eq!(
            core.custom_dropbox_app_key().as_deref(),
            Some("synthetic-custom-id")
        );
        assert_eq!(
            core.active_dropbox_app_key().as_deref(),
            Some("synthetic-custom-id")
        );

        let restored = crate::Core::with_config(builtin_config.clone());
        restored.start(dir.path().to_owned());
        assert_eq!(
            restored.custom_dropbox_app_key().as_deref(),
            Some("synthetic-custom-id")
        );
        assert_eq!(
            restored.active_dropbox_app_key().as_deref(),
            Some("synthetic-custom-id")
        );

        for clear in [Some("   "), Some(""), None] {
            core.set_custom_dropbox_app_key(Some("synthetic-custom-id"))
                .unwrap();
            core.set_custom_dropbox_app_key(clear).unwrap();
            assert!(core.custom_dropbox_app_key().is_none());
            assert!(core.is_dropbox_enabled());
            assert_eq!(
                core.active_dropbox_app_key().as_deref(),
                Some("synthetic-builtin-id"),
                "clearing custom key must fall back to built-in key"
            );
        }

        let no_builtin = crate::Core::with_config(crate::remote::CoreConfig::default());
        no_builtin.start(dir.path().to_owned());
        assert!(!no_builtin.has_builtin_dropbox_app_key());
        assert!(!no_builtin.is_dropbox_enabled());
        assert!(no_builtin.active_dropbox_app_key().is_none());
        no_builtin
            .set_custom_dropbox_app_key(Some("  synthetic-only-custom  "))
            .unwrap();
        assert!(no_builtin.is_dropbox_enabled());
        assert_eq!(
            no_builtin.active_dropbox_app_key().as_deref(),
            Some("synthetic-only-custom")
        );
        no_builtin.set_custom_dropbox_app_key(None).unwrap();
        assert!(!no_builtin.is_dropbox_enabled());
        assert!(no_builtin.active_dropbox_app_key().is_none());
    }

    #[test]
    fn legacy_dropbox_enabled_false_json_deserializes_and_uses_builtin_or_custom_key() {
        let dir = tempfile::tempdir().unwrap();
        fs::write(
            dir.path().join(FILE_NAME),
            br#"{"appearance_mode":"dark","dropbox_enabled":false,"dropbox_app_key":null}"#,
        )
        .unwrap();
        let legacy = AppSettings::load(dir.path().to_owned()).snapshot();
        assert_eq!(legacy.appearance_mode, AppearanceMode::Dark);
        assert!(legacy.dropbox_app_key.is_none());
        assert!(legacy.custom_dropbox_app_key().is_none());
        assert_eq!(
            legacy.effective_dropbox_app_key(Some("synthetic-builtin-id")),
            Some("synthetic-builtin-id")
        );
        assert_eq!(legacy.effective_dropbox_app_key(None), None);

        let core = crate::Core::with_config(crate::remote::CoreConfig {
            dropbox_client_id: Some("synthetic-builtin-id".into()),
        });
        core.start(dir.path().to_owned());
        assert!(core.is_dropbox_enabled());
        assert_eq!(
            core.active_dropbox_app_key().as_deref(),
            Some("synthetic-builtin-id")
        );

        let dir_with_custom = tempfile::tempdir().unwrap();
        fs::write(
            dir_with_custom.path().join(FILE_NAME),
            br#"{"appearance_mode":"light","dropbox_enabled":false,"dropbox_app_key":"  synthetic-legacy-custom  "}"#,
        )
        .unwrap();
        let legacy_custom = AppSettings::load(dir_with_custom.path().to_owned()).snapshot();
        assert_eq!(
            legacy_custom.custom_dropbox_app_key(),
            Some("synthetic-legacy-custom")
        );
        assert_eq!(
            legacy_custom.effective_dropbox_app_key(Some("synthetic-builtin-id")),
            Some("synthetic-legacy-custom")
        );

        let debug = format!("{legacy_custom:?}");
        assert!(debug.contains("dropbox_app_key_present: true"));
        assert!(
            !debug.contains("synthetic-legacy-custom"),
            "settings Debug must redact the application key"
        );
    }

    #[test]
    fn failed_dropbox_settings_write_keeps_active_key_and_pending_authorization() {
        let dir = tempfile::tempdir().unwrap();
        let core = crate::Core::with_config(crate::remote::CoreConfig::default());
        core.start(dir.path().to_owned());
        core.set_custom_dropbox_app_key(Some("synthetic-client-id"))
            .unwrap();
        core.begin_dropbox_auth().unwrap();
        let path = dir.path().join(FILE_NAME);
        fs::remove_file(&path).unwrap();
        fs::create_dir(&path).unwrap();
        assert!(matches!(
            core.set_custom_dropbox_app_key(None),
            Err(DropboxSupportError::Storage)
        ));
        assert!(core.is_dropbox_enabled());
        assert_eq!(
            core.active_dropbox_app_key().as_deref(),
            Some("synthetic-client-id")
        );
        assert!(
            matches!(
                core.begin_dropbox_auth(),
                Err(crate::remote::RemoteError::Busy)
            ),
            "a failed settings write must not revoke the pending authorization"
        );
    }

    #[test]
    fn defaults_to_ocean_when_missing() {
        let dir = tempfile::tempdir().unwrap();
        assert_eq!(
            AppSettings::load(dir.path().to_owned()).color_style(),
            ColorStyle::Ocean
        );
    }

    #[test]
    fn color_styles_persist_and_reload_without_changing_appearance() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join(FILE_NAME);
        fs::write(&path, br#"{"appearance_mode":"dark"}"#).unwrap();
        let settings = AppSettings::load(dir.path().to_owned());
        assert_eq!(settings.color_style(), ColorStyle::Ocean);

        for (style, name) in [
            (ColorStyle::Violet, "violet"),
            (ColorStyle::Emerald, "emerald"),
            (ColorStyle::Terracotta, "terracotta"),
            (ColorStyle::Amber, "amber"),
            (ColorStyle::Berry, "berry"),
            (ColorStyle::Ocean, "ocean"),
        ] {
            settings.set_color_style(style).unwrap();

            let saved: serde_json::Value =
                serde_json::from_slice(&fs::read(&path).unwrap()).unwrap();
            assert_eq!(saved["color_style"], name);
            assert_eq!(
                AppSettings::load(dir.path().to_owned()).snapshot(),
                SettingsSnapshot {
                    color_style: style,
                    appearance_mode: AppearanceMode::Dark,
                    ..SettingsSnapshot::default()
                },
                "color {name} should reload without changing appearance"
            );
        }
    }

    #[test]
    fn failed_settings_write_keeps_published_value_and_unrelated_temp_file() {
        let dir = tempfile::tempdir().unwrap();
        let settings = AppSettings::load(dir.path().to_owned());
        settings.set_color_style(ColorStyle::Violet).unwrap();
        let destination = dir.path().join(FILE_NAME);
        fs::remove_file(&destination).unwrap();
        fs::create_dir(&destination).unwrap();
        let unrelated = dir.path().join("settings.json.tmp");
        fs::write(&unrelated, b"unrelated fixture").unwrap();

        assert!(settings.set_color_style(ColorStyle::Ocean).is_err());
        assert_eq!(settings.color_style(), ColorStyle::Violet);
        assert_eq!(fs::read(unrelated).unwrap(), b"unrelated fixture");
        assert_eq!(fs::read_dir(dir.path()).unwrap().count(), 2);
    }

    #[test]
    fn unsupported_color_preserves_other_settings() {
        let dir = tempfile::tempdir().unwrap();
        for color in ["standard", "vibrant", "neon"] {
            let json = serde_json::json!({
                "color_style": color,
                "appearance_mode": "dark",
                "idle_timeout": "fifteen_minutes",
                "lock_on_screen_sleep": false,
                "clipboard_timeout": "one_minute",
            });
            fs::write(dir.path().join(FILE_NAME), json.to_string()).unwrap();

            assert_eq!(
                AppSettings::load(dir.path().to_owned()).snapshot(),
                SettingsSnapshot {
                    color_style: ColorStyle::default(),
                    appearance_mode: AppearanceMode::Dark,
                    idle_timeout: IdleTimeout::FifteenMinutes,
                    lock_on_screen_sleep: false,
                    clipboard_timeout: ClipboardTimeout::OneMinute,
                    ..SettingsSnapshot::default()
                },
                "unsupported color {color} should only reset the color style"
            );
        }
    }

    #[test]
    fn old_settings_gain_default_material_and_icons_when_saved() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join(FILE_NAME);
        fs::write(
            &path,
            br#"{"appearance_mode":"dark","lock_on_screen_sleep":false}"#,
        )
        .unwrap();
        let settings = AppSettings::load(dir.path().to_owned());
        settings.set_color_style(ColorStyle::Violet).unwrap();
        let saved: serde_json::Value = serde_json::from_slice(&fs::read(path).unwrap()).unwrap();
        assert_eq!(saved["surface_material"], "liquid");
        assert_eq!(saved["icon_pack"], "mingcute");
        assert_eq!(saved["appearance_mode"], "dark");
        assert_eq!(saved["lock_on_screen_sleep"], false);
    }

    #[test]
    fn unsupported_material_or_icons_only_reset_the_affected_preference() {
        let dir = tempfile::tempdir().unwrap();
        for (material, icons, expected_material, expected_icons) in [
            ("unknown", "solar", SurfaceMaterial::Liquid, IconPack::Solar),
            (
                "standard",
                "unknown",
                SurfaceMaterial::Standard,
                IconPack::Mingcute,
            ),
        ] {
            let json = serde_json::json!({
                "surface_material": material,
                "icon_pack": icons,
                "color_style": "violet",
                "appearance_mode": "dark",
                "idle_timeout": "fifteen_minutes",
                "lock_on_screen_sleep": false,
                "clipboard_timeout": "one_minute",
            });
            fs::write(dir.path().join(FILE_NAME), json.to_string()).unwrap();
            assert_eq!(
                AppSettings::load(dir.path().to_owned()).snapshot(),
                SettingsSnapshot {
                    surface_material: expected_material,
                    icon_pack: expected_icons,
                    color_style: ColorStyle::Violet,
                    appearance_mode: AppearanceMode::Dark,
                    idle_timeout: IdleTimeout::FifteenMinutes,
                    lock_on_screen_sleep: false,
                    clipboard_timeout: ClipboardTimeout::OneMinute,
                    diagnostic_logging_enabled: false,
                    ..SettingsSnapshot::default()
                }
            );
        }
    }

    #[test]
    fn material_and_icon_changes_persist_independently_and_only_on_success() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join(FILE_NAME);
        let core = crate::Core::new();
        core.start(dir.path().to_owned());
        for material in [SurfaceMaterial::Standard, SurfaceMaterial::Liquid] {
            assert!(core.set_surface_material(material));
            for pack in [
                IconPack::Solar,
                IconPack::Phosphor,
                IconPack::Hugeicons,
                IconPack::Mingcute,
            ] {
                assert!(core.set_icon_pack(pack));
                let expected = SettingsSnapshot {
                    surface_material: material,
                    icon_pack: pack,
                    ..SettingsSnapshot::default()
                };
                assert_eq!(core.settings(), expected);
                assert_eq!(
                    AppSettings::load(dir.path().to_owned()).snapshot(),
                    expected
                );
            }
        }
        fs::remove_file(&path).unwrap();
        fs::create_dir(&path).unwrap();
        let previous = core.settings();
        assert!(!core.set_surface_material(SurfaceMaterial::Standard));
        assert!(!core.set_icon_pack(IconPack::Phosphor));
        assert_eq!(core.settings(), previous);
    }

    #[test]
    fn corrupted_file_falls_back_to_defaults() {
        let dir = tempfile::tempdir().unwrap();
        fs::write(dir.path().join(FILE_NAME), b"{not json").unwrap();
        assert_eq!(
            AppSettings::load(dir.path().to_owned()).snapshot(),
            SettingsSnapshot::default()
        );
    }

    #[test]
    fn diagnostic_logging_defaults_off_and_persists_when_toggled() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join(FILE_NAME);
        fs::write(
            &path,
            br#"{"appearance_mode":"dark","lock_on_screen_sleep":false}"#,
        )
        .unwrap();
        let loaded = AppSettings::load(dir.path().to_owned());
        assert!(!loaded.snapshot().diagnostic_logging_enabled);

        let core = crate::Core::new();
        core.start(dir.path().to_owned());
        assert!(!core.settings().diagnostic_logging_enabled);
        assert!(core.set_diagnostic_logging_enabled(true));
        assert!(core.settings().diagnostic_logging_enabled);
        assert!(
            AppSettings::load(dir.path().to_owned())
                .snapshot()
                .diagnostic_logging_enabled
        );

        assert!(core.set_diagnostic_logging_enabled(false));
        assert!(!core.settings().diagnostic_logging_enabled);
        assert!(
            !AppSettings::load(dir.path().to_owned())
                .snapshot()
                .diagnostic_logging_enabled
        );

        fs::remove_file(&path).unwrap();
        fs::create_dir(&path).unwrap();
        assert!(!core.set_diagnostic_logging_enabled(true));
        assert!(!core.settings().diagnostic_logging_enabled);
    }

    #[test]
    fn unlock_landing_and_stable_section_persist_and_fallback_on_corrupt_values() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join(FILE_NAME);
        fs::write(
            &path,
            br#"{"unlock_landing":"bogus","last_stable_section":"invalid","appearance_mode":"dark"}"#,
        )
        .unwrap();
        let loaded = AppSettings::load(dir.path().to_owned()).snapshot();
        assert_eq!(loaded.unlock_landing, UnlockLanding::All);
        assert_eq!(loaded.last_stable_section, StableSection::All);
        assert_eq!(loaded.appearance_mode, AppearanceMode::Dark);

        let core = crate::Core::new();
        core.start(dir.path().to_owned());
        assert!(core.set_unlock_landing(UnlockLanding::Totp));
        assert_eq!(
            core.settings_projection().unlock_landing,
            UnlockLanding::Totp
        );
        assert_eq!(
            AppSettings::load(dir.path().to_owned())
                .snapshot()
                .unlock_landing,
            UnlockLanding::Totp
        );
        assert!(core.set_unlock_landing(UnlockLanding::LastSection));
        assert_eq!(
            AppSettings::load(dir.path().to_owned())
                .snapshot()
                .unlock_landing,
            UnlockLanding::LastSection
        );
    }
}
