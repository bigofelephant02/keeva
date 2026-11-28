//! 会话生命周期：解锁、锁定、epoch 撤销、空闲自动锁定、剪贴板清除计划。
//! 平台操作以效果指令返回；宿主执行后经 [`Core::report`] 原样交回结果与 token。
//! 时间由调用方传入（毫秒），Rust 决定截止时间，平台不比较 token。

use std::path::{Path, PathBuf};
use std::sync::{Mutex, OnceLock};

use keepass::Database;
use zeroize::Zeroizing;

use crate::kdbx::{self, ReadError};
use crate::recent::{QuickUnlock, RecentVault, RecentVaults};

fn file_error(e: FileError) -> OpenError {
    match e {
        FileError::NotFound => OpenError::NotFound,
        FileError::PermissionDenied => OpenError::PermissionDenied,
        FileError::Io => OpenError::Io,
    }
}

/// 主密码的 SHA-256，即 KDBX 复合密钥中的密码元素（快速解锁因子，§2.5）。
fn password_digest(password: &str) -> [u8; 32] {
    use sha2::{Digest, Sha256};
    Sha256::digest(password.as_bytes()).into()
}

/// Keychain 条目格式：`KQ`、格式号、版本号（u32 LE）、32 字节摘要。
const QUICK_MAGIC: &[u8; 2] = b"KQ";
const QUICK_FORMAT: u8 = 1;
const QUICK_LEN: usize = 2 + 1 + 4 + 32;

fn encode_quick(version: u32, digest: &[u8; 32]) -> Zeroizing<Vec<u8>> {
    let mut out = Zeroizing::new(Vec::with_capacity(QUICK_LEN));
    out.extend_from_slice(QUICK_MAGIC);
    out.push(QUICK_FORMAT);
    out.extend_from_slice(&version.to_le_bytes());
    out.extend_from_slice(digest);
    out
}

/// 格式或版本不符时返回 None（登记失效）。
fn decode_quick(bytes: &[u8], version: u32) -> Option<Zeroizing<[u8; 32]>> {
    if bytes.len() != QUICK_LEN || &bytes[..2] != QUICK_MAGIC || bytes[2] != QUICK_FORMAT {
        return None;
    }
    if u32::from_le_bytes(bytes[3..7].try_into().ok()?) != version {
        return None;
    }
    let mut digest = Zeroizing::new([0u8; 32]);
    digest.copy_from_slice(&bytes[7..]);
    Some(digest)
}

/// 开启时生成的 Keychain account：只需唯一，不含秘密。
fn new_account(reference: &str, now_ms: u64, token: Token) -> String {
    use sha2::{Digest, Sha256};
    let mut h = Sha256::new();
    h.update(reference.as_bytes());
    h.update(now_ms.to_le_bytes());
    h.update(token.to_le_bytes());
    h.finalize()[..16]
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect()
}

/// 进行中的快速解锁操作（同一时间一个）。
enum PendingQuick {
    Enable {
        token: Token,
        reference: String,
        quick: QuickUnlock,
    },
    Unlock {
        token: Token,
        reference: String,
        quick: QuickUnlock,
    },
}

impl PendingQuick {
    fn token(&self) -> Token {
        match self {
            Self::Enable { token, .. } | Self::Unlock { token, .. } => *token,
        }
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
pub const DEFAULT_IDLE_MS: u64 = crate::IdleTimeout::FiveMinutes.as_ms();
/// 剪贴板清除的默认时长。
pub const DEFAULT_CLIPBOARD_MS: u64 = crate::ClipboardTimeout::ThirtySeconds.as_ms();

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
    /// 写入 Keychain（本机、`biometryCurrentSet`，同 account 覆盖），§2.5。
    KeychainPut {
        account: String,
        secret: Zeroizing<Vec<u8>>,
        token: Token,
    },
    /// 读取 Keychain；系统据访问控制弹出 Touch ID，读取即验证。
    KeychainGet { account: String, token: Token },
    /// 删除 Keychain 条目；不存在也算成功，无回执。
    KeychainDelete { account: String },
    /// 列出本应用的全部 Keychain account（不读内容、不弹验证），用于清理孤立条目。
    KeychainList { token: Token },
}

/// Keychain 操作的结构化失败。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum KeychainError {
    /// 用户取消了 Touch ID。
    Cancelled,
    /// 条目不存在；增删指纹后 `biometryCurrentSet` 条目同样读作不存在。
    NotFound,
    /// 设备不具备能力（无 Touch ID、未设置密码、签名不允许）。
    Unavailable,
    /// 认证失败次数过多或其他系统错误。
    Failed,
}

