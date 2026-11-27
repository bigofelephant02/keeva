//! 会话接口：解锁、锁定、平台结果回传、用户活动、状态。
//! 只暴露 facade 自有的视图类型；core 与 keepass 类型不出现在签名中。

use std::sync::OnceLock;

use keelune_core::{
    Core, Effect, Event, FileError, OpenError, Outcome, ReadError, Reply, Zeroizing,
};

pub(crate) fn core() -> &'static Core {
    static CORE: OnceLock<Core> = OnceLock::new();
    CORE.get_or_init(Core::new)
}

/// 打开或解锁失败的分类。UI 按它选择文案。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OpenErrorView {
    TooLarge,
    PasswordTooLong,
    NotKdbx,
    UnsupportedVersion,
    ResourceLimit,
    /// 密码错误，或文件已损坏。KDBX 无法区分两者。
    WrongPassword,
    Corrupted,
    NotFound,
    PermissionDenied,
    Io,
    StaleSession,
    Busy,
    /// id 不存在或在回收站中。
    NoSuchItem,
    /// 新建时主密码为空。
    EmptyPassword,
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
            },
            OpenError::NotFound => Self::NotFound,
            OpenError::PermissionDenied => Self::PermissionDenied,
            OpenError::Io => Self::Io,
            OpenError::StaleSession => Self::StaleSession,
            OpenError::Busy => Self::Busy,
            OpenError::NoSuchItem => Self::NoSuchItem,
            OpenError::EmptyPassword => Self::EmptyPassword,
            #[allow(unreachable_patterns)]
            _ => Self::Io,
        }
    }
}

/// 宿主要执行的单项平台操作。token 原样带回，不比较。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum EffectKind {
    ReadFile,
    ClipboardWrite,
    ClipboardClearIfOwner,
    WakeAt,
    ReleaseReference,
    /// 原子替换写入：用 reference/bytes/token。
    WriteFile,
    /// 在系统文件管理器中显示：用 reference。
    RevealInFileManager,
}

