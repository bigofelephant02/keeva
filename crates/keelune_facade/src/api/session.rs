//! 会话接口：解锁、锁定、平台结果回传、用户活动、状态。
//! 只暴露 facade 自有的视图类型；core 与 keepass 类型不出现在签名中。

use std::{
    collections::HashMap,
    sync::{Mutex, OnceLock},
    time::{SystemTime, UNIX_EPOCH},
};

use keelune_core::{
    ClipboardClearResult, ClipboardField, ClipboardSource, Core, CreatedFile, CreatedKeyFileState,
    Effect, Event, FileError, FileIdentity, FileRead, FileSelection, ImageReadError, KeychainError,
    LockReason, OpenError, Outcome, QuickUnlockError, ReadError, Reply, SaveGrant,
    SystemErrorDetail, SystemErrorDomain, SystemEvent, WebAuthError, Zeroizing, close,
};

use super::{
    access::BiometricMethod,
    remote::RemoteErrorView,
    workspace_draft::{DraftAttachmentStatusView, TotpSetupStatusView},
    workspace_save::SaveEventView,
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

impl From<ImageReadErrorView> for ImageReadError {
    fn from(value: ImageReadErrorView) -> Self {
        match value {
            ImageReadErrorView::Empty => Self::Empty,
            ImageReadErrorView::TooLarge => Self::TooLarge,
            ImageReadErrorView::PermissionDenied => Self::PermissionDenied,
            ImageReadErrorView::Cancelled => Self::Cancelled,
            ImageReadErrorView::Unavailable => Self::Unavailable,
            ImageReadErrorView::Unsupported => Self::Unsupported,
            ImageReadErrorView::Failed => Self::Failed,
        }
    }
}

/// Failure of one system web authorization operation.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum WebAuthErrorView {
    Cancelled,
    Unsupported,
    Failed,
}

impl From<WebAuthErrorView> for WebAuthError {
    fn from(value: WebAuthErrorView) -> Self {
        match value {
            WebAuthErrorView::Cancelled => Self::Cancelled,
            WebAuthErrorView::Unsupported => Self::Unsupported,
            WebAuthErrorView::Failed => Self::Failed,
        }
    }
}

/// Keychain 操作的失败代码，与 platform_channel.dart 的 PlatformException.code 对应。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum KeychainErrorView {
    Cancelled,
    NotFound,
    Unavailable,
    Failed,
}

impl From<KeychainErrorView> for KeychainError {
    fn from(e: KeychainErrorView) -> Self {
        match e {
            KeychainErrorView::Cancelled => Self::Cancelled,
            KeychainErrorView::NotFound => Self::NotFound,
            KeychainErrorView::Unavailable => Self::Unavailable,
            KeychainErrorView::Failed => Self::Failed,
        }
    }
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

impl From<QuickUnlockError> for QuickUnlockErrorView {
    fn from(e: QuickUnlockError) -> Self {
        match e {
            QuickUnlockError::Keychain(KeychainError::Cancelled) => Self::Cancelled,
            QuickUnlockError::Keychain(KeychainError::NotFound | KeychainError::Unavailable) => {
                Self::Unavailable
            }
            QuickUnlockError::Keychain(KeychainError::Failed) => Self::Failed,
            QuickUnlockError::NotAvailable => Self::NotAvailable,
            QuickUnlockError::Invalidated => Self::Invalidated,
            QuickUnlockError::Busy => Self::Busy,
        }
    }
}

pub(crate) fn core() -> &'static Core {
    static CORE: OnceLock<Core> = OnceLock::new();
    CORE.get_or_init(Core::new)
}

#[derive(Clone, Copy)]
pub enum CloseScopeView {
    Window,
    Process,
}

pub enum CloseDecisionView {
    ContinueEditing,
    Discard,
    Save,
}

pub enum CloseReplyView {
    Allow { reply: ReplyView },
    Cancel,
    Confirm { can_save: bool },
    StartSave { reply: ReplyView },
    WaitForSave,
}

