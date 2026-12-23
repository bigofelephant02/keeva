//! Cohesive operation state owned by the application session.

use super::connections::{PendingConnection, PendingConnectionMode, RetiredConnectionWrite};
use super::quick_unlock::PendingQuick;
use super::*;
use std::collections::{HashMap, HashSet, VecDeque};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(super) enum TokenOwner {
    Access,
    BiometricCapability,
    QuickUnlock,
    KeychainSweep,
    ConnectionStore,
    ConnectionDelete,
    DropboxAuth,
    Remote,
    Create,
    Save,
    AttachmentExport,
    VaultImport,
    VaultExport,
    DiagnosticExport,
    DraftAttachmentPicker,
    TotpSetup,
    CredentialKeyPicker,
    Clipboard,
    WebsiteOpen,
    RetiredFile,
}

#[derive(Default)]
pub(super) struct TokenRegistry {
    next: Token,
    owners: HashMap<Token, TokenOwner>,
}

impl TokenRegistry {
    pub(super) fn issue_raw(&mut self) -> Token {
        self.next += 1;
        self.next
    }

    pub(super) fn issue(&mut self, owner: TokenOwner) -> Token {
        let token = self.issue_raw();
        self.owners.insert(token, owner);
        token
    }

    pub(super) fn owner(&self, token: Token) -> Option<TokenOwner> {
        self.owners.get(&token).copied()
    }

    pub(super) fn retire(&mut self, token: Token, owner: TokenOwner) {
        self.owners.insert(token, owner);
    }

    pub(super) fn remove(&mut self, token: Token) {
        self.owners.remove(&token);
    }
}

/// Shared late file receipts, not the state of a particular product flow.
#[derive(Default)]
pub(super) struct LateFileTracker {
    pub(super) retired_new_writes: HashMap<Token, String>,
    pub(super) receipt_diagnostics: receipt_diagnostics::ReceiptDiagnostics,
}

#[derive(Default)]
pub(super) struct SaveCoordinator {
    pub(super) pending: Option<save::Pending>,
    pub(super) verified_web_totp: Option<save::VerifiedWebTotpSave>,
    pub(super) failed_web_totp: Option<(String, crate::WebTotpBindError)>,
    pub(super) verified_passkey_create: Option<save::VerifiedPasskeySave>,
    pub(super) failed_passkey_create: Option<(String, crate::PasskeySessionError)>,
    pub(super) block: Option<save::SaveBlock>,
}

#[derive(Default)]
pub(super) struct ConnectionOps {
    pub(super) remote: remote::RemoteState,
    pub(super) dropbox_auth: dropbox_auth::DropboxAuthState,
    pub(super) dropbox_app_key: Option<String>,
    pub(super) pending: Option<PendingConnection>,
    pub(super) retired_writes: HashMap<Token, RetiredConnectionWrite>,
    pub(super) deletes: HashSet<Token>,
    pub(super) active_http_tasks: HashMap<Token, HttpTaskLease>,
}

#[derive(Default)]
pub(super) struct SecurityTimers {
    pub(super) clip: Option<Clip>,
    pub(super) pending_timeout_notice: Option<Token>,
    pub(super) idle_ms: u64,
    pub(super) clipboard_ms: u64,
    pub(super) lock_on_system: bool,
}

#[derive(Default)]
pub(super) struct ExportOps {
    pub(super) pending_diagnostic: Option<export_tx::ExportTx>,
    pub(super) last_diagnostic: Option<DiagnosticExportOutcome>,
}

#[derive(Default)]
pub(super) struct CloseCoordinator {
    pub(super) pending: Option<close::PendingClose>,
    pub(super) completed: VecDeque<String>,
    pub(super) termination: close::TerminationCoordinator,
}

#[derive(Default)]
pub(super) struct QuickUnlockOps {
    pub(super) pending: Option<PendingQuick>,
    pub(super) retired_writes: HashMap<Token, String>,
    pub(super) sweep: Option<Token>,
    pub(super) startup_unverified: HashMap<String, String>,
    pub(super) auto_unlock: auto_quick_unlock::AutoQuickUnlockState,
}

pub(super) struct PendingUrl {
    pub(super) token: Token,
    pub(super) claimed: bool,
}

