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

/// Failure of one system web authorization operation.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum WebAuthError {
    Cancelled,
    Unsupported,
    Failed,
}

/// Methods accepted by the shared Rust HTTP transport.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum HttpMethod {
    Get,
    Post,
    Put,
    Propfind,
}

/// Header names and values remain opaque outside the HTTP transport.
#[derive(Clone, PartialEq, Eq)]
pub struct HttpHeader {
    pub name: String,
    pub value: Zeroizing<String>,
}

impl fmt::Debug for HttpHeader {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("HttpHeader").finish_non_exhaustive()
    }
}

/// One bounded request for the shared Rust HTTP transport, not an OS capability.
#[derive(Clone, PartialEq, Eq)]
pub struct HttpRequest {
    pub method: HttpMethod,
    pub url: Zeroizing<String>,
    pub headers: Vec<HttpHeader>,
    pub body: Zeroizing<Vec<u8>>,
    pub max_response_bytes: u64,
    pub connect_timeout_ms: u64,
    pub total_timeout_ms: u64,
    pub mutating: bool,
}

impl fmt::Debug for HttpRequest {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("HttpRequest")
            .field("method", &self.method)
            .field("mutating", &self.mutating)
            .field("max_response_bytes", &self.max_response_bytes)
            .field("connect_timeout_ms", &self.connect_timeout_ms)
            .field("total_timeout_ms", &self.total_timeout_ms)
            .finish()
    }
}

/// Response bytes and headers remain opaque outside the shared Rust transport.
#[derive(Clone, PartialEq, Eq)]
pub struct HttpResponse {
    pub status: u16,
    pub headers: Vec<HttpHeader>,
    pub body: Zeroizing<Vec<u8>>,
}

impl fmt::Debug for HttpResponse {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("HttpResponse")
            .field("status", &self.status)
            .field("body_len", &self.body.len())
            .finish()
    }
}

/// Failures reported by the shared Rust HTTP transport.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum HttpError {
    InvalidUrl,
    PlaintextDisallowed,
    Tls,
    Network,
    Timeout,
    TooManyRedirects,
    TooLarge,
    /// A mutating request may have taken effect. Inspect the remote state before retrying.
    OutcomeUncertain,
    Unsupported,
}

/// Failure of a bounded image read or single-frame screen capture.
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
    Http,
    Tls,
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
            "http" | "Http" => Some(Self::Http),
            "tls" | "Tls" => Some(Self::Tls),
            _ => None,
        }
    }

    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Cocoa => "cocoa",
            Self::Posix => "posix",
            Self::LocalAuthentication => "local_authentication",
            Self::OsStatus => "os_status",
            Self::Http => "http",
            Self::Tls => "tls",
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
