//! 会话生命周期：解锁、锁定、epoch 撤销、空闲自动锁定、剪贴板清除计划。
//! 平台操作以效果指令返回；宿主执行后经 [`Core::report`] 原样交回结果与 token。
//! 时间由调用方传入（毫秒），Rust 决定截止时间，平台不比较 token。

pub(crate) mod access;
mod auto_quick_unlock;
pub use auto_quick_unlock::{
    AUTO_QUICK_POST_BUSY_COOLDOWN_MS, UnlockPresentation, WindowVisibility,
};
#[path = "autofill/connection.rs"]
pub(crate) mod autofill_connection;
#[path = "autofill/controller.rs"]
mod autofill_controller;
mod clipboard;
pub mod close;
mod connections;
mod create;
mod diagnostics;
mod dispatch;
pub mod draft;
mod dropbox_auth;
mod export;
mod export_tx;
pub mod generator;
mod host;
mod http;
pub mod menu;
mod passkey;
mod quick_unlock;
mod quick_unlock_sweep;
mod receipt_diagnostics;
mod remote;
mod settings;
mod state;
mod types;
pub use remote::{
    RemoteSubmitError, RemoteSubmitKind, RemoteSubmitNavigation, RemoteSubmitOutcome,
    remote_error_for_unavailable,
};
pub mod save;
pub mod structure;
pub mod totp;
pub mod transfer;
pub mod workspace;
pub mod workspace_media;
use access::*;
pub(in crate::session) use connections::{PendingConnection, PendingConnectionMode};
use create::PendingCreate;
pub use create::{
    CreateDestination, CreateValidationError, CreatedKeyFileState, validate_create_vault_input,
};
pub use dropbox_auth::DROPBOX_WEB_AUTH_TIMEOUT_MS;
use keeva_platform::*;
pub(in crate::session) use quick_unlock::PendingQuick;
pub(in crate::session) use quick_unlock_sweep::password_digest;
pub(in crate::session) use state::*;
pub use types::*;

use std::path::{Path, PathBuf};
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
use crate::http::HttpRequest;
use crate::kdbx::{self, ReadError};
use crate::recent::{QuickUnlock, RecentVault, RecentVaults};
use crate::remote::{ConnectionSummary, CoreConfig, RemoteError, WebDavSecret};

pub(in crate::session) struct LocalData {
    pub(super) directory: PathBuf,
    pub(super) workspace: workspace::WorkspaceMetadata,
    pub(super) recent: RecentVaults,
    pub(super) recent_corrupt: bool,
    pub(super) connections: ConnectionsStore,
    pub(super) connections_corrupt: bool,
    pub(super) cache: crate::remote::cache::RemoteCacheStore,
    pub(super) settings: crate::AppSettings,
}

pub fn app_data_dir_from_support(support_dir: &Path) -> PathBuf {
    support_dir.join("keeva")
}

