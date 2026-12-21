//! Host-testable JSON codec for Android Credential Provider passkey JNI entrypoints.
//! All origin validation, credential matching, signing, and session lifetimes stay in `keeva_core`.

use std::fmt;

use keeva_core::{
    Core, PasskeyAssertQueryResult, PasskeyAssertSignOutcome, PasskeyBeginCreateStatus,
    PasskeyBlockReason, PasskeyRequestContext, PasskeySessionError, Zeroizing,
};
use serde::{Deserialize, Serialize};

#[cfg(target_os = "android")]
use crate::api::session::core;

const ERROR_INVALID_REQUEST_JSON: &str = r#"{"status":"error","error":"invalidRequest"}"#;
const ERROR_UNAVAILABLE_JSON: &str = r#"{"status":"error","error":"unavailable"}"#;

/// Strict RFC 4648 URL-safe unpadded base64 decoder for exact 32-byte values (43 chars).
pub(crate) fn decode_b64url_32(input: &str) -> Option<[u8; 32]> {
    let bytes = input.as_bytes();
    if bytes.len() != 43 {
        return None;
    }
    let mut vals = [0u8; 43];
    for (dst, &b) in vals.iter_mut().zip(bytes.iter()) {
        *dst = match b {
            b'A'..=b'Z' => b - b'A',
            b'a'..=b'z' => b - b'a' + 26,
            b'0'..=b'9' => b - b'0' + 52,
            b'-' => 62,
            b'_' => 63,
            _ => return None,
        };
    }
    // 43 * 6 = 258 bits; the lowest 2 padding bits must be zero.
    if vals[42] & 0b11 != 0 {
        return None;
    }
    let mut out = [0u8; 32];
    let mut i = 0;
    let mut o = 0;
    while i < 40 {
        out[o] = (vals[i] << 2) | (vals[i + 1] >> 4);
        out[o + 1] = (vals[i + 1] << 4) | (vals[i + 2] >> 2);
        out[o + 2] = (vals[i + 2] << 6) | vals[i + 3];
        i += 4;
        o += 3;
    }
    out[30] = (vals[40] << 2) | (vals[41] >> 4);
    out[31] = (vals[41] << 4) | (vals[42] >> 2);
    Some(out)
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct JsonPasskeyRequest {
    request_json: String,
    #[serde(default)]
    client_data_hash_b64: Option<String>,
    #[serde(default)]
    app_id: Option<String>,
    #[serde(default)]
    raw_verified_origin: Option<String>,
    #[serde(default)]
    apk_cert_sha256_b64: Option<String>,
}

impl fmt::Debug for JsonPasskeyRequest {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("JsonPasskeyRequest")
            .field("has_request_json", &!self.request_json.is_empty())
            .field("has_client_data_hash", &self.client_data_hash_b64.is_some())
            .field("has_app_id", &self.app_id.is_some())
            .field(
                "has_raw_verified_origin",
                &self.raw_verified_origin.is_some(),
            )
            .field("has_apk_cert_sha256", &self.apk_cert_sha256_b64.is_some())
            .finish()
    }
}

