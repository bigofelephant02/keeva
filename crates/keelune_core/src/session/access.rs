//! Unlocking is addressed by vault ID. System references never appear in an access view.
use super::*;
use crate::remote::{RemoteVersion, SourceMode, SourceRead, SourceSelection, VaultSource};
mod files;
pub(super) use files::{CheckedHeader, CreatedMetadata};
mod types;
pub use types::*;

use crate::diagnostics::{
    DiagnosticEvent, DiagnosticLevel, DiagnosticMeta, DiagnosticOp, DiagnosticOutcome,
    DiagnosticReason, DiagnosticStage, identity_fingerprint, reason_from_file_error,
    reason_from_open_error, reason_from_read_error,
};
use std::collections::HashMap;

#[derive(Default)]
pub(super) struct AccessState {
    pub(super) target: Option<RecentVault>,
    pub(super) key: Option<FileSelection>,
    source_mode: Option<SourceMode>,
    issue: Option<AccessIssue>,
    pub(super) biometric: Option<BiometricMethod>,
    pub(super) capability_query: Option<Token>,
    pub(super) suspended: std::collections::HashSet<String>,
    pub(super) invalidated: std::collections::HashSet<String>,
    pub(super) last_failure_op_id: HashMap<String, u64>,
    inflight: HashMap<Token, Job>,
    reading: HashMap<Token, ActiveRead>,
    pub(super) started: bool,
    pub(super) stopped: bool,
}

impl AccessState {
    pub(super) fn connection_is_active(&self, connection_id: &str) -> bool {
        self.target
            .as_ref()
            .is_some_and(|target| target.source.connection_id() == Some(connection_id))
            || self.inflight.values().any(|job| {
                job.file
                    .as_ref()
                    .is_some_and(|file| file.source.connection_id() == Some(connection_id))
            })
            || self
                .reading
                .values()
                .any(|read| read.source.connection_id() == Some(connection_id))
    }

    pub(super) fn accept_saved_key_file(
        &mut self,
        key_file: Option<FileSelection>,
    ) -> Option<String> {
        let previous = std::mem::replace(&mut self.key, key_file);
        previous
            .filter(|old| {
                self.key
                    .as_ref()
                    .is_none_or(|new| new.reference != old.reference)
            })
            .map(|old| old.reference)
    }
}
struct ActiveRead {
    epoch: u64,
    vault_id: Option<String>,
    source: VaultSource,
    phase: AccessPhase,
    quick: bool,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Inspect {
    Open,
    Retry,
    Reload,
    Reauthorize,
    Restore,
}
enum Task {
    /// Only grant ownership survives revocation while the host finishes the request.
    Revoked,
    Inspect(Inspect),
    ChooseKey,
    Unlock {
        digest: Zeroizing<[u8; 32]>,
        quick: bool,
        key: Option<FileSelection>,
    },
    KeyForUnlock {
        digest: Zeroizing<[u8; 32]>,
        quick: bool,
        database: Zeroizing<Vec<u8>>,
        draft_identity: Option<FileIdentity>,
        writable: Option<bool>,
        remote_version: Option<RemoteVersion>,
        mode: SourceMode,
    },
}
impl Task {
    fn is_quick(&self) -> bool {
        matches!(
            self,
            Self::Unlock { quick: true, .. } | Self::KeyForUnlock { quick: true, .. }
        )
    }

