//! Safe FRB projections for Android and desktop browser passkey flows.
//! Private keys and signed WebAuthn response payloads never cross this boundary.

use std::fmt;

use keeva_core::{
    PasskeyAssertCandidate, PasskeyAssertQueryResult, PasskeyBlockReason, PasskeyCreateCandidate,
    PasskeyCreateConfirm, PasskeyCreatePreview, PasskeyCreateTarget, PasskeyRequestContext,
    PasskeySessionError,
};

use super::session::core;
use super::ui::{CommandResultView, dispatch_reply};

fn decode_b64url_32(input: &str) -> Option<[u8; 32]> {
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

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PasskeyBlockReasonView {
    ReadOnly,
    OfflineCache,
    DraftActive,
    SaveBlocked,
    ExcludedCredential,
}

impl From<PasskeyBlockReason> for PasskeyBlockReasonView {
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

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PasskeySessionErrorView {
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

impl From<PasskeySessionError> for PasskeySessionErrorView {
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

#[derive(Clone, PartialEq, Eq)]
pub struct PasskeyRequestContextView {
    pub request_json: String,
    pub client_data_hash_b64: Option<String>,
    pub app_id: Option<String>,
    pub raw_verified_origin: Option<String>,
    pub apk_cert_sha256_b64: Option<String>,
}

impl fmt::Debug for PasskeyRequestContextView {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("PasskeyRequestContextView")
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

impl TryFrom<PasskeyRequestContextView> for PasskeyRequestContext {
    type Error = PasskeySessionErrorView;

    fn try_from(view: PasskeyRequestContextView) -> Result<Self, Self::Error> {
        let client_data_hash = match view.client_data_hash_b64.as_deref() {
            None | Some("") => None,
            Some(encoded) => {
                Some(decode_b64url_32(encoded).ok_or(PasskeySessionErrorView::InvalidRequest)?)
            }
        };
        let apk_cert_sha256 = match view.apk_cert_sha256_b64.as_deref() {
            None | Some("") => None,
            Some(encoded) => {
                Some(decode_b64url_32(encoded).ok_or(PasskeySessionErrorView::InvalidRequest)?)
            }
        };
        Ok(Self {
            request_json: view.request_json,
            client_data_hash,
            app_id: view.app_id.filter(|s| !s.is_empty()),
            raw_verified_origin: view.raw_verified_origin.filter(|s| !s.is_empty()),
            apk_cert_sha256,
        })
    }
}

#[derive(Clone, PartialEq, Eq)]
pub struct PasskeyAssertCandidateView {
    pub token: String,
    pub entry_title: String,
    pub rp_id: String,
    pub username: String,
    pub user_display_name: Option<String>,
    pub credential_id: String,
    pub requires_confirmation: bool,
}

impl fmt::Debug for PasskeyAssertCandidateView {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("PasskeyAssertCandidateView")
            .field("requires_confirmation", &self.requires_confirmation)
            .finish_non_exhaustive()
    }
}

impl From<PasskeyAssertCandidate> for PasskeyAssertCandidateView {
    fn from(candidate: PasskeyAssertCandidate) -> Self {
        Self {
            token: candidate.token,
            entry_title: candidate.entry_title,
            rp_id: candidate.rp_id,
            username: candidate.username,
            user_display_name: candidate.user_display_name,
            credential_id: candidate.credential_id,
            requires_confirmation: candidate.requires_confirmation,
        }
    }
}

#[derive(Clone, PartialEq, Eq)]
pub enum PasskeyAssertQueryResultView {
    Locked {
        has_target_vault: bool,
    },
    Error {
        error: PasskeySessionErrorView,
    },
    Candidates {
        rp_id: String,
        origin_label: String,
        app_id: Option<String>,
        origin_verified_by_browser: bool,
        items: Vec<PasskeyAssertCandidateView>,
    },
}

impl fmt::Debug for PasskeyAssertQueryResultView {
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

impl From<PasskeyAssertQueryResult> for PasskeyAssertQueryResultView {
    fn from(result: PasskeyAssertQueryResult) -> Self {
        match result {
            PasskeyAssertQueryResult::Locked { has_target_vault } => {
                Self::Locked { has_target_vault }
            }
            PasskeyAssertQueryResult::Error { error } => Self::Error {
                error: error.into(),
            },
            PasskeyAssertQueryResult::Candidates {
                rp_id,
                origin_label,
                app_id,
                origin_verified_by_browser,
                items,
            } => Self::Candidates {
                rp_id,
                origin_label,
                app_id,
                origin_verified_by_browser,
                items: items.into_iter().map(Into::into).collect(),
            },
        }
    }
}

#[derive(Clone, PartialEq, Eq)]
pub struct PasskeyCreateCandidateView {
    pub entry_id: String,
    pub title: String,
    pub username: String,
    pub has_existing_passkey: bool,
    pub existing_passkey_rp_id: Option<String>,
}

impl fmt::Debug for PasskeyCreateCandidateView {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("PasskeyCreateCandidateView")
            .field("has_existing_passkey", &self.has_existing_passkey)
            .finish_non_exhaustive()
    }
}

impl From<PasskeyCreateCandidate> for PasskeyCreateCandidateView {
    fn from(candidate: PasskeyCreateCandidate) -> Self {
        Self {
            entry_id: candidate.entry_id,
            title: candidate.title,
            username: candidate.username,
            has_existing_passkey: candidate.has_existing_passkey,
            existing_passkey_rp_id: candidate.existing_passkey_rp_id,
        }
    }
}

#[derive(Clone, PartialEq, Eq)]
pub struct PasskeyCreatePreviewView {
    pub session_id: String,
    pub rp_id: String,
    pub rp_name: String,
    pub origin_label: String,
    pub app_id: Option<String>,
    pub origin_verified_by_browser: bool,
    pub username: String,
    pub user_display_name: Option<String>,
    pub prefill_title: String,
    pub prefill_username: String,
    pub prefill_url: String,
    pub candidates: Vec<PasskeyCreateCandidateView>,
    pub can_save: bool,
    pub block_reason: Option<PasskeyBlockReasonView>,
}

impl fmt::Debug for PasskeyCreatePreviewView {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("PasskeyCreatePreviewView")
            .field(
                "origin_verified_by_browser",
                &self.origin_verified_by_browser,
            )
            .field("candidate_count", &self.candidates.len())
            .field("can_save", &self.can_save)
            .field("block_reason", &self.block_reason)
            .finish_non_exhaustive()
    }
}

impl From<PasskeyCreatePreview> for PasskeyCreatePreviewView {
    fn from(preview: PasskeyCreatePreview) -> Self {
        Self {
            session_id: preview.session_id,
            rp_id: preview.rp_id,
            rp_name: preview.rp_name,
            origin_label: preview.origin_label,
            app_id: preview.app_id,
            origin_verified_by_browser: preview.origin_verified_by_browser,
            username: preview.username,
            user_display_name: preview.user_display_name,
            prefill_title: preview.prefill_title,
            prefill_username: preview.prefill_username,
            prefill_url: preview.prefill_url,
            candidates: preview.candidates.into_iter().map(Into::into).collect(),
            can_save: preview.can_save,
            block_reason: preview.block_reason.map(Into::into),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum PasskeyCreateTargetInput {
    Existing {
        entry_id: String,
    },
    NewLogin {
        title: String,
        username: String,
        url: String,
    },
}

impl From<PasskeyCreateTargetInput> for PasskeyCreateTarget {
    fn from(target: PasskeyCreateTargetInput) -> Self {
        match target {
            PasskeyCreateTargetInput::Existing { entry_id } => Self::Existing { entry_id },
            PasskeyCreateTargetInput::NewLogin {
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

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PasskeyCreateConfirmInput {
    pub session_id: String,
    pub target: PasskeyCreateTargetInput,
    pub overwrite_confirmed: bool,
}

impl From<PasskeyCreateConfirmInput> for PasskeyCreateConfirm {
    fn from(input: PasskeyCreateConfirmInput) -> Self {
        Self {
            session_id: input.session_id,
            target: input.target.into(),
            overwrite_confirmed: input.overwrite_confirmed,
        }
    }
}

#[derive(Clone, PartialEq, Eq)]
pub enum WebPasskeyCreatePhaseView {
    PendingConfirm,
    Saving,
    ReadbackUncertain,
    Completed { entry_id: String, group_id: String },
    Failed { error: PasskeySessionErrorView },
}

impl fmt::Debug for WebPasskeyCreatePhaseView {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::PendingConfirm => f.write_str("PendingConfirm"),
            Self::Saving => f.write_str("Saving"),
            Self::ReadbackUncertain => f.write_str("ReadbackUncertain"),
            Self::Completed { .. } => f.write_str("Completed"),
            Self::Failed { error } => f.debug_struct("Failed").field("error", error).finish(),
        }
    }
}

impl From<keeva_core::WebPasskeyCreatePhase> for WebPasskeyCreatePhaseView {
    fn from(phase: keeva_core::WebPasskeyCreatePhase) -> Self {
        match phase {
            keeva_core::WebPasskeyCreatePhase::PendingConfirm => Self::PendingConfirm,
            keeva_core::WebPasskeyCreatePhase::Saving => Self::Saving,
            keeva_core::WebPasskeyCreatePhase::ReadbackUncertain => Self::ReadbackUncertain,
            keeva_core::WebPasskeyCreatePhase::Completed { entry, group } => Self::Completed {
                entry_id: entry,
                group_id: group,
            },
            keeva_core::WebPasskeyCreatePhase::Failed { error } => Self::Failed {
                error: error.into(),
            },
        }
    }
}

#[derive(Clone, PartialEq, Eq)]
pub struct WebPasskeyCreateView {
    pub session_id: String,
    pub request_id: String,
    pub session: String,
    pub rp_id: String,
    pub rp_name: String,
    pub origin_label: String,
    pub username: String,
    pub user_display_name: Option<String>,
    pub prefill_title: String,
    pub prefill_username: String,
    pub prefill_url: String,
    pub candidates: Vec<PasskeyCreateCandidateView>,
    pub phase: WebPasskeyCreatePhaseView,
    pub can_save: bool,
    pub block_reason: Option<PasskeyBlockReasonView>,
}

impl fmt::Debug for WebPasskeyCreateView {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("WebPasskeyCreateView")
            .field("phase", &self.phase)
            .field("candidate_count", &self.candidates.len())
            .field("can_save", &self.can_save)
            .field("block_reason", &self.block_reason)
            .finish_non_exhaustive()
    }
}

impl From<keeva_core::WebPasskeyCreateView> for WebPasskeyCreateView {
    fn from(view: keeva_core::WebPasskeyCreateView) -> Self {
        Self {
            session_id: view.session_id,
            request_id: view.request_id,
            session: view.session,
            rp_id: view.rp_id,
            rp_name: view.rp_name,
            origin_label: view.origin_label,
            username: view.username,
            user_display_name: view.user_display_name,
            prefill_title: view.prefill_title,
            prefill_username: view.prefill_username,
            prefill_url: view.prefill_url,
            candidates: view.candidates.into_iter().map(Into::into).collect(),
            phase: view.phase.into(),
            can_save: view.can_save,
            block_reason: view.block_reason.map(Into::into),
        }
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn autofill_web_passkey_create_view() -> Option<WebPasskeyCreateView> {
    core().web_passkey_create_view().map(Into::into)
}

#[flutter_rust_bridge::frb(sync)]
pub fn autofill_confirm_web_passkey_create(input: PasskeyCreateConfirmInput) -> CommandResultView {
    dispatch_reply(core().confirm_web_passkey_create(input.into()))
}

#[flutter_rust_bridge::frb(sync)]
pub fn autofill_cancel_web_passkey_create(session_id: String) -> CommandResultView {
    dispatch_reply(core().cancel_web_passkey_create(&session_id))
}

#[flutter_rust_bridge::frb(sync)]
pub fn passkey_query_assert(
    request: PasskeyRequestContextView,
    now_ms: u64,
) -> PasskeyAssertQueryResultView {
    let Ok(context) = PasskeyRequestContext::try_from(request) else {
        return PasskeyAssertQueryResultView::Error {
            error: PasskeySessionErrorView::InvalidRequest,
        };
    };
    core().passkey_query_assert(&context, now_ms).into()
}

#[flutter_rust_bridge::frb(sync)]
pub fn passkey_prepare_create(
    request: PasskeyRequestContextView,
    now_ms: u64,
) -> Result<PasskeyCreatePreviewView, PasskeySessionErrorView> {
    let context = PasskeyRequestContext::try_from(request)?;
    Ok(core().passkey_prepare_create(&context, now_ms)?.into())
}

#[flutter_rust_bridge::frb(sync)]
pub fn passkey_confirm_create(
    confirm: PasskeyCreateConfirmInput,
    now_ms: u64,
) -> Result<CommandResultView, PasskeySessionErrorView> {
    Ok(dispatch_reply(
        core().passkey_confirm_create(&confirm.into(), now_ms)?,
    ))
}

#[flutter_rust_bridge::frb(sync)]
pub fn passkey_cancel_create(session_id: String) {
    core().passkey_cancel_create(&session_id);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn web_passkey_view_preserves_metadata_and_redacts_terminal_debug() {
        let marker = "synthetic-sensitive-metadata";
        let view: WebPasskeyCreateView = keeva_core::WebPasskeyCreateView {
            session_id: marker.into(),
            request_id: marker.into(),
            session: marker.into(),
            rp_id: marker.into(),
            rp_name: marker.into(),
            origin_label: marker.into(),
            username: marker.into(),
            user_display_name: Some(marker.into()),
            prefill_title: marker.into(),
            prefill_username: marker.into(),
            prefill_url: marker.into(),
            candidates: vec![PasskeyCreateCandidate {
                entry_id: marker.into(),
                title: marker.into(),
                username: marker.into(),
                has_existing_passkey: true,
                existing_passkey_rp_id: Some(marker.into()),
            }],
            phase: keeva_core::WebPasskeyCreatePhase::Completed {
                entry: marker.into(),
                group: marker.into(),
            },
            can_save: false,
            block_reason: Some(PasskeyBlockReason::DraftActive),
        }
        .into();
        assert_eq!(view.session_id, marker);
        assert_eq!(view.request_id, marker);
        assert_eq!(view.origin_label, marker);
        assert_eq!(view.user_display_name.as_deref(), Some(marker));
        assert_eq!(view.candidates[0].entry_id, marker);
        assert!(view.candidates[0].has_existing_passkey);
        assert_eq!(view.block_reason, Some(PasskeyBlockReasonView::DraftActive));
        assert_eq!(
            view.phase,
            WebPasskeyCreatePhaseView::Completed {
                entry_id: marker.into(),
                group_id: marker.into(),
            }
        );
        assert!(!format!("{view:?}").contains(marker));
        assert!(!format!("{:?}", view.phase).contains(marker));
    }

    #[test]
    fn web_passkey_phase_conversion_preserves_all_states() {
        use keeva_core::WebPasskeyCreatePhase as Phase;
        for (phase, expected) in [
            (
                Phase::PendingConfirm,
                WebPasskeyCreatePhaseView::PendingConfirm,
            ),
            (Phase::Saving, WebPasskeyCreatePhaseView::Saving),
            (
                Phase::ReadbackUncertain,
                WebPasskeyCreatePhaseView::ReadbackUncertain,
            ),
            (
                Phase::Failed {
                    error: PasskeySessionError::SaveFailed,
                },
                WebPasskeyCreatePhaseView::Failed {
                    error: PasskeySessionErrorView::SaveFailed,
                },
            ),
        ] {
            assert_eq!(WebPasskeyCreatePhaseView::from(phase), expected);
        }
    }

    #[test]
    fn web_passkey_commands_delegate_without_creating_an_unowned_save() {
        assert!(autofill_web_passkey_create_view().is_none());
        let core_reply = core().confirm_web_passkey_create(
            PasskeyCreateConfirmInput {
                session_id: "synthetic-unowned-session".into(),
                target: PasskeyCreateTargetInput::NewLogin {
                    title: "Synthetic Login".into(),
                    username: "synthetic-user".into(),
                    url: "https://example.invalid".into(),
                },
                overwrite_confirmed: false,
            }
            .into(),
        );
        assert!(core_reply.effects.is_empty());
        assert!(
            core()
                .cancel_web_passkey_create("synthetic-unowned-session")
                .effects
                .is_empty()
        );
        let reply = autofill_confirm_web_passkey_create(PasskeyCreateConfirmInput {
            session_id: "synthetic-unowned-session".into(),
            target: PasskeyCreateTargetInput::NewLogin {
                title: "Synthetic Login".into(),
                username: "synthetic-user".into(),
                url: "https://example.invalid".into(),
            },
            overwrite_confirmed: false,
        });
        assert!(!reply.changed);
        assert!(!autofill_cancel_web_passkey_create("synthetic-unowned-session".into()).changed);
        assert!(autofill_web_passkey_create_view().is_none());
    }

    #[test]
    fn passkey_request_rejects_invalid_base64_and_redacts_debug() {
        let bad = PasskeyRequestContextView {
            request_json: "synthetic-request-secret".into(),
            client_data_hash_b64: Some("not-valid".into()),
            app_id: Some("com.synthetic.app".into()),
            raw_verified_origin: Some("https://secret.example.invalid".into()),
            apk_cert_sha256_b64: Some("also-bad".into()),
        };
        let debug = format!("{bad:?}");
        for secret in [
            "synthetic-request-secret",
            "com.synthetic.app",
            "secret.example.invalid",
            "not-valid",
            "also-bad",
        ] {
            assert!(!debug.contains(secret));
        }
        assert_eq!(
            passkey_query_assert(bad.clone(), 1_000),
            PasskeyAssertQueryResultView::Error {
                error: PasskeySessionErrorView::InvalidRequest,
            }
        );
        assert_eq!(
            passkey_prepare_create(bad, 1_000),
            Err(PasskeySessionErrorView::InvalidRequest)
        );
    }

    #[test]
    fn passkey_confirm_input_preserves_target_and_overwrite_flag() {
        let confirm: PasskeyCreateConfirm = PasskeyCreateConfirmInput {
            session_id: "sess-1".into(),
            target: PasskeyCreateTargetInput::Existing {
                entry_id: "s/e".into(),
            },
            overwrite_confirmed: true,
        }
        .into();
        assert_eq!(confirm.session_id, "sess-1");
        assert!(confirm.overwrite_confirmed);
        assert_eq!(
            confirm.target,
            PasskeyCreateTarget::Existing {
                entry_id: "s/e".into()
            }
        );
    }
}
