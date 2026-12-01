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

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct SettingsSnapshot {
    #[serde(deserialize_with = "deserialize_color_style")]
    pub color_style: ColorStyle,
    pub appearance_mode: AppearanceMode,
    pub idle_timeout: IdleTimeout,
    pub lock_on_screen_sleep: bool,
    pub clipboard_timeout: ClipboardTimeout,
}

// Read the whole field before applying the fallback so other settings survive.
fn deserialize_color_style<'de, D>(deserializer: D) -> Result<ColorStyle, D::Error>
where
    D: serde::Deserializer<'de>,
{
    let value = serde_json::Value::deserialize(deserializer)?;
    Ok(ColorStyle::deserialize(value).unwrap_or_default())
}

impl Default for SettingsSnapshot {
    fn default() -> Self {
        Self {
            color_style: ColorStyle::default(),
            appearance_mode: AppearanceMode::default(),
            idle_timeout: IdleTimeout::default(),
            lock_on_screen_sleep: true,
            clipboard_timeout: ClipboardTimeout::default(),
        }
    }
}

/// 线程安全的应用设置。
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
        *self.lock()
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
        let mut next = *current;
        change(&mut next);
        write_json(&self.dir.join(FILE_NAME), &next)?;
        *current = next;
        // Runtime changes must follow the order of committed settings.
        after_commit();
        Ok(())
    }

    fn lock(&self) -> MutexGuard<'_, SettingsSnapshot> {
        self.state.lock().unwrap_or_else(|e| e.into_inner())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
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
                },
                "unsupported color {color} should only reset the color style"
            );
        }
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
}
