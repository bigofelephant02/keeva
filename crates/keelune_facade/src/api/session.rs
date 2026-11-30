//! 会话接口：解锁、锁定、平台结果回传、用户活动、状态。
//! 只暴露 facade 自有的视图类型；core 与 keepass 类型不出现在签名中。

use std::sync::OnceLock;

use keelune_core::{
    Core, Effect, Event, FileError, KeychainError, OpenError, Outcome, OutputError,
    QuickUnlockError, ReadError, Reply, Zeroizing,
};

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

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum CloseStatusView {
    Allow,
    Cancel,
    Confirm,
    Authenticate,
    StartSave,
    WaitForSave,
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

pub struct CloseReplyView {
    pub status: CloseStatusView,
    pub reply: Option<ReplyView>,
    pub can_save: bool,
    pub save: Option<super::workspace_save::DraftSaveReplyView>,
}

impl From<keelune_core::close::CloseReply> for CloseReplyView {
    fn from(result: keelune_core::close::CloseReply) -> Self {
        use keelune_core::close::CloseReply;
        let (status, reply, can_save, save) = match result {
            CloseReply::Allow(reply) => (CloseStatusView::Allow, Some(reply.into()), false, None),
            CloseReply::Cancel => (CloseStatusView::Cancel, None, false, None),
            CloseReply::CancelAuthentication(reply) => {
                (CloseStatusView::Cancel, Some(reply.into()), false, None)
            }
            CloseReply::Confirm { can_save } => (CloseStatusView::Confirm, None, can_save, None),
            CloseReply::Authenticate(reply) => (
                CloseStatusView::Authenticate,
                Some(reply.into()),
                false,
                None,
            ),
            CloseReply::StartSave(save) => {
                (CloseStatusView::StartSave, None, false, Some(save.into()))
            }
            CloseReply::WaitForSave => (CloseStatusView::WaitForSave, None, false, None),
        };
        Self {
            status,
            reply,
            can_save,
            save,
        }
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn request_close(request_id: String, scope: CloseScopeView) -> CloseReplyView {
    let scope = match scope {
        CloseScopeView::Window => keelune_core::close::Scope::Window,
        CloseScopeView::Process => keelune_core::close::Scope::Process,
    };
    core().request_close(request_id, scope).into()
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
            #[allow(unreachable_patterns)]
            _ => Self::Io,
        }
    }
}

/// 宿主要执行的单项平台操作。token 原样带回，不比较。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum EffectKind {
    ContinueSave,
    BiometricCapability,
    PickOpenFile,
    CreateReference,
    BeginAccess,
    OpenFile,
    EndAccess,
    ReleaseDrop,
    ClipboardWrite,
    ClipboardClearIfOwner,
    WakeAt,
    ReleaseReference,
    /// 原子替换写入：用 reference/bytes/token。
    WriteFile,
    /// 打开系统 URL：宿主用 token 领取地址。
    OpenUrl,
    PickNewFile,
    StageNewFile,
    PublishNewFile,
    DiscardNewFile,
    /// 在系统文件管理器中显示：用 reference。
    RevealInFileManager,
    /// 写入 Keychain：用 account/bytes/token。
    KeychainPut,
    /// 读取 Keychain（系统弹出 Touch ID）：用 account/token。
    KeychainGet,
    /// 删除 Keychain 条目：用 account。成功无回执，失败回报 KeychainDeleteFailed。
    KeychainDelete,
    /// 列出本应用 Keychain account：用 token。
    KeychainList,
}

