//! Autofill settings, pairing decisions, and local transport events.

use super::session::{ReplyView, core};
use keelune_core::{LocalIpcEvent, Zeroizing};

pub enum AutofillIssueView {
    SecureStore,
    Connection,
}

pub struct AutofillPairingView {
    pub id: String,
}

pub struct AutofillView {
    pub enabled: bool,
    pub listening: bool,
    pub busy: bool,
    pub issue: Option<AutofillIssueView>,
    pub pairing: Option<AutofillPairingView>,
    pub client_ids: Vec<String>,
}

#[flutter_rust_bridge::frb(sync)]
pub fn autofill_view() -> AutofillView {
    let view = core().autofill_view();
    AutofillView {
        enabled: view.enabled,
        listening: view.listening,
        busy: view.busy,
        issue: view.issue.map(Into::into),
        pairing: view.pairing.map(|prompt| AutofillPairingView {
            id: prompt.pairing_id,
        }),
        client_ids: view.client_ids,
    }
}

pub fn autofill_set_enabled(enabled: bool) -> ReplyView {
    core().autofill_set_enabled(enabled).into()
}

#[flutter_rust_bridge::frb(sync)]
pub fn autofill_decide_pairing(id: String, approved: bool) -> ReplyView {
    core().autofill_decide_pairing(&id, approved).into()
}

pub fn autofill_revoke_client(id: String) -> ReplyView {
    core().autofill_revoke_client(&id).into()
}

#[flutter_rust_bridge::frb(sync)]
pub fn autofill_sync_appearance() -> ReplyView {
    core().autofill_sync_appearance().into()
}

#[flutter_rust_bridge::frb(sync)]
pub fn autofill_local_connected(connection_id: String, peer: String, now_ms: u64) -> ReplyView {
    core()
        .autofill_local_event(
            LocalIpcEvent::Connected {
                connection_id,
                peer,
            },
            now_ms,
        )
        .into()
}

// FRB runs message processing on its worker pool. QR decoding must never
// block the Flutter isolate; Core separately releases both of its mutexes.
pub fn autofill_local_message(connection_id: String, bytes: Vec<u8>, now_ms: u64) -> ReplyView {
    core()
        .autofill_local_event(
            LocalIpcEvent::Message {
                connection_id,
                bytes: Zeroizing::new(bytes),
            },
            now_ms,
        )
        .into()
}

#[flutter_rust_bridge::frb(sync)]
pub fn autofill_local_disconnected(connection_id: String, now_ms: u64) -> ReplyView {
    core()
        .autofill_local_event(LocalIpcEvent::Disconnected { connection_id }, now_ms)
        .into()
}

#[derive(Clone, Copy)]
pub enum WebTotpMatchLevelView {
    Host,
    Site,
    Manual,
}

#[derive(Clone, Copy)]
pub enum WebTotpBindErrorView {
    Unsupported,
    Unavailable,
    Busy,
    Denied,
    Cancelled,
    Timeout,
    ReadOnly,
    DraftActive,
    SaveBlocked,
    InvalidUpload,
    TooLarge,
    UnsupportedFormat,
    InvalidImage,
    NoQrFound,
    NotOtpAuth,
    UnsupportedHotp,
    MultipleQrCodes,
    InvalidConfig,
    SaveFailed,
    ReadbackUncertain,
}

pub struct WebTotpBindEntryView {
    pub entry_id: String,
    pub group_id: String,
    pub title: String,
    pub username: String,
    pub match_level: WebTotpMatchLevelView,
    pub requires_overwrite_confirm: bool,
    pub requires_cross_site_confirm: bool,
}

pub enum WebTotpBindPhaseView {
    PendingConfirm,
    Saving,
    ReadbackUncertain,
    Completed {
        entry_id: String,
        group_id: String,
        filled: Option<bool>,
    },
    Failed {
        error: WebTotpBindErrorView,
    },
}

/// Safe projection of one web TOTP bind. The otpauth secret never crosses.
pub struct WebTotpBindView {
    pub bind_id: String,
    pub request_id: String,
    pub session: String,
    pub page_url: String,
    pub top_origin: String,
    pub frame_origin: String,
    pub cross_site_iframe: bool,
    pub issuer: Option<String>,
    pub account: String,
    pub digits: u8,
    pub period: u32,
    pub current_code: Option<String>,
    pub valid_until_ms: Option<i64>,
    pub prefill_title: String,
    pub prefill_username: String,
    pub prefill_url: String,
    pub entries: Vec<WebTotpBindEntryView>,
    pub phase: WebTotpBindPhaseView,
    pub can_save: bool,
}

