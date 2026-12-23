use std::collections::HashMap;
use std::sync::{Arc, Condvar, Mutex, OnceLock, Weak};

use super::*;

struct CorePersistGate {
    owner: Weak<DiagnosticLogger>,
    busy: Mutex<bool>,
    ready: Condvar,
}

pub(in crate::session) struct DiskPersistGuard(Arc<CorePersistGate>);

impl Drop for DiskPersistGuard {
    fn drop(&mut self) {
        let mut busy = self.0.busy.lock().unwrap_or_else(|e| e.into_inner());
        *busy = false;
        self.0.ready.notify_one();
    }
}

static DISK_PERSIST_GATES: OnceLock<Mutex<Vec<Arc<CorePersistGate>>>> = OnceLock::new();

impl Core {
    pub(in crate::session) fn disk_persist_guard(&self) -> DiskPersistGuard {
        let map = DISK_PERSIST_GATES.get_or_init(|| Mutex::new(Vec::new()));
        let owner = Arc::downgrade(&self.diagnostics);
        let gate = {
            let mut entries = map.lock().unwrap_or_else(|e| e.into_inner());
            entries.retain(|g| g.owner.strong_count() > 0);
            if let Some(existing) = entries.iter().find(|g| g.owner.ptr_eq(&owner)) {
                Arc::clone(existing)
            } else {
                let gate = Arc::new(CorePersistGate {
                    owner,
                    busy: Mutex::new(false),
                    ready: Condvar::new(),
                });
                entries.push(Arc::clone(&gate));
                gate
            }
        };
        let mut busy = gate.busy.lock().unwrap_or_else(|e| e.into_inner());
        while *busy {
            busy = gate.ready.wait(busy).unwrap_or_else(|e| e.into_inner());
        }
        *busy = true;
        drop(busy);
        DiskPersistGuard(gate)
    }
}

#[cfg(test)]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(in crate::session) enum DiskPersistHookPoint {
    RemoteCachePut,
    RecentStoreEntry,
}

#[cfg(test)]
type DiskPersistHook = Box<dyn FnMut(DiskPersistHookPoint, &Core)>;

#[cfg(test)]
thread_local! {
    static DISK_PERSIST_HOOK: std::cell::RefCell<Option<DiskPersistHook>> =
        const { std::cell::RefCell::new(None) };
}

#[cfg(test)]
pub(in crate::session) fn with_disk_persist_hook<R>(
    hook: impl FnMut(DiskPersistHookPoint, &Core) + 'static,
    f: impl FnOnce() -> R,
) -> R {
    struct Reset;
    impl Drop for Reset {
        fn drop(&mut self) {
            DISK_PERSIST_HOOK.with(|cell| {
                *cell.borrow_mut() = None;
            });
        }
    }
    DISK_PERSIST_HOOK.with(|cell| {
        *cell.borrow_mut() = Some(Box::new(hook));
    });
    let _reset = Reset;
    f()
}

#[cfg(test)]
pub(in crate::session) fn notify_disk_persist(point: DiskPersistHookPoint, core: &Core) {
    let hook = DISK_PERSIST_HOOK.with(|cell| cell.borrow_mut().take());
    if let Some(mut hook) = hook {
        hook(point, core);
        DISK_PERSIST_HOOK.with(|cell| {
            let mut slot = cell.borrow_mut();
            if slot.is_none() {
                *slot = Some(hook);
            }
        });
    }
}

pub(super) struct InspectedRemote {
    pub(super) epoch: u64,
    pub(super) vault_id: String,
    pub(super) source: VaultSource,
    pub(super) identity: Option<FileIdentity>,
    pub(super) remote_version: Option<RemoteVersion>,
    pub(super) writable: Option<bool>,
    pub(super) bytes: Zeroizing<Vec<u8>>,
}

impl std::fmt::Debug for InspectedRemote {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("InspectedRemote")
            .field("epoch", &self.epoch)
            .field("has_identity", &self.identity.is_some())
            .field("writable", &self.writable)
            .finish_non_exhaustive()
    }
}