/// 字段按 kind 取用：ReadFile 用 reference/token，ReleaseReference 用 reference，ClipboardWrite 用 text/token，
/// ClipboardClearIfOwner 用 owner，WakeAt 用 at_ms。
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct EffectView {
    pub kind: Option<EffectKind>,
    pub reference: String,
    pub text: String,
    pub owner: String,
    pub token: u64,
    pub at_ms: u64,
    /// 仅 WriteFile 有值。
    pub bytes: Vec<u8>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum EventKind {
    Unlocked,
    UnlockFailed,
    Locked,
    ClipboardCleared,
    Inspected,
    InspectFailed,
    RecentSaveFailed,
    Created,
    CreateFailed,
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
    /// 仅 UnlockFailed、InspectFailed 有值。
    pub error: Option<OpenErrorView>,
    /// 仅 Inspected 有值：KDBX 4 次版本号。
    pub kdbx_minor: Option<u16>,
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct ReplyView {
    pub effects: Vec<EffectView>,
    pub events: Vec<EventView>,
}

impl From<Reply> for ReplyView {
    fn from(r: Reply) -> Self {
        Self {
            effects: r
                .effects
                .into_iter()
                .map(|e| match e {
                    Effect::ReadFile { reference, token } => EffectView {
                        kind: Some(EffectKind::ReadFile),
                        reference,
                        token,
                        ..Default::default()
                    },
                    // 文本跨 FFI 后由宿主写入剪贴板；Rust 侧副本随 Zeroizing 释放清零。
                    Effect::ClipboardWrite { text, token } => EffectView {
                        kind: Some(EffectKind::ClipboardWrite),
                        text: text.as_str().to_owned(),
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
                })
                .collect(),
            events: r
                .events
                .into_iter()
                .map(|e| {
                    let lock_reason = match e {
                        Event::Locked(r) => Some(r.into()),
                        _ => None,
                    };
                    let (kind, error, kdbx_minor) = match e {
                        Event::Unlocked => (EventKind::Unlocked, None, None),
                        Event::UnlockFailed(e) => (EventKind::UnlockFailed, Some(e.into()), None),
                        Event::Locked(_) => (EventKind::Locked, None, None),
                        Event::ClipboardCleared => (EventKind::ClipboardCleared, None, None),
                        Event::Inspected(m) => (EventKind::Inspected, None, Some(m)),
                        Event::InspectFailed(e) => (EventKind::InspectFailed, Some(e.into()), None),
                        Event::RecentSaveFailed => (EventKind::RecentSaveFailed, None, None),
                        Event::Created => (EventKind::Created, None, None),
                        Event::CreateFailed(e) => (EventKind::CreateFailed, Some(e.into()), None),
                    };
                    EventView {
                        kind,
                        lock_reason,
                        error,
                        kdbx_minor,
                    }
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
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OutcomeKind {
    FileRead,
    FileFailed,
    ClipboardWritten,
    Woke,
    FileWritten,
    FileWriteFailed,
}

/// 宿主交回的平台结果。字段按 kind 取用：FileRead 用 token/bytes，
/// FileFailed 用 token/error，ClipboardWritten 用 token/owner。
pub struct OutcomeView {
    pub kind: OutcomeKind,
    pub token: u64,
    pub bytes: Vec<u8>,
    pub error: Option<FileErrorView>,
    pub owner: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SessionStatusView {
    pub reference: String,
    pub unlocked: bool,
    pub unlocking: bool,
    pub lock_at_ms: Option<u64>,
}

/// 设置自动锁定与剪贴板清除时长（毫秒）。
#[flutter_rust_bridge::frb(sync)]
pub fn configure(idle_ms: u64, clipboard_ms: u64) {
    core().configure(idle_ms, clipboard_ms);
}

/// 开始解锁。返回 ReadFile 效果；结果经 report_effect 交回。
#[flutter_rust_bridge::frb(sync)]
pub fn unlock(reference: String, secret: String) -> Result<ReplyView, OpenErrorView> {
    let secret = zeroize::Zeroizing::new(secret);
    core()
        .unlock(&reference, &secret)
        .map(Into::into)
        .map_err(Into::into)
}

#[flutter_rust_bridge::frb(sync)]
pub fn lock() -> ReplyView {
    core().lock().into()
}

fn file_error(error: Option<FileErrorView>) -> FileError {
    match error.unwrap_or(FileErrorView::Io) {
        FileErrorView::NotFound => FileError::NotFound,
        FileErrorView::PermissionDenied => FileError::PermissionDenied,
        // 超限由平台先判定；core 只区分可重试的 I/O 失败。
        FileErrorView::Io | FileErrorView::TooLarge => FileError::Io,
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

/// 宿主把平台结果原样交回。KDF 在这里计算，所以不是 sync。
pub fn report_effect(outcome: OutcomeView, now_ms: u64) -> ReplyView {
    let OutcomeView {
        kind,
        token,
        bytes,
        error,
        owner,
    } = outcome;
    let outcome = match kind {
        OutcomeKind::FileRead => Outcome::FileRead {
            token,
            result: Ok(bytes),
        },
        OutcomeKind::FileFailed => Outcome::FileRead {
            token,
            result: Err(file_error(error)),
        },
        OutcomeKind::ClipboardWritten => Outcome::ClipboardWritten { token, owner },
        OutcomeKind::FileWritten => Outcome::FileWritten {
            token,
            result: Ok(()),
        },
        OutcomeKind::FileWriteFailed => Outcome::FileWritten {
            token,
            result: Err(file_error(error)),
        },
        OutcomeKind::Woke => Outcome::Woke,
    };
    core().report(outcome, now_ms).into()
}

#[flutter_rust_bridge::frb(sync)]
pub fn report_activity(now_ms: u64) -> ReplyView {
    core().activity(now_ms).into()
}

#[flutter_rust_bridge::frb(sync)]
pub fn session_status() -> Option<SessionStatusView> {
    core().status().map(|s| SessionStatusView {
        reference: s.reference,
        unlocked: s.unlocked,
        unlocking: s.unlocking,
        lock_at_ms: s.lock_at_ms,
    })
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

/// 设置锁屏、睡眠时是否锁定。
#[flutter_rust_bridge::frb(sync)]
pub fn set_lock_on_system(enabled: bool) {
    core().set_lock_on_system(enabled);
}