pub enum WebTotpBindTargetInput {
    Existing {
        entry_id: String,
    },
    NewLogin {
        title: String,
        username: String,
        url: String,
    },
}

pub struct WebTotpBindConfirmInput {
    pub bind_id: String,
    pub target: WebTotpBindTargetInput,
    pub overwrite_confirmed: bool,
    pub cross_site_confirmed: bool,
}

#[flutter_rust_bridge::frb(sync)]
pub fn autofill_web_totp_bind_view()
-> Result<Option<WebTotpBindView>, super::session::OpenErrorView> {
    Ok(core().web_totp_bind_view_now()?.map(Into::into))
}

#[flutter_rust_bridge::frb(sync)]
pub fn autofill_can_save_web_totp_bind(input: WebTotpBindConfirmInput) -> bool {
    core().can_save_web_totp_bind(input.into())
}

#[flutter_rust_bridge::frb(sync)]
pub fn autofill_confirm_web_totp_bind(input: WebTotpBindConfirmInput) -> ReplyView {
    core().confirm_web_totp_bind(input.into()).into()
}

#[flutter_rust_bridge::frb(sync)]
pub fn autofill_cancel_web_totp_bind(bind_id: String) -> ReplyView {
    core().cancel_web_totp_bind(&bind_id).into()
}

