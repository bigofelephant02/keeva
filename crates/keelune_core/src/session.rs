//! 会话生命周期：解锁、锁定、epoch 撤销、空闲自动锁定、剪贴板清除计划。
//! 平台操作以效果指令返回；宿主执行后经 [`Core::report`] 原样交回结果与 token。
//! 时间由调用方传入（毫秒），Rust 决定截止时间，平台不比较 token。

pub(crate) mod access;
#[path = "autofill/connection.rs"]
pub(crate) mod autofill_connection;
#[path = "autofill/controller.rs"]
mod autofill_controller;
mod clipboard;
pub mod close;
mod create;
pub mod draft;
mod dropbox_auth;
mod export;
pub mod generator;
pub mod menu;
mod receipt_diagnostics;
mod remote;
pub mod save;
pub mod structure;
pub mod totp;
pub mod workspace;
pub mod workspace_media;
use access::*;
use create::PendingCreate;
pub use create::{CreateDestination, CreatedKeyFileState};
use keelune_platform::*;

#[cfg(test)]
use std::path::Path;
use std::path::PathBuf;
use std::sync::{Arc, Mutex, OnceLock};

use keepass::Database;
use zeroize::{Zeroize, Zeroizing};

use crate::connections::{ConnectionKind, ConnectionRecord, ConnectionsStore};
use crate::diagnostics::{
    DIAGNOSTIC_EXPORT_EXTENSION, DIAGNOSTIC_EXPORT_SUGGESTED_NAME, DIAGNOSTICS_DIR_NAME,
    DiagnosticClearError, DiagnosticEvent, DiagnosticExportError, DiagnosticExportOutcome,
    DiagnosticLevel, DiagnosticLogger, DiagnosticOp, DiagnosticOutcome, DiagnosticReason,
    DiagnosticStage, DiagnosticStatus, reason_from_file_error, reason_from_keychain_error,
};
use crate::kdbx::{self, ReadError};
use crate::recent::{QuickUnlock, RecentVault, RecentVaults};
use crate::remote::{ConnectionSummary, CoreConfig, RemoteError, WebDavSecret};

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
        op_id: u64,
        id: String,
        quick: QuickUnlock,
        claimed: bool,
    },
    Unlock {
        token: Token,
        op_id: u64,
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

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ClipboardSource {
    Entry,
    History,
    Generator,
}

#[derive(Debug, PartialEq, Eq)]
pub enum ClipboardField {
    Username,
    Password,
    Url,
    Notes,
    Totp,
    GeneratedPassword,
    Custom(String),
}

impl ClipboardField {
    fn from_key(key: &str) -> Self {
        use keepass::db::fields;
        match key {
            fields::USERNAME => Self::Username,
            fields::PASSWORD => Self::Password,
            fields::URL => Self::Url,
            fields::NOTES => Self::Notes,
            key => Self::Custom(key.to_owned()),
        }
    }
}

#[derive(Debug, PartialEq, Eq)]
pub struct ClipboardCopyInfo {
    pub source: ClipboardSource,
    pub field: ClipboardField,
    pub clear_after_ms: u64,
}

/// 状态变化通知，UI 据此刷新。
#[derive(Debug, PartialEq, Eq)]
pub enum Event {
    ConnectionsChanged,
    RemoteBrowseChanged,
    RemoteBrowseFailed(RemoteError),
    DropboxAuthCancelled,
    ConnectionFailed(RemoteError),
    AutofillChanged,
    WebTotpBindChanged,
    AccessChanged,
    Unlocked,
    Locked(LockReason),
    ClipboardCleared,
    ClipboardCopied(ClipboardCopyInfo),
    ClipboardCopyFailed,
    WebsiteOpenFailed,
    AttachmentExported,
    AttachmentExportFailed(FileError),
    AttachmentPicker(draft::AttachmentPickerStatus),
    TotpSetup(draft::TotpSetupStatus),
    Save(save::Event),
    /// 最近记录或设备登记持久化失败。
    RecentSaveFailed,
    /// 新建的库已写盘并读回校验，已进入最近列表。
    Created,
    CreateFailed {
        error: OpenError,
        key_file: Option<CreatedKeyFileState>,
    },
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
    fn append(&mut self, mut other: Reply) {
        self.effects.append(&mut other.effects);
        self.events.append(&mut other.events);
    }
    pub fn changed(&self) -> bool {
        self.events.iter().any(|event| match event {
            Event::Save(save) => save.changes_visible_state(),
            Event::AttachmentPicker(_) | Event::TotpSetup(_) => false,
            _ => true,
        })
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum PendingConnectionMode {
    Create,
    Update,
}

struct PendingConnection {
    token: Token,
    epoch: u64,
    record: ConnectionRecord,
    claimed: bool,
    mode: PendingConnectionMode,
}

struct RetiredConnectionWrite {
    account: String,
    mode: PendingConnectionMode,
}

struct PendingUrl {
    token: Token,
    claimed: bool,
}

struct Clip {
    claimed: bool,
    pending_feedback: Option<(ClipboardSource, ClipboardField)>,
    token: Token,
    op_id: u64,
    owner: Option<String>,
    vault_id: Option<String>,
    written_at_ms: u64,
    clear_at_ms: u64,
}

impl Clip {
    fn finish_write(
        &mut self,
        owner: Option<String>,
        now_ms: u64,
        timeout_ms: u64,
    ) -> Option<Event> {
        let (source, field) = self.pending_feedback.take()?;
        let Some(owner) = owner else {
            return Some(Event::ClipboardCopyFailed);
        };
        self.owner = Some(owner);
        self.written_at_ms = now_ms;
        self.clear_at_ms = now_ms.saturating_add(timeout_ms);
        Some(Event::ClipboardCopied(ClipboardCopyInfo {
            source,
            field,
            clear_after_ms: self.clear_at_ms - now_ms,
        }))
    }
}

struct Unlocked {
    workspace: String,
    generator: Option<generator::Candidate>,
    draft_auth: Option<draft::Authenticated>,
    source_mode: crate::remote::SourceMode,
    structure_command: Option<structure::Pending>,
    structure_history: structure::Ledger,
    drafts: draft::Store,
    draft_picker: Option<draft::attachment_picker::PendingPicker>,
    totp_setup: Option<draft::totp_setup::PendingTotpSetup>,
    credential_picker: save::credential_picker::CredentialPicker,
    settings_preview: Option<save::SettingsPreview>,
    last_positive_history_items: Option<isize>,
    last_positive_history_size: Option<isize>,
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

struct PendingDiagnosticExport {
    token: Token,
    op_id: u64,
    phase: DiagnosticExportPhase,
}

enum DiagnosticExportPhase {
    Choosing,
    Writing { grant: String, claimed: bool },
}

impl PendingDiagnosticExport {
    fn receipt_token(&self) -> Token {
        self.token
    }

    fn uses_grant(&self, grant: &str) -> bool {
        matches!(&self.phase, DiagnosticExportPhase::Writing { grant: live, .. } if live == grant)
    }
}

struct HttpTaskLease {
    epoch: u64,
    mutating: bool,
    claimed: bool,
}

#[derive(Default)]
struct State {
    autofill_unlock: crate::autofill::requests::UnlockSlot,
    access: AccessState,
    epoch: u64,
    next_token: Token,
    active_http_tasks: std::collections::HashMap<Token, HttpTaskLease>,
    remote: remote::RemoteState,
    dropbox_auth: dropbox_auth::DropboxAuthState,
    // Runtime application settings. Session transitions never acquire the settings lock.
    dropbox_app_key: Option<String>,
    diagnostics: Arc<DiagnosticLogger>,

    create: Option<PendingCreate>,
    retired_new_writes: std::collections::HashMap<Token, String>,
    pending_diagnostic_export: Option<PendingDiagnosticExport>,
    last_diagnostic_export: Option<DiagnosticExportOutcome>,
    standalone_generator: Option<generator::Candidate>,
    unlocked: Option<Unlocked>,
    pending_save: Option<save::Pending>,
    verified_web_totp_save: Option<save::VerifiedWebTotpSave>,
    failed_web_totp_save: Option<(String, &'static str)>,
    save_block: Option<save::SaveBlock>,
    close_request: Option<close::PendingClose>,
    menus: menu::Bindings,
    completed_close_requests: std::collections::VecDeque<String>,
    clip: Option<Clip>,
    pending_timeout_notice: Option<Token>,
    receipt_diagnostics: receipt_diagnostics::ReceiptDiagnostics,
    idle_ms: u64,
    clipboard_ms: u64,
    /// 锁屏或睡眠时锁定（应用设置，默认开启）。
    lock_on_system: bool,
    quick: Option<PendingQuick>,
    pending_connection: Option<PendingConnection>,
    retired_connection_writes: std::collections::HashMap<Token, RetiredConnectionWrite>,
    connection_deletes: std::collections::HashSet<Token>,
    retired_writes: std::collections::HashMap<Token, String>,
    /// 进行中的孤立条目清理（KeychainList 的 token）。
    sweep: Option<Token>,
}

impl State {
    fn has_unlocked_dropbox_vault(&mut self) -> bool {
        self.unlocked.is_some()
            && self.access.target.as_ref().is_some_and(|target| {
                target.source.kind() == crate::remote::VaultSourceKind::Dropbox
            })
    }

    fn token(&mut self) -> Token {
        self.next_token += 1;
        self.next_token
    }

    // Remote producers in slices 5 and 6 register their own operation tokens.
    #[allow(dead_code)]
    fn register_http_task(&mut self, token: Token, mutating: bool) {
        self.active_http_tasks
            .entry(token)
            .or_insert(HttpTaskLease {
                epoch: self.epoch,
                mutating,
                claimed: false,
            });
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

    fn connection_credentials_busy(&self, connection_id: &str) -> bool {
        self.pending_connection.as_ref().is_some_and(|pending| {
            pending.mode == PendingConnectionMode::Update
                && pending.record.connection_id == connection_id
        }) || self.dropbox_auth.reauthorizing(connection_id)
    }

    fn revoke_connection(&mut self) {
        if let Some(pending) = self.pending_connection.take()
            && pending.claimed
        {
            self.retired_connection_writes.insert(
                pending.token,
                RetiredConnectionWrite {
                    account: pending.record.keychain_account,
                    mode: pending.mode,
                },
            );
        }
    }

    fn revoke_quick(&mut self) {
        let (token, op, op_id, vault_id) = match self.quick.take() {
            Some(PendingQuick::Enable {
                token,
                op_id,
                id,
                quick,
                claimed: true,
            }) => {
                self.retired_writes.insert(token, quick.account);
                (token, DiagnosticOp::QuickUnlockEnroll, op_id, id)
            }
            Some(PendingQuick::Unlock {
                token, op_id, id, ..
            }) => (token, DiagnosticOp::UnlockQuick, op_id, id),
            _ => return,
        };
        self.receipt_diagnostics
            .remember(token, op, op_id, Some(vault_id));
    }

    fn record_late_receipt(
        &mut self,
        token: Token,
        op: DiagnosticOp,
        system_error: Option<SystemErrorDetail>,
    ) {
        if let Some((op_id, vault_id)) = self.receipt_diagnostics.take(token, op) {
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::WARN,
                    op,
                    DiagnosticStage::LateReceipt,
                    DiagnosticOutcome::Revoked,
                    op_id,
                )
                .vault(vault_id)
                .system_error(system_error),
            );
        }
    }

    fn lock(&mut self, reply: &mut Reply, reason: LockReason) -> Vec<String> {
        self.epoch += 1;
        self.active_http_tasks.clear();
        self.remote.revoke();
        self.dropbox_auth.revoke();
        self.autofill_unlock = Default::default();
        self.menus.clear();
        let had_standalone_candidate = self.standalone_generator.take().is_some();
        let vault_id = self.access.target.as_ref().map(|v| v.id.clone());
        let had_unlocked = self.unlocked.is_some();
        let should_log_lock =
            had_unlocked || (reason != LockReason::Switched && vault_id.is_some());
        let lock_reason = match reason {
            LockReason::Manual => DiagnosticReason::LockManual,
            LockReason::Idle => DiagnosticReason::LockIdle,
            LockReason::ScreenLocked => DiagnosticReason::LockScreenLocked,
            LockReason::Sleep => DiagnosticReason::LockSleep,
            LockReason::Switched => DiagnosticReason::LockSwitched,
        };
        let lock_op_id = if should_log_lock {
            let op_id = self.diagnostics.next_op_id();
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::Lock,
                    DiagnosticStage::Request,
                    DiagnosticOutcome::Started,
                    op_id,
                )
                .vault(vault_id.clone())
                .reason(Some(lock_reason)),
            );
            Some(op_id)
        } else {
            None
        };
        self.revoke_access();
        let mut refs = self.revoke_creation(reply);
        self.save_block = None;
        self.revoke_quick();
        self.revoke_connection();
        let unlocked = self.unlocked.take();
        let was_unlocked = unlocked.is_some();
        if let Some(mut unlocked) = unlocked {
            if let Some(picker) = unlocked.draft_picker.take() {
                refs.extend(picker.cleanup());
            }
            if let Some(setup) = unlocked.totp_setup.take() {
                refs.extend(setup.cleanup());
            }
            if let Some(export) = unlocked.pending_export.take() {
                export.revoke(self, reply);
            }
            refs.extend(
                unlocked
                    .credential_picker
                    .cleanup(reply, &mut self.retired_new_writes),
            );
        }
        self.revoke_save(reply);
        self.pending_timeout_notice = None;
        self.retire_clip(lock_reason, &mut reply.effects);
        if had_standalone_candidate
            || was_unlocked
            || (reason != LockReason::Switched && self.access.target.is_some())
        {
            reply.events.push(Event::Locked(reason));
        }
        if let Some(op_id) = lock_op_id {
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::Lock,
                    DiagnosticStage::FinalAllow,
                    DiagnosticOutcome::Allowed,
                    op_id,
                )
                .vault(vault_id)
                .reason(Some(lock_reason)),
            );
        }
        refs
    }

    fn claim_diagnostic_export_effect(&mut self, token: Token) -> bool {
        let Some(export) = self
            .pending_diagnostic_export
            .as_mut()
            .filter(|export| export.token == token)
        else {
            return false;
        };
        if let DiagnosticExportPhase::Writing { claimed, .. } = &mut export.phase {
            !std::mem::replace(claimed, true)
        } else {
            false
        }
    }
}

