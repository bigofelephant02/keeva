use super::*;
use serde::{Deserialize, Serialize};

pub enum AccessIntent {
    OpenFile,
    SelectRecent(String),
    Retry(String),
    Reauthorize(String),
    ChooseKeyFile(String),
    ClearKeyFile(String),
    UnlockWithPassword {
        id: String,
        secret: Zeroizing<String>,
    },
    QuickUnlock(String),
    ForgetRecent(String),
    RevealRecent(String),
}

impl AccessIntent {
    pub(super) fn action(&self) -> (AccessActionKind, Option<&str>) {
        use AccessActionKind as A;
        match self {
            Self::OpenFile => (A::OpenFile, None),
            Self::SelectRecent(id) => (A::SelectRecent, Some(id)),
            Self::ForgetRecent(id) => (A::ForgetRecent, Some(id)),
            Self::RevealRecent(id) => (A::RevealRecent, Some(id)),
            Self::Retry(id) => (A::Retry, Some(id)),
            Self::Reauthorize(id) => (A::Reauthorize, Some(id)),
            Self::ChooseKeyFile(id) => (A::ChooseKeyFile, Some(id)),
            Self::ClearKeyFile(id) => (A::ClearKeyFile, Some(id)),
            Self::UnlockWithPassword { id, .. } => (A::UnlockWithPassword, Some(id)),
            Self::QuickUnlock(id) => (A::QuickUnlock, Some(id)),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AccessPhase {
    Welcome,
    Restoring,
    Checking,
    Locked,
    Unlocking,
    Unlocked,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct VaultSummary {
    pub id: String,
    pub display_name: Option<String>,
    pub file_name: String,
    pub directory: String,
    pub kdbx_minor: Option<u16>,
    pub kdf: Option<crate::KdfKind>,
    pub last_opened_ms: Option<u64>,
    pub read_only: bool,
    pub unavailable_reason: Option<crate::UnavailableReason>,
    pub key_file_name: Option<String>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AccessActionKind {
    OpenFile,
    SelectRecent,
    Retry,
    Reauthorize,
    ChooseKeyFile,
    ClearKeyFile,
    UnlockWithPassword,
    QuickUnlock,
    ForgetRecent,
    RevealRecent,
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AccessAction {
    pub kind: AccessActionKind,
    pub id: Option<String>,
    pub enabled: bool,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AccessIssueKind {
    Open(OpenError),
    Password(OpenError),
    KeyFile,
    DifferentFile,
    Quick(QuickUnlockError),
    RequiresPassword,
    SaveFailed,
    Unavailable,
    Recovery(crate::session::save::RecoveryHold),
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AccessIssue {
    pub serial: Token,
    pub id: Option<String>,
    pub kind: AccessIssueKind,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BiometricMethod {
    TouchId,
    FaceId,
    Fingerprint,
    Device,
    WindowsHello,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AccessView {
    pub biometric: Option<BiometricMethod>,
    pub phase: AccessPhase,
    pub target: Option<VaultSummary>,
    pub recent: Vec<VaultSummary>,
    pub actions: Vec<AccessAction>,
    pub issue: Option<AccessIssue>,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct FileIdentity {
    pub scope: String,
    pub value: String,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct FileSelection {
    pub reference: String,
    pub file_name: String,
    pub directory: Option<String>,
    pub writable: Option<bool>,
}

#[derive(Debug, PartialEq, Eq)]
pub enum FileRequest {
    PickOpenFile {
        extensions: Vec<String>,
    },
    CreateReference {
        handle: String,
    },
    BeginAccess {
        reference: String,
    },
    /// The host calls openFd and fileIdentity on that same open file before transferring ownership.
    OpenFile {
        lease: String,
    },
}

#[derive(Debug)]
pub enum FileResult {
    Selected(Option<FileSelection>),
    Lease(String),
    Opened {
        file: std::fs::File,
        identity: Option<FileIdentity>,
    },
    Failed(FileError),
}
