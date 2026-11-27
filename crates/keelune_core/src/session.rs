//! 会话生命周期：解锁、锁定、epoch 撤销、空闲自动锁定、剪贴板清除计划。
//! 平台操作以效果指令返回；宿主执行后经 [`Core::report`] 原样交回结果与 token。
//! 时间由调用方传入（毫秒），Rust 决定截止时间，平台不比较 token。

use std::path::{Path, PathBuf};
use std::sync::{Mutex, OnceLock};

use keepass::Database;
use zeroize::Zeroizing;

use crate::kdbx::{self, ReadError};
use crate::recent::{RecentVault, RecentVaults};

fn file_error(e: FileError) -> OpenError {
    match e {
        FileError::NotFound => OpenError::NotFound,
        FileError::PermissionDenied => OpenError::PermissionDenied,
        FileError::Io => OpenError::Io,
    }
}

/// 重试最近条目失败时记录的原因。文件访问类错误各自保留，其余归为无法读取。
fn unavailable_reason(e: OpenError) -> crate::UnavailableReason {
    match e {
        OpenError::NotFound => crate::UnavailableReason::NotFound,
        OpenError::PermissionDenied => crate::UnavailableReason::PermissionDenied,
        _ => crate::UnavailableReason::Unreadable,
    }
}

/// 空闲自动锁定的默认时长。
pub const DEFAULT_IDLE_MS: u64 = 5 * 60 * 1000;
/// 剪贴板清除的默认时长。
pub const DEFAULT_CLIPBOARD_MS: u64 = 30 * 1000;

/// 不透明 token。平台与 UI 只原样带回。
pub type Token = u64;

/// Rust 请求宿主执行的单项平台操作。
#[derive(Debug, PartialEq, Eq)]
pub enum Effect {
    /// 读取文件引用的全部字节。
    ReadFile { reference: String, token: Token },
    /// 写入剪贴板；宿主返回系统的所有权标识。
    ClipboardWrite {
        text: Zeroizing<String>,
        token: Token,
    },
    /// 仅当剪贴板仍属于 `owner` 时清除。
    ClipboardClearIfOwner { owner: String },
    /// 在该时刻调用 `report(Outcome::Woke)`。
    WakeAt { at_ms: u64 },
    /// 在系统文件管理器中显示并选中文件；无回执。
    RevealInFileManager { reference: String },
    /// 释放平台签发的文件引用；无回执。
    ReleaseReference { reference: String },
    /// 原子替换写入文件引用（平台 atomicReplace）。
    WriteFile {
        reference: String,
        bytes: Zeroizing<Vec<u8>>,
        token: Token,
    },
}

/// 宿主交回的平台结果。
#[derive(Debug)]
pub enum Outcome {
    FileRead {
        token: Token,
        result: Result<Vec<u8>, FileError>,
    },
    ClipboardWritten {
        token: Token,
        owner: Option<String>,
    },
    FileWritten {
        token: Token,
        result: Result<(), FileError>,
    },
    Woke,
}

/// 平台上报的系统事件。是否锁定由 Rust 按设置判定。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SystemEvent {
    ScreenLocked,
    WillSleep,
    AppActivated,
    AppDeactivated,
}

/// 平台读文件的结构化失败。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FileError {
    NotFound,
    PermissionDenied,
    Io,
}

/// 打开或解锁失败的分类，UI 据此选择文案。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OpenError {
    Read(ReadError),
    NotFound,
    PermissionDenied,
    Io,
    /// 已锁定或已切换，请求的会话不存在。
    StaleSession,
    /// 已有解锁进行中。
    Busy,
    /// 条目、分组或字段不存在。
    NoSuchItem,
    /// 新建时主密码为空。
    EmptyPassword,
}

/// 锁定的原因（解锁页据此显示提示，如「闲置后已自动锁定」）。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LockReason {
    Manual,
    Idle,
    ScreenLocked,
    Sleep,
    /// 解锁另一个库前先锁定当前库。
    Switched,
}

/// 状态变化通知，UI 据此刷新。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Event {
    Unlocked,
    UnlockFailed(OpenError),
    Locked(LockReason),
    ClipboardCleared,
    /// 文件通过格式头检查，已进入最近列表。值为 KDBX 4 次版本号。
    Inspected(u16),
    InspectFailed(OpenError),
    /// 最近列表写盘失败；内存列表已更新，下次写盘补上。
    RecentSaveFailed,
    /// 新建的库已写盘并读回校验，已进入最近列表。
    Created,
    CreateFailed(OpenError),
}

/// 一次调用的结果：要执行的效果与发生的事件。
#[derive(Debug, Default, PartialEq, Eq)]
pub struct Reply {
    pub effects: Vec<Effect>,
    pub events: Vec<Event>,
}

/// 会话状态快照，不含秘密。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SessionStatus {
    pub reference: String,
    pub unlocked: bool,
    pub unlocking: bool,
    pub lock_at_ms: Option<u64>,
}

struct PendingUnlock {
    token: Token,
    epoch: u64,
    password: Zeroizing<String>,
}

struct PendingInspect {
    token: Token,
    reference: String,
    path: String,
    writable: bool,
    /// 重试最近列表里已有的条目：失败时保留记录并标为不可用（§2.3）。
    retry: bool,
}

/// 新建：写盘后读回校验，两步都成功才进入最近列表（§2.1）。
struct PendingCreate {
    token: Token,
    reference: String,
    path: String,
    name: String,
    password: Zeroizing<String>,
    written: bool,
}

