//! 会话生命周期：解锁、锁定、epoch 撤销、空闲自动锁定、剪贴板清除计划。
//! 平台操作以效果指令返回；宿主执行后经 [`Core::report`] 原样交回结果与 token。
//! 时间由调用方传入（毫秒），Rust 决定截止时间，平台不比较 token。

pub(crate) mod access;
pub mod close;
pub mod draft;
mod export;
pub mod generator;
pub mod save;
pub mod structure;
pub mod totp;
pub mod workspace;
pub mod workspace_media;
use access::*;
use keelune_platform::*;

#[cfg(test)]
use std::path::Path;
use std::path::PathBuf;
use std::sync::{Mutex, OnceLock};

use keepass::Database;
use zeroize::Zeroizing;

use crate::kdbx::{self, ReadError};
use crate::recent::{QuickUnlock, RecentVault, RecentVaults};

fn file_error(e: FileError) -> OpenError {
    match e {
        FileError::NotFound => OpenError::NotFound,
        FileError::PermissionDenied => OpenError::PermissionDenied,
        FileError::TooLarge => OpenError::Read(ReadError::TooLarge),
        FileError::OutcomeUncertain => OpenError::OutcomeUncertain,
        FileError::AlreadyExists => OpenError::AlreadyExists,
        FileError::Unsupported => OpenError::Unsupported,
        FileError::InvalidReference | FileError::Io => OpenError::Io,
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
        claimed: bool,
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
    AlreadyExists,
    Unsupported,
    OutcomeUncertain,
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
#[derive(Debug, PartialEq, Eq)]
pub enum Event {
    AccessChanged,
    Unlocked,
    Locked(LockReason),
    ClipboardCleared,
    ClipboardCopied,
    ClipboardCopyFailed,
    WebsiteOpenFailed,
    AttachmentExported,
    AttachmentExportFailed(FileError),
    AttachmentPicker(draft::AttachmentPickerStatus),
    Save(save::Event),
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
        self.events.iter().any(|event| match event {
            Event::Save(save) => save.changes_visible_state(),
            Event::AttachmentPicker(_) => false,
            _ => true,
        })
    }
}

/// Creation is not registered until an authenticated readback.
struct PendingCreate {
    epoch: u64,
    token: Token,
    name: String,
    phase: CreatePhase,
}

enum CreatePhase {
    Picking {
        bytes: Zeroizing<Vec<u8>>,
        digest: Zeroizing<[u8; 32]>,
    },
    Writing {
        grant: String,
        digest: Zeroizing<[u8; 32]>,
        claimed: bool,
    },
    Reading {
        created: CreatedFile,
        digest: Zeroizing<[u8; 32]>,
    },
    Verifying {
        reference: String,
    },
}

struct PendingUrl {
    token: Token,
    claimed: bool,
}

struct Clip {
    claimed: bool,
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
    structure_command: Option<structure::Pending>,
    structure_history: structure::Ledger,
    drafts: draft::Store,
    draft_picker: Option<draft::attachment_picker::PendingPicker>,
    credential_picker: save::credential_picker::CredentialPicker,
    settings_preview: Option<save::SettingsPreview>,
    pending_url: Option<PendingUrl>,
    pending_export: Option<export::PendingExport>,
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
    pending_save: Option<save::Pending>,
    save_block: Option<save::SaveBlock>,
    close_request: Option<close::PendingClose>,
    completed_close_requests: std::collections::VecDeque<String>,
    clip: Option<Clip>,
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
        if let Some(PendingQuick::Enable {
            token,
            quick,
            claimed: true,
            ..
        }) = self.quick.take()
        {
            self.retired_writes.insert(token, quick.account);
        }
    }

    fn lock(&mut self, reply: &mut Reply, reason: LockReason) -> Vec<String> {
        self.epoch += 1;
        self.revoke_access();
        let mut refs: Vec<_> = self.revoke_creation(reply).into_iter().collect();
        self.save_block = None;
        self.revoke_quick();
        let unlocked = self.unlocked.take();
        let was_unlocked = unlocked.is_some();
        if let Some(mut unlocked) = unlocked {
            if let Some(picker) = unlocked.draft_picker.take() {
                refs.extend(picker.cleanup());
            }
            unlocked.discard_export(reply);
            refs.extend(unlocked.credential_picker.cleanup());
        }
        self.revoke_save(reply);
        if let Some(clip) = self.clip.take()
            && let Some(owner) = clip.owner
        {
            reply.effects.push(Effect::ClipboardClearIfToken {
                clipboard_token: owner,
            });
        }
        if was_unlocked || (reason != LockReason::Switched && self.access.target.is_some()) {
            reply.events.push(Event::Locked(reason));
        }
        refs
    }
}

