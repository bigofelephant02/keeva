//! Autofill settings, pairing decisions, and local transport events.

use super::session::{ReplyView, core};
use keelune_core::{LocalIpcEvent, Zeroizing, autofill::AutofillIssue};

pub enum AutofillIssueView {
    SecureStore,
    Connection,
}

impl From<AutofillIssue> for AutofillIssueView {
    fn from(issue: AutofillIssue) -> Self {
        match issue {
            AutofillIssue::SecureStore => Self::SecureStore,
            AutofillIssue::Connection => Self::Connection,
        }
    }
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

#[flutter_rust_bridge::frb(sync)]
pub fn autofill_set_enabled(enabled: bool) -> ReplyView {
    core().autofill_set_enabled(enabled).into()
}

#[flutter_rust_bridge::frb(sync)]
pub fn autofill_decide_pairing(id: String, approved: bool) -> ReplyView {
    core().autofill_decide_pairing(&id, approved).into()
}

#[flutter_rust_bridge::frb(sync)]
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

impl From<keelune_core::WebTotpMatchLevel> for WebTotpMatchLevelView {
    fn from(level: keelune_core::WebTotpMatchLevel) -> Self {
        match level {
            keelune_core::WebTotpMatchLevel::Host => Self::Host,
            keelune_core::WebTotpMatchLevel::Site => Self::Site,
            keelune_core::WebTotpMatchLevel::Manual => Self::Manual,
        }
    }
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

impl From<keelune_core::WebTotpBindError> for WebTotpBindErrorView {
    fn from(error: keelune_core::WebTotpBindError) -> Self {
        use keelune_core::WebTotpBindError as E;
        match error {
            E::Unsupported => Self::Unsupported,
            E::Unavailable => Self::Unavailable,
            E::Busy => Self::Busy,
            E::Denied => Self::Denied,
            E::Cancelled => Self::Cancelled,
            E::Timeout => Self::Timeout,
            E::ReadOnly => Self::ReadOnly,
            E::DraftActive => Self::DraftActive,
            E::SaveBlocked => Self::SaveBlocked,
            E::InvalidUpload => Self::InvalidUpload,
            E::TooLarge => Self::TooLarge,
            E::UnsupportedFormat => Self::UnsupportedFormat,
            E::InvalidImage => Self::InvalidImage,
            E::NoQrFound => Self::NoQrFound,
            E::NotOtpAuth => Self::NotOtpAuth,
            E::UnsupportedHotp => Self::UnsupportedHotp,
            E::MultipleQrCodes => Self::MultipleQrCodes,
            E::InvalidConfig => Self::InvalidConfig,
            E::SaveFailed => Self::SaveFailed,
            E::ReadbackUncertain => Self::ReadbackUncertain,
        }
    }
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

impl From<keelune_core::WebTotpBindPhase> for WebTotpBindPhaseView {
    fn from(phase: keelune_core::WebTotpBindPhase) -> Self {
        use keelune_core::WebTotpBindPhase as P;
        match phase {
            P::PendingConfirm => Self::PendingConfirm,
            P::Saving => Self::Saving,
            P::ReadbackUncertain => Self::ReadbackUncertain,
            P::Completed {
                entry,
                group,
                filled,
            } => Self::Completed {
                entry_id: entry,
                group_id: group,
                filled,
            },
            P::Failed { error } => Self::Failed {
                error: error.into(),
            },
        }
    }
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
}

impl From<keelune_core::WebTotpBindView> for WebTotpBindView {
    fn from(view: keelune_core::WebTotpBindView) -> Self {
        Self {
            bind_id: view.bind_id,
            request_id: view.request_id,
            session: view.session,
            page_url: view.page_url,
            top_origin: view.top_origin,
            frame_origin: view.frame_origin,
            cross_site_iframe: view.cross_site_iframe,
            issuer: view.issuer,
            account: view.account,
            digits: view.digits,
            period: view.period,
            current_code: view.current_code.map(|code| code.as_str().to_owned()),
            valid_until_ms: view.valid_until_ms,
            prefill_title: view.prefill_title,
            prefill_username: view.prefill_username,
            prefill_url: view.prefill_url,
            entries: view
                .entries
                .into_iter()
                .map(|entry| WebTotpBindEntryView {
                    entry_id: entry.entry,
                    group_id: entry.group,
                    title: entry.title,
                    username: entry.username,
                    match_level: entry.match_level.into(),
                    requires_overwrite_confirm: entry.requires_overwrite_confirm,
                    requires_cross_site_confirm: entry.requires_cross_site_confirm,
                })
                .collect(),
            phase: view.phase.into(),
        }
    }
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

impl From<WebTotpBindTargetInput> for keelune_core::WebTotpBindTarget {
    fn from(target: WebTotpBindTargetInput) -> Self {
        match target {
            WebTotpBindTargetInput::Existing { entry_id } => Self::Existing { entry: entry_id },
            WebTotpBindTargetInput::NewLogin {
                title,
                username,
                url,
            } => Self::NewLogin {
                title,
                username,
                url,
            },
        }
    }
}

pub struct WebTotpBindConfirmInput {
    pub bind_id: String,
    pub target: WebTotpBindTargetInput,
    pub overwrite_confirmed: bool,
    pub cross_site_confirmed: bool,
}

impl From<WebTotpBindConfirmInput> for keelune_core::WebTotpBindConfirm {
    fn from(input: WebTotpBindConfirmInput) -> Self {
        Self {
            bind_id: input.bind_id,
            target: input.target.into(),
            overwrite_confirmed: input.overwrite_confirmed,
            cross_site_confirmed: input.cross_site_confirmed,
        }
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn autofill_web_totp_bind_view()
-> Result<Option<WebTotpBindView>, super::session::OpenErrorView> {
    let now_ms = super::session::now_ms_i64()?;
    Ok(core().web_totp_bind_view(now_ms).map(Into::into))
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

#[cfg(test)]
mod tests {
    use super::{WebTotpBindConfirmInput, WebTotpBindPhaseView, WebTotpBindTargetInput};
    use keelune_core::{WebTotpBindConfirm, WebTotpBindPhase, WebTotpBindTarget};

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
