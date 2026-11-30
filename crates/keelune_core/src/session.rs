//! 会话生命周期：解锁、锁定、epoch 撤销、空闲自动锁定、剪贴板清除计划。
//! 平台操作以效果指令返回；宿主执行后经 [`Core::report`] 原样交回结果与 token。
//! 时间由调用方传入（毫秒），Rust 决定截止时间，平台不比较 token。

pub(crate) mod access;
pub mod close;
mod commit_recovery;
pub mod draft;
mod export;
pub mod generator;
pub mod save;
pub mod structure;
pub mod totp;
pub mod workspace;
pub mod workspace_media;
use access::*;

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
fn password_digest(password: &str) -> Zeroizing<[u8; 32]> {
    use sha2::{Digest, Sha256};
    Zeroizing::new(Sha256::digest(password.as_bytes()).into())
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

/// 进行中的快速解锁操作（同一时间一个）。
enum PendingQuick {
    Enable {
        token: Token,
        id: String,
        quick: QuickUnlock,
    },
    Unlock {
        token: Token,
        id: String,
        quick: QuickUnlock,
    },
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
#[derive(PartialEq, Eq)]
pub enum Effect {
    ContinueSave(save::Effect),
    BiometricCapability {
        token: Token,
    },
    Access {
        token: Token,
        request: FileRequest,
    },
    EndAccess {
        lease: String,
    },
    ReleaseDrop {
        handle: String,
    },
    /// 写入剪贴板；宿主返回系统的所有权标识。
    ClipboardWrite {
        token: Token,
    },
    /// 仅当剪贴板仍属于 `owner` 时清除。
    ClipboardClearIfOwner {
        owner: String,
    },
    /// 在该时刻调用 `report(Outcome::Woke)`。
    WakeAt {
        at_ms: u64,
    },
    PickNewFile {
        token: Token,
        name: String,
    },
    StageNewFile {
        token: Token,
        reference: String,
    },
    PublishNewFile {
        token: Token,
        reference: String,
    },
    DiscardNewFile {
        reference: String,
    },
    /// 领取后交给系统打开，平台回报是否受理。
    OpenUrl {
        token: Token,
    },
    /// 在系统文件管理器中显示并选中文件；无回执。
    RevealInFileManager {
        reference: String,
    },
    /// 释放平台签发的文件引用；无回执。
    ReleaseReference {
        reference: String,
    },
    /// 原子替换写入文件引用（平台 atomicReplace）。
    WriteFile {
        reference: String,
        bytes: Zeroizing<Vec<u8>>,
        token: Token,
    },
    /// 写入 Keychain（本机，访问策略由 `policy` 指定，同 account 覆盖），§2.5。
    KeychainPut {
        account: String,
        policy: KeychainPolicy,
        secret: Zeroizing<Vec<u8>>,
        token: Token,
    },
    /// 读取 Keychain；系统据访问控制弹出 Touch ID，读取即验证。
    KeychainGet {
        account: String,
        token: Token,
    },
    /// 删除 Keychain 条目；不存在也算成功，成功无回执，失败回报 `KeychainDeleteFailed`。
    KeychainDelete {
        account: String,
    },
    /// 列出本应用的全部 Keychain account（不读内容、不弹验证），用于清理孤立条目。
    KeychainList {
        token: Token,
    },
}

// Effects can carry decrypted clipboard text, key material and file grants.
impl std::fmt::Debug for Effect {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(match self {
            Self::ContinueSave(_) => "ContinueSave",
            Self::BiometricCapability { .. } => "BiometricCapability",
            Self::Access { .. } => "Access",
            Self::EndAccess { .. } => "EndAccess",
            Self::ReleaseDrop { .. } => "ReleaseDrop",
            Self::ClipboardWrite { .. } => "ClipboardWrite",
            Self::ClipboardClearIfOwner { .. } => "ClipboardClearIfOwner",
            Self::WakeAt { .. } => "WakeAt",
            Self::PickNewFile { .. } => "PickNewFile",
            Self::StageNewFile { .. } => "StageNewFile",
            Self::PublishNewFile { .. } => "PublishNewFile",
            Self::DiscardNewFile { .. } => "DiscardNewFile",
            Self::OpenUrl { .. } => "OpenUrl",
            Self::RevealInFileManager { .. } => "RevealInFileManager",
            Self::ReleaseReference { .. } => "ReleaseReference",
            Self::WriteFile { .. } => "WriteFile",
            Self::KeychainPut { .. } => "KeychainPut",
            Self::KeychainGet { .. } => "KeychainGet",
            Self::KeychainDelete { .. } => "KeychainDelete",
            Self::KeychainList { .. } => "KeychainList",
        })
    }
}

/// Keychain 写入的访问策略。由 Rust 指定，平台只映射为系统选项，不自行选定。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum KeychainPolicy {
    /// 仅当前已登记的生物识别可读，增删指纹后条目失效。
    BiometryCurrentSet,
}

