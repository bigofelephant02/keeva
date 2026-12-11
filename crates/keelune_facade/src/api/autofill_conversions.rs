use super::autofill::{
    AutofillIssueView, SystemAutofillCandidateView, SystemAutofillFieldSetView,
    SystemAutofillMatchLevelView, SystemAutofillQueryResultView, SystemAutofillQueryView,
    SystemAutofillTargetView, WebTotpBindConfirmInput, WebTotpBindEntryView, WebTotpBindErrorView,
    WebTotpBindPhaseView, WebTotpBindTargetInput, WebTotpBindView, WebTotpMatchLevelView,
};
use keelune_core::autofill::AutofillIssue;

impl From<AutofillIssue> for AutofillIssueView {
    fn from(issue: AutofillIssue) -> Self {
        match issue {
            AutofillIssue::SecureStore => Self::SecureStore,
            AutofillIssue::Connection => Self::Connection,
        }
    }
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
            can_save: view.can_save,
        }
    }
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

impl From<SystemAutofillFieldSetView> for keelune_core::SystemFillFieldSet {
    fn from(value: SystemAutofillFieldSetView) -> Self {
        match value {
            SystemAutofillFieldSetView::Username => Self::Username,
            SystemAutofillFieldSetView::Password => Self::Password,
            SystemAutofillFieldSetView::UsernamePassword => Self::UsernamePassword,
            SystemAutofillFieldSetView::Totp => Self::Totp,
        }
    }
}

impl From<SystemAutofillTargetView> for keelune_core::SystemFillTarget {
    fn from(value: SystemAutofillTargetView) -> Self {
        if let Some(raw) = value.raw_verified_origin {
            return Self::from_raw_calling_origin(value.app_id.as_deref(), Some(raw.as_str()));
        }
        Self {
            app_id: value.app_id,
            web_domain: value.web_domain,
            web_scheme: value.web_scheme,
            web_origin_verified_by_os: false,
        }
    }
}

impl From<SystemAutofillQueryView> for keelune_core::SystemFillQuery {
    fn from(value: SystemAutofillQueryView) -> Self {
        Self {
            target: value.target.into(),
            field_set: value.field_set.into(),
            search: value.search,
            require_username_and_password: value.require_username_and_password,
        }
    }
}

impl From<keelune_core::SystemFillMatchLevel> for SystemAutofillMatchLevelView {
    fn from(value: keelune_core::SystemFillMatchLevel) -> Self {
        match value {
            keelune_core::SystemFillMatchLevel::App => Self::App,
            keelune_core::SystemFillMatchLevel::Host => Self::Host,
            keelune_core::SystemFillMatchLevel::Site => Self::Site,
            keelune_core::SystemFillMatchLevel::Manual => Self::Manual,
        }
    }
}

impl From<keelune_core::SystemFillCandidate> for SystemAutofillCandidateView {
    fn from(value: keelune_core::SystemFillCandidate) -> Self {
        Self {
            entry_token: value.entry_token,
            title: value.title,
            username: value.username,
            primary_display: value.primary_display,
            secondary_display: value.secondary_display,
            has_totp: value.has_totp,
            match_level: value.match_level.into(),
            requires_confirmation: value.requires_confirmation,
        }
    }
}

impl From<keelune_core::SystemFillQueryResult> for SystemAutofillQueryResultView {
    fn from(value: keelune_core::SystemFillQueryResult) -> Self {
        match value {
            keelune_core::SystemFillQueryResult::Locked { has_target_vault } => {
                Self::Locked { has_target_vault }
            }
            keelune_core::SystemFillQueryResult::Candidates {
                target_label,
                show_app_search,
                items,
            } => Self::Candidates {
                target_label,
                show_app_search,
                items: items.into_iter().map(Into::into).collect(),
            },
        }
    }
}