/// 快速解锁流程的失败，UI 据此选择文案。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum QuickUnlockError {
    Keychain(KeychainError),
    /// 未解锁，或库不在最近列表。
    NotAvailable,
    /// 登记失效（版本不符、条目丢失、摘要不再匹配），已清除，需用主密码重新开启。
    Invalidated,
    /// 已有操作进行中。
    Busy,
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
    /// `KeychainPut` 的结果。
    KeychainStored {
        token: Token,
        result: Result<(), KeychainError>,
    },
    /// `KeychainGet` 的结果；成功时为条目原始字节。
    KeychainRead {
        token: Token,
        result: Result<Zeroizing<Vec<u8>>, KeychainError>,
    },
    /// `KeychainList` 的结果。
    KeychainListed {
        token: Token,
        accounts: Vec<String>,
    },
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
    /// 快速解锁已开启（Keychain 写入成功并已登记）。
    QuickUnlockEnabled,
    QuickUnlockEnableFailed(QuickUnlockError),
    /// 快速解锁已关闭，或因失效被清除。
    QuickUnlockDisabled,
    /// 快速解锁失败；主密码入口不受影响。
    QuickUnlockFailed(QuickUnlockError),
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
    /// 快速解锁：Keychain 读到的主密码摘要；为 Some 时忽略 password。
    digest: Option<Zeroizing<[u8; 32]>>,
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
    written_at_ms: u64,
    clear_at_ms: u64,
}

struct Unlocked {
    database: Database,
    last_activity_ms: u64,
    lock_at_ms: u64,
    /// 主密码摘要，供开启快速解锁使用；锁定时随会话清零。
    digest: Zeroizing<[u8; 32]>,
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
    quick: Option<PendingQuick>,
    /// 进行中的孤立条目清理（KeychainList 的 token）。
    sweep: Option<Token>,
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

    fn change_idle_timeout(&mut self, timeout: crate::IdleTimeout) {
        self.idle_ms = timeout.as_ms();
        if let Some(u) = self.unlocked.as_mut() {
            let deadline = u.last_activity_ms.saturating_add(self.idle_ms);
            u.lock_at_ms = u.lock_at_ms.min(deadline);
        }
    }

    fn change_clipboard_timeout(&mut self, timeout: crate::ClipboardTimeout) {
        self.clipboard_ms = timeout.as_ms();
        if let Some(c) = self.clip.as_mut().filter(|c| c.owner.is_some()) {
            let deadline = c.written_at_ms.saturating_add(self.clipboard_ms);
            c.clear_at_ms = c.clear_at_ms.min(deadline);
        }
    }

    fn lock(&mut self, reply: &mut Reply, reason: LockReason) {
        self.epoch += 1;
        self.pending = None;
        // 在途的快速解锁读取作废；在途的开启不作废（写入已发出，完成后登记才一致）。
        if matches!(self.quick, Some(PendingQuick::Unlock { .. })) {
            self.quick = None;
        }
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

struct LocalData {
    recent: RecentVaults,
    settings: crate::AppSettings,
}

/// 单库会话主机。所有方法线程安全。
pub struct Core {
    state: Mutex<State>,
    local_data: OnceLock<LocalData>,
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
            local_data: OnceLock::new(),
        }
    }

