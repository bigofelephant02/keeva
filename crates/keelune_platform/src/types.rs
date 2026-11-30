use serde::{Deserialize, Serialize};
use std::fmt;
use zeroize::Zeroizing;

/// Opaque correlation token, returned unchanged to the caller.
pub type Token = u64;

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

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum KeychainPolicy {
    BiometryCurrentSet,
}

impl KeychainPolicy {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::BiometryCurrentSet => "biometryCurrentSet",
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