struct Clip {
    token: Token,
    owner: Option<String>,
    clear_at_ms: u64,
}

struct Unlocked {
    database: Database,
    lock_at_ms: u64,
}

#[derive(Default)]
struct State {
    epoch: u64,
    next_token: Token,
    reference: Option<String>,
    pending: Option<PendingUnlock>,
    inspect: Option<PendingInspect>,
    create: Option<PendingCreate>,
    unlocked: Option<Unlocked>,
    clip: Option<Clip>,
    idle_ms: u64,
    clipboard_ms: u64,
    /// 锁屏或睡眠时锁定（应用设置，默认开启）。
    lock_on_system: bool,
}

impl State {
    fn token(&mut self) -> Token {
        self.next_token += 1;
        self.next_token
    }

    fn wake(&self) -> Option<Effect> {
        let lock = self.unlocked.as_ref().map(|u| u.lock_at_ms);
        let clear = self
            .clip
            .as_ref()
            .filter(|c| c.owner.is_some())
            .map(|c| c.clear_at_ms);
        lock.into_iter()
            .chain(clear)
            .min()
            .map(|at_ms| Effect::WakeAt { at_ms })
    }

    fn lock(&mut self, reply: &mut Reply, reason: LockReason) {
        self.epoch += 1;
        self.pending = None;
        let was_unlocked = self.unlocked.take().is_some();
        if let Some(clip) = self.clip.take()
            && let Some(owner) = clip.owner
        {
            reply.effects.push(Effect::ClipboardClearIfOwner { owner });
        }
        if was_unlocked {
            reply.events.push(Event::Locked(reason));
        }
    }
}

/// 单库会话主机。所有方法线程安全。
pub struct Core {
    state: Mutex<State>,
    recent: OnceLock<RecentVaults>,
}

impl Default for Core {
    fn default() -> Self {
        Self::new()
    }
}

impl Core {
    pub fn new() -> Self {
        Self {
            state: Mutex::new(State {
                idle_ms: DEFAULT_IDLE_MS,
                clipboard_ms: DEFAULT_CLIPBOARD_MS,
                lock_on_system: true,
                ..State::default()
            }),
            recent: OnceLock::new(),
        }
    }

    /// 加载应用数据目录中的最近列表。返回 true 表示文件损坏、已按空列表处理。
    /// 只第一次调用生效。
    pub fn init(&self, app_data_dir: PathBuf) -> bool {
        if self.recent.get().is_some() {
            return false;
        }
        let (recent, corrupted) = RecentVaults::load(app_data_dir);
        self.recent.set(recent).is_ok() && corrupted
    }

    /// 最近列表，最新在前。未初始化时为空。
    pub fn recent_vaults(&self) -> Vec<RecentVault> {
        self.recent
            .get()
            .map(RecentVaults::list)
            .unwrap_or_default()
    }

    /// 启动时预选的库引用；关闭恢复或列表为空时为 None。
    pub fn startup_selection(&self) -> Option<String> {
        self.recent.get().and_then(RecentVaults::startup_selection)
    }

    /// 启动恢复（§2.3）：对预选的库真正读一次文件并检查格式头。
    /// 没有预选（列表为空或已关闭恢复）时不做任何事。失败时记录保留并标为不可用。
    pub fn restore_startup(&self) -> Reply {
        match self.startup_selection() {
            Some(reference) => self.retry_recent(&reference),
            None => Reply::default(),
        }
    }

    pub fn restore_last(&self) -> bool {
        self.recent.get().is_none_or(RecentVaults::restore_last)
    }

    /// 设置启动恢复。写盘失败时发出 RecentSaveFailed。
    pub fn set_restore_last(&self, on: bool) -> Reply {
        let mut reply = Reply::default();
        if let Some(recent) = self.recent.get()
            && recent.set_restore_last(on).is_err()
        {
            reply.events.push(Event::RecentSaveFailed);
        }
        reply
    }

    /// 从最近列表删除，并释放其文件引用（当前会话使用中的除外）。
    /// 在系统文件管理器中显示最近列表中的库文件。不在列表中时不做任何事。
    pub fn reveal_recent(&self, reference: &str) -> Reply {
        let mut reply = Reply::default();
        if self.is_recent(reference) {
            reply.effects.push(Effect::RevealInFileManager {
                reference: reference.to_owned(),
            });
        }
        reply
    }

    pub fn forget_recent(&self, reference: &str) -> Reply {
        let mut reply = Reply::default();
        let Some(recent) = self.recent.get() else {
            return reply;
        };
        match recent.forget(reference) {
            Ok(false) => return reply,
            Ok(true) => {}
            Err(_) => reply.events.push(Event::RecentSaveFailed),
        }
        self.release_unused(vec![reference.to_owned()], &mut reply);
        reply
    }

    /// 检查刚选中的文件：请求读文件，结果经 report 交回后检查格式头。
    /// 通过则进入最近列表；失败则释放引用。替换未完成的检查。
    pub fn inspect_file(&self, reference: &str, path: &str) -> Reply {
        self.inspect_file_with(reference, path, true)
    }

    /// 该库是否已配置快速解锁（§2.5）。UI 只在为 true 时显示快速解锁按钮。
    /// TODO(§2.5)：新代码尚无 Keychain/Touch ID 平台能力，也没有写入路径，始终为 false。
    pub fn quick_unlock_configured(&self, _reference: &str) -> bool {
        false
    }

