//! Chrome native messaging. Only encrypted packets leave the core.

pub(crate) mod channel;
pub(crate) use channel::Identity;
pub use channel::PairingPrompt;
pub(crate) mod lookup;
pub(crate) mod matching;
pub mod passkey_session;
pub mod protocol_constants;
pub(crate) mod registration;
pub(crate) mod runtime;
pub mod system;
pub mod web_passkey;
pub use web_passkey::{WebPasskeyCreatePhase, WebPasskeyCreateView};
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
    pub(crate) started_monotonic_ms: u64,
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

pub use protocol_constants::EXTENSION_ORIGIN;
pub(crate) const OTP_FIELD: &str = "otp";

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
    fn otp_field_constant_keeps_real_kdbx_key() {
        assert_eq!(OTP_FIELD, "otp");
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

    #[test]
    fn protocol_config_json_matches_rust_constants_and_settings_variants() {
        let parsed: Value =
            serde_json::from_str(protocol_constants::protocol_config_json()).unwrap();
        assert_eq!(
            parsed["MAX_NOISE_BYTES"],
            protocol_constants::MAX_NOISE_BYTES
        );
        assert_eq!(
            parsed["MAX_NOISE_PLAINTEXT_BYTES"],
            protocol_constants::MAX_NOISE_PLAINTEXT_BYTES
        );
        assert_eq!(
            parsed["MAX_NOISE_BASE64URL_BYTES"],
            protocol_constants::MAX_NOISE_BASE64URL_BYTES
        );
        assert_eq!(parsed["MAX_IPC_BYTES"], protocol_constants::MAX_IPC_BYTES);
        assert_eq!(
            parsed["MAX_CAPTURE_BYTES"],
            protocol_constants::MAX_CAPTURE_BYTES
        );
        assert_eq!(parsed["CHUNK_BYTES"], protocol_constants::CHUNK_BYTES);
        assert_eq!(parsed["MAX_CHUNKS"], protocol_constants::MAX_CHUNKS);
        assert_eq!(parsed["MAX_URL_BYTES"], protocol_constants::MAX_URL_BYTES);
        assert_eq!(parsed["MAX_EDGE_PX"], protocol_constants::MAX_EDGE_PX);
        assert_eq!(
            parsed["CAPABILITY_MASK"],
            protocol_constants::CAPABILITY_MASK
        );
        assert_eq!(
            parsed["CONNECT_TIMEOUT_MS"],
            protocol_constants::CONNECT_TIMEOUT_MS
        );
        assert_eq!(
            parsed["ENROLLMENT_TIMEOUT_MS"],
            protocol_constants::ENROLLMENT_TIMEOUT_MS
        );
        assert_eq!(
            parsed["REQUEST_LIFETIME_MS"],
            protocol_constants::REQUEST_LIFETIME_MS
        );
        assert_eq!(
            parsed["UPLOAD_TIMEOUT_MS"],
            protocol_constants::UPLOAD_TIMEOUT_MS
        );
        assert_eq!(
            parsed["TOTP_MIN_DIGITS"],
            protocol_constants::TOTP_MIN_DIGITS
        );
        assert_eq!(
            parsed["TOTP_MAX_DIGITS"],
            protocol_constants::TOTP_MAX_DIGITS
        );
        assert_eq!(
            parsed["MAX_PENDING_REQUESTS"],
            protocol_constants::MAX_PENDING_REQUESTS
        );
        assert_eq!(parsed["EXTENSION_ORIGIN"], EXTENSION_ORIGIN);
        assert_eq!(parsed["NATIVE_HOST"], protocol_constants::NATIVE_HOST);

        let colors = [
            ColorStyle::Ocean,
            ColorStyle::Violet,
            ColorStyle::Emerald,
            ColorStyle::Terracotta,
            ColorStyle::Amber,
            ColorStyle::Berry,
        ];
        assert_eq!(parsed["APPEARANCE_SETTINGS"]["colorStyle"], json!(colors));
        let modes = [
            AppearanceMode::System,
            AppearanceMode::Light,
            AppearanceMode::Dark,
        ];
        assert_eq!(
            parsed["APPEARANCE_SETTINGS"]["appearanceMode"],
            json!(modes)
        );
        let icons = [
            IconPack::Mingcute,
            IconPack::Solar,
            IconPack::Phosphor,
            IconPack::Hugeicons,
        ];
        assert_eq!(parsed["APPEARANCE_SETTINGS"]["iconPack"], json!(icons));
        let materials = [SurfaceMaterial::Liquid, SurfaceMaterial::Standard];
        assert_eq!(
            parsed["APPEARANCE_SETTINGS"]["surfaceMaterial"],
            json!(materials)
        );
        assert_eq!(
            parsed["FIELDS_BY_SET"],
            json!({
                "username": ["username"],
                "password": ["password"],
                "usernamePassword": ["username", "password"],
                "totp": ["totp"]
            })
        );
    }

    #[test]
    fn page_url_validator_matches_website_address_bounds() {
        for url in [
            "http://localhost:8080/login",
            "https://example.test/auth",
            "https://[::1]:443/path",
        ] {
            assert!(protocol_constants::is_valid_page_url(url));
            assert!(crate::url::website_address(url).is_ok());
        }
        for bad in [
            "file:///synthetic.png",
            "https:///missing-host",
            "https://a@b.test/",
            "https://example.test/\nlogin",
            "https://example.test:0/",
        ] {
            assert!(!protocol_constants::is_valid_page_url(bad));
            assert!(crate::url::website_address(bad).is_err());
        }
    }
}