/// 字段按 kind 取用：ReleaseReference 用 reference，ClipboardWrite 用 token，
/// ClipboardClearIfOwner 用 owner，WakeAt 用 at_ms。
#[derive(Clone, Default, PartialEq, Eq)]
pub struct EffectView {
    pub save_effect: Option<super::workspace_save::DraftSaveEffectView>,
    pub name: Option<String>,
    pub extensions: Option<Vec<String>>,
    pub kind: Option<EffectKind>,
    pub reference: String,
    pub owner: String,
    pub token: u64,
    pub at_ms: u64,
    /// 仅 WriteFile、KeychainPut 有值。
    pub bytes: Vec<u8>,
    /// 仅 Keychain 效果有值。
    pub account: String,
    /// 仅 KeychainPut 有值：访问策略标识，平台只映射为系统选项。
    pub policy: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum EventKind {
    Unlocked,
    Locked,
    ClipboardCleared,
    ClipboardCopied,
    ClipboardCopyFailed,
    WebsiteOpenFailed,
    AttachmentExported,
    AttachmentExportFailed,
    RecentSaveFailed,
    Created,
    CreateFailed,
    QuickUnlockEnabled,
    QuickUnlockEnableFailed,
    QuickUnlockDisabled,
    QuickUnlockFailed,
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

impl From<keelune_core::LockReason> for LockReasonView {
    fn from(r: keelune_core::LockReason) -> Self {
        use keelune_core::LockReason as R;
        match r {
            R::Manual => Self::Manual,
            R::Idle => Self::Idle,
            R::ScreenLocked => Self::ScreenLocked,
            R::Sleep => Self::Sleep,
            R::Switched => Self::Switched,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct EventView {
    pub kind: EventKind,
    /// 仅 Locked 有值。
    pub lock_reason: Option<LockReasonView>,
    pub output_error: Option<OutputErrorView>,
    /// 仅 CreateFailed 有值。
    pub error: Option<OpenErrorView>,
    /// 仅 QuickUnlockEnableFailed、QuickUnlockFailed 有值。
    pub quick_error: Option<QuickUnlockErrorView>,
}

#[derive(Clone, Default, PartialEq, Eq)]
pub struct ReplyView {
    pub changed: bool,
    pub effects: Vec<EffectView>,
    pub events: Vec<EventView>,
}

impl From<Reply> for ReplyView {
    fn from(r: Reply) -> Self {
        Self {
            changed: r.changed(),
            effects: r
                .effects
                .into_iter()
                .map(|e| match e {
                    Effect::ContinueSave(effect) => EffectView {
                        kind: Some(EffectKind::ContinueSave),
                        save_effect: Some(effect.into()),
                        ..Default::default()
                    },
                    Effect::Access { token, request } => {
                        use keelune_core::FileRequest;
                        let (kind, reference, extensions) = match request {
                            FileRequest::PickOpenFile { extensions } => {
                                (EffectKind::PickOpenFile, String::new(), Some(extensions))
                            }
                            FileRequest::CreateReference { handle } => {
                                (EffectKind::CreateReference, handle, None)
                            }
                            FileRequest::BeginAccess { reference } => {
                                (EffectKind::BeginAccess, reference, None)
                            }
                            FileRequest::OpenFile { lease } => (EffectKind::OpenFile, lease, None),
                        };
                        EffectView {
                            kind: Some(kind),
                            token,
                            reference,
                            extensions,
                            ..Default::default()
                        }
                    }
                    Effect::BiometricCapability { token } => EffectView {
                        kind: Some(EffectKind::BiometricCapability),
                        token,
                        ..Default::default()
                    },
                    Effect::EndAccess { lease } => EffectView {
                        kind: Some(EffectKind::EndAccess),
                        reference: lease,
                        ..Default::default()
                    },
                    Effect::ReleaseDrop { handle } => EffectView {
                        kind: Some(EffectKind::ReleaseDrop),
                        reference: handle,
                        ..Default::default()
                    },
                    // 文本跨 FFI 后由宿主写入剪贴板；Rust 侧副本随 Zeroizing 释放清零。
                    Effect::ClipboardWrite { token } => EffectView {
                        kind: Some(EffectKind::ClipboardWrite),
                        token,
                        ..Default::default()
                    },
                    Effect::ClipboardClearIfOwner { owner } => EffectView {
                        kind: Some(EffectKind::ClipboardClearIfOwner),
                        owner,
                        ..Default::default()
                    },
                    Effect::WakeAt { at_ms } => EffectView {
                        kind: Some(EffectKind::WakeAt),
                        at_ms,
                        ..Default::default()
                    },
                    Effect::PickNewFile { token, name } => EffectView {
                        kind: Some(EffectKind::PickNewFile),
                        token,
                        name: Some(name),
                        ..Default::default()
                    },
                    Effect::StageNewFile { token, reference } => EffectView {
                        kind: Some(EffectKind::StageNewFile),
                        token,
                        reference,
                        ..Default::default()
                    },
                    Effect::PublishNewFile { token, reference } => EffectView {
                        kind: Some(EffectKind::PublishNewFile),
                        token,
                        reference,
                        ..Default::default()
                    },
                    Effect::DiscardNewFile { reference } => EffectView {
                        kind: Some(EffectKind::DiscardNewFile),
                        reference,
                        ..Default::default()
                    },
                    Effect::OpenUrl { token } => EffectView {
                        kind: Some(EffectKind::OpenUrl),
                        token,
                        ..Default::default()
                    },
                    Effect::RevealInFileManager { reference } => EffectView {
                        kind: Some(EffectKind::RevealInFileManager),
                        reference,
                        ..Default::default()
                    },
                    Effect::ReleaseReference { reference } => EffectView {
                        kind: Some(EffectKind::ReleaseReference),
                        reference,
                        ..Default::default()
                    },
                    // 加密后的库字节，不含明文；跨 FFI 后由宿主原子写入。
                    Effect::WriteFile {
                        reference,
                        bytes,
                        token,
                    } => EffectView {
                        kind: Some(EffectKind::WriteFile),
                        reference,
                        token,
                        bytes: bytes.to_vec(),
                        ..Default::default()
                    },
                    // 快速解锁因子（与主密码等价），跨 FFI 后由宿主写入 Keychain。
                    Effect::KeychainPut {
                        account,
                        policy,
                        secret: bytes,
                        token,
                    } => EffectView {
                        kind: Some(EffectKind::KeychainPut),
                        account,
                        policy: policy.as_str().to_owned(),
                        token,
                        bytes: bytes.to_vec(),
                        ..Default::default()
                    },
                    Effect::KeychainGet { account, token } => EffectView {
                        kind: Some(EffectKind::KeychainGet),
                        account,
                        token,
                        ..Default::default()
                    },
                    Effect::KeychainDelete { account } => EffectView {
                        kind: Some(EffectKind::KeychainDelete),
                        account,
                        ..Default::default()
                    },
                    Effect::KeychainList { token } => EffectView {
                        kind: Some(EffectKind::KeychainList),
                        token,
                        ..Default::default()
                    },
                })
                .collect(),
            events: r
                .events
                .into_iter()
                .filter_map(|e| {
                    let lock_reason = match e {
                        Event::Locked(r) => Some(r.into()),
                        _ => None,
                    };
                    let quick_error = match e {
                        Event::QuickUnlockEnableFailed(q) | Event::QuickUnlockFailed(q) => {
                            Some(q.into())
                        }
                        _ => None,
                    };
                    let kind = match e {
                        Event::AccessChanged => return None,
                        Event::Unlocked => EventKind::Unlocked,
                        Event::Locked(_) => EventKind::Locked,
                        Event::ClipboardCopied => EventKind::ClipboardCopied,
                        Event::ClipboardCopyFailed => EventKind::ClipboardCopyFailed,
                        Event::WebsiteOpenFailed => EventKind::WebsiteOpenFailed,
                        Event::AttachmentExported => EventKind::AttachmentExported,
                        Event::AttachmentExportFailed(_) => EventKind::AttachmentExportFailed,
                        Event::ClipboardCleared => EventKind::ClipboardCleared,
                        Event::RecentSaveFailed => EventKind::RecentSaveFailed,
                        Event::Created => EventKind::Created,
                        Event::CreateFailed(_) => EventKind::CreateFailed,
                        Event::QuickUnlockEnabled => EventKind::QuickUnlockEnabled,
                        Event::QuickUnlockEnableFailed(_) => EventKind::QuickUnlockEnableFailed,
                        Event::QuickUnlockDisabled => EventKind::QuickUnlockDisabled,
                        Event::QuickUnlockFailed(_) => EventKind::QuickUnlockFailed,
                    };
                    let error = if let Event::CreateFailed(error) = e {
                        Some(error.into())
                    } else {
                        None
                    };
                    Some(EventView {
                        kind,
                        lock_reason,
                        error,
                        quick_error,
                        output_error: match e {
                            Event::AttachmentExportFailed(error) => Some(error.into()),
                            _ => None,
                        },
                    })
                })
                .collect(),
        }
    }
}

/// 平台读文件的失败代码，与 platform_channel.dart 的 PlatformException.code 对应。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FileErrorView {
    NotFound,
    PermissionDenied,
    Io,
    TooLarge,
    AlreadyExists,
    Unsupported,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OutputErrorView {
    AlreadyExists,
    Unsupported,
    Io,
}

impl From<OutputError> for OutputErrorView {
    fn from(error: OutputError) -> Self {
        match error {
            OutputError::AlreadyExists => Self::AlreadyExists,
            OutputError::Unsupported => Self::Unsupported,
            OutputError::Io => Self::Io,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OutcomeKind {
    BiometricCapability,
    FileSelected,
    AccessLease,
    FileOpened,
    AccessFailed,
    KeychainListFailed,
    ClipboardWritten,
    UrlOpened,
    UrlOpenFailed,
    NewFilePicked,
    NewFilePickFailed,
    NewFileStaged,
    NewFileStageFailed,
    NewFilePublished,
    NewFilePublishFailed,
    Woke,
    FileWritten,
    FileWriteFailed,
    /// KeychainPut 成功：用 token。
    KeychainStored,
    /// KeychainPut 失败：用 token/keychain_error。
    KeychainStoreFailed,
    /// KeychainGet 成功：用 token/bytes。
    KeychainRead,
    /// KeychainGet 失败（含用户取消）：用 token/keychain_error。
    KeychainReadFailed,
    /// KeychainList 结果：用 token/accounts。
    KeychainListed,
    /// KeychainDelete 失败：用 account/keychain_error。成功不回执。
    KeychainDeleteFailed,
}

/// 系统选择器返回的候选文件。引用只在宿主和 Rust 间传递。
pub struct FileSelectionView {
    pub reference: String,
    pub file_name: String,
    pub directory: Option<String>,
    pub writable: Option<bool>,
}

/// 每次回执使用发起请求的操作号。FileOpened 转交同一打开文件的所有权与身份。
pub struct OutcomeView {
    pub biometric: Option<super::access::BiometricMethod>,
    pub selection: Option<FileSelectionView>,
    pub lease: Option<String>,
    pub fd: Option<i32>,
    pub identity_scope: Option<String>,
    pub identity_value: Option<String>,
    pub kind: OutcomeKind,
    pub token: u64,
    pub bytes: Vec<u8>,
    pub error: Option<FileErrorView>,
    pub owner: Option<String>,
    pub keychain_error: Option<KeychainErrorView>,
    pub accounts: Vec<String>,
    /// 仅 KeychainDeleteFailed 有值：删除失败的 account。
    pub account: Option<String>,
}

#[flutter_rust_bridge::frb(sync)]
pub fn lock() -> ReplyView {
    core().lock().into()
}

pub(super) fn file_error(error: Option<FileErrorView>) -> FileError {
    match error.unwrap_or(FileErrorView::Io) {
        FileErrorView::NotFound => FileError::NotFound,
        FileErrorView::PermissionDenied => FileError::PermissionDenied,
        // 超限由平台先判定；core 只区分可重试的 I/O 失败。
        FileErrorView::Io
        | FileErrorView::TooLarge
        | FileErrorView::AlreadyExists
        | FileErrorView::Unsupported => FileError::Io,
    }
}

fn output_error(error: Option<FileErrorView>) -> OutputError {
    match error {
        Some(FileErrorView::AlreadyExists) => OutputError::AlreadyExists,
        Some(FileErrorView::Unsupported) => OutputError::Unsupported,
        _ => OutputError::Io,
    }
}

/// 新建密码库（§2.1）。reference 来自 pickSaveFile。返回 WriteFile 效果；
/// 写盘与读回校验经 report_effect 交回后发出 Created 或 CreateFailed。KDF 在这里计算，不是 sync。
pub fn create_vault(reference: String, path: String, name: String, master: String) -> ReplyView {
    let master = Zeroizing::new(master);
    core()
        .create_vault(&reference, &path, &name, &master)
        .into()
}

/// A successful native open transfers its exclusively owned descriptor to this callback once.
/// From this point File closes the descriptor on every return path, including a stale receipt.
#[cfg(unix)]
pub(super) fn adopt_open_file(
    fd: Option<i32>,
    identity: Option<keelune_core::FileIdentity>,
) -> keelune_core::FileResult {
    use std::os::fd::FromRawFd;
    match fd {
        Some(fd) if fd >= 0 => keelune_core::FileResult::Opened {
            // SAFETY: the in-process native openFd transfers an open, owned descriptor.
            // Dart borrows it for identity before calling report_effect and cannot reuse it.
            file: unsafe { std::fs::File::from_raw_fd(fd) },
            identity,
        },
        _ => keelune_core::FileResult::Failed(FileError::Io),
    }
}

#[cfg(not(unix))]
pub(super) fn adopt_open_file(
    _: Option<i32>,
    _: Option<keelune_core::FileIdentity>,
) -> keelune_core::FileResult {
    // TODO: add owned native handle transfer with the Windows host.
    keelune_core::FileResult::Failed(FileError::Io)
}

/// 宿主把平台结果原样交回。KDF 在这里计算，所以不是 sync。
pub fn report_effect(outcome: OutcomeView, now_ms: u64) -> ReplyView {
    let OutcomeView {
        kind,
        token,
        bytes,
        error,
        owner,
        keychain_error,
        accounts,
        selection,
        lease,
        fd,
        identity_scope,
        identity_value,
        biometric,
        account,
    } = outcome;
    let keychain = || keychain_error.unwrap_or(KeychainErrorView::Failed).into();
    let outcome = match kind {
        OutcomeKind::BiometricCapability => Outcome::BiometricCapability {
            token,
            method: biometric.map(Into::into),
        },
        OutcomeKind::FileSelected => Outcome::Access {
            token,
            result: keelune_core::FileResult::Selected(selection.map(|s| {
                keelune_core::FileSelection {
                    reference: s.reference,
                    file_name: s.file_name,
                    directory: s.directory,
                    writable: s.writable,
                }
            })),
        },
        OutcomeKind::AccessLease => Outcome::Access {
            token,
            result: lease.map_or(
                keelune_core::FileResult::Failed(FileError::Io),
                keelune_core::FileResult::Lease,
            ),
        },
        OutcomeKind::FileOpened => Outcome::Access {
            token,
            result: adopt_open_file(
                fd,
                identity_scope
                    .zip(identity_value)
                    .map(|(scope, value)| keelune_core::FileIdentity { scope, value }),
            ),
        },
        OutcomeKind::AccessFailed => Outcome::Access {
            token,
            result: keelune_core::FileResult::Failed(file_error(error)),
        },
        OutcomeKind::KeychainListFailed => Outcome::KeychainListFailed {
            token,
            error: keychain(),
        },
        OutcomeKind::NewFilePicked | OutcomeKind::NewFilePickFailed => Outcome::NewFilePicked {
            token,
            result: if kind == OutcomeKind::NewFilePicked {
                Ok(selection.map(|file| file.reference))
            } else {
                Err(output_error(error))
            },
        },
        OutcomeKind::NewFileStaged | OutcomeKind::NewFileStageFailed => Outcome::NewFileStaged {
            token,
            result: if kind == OutcomeKind::NewFileStaged {
                Ok(())
            } else {
                Err(output_error(error))
            },
        },
        OutcomeKind::NewFilePublished | OutcomeKind::NewFilePublishFailed => {
            Outcome::NewFilePublished {
                token,
                result: if kind == OutcomeKind::NewFilePublished {
                    Ok(())
                } else {
                    Err(output_error(error))
                },
            }
        }
        OutcomeKind::ClipboardWritten => Outcome::ClipboardWritten { token, owner },
        OutcomeKind::UrlOpened | OutcomeKind::UrlOpenFailed => Outcome::UrlOpened {
            token,
            opened: kind == OutcomeKind::UrlOpened,
        },
        OutcomeKind::FileWritten => Outcome::FileWritten {
            token,
            result: Ok(()),
        },
        OutcomeKind::FileWriteFailed => Outcome::FileWritten {
            token,
            result: Err(file_error(error)),
        },
        OutcomeKind::Woke => Outcome::Woke,
        OutcomeKind::KeychainStored => Outcome::KeychainStored {
            token,
            result: Ok(()),
        },
        OutcomeKind::KeychainStoreFailed => Outcome::KeychainStored {
            token,
            result: Err(keychain()),
        },
        OutcomeKind::KeychainRead => Outcome::KeychainRead {
            token,
            result: Ok(Zeroizing::new(bytes)),
        },
        OutcomeKind::KeychainReadFailed => Outcome::KeychainRead {
            token,
            result: Err(keychain()),
        },
        OutcomeKind::KeychainListed => Outcome::KeychainListed { token, accounts },
        OutcomeKind::KeychainDeleteFailed => Outcome::KeychainDeleteFailed {
            account: account.unwrap_or_default(),
            error: keychain(),
        },
    };
    core().report(outcome, now_ms).into()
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
    AppActivated,
    AppDeactivated,
}

/// 宿主原样转交系统事件；是否锁定由 Rust 判定。
#[flutter_rust_bridge::frb(sync)]
pub fn report_system_event(event: SystemEventView) -> ReplyView {
    use keelune_core::SystemEvent as E;
    core()
        .system_event(match event {
            SystemEventView::ScreenLocked => E::ScreenLocked,
            SystemEventView::WillSleep => E::WillSleep,
            SystemEventView::AppActivated => E::AppActivated,
            SystemEventView::AppDeactivated => E::AppDeactivated,
        })
        .into()
}

#[flutter_rust_bridge::frb(sync)]
pub fn claim_export_bytes(token: u64) -> Option<Vec<u8>> {
    core()
        .claim_export_bytes(token)
        .map(|mut bytes| std::mem::take(&mut *bytes))
}

#[flutter_rust_bridge::frb(sync)]
pub fn claim_export_publication(token: u64) -> bool {
    core().claim_export_publication(token)
}

#[flutter_rust_bridge::frb(sync)]
pub fn claim_open_url(token: u64) -> Option<String> {
    core()
        .claim_open_url(token)
        .map(|url| url.as_str().to_owned())
}

#[flutter_rust_bridge::frb(sync)]
pub fn claim_clipboard(token: u64) -> Option<String> {
    core()
        .claim_clipboard(token)
        .map(|text| text.as_str().to_owned())
}
