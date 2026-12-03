use serde::{Deserialize, Serialize};
use std::fmt;
use zeroize::Zeroizing;

/// Opaque correlation token, returned unchanged to the caller.
pub type Token = u64;

/// Result of clearing the clipboard under its ownership token.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ClipboardClearResult {
    Cleared,
    OwnerChanged,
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
    pub display_name: String,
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
    pub display_name: String,
    pub directory: Option<String>,
}

#[derive(Clone, PartialEq, Eq)]
pub struct CreatedFile {
    pub reference: String,
    pub display_name: String,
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
}

impl SystemErrorDomain {
    /// Parses a raw platform error domain string against the strict whitelist.
    /// Unknown domains return `None`.
    pub fn parse(domain: &str) -> Option<Self> {
        match domain {
            "cocoa" | "Cocoa" | "NSCocoaErrorDomain" => Some(Self::Cocoa),
            "posix" | "Posix" | "NSPOSIXErrorDomain" => Some(Self::Posix),
            "local_authentication"
            | "localAuthentication"
            | "LocalAuthentication"
            | "LAErrorDomain" => Some(Self::LocalAuthentication),
            "os_status" | "osStatus" | "OsStatus" | "NSOSStatusErrorDomain" => Some(Self::OsStatus),
            _ => None,
        }
    }

    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Cocoa => "cocoa",
            Self::Posix => "posix",
            Self::LocalAuthentication => "local_authentication",
            Self::OsStatus => "os_status",
        }
    }
}

/// Validated OS error domain and numeric code.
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

    /// Constructs a `SystemErrorDetail` only when `domain` matches the whitelist.
    /// Unknown domains return `None`, discarding both the raw domain and code.
    pub fn from_whitelisted(domain: &str, code: i32) -> Option<Self> {
        SystemErrorDomain::parse(domain).map(|domain| Self { domain, code })
    }
}

/// For writes, errors other than `OutcomeUncertain` mean the operation did not
/// modify the destination.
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
}

/// File operation failure paired with an optional whitelisted OS error detail.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct FileFailure {
    pub kind: FileError,
    pub system: Option<SystemErrorDetail>,
}

impl FileFailure {
    pub const fn new(kind: FileError) -> Self {
        Self { kind, system: None }
    }

    pub const fn with_system(kind: FileError, system: Option<SystemErrorDetail>) -> Self {
        Self { kind, system }
    }

    pub fn with_whitelisted(kind: FileError, domain: &str, code: i32) -> Self {
        Self {
            kind,
            system: SystemErrorDetail::from_whitelisted(domain, code),
        }
    }
}

impl From<FileError> for FileFailure {
    fn from(kind: FileError) -> Self {
        Self::new(kind)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum KeychainPolicy {
    BiometryCurrentSet,
    WhenUnlockedThisDeviceOnly,
}

impl KeychainPolicy {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::BiometryCurrentSet => "biometryCurrentSet",
            Self::WhenUnlockedThisDeviceOnly => "whenUnlockedThisDeviceOnly",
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

/// Keychain operation failure paired with an optional whitelisted OS error detail.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct KeychainFailure {
    pub kind: KeychainError,
    pub system: Option<SystemErrorDetail>,
}

impl KeychainFailure {
    pub const fn new(kind: KeychainError) -> Self {
        Self { kind, system: None }
    }

    pub const fn with_system(kind: KeychainError, system: Option<SystemErrorDetail>) -> Self {
        Self { kind, system }
    }

    pub fn with_whitelisted(kind: KeychainError, domain: &str, code: i32) -> Self {
        Self {
            kind,
            system: SystemErrorDetail::from_whitelisted(domain, code),
        }
    }
}

impl From<KeychainError> for KeychainFailure {
    fn from(kind: KeychainError) -> Self {
        Self::new(kind)
    }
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
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MenuItemState {
    pub id: String,
    pub enabled: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct StatusItemAction {
    pub id: String,
    pub title: String,
    pub enabled: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct StatusItem {
    pub header: String,
    pub actions: Vec<StatusItemAction>,
}