/// 单库会话主机。所有方法线程安全。
pub struct Core {
    pub(in crate::session) autofill: Mutex<autofill_controller::Service>,
    pub(in crate::session) state: Mutex<State>,
    pub(in crate::session) local_data: OnceLock<LocalData>,
    pub(super) diagnostics: Arc<DiagnosticLogger>,
    pub(super) builtin_dropbox_app_key: Option<String>,
    pub(super) clock: Arc<dyn crate::Clock>,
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
        Self::with_config_and_clock(config, Arc::new(crate::SystemClock::default()))
    }

    pub fn with_config_and_clock(config: CoreConfig, clock: Arc<dyn crate::Clock>) -> Self {
        let diagnostics = Arc::new(DiagnosticLogger::with_clock(Arc::clone(&clock)));
        let builtin_dropbox_app_key = config
            .dropbox_client_id
            .as_deref()
            .and_then(crate::remote::sanitize_dropbox_app_key)
            .map(str::to_owned);
        Self {
            autofill: Mutex::default(),
            state: Mutex::new(State {
                system_fill: crate::autofill::system::SystemFillState::with_clock(Arc::clone(
                    &clock,
                )),
                connections: ConnectionOps {
                    dropbox_app_key: builtin_dropbox_app_key.clone(),
                    ..ConnectionOps::default()
                },
                timers: SecurityTimers {
                    idle_ms: DEFAULT_IDLE_MS,
                    clipboard_ms: DEFAULT_CLIPBOARD_MS,
                    lock_on_system: true,
                    ..SecurityTimers::default()
                },
                diagnostics: Arc::clone(&diagnostics),
                ..State::default()
            }),
            local_data: OnceLock::new(),
            diagnostics,
            builtin_dropbox_app_key,
            clock,
        }
    }

    pub(crate) fn clock_source(&self) -> Arc<dyn crate::Clock> {
        Arc::clone(&self.clock)
    }

    fn wall_ms_i64(&self) -> Result<i64, OpenError> {
        i64::try_from(self.clock.wall_ms()).map_err(|_| OpenError::Io)
    }

    pub fn workspace_read_totp_now(
        &self,
        session: &str,
        id: &str,
    ) -> Result<Option<totp::Code>, OpenError> {
        self.workspace_read_totp(session, id, self.wall_ms_i64()?)
    }

    pub fn workspace_read_totp_codes_now(
        &self,
        session: &str,
        ids: &[String],
    ) -> Result<Vec<totp::EntryTotpCode>, OpenError> {
        self.workspace_read_totp_codes(session, ids, self.wall_ms_i64()?)
    }

    pub fn workspace_copy_totp_now(&self, session: &str, id: &str) -> Result<Reply, OpenError> {
        self.workspace_copy_totp(session, id, self.wall_ms_i64()?)
    }

    pub fn workspace_reveal_now(
        &self,
        session: &str,
        id: &str,
        key: &str,
    ) -> Result<(Zeroizing<String>, i64), OpenError> {
        self.workspace_reveal(session, id, key, self.wall_ms_i64()?)
    }

    pub fn workspace_history_reveal_now(
        &self,
        session: &str,
        entry_id: &str,
        version_id: &str,
        key: &str,
    ) -> Result<(Zeroizing<String>, i64), OpenError> {
        self.workspace_history_reveal(session, entry_id, version_id, key, self.wall_ms_i64()?)
    }

    pub fn preview_draft_totp_manual_now(
        &self,
        session: &str,
        revision: Option<&draft::Revision>,
        input: Zeroizing<String>,
    ) -> Result<draft::TotpPreview, draft::TotpSetupError> {
        let now_ms = self
            .wall_ms_i64()
            .map_err(|_| draft::TotpSetupError::InvalidConfig)?;
        self.preview_draft_totp_manual(session, revision, input, now_ms)
    }

    pub fn refresh_draft_totp_preview_now(
        &self,
        session: &str,
        revision: Option<&draft::Revision>,
        candidate: Token,
    ) -> Result<draft::TotpPreview, draft::TotpSetupError> {
        let now_ms = self
            .wall_ms_i64()
            .map_err(|_| draft::TotpSetupError::InvalidConfig)?;
        self.refresh_draft_totp_preview(session, revision, candidate, now_ms)
    }

    pub fn web_totp_bind_view_now(&self) -> Result<Option<crate::WebTotpBindView>, OpenError> {
        Ok(self.web_totp_bind_view(self.wall_ms_i64()?))
    }

    #[cfg(test)]
    pub fn activity_now(&self) -> Reply {
        self.activity(self.clock.wall_ms())
    }

    #[cfg(test)]
    pub fn report_now(&self, outcome: Outcome) -> Reply {
        self.report(outcome, self.clock.wall_ms())
    }

    #[cfg(test)]
    pub fn run_http_task_now(
        &self,
        token: Token,
        transport: &dyn crate::http::HttpTransport,
    ) -> Reply {
        self.run_http_task(token, transport, self.clock.wall_ms())
    }

    #[cfg(test)]
    pub fn submit_access_now(&self, intent: AccessIntent) -> Reply {
        self.submit_access_at(intent, self.clock.wall_ms())
    }

    #[cfg(test)]
    pub fn submit_access_intent_now(&self, intent: AccessIntent) -> Result<Reply, OpenError> {
        self.submit_access_intent_at(intent, self.clock.wall_ms())
    }

    #[cfg(test)]
    pub fn set_quick_unlock_now(&self, id: &str, enabled: bool) -> Reply {
        self.set_quick_unlock(id, enabled, self.clock.wall_ms())
    }

    #[cfg(test)]
    pub fn open_remote_vault_now(
        &self,
        selection: crate::remote::SourceSelection,
    ) -> Result<Reply, RemoteError> {
        self.open_remote_vault(selection, self.clock.wall_ms())
    }

    #[cfg(test)]
    pub fn open_remote_entry_now(
        &self,
        connection_id: &str,
        path: &str,
        file_id: Option<&str>,
    ) -> Result<Reply, RemoteError> {
        self.open_remote_entry(connection_id, path, file_id, self.clock.wall_ms())
    }

    #[cfg(test)]
    pub fn autofill_local_event_now(&self, event: LocalIpcEvent) -> Reply {
        self.autofill_local_event(event, self.clock.wall_ms())
    }

    /// 加载应用设置与最近列表。返回 true 表示最近列表损坏、已按空列表处理。
    /// 只第一次调用生效。
    pub(super) fn load_app_data(&self, app_data_dir: PathBuf) -> bool {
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
                let (recent, corrupted) =
                    RecentVaults::load_with_clock(app_data_dir.clone(), Arc::clone(&self.clock));
                let (connections, connections_corrupt) =
                    ConnectionsStore::load(app_data_dir.clone());
                self.with(|s| {
                    s.change_idle_timeout(stored.idle_timeout);
                    s.change_clipboard_timeout(stored.clipboard_timeout);
                    s.timers.lock_on_system = stored.lock_on_screen_sleep;
                    s.connections.dropbox_app_key = stored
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

    pub(super) fn recent(&self) -> Option<&RecentVaults> {
        self.local_data.get().map(|local| &local.recent)
    }

    pub(super) fn connections(&self) -> Option<&ConnectionsStore> {
        self.local_data.get().map(|local| &local.connections)
    }

    /// 最近列表，最新在前。未初始化时为空。
    pub(super) fn recent_vaults(&self) -> Vec<RecentVault> {
        self.recent().map(RecentVaults::list).unwrap_or_default()
    }

    pub(super) fn mark_recent(
        &self,
        id: &str,
        reason: Option<crate::UnavailableReason>,
        reply: &mut Reply,
    ) {
        if let Some(recent) = self.recent()
            && recent.mark_unavailable(id, reason).is_err()
        {
            reply.events.push(Event::RecentSaveFailed);
        }
    }

    pub(super) fn with<T>(&self, f: impl FnOnce(&mut State) -> T) -> T {
        let mut state = self.state.lock().unwrap_or_else(|e| e.into_inner());
        f(&mut state)
    }
}

#[cfg(test)]
pub(crate) mod tests;