    /// 加载应用设置与最近列表。返回 true 表示最近列表损坏、已按空列表处理。
    /// 只第一次调用生效。
    pub fn init(&self, app_data_dir: PathBuf) -> bool {
        let mut recent_corrupted = false;
        self.local_data.get_or_init(|| {
            let settings = crate::AppSettings::load(app_data_dir.clone());
            let (recent, corrupted) = RecentVaults::load(app_data_dir);
            recent_corrupted = corrupted;
            let stored = settings.snapshot();
            self.with(|s| {
                s.change_idle_timeout(stored.idle_timeout);
                s.change_clipboard_timeout(stored.clipboard_timeout);
                s.lock_on_system = stored.lock_on_screen_sleep;
            });
            LocalData { recent, settings }
        });
        recent_corrupted
    }

    fn recent(&self) -> Option<&RecentVaults> {
        self.local_data.get().map(|local| &local.recent)
    }

    fn stored_settings(&self) -> Option<&crate::AppSettings> {
        self.local_data.get().map(|local| &local.settings)
    }

    /// 配色风格。未初始化时为默认。
    pub fn color_style(&self) -> crate::ColorStyle {
        self.settings().color_style
    }

    pub fn settings(&self) -> crate::SettingsSnapshot {
        self.stored_settings()
            .map(crate::AppSettings::snapshot)
            .unwrap_or_default()
    }

    /// 修改配色风格并保存；未初始化或保存失败时返回 false。
    pub fn set_color_style(&self, style: crate::ColorStyle) -> bool {
        self.stored_settings()
            .is_some_and(|s| s.set_color_style(style).is_ok())
    }

    pub fn set_appearance_mode(&self, mode: crate::AppearanceMode) -> bool {
        self.update_settings(|s| s.appearance_mode = mode)
    }

    pub fn set_idle_timeout(&self, timeout: crate::IdleTimeout) -> bool {
        self.update_settings(|s| {
            s.idle_timeout = timeout;
            self.with(|state| state.change_idle_timeout(timeout));
        })
    }

    pub fn set_lock_on_screen_sleep(&self, enabled: bool) -> bool {
        self.update_settings(|s| {
            s.lock_on_screen_sleep = enabled;
            self.set_lock_on_system(enabled);
        })
    }

    pub fn set_clipboard_timeout(&self, timeout: crate::ClipboardTimeout) -> bool {
        self.update_settings(|s| {
            s.clipboard_timeout = timeout;
            self.with(|state| state.change_clipboard_timeout(timeout));
        })
    }

    // 运行设置变更先获取设置锁，再获取会话锁。保存时已释放会话锁。
    fn update_settings(&self, change: impl FnOnce(&mut crate::SettingsSnapshot)) -> bool {
        self.stored_settings()
            .is_some_and(|s| s.update(change).is_ok())
    }

    /// 运行设置变更后，向会话宿主发布重算后的最早唤醒时间。
    /// 延长时长只影响下一次活动或复制，已有期限不能向后推迟。
    pub fn reschedule_settings_timers(&self) -> Reply {
        self.with(|s| Reply {
            effects: s.wake().into_iter().collect(),
            events: vec![],
        })
    }

    /// 最近列表，最新在前。未初始化时为空。
    pub fn recent_vaults(&self) -> Vec<RecentVault> {
        self.recent().map(RecentVaults::list).unwrap_or_default()
    }

    /// 启动时预选的库引用；关闭恢复或列表为空时为 None。
    pub fn startup_selection(&self) -> Option<String> {
        self.recent().and_then(RecentVaults::startup_selection)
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
        self.recent().is_none_or(RecentVaults::restore_last)
    }