    fn phase(&self) -> AccessPhase {
        match self {
            Self::Revoked => unreachable!("revoked jobs cannot determine the active phase"),
            Self::Inspect(Inspect::Restore) => AccessPhase::Restoring,
            Self::Inspect(_) | Self::ChooseKey => AccessPhase::Checking,
            Self::Unlock { .. } | Self::KeyForUnlock { .. } => AccessPhase::Unlocking,
        }
    }
}
#[derive(Clone, Copy, PartialEq, Eq)]
enum ReceiptKind {
    Pick,
    Drop,
    Read,
}

struct Job {
    epoch: u64,
    op: DiagnosticOp,
    op_id: u64,
    vault_id: Option<String>,
    related_op_id: Option<u64>,
    task: Task,
    file: Option<SourceSelection>,
    kind: ReceiptKind,
}
impl Job {
    fn new(
        epoch: u64,
        op_id: u64,
        vault_id: Option<String>,
        related_op_id: Option<u64>,
        task: Task,
    ) -> Self {
        let op = match &task {
            Task::Inspect(Inspect::Open) => DiagnosticOp::OpenVault,
            Task::Inspect(Inspect::Retry) => DiagnosticOp::RetryVault,
            Task::Inspect(Inspect::Reload) => DiagnosticOp::ReloadVault,
            Task::Inspect(Inspect::Reauthorize) => DiagnosticOp::ReauthorizeVault,
            Task::Inspect(Inspect::Restore) => DiagnosticOp::StartupRestore,
            Task::ChooseKey => DiagnosticOp::ChooseKeyFile,
            Task::Unlock { quick: true, .. } | Task::KeyForUnlock { quick: true, .. } => {
                DiagnosticOp::UnlockQuick
            }
            Task::Unlock { quick: false, .. } | Task::KeyForUnlock { quick: false, .. } => {
                DiagnosticOp::UnlockPassword
            }
            Task::Revoked => DiagnosticOp::OpenVault,
        };
        Self {
            epoch,
            op,
            op_id,
            vault_id,
            related_op_id,
            task,
            file: None,
            kind: ReceiptKind::Pick,
        }
    }
}

impl From<&RecentVault> for SourceSelection {
    fn from(v: &RecentVault) -> Self {
        Self {
            source: v.source.clone(),
            display_name: v.file_name.clone(),
            directory: Some(v.directory.clone()),
            writable: Some(!v.read_only),
        }
    }
}
impl From<&RecentVault> for VaultSummary {
    fn from(v: &RecentVault) -> Self {
        Self {
            id: v.id.clone(),
            source_kind: v.source.kind(),
            source_label: None,
            connection_id: v.source.connection_id().map(str::to_owned),
            display_name: v.display_name.clone(),
            file_name: v.file_name.clone(),
            directory: v.directory.clone(),
            kdbx_minor: v.kdbx_minor,
            kdf: v.kdf,
            last_opened_ms: v.last_opened_ms,
            read_only: v.read_only,
            unavailable_reason: v.unavailable_reason,
            key_file_name: v.key_file.as_ref().map(|k| k.display_name.clone()),
        }
    }
}
impl State {
    pub(super) fn revoke_access(&mut self) {
        self.access.inflight.retain(|_, job| {
            job.file
                .as_ref()
                .is_none_or(|file| file.source.local_reference().is_some())
        });
        for job in self.access.inflight.values_mut() {
            job.task = Task::Revoked;
        }
    }

    pub(super) fn access_retains_reference(&self, reference: &str) -> bool {
        self.access.target.as_ref().is_some_and(|target| {
            target.source.local_reference() == Some(reference)
                || target
                    .key_file
                    .as_ref()
                    .is_some_and(|file| file.reference == reference)
        }) || self
            .access
            .key
            .as_ref()
            .is_some_and(|file| file.reference == reference)
    }

    pub(super) fn phase(&self) -> AccessPhase {
        if self.create.as_ref().is_some_and(|p| p.epoch == self.epoch) {
            return AccessPhase::Checking;
        }
        if self.unlocked.is_some() {
            return AccessPhase::Unlocked;
        }
        if matches!(self.quick, Some(PendingQuick::Unlock { .. })) {
            return AccessPhase::Unlocking;
        }
        if let Some(j) = self
            .access
            .inflight
            .values()
            .find(|j| j.epoch == self.epoch && !matches!(j.task, Task::Revoked))
        {
            return j.task.phase();
        }
        if let Some(read) = self
            .access
            .reading
            .values()
            .find(|read| read.epoch == self.epoch)
        {
            return read.phase;
        }
        if self.access.target.is_some() {
            AccessPhase::Locked
        } else {
            AccessPhase::Welcome
        }
    }

    pub(super) fn issue(&mut self, kind: AccessIssueKind) {
        self.access.issue = Some(AccessIssue {
            serial: self.token(),
            id: self.access.target.as_ref().map(|v| v.id.clone()),
            kind,
        });
    }

    fn queue(&mut self, job: Job, effect: impl FnOnce(Token) -> Effect, reply: &mut Reply) {
        let token = self.token();
        self.access.inflight.insert(token, job);
        reply.effects.push(effect(token));
    }

    fn begin(
        &mut self,
        core: &Core,
        mut job: Job,
        file: impl Into<SourceSelection>,
        reply: &mut Reply,
    ) {
        let file = file.into();
        let max_bytes = job.task.limit() as u64;
        job.file = Some(file.clone());
        job.kind = ReceiptKind::Read;
        if let Some(reference) = file.source.local_reference().map(str::to_owned) {
            self.queue(
                job,
                |token| Effect::ReadFile {
                    token,
                    reference,
                    max_bytes,
                },
                reply,
            );
        } else {
            let token = self.token();
            match core.queue_remote_read(self, token, file.source) {
                Ok(effect) => {
                    self.access.inflight.insert(token, job);
                    reply.effects.push(effect);
                }
                Err(error) => self.issue(AccessIssueKind::Open(remote::open_error(error))),
            }
        }
    }
}
impl Core {
    pub(super) fn begin_remote_open(&self, selection: SourceSelection) -> Reply {
        self.track_access(|| {
            self.with(|state| {
                let mut reply = Reply::default();
                state.access.issue = None;
                self.leave_offline_selection(state);
                let job = Job::new(
                    state.epoch,
                    self.diagnostics.next_op_id(),
                    None,
                    None,
                    Task::Inspect(Inspect::Open),
                );
                state.begin(self, job, selection, &mut reply);
                reply
            })
        })
    }