impl From<close::CloseReply> for CloseReplyView {
    fn from(value: close::CloseReply) -> Self {
        match value {
            close::CloseReply::Allow(reply) => Self::Allow {
                reply: reply.into(),
            },
            close::CloseReply::Cancel => Self::Cancel,
            close::CloseReply::Confirm { can_save } => Self::Confirm { can_save },
            close::CloseReply::StartSave(reply) => Self::StartSave {
                reply: reply.into(),
            },
            close::CloseReply::WaitForSave => Self::WaitForSave,
        }
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn request_close(
    request_id: String,
    scope: CloseScopeView,
    unsubmitted: Option<bool>,
) -> CloseReplyView {
    let scope = match scope {
        CloseScopeView::Window => keelune_core::CloseScope::Window,
        CloseScopeView::Process => keelune_core::CloseScope::Process,
    };
    core()
        .request_close_with_input(request_id, scope, unsubmitted.unwrap_or(false))
        .into()
}

#[flutter_rust_bridge::frb(sync)]
pub fn decide_close(request_id: String, decision: CloseDecisionView) -> CloseReplyView {
    use keelune_core::close::Decision;
    let decision = match decision {
        CloseDecisionView::ContinueEditing => Decision::Continue,
        CloseDecisionView::Discard => Decision::Discard,
        CloseDecisionView::Save => Decision::Save,
    };
    core().choose_close(&request_id, decision).into()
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

impl From<OpenError> for OpenErrorView {
    fn from(e: OpenError) -> Self {
        match e {
            OpenError::Read(r) => match r {
                ReadError::TooLarge => Self::TooLarge,
                ReadError::PasswordTooLong => Self::PasswordTooLong,
                ReadError::NotKdbx => Self::NotKdbx,
                ReadError::UnsupportedVersion => Self::UnsupportedVersion,
                ReadError::ResourceLimit => Self::ResourceLimit,
                ReadError::WrongPassword => Self::WrongPassword,
                ReadError::Corrupted => Self::Corrupted,
                ReadError::InvalidKeyFile => Self::InvalidKeyFile,
            },
            OpenError::NotFound => Self::NotFound,
            OpenError::PermissionDenied => Self::PermissionDenied,
            OpenError::Io => Self::Io,
            OpenError::StaleSession => Self::StaleSession,
            OpenError::Busy => Self::Busy,
            OpenError::NoSuchItem => Self::NoSuchItem,
            OpenError::EmptyPassword => Self::EmptyPassword,
            OpenError::InvalidWebsite => Self::InvalidWebsite,
            OpenError::AlreadyExists => Self::AlreadyExists,
            OpenError::Unsupported => Self::Unsupported,
            OpenError::OutcomeUncertain => Self::OutcomeUncertain,
        }
    }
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

impl From<LockReason> for LockReasonView {
    fn from(r: LockReason) -> Self {
        use LockReason as R;
        match r {
            R::Manual => Self::Manual,
            R::Idle => Self::Idle,
            R::ScreenLocked => Self::ScreenLocked,
            R::Sleep => Self::Sleep,
            R::Switched => Self::Switched,
        }
    }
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
}

impl From<FileErrorView> for FileError {
    fn from(value: FileErrorView) -> Self {
        match value {
            FileErrorView::InvalidReference => Self::InvalidReference,
            FileErrorView::NotFound => Self::NotFound,
            FileErrorView::PermissionDenied => Self::PermissionDenied,
            FileErrorView::TooLarge => Self::TooLarge,
            FileErrorView::AlreadyExists => Self::AlreadyExists,
            FileErrorView::OutcomeUncertain => Self::OutcomeUncertain,
            FileErrorView::Unsupported => Self::Unsupported,
            FileErrorView::Io => Self::Io,
        }
    }
}

impl From<FileError> for FileErrorView {
    fn from(value: FileError) -> Self {
        match value {
            FileError::InvalidReference => Self::InvalidReference,
            FileError::NotFound => Self::NotFound,
            FileError::PermissionDenied => Self::PermissionDenied,
            FileError::TooLarge => Self::TooLarge,
            FileError::AlreadyExists => Self::AlreadyExists,
            FileError::OutcomeUncertain => Self::OutcomeUncertain,
            FileError::Unsupported => Self::Unsupported,
            FileError::Io => Self::Io,
        }
    }
}

pub struct FileIdentityView {
    pub scope: String,
    pub value: String,
}

impl From<FileIdentityView> for FileIdentity {
    fn from(value: FileIdentityView) -> Self {
        let FileIdentityView { scope, value } = value;
        Self { scope, value }
    }
}

pub struct FileSelectionView {
    pub reference: String,
    pub display_name: String,
    pub directory: Option<String>,
    pub writable: Option<bool>,
}

impl From<FileSelectionView> for FileSelection {
    fn from(value: FileSelectionView) -> Self {
        let FileSelectionView {
            reference,
            display_name,
            directory,
            writable,
        } = value;
        Self {
            reference,
            display_name,
            directory,
            writable,
        }
    }
}

pub struct SaveGrantView {
    pub token: String,
    pub display_name: String,
    pub directory: Option<String>,
}

impl From<SaveGrantView> for SaveGrant {
    fn from(value: SaveGrantView) -> Self {
        let SaveGrantView {
            token,
            display_name,
            directory,
        } = value;
        Self {
            token,
            display_name,
            directory,
        }
    }
}

pub struct CreatedFileView {
    pub reference: String,
    pub display_name: String,
    pub directory: Option<String>,
    pub identity: Option<FileIdentityView>,
}

impl From<CreatedFileView> for CreatedFile {
    fn from(value: CreatedFileView) -> Self {
        let CreatedFileView {
            reference,
            display_name,
            directory,
            identity,
        } = value;
        Self {
            reference,
            display_name,
            directory,
            identity: identity.map(Into::into),
        }
    }
}

pub struct FileReadView {
    pub bytes: Vec<u8>,
    pub identity: Option<FileIdentityView>,
    pub writable: Option<bool>,
}

impl From<FileReadView> for FileRead {
    fn from(value: FileReadView) -> Self {
        let FileReadView {
            bytes,
            identity,
            writable,
        } = value;
        Self {
            bytes: Zeroizing::new(bytes),
            identity: identity.map(Into::into),
            writable,
        }
    }
}

pub struct MenuItemView {
    pub id: String,
    pub enabled: bool,
}

pub struct StatusItemActionView {
    pub id: String,
    pub title: String,
    pub enabled: bool,
}

pub struct StatusItemView {
    pub header: String,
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
        prompt: String,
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
    SetMenuItems {
        items: Vec<MenuItemView>,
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

impl From<Effect> for EffectView {
    fn from(value: Effect) -> Self {
        match value {
            Effect::PickOpenFile { token, extensions } => Self::PickOpenFile { token, extensions },
            Effect::PickSaveFile {
                token,
                suggested_name,
                extensions,
            } => Self::PickSaveFile {
                token,
                suggested_name,
                extensions,
            },
            Effect::LocalIpcListen { token, endpoint } => Self::LocalIpcListen { token, endpoint },
            Effect::LocalIpcStop { token, endpoint } => Self::LocalIpcStop { token, endpoint },
            Effect::LocalIpcSend {
                token,
                connection_id,
                mut bytes,
            } => Self::LocalIpcSend {
                token,
                connection_id,
                bytes: std::mem::take(&mut *bytes),
            },
            Effect::LocalIpcClose {
                token,
                connection_id,
            } => Self::LocalIpcClose {
                token,
                connection_id,
            },
            Effect::CreateReference { token, handle } => Self::CreateReference { token, handle },
            Effect::ReleaseReference { reference } => Self::ReleaseReference { reference },
            Effect::DiscardHandle { handle } => Self::DiscardHandle { handle },
            Effect::ReadFile {
                token,
                reference,
                max_bytes,
            } => Self::ReadFile {
                token,
                reference,
                max_bytes,
            },
            Effect::AtomicReplace {
                token,
                reference,
                bytes,
            } => Self::AtomicReplace {
                token,
                reference,
                bytes: bytes.to_vec(),
            },
            Effect::WriteNewFile {
                token,
                grant,
                bytes,
            } => Self::WriteNewFile {
                token,
                grant,
                bytes: bytes.to_vec(),
            },
            Effect::DiscardSaveGrant { grant } => Self::DiscardSaveGrant { grant },
            Effect::KeychainPut {
                token,
                account,
                policy,
                bytes,
            } => Self::KeychainPut {
                token,
                account,
                policy: policy.as_str().to_owned(),
                bytes: bytes.to_vec(),
            },
            Effect::KeychainGet {
                token,
                account,
                prompt,
            } => Self::KeychainGet {
                token,
                account,
                prompt,
            },
            Effect::KeychainDelete { token, account } => Self::KeychainDelete { token, account },
            Effect::KeychainList { token } => Self::KeychainList { token },
            Effect::BiometricCapability { token } => Self::BiometricCapability { token },
            Effect::ClipboardReadImage {
                token,
                max_edge_px,
                max_bytes,
            } => Self::ClipboardReadImage {
                token,
                max_edge_px,
                max_bytes,
            },
            Effect::CaptureScreenImage {
                token,
                display_id,
                exclude_self,
                max_edge_px,
                max_bytes,
            } => Self::CaptureScreenImage {
                token,
                display_id,
                exclude_self,
                max_edge_px,
                max_bytes,
            },
            Effect::PickPhotoImage {
                token,
                max_edge_px,
                max_bytes,
            } => Self::PickPhotoImage {
                token,
                max_edge_px,
                max_bytes,
            },
            Effect::CaptureCameraImage {
                token,
                max_edge_px,
                max_bytes,
            } => Self::CaptureCameraImage {
                token,
                max_edge_px,
                max_bytes,
            },
            Effect::ClipboardWrite {
                token,
                text,
                concealed,
            } => Self::ClipboardWrite {
                token,
                text: text.to_string(),
                concealed,
            },
            Effect::ClipboardClearIfToken {
                token,
                clipboard_token,
            } => Self::ClipboardClearIfToken {
                token,
                clipboard_token,
            },
            Effect::OpenUrl { token, url } => Self::OpenUrl { token, url },
            Effect::OpenWebAuth {
                token,
                auth_url,
                callback_scheme,
            } => Self::OpenWebAuth {
                token,
                auth_url: auth_url.to_string(),
                callback_scheme,
            },
            Effect::HttpRequest { token, request } => Self::RunHttpTask {
                token,
                mutating: request.mutating,
            },
            Effect::RevealInFileManager { reference } => Self::RevealInFileManager { reference },
            Effect::SetMenuItems { items } => Self::SetMenuItems {
                items: items
                    .into_iter()
                    .map(|item| MenuItemView {
                        id: item.id,
                        enabled: item.enabled,
                    })
                    .collect(),
            },
            Effect::SetStatusItem { item } => Self::SetStatusItem {
                item: item.map(|item| StatusItemView {
                    header: item.header,
                    actions: item
                        .actions
                        .into_iter()
                        .map(|action| StatusItemActionView {
                            id: action.id,
                            title: action.title,
                            enabled: action.enabled,
                        })
                        .collect(),
                }),
            },
            Effect::ActivateWindow => Self::ActivateWindow,
            Effect::HideWindow => Self::HideWindow,
            Effect::RequestApplicationTermination => Self::RequestApplicationTermination,
            Effect::WakeAt { at_ms } => Self::WakeAt { at_ms },
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SystemErrorDomainView {
    Cocoa,
    Posix,
    LocalAuthentication,
    OsStatus,
    Http,
    Tls,
}

impl From<SystemErrorDomainView> for SystemErrorDomain {
    fn from(value: SystemErrorDomainView) -> Self {
        match value {
            SystemErrorDomainView::Cocoa => Self::Cocoa,
            SystemErrorDomainView::Posix => Self::Posix,
            SystemErrorDomainView::LocalAuthentication => Self::LocalAuthentication,
            SystemErrorDomainView::OsStatus => Self::OsStatus,
            SystemErrorDomainView::Http => Self::Http,
            SystemErrorDomainView::Tls => Self::Tls,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SystemErrorView {
    pub domain: SystemErrorDomainView,
    pub code: i32,
}

impl From<SystemErrorView> for SystemErrorDetail {
    fn from(value: SystemErrorView) -> Self {
        Self::new(value.domain.into(), value.code)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ClipboardClearResultView {
    Cleared,
    OwnerChanged,
    Failed,
}

impl From<ClipboardClearResultView> for ClipboardClearResult {
    fn from(result: ClipboardClearResultView) -> Self {
        match result {
            ClipboardClearResultView::Cleared => Self::Cleared,
            ClipboardClearResultView::OwnerChanged => Self::OwnerChanged,
            ClipboardClearResultView::Failed => Self::Failed,
        }
    }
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

fn image_receipt(
    bytes: Option<Vec<u8>>,
    error: Option<ImageReadErrorView>,
    system_error: Option<SystemErrorView>,
    outcome: impl FnOnce(Result<Zeroizing<Vec<u8>>, ImageReadError>) -> Outcome,
) -> Outcome {
    let bytes = bytes.map(Zeroizing::new);
    let result = error.map_or_else(
        || bytes.ok_or(ImageReadError::Failed),
        |error| Err(error.into()),
    );
    let detail = result.as_ref().err().and(system_error).map(Into::into);
    outcome(result).with_system_error(detail)
}

fn file_receipt<T>(
    value: Result<T, FileError>,
    error: Option<FileErrorView>,
    system_error: Option<SystemErrorView>,
    outcome: impl FnOnce(Result<T, FileError>) -> Outcome,
) -> Outcome {
    let result = error.map_or(value, |error| Err(error.into()));
    let detail = result.as_ref().err().and(system_error).map(Into::into);
    outcome(result).with_system_error(detail)
}

impl From<OutcomeInput> for Outcome {
    fn from(value: OutcomeInput) -> Self {
        match value {
            OutcomeInput::OpenFilePicked {
                token,
                file,
                error,
                system_error,
            } => Self::OpenFilePicked {
                token,
                result: error.map_or_else(|| Ok(file.map(Into::into)), |error| Err(error.into())),
            }
            .with_system_error(error.and(system_error).map(Into::into)),
            OutcomeInput::SaveFilePicked {
                token,
                grant,
                error,
                system_error,
            } => Self::SaveFilePicked {
                token,
                result: error.map_or_else(|| Ok(grant.map(Into::into)), |error| Err(error.into())),
            }
            .with_system_error(error.and(system_error).map(Into::into)),
            OutcomeInput::LocalIpcListening {
                token,
                error,
                system_error,
            } => file_receipt(Ok(()), error, system_error, |result| {
                Self::LocalIpcListening { token, result }
            }),
            OutcomeInput::LocalIpcStopped {
                token,
                error,
                system_error,
            } => file_receipt(Ok(()), error, system_error, |result| {
                Self::LocalIpcStopped { token, result }
            }),
            OutcomeInput::LocalIpcSent {
                token,
                error,
                system_error,
            } => file_receipt(Ok(()), error, system_error, |result| Self::LocalIpcSent {
                token,
                result,
            }),
            OutcomeInput::LocalIpcClosed {
                token,
                error,
                system_error,
            } => file_receipt(Ok(()), error, system_error, |result| Self::LocalIpcClosed {
                token,
                result,
            }),
            OutcomeInput::ReferenceCreated {
                token,
                file,
                error,
                system_error,
            } => {
                let failed = error.is_some() || file.is_none();
                Self::ReferenceCreated {
                    token,
                    result: error.map_or_else(
                        || file.map(Into::into).ok_or(FileError::Io),
                        |error| Err(error.into()),
                    ),
                }
                .with_system_error(failed.then_some(system_error).flatten().map(Into::into))
            }
            OutcomeInput::FileRead {
                token,
                read,
                error,
                system_error,
            } => {
                let read = read.map(FileRead::from);
                let failed = error.is_some() || read.is_none();
                Self::FileRead {
                    token,
                    result: error
                        .map_or_else(|| read.ok_or(FileError::Io), |error| Err(error.into())),
                }
                .with_system_error(failed.then_some(system_error).flatten().map(Into::into))
            }
            OutcomeInput::FileReplaced {
                token,
                identity,
                error,
                system_error,
            } => Self::FileReplaced {
                token,
                result: error
                    .map_or_else(|| Ok(identity.map(Into::into)), |error| Err(error.into())),
            }
            .with_system_error(error.and(system_error).map(Into::into)),
            OutcomeInput::NewFileWritten {
                token,
                created,
                error,
                system_error,
            } => {
                let failed = error.is_some() || created.is_none();
                Self::NewFileWritten {
                    token,
                    result: error.map_or_else(
                        || created.map(Into::into).ok_or(FileError::OutcomeUncertain),
                        |error| Err(error.into()),
                    ),
                }
                .with_system_error(failed.then_some(system_error).flatten().map(Into::into))
            }
            OutcomeInput::KeychainStored {
                token,
                error,
                system_error,
            } => Self::KeychainStored {
                token,
                result: error.map_or_else(|| Ok(()), |error| Err(error.into())),
            }
            .with_system_error(error.and(system_error).map(Into::into)),
            OutcomeInput::KeychainRead {
                token,
                bytes,
                error,
                system_error,
            } => {
                let bytes = bytes.map(Zeroizing::new);
                let failed = error.is_some() || bytes.is_none();
                Self::KeychainRead {
                    token,
                    result: error.map_or_else(
                        || bytes.ok_or(KeychainError::Failed),
                        |error| Err(error.into()),
                    ),
                }
                .with_system_error(failed.then_some(system_error).flatten().map(Into::into))
            }
            OutcomeInput::KeychainDeleted {
                token,
                error,
                system_error,
            } => Self::KeychainDeleted {
                token,
                result: error.map_or_else(|| Ok(()), |error| Err(error.into())),
            }
            .with_system_error(error.and(system_error).map(Into::into)),
            OutcomeInput::KeychainListed {
                token,
                accounts,
                error,
                system_error,
            } => {
                let failed = error.is_some() || accounts.is_none();
                Self::KeychainListed {
                    token,
                    result: error.map_or_else(
                        || accounts.ok_or(KeychainError::Failed),
                        |error| Err(error.into()),
                    ),
                }
                .with_system_error(failed.then_some(system_error).flatten().map(Into::into))
            }
            OutcomeInput::BiometricCapability { token, method } => Self::BiometricCapability {
                token,
                method: method.map(Into::into),
            },
            OutcomeInput::ClipboardImageRead {
                token,
                bytes,
                error,
                system_error,
            } => image_receipt(bytes, error, system_error, |result| {
                Self::ClipboardImageRead { token, result }
            }),
            OutcomeInput::ScreenImageCaptured {
                token,
                bytes,
                error,
                system_error,
            } => image_receipt(bytes, error, system_error, |result| {
                Self::ScreenImageCaptured { token, result }
            }),
            OutcomeInput::PhotoImagePicked {
                token,
                bytes,
                error,
                system_error,
            } => image_receipt(bytes, error, system_error, |result| {
                Self::PhotoImagePicked { token, result }
            }),
            OutcomeInput::CameraImageCaptured {
                token,
                bytes,
                error,
                system_error,
            } => image_receipt(bytes, error, system_error, |result| {
                Self::CameraImageCaptured { token, result }
            }),
            OutcomeInput::ClipboardWritten {
                token,
                clipboard_token,
            } => Self::ClipboardWritten {
                token,
                clipboard_token,
            },
            OutcomeInput::ClipboardCleared {
                token,
                result,
                system_error,
            } => {
                let failed = result == ClipboardClearResultView::Failed;
                Self::ClipboardCleared {
                    token,
                    result: result.into(),
                }
                .with_system_error(failed.then_some(system_error).flatten().map(Into::into))
            }
            OutcomeInput::UrlOpened { token, opened } => Self::UrlOpened { token, opened },
            OutcomeInput::WebAuthOpened {
                token,
                callback_url,
                error,
                system_error,
            } => {
                let callback_url = callback_url.map(Zeroizing::new);
                let result = error.map_or_else(
                    || callback_url.ok_or(WebAuthError::Failed),
                    |error| Err(error.into()),
                );
                let detail = result.as_ref().err().and(system_error).map(Into::into);
                Self::WebAuthOpened { token, result }.with_system_error(detail)
            }
            OutcomeInput::Woke => Self::Woke,
        }
    }
}

pub enum CreatedKeyFileStateView {
    Saved { display_name: String },
    Uncertain { display_name: String },
}

impl From<CreatedKeyFileState> for CreatedKeyFileStateView {
    fn from(value: CreatedKeyFileState) -> Self {
        match value {
            CreatedKeyFileState::Saved { display_name } => Self::Saved { display_name },
            CreatedKeyFileState::Uncertain { display_name } => Self::Uncertain { display_name },
        }
    }
}

pub enum ClipboardSourceView {
    Entry,
    History,
    Generator,
}

impl From<ClipboardSource> for ClipboardSourceView {
    fn from(source: ClipboardSource) -> Self {
        match source {
            ClipboardSource::Entry => Self::Entry,
            ClipboardSource::History => Self::History,
            ClipboardSource::Generator => Self::Generator,
        }
    }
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

impl From<ClipboardField> for ClipboardFieldView {
    fn from(field: ClipboardField) -> Self {
        match field {
            ClipboardField::Username => Self::Username,
            ClipboardField::Password => Self::Password,
            ClipboardField::Url => Self::Url,
            ClipboardField::Notes => Self::Notes,
            ClipboardField::Totp => Self::Totp,
            ClipboardField::GeneratedPassword => Self::GeneratedPassword,
            ClipboardField::Custom(name) => Self::Custom(name),
        }
    }
}

pub enum EventView {
    ConnectionsChanged,
    ConnectionFailed {
        error: RemoteErrorView,
    },
    RemoteBrowseChanged,
    RemoteBrowseFailed {
        error: RemoteErrorView,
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
    AttachmentPicker {
        status: DraftAttachmentStatusView,
    },
    TotpSetup {
        status: TotpSetupStatusView,
    },
    Save {
        event: SaveEventView,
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

impl From<Reply> for ReplyView {
    fn from(reply: Reply) -> Self {
        let view = Self {
            changed: reply.changed(),
            effects: reply
                .effects
                .into_iter()
                .map(|effect| match effect {
                    Effect::HttpRequest { token, request } => {
                        let mutating = request.mutating;
                        pending_http().insert(token, request);
                        EffectView::RunHttpTask { token, mutating }
                    }
                    effect => effect.into(),
                })
                .collect(),
            events: reply
                .events
                .into_iter()
                .filter_map(|event| {
                    Some(match event {
                        Event::AccessChanged
                        | Event::AutofillChanged
                        | Event::WebTotpBindChanged => return None,
                        Event::ConnectionsChanged => EventView::ConnectionsChanged,
                        Event::ConnectionFailed(error) => EventView::ConnectionFailed {
                            error: error.into(),
                        },
                        Event::RemoteBrowseChanged => EventView::RemoteBrowseChanged,
                        Event::RemoteBrowseFailed(error) => EventView::RemoteBrowseFailed {
                            error: error.into(),
                        },
                        Event::DropboxAuthCancelled => EventView::DropboxAuthCancelled,
                        Event::TotpSetup(status) => EventView::TotpSetup {
                            status: status.into(),
                        },
                        Event::Unlocked => EventView::Unlocked,
                        Event::Locked(reason) => EventView::Locked {
                            reason: reason.into(),
                        },
                        Event::ClipboardCleared => EventView::ClipboardCleared,
                        Event::ClipboardCopied(info) => EventView::ClipboardCopied {
                            source: info.source.into(),
                            field: info.field.into(),
                            clear_after_ms: info.clear_after_ms,
                        },
                        Event::ClipboardCopyFailed => EventView::ClipboardCopyFailed,
                        Event::WebsiteOpenFailed => EventView::WebsiteOpenFailed,
                        Event::AttachmentExported => EventView::AttachmentExported,
                        Event::AttachmentExportFailed(error) => EventView::AttachmentExportFailed {
                            error: error.into(),
                        },
                        Event::AttachmentPicker(status) => EventView::AttachmentPicker {
                            status: status.into(),
                        },
                        Event::Save(event) => EventView::Save {
                            event: event.into(),
                        },
                        Event::RecentSaveFailed => EventView::RecentSaveFailed,
                        Event::Created => EventView::Created,
                        Event::CreateFailed { error, key_file } => EventView::CreateFailed {
                            error: error.into(),
                            key_file: key_file.map(Into::into),
                        },
                        Event::QuickUnlockEnabled => EventView::QuickUnlockEnabled,
                        Event::QuickUnlockEnableFailed(error) => {
                            EventView::QuickUnlockEnableFailed {
                                error: error.into(),
                            }
                        }
                        Event::QuickUnlockDisabled => EventView::QuickUnlockDisabled,
                        Event::QuickUnlockFailed(error) => EventView::QuickUnlockFailed {
                            error: error.into(),
                        },
                    })
                })
                .collect(),
        };
        pending_http().prune(|token| core().is_http_task_live(token));
        view
    }
}

pub(super) fn now_ms_i64() -> Result<i64, OpenErrorView> {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_err(|_| OpenErrorView::Io)?
        .as_millis()
        .try_into()
        .map_err(|_| OpenErrorView::Io)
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

impl From<CreateDestinationView> for keelune_core::CreateDestination {
    fn from(value: CreateDestinationView) -> Self {
        match value {
            CreateDestinationView::Local => Self::Local,
            CreateDestinationView::Remote {
                connection_id,
                folder_path,
            } => Self::Remote {
                connection_id,
                folder_path,
            },
        }
    }
}

pub fn create_vault(name: String, master: String, generate_key_file: bool) -> ReplyView {
    core()
        .create_vault(&name, &Zeroizing::new(master), generate_key_file)
        .into()
}

/// Runs on the default bridge worker, as local creation does.
pub fn create_vault_at(
    name: String,
    master: String,
    generate_key_file: bool,
    destination: CreateDestinationView,
) -> ReplyView {
    core()
        .create_vault_at(
            &name,
            &Zeroizing::new(master),
            generate_key_file,
            destination.into(),
        )
        .into()
}

#[flutter_rust_bridge::frb(ignore)]
struct PendingHttp {
    requests: Mutex<HashMap<u64, keelune_core::HttpRequest>>,
}

type HttpReceipt = (
    Result<keelune_core::HttpResponse, keelune_core::HttpError>,
    Option<SystemErrorDetail>,
);

impl PendingHttp {
    fn new() -> Self {
        Self {
            requests: Mutex::new(HashMap::new()),
        }
    }

    fn insert(&self, token: u64, request: keelune_core::HttpRequest) {
        self.requests
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
            .entry(token)
            .or_insert(request);
    }

    fn run(
        &self,
        token: u64,
        begin: impl FnOnce(u64) -> bool,
        execute: impl FnOnce(keelune_core::HttpRequest) -> HttpReceipt,
    ) -> Option<HttpReceipt> {
        let request = self
            .requests
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
            .remove(&token)?;
        if !begin(token) {
            return None;
        }
        Some(execute(request))
    }

    fn prune(&self, live: impl Fn(u64) -> bool) {
        let tokens: Vec<_> = self
            .requests
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
            .keys()
            .copied()
            .collect();
        let dead: Vec<_> = tokens.into_iter().filter(|token| !live(*token)).collect();
        let mut requests = self
            .requests
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner());
        for token in dead {
            requests.remove(&token);
        }
    }
}

fn pending_http() -> &'static PendingHttp {
    static PENDING_HTTP: OnceLock<PendingHttp> = OnceLock::new();
    PENDING_HTTP.get_or_init(PendingHttp::new)
}

/// Execute an opaque shared Rust HTTP task without exposing its request to Flutter.
pub fn run_http_task(token: u64, now_ms: u64) -> ReplyView {
    let started = std::time::Instant::now();
    let Some((result, detail)) = pending_http().run(
        token,
        |token| core().begin_http_task(token),
        crate::http::execute,
    ) else {
        pending_http().prune(|token| core().is_http_task_live(token));
        return ReplyView {
            changed: false,
            effects: Vec::new(),
            events: Vec::new(),
        };
    };
    core()
        .report(
            Outcome::HttpResponse { token, result }.with_system_error(detail),
            now_ms.saturating_add(started.elapsed().as_millis().min(u64::MAX as u128) as u64),
        )
        .into()
}

pub fn report_effect(outcome: OutcomeInput, now_ms: u64) -> ReplyView {
    core().report(outcome.into(), now_ms).into()
}

#[flutter_rust_bridge::frb(sync)]
pub fn claim_effect(token: u64) -> bool {
    core().claim_effect(token)
}

#[flutter_rust_bridge::frb(sync)]
pub fn lock() -> ReplyView {
    core().lock().into()
}

#[flutter_rust_bridge::frb(sync)]
pub fn report_activity(now_ms: u64) -> ReplyView {
    core().activity(now_ms).into()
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

/// 宿主原样转交系统事件；是否锁定由 Rust 判定。
#[flutter_rust_bridge::frb(sync)]
pub fn report_system_event(event: SystemEventView) -> ReplyView {
    use SystemEvent as E;
    core()
        .system_event(match event {
            SystemEventView::ScreenLocked => E::ScreenLocked,
            SystemEventView::WillSleep => E::WillSleep,
            SystemEventView::DidWake => E::DidWake,
            SystemEventView::AppActivated => E::AppActivated,
            SystemEventView::AppDeactivated => E::AppDeactivated,
        })
        .into()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn create_destination_maps_local_and_remote_without_changing_metadata() {
        let local: keelune_core::CreateDestination = CreateDestinationView::Local.into();
        assert!(local == keelune_core::CreateDestination::Local);
        let remote: keelune_core::CreateDestination = CreateDestinationView::Remote {
            connection_id: "synthetic-connection".into(),
            folder_path: "/Synthetic Folder/".into(),
        }
        .into();
        assert!(
            remote
                == keelune_core::CreateDestination::Remote {
                    connection_id: "synthetic-connection".into(),
                    folder_path: "/Synthetic Folder/".into(),
                },
            "the facade must not normalize or reinterpret the destination"
        );
    }

    #[test]
    fn remote_events_preserve_core_failures_and_authorization_cancellation() {
        let view = ReplyView::from(Reply {
            effects: Vec::new(),
            events: vec![
                Event::ConnectionsChanged,
                Event::ConnectionFailed(keelune_core::RemoteError::DropboxNotConfigured),
                Event::RemoteBrowseChanged,
                Event::RemoteBrowseFailed(keelune_core::RemoteError::NetworkUnavailable),
                Event::DropboxAuthCancelled,
            ],
        });
        assert!(view.changed);
        assert!(view.effects.is_empty());
        assert!(matches!(
            view.events.as_slice(),
            [
                EventView::ConnectionsChanged,
                EventView::ConnectionFailed {
                    error: RemoteErrorView::DropboxNotConfigured
                },
                EventView::RemoteBrowseChanged,
                EventView::RemoteBrowseFailed {
                    error: RemoteErrorView::NetworkUnavailable
                },
                EventView::DropboxAuthCancelled,
            ]
        ));
    }

    #[test]
    fn http_and_tls_system_errors_preserve_domain_and_numeric_code() {
        for (domain_view, domain, code) in [
            (SystemErrorDomainView::Http, SystemErrorDomain::Http, 503),
            (SystemErrorDomainView::Tls, SystemErrorDomain::Tls, -9807),
        ] {
            let outcome: Outcome = OutcomeInput::FileRead {
                token: u64::MAX,
                read: None,
                error: Some(FileErrorView::Io),
                system_error: Some(SystemErrorView {
                    domain: domain_view,
                    code,
                }),
            }
            .into();
            assert_eq!(
                outcome.system_error(),
                Some(SystemErrorDetail::new(domain, code))
            );
        }
    }

    #[test]
    fn web_auth_effect_view_preserves_atomic_parameters() {
        let effect = EffectView::from(Effect::OpenWebAuth {
            token: u64::MAX,
            auth_url: Zeroizing::new("https://example.test/authorize".to_owned()),
            callback_scheme: "keelune-test".to_owned(),
        });
        assert!(matches!(
            effect,
            EffectView::OpenWebAuth {
                token: u64::MAX,
                auth_url,
                callback_scheme,
            } if auth_url == "https://example.test/authorize"
                && callback_scheme == "keelune-test"
        ));
    }

    #[test]
    fn http_effect_view_contains_only_opaque_task_and_mutating_fact() {
        for mutating in [false, true] {
            let effect = EffectView::from(Effect::HttpRequest {
                token: u64::MAX,
                request: keelune_core::HttpRequest {
                    method: keelune_core::HttpMethod::Put,
                    url: Zeroizing::new("https://example.test/private-path".to_owned()),
                    headers: vec![keelune_core::HttpHeader {
                        name: "Authorization".to_owned(),
                        value: Zeroizing::new("Bearer synthetic-token".to_owned()),
                    }],
                    body: Zeroizing::new(vec![0, 255, 13]),
                    max_response_bytes: 1024,
                    connect_timeout_ms: 1_000,
                    total_timeout_ms: 2_000,
                    mutating,
                },
            });
            // No `..`: this fails to compile if an HTTP payload field enters the view.
            let EffectView::RunHttpTask {
                token,
                mutating: actual,
            } = effect
            else {
                panic!("HTTP request must become an opaque Rust task");
            };
            assert_eq!(token, u64::MAX);
            assert_eq!(actual, mutating);
        }
    }

    #[test]
    fn web_auth_success_preserves_callback_and_discards_spurious_system_error() {
        let outcome: Outcome = OutcomeInput::WebAuthOpened {
            token: u64::MAX,
            callback_url: Some("keelune-test://callback?code=synthetic-code".to_owned()),
            error: None,
            system_error: Some(SystemErrorView {
                domain: SystemErrorDomainView::Cocoa,
                code: -1,
            }),
        }
        .into();
        assert!(
            outcome
                == Outcome::WebAuthOpened {
                    token: u64::MAX,
                    result: Ok(Zeroizing::new(
                        "keelune-test://callback?code=synthetic-code".to_owned()
                    )),
                },
            "successful web authorization must preserve the opaque callback"
        );
        assert_eq!(outcome.system_error(), None);
    }

    #[test]
    fn web_auth_failures_override_callback_and_preserve_system_detail() {
        for (view, error) in [
            (WebAuthErrorView::Cancelled, WebAuthError::Cancelled),
            (WebAuthErrorView::Unsupported, WebAuthError::Unsupported),
            (WebAuthErrorView::Failed, WebAuthError::Failed),
        ] {
            let outcome: Outcome = OutcomeInput::WebAuthOpened {
                token: u64::MAX,
                callback_url: Some("keelune-test://callback?code=synthetic-code".to_owned()),
                error: Some(view),
                system_error: Some(SystemErrorView {
                    domain: SystemErrorDomainView::Cocoa,
                    code: -1,
                }),
            }
            .into();
            let (receipt, detail) = outcome.into_parts();
            assert!(
                receipt
                    == Outcome::WebAuthOpened {
                        token: u64::MAX,
                        result: Err(error),
                    },
                "web authorization failure must not become callback success"
            );
            assert_eq!(
                detail,
                Some(SystemErrorDetail::new(SystemErrorDomain::Cocoa, -1))
            );
        }
        let missing: Outcome = OutcomeInput::WebAuthOpened {
            token: u64::MAX,
            callback_url: None,
            error: None,
            system_error: Some(SystemErrorView {
                domain: SystemErrorDomainView::Cocoa,
                code: -1,
            }),
        }
        .into();
        let (receipt, detail) = missing.into_parts();
        assert!(
            receipt
                == Outcome::WebAuthOpened {
                    token: u64::MAX,
                    result: Err(WebAuthError::Failed),
                },
            "missing web authorization callback must fail"
        );
        assert_eq!(
            detail,
            Some(SystemErrorDetail::new(SystemErrorDomain::Cocoa, -1))
        );
    }

    #[test]
    fn missing_http_task_does_not_publish_a_duplicate_receipt() {
        let reply = run_http_task(u64::MAX, 0);
        assert!(!reply.changed);
        assert!(reply.effects.is_empty());
        assert!(reply.events.is_empty());
    }

    fn synthetic_http_request() -> keelune_core::HttpRequest {
        keelune_core::HttpRequest {
            method: keelune_core::HttpMethod::Get,
            url: Zeroizing::new("https://example.test/synthetic".to_owned()),
            headers: Vec::new(),
            body: Zeroizing::new(vec![1, 2, 3]),
            max_response_bytes: 1024,
            connect_timeout_ms: 1_000,
            total_timeout_ms: 2_000,
            mutating: false,
        }
    }

    #[test]
    fn pending_http_runs_once_and_rechecks_permission_without_holding_its_mutex() {
        let pending = PendingHttp::new();
        pending.insert(7, synthetic_http_request());
        let calls = std::cell::Cell::new(0);
        let run = || {
            pending.run(
                7,
                |_| {
                    assert!(
                        pending.requests.try_lock().is_ok(),
                        "pending mutex must be released before Core permission check"
                    );
                    true
                },
                |_| {
                    calls.set(calls.get() + 1);
                    (Err(keelune_core::HttpError::Network), None)
                },
            )
        };
        assert!(run().is_some(), "live pending task must execute once");
        assert!(run().is_none(), "duplicate pending task must not execute");
        assert_eq!(calls.get(), 1);
        pending.insert(8, synthetic_http_request());
        assert!(
            pending
                .run(
                    8,
                    |_| false,
                    |_| panic!("revoked task must not enter transport")
                )
                .is_none()
        );
        pending.insert(9, synthetic_http_request());
        pending.prune(|_| {
            assert!(
                pending.requests.try_lock().is_ok(),
                "pending mutex must be released before Core liveness check"
            );
            false
        });
        assert!(
            pending
                .requests
                .lock()
                .unwrap_or_else(|_| panic!("pending mutex poisoned"))
                .is_empty(),
            "revocation must release pending sensitive buffers"
        );
    }

    #[test]
    fn image_effect_views_preserve_atomic_parameters() {
        assert!(matches!(
            EffectView::from(Effect::ClipboardReadImage {
                token: u64::MAX,
                max_edge_px: 4096,
                max_bytes: 10_485_760,
            }),
            EffectView::ClipboardReadImage {
                token: u64::MAX,
                max_edge_px: 4096,
                max_bytes: 10_485_760,
            }
        ));
        for display_id in [None, Some(u32::MAX)] {
            assert!(matches!(
                EffectView::from(Effect::CaptureScreenImage {
                    token: u64::MAX,
                    display_id,
                    exclude_self: true,
                    max_edge_px: 2048,
                    max_bytes: 2_097_152,
                }),
                EffectView::CaptureScreenImage {
                    token: u64::MAX,
                    display_id: actual,
                    exclude_self: true,
                    max_edge_px: 2048,
                    max_bytes: 2_097_152,
                } if actual == display_id
            ));
        }
    }

    #[test]
    fn image_outcome_inputs_preserve_bytes_and_failures_without_false_success() {
        for screen in [false, true] {
            let input = |bytes, error| {
                let system_error = Some(SystemErrorView {
                    domain: SystemErrorDomainView::Posix,
                    code: 13,
                });
                if screen {
                    OutcomeInput::ScreenImageCaptured {
                        token: u64::MAX,
                        bytes,
                        error,
                        system_error,
                    }
                } else {
                    OutcomeInput::ClipboardImageRead {
                        token: u64::MAX,
                        bytes,
                        error,
                        system_error,
                    }
                }
            };
            let expected = |result| {
                if screen {
                    Outcome::ScreenImageCaptured {
                        token: u64::MAX,
                        result,
                    }
                } else {
                    Outcome::ClipboardImageRead {
                        token: u64::MAX,
                        result,
                    }
                }
            };
            let success: Outcome = input(Some(vec![0, 255, 13]), None).into();
            assert!(success == expected(Ok(Zeroizing::new(vec![0, 255, 13]))));
            assert_eq!(success.system_error(), None);
            for (view, kind) in [
                (ImageReadErrorView::Empty, ImageReadError::Empty),
                (ImageReadErrorView::TooLarge, ImageReadError::TooLarge),
                (
                    ImageReadErrorView::PermissionDenied,
                    ImageReadError::PermissionDenied,
                ),
                (ImageReadErrorView::Cancelled, ImageReadError::Cancelled),
                (ImageReadErrorView::Unavailable, ImageReadError::Unavailable),
                (ImageReadErrorView::Unsupported, ImageReadError::Unsupported),
                (ImageReadErrorView::Failed, ImageReadError::Failed),
            ] {
                let failure: Outcome = input(Some(vec![1, 2]), Some(view)).into();
                let (receipt, detail) = failure.into_parts();
                assert_eq!(receipt, expected(Err(kind)));
                assert_eq!(
                    detail,
                    Some(SystemErrorDetail::new(SystemErrorDomain::Posix, 13))
                );
            }
            let missing: Outcome = input(None, None).into();
            assert_eq!(
                missing.into_parts().0,
                expected(Err(ImageReadError::Failed))
            );
        }
    }

    #[test]
    fn outcome_input_maps_system_errors_and_clipboard_cleared() {
        let cases = [
            (SystemErrorDomainView::Cocoa, SystemErrorDomain::Cocoa, -100),
            (SystemErrorDomainView::Posix, SystemErrorDomain::Posix, 13),
            (
                SystemErrorDomainView::LocalAuthentication,
                SystemErrorDomain::LocalAuthentication,
                -2,
            ),
            (
                SystemErrorDomainView::OsStatus,
                SystemErrorDomain::OsStatus,
                -25300,
            ),
        ];
        for (domain_view, domain_core, code) in cases {
            let outcome: Outcome = OutcomeInput::FileRead {
                token: 7,
                read: None,
                error: Some(FileErrorView::PermissionDenied),
                system_error: Some(SystemErrorView {
                    domain: domain_view,
                    code,
                }),
            }
            .into();
            assert_eq!(
                outcome.system_error(),
                Some(SystemErrorDetail::new(domain_core, code))
            );
            assert_eq!(
                outcome.into_parts().0,
                Outcome::FileRead {
                    token: 7,
                    result: Err(FileError::PermissionDenied),
                }
            );
        }

        // Success outcome discards any spurious system_error.
        let ok_outcome: Outcome = OutcomeInput::OpenFilePicked {
            token: 8,
            file: None,
            error: None,
            system_error: Some(SystemErrorView {
                domain: SystemErrorDomainView::Posix,
                code: 5,
            }),
        }
        .into();
        assert_eq!(ok_outcome.system_error(), None);

        for (view, result) in [
            (
                ClipboardClearResultView::Cleared,
                ClipboardClearResult::Cleared,
            ),
            (
                ClipboardClearResultView::OwnerChanged,
                ClipboardClearResult::OwnerChanged,
            ),
            (
                ClipboardClearResultView::Failed,
                ClipboardClearResult::Failed,
            ),
        ] {
            let outcome: Outcome = OutcomeInput::ClipboardCleared {
                token: 9,
                result: view,
                system_error: Some(SystemErrorView {
                    domain: SystemErrorDomainView::Posix,
                    code: 5,
                }),
            }
            .into();
            let (receipt, detail) = outcome.into_parts();
            assert_eq!(receipt, Outcome::ClipboardCleared { token: 9, result });
            assert_eq!(
                detail,
                (result == ClipboardClearResult::Failed)
                    .then_some(SystemErrorDetail::new(SystemErrorDomain::Posix, 5))
            );
        }
    }
}
