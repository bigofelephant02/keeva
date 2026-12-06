//! Chrome native messaging. Only encrypted packets leave the core.

pub(crate) mod channel;
pub(crate) use channel::Identity;
pub use channel::PairingPrompt;
pub(crate) mod matching;
pub(crate) mod registration;
pub(crate) mod runtime;
pub(crate) mod web_totp;

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum AutofillIssue {
    SecureStore,
    Connection,
}

#[derive(Default, PartialEq, Eq)]
pub struct AutofillView {
    pub enabled: bool,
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

pub const EXTENSION_ORIGIN: &str = "chrome-extension://ilbggiplepcnckedpafmnenhdgjobpab/";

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
