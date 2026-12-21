//! Passkey domain types. Sensitive values use `Zeroizing` and redacted `Debug`.

use std::fmt;

use keepass::db::EntryId;
use serde::{Deserialize, Serialize};
use zeroize::{Zeroize, Zeroizing};

/// Non-secret summary projected to entry detail, draft editor, and pickers.
#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PasskeySummary {
    pub rp_id: String,
    pub username: String,
    pub user_display_name: Option<String>,
    pub credential_id: String,
}

impl fmt::Debug for PasskeySummary {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("PasskeySummary")
            .field("has_rp_id", &!self.rp_id.is_empty())
            .field("has_username", &!self.username.is_empty())
            .field("has_display_name", &self.user_display_name.is_some())
            .field("cred_id_len", &self.credential_id.len())
            .finish_non_exhaustive()
    }
}

/// Complete passkey record stored in a KDBX entry. Private key stays protected and zeroized.
#[derive(Clone, PartialEq, Eq)]
pub struct PasskeyRecord {
    pub credential_id: Vec<u8>,
    pub credential_id_b64: String,
    pub rp_id: String,
    pub user_handle: Vec<u8>,
    pub user_handle_b64: String,
    pub username: String,
    pub user_display_name: Option<String>,
    pub private_key_pem: Zeroizing<String>,
}

impl PasskeyRecord {
    pub fn summary(&self) -> PasskeySummary {
        PasskeySummary {
            rp_id: self.rp_id.clone(),
            username: self.username.clone(),
            user_display_name: self.user_display_name.clone(),
            credential_id: self.credential_id_b64.clone(),
        }
    }

    pub fn scrub(&mut self) {
        self.private_key_pem.zeroize();
        self.credential_id.zeroize();
        self.credential_id_b64.zeroize();
        self.user_handle.zeroize();
        self.user_handle_b64.zeroize();
    }
}

impl fmt::Debug for PasskeyRecord {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("PasskeyRecord")
            .field("cred_id_bytes", &self.credential_id.len())
            .field("has_rp_id", &!self.rp_id.is_empty())
            .field("has_private_key", &!self.private_key_pem.is_empty())
            .finish_non_exhaustive()
    }
}

/// Authenticated caller identity used to bind WebAuthn `origin` and `rpId`.
#[derive(Clone, PartialEq, Eq)]
pub enum PasskeyCallerOrigin {
    /// Privileged browser whose HTTPS origin was verified against `PRIVILEGED_ANDROID_BROWSERS_JSON`.
    BrowserHttps {
        package_name: Option<String>,
        origin: String,
        host: String,
    },
    /// Native Android application identified by package name and APK signing certificate SHA-256.
    AndroidApp {
        package_name: String,
        apk_cert_sha256: [u8; 32],
        origin: String,
    },
}

impl PasskeyCallerOrigin {
    pub fn origin_str(&self) -> &str {
        match self {
            Self::BrowserHttps { origin, .. } | Self::AndroidApp { origin, .. } => origin.as_str(),
        }
    }

    pub fn package_name(&self) -> Option<&str> {
        match self {
            Self::BrowserHttps { package_name, .. } => package_name.as_deref(),
            Self::AndroidApp { package_name, .. } => Some(package_name.as_str()),
        }
    }

    pub fn is_verified_browser(&self) -> bool {
        matches!(self, Self::BrowserHttps { .. })
    }

    pub fn android_package_for_client_data(&self) -> Option<&str> {
        match self {
            Self::BrowserHttps { .. } => None,
            Self::AndroidApp { package_name, .. } => Some(package_name.as_str()),
        }
    }
}

impl fmt::Debug for PasskeyCallerOrigin {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::BrowserHttps { .. } => f.write_str("PasskeyCallerOrigin::BrowserHttps(..)"),
            Self::AndroidApp { .. } => f.write_str("PasskeyCallerOrigin::AndroidApp(..)"),
        }
    }
}

#[derive(Clone, PartialEq, Eq)]
pub struct ParsedCreateOptions {
    pub rp_id: String,
    pub rp_name: String,
    pub user_id: Vec<u8>,
    pub user_id_b64: String,
    pub user_name: String,
    pub user_display_name: Option<String>,
    pub challenge_b64: String,
    pub exclude_credential_ids: Vec<Vec<u8>>,
    pub cred_props_requested: bool,
}

impl fmt::Debug for ParsedCreateOptions {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("ParsedCreateOptions")
            .field("exclude_count", &self.exclude_credential_ids.len())
            .field("cred_props_requested", &self.cred_props_requested)
            .finish_non_exhaustive()
    }
}

#[derive(Clone, PartialEq, Eq)]
pub struct ParsedAssertOptions {
    pub rp_id: String,
    pub challenge_b64: String,
    pub allow_credential_ids: Vec<Vec<u8>>,
}

impl fmt::Debug for ParsedAssertOptions {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("ParsedAssertOptions")
            .field("allow_count", &self.allow_credential_ids.len())
            .finish_non_exhaustive()
    }
}

#[derive(Clone, PartialEq, Eq)]
pub struct PasskeyMatch {
    pub entry_id: EntryId,
    pub entry_title: String,
    pub summary: PasskeySummary,
}

impl fmt::Debug for PasskeyMatch {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("PasskeyMatch")
            .field("has_title", &!self.entry_title.is_empty())
            .field("summary", &self.summary)
            .finish_non_exhaustive()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PasskeyError {
    InvalidRequest,
    UnsupportedAlgorithm,
    InvalidOrigin,
    RpIdMismatch,
    ExcludedCredential,
    NoMatchingCredential,
    InvalidKeyMaterial,
    CryptoError,
}