    /// 重试最近列表中的条目（§2.3「允许重试」）：用记录的路径与只读事实重新检查。
    /// 记录不存在时不做任何事。
    pub fn retry_recent(&self, reference: &str) -> Reply {
        let Some(v) = self
            .recent_vaults()
            .into_iter()
            .find(|v| v.reference == reference)
        else {
            return Reply::default();
        };
        let path = Path::new(&v.directory).join(&v.file_name);
        let reply = self.inspect_file_with(reference, &path.to_string_lossy(), !v.read_only);
        self.with(|s| {
            if let Some(p) = s.inspect.as_mut() {
                p.retry = true;
            }
        });
        reply
    }

    /// `writable` 是平台选文件时报告的事实；不可写的库标为只读，仍可解锁。
    pub fn inspect_file_with(&self, reference: &str, path: &str, writable: bool) -> Reply {
        let mut reply = Reply::default();
        let old = self.with(|s| {
            let token = s.token();
            let old = s.inspect.replace(PendingInspect {
                token,
                reference: reference.to_owned(),
                path: path.to_owned(),
                writable,
                retry: false,
            });
            reply.effects.push(Effect::ReadFile {
                reference: reference.to_owned(),
                token,
            });
            old
        });
        if let Some(old) = old
            && old.reference != reference
            && !self.is_recent(&old.reference)
        {
            self.release_unused(vec![old.reference], &mut reply);
        }
        reply
    }

    fn is_recent(&self, reference: &str) -> bool {
        self.recent
            .get()
            .is_some_and(|r| r.list().iter().any(|v| v.reference == reference))
    }

    /// 新建密码库。`reference` 是平台 pickSaveFile 签发的引用，`path` 用于显示。
    /// 返回 WriteFile 效果；写盘与读回都成功后发出 Created。
    pub fn create_vault(&self, reference: &str, path: &str, name: &str, password: &str) -> Reply {
        self.create_vault_with(reference, path, name, password, kdbx::default_kdf())
    }

    pub(crate) fn create_vault_with(
        &self,
        reference: &str,
        path: &str,
        name: &str,
        password: &str,
        kdf: keepass::config::KdfConfig,
    ) -> Reply {
        let mut reply = Reply::default();
        let bytes = match kdbx::create_with(name, password, kdf) {
            Ok(bytes) => Zeroizing::new(bytes),
            Err(e) => {
                reply.events.push(Event::CreateFailed(match e {
                    kdbx::CreateError::EmptyPassword => OpenError::EmptyPassword,
                    kdbx::CreateError::PasswordTooLong => {
                        OpenError::Read(ReadError::PasswordTooLong)
                    }
                    kdbx::CreateError::Encode => OpenError::Io,
                }));
                return reply;
            }
        };
        self.with(|s| {
            let token = s.token();
            reply.effects.push(Effect::WriteFile {
                reference: reference.to_owned(),
                bytes,
                token,
            });
            s.create = Some(PendingCreate {
                token,
                reference: reference.to_owned(),
                path: path.to_owned(),
                name: name.trim().to_owned(),
                password: Zeroizing::new(password.to_owned()),
                written: false,
            });
        });
        reply
    }

    fn finish_write(&self, token: Token, result: Result<(), FileError>) -> Reply {
        let mut reply = Reply::default();
        self.with(|s| {
            if !s
                .create
                .as_ref()
                .is_some_and(|p| p.token == token && !p.written)
            {
                return;
            }
            match result {
                Ok(()) => {
                    let token = s.token();
                    let p = s.create.as_mut().expect("checked above");
                    p.written = true;
                    p.token = token;
                    reply.effects.push(Effect::ReadFile {
                        reference: p.reference.clone(),
                        token,
                    });
                }
                Err(e) => {
                    s.create = None;
                    reply.events.push(Event::CreateFailed(file_error(e)));
                }
            }
        });
        reply
    }

    fn finish_create(
        &self,
        p: PendingCreate,
        result: Result<Vec<u8>, FileError>,
        now_ms: u64,
    ) -> Reply {
        let mut reply = Reply::default();
        let checked = result.map_err(file_error).and_then(|bytes| {
            let minor = kdbx::inspect_header(&bytes).map_err(OpenError::Read)?;
            kdbx::read(&bytes, &p.password).map_err(OpenError::Read)?;
            Ok((minor, kdbx::inspect_kdf(&bytes).ok()))
        });
        match checked {
            Ok((minor, kdf)) => {
                reply.events.push(Event::Created);
                if let Some(recent) = self.recent.get() {
                    let path = Path::new(&p.path);
                    let entry = RecentVault {
                        reference: p.reference,
                        display_name: (!p.name.is_empty()).then_some(p.name),
                        file_name: path
                            .file_name()
                            .map(|n| n.to_string_lossy().into_owned())
                            .unwrap_or_default(),
                        directory: path
                            .parent()
                            .map(|d| d.to_string_lossy().into_owned())
                            .unwrap_or_default(),
                        kdbx_minor: Some(minor),
                        kdf,
                        unavailable: false,
                        unavailable_reason: None,
                        last_opened_ms: Some(now_ms),
                        read_only: false,
                    };
                    match recent.record(entry) {
                        Ok(evicted) => self.release_unused(evicted, &mut reply),
                        Err(_) => reply.events.push(Event::RecentSaveFailed),
                    }
                }
            }
            Err(e) => reply.events.push(Event::CreateFailed(e)),
        }
        reply
    }

