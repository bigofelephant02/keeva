//! 应用设置（product.md §11）。持久化到 `dir/settings.json`，与最近列表同目录。
//! 文件缺失或损坏时用默认值；未知字段忽略，便于以后增加设置项。

use std::fs;
use std::io::{self, Write};
use std::path::PathBuf;
use std::sync::{Mutex, MutexGuard};

use serde::{Deserialize, Serialize};

const FILE_NAME: &str = "settings.json";
const TEMP_NAME: &str = "settings.json.tmp";

/// 配色风格（design/tokens.json styles）。
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ColorStyle {
    /// 默认：Tailwind 色板。
    #[default]
    Standard,
    /// MD3 Vibrant：表面带主色调。
    Vibrant,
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
    pub color_style: ColorStyle,
    pub appearance_mode: AppearanceMode,
    pub idle_timeout: IdleTimeout,
    pub lock_on_screen_sleep: bool,
    pub clipboard_timeout: ClipboardTimeout,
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

    /// 修改并保存。保存失败时内存中的值仍然生效，返回错误供调用方提示。
    pub fn set_color_style(&self, style: ColorStyle) -> io::Result<()> {
        self.update(|s| s.color_style = style)
    }

    /// 在同一把锁下更新运行状态和磁盘设置，保持不同窗口的修改顺序。
    pub(crate) fn update(&self, change: impl FnOnce(&mut SettingsSnapshot)) -> io::Result<()> {
        let mut s = self.lock();
        change(&mut s);
        self.save(&s)
    }

    fn lock(&self) -> MutexGuard<'_, SettingsSnapshot> {
        self.state.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// 先写临时文件并 sync，再 rename 覆盖。
    fn save(&self, s: &SettingsSnapshot) -> io::Result<()> {
        fs::create_dir_all(&self.dir)?;
        let bytes = serde_json::to_vec_pretty(s).map_err(io::Error::other)?;
        let temp = self.dir.join(TEMP_NAME);
        {
            let mut file = fs::File::create(&temp)?;
            file.write_all(&bytes)?;
            file.sync_all()?;
        }
        fs::rename(&temp, self.dir.join(FILE_NAME))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::recent::tests::temp_dir;

    #[test]
    fn defaults_when_missing_and_persists_changes() {
        let dir = temp_dir();
        let s = AppSettings::load(dir.clone());
        assert_eq!(s.snapshot(), SettingsSnapshot::default());
        s.set_color_style(ColorStyle::Vibrant).unwrap();
        s.update(|s| s.appearance_mode = AppearanceMode::Dark)
            .unwrap();
        let reloaded = AppSettings::load(dir.clone()).snapshot();
        assert_eq!(reloaded.color_style, ColorStyle::Vibrant);
        assert_eq!(reloaded.appearance_mode, AppearanceMode::Dark);
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn corrupted_or_unknown_falls_back_to_default() {
        let dir = temp_dir();
        fs::create_dir_all(&dir).unwrap();
        fs::write(dir.join(FILE_NAME), b"{not json").unwrap();
        assert_eq!(
            AppSettings::load(dir.clone()).color_style(),
            ColorStyle::Standard
        );
        fs::write(dir.join(FILE_NAME), br#"{"color_style":"neon","x":1}"#).unwrap();
        assert_eq!(
            AppSettings::load(dir.clone()).color_style(),
            ColorStyle::Standard
        );
        fs::write(dir.join(FILE_NAME), br#"{"color_style":"vibrant","x":1}"#).unwrap();
        assert_eq!(
            AppSettings::load(dir.clone()).snapshot(),
            SettingsSnapshot {
                color_style: ColorStyle::Vibrant,
                ..SettingsSnapshot::default()
            }
        );
        fs::remove_dir_all(dir).unwrap();
    }
}