struct LocalData {
    directory: PathBuf,
    workspace: workspace::WorkspaceMetadata,
    recent: RecentVaults,
    recent_corrupt: bool,
    connections: ConnectionsStore,
    connections_corrupt: bool,
    cache: crate::remote::cache::RemoteCacheStore,
    settings: crate::AppSettings,
}

/// 单库会话主机。所有方法线程安全。
pub struct Core {
    autofill: Mutex<autofill_controller::Service>,
    state: Mutex<State>,
    local_data: OnceLock<LocalData>,
    diagnostics: Arc<DiagnosticLogger>,
    builtin_dropbox_app_key: Option<String>,
}

impl Default for Core {
    fn default() -> Self {
        Self::new()
    }
}

impl Core {
    pub fn new() -> Self {
        Self::with_config(CoreConfig::from_env())
    }

    pub fn with_config(config: CoreConfig) -> Self {
        let diagnostics = Arc::new(DiagnosticLogger::new());
        let builtin_dropbox_app_key = config
            .dropbox_client_id
            .as_deref()
            .and_then(crate::remote::sanitize_dropbox_app_key)
            .map(str::to_owned);
        Self {
            autofill: Mutex::default(),
            state: Mutex::new(State {
                dropbox_app_key: builtin_dropbox_app_key.clone(),
                idle_ms: DEFAULT_IDLE_MS,
                clipboard_ms: DEFAULT_CLIPBOARD_MS,
                lock_on_system: true,
                diagnostics: Arc::clone(&diagnostics),
                ..State::default()
            }),
            local_data: OnceLock::new(),
            diagnostics,
            builtin_dropbox_app_key,
        }
    }

    /// 加载应用设置与最近列表。返回 true 表示最近列表损坏、已按空列表处理。
    /// 只第一次调用生效。
    fn load_app_data(&self, app_data_dir: PathBuf) -> bool {
        self.local_data
            .get_or_init(|| {
                let settings = crate::AppSettings::load(app_data_dir.clone());
                let stored = settings.snapshot();
                self.diagnostics.configure(
                    app_data_dir.join(DIAGNOSTICS_DIR_NAME),
                    stored.diagnostic_logging_enabled,
                );
                let cache = crate::remote::cache::RemoteCacheStore::load(app_data_dir.clone());
                let workspace = workspace::WorkspaceMetadata::load(app_data_dir.clone());
                let (recent, corrupted) = RecentVaults::load(app_data_dir.clone());
                let (connections, connections_corrupt) =
                    ConnectionsStore::load(app_data_dir.clone());
                self.with(|s| {
                    s.change_idle_timeout(stored.idle_timeout);
                    s.change_clipboard_timeout(stored.clipboard_timeout);
                    s.lock_on_system = stored.lock_on_screen_sleep;
                    s.dropbox_app_key = stored
                        .effective_dropbox_app_key(self.builtin_dropbox_app_key.as_deref())
                        .map(str::to_owned);
                });
                LocalData {
                    directory: app_data_dir,
                    workspace,
                    recent,
                    settings,
                    recent_corrupt: corrupted,
                    connections,
                    connections_corrupt,
                    cache,
                }
            })
            .recent_corrupt
    }