impl JsonPasskeyRequest {
    fn into_core_context(self) -> Option<PasskeyRequestContext> {
        let client_data_hash = match self.client_data_hash_b64.as_deref() {
            None | Some("") => None,
            Some(encoded) => Some(decode_b64url_32(encoded)?),
        };
        let apk_cert_sha256 = match self.apk_cert_sha256_b64.as_deref() {
            None | Some("") => None,
            Some(encoded) => Some(decode_b64url_32(encoded)?),
        };
        Some(PasskeyRequestContext {
            request_json: self.request_json,
            client_data_hash,
            app_id: self.app_id.filter(|s| !s.is_empty()),
            raw_verified_origin: self.raw_verified_origin.filter(|s| !s.is_empty()),
            apk_cert_sha256,
        })
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
enum JsonPasskeyBlockReason {
    ReadOnly,
    OfflineCache,
    DraftActive,
    SaveBlocked,
    ExcludedCredential,
}

impl From<PasskeyBlockReason> for JsonPasskeyBlockReason {
    fn from(reason: PasskeyBlockReason) -> Self {
        match reason {
            PasskeyBlockReason::ReadOnly => Self::ReadOnly,
            PasskeyBlockReason::OfflineCache => Self::OfflineCache,
            PasskeyBlockReason::DraftActive => Self::DraftActive,
            PasskeyBlockReason::SaveBlocked => Self::SaveBlocked,
            PasskeyBlockReason::ExcludedCredential => Self::ExcludedCredential,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
enum JsonPasskeyError {
    Locked,
    InvalidRequest,
    UnsupportedAlgorithm,
    InvalidOrigin,
    RpIdMismatch,
    ExcludedCredential,
    NoMatchingCredential,
    InvalidToken,
    Expired,
    OverwriteConfirmationRequired,
    ReadOnly,
    OfflineCache,
    DraftActive,
    SaveBlocked,
    Busy,
    SaveFailed,
    ReadbackUncertain,
    Unavailable,
}

impl From<PasskeySessionError> for JsonPasskeyError {
    fn from(error: PasskeySessionError) -> Self {
        match error {
            PasskeySessionError::Locked => Self::Locked,
            PasskeySessionError::InvalidRequest => Self::InvalidRequest,
            PasskeySessionError::UnsupportedAlgorithm => Self::UnsupportedAlgorithm,
            PasskeySessionError::InvalidOrigin => Self::InvalidOrigin,
            PasskeySessionError::RpIdMismatch => Self::RpIdMismatch,
            PasskeySessionError::ExcludedCredential => Self::ExcludedCredential,
            PasskeySessionError::NoMatchingCredential => Self::NoMatchingCredential,
            PasskeySessionError::InvalidToken => Self::InvalidToken,
            PasskeySessionError::Expired => Self::Expired,
            PasskeySessionError::OverwriteConfirmationRequired => {
                Self::OverwriteConfirmationRequired
            }
            PasskeySessionError::ReadOnly => Self::ReadOnly,
            PasskeySessionError::OfflineCache => Self::OfflineCache,
            PasskeySessionError::DraftActive => Self::DraftActive,
            PasskeySessionError::SaveBlocked => Self::SaveBlocked,
            PasskeySessionError::Busy => Self::Busy,
            PasskeySessionError::SaveFailed => Self::SaveFailed,
            PasskeySessionError::ReadbackUncertain => Self::ReadbackUncertain,
            PasskeySessionError::Unavailable => Self::Unavailable,
        }
    }
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct JsonPasskeyAssertCandidate {
    token: String,
    entry_title: String,
    rp_id: String,
    username: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    user_display_name: Option<String>,
    credential_id: String,
    requires_confirmation: bool,
}

impl fmt::Debug for JsonPasskeyAssertCandidate {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("JsonPasskeyAssertCandidate")
            .field("requires_confirmation", &self.requires_confirmation)
            .finish_non_exhaustive()
    }
}

#[derive(Serialize)]
#[serde(
    tag = "status",
    rename_all = "camelCase",
    rename_all_fields = "camelCase"
)]
enum JsonPasskeyQueryAssertResponse {
    Locked {
        has_target_vault: bool,
    },
    Error {
        error: JsonPasskeyError,
    },
    Candidates {
        rp_id: String,
        origin_label: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        app_id: Option<String>,
        origin_verified_by_browser: bool,
        items: Vec<JsonPasskeyAssertCandidate>,
    },
}

impl fmt::Debug for JsonPasskeyQueryAssertResponse {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Locked { has_target_vault } => f
                .debug_struct("Locked")
                .field("has_target_vault", has_target_vault)
                .finish(),
            Self::Error { error } => f.debug_struct("Error").field("error", error).finish(),
            Self::Candidates {
                origin_verified_by_browser,
                items,
                ..
            } => f
                .debug_struct("Candidates")
                .field("origin_verified_by_browser", origin_verified_by_browser)
                .field("item_count", &items.len())
                .finish_non_exhaustive(),
        }
    }
}

#[derive(Serialize)]
#[serde(
    tag = "status",
    rename_all = "camelCase",
    rename_all_fields = "camelCase"
)]
enum JsonPasskeyConfirmAssertResponse {
    Confirmed { confirmation_token: String },
    Error { error: JsonPasskeyError },
}

impl fmt::Debug for JsonPasskeyConfirmAssertResponse {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Confirmed { .. } => f.write_str("Confirmed(..)"),
            Self::Error { error } => f.debug_struct("Error").field("error", error).finish(),
        }
    }
}

