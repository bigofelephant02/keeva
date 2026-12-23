use serde::{Deserialize, Serialize};
use std::fmt;
use zeroize::Zeroizing;

/// Opaque correlation token, returned unchanged to the caller.
pub type Token = u64;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ClipboardClearResult {
    Cleared,
    OwnerChanged,
    Failed,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum WebAuthError {
    Cancelled,
    Unsupported,
    Failed,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ImageReadError {
    Empty,
    TooLarge,
    PermissionDenied,
    Cancelled,
    Unavailable,
    Unsupported,
    Failed,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct FileIdentity {
    pub scope: String,
    pub value: String,
}

#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct FileSelection {
    pub reference: String,
    #[serde(default)]
    pub display_name: Option<String>,
    pub directory: Option<String>,
    pub writable: Option<bool>,
}

#[derive(Clone, PartialEq, Eq)]
pub struct FileRead {
    pub bytes: Zeroizing<Vec<u8>>,
    pub identity: Option<FileIdentity>,
    pub writable: Option<bool>,
}

impl fmt::Debug for FileRead {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("FileRead")
            .field("len", &self.bytes.len())
            .finish_non_exhaustive()
    }
}

#[derive(Clone, PartialEq, Eq)]
pub struct SaveGrant {
    pub token: String,
    pub display_name: Option<String>,
    pub directory: Option<String>,
    /// Optional opaque OS target identity used to detect duplicate destinations.
    pub destination_identity: Option<FileIdentity>,
}

#[derive(Clone, PartialEq, Eq)]
pub struct CreatedFile {
    pub reference: String,
    pub display_name: Option<String>,
    pub directory: Option<String>,
    pub identity: Option<FileIdentity>,
}

impl fmt::Debug for FileSelection {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("FileSelection").finish_non_exhaustive()
    }
}

impl fmt::Debug for SaveGrant {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("SaveGrant").finish_non_exhaustive()
    }
}

impl fmt::Debug for CreatedFile {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("CreatedFile").finish_non_exhaustive()
    }
}

/// Whitelisted OS error domains permitted across the platform boundary.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SystemErrorDomain {
    Cocoa,
    Posix,
    LocalAuthentication,
    OsStatus,
    AndroidBiometric,
    AndroidKeystore,
    Http,
    Tls,
    Win32,
    HResult,
}

impl SystemErrorDomain {
    pub fn parse(domain: &str) -> Option<Self> {
        match domain {
            "cocoa" | "Cocoa" | "NSCocoaErrorDomain" => Some(Self::Cocoa),
            "posix" | "Posix" | "NSPOSIXErrorDomain" => Some(Self::Posix),
            "local_authentication"
            | "localAuthentication"
            | "LocalAuthentication"
            | "LAErrorDomain" => Some(Self::LocalAuthentication),
            "os_status" | "osStatus" | "OsStatus" | "NSOSStatusErrorDomain" => Some(Self::OsStatus),
            "android_biometric" | "androidBiometric" | "AndroidBiometric" => {
                Some(Self::AndroidBiometric)
            }
            "android_keystore" | "androidKeystore" | "AndroidKeystore" => {
                Some(Self::AndroidKeystore)
            }
            "http" | "Http" => Some(Self::Http),
            "tls" | "Tls" => Some(Self::Tls),
            "win32" | "Win32" => Some(Self::Win32),
            "hresult" | "HResult" | "h_result" => Some(Self::HResult),
            _ => None,
        }
    }

    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Cocoa => "cocoa",
            Self::Posix => "posix",
            Self::LocalAuthentication => "local_authentication",
            Self::OsStatus => "os_status",
            Self::AndroidBiometric => "android_biometric",
            Self::AndroidKeystore => "android_keystore",
            Self::Http => "http",
            Self::Tls => "tls",
            Self::Win32 => "win32",
            Self::HResult => "h_result",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct SystemErrorDetail {
    pub domain: SystemErrorDomain,
    pub code: i32,
}

impl SystemErrorDetail {
    pub const fn new(domain: SystemErrorDomain, code: i32) -> Self {
        Self { domain, code }
    }

