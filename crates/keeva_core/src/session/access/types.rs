use super::*;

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
    OpenOfflineCache(String),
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
            Self::OpenOfflineCache(id) => (A::OpenOfflineCache, Some(id)),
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
    pub source_kind: crate::remote::VaultSourceKind,
    pub source_label: Option<String>,
    pub connection_id: Option<String>,
    pub display_name: Option<String>,
    pub file_name: Option<String>,
    pub directory: String,
    pub kdbx_minor: Option<u16>,
    pub kdf: Option<crate::KdfKind>,
    pub last_opened_ms: Option<u64>,
    pub read_only: bool,
    pub unavailable_reason: Option<crate::UnavailableReason>,
    pub key_file_name: Option<String>,
    pub can_reveal_in_file_manager: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AccessActionKind {
    OpenOfflineCache,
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
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AccessIssue {
    pub serial: Token,
    pub id: Option<String>,
    pub kind: AccessIssueKind,
}
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum RecoveryActionKind {
    PickOriginalFile,
    ReauthorizeDropbox,
    ReauthorizeWebDav { connection_id: String },
    Retry,
    OpenOfflineCache,
    ChooseAnother,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RecoveryAction {
    pub kind: RecoveryActionKind,
    pub id: Option<String>,
    pub enabled: bool,
    pub is_primary: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AccessRecovery {
    pub reason: crate::UnavailableReason,
    pub actions: Vec<RecoveryAction>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AccessView {
    pub biometric: Option<BiometricMethod>,
    pub phase: AccessPhase,
    pub target: Option<VaultSummary>,
    pub recent: Vec<VaultSummary>,
    pub actions: Vec<AccessAction>,
    pub recovery: Option<AccessRecovery>,
    pub issue: Option<AccessIssue>,
    pub auto_quick_unlock_ready: bool,
}
