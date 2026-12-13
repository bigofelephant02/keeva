//! Shared session view and outcome input types exposed across the FRB bridge.
//! Core and KeePass types never appear in these definitions.

use super::{
    access::BiometricMethod,
    menu::{MenuItemActionView, StatusTitleKindView},
    remote::RemoteErrorView,
    workspace_draft::{DraftAttachmentStatusView, TotpSetupStatusView},
    workspace_save::SaveEventView,
    workspace_transfer::{ExportFormatView, TransferFailureView},
};

/// Atomic image receipt failures. No image contents cross in an error message.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ImageReadErrorView {
    Empty,
    TooLarge,
    PermissionDenied,
    Cancelled,
    Unavailable,
    Unsupported,
    Failed,
}

/// Failure of one system web authorization operation.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum WebAuthErrorView {
    Cancelled,
    Unsupported,
    Failed,
}

/// Keychain 操作的失败代码，与 platform_channel.dart 的 PlatformException.code 对应。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum KeychainErrorView {
    Cancelled,
    NotFound,
    Unavailable,
    Failed,
}

/// 快速解锁失败的分类，UI 按它选择文案（§2.5）。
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

/// 打开或解锁失败的分类。UI 按它选择文案。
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
    /// 新建时主密码为空。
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

/// 锁定原因。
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

pub struct FileIdentityView {
    pub scope: String,
    pub value: String,
}

pub struct FileSelectionView {
    pub reference: String,
    pub display_name: Option<String>,
    pub directory: Option<String>,
    pub writable: Option<bool>,
}

pub struct SaveGrantView {
    pub token: String,
    pub display_name: Option<String>,
    pub directory: Option<String>,
    pub destination_identity: Option<FileIdentityView>,
}

pub struct CreatedFileView {
    pub reference: String,
    pub display_name: Option<String>,
    pub directory: Option<String>,
    pub identity: Option<FileIdentityView>,
}

