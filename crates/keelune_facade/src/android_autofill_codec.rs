//! Host-testable JSON codec and thin JNI conversion helpers for Android system autofill.
//! All matching, origin parsing, token lifecycle, and QR probing live in `keelune_core`.

use keelune_core::{
    Core, SystemAssistNode, SystemFillConfirmedRelease, SystemFillQueryResult, SystemFillRelease,
    SystemFillReleaseError, Zeroizing, classify_assist_form, privileged_android_browsers_json,
    probe_luma_qr_presence,
};

use crate::android_autofill_json::*;
use crate::api::session::core;

#[cfg_attr(not(target_os = "android"), allow(dead_code))]
pub(crate) fn privileged_browser_allowlist_json() -> &'static str {
    privileged_android_browsers_json()
}

#[cfg_attr(not(target_os = "android"), allow(dead_code))]
pub(crate) fn classify_assist_json(query_json: &str) -> String {
    let Ok(parsed) = serde_json::from_str::<JsonClassifyAssistRequest>(query_json) else {
        return serde_json::to_string(&JsonClassifyAssistResponse::InvalidRequest)
            .unwrap_or_else(|_| String::from(r#"{"status":"invalidRequest"}"#));
    };
    let nodes: Vec<SystemAssistNode> = parsed.nodes.into_iter().map(Into::into).collect();
    let response = match classify_assist_form(&parsed.package_name, &nodes) {
        Some(form) => JsonClassifyAssistResponse::Classified {
            app_id: form.app_id,
            web_domain: form.web_domain,
            web_scheme: form.web_scheme,
            username_node: form.username_node,
            password_node: form.password_node,
            otp_node: form.otp_node,
            field_set: form.field_set.into(),
        },
        None => JsonClassifyAssistResponse::None,
    };
    serde_json::to_string(&response)
        .unwrap_or_else(|_| String::from(r#"{"status":"invalidRequest"}"#))
}

#[cfg_attr(not(target_os = "android"), allow(dead_code))]
pub(crate) fn system_autofill_query_json_with(
    core_ref: &Core,
    query_json: &str,
    now_ms: u64,
) -> String {
    let Ok(parsed) = serde_json::from_str::<JsonQueryRequest>(query_json) else {
        return serde_json::to_string(&JsonQueryResponse::InvalidRequest)
            .unwrap_or_else(|_| String::from(r#"{"status":"invalidRequest"}"#));
    };
    let query = parsed.into_core_query();
    let response = match core_ref.system_autofill_query(&query, now_ms) {
        SystemFillQueryResult::Locked { has_target_vault } => {
            JsonQueryResponse::Locked { has_target_vault }
        }
        SystemFillQueryResult::Candidates {
            target_label,
            show_app_search,
            items,
        } => JsonQueryResponse::Candidates {
            target_label,
            show_app_search,
            items: items
                .into_iter()
                .map(|item| JsonCandidateItem {
                    entry_token: item.entry_token,
                    title: item.title,
                    username: item.username,
                    primary_display: item.primary_display,
                    secondary_display: item.secondary_display,
                    has_totp: item.has_totp,
                    match_level: item.match_level.into(),
                    requires_confirmation: item.requires_confirmation,
                })
                .collect(),
        },
    };
    serde_json::to_string(&response)
        .unwrap_or_else(|_| String::from(r#"{"status":"invalidRequest"}"#))
}

#[cfg_attr(not(target_os = "android"), allow(dead_code))]
fn serialize_release_error(error: SystemFillReleaseError) -> serde_json::Result<String> {
    match error {
        SystemFillReleaseError::NeedsConfirmation {
            target_label,
            entry_title,
        } => serde_json::to_string(&JsonReleaseResponse::NeedsConfirmation {
            target_label,
            entry_title,
        }),
        SystemFillReleaseError::Locked => serde_json::to_string(&JsonReleaseResponse::Locked),
        SystemFillReleaseError::InvalidToken => {
            serde_json::to_string(&JsonReleaseResponse::InvalidToken)
        }
        SystemFillReleaseError::Expired => serde_json::to_string(&JsonReleaseResponse::Expired),
        SystemFillReleaseError::Unavailable => {
            serde_json::to_string(&JsonReleaseResponse::Unavailable)
        }
    }
}

#[cfg_attr(not(target_os = "android"), allow(dead_code))]
fn serialize_released(released: &SystemFillRelease) -> serde_json::Result<String> {
    serde_json::to_string(&JsonReleaseResponse::Released {
        username: released.username.as_deref().map(String::as_str),
        password: released.password.as_deref().map(String::as_str),
        totp: released.totp.as_deref().map(String::as_str),
    })
}

#[cfg_attr(not(target_os = "android"), allow(dead_code))]
pub(crate) fn system_autofill_confirm_json_with(
    core_ref: &Core,
    entry_token: &str,
    now_ms: u64,
) -> Zeroizing<String> {
    let payload = match core_ref.system_autofill_confirm_candidate(entry_token, now_ms) {
        Ok(confirmation_token) => {
            serde_json::to_string(&JsonConfirmResponse::Confirmed { confirmation_token })
        }
        Err(SystemFillReleaseError::NeedsConfirmation {
            target_label,
            entry_title,
        }) => serde_json::to_string(&JsonConfirmResponse::NeedsConfirmation {
            target_label,
            entry_title,
        }),
        Err(SystemFillReleaseError::Locked) => serde_json::to_string(&JsonConfirmResponse::Locked),
        Err(SystemFillReleaseError::InvalidToken) => {
            serde_json::to_string(&JsonConfirmResponse::InvalidToken)
        }
        Err(SystemFillReleaseError::Expired) => {
            serde_json::to_string(&JsonConfirmResponse::Expired)
        }
        Err(SystemFillReleaseError::Unavailable) => {
            serde_json::to_string(&JsonConfirmResponse::Unavailable)
        }
    }
    .unwrap_or_else(|_| String::from(r#"{"status":"unavailable"}"#));
    Zeroizing::new(payload)
}

#[cfg_attr(not(target_os = "android"), allow(dead_code))]
pub(crate) fn system_autofill_release_json_with(
    core_ref: &Core,
    entry_token: &str,
    confirmation_token: Option<&str>,
    now_ms: u64,
) -> Zeroizing<String> {
    let payload = match core_ref.system_autofill_release_with_confirmation(
        entry_token,
        confirmation_token,
        now_ms,
    ) {
        Ok(SystemFillConfirmedRelease::Released(released)) => serialize_released(&released),
        Ok(SystemFillConfirmedRelease::NeedsConfirmation {
            target_label,
            entry_title,
        }) => serde_json::to_string(&JsonReleaseResponse::NeedsConfirmation {
            target_label,
            entry_title,
        }),
        Err(error) => serialize_release_error(error),
    }
    .unwrap_or_else(|_| String::from(r#"{"status":"unavailable"}"#));
    Zeroizing::new(payload)
}

#[cfg_attr(not(target_os = "android"), allow(dead_code))]
pub(crate) fn probe_luma_qr_presence_i32(
    luma: &[u8],
    width: i32,
    height: i32,
    row_stride: i32,
) -> bool {
    let (Ok(width), Ok(height), Ok(row_stride)) = (
        u32::try_from(width),
        u32::try_from(height),
        usize::try_from(row_stride),
    ) else {
        return false;
    };
    probe_luma_qr_presence(luma, width, height, row_stride)
}

#[cfg_attr(not(target_os = "android"), allow(dead_code))]
pub(crate) fn system_autofill_query_json(query_json: &str, now_ms: u64) -> String {
    system_autofill_query_json_with(core(), query_json, now_ms)
}

#[cfg_attr(not(target_os = "android"), allow(dead_code))]
pub(crate) fn system_autofill_confirm_json(entry_token: &str, now_ms: u64) -> Zeroizing<String> {
    system_autofill_confirm_json_with(core(), entry_token, now_ms)
}

#[cfg_attr(not(target_os = "android"), allow(dead_code))]
pub(crate) fn system_autofill_release_json(
    entry_token: &str,
    confirmation_token: Option<&str>,
    now_ms: u64,
) -> Zeroizing<String> {
    system_autofill_release_json_with(core(), entry_token, confirmation_token, now_ms)
}

#[cfg_attr(not(target_os = "android"), allow(dead_code))]
pub(crate) fn system_autofill_clear_internal() {
    core().system_autofill_clear();
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn system_autofill_query_json_rejects_malformed_input() {
        let test_core = Core::new();
        let reply = system_autofill_query_json_with(&test_core, "{not-valid-json", 1_000);
        let value: serde_json::Value = serde_json::from_str(&reply).unwrap();
        assert_eq!(value["status"], "invalidRequest");
    }

    #[test]
    fn system_autofill_query_json_accepts_raw_verified_origin_without_codec_parsing() {
        let test_core = Core::new();
        let query = r#"{
            "appId": "com.android.chrome",
            "rawVerifiedOrigin": "https://login.example.invalid",
            "fieldSet": "usernamePassword",
            "requireUsernameAndPassword": true
        }"#;
        let reply = system_autofill_query_json_with(&test_core, query, 1_000);
        let value: serde_json::Value = serde_json::from_str(&reply).unwrap();
        assert_eq!(value["status"], "locked");
        assert_eq!(value["hasTargetVault"], false);

        let parsed: JsonQueryRequest = serde_json::from_str(query).unwrap();
        let core_query = parsed.into_core_query();
        assert!(core_query.target.web_origin_verified_by_os);
        assert_eq!(
            core_query.target.web_domain.as_deref(),
            Some("login.example.invalid")
        );
        assert_eq!(core_query.target.web_scheme.as_deref(), Some("https"));

        let untrusted_json = r#"{
            "appId": "com.example.untrusted",
            "webDomain": "evil.invalid",
            "webScheme": "https",
            "webOriginVerifiedByOs": true,
            "fieldSet": "usernamePassword"
        }"#;
        let untrusted_core = serde_json::from_str::<JsonQueryRequest>(untrusted_json)
            .unwrap()
            .into_core_query();
        assert!(!untrusted_core.target.web_origin_verified_by_os);
    }

    #[test]
    fn system_autofill_confirm_and_release_json_report_locked_when_core_locked() {
        let test_core = Core::new();
        let confirm = system_autofill_confirm_json_with(&test_core, "synthetic-token", 1_000);
        let confirm_val: serde_json::Value = serde_json::from_str(confirm.as_str()).unwrap();
        assert_eq!(confirm_val["status"], "locked");

        let reply = system_autofill_release_json_with(&test_core, "synthetic-token", None, 1_000);
        let value: serde_json::Value = serde_json::from_str(reply.as_str()).unwrap();
        assert_eq!(value["status"], "locked");

        let with_token = system_autofill_release_json_with(
            &test_core,
            "synthetic-token",
            Some("synthetic-confirm-token"),
            1_000,
        );
        let with_token_val: serde_json::Value = serde_json::from_str(with_token.as_str()).unwrap();
        assert_eq!(with_token_val["status"], "locked");
    }

    #[test]
    fn classify_assist_json_uses_platform_neutral_field_hints_and_rejects_legacy_bitmasks() {
        let bad: serde_json::Value =
            serde_json::from_str(&classify_assist_json("{invalid")).unwrap();
        assert_eq!(bad["status"], "invalidRequest");

        let own: serde_json::Value = serde_json::from_str(&classify_assist_json(
            r#"{"packageName":"tech.taicheng.keelune","nodes":[{"fieldHint":{"focusableInput":true,"isPassword":true,"autofillHints":["password"]}}]}"#,
        ))
        .unwrap();
        assert_eq!(own["status"], "none");

        // Legacy Android bitmask fields without neutral fieldHint must not classify.
        let legacy_bitmask_only: serde_json::Value = serde_json::from_str(&classify_assist_json(
            r#"{"packageName":"com.android.chrome","nodes":[{"autofillType":1,"inputType":129,"autofillHints":["password"]}]}"#,
        ))
        .unwrap();
        assert_eq!(legacy_bitmask_only["status"], "none");

        let classified: serde_json::Value = serde_json::from_str(&classify_assist_json(
            r#"{
                "packageName": "com.android.chrome",
                "nodes": [
                    {
                        "fieldHint": {
                            "focusableInput": true,
                            "isEmail": true,
                            "autofillHints": ["username"],
                            "htmlInputType": "email"
                        },
                        "webDomain": "example.invalid",
                        "webScheme": "https",
                        "isFocused": false
                    },
                    {
                        "fieldHint": {
                            "focusableInput": true,
                            "isPassword": true,
                            "isNumeric": false,
                            "isMultiline": false,
                            "autofillHints": ["password"],
                            "htmlInputType": "password"
                        },
                        "htmlTag": "input",
                        "htmlAutocomplete": "current-password",
                        "isFocused": true
                    }
                ]
            }"#,
        ))
        .unwrap();
        assert_eq!(classified["status"], "classified");
        assert_eq!(classified["appId"], "com.android.chrome");
        assert_eq!(classified["webDomain"], "example.invalid");
        assert_eq!(classified["webScheme"], "https");
        assert_eq!(classified["usernameNode"], 0);
        assert_eq!(classified["passwordNode"], 1);
        assert_eq!(classified["fieldSet"], "usernamePassword");
    }

    #[test]
    fn json_query_response_and_candidate_item_serialize_display_fields_and_redact_debug() {
        let response = JsonQueryResponse::Candidates {
            target_label: "https://login.example.invalid".into(),
            show_app_search: true,
            items: vec![JsonCandidateItem {
                entry_token: "synthetic-token-sentinel".into(),
                title: "Synthetic Title Sentinel".into(),
                username: "synthetic-user-sentinel".into(),
                primary_display: Some("Synthetic Primary Sentinel".into()),
                secondary_display: Some("Synthetic Secondary Sentinel".into()),
                has_totp: true,
                match_level: JsonMatchLevel::Host,
                requires_confirmation: false,
            }],
        };
        let encoded: serde_json::Value =
            serde_json::from_str(&serde_json::to_string(&response).unwrap()).unwrap();
        assert_eq!(encoded["status"], "candidates");
        assert_eq!(encoded["showAppSearch"], true);
        assert_eq!(
            encoded["items"][0]["primaryDisplay"],
            "Synthetic Primary Sentinel"
        );
        assert_eq!(
            encoded["items"][0]["secondaryDisplay"],
            "Synthetic Secondary Sentinel"
        );

        for rendered in [format!("{response:?}"), format!("{response:#?}")] {
            for secret in [
                "synthetic-token-sentinel",
                "Synthetic Title Sentinel",
                "synthetic-user-sentinel",
                "Synthetic Primary Sentinel",
                "Synthetic Secondary Sentinel",
                "login.example.invalid",
            ] {
                assert!(!rendered.contains(secret));
            }
        }
    }

    #[test]
    fn allowlist_and_luma_probe_delegate_safely_on_host() {
        let allowlist: serde_json::Value =
            serde_json::from_str(privileged_browser_allowlist_json()).unwrap();
        assert!(allowlist["apps"].is_array());
        assert!(!probe_luma_qr_presence_i32(&[0u8; 16], -1, 4, 4));
        assert!(!probe_luma_qr_presence_i32(&[0u8; 16], 4, -1, 4));
        assert!(!probe_luma_qr_presence_i32(&[0u8; 16], 4, 4, -1));
        assert!(!probe_luma_qr_presence_i32(&[0xffu8; 16], 4, 4, 4));
    }
}