#[derive(Serialize)]
#[serde(
    tag = "status",
    rename_all = "camelCase",
    rename_all_fields = "camelCase"
)]
enum JsonPasskeySignAssertResponse<'a> {
    Signed {
        authentication_response_json: &'a str,
    },
    NeedsConfirmation {
        rp_id: &'a str,
        #[serde(skip_serializing_if = "Option::is_none")]
        app_id: Option<&'a str>,
        entry_title: &'a str,
        username: &'a str,
    },
    Error {
        error: JsonPasskeyError,
    },
}

impl fmt::Debug for JsonPasskeySignAssertResponse<'_> {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Signed { .. } => f.write_str("Signed(..)"),
            Self::NeedsConfirmation { .. } => f.write_str("NeedsConfirmation(..)"),
            Self::Error { error } => f.debug_struct("Error").field("error", error).finish(),
        }
    }
}

#[derive(Serialize)]
#[serde(
    tag = "status",
    rename_all = "camelCase",
    rename_all_fields = "camelCase"
)]
enum JsonPasskeyBeginCreateResponse {
    Locked {
        has_target_vault: bool,
        rp_id: String,
        username: String,
    },
    Ready {
        rp_id: String,
        username: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        user_display_name: Option<String>,
    },
    Blocked {
        reason: JsonPasskeyBlockReason,
    },
    Error {
        error: JsonPasskeyError,
    },
}

impl fmt::Debug for JsonPasskeyBeginCreateResponse {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Locked {
                has_target_vault, ..
            } => f
                .debug_struct("Locked")
                .field("has_target_vault", has_target_vault)
                .finish_non_exhaustive(),
            Self::Ready { .. } => f.write_str("Ready(..)"),
            Self::Blocked { reason } => f.debug_struct("Blocked").field("reason", reason).finish(),
            Self::Error { error } => f.debug_struct("Error").field("error", error).finish(),
        }
    }
}

#[derive(Serialize)]
#[serde(
    tag = "status",
    rename_all = "camelCase",
    rename_all_fields = "camelCase"
)]
enum JsonPasskeyTakeCreateResponse<'a> {
    Ready { registration_response_json: &'a str },
    Error { error: JsonPasskeyError },
}

impl fmt::Debug for JsonPasskeyTakeCreateResponse<'_> {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Ready { .. } => f.write_str("Ready(..)"),
            Self::Error { error } => f.debug_struct("Error").field("error", error).finish(),
        }
    }
}

fn parse_request(request_json: &str) -> Option<PasskeyRequestContext> {
    let parsed: JsonPasskeyRequest = serde_json::from_str(request_json).ok()?;
    parsed.into_core_context()
}

pub(crate) fn passkey_query_assert_json_with(
    core_ref: &Core,
    request_json: &str,
    now_ms: u64,
) -> String {
    let Some(context) = parse_request(request_json) else {
        return String::from(ERROR_INVALID_REQUEST_JSON);
    };
    let response = match core_ref.passkey_query_assert(&context, now_ms) {
        PasskeyAssertQueryResult::Locked { has_target_vault } => {
            JsonPasskeyQueryAssertResponse::Locked { has_target_vault }
        }
        PasskeyAssertQueryResult::Error { error } => JsonPasskeyQueryAssertResponse::Error {
            error: error.into(),
        },
        PasskeyAssertQueryResult::Candidates {
            rp_id,
            origin_label,
            app_id,
            origin_verified_by_browser,
            items,
        } => JsonPasskeyQueryAssertResponse::Candidates {
            rp_id,
            origin_label,
            app_id,
            origin_verified_by_browser,
            items: items
                .into_iter()
                .map(|item| JsonPasskeyAssertCandidate {
                    token: item.token,
                    entry_title: item.entry_title,
                    rp_id: item.rp_id,
                    username: item.username,
                    user_display_name: item.user_display_name,
                    credential_id: item.credential_id,
                    requires_confirmation: item.requires_confirmation,
                })
                .collect(),
        },
    };
    serde_json::to_string(&response).unwrap_or_else(|_| String::from(ERROR_UNAVAILABLE_JSON))
}