    fn recent(&self) -> Option<&RecentVaults> {
        self.local_data.get().map(|local| &local.recent)
    }

    fn connections(&self) -> Option<&ConnectionsStore> {
        self.local_data.get().map(|local| &local.connections)
    }

    pub fn list_connections(&self) -> Vec<ConnectionSummary> {
        self.with(|state| {
            self.connections()
                .map(|store| {
                    store
                        .list()
                        .into_iter()
                        .filter(|record| {
                            record.kind != ConnectionKind::Dropbox
                                || state.dropbox_app_key.is_some()
                        })
                        .map(|record| ConnectionSummary {
                            id: record.connection_id,
                            kind: record.kind,
                            display_name: record.display_name,
                        })
                        .collect()
                })
                .unwrap_or_default()
        })
    }

    pub fn add_webdav_connection(
        &self,
        display_name: String,
        base_url: String,
        username: Zeroizing<String>,
        password: Zeroizing<String>,
    ) -> Result<Reply, RemoteError> {
        self.with(|state| {
            if !state.access.started || state.access.stopped {
                return Err(RemoteError::NotStarted);
            }
            if state.pending_connection.is_some() || state.dropbox_auth.active() {
                return Err(RemoteError::Busy);
            }
            let store = self.connections().ok_or(RemoteError::NotStarted)?;
            if !store.is_complete() {
                return Err(RemoteError::Storage);
            }
            let display_name = display_name.trim().to_owned();
            if display_name.is_empty() {
                return Err(RemoteError::InvalidConnection);
            }
            let base_url = crate::remote::normalize_webdav_base_url(&base_url)?;
            let mut secret = WebDavSecret {
                username: username.to_string(),
                password,
            };
            let encoded = serde_json::to_vec(&secret);
            secret.username.zeroize();
            let bytes = Zeroizing::new(encoded.map_err(|_| RemoteError::Storage)?);
            let connection_id = uuid::Uuid::new_v4().to_string();
            let account = format!("remote-connection-v1:{connection_id}");
            let token = state.token();
            state.pending_connection = Some(PendingConnection {
                token,
                epoch: state.epoch,
                claimed: false,
                mode: PendingConnectionMode::Create,
                record: ConnectionRecord {
                    connection_id,
                    kind: ConnectionKind::WebDav,
                    display_name,
                    webdav_base_url: Some(base_url),
                    dropbox_account_id: None,
                    keychain_account: account.clone(),
                },
            });
            Ok(Reply {
                effects: vec![Effect::KeychainPut {
                    token,
                    account,
                    bytes,
                    policy: KeychainPolicy::WhenUnlockedThisDeviceOnly,
                }],
                events: Vec::new(),
            })
        })
    }

    /// Replace only the credential of an existing WebDAV connection.
    pub fn update_webdav_credentials(
        &self,
        connection_id: &str,
        username: Zeroizing<String>,
        password: Zeroizing<String>,
    ) -> Result<Reply, RemoteError> {
        self.with(|state| {
            if !state.access.started || state.access.stopped {
                return Err(RemoteError::NotStarted);
            }
            if state.pending_connection.is_some() || state.dropbox_auth.active() {
                return Err(RemoteError::Busy);
            }
            let store = self.connections().ok_or(RemoteError::NotStarted)?;
            if !store.is_complete() {
                return Err(RemoteError::Storage);
            }
            let record = store.get(connection_id).ok_or(RemoteError::NotFound)?;
            if record.kind != ConnectionKind::WebDav {
                return Err(RemoteError::InvalidConnection);
            }
            if state.remote.connection_is_active(connection_id) {
                return Err(RemoteError::Busy);
            }
            let mut secret = WebDavSecret {
                username: username.to_string(),
                password,
            };
            // Reuse protocol validation without queuing a request or contacting the server.
            let validation = crate::remote::webdav::build_propfind_request(&record, &secret, "/");
            if validation.is_err() {
                secret.username.zeroize();
                return Err(RemoteError::InvalidConnection);
            }
            drop(validation);
            let encoded = serde_json::to_vec(&secret);
            secret.username.zeroize();
            let bytes = Zeroizing::new(encoded.map_err(|_| RemoteError::Storage)?);
            let account = record.keychain_account.clone();
            let token = state.token();
            state.pending_connection = Some(PendingConnection {
                token,
                epoch: state.epoch,
                claimed: false,
                mode: PendingConnectionMode::Update,
                record,
            });
            Ok(Reply {
                effects: vec![Effect::KeychainPut {
                    token,
                    account,
                    bytes,
                    policy: KeychainPolicy::WhenUnlockedThisDeviceOnly,
                }],
                events: vec![],
            })
        })
    }

    pub fn delete_connection(&self, connection_id: &str) -> Result<Reply, RemoteError> {
        let result = self.with(|state| {
            if !state.access.started || state.access.stopped {
                return Err(RemoteError::NotStarted);
            }
            if state.pending_connection.is_some()
                || state.access.connection_is_active(connection_id)
                || state.remote.connection_is_active(connection_id)
            {
                return Err(RemoteError::Busy);
            }
            let connections = self.connections().ok_or(RemoteError::NotStarted)?;
            let recent = self.recent().ok_or(RemoteError::NotStarted)?;
            if !connections.is_complete() || !recent.registrations_complete() {
                return Err(RemoteError::Storage);
            }
            if connections.get(connection_id).is_none() {
                return Err(RemoteError::NotFound);
            }
            let removed = connections
                .remove(connection_id)
                .map_err(|_| RemoteError::Storage)?
                .ok_or(RemoteError::NotFound)?;
            state.remote.forget_connection(connection_id);
            let token = state.token();
            state.connection_deletes.insert(token);
            let mut reply = Reply {
                effects: vec![Effect::KeychainDelete {
                    token,
                    account: removed.keychain_account,
                }],
                events: vec![Event::ConnectionsChanged],
            };
            match recent.remove_by_connection(connection_id) {
                Ok(removed) => {
                    for id in &removed.vault_ids {
                        state.access.suspended.remove(id);
                        state.access.invalidated.remove(id);
                        state.access.last_failure_op_id.remove(id);
                    }
                    self.release_access_refs(state, removed.retired_refs, &mut reply);
                    for account in removed.quick_unlock_accounts {
                        let token = state.token();
                        state.connection_deletes.insert(token);
                        reply
                            .effects
                            .push(Effect::KeychainDelete { token, account });
                    }
                    if !removed.vault_ids.is_empty() {
                        reply.events.push(Event::AccessChanged);
                    }
                }
                Err(_) => reply.events.push(Event::RecentSaveFailed),
            }
            if self
                .local_data
                .get()
                .is_some_and(|local| local.cache.remove_by_connection(connection_id).is_err())
            {
                reply
                    .events
                    .push(Event::ConnectionFailed(RemoteError::Storage));
            }
            Ok(reply)
        });
        result.map(|mut reply| {
            self.autofill_session_changed(&mut reply);
            reply
        })
    }

