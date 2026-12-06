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

pub(crate) struct PendingWebDecode {
    pub(crate) connection_id: String,
    pub(crate) serial: crate::Token,
    pub(crate) request_id: String,
    pub(crate) bind_id: String,
    pub(crate) bytes: crate::Zeroizing<Vec<u8>>,
    pub(crate) started: std::time::Instant,
    pub(crate) now: u64,
}

pub(crate) fn decode_web_image(
    bytes: &[u8],
) -> Result<crate::totp::qr::DecodedTotp, crate::totp::qr::DecodeError> {
    #[cfg(test)]
    if let Some(result) = decode_test::decode(bytes) {
        return result;
    }
    crate::totp::qr::decode(
        bytes,
        &crate::totp::qr::Limits {
            max_bytes: web_totp::MAX_UPLOAD_BYTES,
            ..Default::default()
        },
    )
}

#[cfg(test)]
pub(crate) mod decode_test {
    use std::cell::RefCell;
    type Decoder = Box<
        dyn FnOnce(&[u8]) -> Result<crate::totp::qr::DecodedTotp, crate::totp::qr::DecodeError>,
    >;
    std::thread_local! {
        static DECODER: RefCell<Option<Decoder>> = const { RefCell::new(None) };
        static FINISH_TIME: std::cell::Cell<Option<u64>> = const { std::cell::Cell::new(None) };
    }
    pub(crate) fn install_finish_time(now: u64) {
        FINISH_TIME.with(|slot| slot.set(Some(now)));
    }
    pub(crate) fn finish_time(now: u64) -> u64 {
        FINISH_TIME.with(|slot| slot.take()).unwrap_or(now)
    }
    pub(crate) fn install(decoder: Decoder) {
        DECODER.with(|slot| *slot.borrow_mut() = Some(decoder));
    }
    pub(super) fn decode(
        bytes: &[u8],
    ) -> Option<Result<crate::totp::qr::DecodedTotp, crate::totp::qr::DecodeError>> {
        DECODER
            .with(|slot| slot.borrow_mut().take())
            .map(|decoder| decoder(bytes))
    }
}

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