pub(crate) fn passkey_confirm_assert_json_with(
    core_ref: &Core,
    token: &str,
    now_ms: u64,
) -> Zeroizing<String> {
    let payload = match core_ref.passkey_confirm_assert(token, now_ms) {
        Ok(confirmation_token) => {
            serde_json::to_string(&JsonPasskeyConfirmAssertResponse::Confirmed {
                confirmation_token,
            })
        }
        Err(error) => serde_json::to_string(&JsonPasskeyConfirmAssertResponse::Error {
            error: error.into(),
        }),
    }
    .unwrap_or_else(|_| String::from(ERROR_UNAVAILABLE_JSON));
    Zeroizing::new(payload)
}

pub(crate) fn passkey_sign_assert_json_with(
    core_ref: &Core,
    token: &str,
    confirmation_token: Option<&str>,
    now_ms: u64,
) -> Zeroizing<String> {
    let payload = match core_ref.passkey_sign_assert(token, confirmation_token, now_ms) {
        Ok(PasskeyAssertSignOutcome::Signed {
            authentication_response_json,
        }) => {
            let encoded = serde_json::to_string(&JsonPasskeySignAssertResponse::Signed {
                authentication_response_json: authentication_response_json.as_str(),
            });
            drop(authentication_response_json);
            encoded
        }
        Ok(PasskeyAssertSignOutcome::NeedsConfirmation {
            rp_id,
            app_id,
            entry_title,
            username,
        }) => serde_json::to_string(&JsonPasskeySignAssertResponse::NeedsConfirmation {
            rp_id: &rp_id,
            app_id: app_id.as_deref(),
            entry_title: &entry_title,
            username: &username,
        }),
        Err(error) => serde_json::to_string(&JsonPasskeySignAssertResponse::Error {
            error: error.into(),
        }),
    }
    .unwrap_or_else(|_| String::from(ERROR_UNAVAILABLE_JSON));
    Zeroizing::new(payload)
}

pub(crate) fn passkey_begin_create_status_json_with(
    core_ref: &Core,
    request_json: &str,
    now_ms: u64,
) -> String {
    let Some(context) = parse_request(request_json) else {
        return String::from(ERROR_INVALID_REQUEST_JSON);
    };
    let response = match core_ref.passkey_begin_create_status(&context, now_ms) {
        PasskeyBeginCreateStatus::Locked {
            has_target_vault,
            rp_id,
            username,
        } => JsonPasskeyBeginCreateResponse::Locked {
            has_target_vault,
            rp_id,
            username,
        },
        PasskeyBeginCreateStatus::Ready {
            rp_id,
            username,
            user_display_name,
        } => JsonPasskeyBeginCreateResponse::Ready {
            rp_id,
            username,
            user_display_name,
        },
        PasskeyBeginCreateStatus::Blocked { reason } => JsonPasskeyBeginCreateResponse::Blocked {
            reason: reason.into(),
        },
        PasskeyBeginCreateStatus::Error { error } => JsonPasskeyBeginCreateResponse::Error {
            error: error.into(),
        },
    };
    serde_json::to_string(&response).unwrap_or_else(|_| String::from(ERROR_UNAVAILABLE_JSON))
}

pub(crate) fn passkey_take_create_response_json_with(
    core_ref: &Core,
    session_id: &str,
    now_ms: u64,
) -> Zeroizing<String> {
    let payload = match core_ref.passkey_take_create_response(session_id, now_ms) {
        Ok(registration_response_json) => {
            let encoded = serde_json::to_string(&JsonPasskeyTakeCreateResponse::Ready {
                registration_response_json: registration_response_json.as_str(),
            });
            drop(registration_response_json);
            encoded
        }
        Err(error) => serde_json::to_string(&JsonPasskeyTakeCreateResponse::Error {
            error: error.into(),
        }),
    }
    .unwrap_or_else(|_| String::from(ERROR_UNAVAILABLE_JSON));
    Zeroizing::new(payload)
}

#[cfg(target_os = "android")]
pub(crate) fn passkey_query_assert_json(request_json: &str, now_ms: u64) -> String {
    passkey_query_assert_json_with(core(), request_json, now_ms)
}

#[cfg(target_os = "android")]
pub(crate) fn passkey_confirm_assert_json(token: &str, now_ms: u64) -> Zeroizing<String> {
    passkey_confirm_assert_json_with(core(), token, now_ms)
}

