//! Unlocking is addressed by vault ID. System references never appear in an access view.
use super::*;
use crate::remote::{RemoteVersion, SourceMode, SourceRead, SourceSelection, VaultSource};
mod files;
pub(super) use files::{CheckedHeader, CreatedMetadata};
mod lifecycle;
mod selection;
mod state;
pub(in crate::session) use state::*;
mod types;
pub use types::*;
#[cfg(test)]
mod tests;
mod view;

use crate::diagnostics::{
    DiagnosticEvent, DiagnosticLevel, DiagnosticMeta, DiagnosticOp, DiagnosticOutcome,
    DiagnosticReason, DiagnosticStage, identity_fingerprint, reason_from_file_error,
    reason_from_open_error, reason_from_read_error,
};

impl Core {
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
                s.clear_inspected_remote();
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

    pub fn submit_access_at(&self, intent: AccessIntent, now_ms: u64) -> Reply {
        self.track_access(|| {
            match &intent {
                AccessIntent::UnlockWithPassword { .. }
                | AccessIntent::SelectRecent(_)
                | AccessIntent::OpenFile
                | AccessIntent::ChooseKeyFile(_)
                | AccessIntent::ClearKeyFile(_)
                | AccessIntent::Retry(_)
                | AccessIntent::Reauthorize(_)
                | AccessIntent::OpenOfflineCache(_) => {
                    self.with(|s| s.quick.auto_unlock.disarm());
                }
                AccessIntent::QuickUnlock(_) => {
                    let mono = self.clock.monotonic_ms();
                    self.with(|s| s.quick.auto_unlock.disarm_with_cooldown(mono));
                }
                AccessIntent::ForgetRecent(_) | AccessIntent::RevealRecent(_) => {}
            }
            match intent {
                AccessIntent::UnlockWithPassword { id, secret } => {
                    if self.with(|state| state.access.source_mode == Some(SourceMode::OfflineCache))
                    {
                        return self.unlock_offline_cache(&id, secret, now_ms);
                    }
                    self.unlock_with_password(&id, secret, now_ms)
                }
                AccessIntent::OpenOfflineCache(id) => {
                    self.open_offline_cache(&id, now_ms).unwrap_or_default()
                }
                other => self.submit_inner(other),
            }
        })
    }

    /// Execute an access intent with explicit typed error reporting (including offline cache open).
    pub fn submit_access_intent_at(
        &self,
        intent: AccessIntent,
        now_ms: u64,
    ) -> Result<Reply, OpenError> {
        if let AccessIntent::OpenOfflineCache(id) = intent {
            return self
                .open_offline_cache(&id, now_ms)
                .map_err(|error| match error {
                    RemoteError::NotFound => OpenError::NotFound,
                    RemoteError::NotStarted => OpenError::StaleSession,
                    RemoteError::Busy => OpenError::Busy,
                    RemoteError::AuthExpired => OpenError::PermissionDenied,
                    RemoteError::TooLarge => OpenError::TooLarge,
                    RemoteError::Unsupported | RemoteError::DropboxNotConfigured => {
                        OpenError::Unsupported
                    }
                    _ => OpenError::Io,
                });
        }
        Ok(self.submit_access_at(intent, now_ms))
    }