    fn finish_connection_store(&self, token: Token, result: Result<(), KeychainError>) -> Reply {
        self.with(|state| {
            let mut reply = Reply::default();
            if let Some(retired) = state.retired_connection_writes.remove(&token) {
                if result.is_ok() && retired.mode == PendingConnectionMode::Create {
                    reply.effects.push(Effect::KeychainDelete {
                        token: state.token(),
                        account: retired.account,
                    });
                }
                return reply;
            }
            if !state
                .pending_connection
                .as_ref()
                .is_some_and(|pending| pending.token == token && pending.claimed)
            {
                return reply;
            }
            let pending = state
                .pending_connection
                .take()
                .expect("checked pending connection");
            if result.is_err() {
                reply
                    .events
                    .push(Event::ConnectionFailed(RemoteError::Keychain));
                return reply;
            }
            if pending.epoch != state.epoch || state.access.stopped {
                if pending.mode == PendingConnectionMode::Create {
                    reply.effects.push(Effect::KeychainDelete {
                        token: state.token(),
                        account: pending.record.keychain_account,
                    });
                }
                return reply;
            }
            if pending.mode == PendingConnectionMode::Update {
                let unchanged = self.connections().is_some_and(|store| {
                    store.is_complete()
                        && store.get(&pending.record.connection_id).as_ref()
                            == Some(&pending.record)
                });
                if unchanged {
                    state
                        .remote
                        .forget_connection(&pending.record.connection_id);
                    reply.events.push(Event::ConnectionsChanged);
                    if state.phase() == AccessPhase::Locked
                        && let Some(v) = state.access.target.clone()
                        && v.source.connection_id() == Some(pending.record.connection_id.as_str())
                        && v.unavailable_reason
                            == Some(crate::recent::UnavailableReason::AuthExpired)
                    {
                        self.begin_retry_target(state, &v, &mut reply);
                        reply.events.push(Event::AccessChanged);
                    }
                } else {
                    reply
                        .events
                        .push(Event::ConnectionFailed(RemoteError::Storage));
                }
                return reply;
            }
            let account = pending.record.keychain_account.clone();
            let stored = self
                .connections()
                .is_some_and(|store| store.upsert(pending.record.clone()).is_ok());
            if stored {
                reply.events.push(Event::ConnectionsChanged);
                match self.queue_remote_root_browse_locked(state, pending.record) {
                    Ok(effect) => reply.effects.push(effect),
                    Err(error) => reply.events.push(Event::RemoteBrowseFailed(error)),
                }
            } else {
                reply.effects.push(Effect::KeychainDelete {
                    token: state.token(),
                    account,
                });
                reply
                    .events
                    .push(Event::ConnectionFailed(RemoteError::Storage));
            }
            reply
        })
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

    /// Return the effective Dropbox application key (custom override or built-in default).
    pub fn active_dropbox_app_key(&self) -> Option<String> {
        self.with(|state| state.dropbox_app_key.clone())
    }

    pub fn has_builtin_dropbox_app_key(&self) -> bool {
        self.builtin_dropbox_app_key.is_some()
    }

    pub fn custom_dropbox_app_key(&self) -> Option<String> {
        self.settings().custom_dropbox_app_key().map(str::to_owned)
    }

    pub fn is_dropbox_enabled(&self) -> bool {
        self.with(|state| state.dropbox_app_key.is_some())
    }

    pub fn has_unlocked_dropbox_vault(&self) -> bool {
        self.with(State::has_unlocked_dropbox_vault)
    }

    /// Persist custom Dropbox key override first, then revoke in-flight Dropbox work if effective key changed.
    pub fn set_custom_dropbox_app_key(
        &self,
        app_key: Option<&str>,
    ) -> Result<Reply, crate::settings::DropboxSupportError> {
        use crate::settings::DropboxSupportError;
        let op_id = self.diagnostics.next_op_id();
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::INFO,
                DiagnosticOp::SettingsSave,
                DiagnosticStage::Request,
                DiagnosticOutcome::Started,
                op_id,
            )
            .reason(Some(DiagnosticReason::SettingDropbox)),
        );
        let builtin = self.builtin_dropbox_app_key.as_deref();
        let result = self
            .stored_settings()
            .ok_or(DropboxSupportError::Storage)
            .and_then(|settings| {
                settings.update_guarded(
                    || self.state.lock().unwrap_or_else(|error| error.into_inner()),
                    |next, state| {
                        if app_key.is_some_and(|raw| {
                            raw.chars().any(char::is_control) || raw.trim().len() > 256
                        }) {
                            return Err(DropboxSupportError::InvalidAppKey);
                        }
                        let custom = app_key.map(str::trim).filter(|k| !k.is_empty());
                        let next_effective = custom.or(builtin);
                        if next_effective != state.dropbox_app_key.as_deref()
                            && state.has_unlocked_dropbox_vault()
                        {
                            return Err(DropboxSupportError::ActiveDropboxVault);
                        }
                        next.dropbox_app_key = custom.map(str::to_owned);
                        Ok(())
                    },
                    |next, state| {
                        let next_effective =
                            next.effective_dropbox_app_key(builtin).map(str::to_owned);
                        let effective_changed = next_effective != state.dropbox_app_key;
                        state.dropbox_app_key = next_effective;
                        let mut reply = Reply::default();
                        if effective_changed {
                            let connection_ids: Vec<_> = self
                                .connections()
                                .map(ConnectionsStore::list)
                                .unwrap_or_default()
                                .into_iter()
                                .filter(|record| record.kind == ConnectionKind::Dropbox)
                                .map(|record| record.connection_id)
                                .collect();
                            let mut refs =
                                state.revoke_disabled_dropbox_creation(&connection_ids, &mut reply);
                            refs.extend(self.clear_disabled_dropbox_access(state));
                            for token in state.remote.disable_dropbox(&connection_ids) {
                                state.active_http_tasks.remove(&token);
                            }
                            if let Some(token) = state.dropbox_auth.revoke_disabled() {
                                state.active_http_tasks.remove(&token);
                            }
                            if state.pending_connection.as_ref().is_some_and(|pending| {
                                pending.record.kind == ConnectionKind::Dropbox
                            }) && let Some(pending) = state.pending_connection.take()
                                && pending.claimed
                            {
                                state.retired_connection_writes.insert(
                                    pending.token,
                                    RetiredConnectionWrite {
                                        account: pending.record.keychain_account,
                                        mode: pending.mode,
                                    },
                                );
                            }
                            self.release_access_refs(state, refs, &mut reply);
                            reply.events.push(Event::RemoteBrowseChanged);
                        }
                        reply
                            .events
                            .extend([Event::AccessChanged, Event::ConnectionsChanged]);
                        reply
                    },
                )
            });
        let (level, outcome) = if result.is_ok() {
            (DiagnosticLevel::INFO, DiagnosticOutcome::Succeeded)
        } else {
            (DiagnosticLevel::ERROR, DiagnosticOutcome::Failed)
        };
        for stage in [DiagnosticStage::OsOutcome, DiagnosticStage::RustDecision] {
            self.diagnostics.record(
                DiagnosticEvent::new(level, DiagnosticOp::SettingsSave, stage, outcome, op_id)
                    .reason(Some(DiagnosticReason::SettingDropbox)),
            );
        }
        result
    }

    /// 修改配色风格并保存；未初始化或保存失败时返回 false。
    pub fn set_color_style(&self, style: crate::ColorStyle) -> bool {
        self.update_settings_logged(DiagnosticReason::SettingColorStyle, |s| {
            s.color_style = style
        })
    }

    pub fn set_appearance_mode(&self, mode: crate::AppearanceMode) -> bool {
        self.update_settings_logged(DiagnosticReason::SettingAppearanceMode, |s| {
            s.appearance_mode = mode
        })
    }

    pub fn set_surface_material(&self, material: crate::SurfaceMaterial) -> bool {
        self.update_settings_logged(DiagnosticReason::SettingSurfaceMaterial, |s| {
            s.surface_material = material
        })
    }

    pub fn set_icon_pack(&self, pack: crate::IconPack) -> bool {
        self.update_settings_logged(DiagnosticReason::SettingIconPack, |s| s.icon_pack = pack)
    }

    pub fn set_idle_timeout(&self, timeout: crate::IdleTimeout) -> bool {
        self.update_settings_then_logged(
            DiagnosticReason::SettingIdleTimeout,
            |s| s.idle_timeout = timeout,
            || self.with(|state| state.change_idle_timeout(timeout)),
        )
    }

    pub fn set_lock_on_screen_sleep(&self, enabled: bool) -> bool {
        self.update_settings_then_logged(
            DiagnosticReason::SettingLockOnScreenSleep,
            |s| s.lock_on_screen_sleep = enabled,
            || self.set_lock_on_system(enabled),
        )
    }

    pub fn set_clipboard_timeout(&self, timeout: crate::ClipboardTimeout) -> bool {
        self.update_settings_then_logged(
            DiagnosticReason::SettingClipboardTimeout,
            |s| s.clipboard_timeout = timeout,
            || self.with(|state| state.change_clipboard_timeout(timeout)),
        )
    }

    pub fn set_diagnostic_logging_enabled(&self, enabled: bool) -> bool {
        let op_id = self.diagnostics.next_op_id();
        if self.diagnostics.is_enabled() {
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::SettingsSave,
                    DiagnosticStage::Request,
                    DiagnosticOutcome::Started,
                    op_id,
                )
                .reason(Some(DiagnosticReason::SettingDiagnosticLogging)),
            );
        }
        let ok = self.update_settings_then(
            |s| s.diagnostic_logging_enabled = enabled,
            || self.diagnostics.set_enabled(enabled),
        );
        if ok && enabled {
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::SettingsSave,
                    DiagnosticStage::OsOutcome,
                    DiagnosticOutcome::Succeeded,
                    op_id,
                )
                .reason(Some(DiagnosticReason::SettingDiagnosticLogging)),
            );
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::SettingsSave,
                    DiagnosticStage::RustDecision,
                    DiagnosticOutcome::Succeeded,
                    op_id,
                )
                .reason(Some(DiagnosticReason::SettingDiagnosticLogging)),
            );
        } else if !ok && self.diagnostics.is_enabled() {
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::ERROR,
                    DiagnosticOp::SettingsSave,
                    DiagnosticStage::OsOutcome,
                    DiagnosticOutcome::Failed,
                    op_id,
                )
                .reason(Some(DiagnosticReason::SettingDiagnosticLogging)),
            );
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::ERROR,
                    DiagnosticOp::SettingsSave,
                    DiagnosticStage::RustDecision,
                    DiagnosticOutcome::Failed,
                    op_id,
                )
                .reason(Some(DiagnosticReason::Io)),
            );
        }
        ok
    }

    pub fn has_diagnostic_logs(&self) -> bool {
        self.diagnostics.has_logs()
    }

    pub fn diagnostic_status(&self) -> DiagnosticStatus {
        let (export_in_progress, last_export) = self.with(|state| {
            (
                state.pending_diagnostic_export.is_some(),
                state.last_diagnostic_export,
            )
        });
        DiagnosticStatus {
            enabled: self.diagnostics.is_enabled(),
            has_logs: self.diagnostics.has_logs_state().ok(),
            clearing: self.diagnostics.is_clearing(),
            export_in_progress,
            last_export,
        }
    }

    pub fn export_diagnostic_logs(&self) -> Result<Reply, DiagnosticExportError> {
        if self.diagnostics.is_clearing() {
            return Err(DiagnosticExportError::Busy);
        }
        self.with(|state| {
            if state.access.stopped || !state.access.started {
                return Err(DiagnosticExportError::Unavailable);
            }
            if state.pending_diagnostic_export.is_some() {
                return Err(DiagnosticExportError::Busy);
            }
            match self.diagnostics.has_logs_state() {
                Ok(true) => {}
                Ok(false) => return Err(DiagnosticExportError::NoLogs),
                Err(err) => return Err(DiagnosticExportError::File(err)),
            }
            let op_id = self.diagnostics.next_op_id();
            let token = state.token();
            state.last_diagnostic_export = None;
            state.pending_diagnostic_export = Some(PendingDiagnosticExport {
                token,
                op_id,
                phase: DiagnosticExportPhase::Choosing,
            });
            self.diagnostics.record(DiagnosticEvent::new(
                DiagnosticLevel::INFO,
                DiagnosticOp::DiagnosticExport,
                DiagnosticStage::Request,
                DiagnosticOutcome::Started,
                op_id,
            ));
            Ok(Reply {
                effects: vec![Effect::PickSaveFile {
                    token,
                    suggested_name: DIAGNOSTIC_EXPORT_SUGGESTED_NAME.to_owned(),
                    extensions: vec![DIAGNOSTIC_EXPORT_EXTENSION.to_owned()],
                }],
                events: Vec::new(),
            })
        })
    }

    pub fn clear_diagnostic_logs(&self) -> Result<(), DiagnosticClearError> {
        self.diagnostics.clear()
    }

    fn update_settings_logged(
        &self,
        setting: DiagnosticReason,
        change: impl FnOnce(&mut crate::SettingsSnapshot),
    ) -> bool {
        self.update_settings_then_logged(setting, change, || {})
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

    fn update_settings_then_logged(
        &self,
        setting: DiagnosticReason,
        change: impl FnOnce(&mut crate::SettingsSnapshot),
        after_commit: impl FnOnce(),
    ) -> bool {
        let op_id = self.diagnostics.next_op_id();
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::INFO,
                DiagnosticOp::SettingsSave,
                DiagnosticStage::Request,
                DiagnosticOutcome::Started,
                op_id,
            )
            .reason(Some(setting)),
        );
        let ok = self.update_settings_then(change, after_commit);
        if ok {
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::SettingsSave,
                    DiagnosticStage::OsOutcome,
                    DiagnosticOutcome::Succeeded,
                    op_id,
                )
                .reason(Some(setting)),
            );
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::SettingsSave,
                    DiagnosticStage::RustDecision,
                    DiagnosticOutcome::Succeeded,
                    op_id,
                )
                .reason(Some(setting)),
            );
        } else {
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::ERROR,
                    DiagnosticOp::SettingsSave,
                    DiagnosticStage::OsOutcome,
                    DiagnosticOutcome::Failed,
                    op_id,
                )
                .reason(Some(setting)),
            );
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::ERROR,
                    DiagnosticOp::SettingsSave,
                    DiagnosticStage::RustDecision,
                    DiagnosticOutcome::Failed,
                    op_id,
                )
                .reason(Some(DiagnosticReason::Io)),
            );
        }
        ok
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
        let op_id = self.diagnostics.next_op_id();
        if s.quick.is_some() {
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::WARN,
                    DiagnosticOp::QuickUnlockEnroll,
                    DiagnosticStage::Request,
                    DiagnosticOutcome::Blocked,
                    op_id,
                )
                .vault(Some(vault.id.clone()))
                .reason(Some(DiagnosticReason::Busy)),
            );
            reply
                .events
                .push(Event::QuickUnlockEnableFailed(QuickUnlockError::Busy));
            return;
        }
        let Some(digest) = s.unlocked.as_ref().map(|u| u.digest.clone()) else {
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::WARN,
                    DiagnosticOp::QuickUnlockEnroll,
                    DiagnosticStage::Request,
                    DiagnosticOutcome::Blocked,
                    op_id,
                )
                .vault(Some(vault.id.clone()))
                .reason(Some(DiagnosticReason::QuickUnlockUnavailable)),
            );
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
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::INFO,
                DiagnosticOp::QuickUnlockEnroll,
                DiagnosticStage::DeviceAuth,
                DiagnosticOutcome::Started,
                op_id,
            )
            .vault(Some(vault.id.clone())),
        );
        reply.effects.push(Effect::KeychainPut {
            account: quick.account.clone(),
            policy: KeychainPolicy::BiometryCurrentSet,
            bytes: encode_quick(quick.version, &digest),
            token,
        });
        s.quick = Some(PendingQuick::Enable {
            token,
            op_id,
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
            let op_id = self.diagnostics.next_op_id();
            if recent.register(vault, None).is_err() {
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::ERROR,
                        DiagnosticOp::QuickUnlockDisable,
                        DiagnosticStage::RustVerify,
                        DiagnosticOutcome::Failed,
                        op_id,
                    )
                    .vault(Some(vault.id.clone()))
                    .reason(Some(DiagnosticReason::RecentSaveFailed)),
                );
                reply.events.push(Event::RecentSaveFailed);
                return;
            }
            if let Some(v) = s.access.target.as_mut() {
                v.quick_unlock = None;
            }
            s.access.suspended.remove(&vault.id);
            s.access.invalidated.remove(&vault.id);
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::QuickUnlockDisable,
                    DiagnosticStage::DeviceAuth,
                    DiagnosticOutcome::Succeeded,
                    op_id,
                )
                .vault(Some(vault.id.clone())),
            );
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
        if self.recent().is_none_or(|r| !r.registrations_complete())
            || self.connections().is_none_or(|store| !store.is_complete())
        {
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

    fn finish_quick_store(
        &self,
        token: Token,
        result: Result<(), KeychainError>,
        system_error: Option<SystemErrorDetail>,
    ) -> Reply {
        self.with(|s| {
            let mut reply = Reply::default();
            if let Some(account) = s.retired_writes.remove(&token) {
                s.record_late_receipt(token, DiagnosticOp::QuickUnlockEnroll, system_error);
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
            let Some(PendingQuick::Enable {
                op_id, id, quick, ..
            }) = s.quick.take()
            else {
                unreachable!()
            };
            if let Err(e) = result {
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::ERROR,
                        DiagnosticOp::QuickUnlockEnroll,
                        DiagnosticStage::DeviceAuth,
                        DiagnosticOutcome::Failed,
                        op_id,
                    )
                    .vault(Some(id))
                    .reason(Some(reason_from_keychain_error(e)))
                    .system_error(system_error),
                );
                reply
                    .events
                    .push(Event::QuickUnlockEnableFailed(QuickUnlockError::Keychain(
                        e,
                    )));
                return reply;
            }
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::QuickUnlockEnroll,
                    DiagnosticStage::DeviceAuth,
                    DiagnosticOutcome::Succeeded,
                    op_id,
                )
                .vault(Some(id.clone())),
            );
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
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::INFO,
                            DiagnosticOp::QuickUnlockEnroll,
                            DiagnosticStage::RustVerify,
                            DiagnosticOutcome::Succeeded,
                            op_id,
                        )
                        .vault(Some(id.clone())),
                    );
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
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::ERROR,
                            DiagnosticOp::QuickUnlockEnroll,
                            DiagnosticStage::RustVerify,
                            DiagnosticOutcome::Failed,
                            op_id,
                        )
                        .vault(Some(id))
                        .reason(Some(DiagnosticReason::RecentSaveFailed)),
                    );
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
        system_error: Option<SystemErrorDetail>,
    ) -> Reply {
        self.with(|s| {
            let mut reply = Reply::default();
            if !matches!(&s.quick,Some(PendingQuick::Unlock{token:t,..}) if *t==token) {
                s.record_late_receipt(token, DiagnosticOp::UnlockQuick, system_error);
                return reply;
            }
            let Some(PendingQuick::Unlock {
                op_id, id, quick, ..
            }) = s.quick.take()
            else {
                unreachable!()
            };
            let digest = match result {
                Ok(bytes) => {
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::INFO,
                            DiagnosticOp::UnlockQuick,
                            DiagnosticStage::DeviceAuth,
                            DiagnosticOutcome::Succeeded,
                            op_id,
                        )
                        .vault(Some(id.clone())),
                    );
                    decode_quick(&bytes, quick.version)
                }
                Err(KeychainError::NotFound) => {
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::WARN,
                            DiagnosticOp::UnlockQuick,
                            DiagnosticStage::DeviceAuth,
                            DiagnosticOutcome::Failed,
                            op_id,
                        )
                        .vault(Some(id.clone()))
                        .reason(Some(DiagnosticReason::KeychainNotFound))
                        .system_error(system_error),
                    );
                    None
                }
                Err(e) => {
                    let (level, outcome_kind) = if e == KeychainError::Cancelled {
                        (DiagnosticLevel::INFO, DiagnosticOutcome::Cancelled)
                    } else {
                        (DiagnosticLevel::ERROR, DiagnosticOutcome::Failed)
                    };
                    s.access.last_failure_op_id.insert(id.clone(), op_id);
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            level,
                            DiagnosticOp::UnlockQuick,
                            DiagnosticStage::DeviceAuth,
                            outcome_kind,
                            op_id,
                        )
                        .vault(Some(id))
                        .reason(Some(reason_from_keychain_error(e)))
                        .system_error(system_error),
                    );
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
                self.begin_unlock(s, &target, digest, true, Some(op_id), &mut reply);
            } else {
                s.access.last_failure_op_id.insert(v.id.clone(), op_id);
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::WARN,
                        DiagnosticOp::UnlockQuick,
                        DiagnosticStage::RustVerify,
                        DiagnosticOutcome::Failed,
                        op_id,
                    )
                    .vault(Some(v.id.clone()))
                    .reason(Some(DiagnosticReason::QuickUnlockInvalidated)),
                );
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
            if self
                .recent()
                .is_none_or(|recent| !recent.registrations_complete())
                || self.connections().is_none_or(|store| !store.is_complete())
            {
                return reply;
            }
            if let Some(recent) = self.recent() {
                let mut keep: std::collections::HashSet<String> =
                    recent.quick_unlock_accounts().into_iter().collect();
                if let Some(store) = self.connections() {
                    keep.extend(store.keychain_accounts());
                }
                if let Some(pending) = &s.pending_connection {
                    keep.insert(pending.record.keychain_account.clone());
                }
                keep.extend(
                    s.retired_connection_writes
                        .values()
                        .map(|write| write.account.clone()),
                );
                if let Some(PendingQuick::Enable { quick, .. }) = &s.quick {
                    keep.insert(quick.account.clone());
                }
                for account in accounts {
                    if account != crate::autofill::runtime::IDENTITY_ACCOUNT
                        && !keep.contains(&account)
                    {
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
            if matches!(event, SystemEvent::DidWake | SystemEvent::AppActivated) {
                reply.effects.extend(self.with(|state| state.wake()));
                reply.append(self.autofill_wake());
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
        self.leave_offline_selection(state);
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

    /// 只有未到期的会话可以延后空闲截止时间。
    pub fn activity(&self, now_ms: u64) -> Reply {
        let (mut reply, expired) = self.with(|s| {
            let mut reply = Reply::default();
            let expired = s.unlocked.as_ref().is_some_and(|u| now_ms >= u.lock_at_ms);
            if expired {
                self.lock_state(s, &mut reply, LockReason::Idle);
            } else if let Some(u) = s.unlocked.as_mut() {
                u.last_activity_ms = now_ms;
                u.lock_at_ms = now_ms.saturating_add(s.idle_ms);
            }
            reply.effects.extend(s.wake());
            (reply, expired)
        });
        if expired {
            self.autofill_session_changed(&mut reply);
        }
        reply
    }

    fn release_late_file_receipt(
        &self,
        state: &mut State,
        token: Token,
        outcome: Outcome,
        system_error: Option<SystemErrorDetail>,
        reply: &mut Reply,
    ) {
        if let Some(
            op @ (DiagnosticOp::AttachmentExport
            | DiagnosticOp::CreateVault
            | DiagnosticOp::DiagnosticExport
            | DiagnosticOp::SafeSave),
        ) = state.receipt_diagnostics.operation(token)
        {
            state.record_late_receipt(token, op, system_error);
        }
        match outcome {
            Outcome::SaveFilePicked {
                result: Ok(Some(grant)),
                ..
            } if !state.grant_is_owned(&grant.token) => {
                reply
                    .effects
                    .push(Effect::DiscardSaveGrant { grant: grant.token });
            }
            Outcome::NewFileWritten { result, .. } => {
                state.retired_new_writes.remove(&token);
                if let Ok(file) = result {
                    self.release_access_refs(state, vec![file.reference], reply);
                }
            }
            _ => {}
        }
    }

    /// Route the receipt to the operation that issued its token.
    pub fn report(&self, outcome: Outcome, now_ms: u64) -> Reply {
        let (outcome, detail) = outcome.into_parts();
        let clipboard = if let Outcome::ClipboardWritten { token, .. } = &outcome {
            Some(*token)
        } else {
            None
        };
        let wake = matches!(outcome, Outcome::Woke);
        self.track_access(|| {
            let (handled, mut reply) = self.autofill_outcome(&outcome, now_ms);
            if !handled {
                reply.append(self.report_inner(outcome.with_system_error(detail), now_ms));
            }
            self.autofill_after_report(now_ms, clipboard, wake, &mut reply);
            reply
        })
    }

    fn report_inner(&self, outcome: Outcome, now_ms: u64) -> Reply {
        let (outcome, system_error) = outcome.into_parts();
        if self.with(|state| state.dropbox_auth.owns(&outcome)) {
            return self.report_dropbox_auth(outcome, now_ms);
        }
        if self.with(|state| state.remote.owns(&outcome)) {
            return self.report_remote_receipt(outcome, now_ms);
        }
        enum Receiver {
            Access,
            Create,
            Export,
            DiagnosticExport,
            LateFile(Token),
            Attachment,
            TotpSetup,
            Credential,
            Save,
        }
        let route = match &outcome {
            Outcome::FileRead { token, .. } | Outcome::OpenFilePicked { token, .. } => {
                Some(self.with(|state| {
                    if state
                        .unlocked
                        .as_ref()
                        .and_then(|vault| vault.totp_setup.as_ref())
                        .and_then(|setup| setup.receipt_token())
                        == Some(*token)
                    {
                        return Receiver::TotpSetup;
                    }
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
                        if matches!(
                            state.receipt_diagnostics.operation(*token),
                            Some(DiagnosticOp::CreateVault | DiagnosticOp::SafeSave)
                        ) {
                            return Receiver::LateFile(*token);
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
            Outcome::ReferenceCreated { token, .. } => Some(self.with(|state| {
                if state
                    .unlocked
                    .as_ref()
                    .and_then(|vault| vault.totp_setup.as_ref())
                    .and_then(|setup| setup.receipt_token())
                    == Some(*token)
                {
                    Receiver::TotpSetup
                } else {
                    Receiver::Access
                }
            })),
            Outcome::ClipboardImageRead { .. }
            | Outcome::ScreenImageCaptured { .. }
            | Outcome::PhotoImagePicked { .. }
            | Outcome::CameraImageCaptured { .. } => Some(Receiver::TotpSetup),
            Outcome::FileReplaced { .. } => Some(Receiver::Save),
            Outcome::SaveFilePicked { token, .. } | Outcome::NewFileWritten { token, .. } => {
                Some(self.with(|state| {
                    if state
                        .pending_diagnostic_export
                        .as_ref()
                        .is_some_and(|export| export.receipt_token() == *token)
                    {
                        Receiver::DiagnosticExport
                    } else if state
                        .unlocked
                        .as_ref()
                        .and_then(|vault| vault.pending_export.as_ref())
                        .is_some_and(|export| export.receipt_token() == *token)
                    {
                        Receiver::Export
                    } else if state
                        .unlocked
                        .as_ref()
                        .is_some_and(|vault| vault.credential_picker.owns_token(*token))
                    {
                        Receiver::Credential
                    } else if state
                        .create
                        .as_ref()
                        .is_some_and(|create| create.token == *token)
                    {
                        Receiver::Create
                    } else {
                        Receiver::LateFile(*token)
                    }
                }))
            }
            _ => None,
        };
        match route {
            Some(Receiver::Access) => {
                return self.report_access_receipt(outcome, system_error, now_ms);
            }
            Some(Receiver::Create) => return self.report_creation(outcome, system_error, now_ms),
            Some(Receiver::LateFile(token)) => {
                return self.with(|state| {
                    let mut reply = Reply::default();
                    self.release_late_file_receipt(state, token, outcome, system_error, &mut reply);
                    reply
                });
            }
            Some(Receiver::Export) => return self.report_export_receipt(outcome, system_error),
            Some(Receiver::DiagnosticExport) => {
                return self.report_diagnostic_export_receipt(outcome, system_error);
            }
            Some(Receiver::Attachment) => return self.report_attachment_receipt(outcome),
            Some(Receiver::TotpSetup) => return self.report_totp_setup_receipt(outcome, now_ms),
            Some(Receiver::Credential) => {
                return self.with(|state| self.receive_credential_picker(state, outcome));
            }
            Some(Receiver::Save) => return self.report_save_receipt(outcome, system_error),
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
            Outcome::KeychainDeleted { token, result } => self.with(|state| {
                if state.connection_deletes.remove(&token) && result.is_err() {
                    reply
                        .events
                        .push(Event::ConnectionFailed(RemoteError::Keychain));
                }
            }), // A failed orphan cleanup is retried at the next sweep.
            Outcome::KeychainStored { token, result } => {
                let connection_owned = self.with(|state| {
                    state.retired_connection_writes.contains_key(&token)
                        || state
                            .pending_connection
                            .as_ref()
                            .is_some_and(|pending| pending.token == token)
                });
                if connection_owned {
                    return self.finish_connection_store(token, result);
                }
                return self.finish_quick_store(token, result, system_error);
            }
            Outcome::KeychainRead { token, result } => {
                return self.finish_quick_read(token, result, system_error);
            }
            Outcome::KeychainListed { token, result } => return self.finish_sweep(token, result),
            Outcome::ClipboardWritten {
                token,
                clipboard_token,
            } => self.with(|s| {
                s.finish_clipboard_write(token, clipboard_token, now_ms, &mut reply);
                reply.effects.extend(s.wake());
            }),
            Outcome::ClipboardCleared { token, result } => self.with(|s| {
                s.finish_clipboard_clear(token, result, system_error, &mut reply);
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
            // No web authorization or HTTP operation owns these receipts yet.
            Outcome::WebAuthOpened { .. } | Outcome::HttpResponse { .. } => {}
            Outcome::Woke => self.with(|s| {
                if s.unlocked.as_ref().is_some_and(|u| now_ms >= u.lock_at_ms) {
                    self.lock_state(s, &mut reply, LockReason::Idle);
                }
                if s.clip
                    .as_ref()
                    .is_some_and(|clip| clip.owner.is_some() && now_ms >= clip.clear_at_ms)
                {
                    s.retire_clip(DiagnosticReason::ClipboardTimeout, &mut reply.effects);
                }
                reply.effects.extend(s.wake());
            }),
            _ => unreachable!("file receipts use the owning operation"),
        }
        reply
    }

    fn report_diagnostic_export_receipt(
        &self,
        outcome: Outcome,
        system_error: Option<SystemErrorDetail>,
    ) -> Reply {
        let mut reply = Reply::default();
        enum Action {
            Snapshot {
                op_id: u64,
                token: Token,
                grant: SaveGrant,
            },
            None,
        }
        let action = self.with(|state| {
            let token = match &outcome {
                Outcome::SaveFilePicked { token, .. } | Outcome::NewFileWritten { token, .. } => {
                    *token
                }
                _ => return Action::None,
            };
            let Some(mut export) = state
                .pending_diagnostic_export
                .take_if(|export| export.token == token)
            else {
                self.release_late_file_receipt(state, token, outcome, system_error, &mut reply);
                return Action::None;
            };
            match (export.phase, outcome) {
                (
                    DiagnosticExportPhase::Choosing,
                    Outcome::SaveFilePicked {
                        token,
                        result: Ok(Some(grant)),
                    },
                ) if token == export.token => {
                    self.diagnostics.record(DiagnosticEvent::new(
                        DiagnosticLevel::INFO,
                        DiagnosticOp::DiagnosticExport,
                        DiagnosticStage::SystemPick,
                        DiagnosticOutcome::Succeeded,
                        export.op_id,
                    ));
                    let next = state.token();
                    let op_id = export.op_id;
                    export.token = next;
                    export.phase = DiagnosticExportPhase::Writing {
                        grant: grant.token.clone(),
                        claimed: false,
                    };
                    state.pending_diagnostic_export = Some(export);
                    Action::Snapshot {
                        op_id,
                        token: next,
                        grant,
                    }
                }
                (
                    DiagnosticExportPhase::Choosing,
                    Outcome::SaveFilePicked {
                        token,
                        result: Ok(None),
                    },
                ) if token == export.token => {
                    self.diagnostics.record(DiagnosticEvent::new(
                        DiagnosticLevel::INFO,
                        DiagnosticOp::DiagnosticExport,
                        DiagnosticStage::SystemPick,
                        DiagnosticOutcome::Cancelled,
                        export.op_id,
                    ));
                    state.last_diagnostic_export = Some(DiagnosticExportOutcome::Cancelled);
                    Action::None
                }
                (
                    DiagnosticExportPhase::Choosing,
                    Outcome::SaveFilePicked {
                        token,
                        result: Err(error),
                    },
                ) if token == export.token => {
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::ERROR,
                            DiagnosticOp::DiagnosticExport,
                            DiagnosticStage::SystemPick,
                            DiagnosticOutcome::Failed,
                            export.op_id,
                        )
                        .reason(Some(reason_from_file_error(error)))
                        .system_error(system_error),
                    );
                    state.last_diagnostic_export = Some(DiagnosticExportOutcome::Failed(
                        DiagnosticExportError::File(error),
                    ));
                    Action::None
                }
                (
                    DiagnosticExportPhase::Writing { claimed: true, .. },
                    Outcome::NewFileWritten { token, result },
                ) if token == export.token => {
                    match result {
                        Ok(created) => {
                            reply.effects.push(Effect::ReleaseReference {
                                reference: created.reference,
                            });
                            self.diagnostics.record(DiagnosticEvent::new(
                                DiagnosticLevel::INFO,
                                DiagnosticOp::DiagnosticExport,
                                DiagnosticStage::ExclusiveCreate,
                                DiagnosticOutcome::Succeeded,
                                export.op_id,
                            ));
                            self.diagnostics.record(DiagnosticEvent::new(
                                DiagnosticLevel::INFO,
                                DiagnosticOp::DiagnosticExport,
                                DiagnosticStage::RustDecision,
                                DiagnosticOutcome::Succeeded,
                                export.op_id,
                            ));
                            state.last_diagnostic_export = Some(DiagnosticExportOutcome::Succeeded);
                        }
                        Err(FileError::OutcomeUncertain) => {
                            self.diagnostics.record(
                                DiagnosticEvent::new(
                                    DiagnosticLevel::WARN,
                                    DiagnosticOp::DiagnosticExport,
                                    DiagnosticStage::ExclusiveCreate,
                                    DiagnosticOutcome::Uncertain,
                                    export.op_id,
                                )
                                .reason(Some(DiagnosticReason::OutcomeUncertain))
                                .system_error(system_error),
                            );
                            state.last_diagnostic_export =
                                Some(DiagnosticExportOutcome::OutcomeUncertain);
                        }
                        Err(error) => {
                            self.diagnostics.record(
                                DiagnosticEvent::new(
                                    DiagnosticLevel::ERROR,
                                    DiagnosticOp::DiagnosticExport,
                                    DiagnosticStage::ExclusiveCreate,
                                    DiagnosticOutcome::Failed,
                                    export.op_id,
                                )
                                .reason(Some(reason_from_file_error(error)))
                                .system_error(system_error),
                            );
                            state.last_diagnostic_export = Some(DiagnosticExportOutcome::Failed(
                                DiagnosticExportError::File(error),
                            ));
                        }
                    }
                    Action::None
                }
                (phase, other) => {
                    export.phase = phase;
                    state.pending_diagnostic_export = Some(export);
                    self.release_late_file_receipt(state, token, other, system_error, &mut reply);
                    Action::None
                }
            }
        });
        if let Action::Snapshot {
            op_id,
            token,
            grant,
        } = action
        {
            match self.diagnostics.export_snapshot() {
                Ok(bytes) => {
                    self.diagnostics.record(DiagnosticEvent::new(
                        DiagnosticLevel::INFO,
                        DiagnosticOp::DiagnosticExport,
                        DiagnosticStage::ExclusiveCreate,
                        DiagnosticOutcome::Started,
                        op_id,
                    ));
                    reply.effects.push(Effect::WriteNewFile {
                        token,
                        grant: grant.token,
                        bytes: Zeroizing::new(bytes),
                    });
                }
                Err(err) => {
                    let reason = match err {
                        DiagnosticExportError::NoLogs => DiagnosticReason::NoLogs,
                        DiagnosticExportError::Busy => DiagnosticReason::Busy,
                        DiagnosticExportError::Unavailable => DiagnosticReason::Io,
                        DiagnosticExportError::File(fe) => reason_from_file_error(fe),
                    };
                    self.with(|state| {
                        state.pending_diagnostic_export = None;
                        state.last_diagnostic_export = Some(DiagnosticExportOutcome::Failed(err));
                    });
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::WARN,
                            DiagnosticOp::DiagnosticExport,
                            DiagnosticStage::RustDecision,
                            DiagnosticOutcome::Failed,
                            op_id,
                        )
                        .reason(Some(reason)),
                    );
                    reply
                        .effects
                        .push(Effect::DiscardSaveGrant { grant: grant.token });
                }
            }
        }
        reply
    }

    /// Claim one live irreversible effect immediately before dispatch to the OS.
    /// Authorizes a registered HTTP task to begin once; its owner validates the receipt.
    pub fn begin_http_task(&self, token: Token) -> bool {
        self.with(|state| {
            let permitted = !state.access.stopped
                && state.active_http_tasks.get(&token).is_some_and(|task| {
                    task.epoch == state.epoch && (!task.mutating || task.claimed)
                });
            if permitted {
                state.active_http_tasks.remove(&token);
            }
            permitted
        })
    }

    /// Identifies unstarted HTTP tasks for facade buffer pruning.
    pub fn is_http_task_live(&self, token: Token) -> bool {
        self.with(|state| {
            !state.access.stopped
                && state
                    .active_http_tasks
                    .get(&token)
                    .is_some_and(|task| task.epoch == state.epoch)
        })
    }

    pub fn claim_effect(&self, token: Token) -> bool {
        if let Some(allowed) = self.autofill_claim(token) {
            return allowed;
        }
        self.with(|state| {
            if state.access.stopped {
                return false;
            }
            if let Some(allowed) = state.remote.claim_refresh(token, state.epoch) {
                return allowed;
            }
            if state.active_http_tasks.contains_key(&token) {
                let permitted = state.active_http_tasks.get(&token).is_some_and(|task| {
                    task.mutating && task.epoch == state.epoch && !task.claimed
                });
                if !permitted {
                    return false;
                }
                if let Some(owner_token) = state.remote.create_write_owner(token) {
                    if !state.claim_creation_effect(owner_token) {
                        return false;
                    }
                } else {
                    let writable = state
                        .unlocked
                        .as_ref()
                        .is_some_and(|vault| workspace::write_restriction(state, vault).is_none());
                    if !writable {
                        return false;
                    }
                    if let Some(owner_token) = state.remote.write_owner(token)
                        && !state.claim_save_effect(owner_token)
                    {
                        return false;
                    }
                }
                if let Some(task) = state.active_http_tasks.get_mut(&token) {
                    task.claimed = true;
                    return true;
                }
            }
            if let Some(pending) = state
                .pending_connection
                .as_mut()
                .filter(|pending| pending.token == token)
            {
                if pending.epoch != state.epoch {
                    return false;
                }
                return !std::mem::replace(&mut pending.claimed, true);
            }
            if state.claim_diagnostic_export_effect(token) {
                return true;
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
            state.claim_creation_effect(token)
                || state.claim_save_effect(token)
                || state.claim_export_effect(token)
                || state.claim_credential_key_write(token)
        })
    }
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use keepass::{DatabaseKey, config::KdfConfig};

    #[test]
    fn http_read_begins_once_without_claiming_an_irreversible_effect() {
        let core = Core::new();
        let token = core.with(|state| {
            let token = state.token();
            state.register_http_task(token, false);
            token
        });
        assert!(core.is_http_task_live(token));
        assert!(!core.claim_effect(token));
        assert!(core.begin_http_task(token));
        assert!(!core.begin_http_task(token));
    }

    #[test]
    fn http_write_requires_claim_and_current_writable_session() {
        let core = unlocked(0);
        let token = core.with(|state| {
            let token = state.token();
            state.register_http_task(token, true);
            token
        });
        assert!(!core.begin_http_task(token));
        assert!(core.claim_effect(token));
        assert!(!core.claim_effect(token));
        assert!(core.begin_http_task(token));
        assert!(!core.is_http_task_live(token));
        assert!(!core.begin_http_task(token));
    }

    #[test]
    fn http_tasks_cannot_start_after_lock_shutdown_or_epoch_change() {
        for stopped in [false, true] {
            let core = unlocked(0);
            let tokens = core.with(|state| {
                let read = state.token();
                let write = state.token();
                state.register_http_task(read, false);
                state.register_http_task(write, true);
                (read, write)
            });
            assert!(core.claim_effect(tokens.1));
            if stopped {
                core.shutdown();
            } else {
                core.lock();
            }
            assert!(core.with(|state| state.active_http_tasks.is_empty()));
            for token in [tokens.0, tokens.1] {
                assert!(!core.is_http_task_live(token));
                assert!(!core.claim_effect(token));
                assert!(!core.begin_http_task(token));
            }
        }
        let core = Core::new();
        let token = core.with(|state| {
            let token = state.token();
            state.register_http_task(token, false);
            state.epoch += 1;
            token
        });
        assert!(!core.is_http_task_live(token));
        assert!(!core.begin_http_task(token));
    }

    #[test]
    fn http_write_claim_is_denied_without_writable_authenticated_vault() {
        let core = Core::new();
        let token = core.with(|state| {
            let token = state.token();
            state.register_http_task(token, true);
            token
        });
        assert!(!core.claim_effect(token));
        assert!(!core.begin_http_task(token));
        let core = unlocked(0);
        let token = core.with(|state| {
            state.access.target.as_mut().unwrap().read_only = true;
            let token = state.token();
            state.register_http_task(token, true);
            token
        });
        assert!(!core.claim_effect(token));
        assert!(!core.begin_http_task(token));
    }

    #[test]
    fn unowned_web_auth_and_http_receipts_produce_no_effects_or_events() {
        let core = Core::new();
        for outcome in [
            Outcome::WebAuthOpened {
                token: u64::MAX,
                result: Ok(Zeroizing::new("keelune-test://synthetic-callback".into())),
            },
            Outcome::WebAuthOpened {
                token: 0,
                result: Err(WebAuthError::Cancelled),
            },
            Outcome::HttpResponse {
                token: u64::MAX,
                result: Ok(HttpResponse {
                    status: 200,
                    headers: vec![],
                    body: Zeroizing::new(b"synthetic-http-body".to_vec()),
                }),
            },
            Outcome::HttpResponse {
                token: 0,
                result: Err(HttpError::Unsupported),
            },
        ] {
            let reply = core.report(outcome, 0);
            assert!(reply.effects.is_empty());
            assert!(reply.events.is_empty());
        }
    }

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
        let reply = core.with(|s| {
            s.copy_text(
                Zeroizing::new("s".into()),
                ClipboardSource::Entry,
                ClipboardField::Password,
            )
        })?;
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
    fn activity_at_or_after_idle_deadline_locks_once() {
        for now in [DEFAULT_IDLE_MS, DEFAULT_IDLE_MS + 1] {
            let core = unlocked(0);
            let reply = core.activity(now);
            assert!(reply.events.contains(&Event::Locked(LockReason::Idle)));
            assert_eq!(core.workspace_start(3).err(), Some(OpenError::StaleSession));
            assert!(core.report(Outcome::Woke, now).events.is_empty());
        }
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
        assert!(reply.events.is_empty());
        assert_eq!(
            reply.effects,
            vec![
                Effect::ClipboardClearIfToken {
                    token,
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
            token,
            clipboard_token: "c1".into()
        }));
        assert!(r.events.is_empty());
        let confirmed = core.report(
            Outcome::ClipboardCleared {
                token,
                result: ClipboardClearResult::Cleared,
            },
            DEFAULT_CLIPBOARD_MS,
        );
        assert_eq!(confirmed.events, vec![Event::ClipboardCleared]);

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
                token,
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
                token,
                clipboard_token: "c3".into()
            }]
        );
        assert!(r.events.is_empty());
        assert!(copy_for_test(&core).is_err());
    }
}