#[cfg(target_os = "android")]
pub(crate) fn passkey_sign_assert_json(
    token: &str,
    confirmation_token: Option<&str>,
    now_ms: u64,
) -> Zeroizing<String> {
    passkey_sign_assert_json_with(core(), token, confirmation_token, now_ms)
}

#[cfg(target_os = "android")]
pub(crate) fn passkey_begin_create_status_json(request_json: &str, now_ms: u64) -> String {
    passkey_begin_create_status_json_with(core(), request_json, now_ms)
}

#[cfg(target_os = "android")]
pub(crate) fn passkey_take_create_response_json(
    session_id: &str,
    now_ms: u64,
) -> Zeroizing<String> {
    passkey_take_create_response_json_with(core(), session_id, now_ms)
}

#[cfg(target_os = "android")]
pub(crate) fn passkey_clear_internal() {
    core().passkey_clear();
}

#[cfg(test)]
mod tests {
    use super::*;

    fn encode_b64url_32(input: &[u8; 32]) -> String {
        const TABLE: &[u8; 64] =
            b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
        let mut out = String::with_capacity(43);
        let mut i = 0;
        while i < 30 {
            let b0 = input[i];
            let b1 = input[i + 1];
            let b2 = input[i + 2];
            out.push(TABLE[(b0 >> 2) as usize] as char);
            out.push(TABLE[(((b0 & 0x03) << 4) | (b1 >> 4)) as usize] as char);
            out.push(TABLE[(((b1 & 0x0f) << 2) | (b2 >> 6)) as usize] as char);
            out.push(TABLE[(b2 & 0x3f) as usize] as char);
            i += 3;
        }
        let b0 = input[30];
        let b1 = input[31];
        out.push(TABLE[(b0 >> 2) as usize] as char);
        out.push(TABLE[(((b0 & 0x03) << 4) | (b1 >> 4)) as usize] as char);
        out.push(TABLE[((b1 & 0x0f) << 2) as usize] as char);
        out
    }

    #[test]
    fn decode_b64url_32_roundtrips_and_rejects_invalid_inputs() {
        let mut sample = [0u8; 32];
        for (i, slot) in sample.iter_mut().enumerate() {
            *slot = (i as u8).wrapping_mul(17).wrapping_add(0xa5);
        }
        let encoded = encode_b64url_32(&sample);
        assert_eq!(encoded.len(), 43);
        assert_eq!(decode_b64url_32(&encoded), Some(sample));
        assert_eq!(decode_b64url_32(&format!("{encoded}=")), None);
        assert_eq!(decode_b64url_32("too-short"), None);
        let mut bad_pad = encoded.clone();
        bad_pad.pop();
        bad_pad.push('B');
        assert_eq!(decode_b64url_32(&bad_pad), None);
        let mut bad_char = encoded;
        bad_char.replace_range(0..1, "+");
        assert_eq!(decode_b64url_32(&bad_char), None);
    }

    #[test]
    fn passkey_codec_rejects_malformed_json_and_invalid_hashes() {
        let test_core = Core::new();
        for bad in [
            "{not-json",
            r#"{"requestJson":"{}","clientDataHashB64":"bad"}"#,
            r#"{"requestJson":"{}","apkCertSha256B64":"bad"}"#,
        ] {
            let assert_reply: serde_json::Value =
                serde_json::from_str(&passkey_query_assert_json_with(&test_core, bad, 1_000))
                    .unwrap();
            assert_eq!(assert_reply["status"], "error");
            assert_eq!(assert_reply["error"], "invalidRequest");

            let create_reply: serde_json::Value = serde_json::from_str(
                &passkey_begin_create_status_json_with(&test_core, bad, 1_000),
            )
            .unwrap();
            assert_eq!(create_reply["status"], "error");
            assert_eq!(create_reply["error"], "invalidRequest");
        }
    }