    fn finish_inspect(
        &self,
        p: PendingInspect,
        result: Result<Vec<u8>, FileError>,
        now_ms: u64,
    ) -> Reply {
        let mut reply = Reply::default();
        let checked = result.map_err(file_error).and_then(|bytes| {
            let minor = kdbx::inspect_header(&bytes).map_err(OpenError::Read)?;
            Ok((minor, kdbx::inspect_kdf(&bytes).ok()))
        });
        match checked {
            Ok((minor, kdf)) => {
                reply.events.push(Event::Inspected(minor));
                if let Some(recent) = self.recent.get() {
                    let path = Path::new(&p.path);
                    let entry = RecentVault {
                        reference: p.reference,
                        display_name: None,
                        file_name: path
                            .file_name()
                            .map(|n| n.to_string_lossy().into_owned())
                            .unwrap_or_default(),
                        directory: path
                            .parent()
                            .map(|d| d.to_string_lossy().into_owned())
                            .unwrap_or_default(),
                        kdbx_minor: Some(minor),
                        kdf,
                        unavailable: false,
                        unavailable_reason: None,
                        last_opened_ms: Some(now_ms),
                        read_only: !p.writable,
                    };
                    match recent.record(entry) {
                        Ok(evicted) => self.release_unused(evicted, &mut reply),
                        Err(_) => reply.events.push(Event::RecentSaveFailed),
                    }
                }
            }
            Err(e) => {
                reply.events.push(Event::InspectFailed(e));
                if p.retry {
                    self.mark_recent(&p.reference, Some(unavailable_reason(e)), &mut reply);
                } else if !self.is_recent(&p.reference) {
                    self.release_unused(vec![p.reference], &mut reply);
                }
            }
        }
        reply
    }

    /// 释放不再使用的引用；当前会话的引用保留。
    fn release_unused(&self, references: Vec<String>, reply: &mut Reply) {
        let current = self.with(|s| s.reference.clone());
        for reference in references {
            if current.as_deref() != Some(reference.as_str()) {
                reply.effects.push(Effect::ReleaseReference { reference });
            }
        }
    }

    fn mark_recent(
        &self,
        reference: &str,
        reason: Option<crate::UnavailableReason>,
        reply: &mut Reply,
    ) {
        if let Some(recent) = self.recent.get()
            && recent.mark_unavailable(reference, reason).is_err()
        {
            reply.events.push(Event::RecentSaveFailed);
        }
    }

    fn with<T>(&self, f: impl FnOnce(&mut State) -> T) -> T {
        let mut state = self.state.lock().unwrap_or_else(|e| e.into_inner());
        f(&mut state)
    }

    /// 设置自动锁定与剪贴板清除时长。
    /// 设置锁屏、睡眠时是否锁定。
    pub fn set_lock_on_system(&self, enabled: bool) {
        self.with(|s| s.lock_on_system = enabled);
    }

    /// 平台上报系统事件。锁屏、睡眠按设置锁定；激活与失活不改变会话。
    pub fn system_event(&self, event: SystemEvent) -> Reply {
        self.with(|s| {
            let mut reply = Reply::default();
            let locks = matches!(event, SystemEvent::ScreenLocked | SystemEvent::WillSleep);
            if locks && s.lock_on_system {
                let reason = match event {
                    SystemEvent::WillSleep => LockReason::Sleep,
                    _ => LockReason::ScreenLocked,
                };
                s.lock(&mut reply, reason);
            }
            reply
        })
    }

    pub fn configure(&self, idle_ms: u64, clipboard_ms: u64) {
        self.with(|s| {
            s.idle_ms = idle_ms.max(1);
            s.clipboard_ms = clipboard_ms.max(1);
        });
    }

    /// 开始解锁：锁定当前库，请求宿主读文件。
    pub fn unlock(&self, reference: &str, password: &str) -> Result<Reply, OpenError> {
        if password.len() > kdbx::MAX_PASSWORD_BYTES {
            return Err(OpenError::Read(ReadError::PasswordTooLong));
        }
        self.with(|s| {
            if s.pending.is_some() {
                return Err(OpenError::Busy);
            }
            let mut reply = Reply::default();
            s.lock(&mut reply, LockReason::Switched);
            let token = s.token();
            s.reference = Some(reference.to_owned());
            s.pending = Some(PendingUnlock {
                token,
                epoch: s.epoch,
                password: Zeroizing::new(password.to_owned()),
            });
            reply.effects.push(Effect::ReadFile {
                reference: reference.to_owned(),
                token,
            });
            Ok(reply)
        })
    }

    /// 手动锁定：清空秘密，epoch 加 1，在途结果作废。
    pub fn lock(&self) -> Reply {
        self.with(|s| {
            let mut reply = Reply::default();
            s.lock(&mut reply, LockReason::Manual);
            reply
        })
    }

    /// 用户活动：延后空闲截止时间。
    pub fn activity(&self, now_ms: u64) -> Reply {
        self.with(|s| {
            let idle = s.idle_ms;
            if let Some(u) = s.unlocked.as_mut() {
                u.lock_at_ms = now_ms.saturating_add(idle);
            }
            Reply {
                effects: s.wake().into_iter().collect(),
                events: vec![],
            }
        })
    }

    pub fn status(&self) -> Option<SessionStatus> {
        self.with(|s| {
            s.reference.clone().map(|reference| SessionStatus {
                reference,
                unlocked: s.unlocked.is_some(),
                unlocking: s.pending.is_some(),
                lock_at_ms: s.unlocked.as_ref().map(|u| u.lock_at_ms),
            })
        })
    }