pub struct FileReadView {
    pub bytes: Vec<u8>,
    pub identity: Option<FileIdentityView>,
    pub writable: Option<bool>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct StatusItemActionView {
    pub id: String,
    pub action: Option<MenuItemActionView>,
    pub title: String,
    pub enabled: bool,
    pub reference: String,
    pub separator_before: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct StatusItemView {
    pub header: String,
    pub primary_reference: String,
    pub title_kind: Option<StatusTitleKindView>,
    pub vault_name: Option<String>,
    pub actions: Vec<StatusItemActionView>,
}

pub enum EffectView {
    PickOpenFile {
        token: u64,
        extensions: Vec<String>,
    },
    PickSaveFile {
        token: u64,
        suggested_name: String,
        extensions: Vec<String>,
    },
    LocalIpcListen {
        token: u64,
        endpoint: String,
    },
    LocalIpcStop {
        token: u64,
        endpoint: String,
    },
    LocalIpcSend {
        token: u64,
        connection_id: String,
        bytes: Vec<u8>,
    },
    LocalIpcClose {
        token: u64,
        connection_id: String,
    },
    CreateReference {
        token: u64,
        handle: String,
    },
    ReleaseReference {
        reference: String,
    },
    DiscardHandle {
        handle: String,
    },
    ReadFile {
        token: u64,
        reference: String,
        max_bytes: u64,
    },
    AtomicReplace {
        token: u64,
        reference: String,
        bytes: Vec<u8>,
    },
    WriteNewFile {
        token: u64,
        grant: String,
        bytes: Vec<u8>,
    },
    DiscardSaveGrant {
        grant: String,
    },
    KeychainPut {
        token: u64,
        account: String,
        policy: String,
        bytes: Vec<u8>,
    },
    KeychainGet {
        token: u64,
        account: String,
        interactive: bool,
    },
    KeychainDelete {
        token: u64,
        account: String,
    },
    KeychainList {
        token: u64,
    },
    BiometricCapability {
        token: u64,
    },
    ClipboardReadImage {
        token: u64,
        max_edge_px: u32,
        max_bytes: u64,
    },
    CaptureScreenImage {
        token: u64,
        display_id: Option<u32>,
        exclude_self: bool,
        max_edge_px: u32,
        max_bytes: u64,
    },
    PickPhotoImage {
        token: u64,
        max_edge_px: u32,
        max_bytes: u64,
    },
    CaptureCameraImage {
        token: u64,
        max_edge_px: u32,
        max_bytes: u64,
    },
    ClipboardWrite {
        token: u64,
        text: String,
        concealed: bool,
    },
    ClipboardClearIfToken {
        token: u64,
        clipboard_token: String,
    },
    OpenUrl {
        token: u64,
        url: String,
    },
    OpenWebAuth {
        token: u64,
        auth_url: String,
        callback_scheme: String,
    },
    RunHttpTask {
        token: u64,
        mutating: bool,
    },
    RevealInFileManager {
        reference: String,
    },
    SetStatusItem {
        item: Option<StatusItemView>,
    },
    ActivateWindow,
    HideWindow,
    RequestApplicationTermination,
    WakeAt {
        at_ms: u64,
    },
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SystemErrorDomainView {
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

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SystemErrorView {
    pub domain: SystemErrorDomainView,
    pub code: i32,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ClipboardClearResultView {
    Cleared,
    OwnerChanged,
    Failed,
}

pub enum OutcomeInput {
    OpenFilePicked {
        token: u64,
        file: Option<FileSelectionView>,
        error: Option<FileErrorView>,
        system_error: Option<SystemErrorView>,
    },
    SaveFilePicked {
        token: u64,
        grant: Option<SaveGrantView>,
        error: Option<FileErrorView>,
        system_error: Option<SystemErrorView>,
    },
    LocalIpcListening {
        token: u64,
        error: Option<FileErrorView>,
        system_error: Option<SystemErrorView>,
    },
    LocalIpcStopped {
        token: u64,
        error: Option<FileErrorView>,
        system_error: Option<SystemErrorView>,
    },
    LocalIpcSent {
        token: u64,
        error: Option<FileErrorView>,
        system_error: Option<SystemErrorView>,
    },
    LocalIpcClosed {
        token: u64,
        error: Option<FileErrorView>,
        system_error: Option<SystemErrorView>,
    },
    ReferenceCreated {
        token: u64,
        file: Option<FileSelectionView>,
        error: Option<FileErrorView>,
        system_error: Option<SystemErrorView>,
    },
    FileRead {
        token: u64,
        read: Option<FileReadView>,
        error: Option<FileErrorView>,
        system_error: Option<SystemErrorView>,
    },
    FileReplaced {
        token: u64,
        identity: Option<FileIdentityView>,
        error: Option<FileErrorView>,
        system_error: Option<SystemErrorView>,
    },
    NewFileWritten {
        token: u64,
        created: Option<CreatedFileView>,
        error: Option<FileErrorView>,
        system_error: Option<SystemErrorView>,
    },
    KeychainStored {
        token: u64,
        error: Option<KeychainErrorView>,
        system_error: Option<SystemErrorView>,
    },
    KeychainRead {
        token: u64,
        bytes: Option<Vec<u8>>,
        error: Option<KeychainErrorView>,
        system_error: Option<SystemErrorView>,
    },
    KeychainDeleted {
        token: u64,
        error: Option<KeychainErrorView>,
        system_error: Option<SystemErrorView>,
    },
    KeychainListed {
        token: u64,
        accounts: Option<Vec<String>>,
        error: Option<KeychainErrorView>,
        system_error: Option<SystemErrorView>,
    },
    BiometricCapability {
        token: u64,
        method: Option<BiometricMethod>,
    },
    ClipboardImageRead {
        token: u64,
        bytes: Option<Vec<u8>>,
        error: Option<ImageReadErrorView>,
        system_error: Option<SystemErrorView>,
    },
    ScreenImageCaptured {
        token: u64,
        bytes: Option<Vec<u8>>,
        error: Option<ImageReadErrorView>,
        system_error: Option<SystemErrorView>,
    },
    PhotoImagePicked {
        token: u64,
        bytes: Option<Vec<u8>>,
        error: Option<ImageReadErrorView>,
        system_error: Option<SystemErrorView>,
    },
    CameraImageCaptured {
        token: u64,
        bytes: Option<Vec<u8>>,
        error: Option<ImageReadErrorView>,
        system_error: Option<SystemErrorView>,
    },
    ClipboardWritten {
        token: u64,
        clipboard_token: Option<String>,
    },
    ClipboardCleared {
        token: u64,
        result: ClipboardClearResultView,
        system_error: Option<SystemErrorView>,
    },
    UrlOpened {
        token: u64,
        opened: bool,
    },
    WebAuthOpened {
        token: u64,
        callback_url: Option<String>,
        error: Option<WebAuthErrorView>,
        system_error: Option<SystemErrorView>,
    },
    Woke,
}

pub enum CreatedKeyFileStateView {
    Saved { display_name: Option<String> },
    Uncertain { display_name: Option<String> },
}

pub enum ClipboardSourceView {
    Entry,
    History,
    Generator,
}

pub enum ClipboardFieldView {
    Username,
    Password,
    Url,
    Notes,
    Totp,
    GeneratedPassword,
    Custom(String),
}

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

pub struct ReplyView {
    pub changed: bool,
    pub effects: Vec<EffectView>,
    pub events: Vec<EventView>,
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

/// 平台上报的系统事件，与 platform_channel.dart 的事件名对应。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SystemEventView {
    ScreenLocked,
    WillSleep,
    DidWake,
    AppActivated,
    AppDeactivated,
}