    #[test]
    fn passkey_codec_reports_locked_for_valid_browser_requests_and_token_ops() {
        let test_core = Core::new();
        let assert_req = serde_json::json!({
            "requestJson": serde_json::json!({
                "rpId": "example.invalid",
                "challenge": encode_b64url_32(&[0x44u8; 32]),
            }).to_string(),
            "appId": "com.android.chrome",
            "rawVerifiedOrigin": "https://login.example.invalid",
        })
        .to_string();
        let query_reply: serde_json::Value = serde_json::from_str(&passkey_query_assert_json_with(
            &test_core,
            &assert_req,
            1_000,
        ))
        .unwrap();
        assert_eq!(query_reply["status"], "locked");
        assert_eq!(query_reply["hasTargetVault"], false);

        let create_req = serde_json::json!({
            "requestJson": serde_json::json!({
                "rp": { "id": "example.invalid", "name": "Example" },
                "user": {
                    "id": encode_b64url_32(&[0x12u8; 32]),
                    "name": "alice@example.invalid",
                    "displayName": "Alice"
                },
                "challenge": encode_b64url_32(&[0x33u8; 32]),
                "pubKeyCredParams": [{ "type": "public-key", "alg": -7 }]
            }).to_string(),
            "appId": "com.android.chrome",
            "rawVerifiedOrigin": "https://login.example.invalid",
        })
        .to_string();
        let begin_reply: serde_json::Value = serde_json::from_str(
            &passkey_begin_create_status_json_with(&test_core, &create_req, 1_000),
        )
        .unwrap();
        assert_eq!(begin_reply["status"], "locked");
        assert_eq!(begin_reply["rpId"], "example.invalid");
        assert_eq!(begin_reply["username"], "alice@example.invalid");

        for reply in [
            passkey_confirm_assert_json_with(&test_core, "tok", 1_000),
            passkey_sign_assert_json_with(&test_core, "tok", None, 1_000),
            passkey_take_create_response_json_with(&test_core, "sess", 1_000),
        ] {
            let value: serde_json::Value = serde_json::from_str(reply.as_str()).unwrap();
            assert_eq!(value["status"], "error");
            assert_eq!(value["error"], "locked");
        }
    }

    #[test]
    fn passkey_codec_debug_redacts_secrets_and_identifiers() {
        let req = JsonPasskeyRequest {
            request_json: "synthetic-request-sentinel".into(),
            client_data_hash_b64: Some("synthetic-hash-sentinel".into()),
            app_id: Some("com.synthetic.sentinel".into()),
            raw_verified_origin: Some("https://sentinel.example.invalid".into()),
            apk_cert_sha256_b64: Some("synthetic-cert-sentinel".into()),
        };
        let query = JsonPasskeyQueryAssertResponse::Candidates {
            rp_id: "sentinel.example.invalid".into(),
            origin_label: "https://sentinel.example.invalid".into(),
            app_id: Some("com.synthetic.sentinel".into()),
            origin_verified_by_browser: true,
            items: vec![JsonPasskeyAssertCandidate {
                token: "synthetic-token-sentinel".into(),
                entry_title: "Synthetic Title Sentinel".into(),
                rp_id: "sentinel.example.invalid".into(),
                username: "synthetic-user-sentinel".into(),
                user_display_name: Some("Synthetic Display Sentinel".into()),
                credential_id: "synthetic-cred-sentinel".into(),
                requires_confirmation: false,
            }],
        };
        let confirm = JsonPasskeyConfirmAssertResponse::Confirmed {
            confirmation_token: "synthetic-confirm-sentinel".into(),
        };
        let signed = JsonPasskeySignAssertResponse::Signed {
            authentication_response_json: "synthetic-response-sentinel",
        };
        let ready = JsonPasskeyTakeCreateResponse::Ready {
            registration_response_json: "synthetic-reg-sentinel",
        };
        let combined = format!("{req:?} {query:?} {confirm:?} {signed:?} {ready:?}");
        for secret in [
            "synthetic-request-sentinel",
            "synthetic-hash-sentinel",
            "com.synthetic.sentinel",
            "sentinel.example.invalid",
            "synthetic-cert-sentinel",
            "synthetic-token-sentinel",
            "Synthetic Title Sentinel",
            "synthetic-user-sentinel",
            "Synthetic Display Sentinel",
            "synthetic-cred-sentinel",
            "synthetic-confirm-sentinel",
            "synthetic-response-sentinel",
            "synthetic-reg-sentinel",
        ] {
            assert!(!combined.contains(secret), "leaked {secret}");
        }
    }
}
