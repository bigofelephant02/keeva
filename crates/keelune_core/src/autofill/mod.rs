//! Chrome native messaging. Only encrypted packets leave the core.

pub(crate) mod channel;
pub(crate) use channel::Identity;
pub use channel::PairingPrompt;
mod matching;
pub(crate) mod registration;
pub(crate) mod runtime;

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum AutofillIssue {
    Directory(crate::FileError),
    SecureStore,
    Connection,
}

#[derive(Default, PartialEq, Eq)]
pub struct AutofillView {
    pub enabled: bool,
    pub authorized: bool,
    pub listening: bool,
    pub busy: bool,
    pub issue: Option<AutofillIssue>,
    pub pairing: Option<PairingPrompt>,
    pub client_ids: Vec<String>,
}
pub(crate) mod requests;
pub(crate) use crate::session::autofill_connection::{Connection, Dispatch};

use crate::SettingsSnapshot;
use serde_json::{Value, json};
use std::path::{Component, Path};

pub const EXTENSION_ORIGIN: &str = "chrome-extension://ilbggiplepcnckedpafmnenhdgjobpab/";
pub const HOST_NAME: &str = "tech.taicheng.keelune";
pub const MANIFEST_FILENAME: &str = "tech.taicheng.keelune.json";

/// Serialize the installed helper path supplied by the application bundle.
pub fn host_manifest(helper: &Path) -> Option<Vec<u8>> {
    let path = helper.to_str()?;
    if !helper.is_absolute()
        || helper.file_name().is_none()
        || path.chars().any(char::is_control)
        || helper.components().any(|part| part == Component::ParentDir)
    {
        return None;
    }
    serde_json::to_vec(&json!({
        "name": HOST_NAME, "description": "Keelune", "path": path,
        "type": "stdio", "allowed_origins": [EXTENSION_ORIGIN]
    }))
    .ok()
}

/// The caller sends this event after authentication and on settings changes
/// when the channel negotiated the appearance capability (bit 3).
pub fn appearance(settings: &SettingsSnapshot) -> Value {
    json!({
        "type": "appearance",
        "colorStyle": settings.color_style,
        "appearanceMode": settings.appearance_mode,
        "iconPack": settings.icon_pack,
        "surfaceMaterial": settings.surface_material
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{AppearanceMode, ColorStyle, IconPack, SurfaceMaterial};

    #[test]
    fn manifest_limits_access_to_the_packaged_extension() {
        let helper = Path::new("/Synthetic/Keelune Test.app/Contents/Helpers/Bridge");
        let bytes = host_manifest(helper).unwrap();
        let manifest: Value = serde_json::from_slice(&bytes).unwrap();
        assert_eq!(
            manifest,
            json!({
                "name": "tech.taicheng.keelune", "description": "Keelune", "path": helper,
                "type": "stdio", "allowed_origins": ["chrome-extension://ilbggiplepcnckedpafmnenhdgjobpab/"]
            })
        );
        for path in ["relative/Bridge", "/", "/Helpers/../Bridge", "/Bad\0Path"] {
            assert!(host_manifest(Path::new(path)).is_none());
        }
    }

    #[test]
    fn appearance_only_exposes_render_settings() {
        let mut settings = SettingsSnapshot::default();
        assert_eq!(
            appearance(&settings),
            json!({"type":"appearance", "colorStyle":"ocean",
            "appearanceMode":"system", "iconPack":"mingcute", "surfaceMaterial":"liquid"})
        );
        settings.color_style = ColorStyle::Violet;
        settings.appearance_mode = AppearanceMode::Dark;
        settings.icon_pack = IconPack::Solar;
        settings.surface_material = SurfaceMaterial::Standard;
        assert_eq!(
            appearance(&settings),
            json!({"type":"appearance", "colorStyle":"violet",
            "appearanceMode":"dark", "iconPack":"solar", "surfaceMaterial":"standard"})
        );
    }
}