    pub fn from_whitelisted(domain: &str, code: i32) -> Option<Self> {
        SystemErrorDomain::parse(domain).map(|domain| Self { domain, code })
    }
}

/// Structured file operation error reported across the platform boundary.
///
/// Classified non-commit errors (`NotFound`, `PermissionDenied`, `AlreadyExists`,
/// `TooLarge`, `InvalidReference`, `Unsupported`, and known `Io`) retain their
/// existing semantics. For writes, `OutcomeUncertain` and `Unexpected` carry
/// unknown write facts decided by Core and must not be assumed to leave the
/// destination unmodified.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FileError {
    NotFound,
    PermissionDenied,
    AlreadyExists,
    TooLarge,
    InvalidReference,
    Unsupported,
    Io,
    /// The write may have taken effect. Check the destination before retrying.
    OutcomeUncertain,
    /// Unclassified host failure without raw error text; write facts are unknown.
    Unexpected,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum KeychainPolicy {
    BiometryCurrentSet,
    WhenUnlockedThisDeviceOnly,
    WindowsHello,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum KeychainPromptKind {
    Access,
    Enroll,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PlatformFailure<E> {
    pub error: E,
    pub system_error: Option<SystemErrorDetail>,
}

impl<E> PlatformFailure<E> {
    pub const fn new(error: E) -> Self {
        Self {
            error,
            system_error: None,
        }
    }

    pub const fn with_system_error(error: E, system_error: Option<SystemErrorDetail>) -> Self {
        Self {
            error,
            system_error,
        }
    }
}

pub type PlatformResult<T, E> = Result<T, PlatformFailure<E>>;

impl KeychainPolicy {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::BiometryCurrentSet => "biometryCurrentSet",
            Self::WhenUnlockedThisDeviceOnly => "whenUnlockedThisDeviceOnly",
            Self::WindowsHello => "windowsHello",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum KeychainError {
    Cancelled,
    NotFound,
    Unavailable,
    Failed,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BiometricMethod {
    TouchId,
    FaceId,
    Fingerprint,
    Device,
    WindowsHello,
}

/// Facts received from a local transport. Byte payloads are opaque to the host.
#[derive(PartialEq, Eq)]
pub enum LocalIpcEvent {
    Connected {
        connection_id: String,
        peer: String,
    },
    Message {
        connection_id: String,
        bytes: Zeroizing<Vec<u8>>,
    },
    Disconnected {
        connection_id: String,
    },
}

impl LocalIpcEvent {
    pub fn channel_name(&self) -> &'static str {
        match self {
            Self::Connected { .. } => "localIpcConnected",
            Self::Message { .. } => "localIpcMessage",
            Self::Disconnected { .. } => "localIpcDisconnected",
        }
    }
}

impl fmt::Debug for LocalIpcEvent {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.channel_name())
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SystemEvent {
    ScreenLocked,
    WillSleep,
    DidWake,
    AppActivated,
    AppDeactivated,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CloseScope {
    Window,
    Process,
    SecondaryWindow,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct StatusItemAction {
    pub id: String,
    pub title: String,
    pub enabled: bool,
    pub reference: String,
    pub separator_before: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct StatusItem {
    pub header: String,
    /// Rust-issued reference returned unchanged for a primary icon activation.
    pub primary_reference: String,
    pub actions: Vec<StatusItemAction>,
}

#[cfg(test)]
mod tests {
    use super::{FileIdentity, SaveGrant};

    #[test]
    fn save_grant_destination_identity_is_preserved_and_debug_is_redacted() {
        let identity = FileIdentity {
            scope: "synthetic-scope-sentinel".to_owned(),
            value: "synthetic-value-sentinel".to_owned(),
        };
        let grant = SaveGrant {
            token: "synthetic-grant-token-sentinel".to_owned(),
            display_name: Some("synthetic-display-sentinel".to_owned()),
            directory: Some("/synthetic/dir/sentinel".to_owned()),
            destination_identity: Some(identity.clone()),
        };
        assert_eq!(grant.destination_identity.as_ref(), Some(&identity));

        for rendered in [format!("{grant:?}"), format!("{grant:#?}")] {
            assert_eq!(rendered, "SaveGrant { .. }");
            for secret in [
                "synthetic-grant-token-sentinel",
                "synthetic-display-sentinel",
                "synthetic/dir/sentinel",
                "synthetic-scope-sentinel",
                "synthetic-value-sentinel",
            ] {
                assert!(!rendered.contains(secret));
            }
        }
    }
}