#[derive(Default)]
pub(in crate::session) struct AccessState {
    pub(in crate::session) target: Option<RecentVault>,
    pub(in crate::session) key: Option<FileSelection>,
    pub(super) source_mode: Option<SourceMode>,
    pub(super) issue: Option<AccessIssue>,
    pub(in crate::session) biometric: Option<BiometricMethod>,
    pub(in crate::session) capability_query: Option<Token>,
    pub(in crate::session) suspended: std::collections::HashSet<String>,
    pub(in crate::session) invalidated: std::collections::HashSet<String>,
    pub(in crate::session) last_failure_op_id: HashMap<String, u64>,
    pub(super) inflight: HashMap<Token, Job>,
    pub(super) reading: HashMap<Token, ActiveRead>,
    pub(super) inspected_remote: Option<InspectedRemote>,
    pub(in crate::session) started: bool,
    pub(in crate::session) stopped: bool,
}

impl AccessState {
    pub(in crate::session) fn connection_is_active(&self, connection_id: &str) -> bool {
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

    pub(in crate::session) fn accept_saved_key_file(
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

pub(super) struct ActiveRead {
    pub(super) epoch: u64,
    pub(super) vault_id: Option<String>,
    pub(super) source: VaultSource,
    pub(super) phase: AccessPhase,
    pub(super) quick: bool,
    pub(super) background_restore: bool,
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub(super) enum Inspect {
    Open,
    Retry,
    Reload,
    Reauthorize,
    Restore,
}

pub(super) enum Task {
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
    pub(super) fn is_quick(&self) -> bool {
        matches!(
            self,
            Self::Unlock { quick: true, .. } | Self::KeyForUnlock { quick: true, .. }
        )
    }

    pub(super) fn phase(&self) -> AccessPhase {
        match self {
            Self::Revoked => unreachable!("revoked jobs cannot determine the active phase"),
            Self::Inspect(Inspect::Restore) => AccessPhase::Restoring,
            Self::Inspect(_) | Self::ChooseKey => AccessPhase::Checking,
            Self::Unlock { .. } | Self::KeyForUnlock { .. } => AccessPhase::Unlocking,
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub(super) enum ReceiptKind {
    Pick,
    Drop,
    Read,
}

pub(in crate::session) struct Job {
    pub(super) epoch: u64,
    pub(super) op: DiagnosticOp,
    pub(super) op_id: u64,
    pub(super) vault_id: Option<String>,
    pub(super) related_op_id: Option<u64>,
    pub(super) task: Task,
    pub(super) file: Option<SourceSelection>,
    pub(super) kind: ReceiptKind,
    pub(super) background_restore: bool,
}

impl Job {
    pub(super) fn is_background_restore(&self) -> bool {
        self.background_restore && matches!(self.task, Task::Inspect(Inspect::Restore))
    }

    pub(super) fn new(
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
            background_restore: false,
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
            key_file_name: v.key_file.as_ref().and_then(|k| k.display_name.clone()),
            can_reveal_in_file_manager: v
                .source
                .local_reference()
                .is_some_and(|reference| !reference.is_empty())
                && v.unavailable_reason.is_none(),
        }
    }
}

impl State {
    pub(in crate::session) fn clear_inspected_remote(&mut self) {
        self.access.inspected_remote = None;
    }

    pub(in crate::session) fn clear_inspected_remote_for_connection(
        &mut self,
        connection_id: &str,
    ) {
        if self
            .access
            .inspected_remote
            .as_ref()
            .is_some_and(|cached| cached.source.connection_id() == Some(connection_id))
        {
            self.access.inspected_remote = None;
        }
    }

    pub(in crate::session) fn revoke_background_restore(&mut self, connection_id: Option<&str>) {
        let mut revoked_owner_tokens = std::collections::HashSet::new();
        self.access.inflight.retain(|token, job| {
            let matches = job.is_background_restore()
                && connection_id.is_none_or(|id| {
                    job.file
                        .as_ref()
                        .and_then(|file| file.source.connection_id())
                        == Some(id)
                });
            if matches {
                self.tokens.remove(*token);
                revoked_owner_tokens.insert(*token);
            }
            !matches
        });
        self.access.reading.retain(|token, read| {
            let matches = read.background_restore
                && connection_id.is_none_or(|id| read.source.connection_id() == Some(id));
            if matches {
                revoked_owner_tokens.insert(*token);
            }
            !matches
        });
        if !revoked_owner_tokens.is_empty() {
            let removed_http = self
                .connections
                .remote
                .cancel_access_reads(&revoked_owner_tokens, &mut self.tokens);
            for http_token in removed_http {
                self.connections.active_http_tasks.remove(&http_token);
            }
        }
    }

    pub(in crate::session) fn revoke_access(&mut self) {
        self.access.inflight.retain(|token, job| {
            let keep = job
                .file
                .as_ref()
                .is_none_or(|file| file.source.local_reference().is_some());
            if !keep {
                self.tokens.remove(*token);
            }
            keep
        });
        for job in self.access.inflight.values_mut() {
            job.task = Task::Revoked;
        }
    }

    pub(in crate::session) fn access_retains_reference(&self, reference: &str) -> bool {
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

    pub(super) fn has_foreground_access_work(&self) -> bool {
        self.access.inflight.values().any(|j| {
            j.epoch == self.epoch && !matches!(j.task, Task::Revoked) && !j.is_background_restore()
        }) || self
            .access
            .reading
            .values()
            .any(|read| read.epoch == self.epoch && !read.background_restore)
    }

    pub(in crate::session) fn phase(&self) -> AccessPhase {
        if self
            .creation
            .as_ref()
            .is_some_and(|p| p.epoch == self.epoch)
        {
            return AccessPhase::Checking;
        }
        if self.unlocked.is_some() {
            return AccessPhase::Unlocked;
        }
        if matches!(self.quick.pending, Some(PendingQuick::Unlock { .. })) {
            return AccessPhase::Unlocking;
        }
        if self
            .access
            .target
            .as_ref()
            .and_then(|target| target.source.connection_id())
            .is_some_and(|connection_id| {
                self.connections.dropbox_auth.reauthorizing(connection_id)
                    || self.connections.pending.as_ref().is_some_and(|pending| {
                        pending.epoch == self.epoch
                            && pending.mode == PendingConnectionMode::Update
                            && pending.record.connection_id == connection_id
                    })
            })
        {
            return AccessPhase::Checking;
        }
        if let Some(j) = self.access.inflight.values().find(|j| {
            j.epoch == self.epoch && !matches!(j.task, Task::Revoked) && !j.is_background_restore()
        }) {
            return j.task.phase();
        }
        if let Some(read) = self
            .access
            .reading
            .values()
            .find(|read| read.epoch == self.epoch && !read.background_restore)
        {
            return read.phase;
        }
        if self.access.target.is_some() {
            AccessPhase::Locked
        } else {
            AccessPhase::Welcome
        }
    }

    pub(in crate::session) fn issue(&mut self, kind: AccessIssueKind) {
        self.access.issue = Some(AccessIssue {
            serial: self.token(),
            id: self.access.target.as_ref().map(|v| v.id.clone()),
            kind,
        });
    }

    pub(super) fn queue(
        &mut self,
        job: Job,
        effect: impl FnOnce(Token) -> Effect,
        reply: &mut Reply,
    ) {
        let token = self.tokens.issue(TokenOwner::Access);
        self.access.inflight.insert(token, job);
        reply.effects.push(effect(token));
    }

    pub(super) fn begin(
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
            let token = self.tokens.issue(TokenOwner::Access);
            match core.queue_remote_read(self, token, file.source, job.vault_id.clone()) {
                Ok(remote_reply) => {
                    self.access.inflight.insert(token, job);
                    reply.append(remote_reply);
                }
                Err(error) => {
                    self.tokens.remove(token);
                    self.issue(AccessIssueKind::Open(remote::open_error(error)));
                }
            }
        }
    }

    pub(in crate::session) fn refresh_capability(&mut self, reply: &mut Reply) {
        if self.access.stopped {
            return;
        }
        let token = self.tokens.issue(TokenOwner::BiometricCapability);
        if let Some(old) = self.access.capability_query.replace(token) {
            self.tokens.remove(old);
        }
        reply.effects.push(Effect::BiometricCapability { token });
    }
}