struct LocalData {
    workspace: workspace::WorkspaceMetadata,
    recent: RecentVaults,
    recent_corrupt: bool,
    settings: crate::AppSettings,
}

/// 单库会话主机。所有方法线程安全。
pub struct Core {
    state: Mutex<State>,
    local_data: OnceLock<LocalData>,
    supports_safe_save: bool,
}

impl Default for Core {
    fn default() -> Self {
        Self::new()
    }
}

impl Core {
    pub fn new() -> Self {
        Self::initialize(false)
    }

    /// For a host whose atomic replacement path has passed acceptance.
    /// A writable file descriptor alone does not provide this capability.
    pub fn with_safe_save() -> Self {
        Self::initialize(true)
    }

    fn initialize(supports_safe_save: bool) -> Self {
        Self {
            state: Mutex::new(State {
                idle_ms: DEFAULT_IDLE_MS,
                clipboard_ms: DEFAULT_CLIPBOARD_MS,
                lock_on_system: true,
                ..State::default()
            }),
            local_data: OnceLock::new(),
            supports_safe_save,
        }
    }

    /// 加载应用设置与最近列表。返回 true 表示最近列表损坏、已按空列表处理。
    /// 只第一次调用生效。
    fn load_app_data(&self, app_data_dir: PathBuf) -> bool {
        self.local_data
            .get_or_init(|| {
                let settings = crate::AppSettings::load(app_data_dir.clone());
                let workspace = workspace::WorkspaceMetadata::load(app_data_dir.clone());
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
            bytes: encode_quick(quick.version, &digest),
            token,
        });
        s.quick = Some(PendingQuick::Enable {
            token,
            id: vault.id.clone(),
            quick,
            claimed: false,
        });
    }