    /// 宿主交回平台结果。过期 token 的结果被丢弃。
    pub fn report(&self, outcome: Outcome, now_ms: u64) -> Reply {
        let mut reply = Reply::default();
        match outcome {
            Outcome::FileWritten { token, result } => {
                return self.finish_write(token, result);
            }
            Outcome::FileRead { token, result } => {
                let create = self.with(|s| match &s.create {
                    Some(p) if p.token == token && p.written => s.create.take(),
                    _ => None,
                });
                if let Some(p) = create {
                    return self.finish_create(p, result, now_ms);
                }
                let inspect = self.with(|s| match &s.inspect {
                    Some(p) if p.token == token => s.inspect.take(),
                    _ => None,
                });
                if let Some(p) = inspect {
                    return self.finish_inspect(p, result, now_ms);
                }
                let pending = self.with(|s| match &s.pending {
                    Some(p) if p.token == token && p.epoch == s.epoch => s.pending.take(),
                    _ => None,
                });
                let Some(pending) = pending else {
                    return reply;
                };
                // KDF 在锁外计算，lock() 不被阻塞。
                let decoded = result.map_err(file_error).and_then(|bytes| {
                    kdbx::read(&bytes, &pending.password).map_err(OpenError::Read)
                });
                let reference = self.with(|s| {
                    if s.epoch != pending.epoch {
                        return None; // 解码期间被锁定或切换。
                    }
                    match decoded {
                        Ok(database) => {
                            let lock_at_ms = now_ms.saturating_add(s.idle_ms);
                            s.unlocked = Some(Unlocked {
                                database,
                                lock_at_ms,
                            });
                            reply.events.push(Event::Unlocked);
                        }
                        Err(e) => reply.events.push(Event::UnlockFailed(e)),
                    }
                    reply.effects.extend(s.wake());
                    s.reference.clone()
                });
                // 文件访问失效时标记不可用，保留记录供重试；成功读到则清除标记。
                if let Some(reference) = reference {
                    let reason = reply.events.iter().find_map(|e| match e {
                        Event::UnlockFailed(
                            e @ (OpenError::NotFound | OpenError::PermissionDenied),
                        ) => Some(unavailable_reason(*e)),
                        _ => None,
                    });
                    self.mark_recent(&reference, reason, &mut reply);
                }
            }
            Outcome::ClipboardWritten { token, owner } => self.with(|s| {
                let clipboard_ms = s.clipboard_ms;
                let unlocked = s.unlocked.is_some();
                match s.clip.as_mut() {
                    Some(c) if c.token == token && unlocked => {
                        c.owner = owner;
                        c.clear_at_ms = now_ms.saturating_add(clipboard_ms);
                    }
                    // 锁定或被新复制替换后才回来的写入：立即清除。
                    _ => {
                        if let Some(owner) = owner {
                            reply.effects.push(Effect::ClipboardClearIfOwner { owner });
                        }
                    }
                }
                reply.effects.extend(s.wake());
            }),
            Outcome::Woke => self.with(|s| {
                if s.unlocked.as_ref().is_some_and(|u| now_ms >= u.lock_at_ms) {
                    s.lock(&mut reply, LockReason::Idle);
                }
                if s.clip
                    .as_ref()
                    .is_some_and(|c| c.owner.is_some() && now_ms >= c.clear_at_ms)
                    && let Some(owner) = s.clip.take().and_then(|c| c.owner)
                {
                    reply.effects.push(Effect::ClipboardClearIfOwner { owner });
                    reply.events.push(Event::ClipboardCleared);
                }
                reply.effects.extend(s.wake());
            }),
        }
        reply
    }

    /// 已解锁时读取模型。
    pub fn with_database<T>(&self, f: impl FnOnce(&Database) -> T) -> Result<T, OpenError> {
        self.with(|s| {
            s.unlocked
                .as_ref()
                .map(|u| f(&u.database))
                .ok_or(OpenError::StaleSession)
        })
    }

    /// 请求写入敏感文本到剪贴板，替换之前的复制。
    pub fn copy_text(&self, text: Zeroizing<String>) -> Result<Reply, OpenError> {
        self.with(|s| {
            if s.unlocked.is_none() {
                return Err(OpenError::StaleSession);
            }
            let token = s.token();
            let mut effects = vec![];
            if let Some(owner) = s.clip.take().and_then(|c| c.owner) {
                effects.push(Effect::ClipboardClearIfOwner { owner });
            }
            s.clip = Some(Clip {
                token,
                owner: None,
                clear_at_ms: u64::MAX,
            });
            effects.push(Effect::ClipboardWrite { text, token });
            Ok(Reply {
                effects,
                events: vec![],
            })
        })
    }
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use keepass::{DatabaseKey, config::KdfConfig};

    pub(crate) const PASSWORD: &str = "synthetic-fixture-only";

    pub(crate) fn fixture() -> Vec<u8> {
        let mut database = Database::new();
        database.config.kdf_config = KdfConfig::Aes { rounds: 10 };
        {
            let mut root = database.root_mut();
            let mut entry = root.add_entry();
            entry.set_unprotected(keepass::db::fields::TITLE, "Synthetic mail");
            entry.set_protected(keepass::db::fields::PASSWORD, "SYNTHETIC_SENTINEL");
        }
        let mut out = vec![];
        database
            .save(&mut out, DatabaseKey::new().with_password(PASSWORD))
            .unwrap();
        out
    }