    /// 设置启动恢复。写盘失败时发出 RecentSaveFailed。
    pub fn set_restore_last(&self, on: bool) -> Reply {
        let mut reply = Reply::default();
        if self.recent().is_some() && !self.set_restore_on_startup(on) {
            reply.events.push(Event::RecentSaveFailed);
        }
        reply
    }

    pub fn set_restore_on_startup(&self, on: bool) -> bool {
        self.recent()
            .is_some_and(|recent| recent.set_restore_last(on).is_ok())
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
        let Some(recent) = self.recent() else {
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
    pub fn quick_unlock_configured(&self, reference: &str) -> bool {
        self.recent()
            .is_some_and(|r| r.quick_unlock(reference).is_some())
    }

    /// 为当前已解锁的库开启快速解锁：把会话里的主密码摘要写入 Keychain。
    /// 已开启时重新写入并把版本加 1（旧条目随之失效）。写入成功后才登记。
    pub fn enable_quick_unlock(&self, now_ms: u64) -> Reply {
        let mut reply = Reply::default();
        let Some(recent) = self.recent() else {
            reply.events.push(Event::QuickUnlockEnableFailed(
                QuickUnlockError::NotAvailable,
            ));
            return reply;
        };
        self.with(|s| {
            if s.quick.is_some() {
                reply
                    .events
                    .push(Event::QuickUnlockEnableFailed(QuickUnlockError::Busy));
                return;
            }
            let (Some(reference), Some(digest)) = (
                s.reference.clone(),
                s.unlocked.as_ref().map(|u| u.digest.clone()),
            ) else {
                reply.events.push(Event::QuickUnlockEnableFailed(
                    QuickUnlockError::NotAvailable,
                ));
                return;
            };
            if !recent.list().iter().any(|v| v.reference == reference) {
                reply.events.push(Event::QuickUnlockEnableFailed(
                    QuickUnlockError::NotAvailable,
                ));
                return;
            }
            let previous = recent.quick_unlock(&reference);
            let token = s.token();
            let quick = QuickUnlock {
                account: previous
                    .as_ref()
                    .map(|q| q.account.clone())
                    .unwrap_or_else(|| new_account(&reference, now_ms, token)),
                version: previous.map_or(1, |q| q.version.wrapping_add(1)),
            };
            let bytes = encode_quick(quick.version, &digest);
            reply.effects.push(Effect::KeychainPut {
                account: quick.account.clone(),
                secret: bytes,
                token,
            });
            s.quick = Some(PendingQuick::Enable {
                token,
                reference,
                quick,
            });
        });
        reply
    }

    /// 关闭快速解锁：清除登记并删除 Keychain 条目。不要求已解锁。
    pub fn disable_quick_unlock(&self, reference: &str) -> Reply {
        let mut reply = Reply::default();
        let mut accounts: Vec<String> = vec![];
        self.with(|s| {
            let matches = match &s.quick {
                Some(PendingQuick::Enable { reference: r, .. })
                | Some(PendingQuick::Unlock { reference: r, .. }) => r == reference,
                None => false,
            };
            if matches
                && let Some(PendingQuick::Enable { quick, .. } | PendingQuick::Unlock { quick, .. }) =
                    s.quick.take()
            {
                accounts.push(quick.account);
            }
        });
        if let Some(recent) = self.recent()
            && let Some(q) = recent.quick_unlock(reference)
        {
            if recent.set_quick_unlock(reference, None).is_err() {
                reply.events.push(Event::RecentSaveFailed);
            }
            accounts.push(q.account);
        }
        if accounts.is_empty() {
            return reply;
        }
        accounts.dedup();
        for account in accounts {
            reply.effects.push(Effect::KeychainDelete { account });
        }
        reply.events.push(Event::QuickUnlockDisabled);
        reply
    }

    /// 快速解锁：读取 Keychain（系统弹出 Touch ID），读到摘要后按主密码解锁同样的流程打开库。
    pub fn quick_unlock(&self, reference: &str) -> Reply {
        let mut reply = Reply::default();
        let Some(quick) = self.recent().and_then(|r| r.quick_unlock(reference)) else {
            reply
                .events
                .push(Event::QuickUnlockFailed(QuickUnlockError::NotAvailable));
            return reply;
        };
        self.with(|s| {
            if s.quick.is_some() || s.pending.is_some() {
                reply
                    .events
                    .push(Event::QuickUnlockFailed(QuickUnlockError::Busy));
                return;
            }
            let token = s.token();
            reply.effects.push(Effect::KeychainGet {
                account: quick.account.clone(),
                token,
            });
            s.quick = Some(PendingQuick::Unlock {
                token,
                reference: reference.to_owned(),
                quick,
            });
        });
        reply
    }

    /// 启动时清理孤立的 Keychain 条目（简化一致性，§2.5）。最近列表未加载时不做任何事。
    pub fn sweep_quick_unlock(&self) -> Reply {
        let mut reply = Reply::default();
        if self.recent().is_none() {
            return reply;
        }
        self.with(|s| {
            let token = s.token();
            s.sweep = Some(token);
            reply.effects.push(Effect::KeychainList { token });
        });
        reply
    }

    fn finish_quick_store(&self, token: Token, result: Result<(), KeychainError>) -> Reply {
        let mut reply = Reply::default();
        let pending = self.with(|s| match &s.quick {
            Some(q @ PendingQuick::Enable { .. }) if q.token() == token => s.quick.take(),
            _ => None,
        });
        let Some(PendingQuick::Enable {
            reference, quick, ..
        }) = pending
        else {
            return reply;
        };
        match result {
            Ok(()) => match self
                .recent()
                .map(|r| r.set_quick_unlock(&reference, Some(quick.clone())))
            {
                Some(Ok(true)) => reply.events.push(Event::QuickUnlockEnabled),
                // 内存登记已更新，下次写盘补上。
                Some(Err(_)) => {
                    reply.events.push(Event::RecentSaveFailed);
                    reply.events.push(Event::QuickUnlockEnabled);
                }
                // 写入期间库已被移出最近列表：删掉刚写的条目。
                _ => {
                    reply.effects.push(Effect::KeychainDelete {
                        account: quick.account,
                    });
                    reply.events.push(Event::QuickUnlockEnableFailed(
                        QuickUnlockError::NotAvailable,
                    ));
                }
            },
            Err(e) => {
                reply
                    .events
                    .push(Event::QuickUnlockEnableFailed(QuickUnlockError::Keychain(
                        e,
                    )))
            }
        }
        reply
    }

    fn finish_quick_read(
        &self,
        token: Token,
        result: Result<Zeroizing<Vec<u8>>, KeychainError>,
    ) -> Reply {
        let mut reply = Reply::default();
        let pending = self.with(|s| match &s.quick {
            Some(q @ PendingQuick::Unlock { .. }) if q.token() == token => s.quick.take(),
            _ => None,
        });
        let Some(PendingQuick::Unlock {
            reference, quick, ..
        }) = pending
        else {
            return reply;
        };
        let digest = match result {
            Ok(bytes) => decode_quick(&bytes, quick.version),
            // 增删指纹后 biometryCurrentSet 条目读作不存在：登记失效。
            Err(KeychainError::NotFound) => None,
            // 取消、不可用等：只提示，登记保留，主密码入口不受影响。
            Err(e) => {
                reply
                    .events
                    .push(Event::QuickUnlockFailed(QuickUnlockError::Keychain(e)));
                return reply;
            }
        };
        let Some(digest) = digest else {
            self.invalidate_quick(&reference, &quick, &mut reply);
            return reply;
        };
        self.with(|s| {
            if s.pending.is_some() {
                reply
                    .events
                    .push(Event::QuickUnlockFailed(QuickUnlockError::Busy));
                return;
            }
            s.lock(&mut reply, LockReason::Switched);
            let token = s.token();
            s.reference = Some(reference.clone());
            s.pending = Some(PendingUnlock {
                token,
                epoch: s.epoch,
                password: Zeroizing::new(String::new()),
                digest: Some(digest),
            });
            reply.effects.push(Effect::ReadFile { reference, token });
        });
        reply
    }

    fn finish_sweep(&self, token: Token, accounts: Vec<String>) -> Reply {
        let mut reply = Reply::default();
        let Some(recent) = self.recent() else {
            return reply;
        };
        let pending_account = self.with(|s| {
            if s.sweep != Some(token) {
                return Err(());
            }
            s.sweep = None;
            Ok(match &s.quick {
                Some(PendingQuick::Enable { quick, .. }) => Some(quick.account.clone()),
                _ => None,
            })
        });
        let Ok(pending_account) = pending_account else {
            return reply;
        };
        let keep: std::collections::HashSet<String> = recent
            .quick_unlock_accounts()
            .into_iter()
            .chain(pending_account)
            .collect();
        for account in accounts {
            if !keep.contains(&account) {
                reply.effects.push(Effect::KeychainDelete { account });
            }
        }
        reply
    }

    /// 登记失效：仍是同一登记时清除，删除条目，提示需用主密码重新开启。
    fn invalidate_quick(&self, reference: &str, quick: &QuickUnlock, reply: &mut Reply) {
        if let Some(recent) = self.recent()
            && recent.quick_unlock(reference).as_ref() == Some(quick)
            && recent.set_quick_unlock(reference, None).is_err()
        {
            reply.events.push(Event::RecentSaveFailed);
        }
        reply.effects.push(Effect::KeychainDelete {
            account: quick.account.clone(),
        });
        reply
            .events
            .push(Event::QuickUnlockFailed(QuickUnlockError::Invalidated));
        reply.events.push(Event::QuickUnlockDisabled);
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
        self.recent()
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
                if let Some(recent) = self.recent() {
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
                        quick_unlock: None,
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
                if let Some(recent) = self.recent() {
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
                        quick_unlock: None,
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
        if let Some(recent) = self.recent()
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
                digest: None,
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
                u.last_activity_ms = now_ms;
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
                    match &pending.digest {
                        Some(d) => kdbx::read_with_digest(&bytes, **d),
                        None => kdbx::read(&bytes, &pending.password),
                    }
                    .map_err(OpenError::Read)
                });
                // 快速解锁沿用 Keychain 摘要；主密码解锁在锁外计算 SHA-256（与 KDBX 密码密钥元素相同）。
                let was_quick = pending.digest.is_some();
                let digest = match &pending.digest {
                    Some(d) => d.clone(),
                    None => Zeroizing::new(password_digest(&pending.password)),
                };
                let reference = self.with(|s| {
                    if s.epoch != pending.epoch {
                        return None; // 解码期间被锁定或切换。
                    }
                    match decoded {
                        Ok(database) => {
                            let lock_at_ms = now_ms.saturating_add(s.idle_ms);
                            s.unlocked = Some(Unlocked {
                                database,
                                last_activity_ms: now_ms,
                                lock_at_ms,
                                digest,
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
                    // 摘要解锁报密码错误：主密码已改，登记失效。
                    if was_quick
                        && reply.events.contains(&Event::UnlockFailed(OpenError::Read(
                            ReadError::WrongPassword,
                        )))
                        && let Some(q) = self.recent().and_then(|r| r.quick_unlock(&reference))
                    {
                        self.invalidate_quick(&reference, &q, &mut reply);
                    }
                    self.mark_recent(&reference, reason, &mut reply);
                }
            }
            Outcome::ClipboardWritten { token, owner } => self.with(|s| {
                let clipboard_ms = s.clipboard_ms;
                let unlocked = s.unlocked.is_some();
                match s.clip.as_mut() {
                    Some(c) if c.token == token && unlocked => {
                        c.owner = owner;
                        c.written_at_ms = now_ms;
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
            Outcome::KeychainStored { token, result } => {
                return self.finish_quick_store(token, result);
            }
            Outcome::KeychainRead { token, result } => {
                return self.finish_quick_read(token, result);
            }
            Outcome::KeychainListed { token, accounts } => {
                return self.finish_sweep(token, accounts);
            }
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
                written_at_ms: 0,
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
        let reloaded = Core::new();
        reloaded.init(dir.clone());
        assert!(!reloaded.restore_last());
        assert!(reloaded.restore_startup().effects.is_empty());
        assert!(reloaded.set_restore_on_startup(true));
        assert!(reloaded.startup_selection().is_some());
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
    fn stored_policies_apply_to_new_sessions() {
        let dir = crate::recent::tests::temp_dir();
        let core = Core::new();
        core.init(dir.clone());
        assert!(core.set_idle_timeout(crate::IdleTimeout::OneMinute));
        assert!(core.set_clipboard_timeout(crate::ClipboardTimeout::FifteenSeconds));
        assert!(core.set_lock_on_screen_sleep(false));

        let reloaded = Core::new();
        reloaded.init(dir.clone());
        let token = read_token(&reloaded.unlock("ref-1", PASSWORD).unwrap());
        reloaded.report(
            Outcome::FileRead {
                token,
                result: Ok(fixture()),
            },
            1000,
        );
        assert_eq!(reloaded.status().unwrap().lock_at_ms, Some(61_000));
        assert!(
            reloaded
                .system_event(SystemEvent::ScreenLocked)
                .events
                .is_empty()
        );
        assert!(reloaded.status().unwrap().unlocked);

        let token = write_token(reloaded.copy_text(Zeroizing::new("s".into())).unwrap());
        let reply = reloaded.report(
            Outcome::ClipboardWritten {
                token,
                owner: Some("copy".into()),
            },
            4000,
        );
        assert_eq!(reply.effects, vec![Effect::WakeAt { at_ms: 19_000 }]);
        assert!(reloaded.set_lock_on_screen_sleep(true));
        assert_eq!(
            reloaded.system_event(SystemEvent::WillSleep).events,
            vec![Event::Locked(LockReason::Sleep)]
        );
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn settings_shorten_existing_deadlines_without_resetting_their_anchors() {
        let dir = crate::recent::tests::temp_dir();
        let core = unlocked(0);
        core.init(dir.clone());
        let token = write_token(core.copy_text(Zeroizing::new("s".into())).unwrap());
        core.report(
            Outcome::ClipboardWritten {
                token,
                owner: Some("copy".into()),
            },
            1000,
        );
        core.activity(9000);
        assert!(core.set_idle_timeout(crate::IdleTimeout::OneMinute));
        assert!(core.set_clipboard_timeout(crate::ClipboardTimeout::FifteenSeconds));
        assert!(core.set_idle_timeout(crate::IdleTimeout::ThirtyMinutes));
        assert!(core.set_clipboard_timeout(crate::ClipboardTimeout::OneMinute));
        assert_eq!(core.status().unwrap().lock_at_ms, Some(69_000));
        assert_eq!(
            core.reschedule_settings_timers().effects,
            vec![Effect::WakeAt { at_ms: 16_000 }]
        );
        let reply = core.report(Outcome::Woke, 16_000);
        assert_eq!(reply.events, vec![Event::ClipboardCleared]);
        assert_eq!(
            reply.effects,
            vec![
                Effect::ClipboardClearIfOwner {
                    owner: "copy".into()
                },
                Effect::WakeAt { at_ms: 69_000 },
            ]
        );
        assert_eq!(
            core.activity(17_000).effects,
            vec![Effect::WakeAt { at_ms: 1_817_000 }]
        );
        std::fs::remove_dir_all(dir).unwrap();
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