#[flutter_rust_bridge::frb(sync)]
pub fn autofill_dismiss_web_totp_bind(bind_id: String) -> ReplyView {
    core().dismiss_web_totp_bind(&bind_id).into()
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SystemAutofillFieldSetView {
    Username,
    Password,
    UsernamePassword,
    Totp,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SystemAutofillTargetView {
    pub app_id: Option<String>,
    pub web_domain: Option<String>,
    pub web_scheme: Option<String>,
    pub web_origin_verified_by_os: bool,
    pub raw_verified_origin: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SystemAutofillQueryView {
    pub target: SystemAutofillTargetView,
    pub field_set: SystemAutofillFieldSetView,
    pub search: Option<String>,
    pub require_username_and_password: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SystemAutofillMatchLevelView {
    App,
    Host,
    Site,
    Manual,
}

#[derive(Clone, PartialEq, Eq)]
pub struct SystemAutofillCandidateView {
    pub entry_token: String,
    pub title: String,
    pub username: String,
    pub primary_display: Option<String>,
    pub secondary_display: Option<String>,
    pub has_totp: bool,
    pub match_level: SystemAutofillMatchLevelView,
    pub requires_confirmation: bool,
}

impl std::fmt::Debug for SystemAutofillCandidateView {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("SystemAutofillCandidateView")
            .field("has_title", &(!self.title.is_empty()))
            .field("has_username", &(!self.username.is_empty()))
            .field("has_primary_display", &self.primary_display.is_some())
            .field("has_secondary_display", &self.secondary_display.is_some())
            .field("has_totp", &self.has_totp)
            .field("match_level", &self.match_level)
            .field("requires_confirmation", &self.requires_confirmation)
            .finish_non_exhaustive()
    }
}

#[derive(Clone, PartialEq, Eq)]
pub enum SystemAutofillQueryResultView {
    Locked {
        has_target_vault: bool,
    },
    Candidates {
        target_label: String,
        show_app_search: bool,
        items: Vec<SystemAutofillCandidateView>,
    },
}

impl std::fmt::Debug for SystemAutofillQueryResultView {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Locked { has_target_vault } => f
                .debug_struct("Locked")
                .field("has_target_vault", has_target_vault)
                .finish(),
            Self::Candidates {
                target_label,
                show_app_search,
                items,
            } => f
                .debug_struct("Candidates")
                .field("has_target_label", &(!target_label.is_empty()))
                .field("show_app_search", show_app_search)
                .field("item_count", &items.len())
                .finish_non_exhaustive(),
        }
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn system_autofill_query(
    query: SystemAutofillQueryView,
    now_ms: u64,
) -> SystemAutofillQueryResultView {
    let query: keelune_core::SystemFillQuery = query.into();
    core().system_autofill_query(&query, now_ms).into()
}

#[cfg(test)]
mod tests {
    use super::{
        SystemAutofillCandidateView, SystemAutofillFieldSetView, SystemAutofillMatchLevelView,
        SystemAutofillQueryResultView, SystemAutofillQueryView, SystemAutofillTargetView,
        WebTotpBindConfirmInput, WebTotpBindPhaseView, WebTotpBindTargetInput, WebTotpBindView,
        autofill_can_save_web_totp_bind, system_autofill_query,
    };
    use keelune_core::{
        SystemFillCandidate, SystemFillMatchLevel, SystemFillQueryResult, WebTotpBindConfirm,
        WebTotpBindPhase, WebTotpBindTarget, Zeroizing,
    };

    #[test]
    fn raw_verified_origin_delegates_to_core_and_untrusted_flag_is_ignored() {
        let verified: keelune_core::SystemFillTarget = SystemAutofillTargetView {
            app_id: Some("com.android.chrome".into()),
            web_domain: Some("spoofed.invalid".into()),
            web_scheme: Some("http".into()),
            web_origin_verified_by_os: false,
            raw_verified_origin: Some("https://Login.Example.Invalid:8443".into()),
        }
        .into();
        assert_eq!(verified.app_id.as_deref(), Some("com.android.chrome"));
        assert_eq!(
            verified.web_domain.as_deref(),
            Some("login.example.invalid:8443")
        );
        assert_eq!(verified.web_scheme.as_deref(), Some("https"));
        assert!(verified.web_origin_verified_by_os);

        let invalid_raw: keelune_core::SystemFillTarget = SystemAutofillTargetView {
            app_id: Some("com.android.chrome".into()),
            web_domain: Some("spoofed.invalid".into()),
            web_scheme: Some("https".into()),
            web_origin_verified_by_os: true,
            raw_verified_origin: Some("https://login.example.invalid/path".into()),
        }
        .into();
        assert!(!invalid_raw.web_origin_verified_by_os);
        assert!(invalid_raw.web_domain.is_none());
        assert!(invalid_raw.web_scheme.is_none());

        let autofill_service: keelune_core::SystemFillTarget = SystemAutofillTargetView {
            app_id: Some("com.android.chrome".into()),
            web_domain: Some("login.example.invalid".into()),
            web_scheme: Some("https".into()),
            web_origin_verified_by_os: true,
            raw_verified_origin: None,
        }
        .into();
        assert_eq!(
            autofill_service.web_domain.as_deref(),
            Some("login.example.invalid")
        );
        assert_eq!(autofill_service.web_scheme.as_deref(), Some("https"));
        assert!(!autofill_service.web_origin_verified_by_os);

        let reply = system_autofill_query(
            SystemAutofillQueryView {
                target: SystemAutofillTargetView {
                    app_id: Some("com.android.chrome".into()),
                    web_domain: None,
                    web_scheme: None,
                    web_origin_verified_by_os: false,
                    raw_verified_origin: Some("https://login.example.invalid".into()),
                },
                field_set: SystemAutofillFieldSetView::UsernamePassword,
                search: None,
                require_username_and_password: true,
            },
            1_000,
        );
        assert!(matches!(
            reply,
            super::SystemAutofillQueryResultView::Locked { .. }
        ));
    }

    #[test]
    fn system_autofill_candidate_and_result_preserve_display_flags_and_redact_debug() {
        let candidate = SystemAutofillCandidateView::from(SystemFillCandidate {
            entry_token: "synthetic-entry-token-sentinel".into(),
            title: "Synthetic Title Sentinel".into(),
            username: "synthetic-user-sentinel".into(),
            primary_display: Some("Synthetic Primary Sentinel".into()),
            secondary_display: Some("Synthetic Secondary Sentinel".into()),
            has_totp: true,
            match_level: SystemFillMatchLevel::Host,
            requires_confirmation: false,
        });
        assert_eq!(
            candidate.primary_display.as_deref(),
            Some("Synthetic Primary Sentinel")
        );
        assert_eq!(
            candidate.secondary_display.as_deref(),
            Some("Synthetic Secondary Sentinel")
        );
        assert_eq!(candidate.match_level, SystemAutofillMatchLevelView::Host);

        let result = SystemAutofillQueryResultView::from(SystemFillQueryResult::Candidates {
            target_label: "https://target.example.invalid".into(),
            show_app_search: true,
            items: vec![SystemFillCandidate {
                entry_token: "synthetic-entry-token-sentinel".into(),
                title: "Synthetic Title Sentinel".into(),
                username: "synthetic-user-sentinel".into(),
                primary_display: Some("Synthetic Primary Sentinel".into()),
                secondary_display: Some("Synthetic Secondary Sentinel".into()),
                has_totp: true,
                match_level: SystemFillMatchLevel::Host,
                requires_confirmation: false,
            }],
        });
        assert!(matches!(
            result,
            SystemAutofillQueryResultView::Candidates {
                show_app_search: true,
                ref items,
                ..
            } if items.len() == 1
        ));

        for rendered in [
            format!("{candidate:?}"),
            format!("{candidate:#?}"),
            format!("{result:?}"),
            format!("{result:#?}"),
        ] {
            for secret in [
                "synthetic-entry-token-sentinel",
                "Synthetic Title Sentinel",
                "synthetic-user-sentinel",
                "Synthetic Primary Sentinel",
                "Synthetic Secondary Sentinel",
                "target.example.invalid",
            ] {
                assert!(!rendered.contains(secret));
            }
        }
    }

    #[test]
    fn web_totp_bind_view_projects_can_save_and_preflight_delegates_to_core() {
        let view = WebTotpBindView::from(keelune_core::WebTotpBindView {
            bind_id: "bind-1".into(),
            request_id: "req-1".into(),
            session: "sess-1".into(),
            page_url: "https://example.invalid/totp".into(),
            top_origin: "https://example.invalid".into(),
            frame_origin: "https://example.invalid".into(),
            cross_site_iframe: false,
            issuer: None,
            account: "alice".into(),
            digits: 6,
            period: 30,
            current_code: Some(Zeroizing::new("123456".into())),
            valid_until_ms: Some(30_000),
            prefill_title: "Example".into(),
            prefill_username: "alice".into(),
            prefill_url: "https://example.invalid/totp".into(),
            entries: Vec::new(),
            phase: WebTotpBindPhase::PendingConfirm,
            can_save: true,
        });
        assert!(view.can_save);
        assert!(!autofill_can_save_web_totp_bind(WebTotpBindConfirmInput {
            bind_id: "missing-bind".into(),
            target: WebTotpBindTargetInput::Existing {
                entry_id: "missing-entry".into(),
            },
            overwrite_confirmed: false,
            cross_site_confirmed: false,
        }));
    }

    #[test]
    fn confirm_input_keeps_target_and_both_confirmations() {
        let core: WebTotpBindConfirm = WebTotpBindConfirmInput {
            bind_id: "synthetic-bind".into(),
            target: WebTotpBindTargetInput::Existing {
                entry_id: "synthetic-entry".into(),
            },
            overwrite_confirmed: true,
            cross_site_confirmed: false,
        }
        .into();
        assert_eq!(core.bind_id, "synthetic-bind");
        assert_eq!(
            core.target,
            WebTotpBindTarget::Existing {
                entry: "synthetic-entry".into()
            }
        );
        assert!(core.overwrite_confirmed);
        assert!(!core.cross_site_confirmed);
    }

    #[test]
    fn new_login_target_keeps_all_three_fields() {
        let target: WebTotpBindTarget = WebTotpBindTargetInput::NewLogin {
            title: "synthetic-title".into(),
            username: "synthetic-user".into(),
            url: "https://example.invalid/".into(),
        }
        .into();
        assert_eq!(
            target,
            WebTotpBindTarget::NewLogin {
                title: "synthetic-title".into(),
                username: "synthetic-user".into(),
                url: "https://example.invalid/".into(),
            }
        );
    }

    #[test]
    fn completed_phase_keeps_the_three_state_filled_flag() {
        for filled in [None, Some(false), Some(true)] {
            let view: WebTotpBindPhaseView = WebTotpBindPhase::Completed {
                entry: "synthetic-entry".into(),
                group: "synthetic-group".into(),
                filled,
            }
            .into();
            assert!(matches!(
                view,
                WebTotpBindPhaseView::Completed { filled: got, .. } if got == filled
            ));
        }
    }
}