    pub(in crate::session) fn begin_retry_target(
        &self,
        s: &mut State,
        v: &RecentVault,
        reply: &mut Reply,
    ) {
        s.clear_inspected_remote();
        s.revoke_background_restore(v.source.connection_id());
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
            let history = self.visible_recent(s);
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
                    self.submit_forget_recent(s, &id, history, &mut reply);
                }
                I::RevealRecent(id) => {
                    Self::submit_reveal_recent(&id, history, &mut reply);
                }
                I::OpenFile => {
                    self.submit_open_file(s, &mut reply);
                }
                I::Retry(_) => {
                    self.begin_retry_target(s, &target.unwrap(), &mut reply);
                }
                I::Reauthorize(_) => {
                    self.submit_reauthorize_target(s, target.unwrap(), &mut reply);
                }
                I::ChooseKeyFile(_) => {
                    self.submit_choose_key_file(s, target.unwrap(), &mut reply);
                }
                I::ClearKeyFile(_) => {
                    if s.access.key.is_some() {
                        self.change_key(s, None, &mut reply);
                    }
                }
                I::UnlockWithPassword { .. } | I::OpenOfflineCache(_) => {}
                I::QuickUnlock(_) => {
                    self.submit_quick_unlock(s, target.unwrap(), &mut reply);
                }
            }
            reply
        })
    }

    fn submit_forget_recent(
        &self,
        s: &mut State,
        id: &str,
        mut history: Vec<RecentVault>,
        reply: &mut Reply,
    ) {
        let Some(index) = history.iter().position(|v| v.id == id) else {
            return;
        };
        let Some(r) = self.recent() else {
            return;
        };
        match r.forget_id(id) {
            Ok(true) => {
                let v = history.remove(index);
                s.access.last_failure_op_id.remove(id);
                if s.access
                    .target
                    .as_ref()
                    .is_some_and(|target| target.id == id)
                {
                    self.switch_selection(s, history.into_iter().next(), reply);
                }
                if v.source.connection_id().is_some()
                    && self
                        .local_data
                        .get()
                        .is_some_and(|local| local.cache.remove_vault(&v.id).is_err())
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
                self.release_access_refs(s, refs, reply);
            }
            Err(_) => s.issue(AccessIssueKind::SaveFailed),
            _ => {}
        }
    }

    fn submit_reveal_recent(id: &str, history: Vec<RecentVault>, reply: &mut Reply) {
        if let Some(v) = history.into_iter().find(|v| v.id == id)
            && v.unavailable_reason.is_none()
            && let Some(reference) = v
                .source
                .local_reference()
                .filter(|reference| !reference.is_empty())
        {
            reply.effects.push(Effect::RevealInFileManager {
                reference: reference.to_owned(),
            });
        }
    }

    fn submit_open_file(&self, s: &mut State, reply: &mut Reply) {
        s.access.issue = None;
        s.clear_inspected_remote();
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
            reply,
        );
    }

    fn submit_reauthorize_target(&self, s: &mut State, v: RecentVault, reply: &mut Reply) {
        s.clear_inspected_remote();
        match &v.source {
            VaultSource::Dropbox { connection_id, .. } => {
                match self.begin_dropbox_auth_locked(s, Some(connection_id)) {
                    Ok(next) => reply.append(next),
                    Err(error) => reply.events.push(Event::ConnectionFailed(error)),
                }
                return;
            }
            VaultSource::WebDav { .. } => {
                reply
                    .events
                    .push(Event::ConnectionFailed(RemoteError::Unsupported));
                return;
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
            reply,
        );
    }

    fn submit_choose_key_file(&self, s: &mut State, v: RecentVault, reply: &mut Reply) {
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
            reply,
        );
    }

    pub(in crate::session) fn submit_quick_unlock(
        &self,
        s: &mut State,
        v: RecentVault,
        reply: &mut Reply,
    ) {
        let Some(q) = self.recent().and_then(|r| r.registration(&v.id)) else {
            return;
        };
        if q.requires_password {
            return;
        }
        s.quick
            .auto_unlock
            .disarm_with_cooldown(self.clock.monotonic_ms());
        s.access.issue = None;
        let token = s.tokens.issue(TokenOwner::QuickUnlock);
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
            interactive: true,
        });
        let can_prefetch_remote = v.source.connection_id().is_some()
            && v.unavailable_reason.is_none()
            && s.access.source_mode != Some(SourceMode::OfflineCache)
            && (v.source.kind() != crate::remote::VaultSourceKind::Dropbox
                || s.connections.dropbox_app_key.is_some())
            && !s.access.inspected_remote.as_ref().is_some_and(|cached| {
                cached.epoch == s.epoch
                    && cached.vault_id == v.id
                    && cached.source == v.source
                    && cached.identity == v.identity
            })
            && !s.access.inflight.values().any(|job| {
                job.epoch == s.epoch
                    && job.is_background_restore()
                    && job.vault_id.as_deref() == Some(v.id.as_str())
                    && job
                        .file
                        .as_ref()
                        .is_some_and(|file| file.source == v.source)
            })
            && !s.access.reading.values().any(|read| {
                read.epoch == s.epoch
                    && read.background_restore
                    && read.vault_id.as_deref() == Some(v.id.as_str())
                    && read.source == v.source
            });
        if can_prefetch_remote {
            let selection = SourceSelection::from(&v);
            let mut job = Job::new(
                s.epoch,
                self.diagnostics.next_op_id(),
                Some(v.id.clone()),
                None,
                Task::Inspect(Inspect::Restore),
            );
            job.background_restore = true;
            job.file = Some(selection.clone());
            job.kind = ReceiptKind::Read;
            let prefetch_token = s.tokens.issue(TokenOwner::Access);
            match self.queue_remote_read(s, prefetch_token, selection.source, Some(v.id.clone())) {
                Ok(remote_reply) => {
                    s.access.inflight.insert(prefetch_token, job);
                    reply.append(remote_reply);
                }
                Err(_) => {
                    s.tokens.remove(prefetch_token);
                }
            }
        }
        s.quick.pending = Some(PendingQuick::Unlock {
            token,
            op_id,
            id: v.id,
            quick: q,
        });
    }
}