    pub(super) fn leave_offline_selection(&self, state: &mut State) {
        if state.access.source_mode.take() != Some(SourceMode::OfflineCache) {
            return;
        }
        if let Some(target) = state.access.target.as_mut() {
            target.unavailable_reason = self
                .recent()
                .and_then(|recent| {
                    recent
                        .all_entries()
                        .into_iter()
                        .find(|record| record.id == target.id)
                })
                .and_then(|record| record.unavailable_reason);
        }
    }

    pub(super) fn cancel_quick_file(&self, state: &mut State, reply: &mut Reply) {
        let pending = state
            .access
            .inflight
            .values()
            .any(|j| j.epoch == state.epoch && j.task.is_quick());
        let reading = state
            .access
            .reading
            .values()
            .any(|r| r.epoch == state.epoch && r.quick);
        if pending || reading {
            self.lock_state(state, reply, LockReason::Switched);
        }
    }

    pub(super) fn begin_reload(&self, state: &mut State, file: SourceSelection, reply: &mut Reply) {
        state.access.issue = None;
        let op_id = self.diagnostics.next_op_id();
        let vault_id = state.access.target.as_ref().map(|v| v.id.clone());
        let related_op_id = vault_id
            .as_deref()
            .and_then(|id| state.access.last_failure_op_id.get(id).copied());
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::INFO,
                DiagnosticOp::ReloadVault,
                DiagnosticStage::FileRead,
                DiagnosticOutcome::Started,
                op_id,
            )
            .vault(vault_id.clone())
            .related_op(related_op_id),
        );
        state.begin(
            self,
            Job::new(
                state.epoch,
                op_id,
                vault_id,
                related_op_id,
                Task::Inspect(Inspect::Reload),
            ),
            file,
            reply,
        );
    }

    pub(super) fn begin_unlock(
        &self,
        state: &mut State,
        target: &RecentVault,
        digest: Zeroizing<[u8; 32]>,
        quick: bool,
        op_id: Option<u64>,
        reply: &mut Reply,
    ) {
        let op_id = op_id.unwrap_or_else(|| self.diagnostics.next_op_id());
        let vault_id = Some(target.id.clone());
        let related_op_id = state.access.last_failure_op_id.get(&target.id).copied();
        let op = if quick {
            DiagnosticOp::UnlockQuick
        } else {
            DiagnosticOp::UnlockPassword
        };
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::INFO,
                op,
                DiagnosticStage::FileRead,
                DiagnosticOutcome::Started,
                op_id,
            )
            .vault(vault_id.clone())
            .related_op(related_op_id)
            .meta(DiagnosticMeta {
                quick: Some(quick),
                has_key_file: Some(state.access.key.is_some()),
                ..DiagnosticMeta::default()
            }),
        );
        let job = Job::new(
            state.epoch,
            op_id,
            vault_id,
            related_op_id,
            Task::Unlock {
                digest,
                quick,
                key: state.access.key.clone(),
            },
        );
        state.begin(self, job, SourceSelection::from(target), reply);
    }
    pub fn access_view(&self) -> AccessView {
        self.with(|s| self.project_access(s))
    }

    fn vault_summary(&self, vault: &RecentVault) -> VaultSummary {
        let mut summary = VaultSummary::from(vault);
        summary.source_label = vault.source.connection_id().and_then(|id| {
            self.local_data
                .get()?
                .connections
                .get(id)
                .map(|connection| connection.display_name)
        });
        summary
    }

    fn project_access(&self, s: &State) -> AccessView {
        let visible_target = s.access.target.as_ref().filter(|vault| {
            vault.source.kind() != crate::remote::VaultSourceKind::Dropbox
                || s.dropbox_app_key.is_some()
        });
        let mut target = visible_target.map(|v| self.vault_summary(v));
        if let Some(t) = &mut target {
            t.key_file_name = s.access.key.as_ref().map(|k| k.display_name.clone());
        }
        let recent: Vec<_> = self
            .recent_vaults()
            .into_iter()
            .filter(|vault| {
                vault.source.kind() != crate::remote::VaultSourceKind::Dropbox
                    || s.dropbox_app_key.is_some()
            })
            .collect();
        let phase = s.phase();
        let mut actions = Vec::new();
        let mut add = |kind, id: Option<&str>, enabled| {
            actions.push(AccessAction {
                kind,
                id: id.map(str::to_owned),
                enabled,
            })
        };
        use AccessActionKind as A;
        let available =
            !s.access.stopped && matches!(phase, AccessPhase::Locked | AccessPhase::Welcome);
        let sign_in_available = available;
        add(A::OpenFile, None, available);
        for record in &recent {
            let id = Some(record.id.as_str());
            add(
                A::SelectRecent,
                id,
                !s.access.stopped && phase != AccessPhase::Unlocked,
            );
            add(A::ForgetRecent, id, !s.access.stopped);
            add(
                A::RevealRecent,
                id,
                !s.access.stopped && record.source.local_reference().is_some(),
            );
        }
        if let Some(v) = visible_target {
            let id = Some(v.id.as_str());
            if let Some(reason) = v.unavailable_reason {
                for r in reason.actions() {
                    match r {
                        crate::recent::RecoveryAction::Retry => {
                            add(A::Retry, id, sign_in_available)
                        }
                        crate::recent::RecoveryAction::Reauthorize => {
                            add(A::Reauthorize, id, sign_in_available)
                        }
                        crate::recent::RecoveryAction::OpenOfflineCache => {
                            if sign_in_available
                                && v.source.connection_id().is_some()
                                && self.local_data.get().is_some_and(|local| {
                                    local.cache.has_valid_entry(&v.id, &v.source)
                                })
                            {
                                add(A::OpenOfflineCache, id, true);
                            }
                        }
                        crate::recent::RecoveryAction::ChooseOther => {}
                    }
                }
            }
            let usable = sign_in_available && v.unavailable_reason.is_none();
            add(A::UnlockWithPassword, id, usable);
            add(A::ChooseKeyFile, id, usable);
            if s.access.key.is_some() {
                add(A::ClearKeyFile, id, usable);
            }
            if !s.access.invalidated.contains(&v.id)
                && let Some(q) = self.recent().and_then(|r| r.registration(&v.id))
            {
                add(
                    A::QuickUnlock,
                    id,
                    sign_in_available
                        && s.quick.is_none()
                        && s.access.source_mode != Some(SourceMode::OfflineCache)
                        && v.unavailable_reason.is_none()
                        && v.identity.is_some()
                        && s.access.biometric.is_some()
                        && !s.access.suspended.contains(&v.id)
                        && !q.requires_password
                        && v.quick_unlock.as_ref().is_none_or(|q| !q.requires_password)
                        && s.access.key == v.key_file,
                );
            }
        }
        AccessView {
            biometric: s.access.biometric,
            phase,
            target,
            recent: recent.iter().map(|v| self.vault_summary(v)).collect(),
            actions,
            issue: s.access.issue.clone(),
        }
    }

    /// Attribute a change to the operation that made it while holding the session lock.
    fn edit_access<T>(
        &self,
        reply: &mut Reply,
        edit: impl FnOnce(&mut State, &mut Reply) -> T,
    ) -> T {
        self.with(|s| {
            let before = self.project_access(s);
            let result = edit(s, reply);
            if reply.events.is_empty() && before != self.project_access(s) {
                reply.events.push(Event::AccessChanged);
            }
            result
        })
    }

    pub(super) fn track_access(&self, f: impl FnOnce() -> Reply) -> Reply {
        let before = self.access_view();
        let mut reply = f();
        self.autofill_session_changed(&mut reply);
        if before != self.access_view() && reply.events.is_empty() {
            reply.events.push(Event::AccessChanged);
        }
        reply
    }

    pub fn start(&self, path: PathBuf) -> Reply {
        let mut reply = self.track_access(|| self.start_inner(path));
        if let Some(data) = self.local_data.get() {
            reply.append(self.autofill_start(&data.directory));
        }
        reply
    }
    fn start_inner(&self, path: PathBuf) -> Reply {
        self.load_app_data(path);
        let Some(local) = self.local_data.get() else {
            return Reply::default();
        };
        let recent_corrupt = local.recent_corrupt;
        let connections_corrupt = local.connections_corrupt;
        let mut reply = self.with(|s| {
            let mut reply = Reply::default();
            if s.access.started || s.access.stopped {
                return None;
            }
            s.access.started = true;
            if recent_corrupt {
                s.issue(AccessIssueKind::SaveFailed);
                let op_id = self.diagnostics.next_op_id();
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::ERROR,
                        DiagnosticOp::StartupRestore,
                        DiagnosticStage::ReferenceResolve,
                        DiagnosticOutcome::Failed,
                        op_id,
                    )
                    .reason(Some(DiagnosticReason::RecentCorrupted)),
                );
            }
            if connections_corrupt {
                reply
                    .events
                    .push(Event::ConnectionFailed(crate::remote::RemoteError::Storage));
            }
            if let Some(v) = self
                .recent()
                .and_then(RecentVaults::startup_selection)
                .filter(|vault| {
                    vault.source.kind() != crate::remote::VaultSourceKind::Dropbox
                        || s.dropbox_app_key.is_some()
                })
            {
                let file = SourceSelection::from(&v);
                let op_id = self.diagnostics.next_op_id();
                let vault_id = Some(v.id.clone());
                let fp = v.identity.as_ref().and_then(identity_fingerprint);
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::INFO,
                        DiagnosticOp::StartupRestore,
                        DiagnosticStage::ReferenceResolve,
                        DiagnosticOutcome::Started,
                        op_id,
                    )
                    .vault(vault_id.clone())
                    .fingerprint(fp),
                );
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::INFO,
                        DiagnosticOp::StartupRestore,
                        DiagnosticStage::FileRead,
                        DiagnosticOutcome::Started,
                        op_id,
                    )
                    .vault(vault_id.clone()),
                );
                self.select(s, v, &mut reply);
                s.begin(
                    self,
                    Job::new(
                        s.epoch,
                        op_id,
                        vault_id,
                        None,
                        Task::Inspect(Inspect::Restore),
                    ),
                    file,
                    &mut reply,
                );
            }
            if s.access.capability_query.is_none() {
                s.refresh_capability(&mut reply);
            }
            Some(reply)
        });
        if let Some(reply) = &mut reply {
            reply.effects.extend(self.sweep_quick_unlock().effects);
        }
        reply.unwrap_or_default()
    }

    pub fn shutdown(&self) -> Reply {
        self.track_access(|| self.autofill_shutdown(|| self.shutdown_inner()))
    }
    fn shutdown_inner(&self) -> Reply {
        self.with(|s| {
            let mut reply = Reply::default();
            let vault_id = s.access.target.as_ref().map(|v| v.id.clone());
            s.access.stopped = true;
            s.access.capability_query = None;
            s.sweep = None;
            if let Some(export) = s.pending_diagnostic_export.take() {
                s.receipt_diagnostics.remember(
                    export.token,
                    DiagnosticOp::DiagnosticExport,
                    export.op_id,
                    None,
                );
                match export.phase {
                    DiagnosticExportPhase::Choosing => {}
                    DiagnosticExportPhase::Writing {
                        grant,
                        claimed: false,
                    } => {
                        reply.effects.push(Effect::DiscardSaveGrant { grant });
                    }
                    DiagnosticExportPhase::Writing {
                        grant,
                        claimed: true,
                    } => {
                        s.retired_new_writes.insert(export.token, grant);
                    }
                }
            }
            self.lock_state(s, &mut reply, LockReason::Manual);
            s.close_request = None;
            let refs = self.take_selection(s);
            self.release_access_refs(s, refs, &mut reply);
            reply.effects.push(Effect::SetStatusItem { item: None });
            let op_id = self.diagnostics.next_op_id();
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::Quit,
                    DiagnosticStage::FinalAllow,
                    DiagnosticOutcome::Allowed,
                    op_id,
                )
                .vault(vault_id),
            );
            reply
        })
    }

    pub fn set_quick_unlock(&self, id: &str, enabled: bool, _now_ms: u64) -> Reply {
        self.track_access(|| {
            self.with(|s| {
                let mut reply = Reply::default();
                if s.access.stopped {
                    return reply;
                }
                let Some(v) = s.access.target.clone() else {
                    return reply;
                };
                if v.id != id {
                    return reply;
                }
                if enabled {
                    if s.access.biometric.is_none() || v.identity.is_none() {
                        reply.events.push(Event::QuickUnlockEnableFailed(
                            QuickUnlockError::NotAvailable,
                        ));
                        return reply;
                    }
                    self.begin_enrollment(s, &v, &mut reply);
                } else {
                    self.disable_enrollment(s, &v, &mut reply);
                }
                reply
            })
        })
    }

    /// Remove only disabled Dropbox access. Persistent records still own remembered references.
    pub(super) fn clear_disabled_dropbox_access(&self, state: &mut State) -> Vec<String> {
        let mut vault_ids: std::collections::HashSet<_> = self
            .recent()
            .map(RecentVaults::all_entries)
            .unwrap_or_default()
            .into_iter()
            .filter(|vault| vault.source.kind() == crate::remote::VaultSourceKind::Dropbox)
            .map(|vault| vault.id)
            .collect();
        let dropbox_target =
            state.access.target.as_ref().is_some_and(|target| {
                target.source.kind() == crate::remote::VaultSourceKind::Dropbox
            });
        if dropbox_target && let Some(target) = &state.access.target {
            vault_ids.insert(target.id.clone());
        }
        state.access.inflight.retain(|_, job| {
            let dropbox_job =
                job.file.as_ref().is_some_and(|file| {
                    file.source.kind() == crate::remote::VaultSourceKind::Dropbox
                }) || job
                    .vault_id
                    .as_ref()
                    .is_some_and(|id| vault_ids.contains(id));
            if !dropbox_job {
                return true;
            }
            // Keep local receipt ownership so a late picked/read key is returned to the host.
            if job
                .file
                .as_ref()
                .is_none_or(|file| file.source.local_reference().is_some())
            {
                job.task = Task::Revoked;
                true
            } else {
                false
            }
        });
        state.access.reading.retain(|_, read| {
            read.source.kind() != crate::remote::VaultSourceKind::Dropbox
                && read
                    .vault_id
                    .as_ref()
                    .is_none_or(|id| !vault_ids.contains(id))
        });
        if matches!(state.quick.as_ref(), Some(PendingQuick::Unlock { id, .. }) if vault_ids.contains(id))
        {
            state.quick = None;
        }
        if dropbox_target {
            state.access.issue = None;
            self.take_selection(state)
        } else {
            Vec::new()
        }
    }

    fn take_selection(&self, s: &mut State) -> Vec<String> {
        let mut refs = Vec::new();
        if let Some(v) = s.access.target.take() {
            refs.extend(v.source.local_reference().map(str::to_owned));
            if let Some(key) = v.key_file {
                refs.push(key.reference);
            }
        }
        s.access.source_mode = None;
        if let Some(k) = s.access.key.take() {
            refs.push(k.reference);
        }
        refs
    }

    pub(super) fn select(&self, s: &mut State, record: RecentVault, reply: &mut Reply) {
        let refs = self.take_selection(s);
        s.access.key = record.key_file.clone();
        s.access.target = Some(record);
        self.lock_state(s, reply, LockReason::Switched);
        s.access.issue = None;
        s.refresh_capability(reply);
        self.release_access_refs(s, refs, reply);
    }

    pub(super) fn release_access_refs(&self, s: &State, refs: Vec<String>, reply: &mut Reply) {
        let all = self
            .recent()
            .map(RecentVaults::all_entries)
            .unwrap_or_default();
        let mut seen = std::collections::HashSet::new();
        for reference in refs {
            if reference.is_empty()
                || !seen.insert(reference.clone())
                || s.creation_retains(&reference)
                || s.unlocked
                    .as_ref()
                    .and_then(|vault| vault.draft_picker.as_ref())
                    .is_some_and(|picker| picker.retains(&reference))
                || s.unlocked
                    .as_ref()
                    .and_then(|vault| vault.totp_setup.as_ref())
                    .is_some_and(|setup| setup.retains(&reference))
                || s.unlocked
                    .as_ref()
                    .is_some_and(|u| u.credential_picker.retains(&reference))
                || s.pending_save
                    .as_ref()
                    .is_some_and(|save| save.uses_reference(&reference))
                || s.access_retains_reference(&reference)
                || all.iter().any(|v| {
                    v.source.local_reference() == Some(reference.as_str())
                        || v.key_file
                            .as_ref()
                            .is_some_and(|f| f.reference == reference)
                })
                || s.access.inflight.values().any(|j| {
                    j.file
                        .as_ref()
                        .is_some_and(|f| f.source.local_reference() == Some(reference.as_str()))
                })
                || s.access
                    .reading
                    .values()
                    .any(|r| r.source.local_reference() == Some(reference.as_str()))
            {
                continue;
            }
            if !reply.effects.contains(&Effect::ReleaseReference {
                reference: reference.clone(),
            }) {
                reply.effects.push(Effect::ReleaseReference { reference });
            }
        }
    }

    pub fn file_dropped(&self, handle: String) -> Reply {
        self.file_dropped_in_context(handle, draft::DropContext::Access)
    }

    pub fn file_dropped_in_context(&self, handle: String, context: draft::DropContext) -> Reply {
        self.track_access(|| match context {
            draft::DropContext::Access => self.dropped_inner(handle),
            draft::DropContext::TotpSetup { session, revision } => {
                self.begin_draft_totp_drop_image(handle, &session, revision.as_ref())
            }
        })
    }
    fn dropped_inner(&self, handle: String) -> Reply {
        self.with(|s| {
            let mut reply = Reply::default();
            let op_id = self.diagnostics.next_op_id();
            if s.access.stopped || !matches!(s.phase(), AccessPhase::Welcome | AccessPhase::Locked)
            {
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::WARN,
                        DiagnosticOp::OpenVault,
                        DiagnosticStage::ReferenceResolve,
                        DiagnosticOutcome::Blocked,
                        op_id,
                    )
                    .reason(Some(DiagnosticReason::Busy)),
                );
                reply.effects.push(Effect::DiscardHandle { handle });
            } else {
                self.diagnostics.record(DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::OpenVault,
                    DiagnosticStage::ReferenceResolve,
                    DiagnosticOutcome::Started,
                    op_id,
                ));
                let mut job = Job::new(s.epoch, op_id, None, None, Task::Inspect(Inspect::Open));
                job.kind = ReceiptKind::Drop;
                s.queue(
                    job,
                    |token| Effect::CreateReference { token, handle },
                    &mut reply,
                );
            }
            reply
        })
    }

    pub fn submit_access(&self, intent: AccessIntent) -> Reply {
        self.submit_access_at(intent, 0)
    }

    /// Timestamp the synchronous cache unlock with the caller's monotonic clock.
    pub fn submit_access_at(&self, intent: AccessIntent, now_ms: u64) -> Reply {
        self.track_access(|| {
            if let AccessIntent::UnlockWithPassword { id, secret } = intent {
                if self.with(|state| state.access.source_mode == Some(SourceMode::OfflineCache)) {
                    return self.unlock_offline_cache(&id, secret, now_ms);
                }
                self.submit_inner(AccessIntent::UnlockWithPassword { id, secret })
            } else {
                self.submit_inner(intent)
            }
        })
    }
    pub(super) fn begin_retry_target(&self, s: &mut State, v: &RecentVault, reply: &mut Reply) {
        let op_id = self.diagnostics.next_op_id();
        let related_op_id = s.access.last_failure_op_id.get(&v.id).copied();
        let vault_id = Some(v.id.clone());
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::INFO,
                DiagnosticOp::RetryVault,
                DiagnosticStage::ReferenceResolve,
                DiagnosticOutcome::Started,
                op_id,
            )
            .vault(vault_id.clone())
            .related_op(related_op_id)
            .fingerprint(v.identity.as_ref().and_then(identity_fingerprint)),
        );
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::INFO,
                DiagnosticOp::RetryVault,
                DiagnosticStage::FileRead,
                DiagnosticOutcome::Started,
                op_id,
            )
            .vault(vault_id.clone())
            .related_op(related_op_id),
        );
        s.begin(
            self,
            Job::new(
                s.epoch,
                op_id,
                vault_id,
                related_op_id,
                Task::Inspect(Inspect::Retry),
            ),
            SourceSelection::from(v),
            reply,
        );
    }

    fn submit_inner(&self, intent: AccessIntent) -> Reply {
        self.with(|s| {
            let mut reply = Reply::default();
            let (kind, id) = intent.action();
            if !self
                .project_access(s)
                .actions
                .iter()
                .any(|a| a.enabled && a.kind == kind && a.id.as_deref() == id)
            {
                return reply;
            }
            let target = s.access.target.clone();
            let history = self.recent_vaults();
            use AccessIntent as I;
            match intent {
                I::SelectRecent(id) => {
                    if target.as_ref().is_none_or(|current| current.id != id)
                        && let Some(v) = history.into_iter().find(|v| v.id == id)
                    {
                        self.select(s, v, &mut reply);
                    }
                }
                I::ForgetRecent(id) => {
                    if let Some(v) = history.into_iter().find(|v| v.id == id)
                        && let Some(r) = self.recent()
                    {
                        s.access.last_failure_op_id.remove(&v.id);
                        match r.forget_id(&v.id) {
                            Ok(true) => {
                                if v.source.connection_id().is_some()
                                    && self.local_data.get().is_some_and(|local| {
                                        local.cache.remove_vault(&v.id).is_err()
                                    })
                                {
                                    reply
                                        .events
                                        .push(Event::ConnectionFailed(RemoteError::Storage));
                                    s.issue(AccessIssueKind::SaveFailed);
                                }
                                let mut refs: Vec<_> = v
                                    .source
                                    .local_reference()
                                    .map(str::to_owned)
                                    .into_iter()
                                    .collect();
                                if let Some(k) = v.key_file {
                                    refs.push(k.reference);
                                }
                                self.release_access_refs(s, refs, &mut reply);
                            }
                            Err(_) => s.issue(AccessIssueKind::SaveFailed),
                            _ => {}
                        }
                    }
                }
                I::RevealRecent(id) => {
                    if let Some(v) = history.into_iter().find(|v| v.id == id)
                        && let Some(reference) = v.source.local_reference()
                    {
                        reply.effects.push(Effect::RevealInFileManager {
                            reference: reference.to_owned(),
                        });
                    }
                }
                I::OpenFile => {
                    s.access.issue = None;
                    let op_id = self.diagnostics.next_op_id();
                    self.diagnostics.record(DiagnosticEvent::new(
                        DiagnosticLevel::INFO,
                        DiagnosticOp::OpenVault,
                        DiagnosticStage::SystemPick,
                        DiagnosticOutcome::Started,
                        op_id,
                    ));
                    s.queue(
                        Job::new(s.epoch, op_id, None, None, Task::Inspect(Inspect::Open)),
                        |token| Effect::PickOpenFile {
                            token,
                            extensions: vec!["kdbx".into()],
                        },
                        &mut reply,
                    );
                }
                I::Retry(_) => {
                    self.begin_retry_target(s, &target.unwrap(), &mut reply);
                }
                I::Reauthorize(_) => {
                    let v = target.unwrap();
                    match &v.source {
                        VaultSource::Dropbox { connection_id, .. } => {
                            match self.begin_dropbox_auth_locked(s, Some(connection_id)) {
                                Ok(next) => reply.append(next),
                                Err(error) => reply.events.push(Event::ConnectionFailed(error)),
                            }
                            return reply;
                        }
                        VaultSource::WebDav { .. } => {
                            reply
                                .events
                                .push(Event::ConnectionFailed(RemoteError::Unsupported));
                            return reply;
                        }
                        VaultSource::Local { .. } => {}
                    }
                    let op_id = self.diagnostics.next_op_id();
                    let related_op_id = s.access.last_failure_op_id.get(&v.id).copied();
                    let vault_id = Some(v.id);
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::INFO,
                            DiagnosticOp::ReauthorizeVault,
                            DiagnosticStage::SystemPick,
                            DiagnosticOutcome::Started,
                            op_id,
                        )
                        .vault(vault_id.clone())
                        .related_op(related_op_id),
                    );
                    s.queue(
                        Job::new(
                            s.epoch,
                            op_id,
                            vault_id,
                            related_op_id,
                            Task::Inspect(Inspect::Reauthorize),
                        ),
                        |token| Effect::PickOpenFile {
                            token,
                            extensions: vec!["kdbx".into()],
                        },
                        &mut reply,
                    );
                }
                I::ChooseKeyFile(_) => {
                    let v = target.unwrap();
                    let op_id = self.diagnostics.next_op_id();
                    let vault_id = Some(v.id);
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::INFO,
                            DiagnosticOp::ChooseKeyFile,
                            DiagnosticStage::SystemPick,
                            DiagnosticOutcome::Started,
                            op_id,
                        )
                        .vault(vault_id.clone()),
                    );
                    s.queue(
                        Job::new(s.epoch, op_id, vault_id, None, Task::ChooseKey),
                        |token| Effect::PickOpenFile {
                            token,
                            extensions: vec![],
                        },
                        &mut reply,
                    );
                }
                I::ClearKeyFile(_) => {
                    if s.access.key.is_some() {
                        self.change_key(s, None, &mut reply);
                    }
                }
                I::UnlockWithPassword { secret, .. } => {
                    let v = target.unwrap();
                    if secret.is_empty() {
                        let op_id = self.diagnostics.next_op_id();
                        self.diagnostics.record(
                            DiagnosticEvent::new(
                                DiagnosticLevel::WARN,
                                DiagnosticOp::UnlockPassword,
                                DiagnosticStage::RustVerify,
                                DiagnosticOutcome::Failed,
                                op_id,
                            )
                            .vault(Some(v.id))
                            .reason(Some(DiagnosticReason::EmptyPassword)),
                        );
                        s.issue(AccessIssueKind::Password(OpenError::EmptyPassword));
                        return reply;
                    }
                    if secret.len() > kdbx::MAX_PASSWORD_BYTES {
                        let op_id = self.diagnostics.next_op_id();
                        self.diagnostics.record(
                            DiagnosticEvent::new(
                                DiagnosticLevel::WARN,
                                DiagnosticOp::UnlockPassword,
                                DiagnosticStage::RustVerify,
                                DiagnosticOutcome::Failed,
                                op_id,
                            )
                            .vault(Some(v.id))
                            .reason(Some(DiagnosticReason::PasswordTooLong)),
                        );
                        s.issue(AccessIssueKind::Password(OpenError::Read(
                            ReadError::PasswordTooLong,
                        )));
                        return reply;
                    }
                    s.access.issue = None;
                    self.begin_unlock(s, &v, password_digest(&secret), false, None, &mut reply);
                }
                I::QuickUnlock(_) => {
                    let v = target.unwrap();
                    if let Some(q) = self.recent().and_then(|r| r.registration(&v.id))
                        && !q.requires_password
                    {
                        s.access.issue = None;
                        let token = s.token();
                        let op_id = self.diagnostics.next_op_id();
                        self.diagnostics.record(
                            DiagnosticEvent::new(
                                DiagnosticLevel::INFO,
                                DiagnosticOp::UnlockQuick,
                                DiagnosticStage::DeviceAuth,
                                DiagnosticOutcome::Started,
                                op_id,
                            )
                            .vault(Some(v.id.clone()))
                            .related_op(s.access.last_failure_op_id.get(&v.id).copied()),
                        );
                        reply.effects.push(Effect::KeychainGet {
                            account: q.account.clone(),
                            token,
                            prompt: "解锁密码库".into(),
                        });
                        s.quick = Some(PendingQuick::Unlock {
                            token,
                            op_id,
                            id: v.id,
                            quick: q,
                        });
                    }
                }
            }
            reply
        })
    }
}

impl State {
    pub(super) fn refresh_capability(&mut self, reply: &mut Reply) {
        if self.access.stopped {
            return;
        }
        let token = self.token();
        self.access.capability_query = Some(token);
        reply.effects.push(Effect::BiometricCapability { token });
    }
}
