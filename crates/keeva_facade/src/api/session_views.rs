//! Shared session view types exposed across the FRB bridge.
//! Core and KeePass types never appear in these definitions.

use super::{
    remote::RemoteErrorView,
    workspace_draft::{DraftAttachmentStatusView, TotpSetupStatusView},
    workspace_save::SaveEventView,
    workspace_transfer::{ExportFormatView, TransferFailureView},
};

/// Keychain 操作的失败代码。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum KeychainErrorView {
    Cancelled,
    NotFound,
    Unavailable,
    Failed,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum QuickUnlockErrorView {
    Cancelled,
    /// 设备不具备能力，或 Keychain 条目不存在。
    Unavailable,
    Failed,
    /// 未解锁或库不在最近列表。
    NotAvailable,
    /// 登记已失效并清除，需用主密码重新开启。
    Invalidated,
    Busy,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OpenErrorView {
    TooLarge,
    PasswordTooLong,
    NotKdbx,
    UnsupportedVersion,
    ResourceLimit,
    /// KDBX 认证失败。原因可能是主密码、密钥文件或文件内容变化。
    WrongPassword,
    Corrupted,
    InvalidKeyFile,
    NotFound,
    PermissionDenied,
    Io,
    StaleSession,
    Busy,
    /// id 不存在或在回收站中。
    NoSuchItem,
    EmptyPassword,
    InvalidWebsite,
    AlreadyExists,
    Unsupported,
    OutcomeUncertain,
}

/// Vault creation input validation errors returned before encoding or pickers run.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CreateValidationErrorView {
    EmptyName,
    EmptyPassword,
    PasswordTooLong,
    PasswordConfirmationMismatch,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LockReasonView {
    Manual,
    Idle,
    ScreenLocked,
    Sleep,
    Switched,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FileErrorView {
    InvalidReference,
    NotFound,
    PermissionDenied,
    TooLarge,
    AlreadyExists,
    OutcomeUncertain,
    Unsupported,
    Io,
    Unexpected,
}

#[derive(Clone)]
pub enum CreatedKeyFileStateView {
    Saved { display_name: Option<String> },
    Uncertain { display_name: Option<String> },
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ClipboardSourceView {
    Entry,
    History,
    Generator,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ClipboardFieldView {
    Username,
    Password,
    Url,
    Notes,
    Totp,
    GeneratedPassword,
    Custom(String),
}

#[derive(Clone)]
pub enum EventView {
    ConnectionsChanged,
    ConnectionAdded {
        id: String,
    },
    ConnectionUpdated {
        id: String,
    },
    ConnectionFailed {
        error: RemoteErrorView,
    },
    RemoteBrowseChanged,
    RemoteBrowseFailed {
        error: RemoteErrorView,
    },
    RemoteReauthorized {
        id: String,
    },
    RemoteVaultOpened {
        id: String,
    },
    DropboxAuthCancelled,
    Unlocked,
    Locked {
        reason: LockReasonView,
    },
    ClipboardCleared,
    ClipboardCopied {
        source: ClipboardSourceView,
        field: ClipboardFieldView,
        clear_after_ms: u64,
    },
    ClipboardCopyFailed,
    WebsiteOpenFailed,
    AttachmentExported,
    AttachmentExportFailed {
        error: FileErrorView,
    },
    ImportChanged,
    ImportFailed {
        error: TransferFailureView,
    },
    VaultExported {
        format: ExportFormatView,
    },
    VaultExportFailed {
        error: TransferFailureView,
    },
    AttachmentPicker {
        status: DraftAttachmentStatusView,
    },
    TotpSetup {
        status: TotpSetupStatusView,
    },
    Save {
        event: SaveEventView,
    },
    CloseSaveSettled {
        request_id: String,
    },
    RecentSaveFailed,
    Created,
    CreateFailed {
        error: OpenErrorView,
        key_file: Option<CreatedKeyFileStateView>,
    },
    QuickUnlockEnabled,
    QuickUnlockEnableFailed {
        error: QuickUnlockErrorView,
    },
    QuickUnlockDisabled,
    QuickUnlockFailed {
        error: QuickUnlockErrorView,
    },
}

/// Destination input. Core owns path validation and exclusive creation.
#[derive(Clone, PartialEq, Eq)]
pub enum CreateDestinationView {
    Local,
    Remote {
        connection_id: String,
        folder_path: String,
    },
}