pub(super) struct Clip {
    pub(super) claimed: bool,
    pub(super) pending_feedback: Option<(ClipboardSource, ClipboardField)>,
    pub(super) token: Token,
    pub(super) op_id: u64,
    pub(super) owner: Option<String>,
    pub(super) vault_id: Option<String>,
    pub(super) written_at_ms: u64,
    pub(super) clear_at_ms: u64,
}

impl Clip {
    pub(super) fn finish_write(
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

pub(in crate::session) struct Unlocked {
    pub(super) workspace: String,
    pub(super) generator: Option<generator::Candidate>,
    pub(super) draft_auth: Option<draft::Authenticated>,
    pub(super) source_mode: crate::remote::SourceMode,
    pub(super) structure_command: Option<structure::Pending>,
    pub(super) structure_history: structure::Ledger,
    pub(super) drafts: draft::Store,
    pub(super) draft_picker: Option<draft::attachment_picker::PendingPicker>,
    pub(super) totp_setup: Option<draft::totp_setup::PendingTotpSetup>,
    pub(super) credential_picker: save::credential_picker::CredentialPicker,
    pub(super) settings_preview: Option<save::SettingsPreview>,
    pub(super) last_positive_history_items: Option<isize>,
    pub(super) last_positive_history_size: Option<isize>,
    pub(super) pending_url: Option<PendingUrl>,
    pub(super) pending_export: Option<export::PendingExport>,
    pub(super) pending_import: Option<transfer::PendingImport>,
    pub(super) pending_vault_export: Option<transfer::PendingVaultExport>,
    pub(super) browse_index: Option<workspace::BrowseIndex>,
    pub(super) active_scope: workspace::Scope,
    /// Identifies this immutable read model. If writes are added, they must advance
    /// the token under the state lock before replacing the visible KDBX snapshot.
    pub(super) snapshot: Token,
    pub(super) database: Database,
    pub(super) last_activity_ms: u64,
    pub(super) lock_at_ms: u64,
    /// 主密码摘要，供开启快速解锁使用；锁定时随会话清零。
    pub(super) digest: Zeroizing<[u8; 32]>,
    pub(super) key_file: Option<Zeroizing<String>>,
}

pub(super) struct HttpTaskLease {
    pub(super) epoch: u64,
    pub(super) mutating: bool,
    pub(super) claimed: bool,
    pub(super) request: HttpRequest,
}

#[derive(Default)]
pub(crate) struct State {
    pub(super) autofill_unlock: crate::autofill::requests::UnlockSlot,
    pub(super) system_fill: crate::autofill::system::SystemFillState,
    pub(super) passkey_session: crate::autofill::passkey_session::PasskeySessionState,
    pub(super) access: AccessState,
    pub(super) epoch: u64,
    pub(super) tokens: TokenRegistry,
    pub(super) files: LateFileTracker,
    pub(super) save: SaveCoordinator,
    pub(super) creation: Option<PendingCreate>,
    pub(super) connections: ConnectionOps,
    pub(super) timers: SecurityTimers,
    pub(super) exports: ExportOps,
    pub(super) close: CloseCoordinator,
    pub(super) quick: QuickUnlockOps,
    pub(super) diagnostics: Arc<DiagnosticLogger>,
    pub(super) standalone_generator: Option<generator::Candidate>,
    pub(super) unlocked: Option<Unlocked>,
    pub(super) menus: menu::Bindings,
}

impl State {
    pub(super) fn has_unlocked_dropbox_vault(&mut self) -> bool {
        self.unlocked.is_some()
            && self.access.target.as_ref().is_some_and(|target| {
                target.source.kind() == crate::remote::VaultSourceKind::Dropbox
            })
    }

    pub(in crate::session) fn close_coordination_active(&self) -> bool {
        self.close.termination.is_active() || self.close.pending.is_some()
    }

    pub(super) fn token(&mut self) -> Token {
        self.tokens.issue_raw()
    }

    pub(super) fn register_http_task(
        &mut self,
        token: Token,
        request: HttpRequest,
    ) -> HttpTaskSpec {
        let task = self
            .connections
            .active_http_tasks
            .entry(token)
            .or_insert(HttpTaskLease {
                epoch: self.epoch,
                mutating: request.mutating,
                claimed: false,
                request,
            });
        HttpTaskSpec {
            token,
            mutating: task.mutating,
        }
    }

    pub(super) fn wake(&self) -> Option<Effect> {
        let lock = self.unlocked.as_ref().map(|u| u.lock_at_ms);
        let clear = self
            .timers
            .clip
            .as_ref()
            .filter(|c| c.owner.is_some())
            .map(|c| c.clear_at_ms);
        let dropbox_auth = self.connections.dropbox_auth.wake_at_ms();
        lock.into_iter()
            .chain(clear)
            .chain(dropbox_auth)
            .min()
            .map(|at_ms| Effect::WakeAt { at_ms })
    }

    pub(super) fn change_idle_timeout(&mut self, timeout: crate::IdleTimeout) {
        self.timers.idle_ms = timeout.as_ms();
        if let Some(u) = self.unlocked.as_mut() {
            let deadline = u.last_activity_ms.saturating_add(self.timers.idle_ms);
            u.lock_at_ms = u.lock_at_ms.min(deadline);
        }
    }

    pub(super) fn change_clipboard_timeout(&mut self, timeout: crate::ClipboardTimeout) {
        self.timers.clipboard_ms = timeout.as_ms();
        if let Some(c) = self.timers.clip.as_mut().filter(|c| c.owner.is_some()) {
            let deadline = c.written_at_ms.saturating_add(self.timers.clipboard_ms);
            c.clear_at_ms = c.clear_at_ms.min(deadline);
        }
    }

    pub(super) fn connection_credentials_busy(&self, connection_id: &str) -> bool {
        self.connections.pending.as_ref().is_some_and(|pending| {
            pending.mode == PendingConnectionMode::Update
                && pending.record.connection_id == connection_id
        }) || self.connections.dropbox_auth.reauthorizing(connection_id)
    }

    pub(super) fn revoke_connection(&mut self) {
        if let Some(pending) = self.connections.pending.take() {
            if pending.claimed {
                self.connections.retired_writes.insert(
                    pending.token,
                    RetiredConnectionWrite {
                        account: pending.record.keychain_account,
                        mode: pending.mode,
                    },
                );
            } else {
                self.tokens.remove(pending.token);
            }
        }
    }

    pub(super) fn revoke_quick(&mut self) {
        let (token, op, op_id, vault_id) = match self.quick.pending.take() {
            Some(PendingQuick::Enable {
                token,
                op_id,
                id,
                quick,
                claimed: true,
            }) => {
                self.quick.retired_writes.insert(token, quick.account);
                (token, DiagnosticOp::QuickUnlockEnroll, op_id, id)
            }
            Some(PendingQuick::Enable {
                token,
                claimed: false,
                ..
            }) => {
                self.tokens.remove(token);
                return;
            }
            Some(PendingQuick::Unlock {
                token, op_id, id, ..
            }) => (token, DiagnosticOp::UnlockQuick, op_id, id),
            _ => return,
        };
        self.files
            .receipt_diagnostics
            .remember(token, op, op_id, Some(vault_id));
    }

    pub(super) fn record_late_receipt(
        &mut self,
        token: Token,
        op: DiagnosticOp,
        system_error: Option<SystemErrorDetail>,
    ) {
        if let Some((op_id, vault_id)) = self.files.receipt_diagnostics.take(token, op) {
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

    pub(super) fn claim_diagnostic_export_effect(&mut self, token: Token) -> bool {
        self.exports
            .pending_diagnostic
            .as_mut()
            .is_some_and(|export| export.claim(token))
    }

    pub(super) fn claim_remote_http_write(&mut self, token: Token) -> bool {
        let permitted = self
            .connections
            .active_http_tasks
            .get(&token)
            .is_some_and(|task| task.mutating && task.epoch == self.epoch && !task.claimed);
        if !permitted {
            return false;
        }
        if let Some(owner_token) = self.connections.remote.create_write_owner(token) {
            if !self.claim_creation_effect(owner_token) {
                return false;
            }
        } else {
            let writable = self
                .unlocked
                .as_ref()
                .is_some_and(|vault| workspace::write_restriction(self, vault).is_none());
            if !writable {
                return false;
            }
            if let Some(owner_token) = self.connections.remote.write_owner(token)
                && !self.claim_save_effect(owner_token)
            {
                return false;
            }
        }
        if let Some(task) = self.connections.active_http_tasks.get_mut(&token) {
            task.claimed = true;
            true
        } else {
            false
        }
    }
}