    fn written(reply: &Reply) -> (Token, Vec<u8>) {
        match reply.effects.last() {
            Some(Effect::WriteFile { token, bytes, .. }) => (*token, bytes.to_vec()),
            other => panic!("expected WriteFile, got {other:?}"),
        }
    }

    fn cheap_kdf() -> KdfConfig {
        KdfConfig::Aes { rounds: 10 }
    }

    #[test]
    fn restore_startup_reads_preselected_file_and_reports() {
        let dir = crate::recent::tests::temp_dir();
        let core = Core::new();
        core.init(dir.clone());
        // 空列表：没有预选，不读文件。
        assert!(core.restore_startup().effects.is_empty());
        let token = read_token(&core.inspect_file("a", "/s/A.kdbx"));
        core.report(
            Outcome::FileRead {
                token,
                result: Ok(fixture()),
            },
            0,
        );
        // 有预选：真正读一次文件，失败时标不可用。
        let token = read_token(&core.restore_startup());
        let reply = core.report(
            Outcome::FileRead {
                token,
                result: Err(FileError::NotFound),
            },
            0,
        );
        assert!(
            reply
                .events
                .contains(&Event::InspectFailed(OpenError::NotFound))
        );
        assert!(core.recent_vaults()[0].unavailable);
        // 关闭启动恢复：不读文件。
        core.set_restore_last(false);
        assert!(core.restore_startup().effects.is_empty());
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn quick_unlock_is_not_configured_without_keychain_capability() {
        let dir = crate::recent::tests::temp_dir();
        let core = Core::new();
        core.init(dir.clone());
        let token = read_token(&core.inspect_file("a", "/s/A.kdbx"));
        core.report(
            Outcome::FileRead {
                token,
                result: Ok(fixture()),
            },
            0,
        );
        assert!(!core.quick_unlock_configured("a"));
        assert!(!core.quick_unlock_configured("missing"));
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn retry_recent_rechecks_and_updates_unavailable() {
        let dir = crate::recent::tests::temp_dir();
        let core = Core::new();
        core.init(dir.clone());
        let token = read_token(&core.inspect_file_with("ro", "/s/Ro.kdbx", false));
        core.report(
            Outcome::FileRead {
                token,
                result: Ok(fixture()),
            },
            0,
        );
        // 文件丢失：保留记录，标为不可用。
        let token = read_token(&core.retry_recent("ro"));
        let reply = core.report(
            Outcome::FileRead {
                token,
                result: Err(FileError::NotFound),
            },
            0,
        );
        assert!(
            reply
                .events
                .contains(&Event::InspectFailed(OpenError::NotFound))
        );
        let recent = core.recent_vaults();
        assert_eq!(recent.len(), 1);
        assert!(recent[0].unavailable);
        // 再试成功：清除不可用，保留只读与位置。
        let token = read_token(&core.retry_recent("ro"));
        core.report(
            Outcome::FileRead {
                token,
                result: Ok(fixture()),
            },
            0,
        );
        let recent = core.recent_vaults();
        assert!(!recent[0].unavailable);
        assert!(recent[0].read_only);
        assert_eq!(recent[0].file_name, "Ro.kdbx");
        assert!(core.retry_recent("missing").effects.is_empty());
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn inspect_records_read_only_from_platform_fact() {
        let dir = crate::recent::tests::temp_dir();
        let core = Core::new();
        core.init(dir.clone());
        let token = read_token(&core.inspect_file_with("ro", "/s/Ro.kdbx", false));
        core.report(
            Outcome::FileRead {
                token,
                result: Ok(fixture()),
            },
            0,
        );
        let token = read_token(&core.inspect_file_with("rw", "/s/Rw.kdbx", true));
        core.report(
            Outcome::FileRead {
                token,
                result: Ok(fixture()),
            },
            0,
        );
        let recent = core.recent_vaults();
        assert_eq!(recent[0].reference, "rw");
        assert!(!recent[0].read_only);
        assert!(recent[1].read_only);
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn create_writes_reads_back_then_records_recent() {
        let dir = crate::recent::tests::temp_dir();
        let core = Core::new();
        core.init(dir.clone());
        let reply = core.create_vault_with("ref-new", "/s/New.kdbx", "New", PASSWORD, cheap_kdf());
        let (token, bytes) = written(&reply);
        assert!(core.recent_vaults().is_empty(), "写盘前不进入最近列表");
        let reply = core.report(
            Outcome::FileWritten {
                token,
                result: Ok(()),
            },
            0,
        );
        let token = read_token(&reply);
        assert!(core.recent_vaults().is_empty(), "读回校验前不进入最近列表");
        let reply = core.report(
            Outcome::FileRead {
                token,
                result: Ok(bytes),
            },
            0,
        );
        assert_eq!(reply.events, vec![Event::Created]);
        let recent = core.recent_vaults();
        assert_eq!(recent[0].reference, "ref-new");
        assert_eq!(recent[0].display_name.as_deref(), Some("New"));
        assert_eq!(recent[0].file_name, "New.kdbx");
        assert_eq!(recent[0].directory, "/s");
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn create_failures_report_and_leave_recent_untouched() {
        let dir = crate::recent::tests::temp_dir();
        let core = Core::new();
        core.init(dir.clone());
        let (token, _) =
            written(&core.create_vault_with("r", "/s/A.kdbx", "A", PASSWORD, cheap_kdf()));
        let reply = core.report(
            Outcome::FileWritten {
                token,
                result: Err(FileError::PermissionDenied),
            },
            0,
        );
        assert_eq!(
            reply.events,
            vec![Event::CreateFailed(OpenError::PermissionDenied)]
        );
        let (token, _) =
            written(&core.create_vault_with("r", "/s/A.kdbx", "A", PASSWORD, cheap_kdf()));
        let token = read_token(&core.report(
            Outcome::FileWritten {
                token,
                result: Ok(()),
            },
            0,
        ));
        let reply = core.report(
            Outcome::FileRead {
                token,
                result: Ok(vec![0; 64]),
            },
            0,
        );
        assert!(matches!(
            reply.events[..],
            [Event::CreateFailed(OpenError::Read(_))]
        ));
        assert!(core.recent_vaults().is_empty());
        let reply = core.create_vault_with("r", "/s/A.kdbx", "A", "", cheap_kdf());
        assert!(reply.effects.is_empty());
        assert_eq!(
            reply.events,
            vec![Event::CreateFailed(OpenError::EmptyPassword)]
        );
        std::fs::remove_dir_all(dir).unwrap();
    }

    fn read_token(reply: &Reply) -> Token {
        match reply.effects.last() {
            Some(Effect::ReadFile { token, .. }) => *token,
            other => panic!("expected ReadFile, got {other:?}"),
        }
    }

    fn write_token(reply: Reply) -> Token {
        match reply.effects.into_iter().last() {
            Some(Effect::ClipboardWrite { token, .. }) => token,
            other => panic!("expected ClipboardWrite, got {other:?}"),
        }
    }

    pub(crate) fn unlocked(now: u64) -> Core {
        let core = Core::new();
        let token = read_token(&core.unlock("ref-1", PASSWORD).unwrap());
        let reply = core.report(
            Outcome::FileRead {
                token,
                result: Ok(fixture()),
            },
            now,
        );
        assert_eq!(reply.events, vec![Event::Unlocked]);
        core
    }

    #[test]
    fn unlock_reads_file_then_unlocks_and_schedules_idle_lock() {
        let core = Core::new();
        let token = read_token(&core.unlock("ref-1", PASSWORD).unwrap());
        assert!(core.status().unwrap().unlocking);
        let reply = core.report(
            Outcome::FileRead {
                token,
                result: Ok(fixture()),
            },
            1000,
        );
        assert_eq!(reply.events, vec![Event::Unlocked]);
        assert_eq!(
            reply.effects,
            vec![Effect::WakeAt {
                at_ms: 1000 + DEFAULT_IDLE_MS
            }]
        );
        assert!(core.status().unwrap().unlocked);
    }

    #[test]
    fn wrong_password_and_file_errors_are_classified() {
        let core = Core::new();
        let token = read_token(&core.unlock("ref-1", "wrong").unwrap());
        let reply = core.report(
            Outcome::FileRead {
                token,
                result: Ok(fixture()),
            },
            0,
        );
        assert_eq!(
            reply.events,
            vec![Event::UnlockFailed(OpenError::Read(
                ReadError::WrongPassword
            ))]
        );
        let token = read_token(&core.unlock("ref-1", PASSWORD).unwrap());
        let reply = core.report(
            Outcome::FileRead {
                token,
                result: Err(FileError::PermissionDenied),
            },
            0,
        );
        assert_eq!(
            reply.events,
            vec![Event::UnlockFailed(OpenError::PermissionDenied)]
        );
    }

    #[test]
    fn lock_revokes_in_flight_read() {
        let core = Core::new();
        let token = read_token(&core.unlock("ref-1", PASSWORD).unwrap());
        core.lock();
        let reply = core.report(
            Outcome::FileRead {
                token,
                result: Ok(fixture()),
            },
            0,
        );
        assert_eq!(reply, Reply::default());
        assert!(!core.status().unwrap().unlocked);
    }

    #[test]
    fn concurrent_unlock_is_busy() {
        let core = Core::new();
        core.unlock("ref-1", PASSWORD).unwrap();
        assert_eq!(core.unlock("ref-1", PASSWORD).err(), Some(OpenError::Busy));
    }

    #[test]
    fn idle_deadline_locks_and_activity_extends_it() {
        let core = unlocked(0);
        core.activity(1000);
        let r = core.report(Outcome::Woke, DEFAULT_IDLE_MS);
        assert!(r.events.is_empty());
        let r = core.report(Outcome::Woke, 1000 + DEFAULT_IDLE_MS);
        assert_eq!(r.events, vec![Event::Locked(LockReason::Idle)]);
        assert_eq!(
            core.with_database(|_| ()).err(),
            Some(OpenError::StaleSession)
        );
    }

    #[test]
    fn clipboard_clears_only_own_copy_on_deadline_and_on_lock() {
        let core = unlocked(0);
        let token = write_token(core.copy_text(Zeroizing::new("s".into())).unwrap());
        core.report(
            Outcome::ClipboardWritten {
                token,
                owner: Some("c1".into()),
            },
            0,
        );
        let r = core.report(Outcome::Woke, DEFAULT_CLIPBOARD_MS);
        assert!(
            r.effects
                .contains(&Effect::ClipboardClearIfOwner { owner: "c1".into() })
        );
        assert_eq!(r.events, vec![Event::ClipboardCleared]);

        let token = write_token(core.copy_text(Zeroizing::new("s".into())).unwrap());
        core.report(
            Outcome::ClipboardWritten {
                token,
                owner: Some("c2".into()),
            },
            0,
        );
        let r = core.lock();
        assert_eq!(
            r.effects,
            vec![Effect::ClipboardClearIfOwner { owner: "c2".into() }]
        );
    }

    #[test]
    fn clipboard_write_returning_after_lock_is_cleared_immediately() {
        let core = unlocked(0);
        let token = write_token(core.copy_text(Zeroizing::new("s".into())).unwrap());
        core.lock();
        let r = core.report(
            Outcome::ClipboardWritten {
                token,
                owner: Some("c3".into()),
            },
            0,
        );
        assert_eq!(
            r.effects,
            vec![Effect::ClipboardClearIfOwner { owner: "c3".into() }]
        );
        assert!(core.copy_text(Zeroizing::new("s".into())).is_err());
    }

    fn with_recent() -> Core {
        let core = Core::new();
        assert!(!core.init(crate::recent::tests::temp_dir()));
        core
    }

    fn inspect(core: &Core, reference: &str, bytes: Result<Vec<u8>, FileError>) -> Reply {
        let token =
            read_token(&core.inspect_file(reference, &format!("/synthetic/{reference}.kdbx")));
        core.report(
            Outcome::FileRead {
                token,
                result: bytes,
            },
            0,
        )
    }

    fn released(reply: &Reply) -> Vec<String> {
        reply
            .effects
            .iter()
            .filter_map(|e| match e {
                Effect::ReleaseReference { reference } => Some(reference.clone()),
                _ => None,
            })
            .collect()
    }

    #[test]
    fn inspected_file_enters_recent_list() {
        let core = with_recent();
        let r = inspect(&core, "a", Ok(fixture()));
        assert_eq!(r.events, vec![Event::Inspected(1)]);
        assert!(released(&r).is_empty());
        let list = core.recent_vaults();
        assert_eq!(list.len(), 1);
        assert_eq!(list[0].file_name, "a.kdbx");
        assert_eq!(list[0].directory, "/synthetic");
        assert_eq!(list[0].kdbx_minor, Some(1));
    }

    #[test]
    fn failed_inspection_releases_new_reference() {
        let core = with_recent();
        let r = inspect(&core, "bad", Ok(b"not a kdbx file at all".to_vec()));
        assert_eq!(
            r.events,
            vec![Event::InspectFailed(OpenError::Read(ReadError::NotKdbx))]
        );
        assert_eq!(released(&r), vec!["bad".to_owned()]);
        assert!(core.recent_vaults().is_empty());
        let r = inspect(&core, "gone", Err(FileError::NotFound));
        assert_eq!(r.events, vec![Event::InspectFailed(OpenError::NotFound)]);
        assert_eq!(released(&r), vec!["gone".to_owned()]);
    }

    #[test]
    fn sixth_vault_evicts_and_releases_oldest() {
        let core = with_recent();
        for name in ["v1", "v2", "v3", "v4", "v5"] {
            assert!(released(&inspect(&core, name, Ok(fixture()))).is_empty());
        }
        let r = inspect(&core, "v6", Ok(fixture()));
        assert_eq!(released(&r), vec!["v1".to_owned()]);
        let refs: Vec<_> = core
            .recent_vaults()
            .into_iter()
            .map(|v| v.reference)
            .collect();
        assert_eq!(refs, ["v6", "v5", "v4", "v3", "v2"]);
    }

    #[test]
    fn forget_releases_unless_current_session_uses_it() {
        let core = with_recent();
        inspect(&core, "ref-1", Ok(fixture()));
        inspect(&core, "other", Ok(fixture()));
        let token = read_token(&core.unlock("ref-1", PASSWORD).unwrap());
        core.report(
            Outcome::FileRead {
                token,
                result: Ok(fixture()),
            },
            0,
        );
        assert!(released(&core.forget_recent("ref-1")).is_empty());
        assert_eq!(
            released(&core.forget_recent("other")),
            vec!["other".to_owned()]
        );
        assert!(released(&core.forget_recent("missing")).is_empty());
        assert!(core.recent_vaults().is_empty());
    }

    #[test]
    fn unlock_marks_missing_file_unavailable_then_clears() {
        let core = with_recent();
        inspect(&core, "ref-1", Ok(fixture()));
        let token = read_token(&core.unlock("ref-1", PASSWORD).unwrap());
        core.report(
            Outcome::FileRead {
                token,
                result: Err(FileError::NotFound),
            },
            0,
        );
        assert!(core.recent_vaults()[0].unavailable);
        let token = read_token(&core.unlock("ref-1", PASSWORD).unwrap());
        let r = core.report(
            Outcome::FileRead {
                token,
                result: Ok(fixture()),
            },
            0,
        );
        assert!(r.events.contains(&Event::Unlocked));
        assert!(!core.recent_vaults()[0].unavailable);
    }

    #[test]
    fn lock_does_not_revoke_inspection_and_inspection_does_not_unlock() {
        let core = with_recent();
        let token = read_token(&core.inspect_file("a", "/synthetic/a.kdbx"));
        core.lock();
        let r = core.report(
            Outcome::FileRead {
                token,
                result: Ok(fixture()),
            },
            0,
        );
        assert_eq!(r.events, vec![Event::Inspected(1)]);
        assert!(core.status().is_none());
        assert!(core.with_database(|_| ()).is_err());
    }
}