impl KeychainPolicy {
    /// 跨 FFI 与平台通道传递的标识。
    pub fn as_str(self) -> &'static str {
        match self {
            Self::BiometryCurrentSet => "biometryCurrentSet",
        }
    }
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
pub enum Outcome {
    BiometricCapability {
        token: Token,
        method: Option<BiometricMethod>,
    },
    Access {
        token: Token,
        result: FileResult,
    },
    KeychainListFailed {
        token: Token,
        error: KeychainError,
    },
    ClipboardWritten {
        token: Token,
        owner: Option<String>,
    },
    NewFilePicked {
        token: Token,
        result: Result<Option<String>, OutputError>,
    },
    NewFileStaged {
        token: Token,
        result: Result<(), OutputError>,
    },
    NewFilePublished {
        token: Token,
        result: Result<(), OutputError>,
    },
    UrlOpened {
        token: Token,
        opened: bool,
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
    /// `KeychainDelete` 失败。平台如实回报，是否重试由 Rust 决定。
    KeychainDeleteFailed {
        account: String,
        error: KeychainError,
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

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OutputError {
    AlreadyExists,
    Unsupported,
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
    /// 条目网址不是有效的 HTTP 或 HTTPS 网址。
    InvalidWebsite,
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
    AccessChanged,
    Unlocked,
    Locked(LockReason),
    ClipboardCleared,
    ClipboardCopied,
    ClipboardCopyFailed,
    WebsiteOpenFailed,
    AttachmentExported,
    AttachmentExportFailed(OutputError),
    /// 最近记录或设备登记持久化失败。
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

impl Reply {
    pub fn changed(&self) -> bool {
        !self.events.is_empty()
    }
}

/// 新建：写盘后读回校验，两步都成功才进入最近列表（§2.1）。
struct PendingCreate {
    epoch: u64,
    token: Token,
    reference: String,
    path: String,
    name: String,
    digest: Option<Zeroizing<[u8; 32]>>,
}

struct PendingUrl {
    token: Token,
    address: Option<Zeroizing<String>>,
}

struct Clip {
    pending: Option<Zeroizing<String>>,
    acknowledged: bool,
    token: Token,
    owner: Option<String>,
    written_at_ms: u64,
    clear_at_ms: u64,
}

struct Unlocked {
    workspace: String,
    generator: Option<generator::Candidate>,
    draft_auth: Option<draft::Authenticated>,
    /// Identifies this immutable read model. If writes are added, they must advance
    /// the token under the state lock before replacing the visible KDBX snapshot.
    snapshot: Token,
    database: Database,
    last_activity_ms: u64,
    lock_at_ms: u64,
    /// 主密码摘要，供开启快速解锁使用；锁定时随会话清零。
    digest: Zeroizing<[u8; 32]>,
}

#[derive(Default)]
struct State {
    access: AccessState,
    epoch: u64,
    next_token: Token,

    create: Option<PendingCreate>,
    unlocked: Option<Unlocked>,
    structure_command: Option<structure::Pending>,
    structure_history: structure::Ledger,
    drafts: draft::Store,
    draft_picker: Option<draft::attachment_picker::PendingPicker>,
    pending_save: Option<save::Pending>,
    external_modification: Option<save::ExternalModification>,
    credential_picker: save::credential_picker::CredentialPicker,
    settings_preview: Option<save::SettingsPreview>,
    close_request: Option<close::PendingClose>,
    completed_close_requests: std::collections::HashSet<String>,
    clip: Option<Clip>,
    pending_url: Option<PendingUrl>,
    pending_export: Option<export::PendingExport>,
    idle_ms: u64,
    clipboard_ms: u64,
    /// 锁屏或睡眠时锁定（应用设置，默认开启）。
    lock_on_system: bool,
    quick: Option<PendingQuick>,
    retired_writes: std::collections::HashMap<Token, String>,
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

    fn revoke_quick(&mut self) {
        if let Some(PendingQuick::Enable { token, quick, .. }) = self.quick.take() {
            self.retired_writes.insert(token, quick.account);
        }
    }

    fn lock(&mut self, reply: &mut Reply, reason: LockReason) {
        self.epoch += 1;
        self.revoke_access();
        if let Some(create) = &mut self.create {
            create.digest = None;
        }
        self.revoke_quick();
        let was_unlocked = self.unlocked.take().is_some();
        self.structure_command = None;
        self.structure_history.clear();
        self.settings_preview = None;
        if let Some(save) = &mut self.pending_save {
            save.revoke_secrets();
        }
        self.drafts.on_lock();
        self.clear_credential_picker_on_lock(reply);
        if let Some(picker) = self.draft_picker.take() {
            reply.effects.extend(picker.cleanup());
        }
        self.pending_url = None;
        self.discard_export(reply);
        if let Some(clip) = self.clip.take()
            && let Some(owner) = clip.owner
        {
            reply.effects.push(Effect::ClipboardClearIfOwner { owner });
        }
        if was_unlocked || (reason != LockReason::Switched && self.access.target.is_some()) {
            reply.events.push(Event::Locked(reason));
        }
    }
}

struct LocalData {
    workspace: workspace::WorkspaceMetadata,
    recent: RecentVaults,
    recent_corrupt: bool,
    settings: crate::AppSettings,
    recovery: commit_recovery::Store,
}

/// 单库会话主机。所有方法线程安全。
pub struct Core {
    state: Mutex<State>,
    local_data: OnceLock<LocalData>,
    draft_salt: Option<[u8; 32]>,
}

impl Default for Core {
    fn default() -> Self {
        Self::new()
    }
}

impl Core {
    pub fn new() -> Self {
        Self::with_draft_salt(None)
    }

    /// For a host that can conditionally publish changes to the same file.
    /// A writable file descriptor alone does not provide this capability.
    pub fn with_conditional_publication() -> Self {
        Self::with_draft_salt(draft::new_salt())
    }

    fn with_draft_salt(draft_salt: Option<[u8; 32]>) -> Self {
        Self {
            state: Mutex::new(State {
                idle_ms: DEFAULT_IDLE_MS,
                clipboard_ms: DEFAULT_CLIPBOARD_MS,
                lock_on_system: true,
                ..State::default()
            }),
            local_data: OnceLock::new(),
            draft_salt,
        }
    }

    /// 加载应用设置与最近列表。返回 true 表示最近列表损坏、已按空列表处理。
    /// 只第一次调用生效。
    fn load_app_data(&self, app_data_dir: PathBuf) -> bool {
        self.local_data
            .get_or_init(|| {
                let settings = crate::AppSettings::load(app_data_dir.clone());
                let workspace = workspace::WorkspaceMetadata::load(app_data_dir.clone());
                let recovery = commit_recovery::Store::new(app_data_dir.clone());
                let (recent, corrupted) = RecentVaults::load(app_data_dir);
                let stored = settings.snapshot();
                self.with(|s| {
                    s.change_idle_timeout(stored.idle_timeout);
                    s.change_clipboard_timeout(stored.clipboard_timeout);
                    s.lock_on_system = stored.lock_on_screen_sleep;
                });
                LocalData {
                    workspace,
                    recent,
                    settings,
                    recovery,
                    recent_corrupt: corrupted,
                }
            })
            .recent_corrupt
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
        self.update_settings_then(
            |s| s.idle_timeout = timeout,
            || self.with(|state| state.change_idle_timeout(timeout)),
        )
    }

    pub fn set_lock_on_screen_sleep(&self, enabled: bool) -> bool {
        self.update_settings_then(
            |s| s.lock_on_screen_sleep = enabled,
            || self.set_lock_on_system(enabled),
        )
    }

    pub fn set_clipboard_timeout(&self, timeout: crate::ClipboardTimeout) -> bool {
        self.update_settings_then(
            |s| s.clipboard_timeout = timeout,
            || self.with(|state| state.change_clipboard_timeout(timeout)),
        )
    }

    fn update_settings(&self, change: impl FnOnce(&mut crate::SettingsSnapshot)) -> bool {
        self.update_settings_then(change, || {})
    }

    // 保存时不获取会话锁。提交后按设置锁 → 会话锁的顺序发布运行设置。
    fn update_settings_then(
        &self,
        change: impl FnOnce(&mut crate::SettingsSnapshot),
        after_commit: impl FnOnce(),
    ) -> bool {
        self.stored_settings()
            .is_some_and(|s| s.update_then(change, after_commit).is_ok())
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
    fn recent_vaults(&self) -> Vec<RecentVault> {
        self.recent().map(RecentVaults::list).unwrap_or_default()
    }

    fn begin_enrollment(&self, s: &mut State, vault: &RecentVault, reply: &mut Reply) {
        if s.quick.is_some() {
            reply
                .events
                .push(Event::QuickUnlockEnableFailed(QuickUnlockError::Busy));
            return;
        }
        let Some(digest) = s.unlocked.as_ref().map(|u| u.digest.clone()) else {
            reply.events.push(Event::QuickUnlockEnableFailed(
                QuickUnlockError::NotAvailable,
            ));
            return;
        };
        let previous = self.recent().and_then(|r| r.registration(&vault.id));
        let token = s.token();
        let quick = QuickUnlock {
            requires_password: false,
            account: uuid::Uuid::new_v4().to_string(),
            version: previous.map_or(1, |q| q.version.wrapping_add(1)),
        };
        reply.effects.push(Effect::KeychainPut {
            account: quick.account.clone(),
            policy: KeychainPolicy::BiometryCurrentSet,
            secret: encode_quick(quick.version, &digest),
            token,
        });
        s.quick = Some(PendingQuick::Enable {
            token,
            id: vault.id.clone(),
            quick,
        });
    }

    fn disable_enrollment(&self, s: &mut State, vault: &RecentVault, reply: &mut Reply) {
        s.revoke_quick();
        s.cancel_quick_file(reply);
        let Some(recent) = self.recent() else { return };
        if let Some(q) = recent.registration(&vault.id) {
            if recent.register(vault, None).is_err() {
                reply.events.push(Event::RecentSaveFailed);
                return;
            }
            if let Some(v) = s.access.target.as_mut() {
                v.quick_unlock = None;
            }
            s.access.suspended.remove(&vault.id);
            s.access.invalidated.remove(&vault.id);
            reply
                .effects
                .push(Effect::KeychainDelete { account: q.account });
            reply.events.push(Event::QuickUnlockDisabled);
        }
    }

    /// 启动时清理孤立的 Keychain 条目（简化一致性，§2.5）。最近列表未加载时不做任何事。
    fn sweep_quick_unlock(&self) -> Reply {
        let mut reply = Reply::default();
        if self.recent().is_none_or(|r| !r.registrations_complete()) {
            return reply;
        }
        self.with(|s| {
            if s.access.stopped {
                return;
            }
            let token = s.token();
            s.sweep = Some(token);
            reply.effects.push(Effect::KeychainList { token });
        });
        reply
    }

    fn finish_quick_store(&self, token: Token, result: Result<(), KeychainError>) -> Reply {
        self.with(|s| {
            let mut reply = Reply::default();
            if let Some(account) = s.retired_writes.remove(&token) {
                if result.is_ok() {
                    reply.effects.push(Effect::KeychainDelete { account });
                }
                return reply;
            }
            if !matches!(&s.quick,Some(PendingQuick::Enable{token:t,..}) if *t==token) {
                return reply;
            }
            let Some(PendingQuick::Enable { id, quick, .. }) = s.quick.take() else {
                unreachable!()
            };
            if let Err(e) = result {
                reply
                    .events
                    .push(Event::QuickUnlockEnableFailed(QuickUnlockError::Keychain(
                        e,
                    )));
                return reply;
            }
            let Some(recent) = self.recent() else {
                return reply;
            };
            let vault = s.access.target.as_ref().filter(|v| v.id == id).cloned();
            let Some(vault) = vault else {
                reply.effects.push(Effect::KeychainDelete {
                    account: quick.account,
                });
                return reply;
            };
            let previous = recent.registration(&vault.id);
            match recent.register(&vault, Some(quick.clone())) {
                Ok(()) => {
                    if let Some(v) = s.access.target.as_mut().filter(|v| v.id == id) {
                        v.quick_unlock = Some(quick.clone());
                        s.access.suspended.remove(&v.id);
                        s.access.invalidated.remove(&v.id);
                    }
                    if let Some(old) = previous
                        && old.account != quick.account
                    {
                        reply.effects.push(Effect::KeychainDelete {
                            account: old.account,
                        });
                    }
                    reply.events.push(Event::QuickUnlockEnabled);
                }
                Err(_) => {
                    reply.effects.push(Effect::KeychainDelete {
                        account: quick.account,
                    });
                    reply.events.push(Event::RecentSaveFailed);
                    reply.events.push(Event::QuickUnlockEnableFailed(
                        QuickUnlockError::NotAvailable,
                    ));
                }
            }
            reply
        })
    }

    fn finish_quick_read(
        &self,
        token: Token,
        result: Result<Zeroizing<Vec<u8>>, KeychainError>,
    ) -> Reply {
        self.with(|s| {
            let mut reply = Reply::default();
            if !matches!(&s.quick,Some(PendingQuick::Unlock{token:t,..}) if *t==token) {
                return reply;
            }
            let Some(PendingQuick::Unlock { id, quick, .. }) = s.quick.take() else {
                unreachable!()
            };
            let digest = match result {
                Ok(bytes) => decode_quick(&bytes, quick.version),
                Err(KeychainError::NotFound) => None,
                Err(e) => {
                    if e == KeychainError::Cancelled {
                        s.close_authentication_cancelled(&id);
                    } else if s.access.started {
                        s.issue(AccessIssueKind::Quick(QuickUnlockError::Keychain(e)));
                    }
                    reply
                        .events
                        .push(Event::QuickUnlockFailed(QuickUnlockError::Keychain(e)));
                    return reply;
                }
            };
            let Some(v) = s.access.target.as_ref().filter(|v| v.id == id) else {
                return reply;
            };
            if let Some(digest) = digest {
                let target = v.clone();
                self.begin_unlock(s, &target, digest, true, &mut reply);
            } else {
                let id = v.id.clone();
                if let Some(r) = self.recent()
                    && r.registration(&id) == Some(quick.clone())
                {
                    if r.register(v, None).is_err() {
                        s.access.invalidated.insert(id);
                        reply.events.push(Event::RecentSaveFailed);
                        s.issue(AccessIssueKind::SaveFailed);
                        return reply;
                    }
                    reply.effects.push(Effect::KeychainDelete {
                        account: quick.account,
                    });
                }
                if let Some(v) = &mut s.access.target {
                    v.quick_unlock = None;
                }
                s.issue(AccessIssueKind::Quick(QuickUnlockError::Invalidated));
                reply.events.extend([
                    Event::QuickUnlockFailed(QuickUnlockError::Invalidated),
                    Event::QuickUnlockDisabled,
                ]);
            }
            reply
        })
    }

    fn finish_sweep(&self, token: Token, accounts: Vec<String>) -> Reply {
        self.with(|s| {
            let mut reply = Reply::default();
            if s.sweep != Some(token) || s.access.stopped {
                return reply;
            }
            s.sweep = None;
            if let Some(recent) = self.recent() {
                let mut keep: std::collections::HashSet<String> =
                    recent.quick_unlock_accounts().into_iter().collect();
                if let Some(PendingQuick::Enable { quick, .. }) = &s.quick {
                    keep.insert(quick.account.clone());
                }
                for account in accounts {
                    if !keep.contains(&account) {
                        reply.effects.push(Effect::KeychainDelete { account });
                    }
                }
            }
            reply
        })
    }

    /// 新建密码库。`reference` 是平台 pickSaveFile 签发的引用，`path` 用于显示。
    /// 返回 WriteFile 效果；写盘与读回都成功后发出 Created。
    pub fn create_vault(&self, reference: &str, path: &str, name: &str, password: &str) -> Reply {
        let mut reply = Reply::default();
        let owner = self.with(|s| {
            if !s.access.started
                || s.access.stopped
                || s.create.is_some()
                || !matches!(s.phase(), AccessPhase::Locked | AccessPhase::Welcome)
            {
                reply.events.push(Event::CreateFailed(OpenError::Busy));
                self.release_access_refs(s, vec![reference.to_owned()], &mut reply);
                return None;
            }
            let token = s.token();
            s.create = Some(PendingCreate {
                epoch: s.epoch,
                token,
                reference: reference.to_owned(),
                path: path.to_owned(),
                name: name.trim().to_owned(),
                digest: None,
            });
            Some(s.epoch)
        });
        let Some(epoch) = owner else {
            return reply;
        };
        let encoded = kdbx::create(name, password);
        self.with(|s| {
            let mut cancel = s.epoch != epoch || s.access.stopped;
            if !cancel {
                match encoded {
                    Ok(bytes) => {
                        let p = s
                            .create
                            .as_mut()
                            .expect("reservation survives until encoding finishes");
                        p.digest = Some(password_digest(password));
                        reply.effects.push(Effect::WriteFile {
                            reference: reference.to_owned(),
                            bytes: Zeroizing::new(bytes),
                            token: p.token,
                        });
                        reply.events.push(Event::AccessChanged);
                    }
                    Err(e) => {
                        cancel = true;
                        let error = match e {
                            kdbx::CreateError::EmptyPassword => OpenError::EmptyPassword,
                            kdbx::CreateError::PasswordTooLong => {
                                OpenError::Read(ReadError::PasswordTooLong)
                            }
                            kdbx::CreateError::Encode => OpenError::Io,
                        };
                        reply.events.push(Event::CreateFailed(error));
                    }
                }
            }
            if cancel {
                s.create = None;
                self.release_access_refs(s, vec![reference.to_owned()], &mut reply);
            }
        });
        reply
    }

    fn finish_write(&self, token: Token, result: Result<(), FileError>) -> Reply {
        let mut reply = Reply::default();
        self.with(|s| {
            if s.create.as_ref().is_none_or(|p| p.token != token) {
                return;
            }
            let p = s.create.take().expect("checked above");
            if s.epoch != p.epoch || s.access.stopped {
                self.release_access_refs(s, vec![p.reference], &mut reply);
            } else if let Err(e) = result {
                reply.events.push(Event::CreateFailed(file_error(e)));
                self.release_access_refs(s, vec![p.reference], &mut reply);
            } else {
                s.check_created(p, &mut reply);
            }
        });
        reply
    }

    fn mark_recent(&self, id: &str, reason: Option<crate::UnavailableReason>, reply: &mut Reply) {
        if let Some(recent) = self.recent()
            && recent.mark_unavailable(id, reason).is_err()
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
        self.track_access(|| self.system_event_inner(event))
    }
    fn system_event_inner(&self, event: SystemEvent) -> Reply {
        self.with(|s| {
            let mut reply = Reply::default();
            if event == SystemEvent::AppActivated && s.access.started {
                s.refresh_capability(&mut reply);
            }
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

    /// 手动锁定：清空秘密，epoch 加 1，在途结果作废。
    pub fn lock(&self) -> Reply {
        self.track_access(|| self.lock_inner())
    }
    fn lock_inner(&self) -> Reply {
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

    /// 宿主交回平台结果。过期 token 的结果被丢弃。
    pub fn report(&self, outcome: Outcome, now_ms: u64) -> Reply {
        if let Outcome::Access { token, result } = outcome {
            return self.report_access(token, result, now_ms);
        }
        self.track_access(|| self.report_inner(outcome, now_ms))
    }

    fn report_inner(&self, outcome: Outcome, now_ms: u64) -> Reply {
        let mut reply = Reply::default();
        match outcome {
            Outcome::BiometricCapability { token, method } => self.with(|s| {
                if s.access.capability_query == Some(token) && !s.access.stopped {
                    s.access.capability_query = None;
                    s.access.biometric = method;
                }
            }),
            Outcome::Access { .. } => unreachable!("file reads use a split transaction"),
            Outcome::KeychainListFailed { token, .. } => {
                self.with(|s| {
                    if s.sweep == Some(token) {
                        s.sweep = None;
                    }
                });
            }
            // 删除失败不立即重试，否则持续失败会循环。该条目没有登记，快速解锁用不到它，
            // 下次启动的清扫会再次删除。
            Outcome::KeychainDeleteFailed { .. } => {}
            Outcome::FileWritten { token, result } => {
                return self.finish_write(token, result);
            }
            Outcome::ClipboardWritten { token, owner } => self.with(|s| {
                let clipboard_ms = s.clipboard_ms;
                let unlocked = s.unlocked.is_some();
                match s.clip.as_mut() {
                    Some(c)
                        if c.token == token
                            && unlocked
                            && c.pending.is_none()
                            && !c.acknowledged =>
                    {
                        c.acknowledged = true;
                        if owner.is_some() {
                            reply.events.push(Event::ClipboardCopied);
                        } else {
                            reply.events.push(Event::ClipboardCopyFailed);
                        }
                        c.owner = owner;
                        c.written_at_ms = now_ms;
                        c.clear_at_ms = now_ms.saturating_add(clipboard_ms);
                    }
                    Some(c) if c.token == token => {}
                    // 锁定或被新复制替换后才回来的写入：立即清除。
                    _ => {
                        if let Some(owner) = owner {
                            reply.effects.push(Effect::ClipboardClearIfOwner { owner });
                        }
                    }
                }
                reply.effects.extend(s.wake());
            }),
            Outcome::NewFilePicked { token, result } => {
                self.export_picked(token, result, &mut reply)
            }
            Outcome::NewFileStaged { token, result } => {
                self.export_staged(token, result, &mut reply)
            }
            Outcome::NewFilePublished { token, result } => {
                self.export_published(token, result, &mut reply)
            }
            Outcome::UrlOpened { token, opened } => self.with(|s| {
                if s.pending_url
                    .as_ref()
                    .is_some_and(|pending| pending.token == token && pending.address.is_none())
                {
                    s.pending_url = None;
                    if !opened {
                        reply.events.push(Event::WebsiteOpenFailed);
                    }
                }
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

    /// Return an authorized URL to the host once, immediately before it asks the OS to open it.
    pub fn claim_open_url(&self, token: Token) -> Option<Zeroizing<String>> {
        self.with(|s| {
            s.pending_url
                .as_mut()
                .filter(|p| p.token == token)?
                .address
                .take()
        })
    }

    /// Atomically hand the current clipboard effect to the host, at most once.
    pub fn claim_clipboard(&self, token: Token) -> Option<Zeroizing<String>> {
        self.with(|s| s.clip.as_mut().filter(|c| c.token == token)?.pending.take())
    }
}

impl State {
    fn copy_text(&mut self, text: Zeroizing<String>) -> Result<Reply, OpenError> {
        if self.unlocked.is_none() {
            return Err(OpenError::StaleSession);
        }
        let token = self.token();
        let mut effects = vec![];
        if let Some(owner) = self.clip.take().and_then(|c| c.owner) {
            effects.push(Effect::ClipboardClearIfOwner { owner });
        }
        self.clip = Some(Clip {
            token,
            pending: Some(text),
            acknowledged: false,
            owner: None,
            written_at_ms: 0,
            clear_at_ms: u64::MAX,
        });
        effects.push(Effect::ClipboardWrite { token });
        Ok(Reply {
            effects,
            events: vec![],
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

    fn copy_for_test(core: &Core) -> Result<Reply, OpenError> {
        let reply = core.with(|s| s.copy_text(Zeroizing::new("s".into())))?;
        if let Some(Effect::ClipboardWrite { token }) = reply.effects.last() {
            assert!(core.claim_clipboard(*token).is_some());
        }
        Ok(reply)
    }

    fn write_token(reply: Reply) -> Token {
        match reply.effects.into_iter().last() {
            Some(Effect::ClipboardWrite { token, .. }) => token,
            other => panic!("expected ClipboardWrite, got {other:?}"),
        }
    }

    pub(crate) fn unlock_fixture(
        core: &Core,
        dir: &Path,
        bytes: &[u8],
        password: &str,
        now: u64,
    ) -> Reply {
        let file = dir.join("fixture.kdbx");
        std::fs::write(&file, bytes).unwrap();
        let token = |r: Reply| {
            r.effects
                .into_iter()
                .find_map(|e| match e {
                    Effect::Access { token, .. } => Some(token),
                    _ => None,
                })
                .unwrap()
        };
        let read = |begin: Reply| {
            let open = core.report(
                Outcome::Access {
                    token: token(begin),
                    result: FileResult::Lease("s".into()),
                },
                now,
            );
            core.report(
                Outcome::Access {
                    token: token(open),
                    result: FileResult::Opened {
                        file: std::fs::File::open(&file).unwrap(),
                        identity: Some(FileIdentity {
                            scope: "test".into(),
                            value: "fixture".into(),
                        }),
                    },
                },
                now,
            )
        };
        let opened = core.submit_access(AccessIntent::OpenFile);
        let picked = core.report(
            Outcome::Access {
                token: token(opened),
                result: FileResult::Selected(Some(FileSelection {
                    reference: "test-ref".into(),
                    file_name: "fixture.kdbx".into(),
                    directory: None,
                    writable: Some(true),
                })),
            },
            now,
        );
        read(picked);
        let id = core.access_view().target.unwrap().id;
        read(core.submit_access(AccessIntent::UnlockWithPassword {
            id,
            secret: Zeroizing::new(password.into()),
        }))
    }

    pub(crate) fn unlocked(now: u64) -> Core {
        let dir = crate::recent::tests::temp_dir();
        let core = Core::new();
        core.start(dir.clone());
        unlock_fixture(&core, &dir, &fixture(), PASSWORD, now);
        std::fs::remove_dir_all(dir).unwrap();
        core
    }

    #[test]
    fn idle_deadline_locks_and_activity_extends_it() {
        let core = unlocked(0);
        core.activity(1000);
        let r = core.report(Outcome::Woke, DEFAULT_IDLE_MS);
        assert!(r.events.is_empty());
        let r = core.report(Outcome::Woke, 1000 + DEFAULT_IDLE_MS);
        assert_eq!(r.events, vec![Event::Locked(LockReason::Idle)]);
        assert_eq!(core.workspace_start(3).err(), Some(OpenError::StaleSession));
    }

    #[test]
    fn stored_policies_apply_to_new_sessions() {
        let dir = crate::recent::tests::temp_dir();
        let core = Core::new();
        core.start(dir.clone());
        assert!(core.set_idle_timeout(crate::IdleTimeout::OneMinute));
        assert!(core.set_clipboard_timeout(crate::ClipboardTimeout::FifteenSeconds));
        assert!(core.set_lock_on_screen_sleep(false));

        let reloaded = Core::new();
        reloaded.start(dir.clone());
        let unlocked = unlock_fixture(&reloaded, &dir, &fixture(), PASSWORD, 1000);
        assert!(unlocked.effects.contains(&Effect::WakeAt { at_ms: 61_000 }));
        assert!(
            reloaded
                .system_event(SystemEvent::ScreenLocked)
                .events
                .is_empty()
        );
        assert_eq!(reloaded.access_view().phase, AccessPhase::Unlocked);

        let token = write_token(copy_for_test(&reloaded).unwrap());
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
    fn failed_settings_write_does_not_change_runtime_policy() {
        let dir = tempfile::tempdir().unwrap();
        let core = Core::new();
        core.start(dir.path().into());
        unlock_fixture(&core, dir.path(), &fixture(), PASSWORD, 0);
        std::fs::create_dir(dir.path().join("settings.json")).unwrap();

        assert!(!core.set_idle_timeout(crate::IdleTimeout::OneMinute));
        assert!(!core.set_clipboard_timeout(crate::ClipboardTimeout::FifteenSeconds));
        assert!(!core.set_lock_on_screen_sleep(false));

        let idle = core.activity(1);
        assert_eq!(idle.effects, vec![Effect::WakeAt { at_ms: 300_001 }]);
        let token = write_token(copy_for_test(&core).unwrap());
        let copied = core.report(
            Outcome::ClipboardWritten {
                token,
                owner: Some("synthetic-copy".into()),
            },
            1000,
        );
        assert_eq!(copied.effects, vec![Effect::WakeAt { at_ms: 31_000 }]);
        assert!(
            core.system_event(SystemEvent::WillSleep)
                .events
                .contains(&Event::Locked(LockReason::Sleep))
        );
    }

    #[test]
    fn settings_shorten_existing_deadlines_without_resetting_their_anchors() {
        let dir = crate::recent::tests::temp_dir();
        let core = unlocked(0);
        core.start(dir.clone());
        let token = write_token(copy_for_test(&core).unwrap());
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
        let token = write_token(copy_for_test(&core).unwrap());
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

        let token = write_token(copy_for_test(&core).unwrap());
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
        let token = write_token(copy_for_test(&core).unwrap());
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
        assert!(copy_for_test(&core).is_err());
    }
}
