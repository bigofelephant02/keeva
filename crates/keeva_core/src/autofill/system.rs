//! Android system autofill (`AutofillService` + `CredentialProviderService`) engine.
//! Read-only against committed snapshots; tokens are single-use and epoch/generation-bound.

mod allowlist;
mod assist;
mod engine;
mod query;
#[cfg(test)]
mod tests;

use zeroize::Zeroizing;

#[cfg(test)]
use allowlist::resolve_target_label;
pub use allowlist::{OWN_ANDROID_PACKAGE, PRIVILEGED_ANDROID_BROWSERS_JSON, parse_calling_origin};
pub use assist::classify_assist_form;
pub(crate) use engine::SystemFillState;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SystemFillFieldSet {
    Username,
    Password,
    UsernamePassword,
    Totp,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct SystemFillTarget {
    pub app_id: Option<String>,
    pub web_domain: Option<String>,
    pub web_scheme: Option<String>,
    pub web_origin_verified_by_os: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SystemCallingOrigin {
    pub origin: String,
    pub web_domain: String,
    pub web_scheme: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SystemRawOriginQuery {
    pub app_id: Option<String>,
    pub raw_verified_origin: Option<String>,
    pub field_set: SystemFillFieldSet,
    pub search: Option<String>,
    pub require_username_and_password: bool,
}

impl SystemRawOriginQuery {
    pub fn to_system_fill_query(&self) -> SystemFillQuery {
        SystemFillQuery {
            target: SystemFillTarget::from_raw_calling_origin(
                self.app_id.as_deref(),
                self.raw_verified_origin.as_deref(),
            ),
            field_set: self.field_set,
            search: self.search.clone(),
            require_username_and_password: self.require_username_and_password,
        }
    }
}

impl SystemFillTarget {
    pub fn from_raw_calling_origin(
        app_id: Option<&str>,
        raw_verified_origin: Option<&str>,
    ) -> Self {
        let parsed = raw_verified_origin.and_then(parse_calling_origin);
        Self {
            app_id: app_id.map(str::to_owned),
            web_domain: parsed.as_ref().map(|o| o.web_domain.clone()),
            web_scheme: parsed.as_ref().map(|o| o.web_scheme.clone()),
            web_origin_verified_by_os: parsed.is_some(),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SystemFillQuery {
    pub target: SystemFillTarget,
    pub field_set: SystemFillFieldSet,
    pub search: Option<String>,
    pub require_username_and_password: bool,
}

#[derive(Clone, Copy, Debug, Eq, Ord, PartialEq, PartialOrd)]
pub enum SystemFillMatchLevel {
    App,
    Host,
    Site,
    Manual,
}

#[derive(Clone, PartialEq, Eq)]
pub struct SystemFillCandidate {
    pub entry_token: String,
    pub title: String,
    pub username: String,
    pub primary_display: Option<String>,
    pub secondary_display: Option<String>,
    pub has_totp: bool,
    pub match_level: SystemFillMatchLevel,
    pub requires_confirmation: bool,
}

impl std::fmt::Debug for SystemFillCandidate {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("SystemFillCandidate")
            .field("has_title", &!self.title.is_empty())
            .field("has_username", &!self.username.is_empty())
            .field("has_primary_display", &self.primary_display.is_some())
            .field("has_secondary_display", &self.secondary_display.is_some())
            .field("has_totp", &self.has_totp)
            .field("match_level", &self.match_level)
            .field("requires_confirmation", &self.requires_confirmation)
            .finish_non_exhaustive()
    }
}

#[derive(Clone, PartialEq, Eq)]
pub enum SystemFillQueryResult {
    Locked {
        has_target_vault: bool,
    },
    Candidates {
        target_label: String,
        show_app_search: bool,
        items: Vec<SystemFillCandidate>,
    },
}

impl std::fmt::Debug for SystemFillQueryResult {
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
                .field("has_target_label", &!target_label.is_empty())
                .field("show_app_search", show_app_search)
                .field("item_count", &items.len())
                .finish_non_exhaustive(),
        }
    }
}

#[derive(Clone, PartialEq, Eq)]
pub struct SystemFillRelease {
    pub username: Option<Zeroizing<String>>,
    pub password: Option<Zeroizing<String>>,
    pub totp: Option<Zeroizing<String>>,
}

impl std::fmt::Debug for SystemFillRelease {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("SystemFillRelease")
            .field("has_username", &self.username.is_some())
            .field("has_password", &self.password.is_some())
            .field("has_totp", &self.totp.is_some())
            .finish()
    }
}

#[derive(Clone, PartialEq, Eq)]
pub enum SystemFillReleaseError {
    Locked,
    InvalidToken,
    Expired,
    NeedsConfirmation {
        target_label: String,
        entry_title: String,
    },
    Unavailable,
}

impl std::fmt::Debug for SystemFillReleaseError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Locked => f.write_str("Locked"),
            Self::InvalidToken => f.write_str("InvalidToken"),
            Self::Expired => f.write_str("Expired"),
            Self::NeedsConfirmation {
                target_label,
                entry_title,
            } => f
                .debug_struct("NeedsConfirmation")
                .field("has_target_label", &!target_label.is_empty())
                .field("has_entry_title", &!entry_title.is_empty())
                .finish_non_exhaustive(),
            Self::Unavailable => f.write_str("Unavailable"),
        }
    }
}

#[derive(Clone, PartialEq, Eq)]
pub enum SystemFillConfirmedRelease {
    Released(SystemFillRelease),
    NeedsConfirmation {
        target_label: String,
        entry_title: String,
    },
}

impl std::fmt::Debug for SystemFillConfirmedRelease {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Released(release) => f.debug_tuple("Released").field(release).finish(),
            Self::NeedsConfirmation {
                target_label,
                entry_title,
            } => f
                .debug_struct("NeedsConfirmation")
                .field("has_target_label", &!target_label.is_empty())
                .field("has_entry_title", &!entry_title.is_empty())
                .finish_non_exhaustive(),
        }
    }
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct SystemFieldHint {
    pub is_password: bool,
    pub is_email: bool,
    pub is_numeric: bool,
    pub is_multiline: bool,
    pub is_hidden: bool,
    pub focusable_input: bool,
    pub autofill_hints: Vec<String>,
    pub html_input_type: Option<String>,
    pub view_hint: Option<String>,
    pub view_id_entry: Option<String>,
    pub html_name: Option<String>,
    pub html_id: Option<String>,
    pub html_label: Option<String>,
    pub ua_autofill_hints: Option<String>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct SystemAssistNode {
    pub field_hint: SystemFieldHint,
    pub html_tag: Option<String>,
    pub html_autocomplete: Option<String>,
    pub web_domain: Option<String>,
    pub web_scheme: Option<String>,
    pub is_focused: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SystemParsedAssistForm {
    pub app_id: String,
    pub web_domain: Option<String>,
    pub web_scheme: Option<String>,
    pub username_node: Option<usize>,
    pub password_node: Option<usize>,
    pub otp_node: Option<usize>,
    pub field_set: SystemFillFieldSet,
}