    fn disable_enrollment(&self, s: &mut State, vault: &RecentVault, reply: &mut Reply) {
        s.revoke_quick();
        self.cancel_quick_file(s, reply);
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
            reply.effects.push(Effect::KeychainDelete {
                token: s.token(),
                account: q.account,
            });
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
                    reply.effects.push(Effect::KeychainDelete {
                        token: s.token(),
                        account,
                    });
                }
                return reply;
            }
            if !matches!(&s.quick,Some(PendingQuick::Enable{token:t,claimed:true,..}) if *t==token)
            {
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
                    token: s.token(),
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
                            token: s.token(),
                            account: old.account,
                        });
                    }
                    reply.events.push(Event::QuickUnlockEnabled);
                }
                Err(_) => {
                    reply.effects.push(Effect::KeychainDelete {
                        token: s.token(),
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
                    if e != KeychainError::Cancelled && s.access.started {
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
                        token: s.token(),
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

    fn finish_sweep(&self, token: Token, result: Result<Vec<String>, KeychainError>) -> Reply {
        self.with(|s| {
            let mut reply = Reply::default();
            if s.sweep != Some(token) || s.access.stopped {
                return reply;
            }
            s.sweep = None;
            let Ok(accounts) = result else { return reply };
            if let Some(recent) = self.recent() {
                let mut keep: std::collections::HashSet<String> =
                    recent.quick_unlock_accounts().into_iter().collect();
                if let Some(PendingQuick::Enable { quick, .. }) = &s.quick {
                    keep.insert(quick.account.clone());
                }
                for account in accounts {
                    if !keep.contains(&account) {
                        reply.effects.push(Effect::KeychainDelete {
                            token: s.token(),
                            account,
                        });
                    }
                }
            }
            reply
        })
    }

    /// Encode before asking for a destination. The picker does not create a file.
    pub fn create_vault(&self, name: &str, password: &str) -> Reply {
        self.track_access(|| {
            let mut reply = Reply::default();
            let Some(epoch) = self.with(|state| {
                (state.access.started
                    && !state.access.stopped
                    && state.create.is_none()
                    && matches!(state.phase(), AccessPhase::Locked | AccessPhase::Welcome))
                .then_some(state.epoch)
            }) else {
                reply.events.push(Event::CreateFailed(OpenError::Busy));
                return reply;
            };
            let bytes = match kdbx::create(name, password) {
                Ok(bytes) => Zeroizing::new(bytes),
                Err(error) => {
                    reply.events.push(Event::CreateFailed(match error {
                        kdbx::CreateError::EmptyPassword => OpenError::EmptyPassword,
                        kdbx::CreateError::PasswordTooLong => {
                            OpenError::Read(ReadError::PasswordTooLong)
                        }
                        kdbx::CreateError::Encode => OpenError::Io,
                    }));
                    return reply;
                }
            };
            self.with(|state| {
                if state.epoch != epoch || state.access.stopped {
                    return;
                }
                if state.create.is_some()
                    || !matches!(state.phase(), AccessPhase::Locked | AccessPhase::Welcome)
                {
                    reply.events.push(Event::CreateFailed(OpenError::Busy));
                    return;
                }
                let token = state.token();
                let name = name.trim().to_owned();
                let suggested_name = if name.is_empty() {
                    "密码库.kdbx".into()
                } else {
                    format!("{name}.kdbx")
                };
                state.create = Some(PendingCreate {
                    epoch,
                    token,
                    name,
                    phase: CreatePhase::Picking {
                        bytes,
                        digest: password_digest(password),
                    },
                });
                reply.effects.push(Effect::PickSaveFile {
                    token,
                    suggested_name,
                    extensions: vec!["kdbx".into()],
                });
            });
            reply
        })
    }

    fn report_creation(&self, outcome: Outcome, now_ms: u64) -> Reply {
        let mut reply = Reply::default();
        let readback = self.with(|state| {
            let token = match &outcome {
                Outcome::SaveFilePicked { token, .. } | Outcome::NewFileWritten { token, .. } | Outcome::FileRead { token, .. } => *token,
                _ => return None,
            };
            let ready = state.create.as_ref().is_some_and(|create| {
                create.token == token && create.epoch == state.epoch && matches!((&create.phase, &outcome),
                    (CreatePhase::Picking { .. }, Outcome::SaveFilePicked { .. })
                    | (CreatePhase::Writing { claimed: true, .. }, Outcome::NewFileWritten { .. })
                    | (CreatePhase::Reading { .. }, Outcome::FileRead { .. }))
            });
            if !ready {
                match outcome {
                    Outcome::SaveFilePicked { result: Ok(Some(grant)), .. } => {
                        if !state.create.as_ref().is_some_and(|c| matches!(&c.phase, CreatePhase::Writing { grant: live, .. } if live == &grant.token))
                            && !state.unlocked.as_ref().and_then(|vault| vault.pending_export.as_ref()).is_some_and(|export| export.uses_grant(&grant.token)) {
                            reply.effects.push(Effect::DiscardSaveGrant { grant: grant.token });
                        }
                    }
                    Outcome::NewFileWritten { result: Ok(created), .. } => self.release_access_refs(state, vec![created.reference], &mut reply),
                    _ => {}
                }
                return None;
            }
            let mut create = state.create.take().expect("validated creation");
            match (create.phase, outcome) {
                (CreatePhase::Picking { bytes, digest }, Outcome::SaveFilePicked { result: Ok(Some(grant)), .. }) => {
                    create.token = state.token();
                    create.phase = CreatePhase::Writing { grant: grant.token.clone(), digest, claimed: false };
                    reply.effects.push(Effect::WriteNewFile { token: create.token, grant: grant.token, bytes });
                    state.create = Some(create);
                }
                (CreatePhase::Writing { digest, .. }, Outcome::NewFileWritten { result: Ok(created), .. }) => {
                    create.token = state.token();
                    reply.effects.push(Effect::ReadFile { token: create.token, reference: created.reference.clone(), max_bytes: kdbx::MAX_DATABASE_BYTES as u64 });
                    create.phase = CreatePhase::Reading { created, digest };
                    state.create = Some(create);
                }
                (CreatePhase::Reading { created, digest }, Outcome::FileRead { result: Ok(read), .. }) => {
                    create.phase = CreatePhase::Verifying { reference: created.reference.clone() };
                    state.create = Some(create);
                    return Some((token, created, digest, read));
                }
                (CreatePhase::Reading { created, .. }, Outcome::FileRead { result: Err(error), .. }) => {
                    self.release_access_refs(state, vec![created.reference], &mut reply);
                    reply.events.push(Event::CreateFailed(file_error(error)));
                }
                (_, Outcome::SaveFilePicked { result: Err(error), .. } | Outcome::NewFileWritten { result: Err(error), .. }) => {
                    reply.events.push(Event::CreateFailed(file_error(error)));
                }
                _ => {}
            }
            None
        });
        if let Some((token, created, digest, read)) = readback {
            let verified = (|| {
                if created.identity.is_some() && created.identity != read.identity {
                    return Err(OpenError::OutcomeUncertain);
                }
                kdbx::read_with_factors(&read.bytes, &digest, None).map_err(OpenError::Read)?;
                Ok((
                    kdbx::inspect_header(&read.bytes).map_err(OpenError::Read)?,
                    kdbx::inspect_kdf(&read.bytes).map_err(OpenError::Read)?,
                ))
            })();
            self.with(|state| {
                if let Some(create) = state.create.take_if(|create| {
                    create.token == token && matches!(create.phase, CreatePhase::Verifying { .. })
                }) {
                    match verified {
                        Ok((minor, kdf)) => self.record_created(
                            state,
                            &FileSelection {
                                reference: created.reference.clone(),
                                display_name: created.display_name,
                                directory: created.directory,
                                writable: read.writable,
                            },
                            CheckedHeader {
                                identity: read.identity,
                                minor,
                                kdf: Some(kdf),
                                name: Some(create.name),
                            },
                            now_ms,
                            &mut reply,
                        ),
                        Err(error) => reply.events.push(Event::CreateFailed(error)),
                    }
                }
                self.release_access_refs(state, vec![created.reference], &mut reply);
            });
        }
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
        self.track_access(|| {
            let mut reply = self.system_event_inner(event);
            if event == SystemEvent::DidWake {
                reply.effects.extend(self.with(|state| state.wake()));
            }
            reply
        })
    }
    fn system_event_inner(&self, event: SystemEvent) -> Reply {
        self.with(|s| {
            let mut reply = Reply::default();
            if matches!(event, SystemEvent::AppActivated | SystemEvent::DidWake) && s.access.started
            {
                s.refresh_capability(&mut reply);
            }
            let locks = matches!(event, SystemEvent::ScreenLocked | SystemEvent::WillSleep);
            if locks && s.lock_on_system {
                let reason = match event {
                    SystemEvent::WillSleep => LockReason::Sleep,
                    _ => LockReason::ScreenLocked,
                };
                self.lock_state(s, &mut reply, reason);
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
    fn lock_state(&self, state: &mut State, reply: &mut Reply, reason: LockReason) {
        let refs = state.lock(reply, reason);
        if !refs.is_empty() {
            self.release_access_refs(state, refs, reply);
        }
    }

    fn lock_inner(&self) -> Reply {
        self.with(|s| {
            let mut reply = Reply::default();
            self.lock_state(s, &mut reply, LockReason::Manual);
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

    /// Route the receipt to the operation that issued its token.
    pub fn report(&self, outcome: Outcome, now_ms: u64) -> Reply {
        self.track_access(|| self.report_inner(outcome, now_ms))
    }

    fn report_inner(&self, outcome: Outcome, now_ms: u64) -> Reply {
        enum Receiver {
            Access,
            Create,
            Export,
            Attachment,
            Credential,
            Save,
        }
        let route = match &outcome {
            Outcome::FileRead { token, .. } | Outcome::OpenFilePicked { token, .. } => {
                Some(self.with(|state| {
                    if matches!(outcome, Outcome::FileRead { .. }) {
                        if state
                            .create
                            .as_ref()
                            .is_some_and(|create| create.token == *token)
                        {
                            return Receiver::Create;
                        }
                        if state
                            .pending_save
                            .as_ref()
                            .is_some_and(|save| save.receipt_token() == *token)
                        {
                            return Receiver::Save;
                        }
                    }
                    if let Some(vault) = &state.unlocked {
                        if vault
                            .draft_picker
                            .as_ref()
                            .and_then(|picker| picker.receipt_token())
                            == Some(*token)
                        {
                            return Receiver::Attachment;
                        }
                        if vault.credential_picker.owns_token(*token) {
                            return Receiver::Credential;
                        }
                    }
                    Receiver::Access
                }))
            }
            Outcome::ReferenceCreated { .. } => Some(Receiver::Access),
            Outcome::FileReplaced { .. } => Some(Receiver::Save),
            Outcome::SaveFilePicked { token, .. } | Outcome::NewFileWritten { token, .. } => {
                Some(self.with(|state| {
                    if state
                        .unlocked
                        .as_ref()
                        .and_then(|vault| vault.pending_export.as_ref())
                        .is_some_and(|export| export.receipt_token() == *token)
                    {
                        Receiver::Export
                    } else {
                        Receiver::Create
                    }
                }))
            }
            _ => None,
        };
        match route {
            Some(Receiver::Access) => return self.report_access_receipt(outcome, now_ms),
            Some(Receiver::Create) => return self.report_creation(outcome, now_ms),
            Some(Receiver::Export) => return self.report_export_receipt(outcome),
            Some(Receiver::Attachment) => return self.report_attachment_receipt(outcome),
            Some(Receiver::Credential) => {
                return self.with(|state| self.receive_credential_picker(state, outcome));
            }
            Some(Receiver::Save) => return self.report_save_receipt(outcome),
            None => {}
        }
        let mut reply = Reply::default();
        match outcome {
            Outcome::BiometricCapability { token, method } => self.with(|s| {
                if s.access.capability_query == Some(token) && !s.access.stopped {
                    s.access.capability_query = None;
                    s.access.biometric = method;
                }
            }),
            Outcome::KeychainDeleted { .. } => {} // A failed orphan cleanup is retried at the next sweep.
            Outcome::KeychainStored { token, result } => {
                return self.finish_quick_store(token, result);
            }
            Outcome::KeychainRead { token, result } => {
                return self.finish_quick_read(token, result);
            }
            Outcome::KeychainListed { token, result } => return self.finish_sweep(token, result),
            Outcome::ClipboardWritten {
                token,
                clipboard_token,
            } => self.with(|s| {
                match s.clip.as_mut() {
                    Some(clip) if clip.token == token && clip.claimed && !clip.acknowledged => {
                        clip.acknowledged = true;
                        reply.events.push(if clipboard_token.is_some() {
                            Event::ClipboardCopied
                        } else {
                            Event::ClipboardCopyFailed
                        });
                        clip.owner = clipboard_token;
                        clip.written_at_ms = now_ms;
                        clip.clear_at_ms = now_ms.saturating_add(s.clipboard_ms);
                    }
                    Some(clip) if clip.token == token && clip.acknowledged => {}
                    _ => {
                        if let Some(clipboard_token) = clipboard_token {
                            reply
                                .effects
                                .push(Effect::ClipboardClearIfToken { clipboard_token });
                        }
                    }
                }
                reply.effects.extend(s.wake());
            }),
            Outcome::UrlOpened { token, opened } => self.with(|s| {
                if let Some(vault) = s.unlocked.as_mut()
                    && vault
                        .pending_url
                        .take_if(|url| url.token == token && url.claimed)
                        .is_some()
                    && !opened
                {
                    reply.events.push(Event::WebsiteOpenFailed);
                }
            }),
            Outcome::Woke => self.with(|s| {
                if s.unlocked.as_ref().is_some_and(|u| now_ms >= u.lock_at_ms) {
                    self.lock_state(s, &mut reply, LockReason::Idle);
                }
                if s.clip
                    .as_ref()
                    .is_some_and(|c| c.owner.is_some() && now_ms >= c.clear_at_ms)
                    && let Some(clipboard_token) = s.clip.take().and_then(|c| c.owner)
                {
                    reply
                        .effects
                        .push(Effect::ClipboardClearIfToken { clipboard_token });
                    reply.events.push(Event::ClipboardCleared);
                }
                reply.effects.extend(s.wake());
            }),
            _ => unreachable!("file receipts use the owning operation"),
        }
        reply
    }

    /// Claim one live irreversible effect immediately before dispatch to the OS.
    pub fn claim_effect(&self, token: Token) -> bool {
        self.with(|state| {
            if state.access.stopped {
                return false;
            }
            if let Some(clip) = state.clip.as_mut().filter(|clip| clip.token == token) {
                return !std::mem::replace(&mut clip.claimed, true);
            }
            if let Some(url) = state
                .unlocked
                .as_mut()
                .and_then(|vault| vault.pending_url.as_mut())
                .filter(|url| url.token == token)
            {
                return !std::mem::replace(&mut url.claimed, true);
            }
            if let Some(PendingQuick::Enable {
                token: active,
                claimed,
                ..
            }) = &mut state.quick
                && *active == token
            {
                return !std::mem::replace(claimed, true);
            }
            if let Some(create) = state
                .create
                .as_mut()
                .filter(|create| create.token == token && create.epoch == state.epoch)
                && let CreatePhase::Writing { claimed, .. } = &mut create.phase
            {
                return !std::mem::replace(claimed, true);
            }
            state.claim_save_effect(token) || state.claim_export_effect(token)
        })
    }
}

impl State {
    fn creation_retains(&self, reference: &str) -> bool {
        self.create
            .as_ref()
            .is_some_and(|create| match &create.phase {
                CreatePhase::Reading { created, .. } => created.reference == reference,
                CreatePhase::Verifying { reference: active } => active == reference,
                _ => false,
            })
    }

    fn revoke_creation(&mut self, reply: &mut Reply) -> Option<String> {
        match self.create.take()?.phase {
            CreatePhase::Writing {
                grant,
                claimed: false,
                ..
            } => {
                reply.effects.push(Effect::DiscardSaveGrant { grant });
                None
            }
            CreatePhase::Reading { created, .. } => Some(created.reference),
            _ => None,
        }
    }

    fn copy_text(&mut self, text: Zeroizing<String>) -> Result<Reply, OpenError> {
        if self.unlocked.is_none() {
            return Err(OpenError::StaleSession);
        }
        let token = self.token();
        let mut effects = vec![];
        if let Some(owner) = self.clip.take().and_then(|c| c.owner) {
            effects.push(Effect::ClipboardClearIfToken {
                clipboard_token: owner,
            });
        }
        self.clip = Some(Clip {
            token,
            claimed: false,
            acknowledged: false,
            owner: None,
            written_at_ms: 0,
            clear_at_ms: u64::MAX,
        });
        effects.push(Effect::ClipboardWrite {
            token,
            text,
            concealed: true,
        });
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
        if let Some(Effect::ClipboardWrite { token, .. }) = reply.effects.last() {
            assert!(core.claim_effect(*token));
            assert!(!core.claim_effect(*token));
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
        let read = |reply: Reply| {
            let token = reply
                .effects
                .into_iter()
                .find_map(|e| match e {
                    Effect::ReadFile { token, .. } => Some(token),
                    _ => None,
                })
                .unwrap();
            core.report(
                Outcome::FileRead {
                    token,
                    result: Ok(FileRead {
                        bytes: Zeroizing::new(std::fs::read(&file).unwrap()),
                        identity: Some(FileIdentity {
                            scope: "test".into(),
                            value: "fixture".into(),
                        }),
                        writable: Some(true),
                    }),
                },
                now,
            )
        };
        let opened = core.submit_access(AccessIntent::OpenFile);
        let token = opened
            .effects
            .into_iter()
            .find_map(|e| match e {
                Effect::PickOpenFile { token, .. } => Some(token),
                _ => None,
            })
            .unwrap();
        let picked = core.report(
            Outcome::OpenFilePicked {
                token,
                result: Ok(Some(FileSelection {
                    reference: "test-ref".into(),
                    display_name: "fixture.kdbx".into(),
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
                clipboard_token: Some("copy".into()),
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
                clipboard_token: Some("synthetic-copy".into()),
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
                clipboard_token: Some("copy".into()),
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
                Effect::ClipboardClearIfToken {
                    clipboard_token: "copy".into()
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
                clipboard_token: Some("c1".into()),
            },
            0,
        );
        let r = core.report(Outcome::Woke, DEFAULT_CLIPBOARD_MS);
        assert!(r.effects.contains(&Effect::ClipboardClearIfToken {
            clipboard_token: "c1".into()
        }));
        assert_eq!(r.events, vec![Event::ClipboardCleared]);

        let token = write_token(copy_for_test(&core).unwrap());
        core.report(
            Outcome::ClipboardWritten {
                token,
                clipboard_token: Some("c2".into()),
            },
            0,
        );
        let r = core.lock();
        assert_eq!(
            r.effects,
            vec![Effect::ClipboardClearIfToken {
                clipboard_token: "c2".into()
            }]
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
                clipboard_token: Some("c3".into()),
            },
            0,
        );
        assert_eq!(
            r.effects,
            vec![Effect::ClipboardClearIfToken {
                clipboard_token: "c3".into()
            }]
        );
        assert!(copy_for_test(&core).is_err());
    }
}
