//! Unlocking is addressed by vault ID. System references never appear in an access view.
use super::commit_recovery::staging::Evidence;
use super::*;
mod files;
mod types;
pub use types::*;

use std::collections::HashMap;

#[derive(Default)]
pub(super) struct AccessState {
    pub(super) target: Option<RecentVault>,
    pub(super) key: Option<FileSelection>,
    issue: Option<AccessIssue>,
    pub(super) credential_recovery: Option<save::Pending>,
    pub(super) biometric: Option<BiometricMethod>,
    pub(super) capability_query: Option<Token>,
    pub(super) suspended: std::collections::HashSet<String>,
    pub(super) invalidated: std::collections::HashSet<String>,
    inflight: HashMap<Token, Job>,
    reading: HashMap<Token, ActiveRead>,
    pub(super) started: bool,
    pub(super) stopped: bool,
}

impl AccessState {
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
    reference: String,
    phase: AccessPhase,
    quick: bool,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Inspect {
    Open,
    Retry,
    Reauthorize,
    Restore,
}
enum Task {
    /// Only grant ownership survives revocation while the host finishes the request.
    Revoked,
    Inspect(Inspect),
    Created {
        name: String,
        digest: Zeroizing<[u8; 32]>,
    },
    ChooseKey,
    Unlock {
        digest: Zeroizing<[u8; 32]>,
        quick: bool,
        key: Option<FileSelection>,
        recovery: Option<Box<Evidence>>,
    },
    KeyForUnlock {
        digest: Zeroizing<[u8; 32]>,
        quick: bool,
        database: Vec<u8>,
        draft_identity: Option<FileIdentity>,
        recovery: Option<Box<RecoveryLogin>>,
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
            Self::Inspect(_) | Self::ChooseKey | Self::Created { .. } => AccessPhase::Checking,
            Self::Unlock { .. } | Self::KeyForUnlock { .. } => AccessPhase::Unlocking,
        }
    }
}
struct Job {
    epoch: u64,
    task: Task,
    file: Option<FileSelection>,
    lease: Option<String>,
    borrowed_reference: bool,
}
impl Job {
    fn new(epoch: u64, task: Task) -> Self {
        Self {
            epoch,
            task,
            file: None,
            lease: None,
            borrowed_reference: false,
        }
    }
}

struct RecoveryLogin {
    evidence: Evidence,
    target: save::FileVersion,
}
impl From<&RecentVault> for FileSelection {
    fn from(v: &RecentVault) -> Self {
        Self {
            reference: v.reference.clone(),
            file_name: v.file_name.clone(),
            directory: Some(v.directory.clone()),
            writable: Some(!v.read_only),
        }
    }
}
impl From<&RecentVault> for VaultSummary {
    fn from(v: &RecentVault) -> Self {
        Self {
            id: v.id.clone(),
            display_name: v.display_name.clone(),
            file_name: v.file_name.clone(),
            directory: v.directory.clone(),
            kdbx_minor: v.kdbx_minor,
            kdf: v.kdf,
            last_opened_ms: v.last_opened_ms,
            read_only: v.read_only,
            unavailable_reason: v.unavailable_reason,
            key_file_name: v.key_file.as_ref().map(|k| k.file_name.clone()),
        }
    }
}
impl State {
    pub(super) fn cancel_quick_file(&mut self, reply: &mut Reply) {
        let pending = self
            .access
            .inflight
            .values()
            .any(|j| j.epoch == self.epoch && j.task.is_quick());
        let reading = self
            .access
            .reading
            .values()
            .any(|r| r.epoch == self.epoch && r.quick);
        if pending || reading {
            self.lock(reply, LockReason::Switched);
        }
    }

    pub(super) fn revoke_access(&mut self) {
        if self.access.credential_recovery.take().is_some() {
            self.clear_credential_recovery_issue();
        }
        for job in self.access.inflight.values_mut() {
            job.task = Task::Revoked;
        }
    }

    pub(super) fn access_retains_reference(&self, reference: &str) -> bool {
        self.access.target.as_ref().is_some_and(|target| {
            target.reference == reference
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
        if self.is_recovering_commit() {
            return AccessPhase::Unlocking;
        }
        if matches!(self.quick, Some(PendingQuick::Unlock { .. })) {
            return AccessPhase::Unlocking;
        }
        if let Some(j) = self
            .access
            .inflight
            .values()
            .find(|j| j.epoch == self.epoch)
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

    pub(super) fn hold_commit_recovery(&mut self, hold: save::RecoveryHold) {
        if hold == save::RecoveryHold::TargetConflict {
            self.note_external_modification();
        }
        self.issue(AccessIssueKind::Recovery(hold));
    }

    pub(super) fn clear_credential_recovery_issue(&mut self) {
        if self.access.issue.as_ref().is_some_and(|issue| {
            issue.kind == AccessIssueKind::Recovery(save::RecoveryHold::CandidateAuthentication)
        }) {
            self.access.issue = None;
        }
    }

    fn queue(&mut self, job: Job, request: FileRequest, reply: &mut Reply) {
        let token = self.token();
        self.access.inflight.insert(token, job);
        reply.effects.push(Effect::Access { token, request });
    }

    fn begin(&mut self, mut job: Job, file: FileSelection, reply: &mut Reply) {
        let request = FileRequest::BeginAccess {
            reference: file.reference.clone(),
        };
        job.file = Some(file);
        self.queue(job, request, reply);
    }
}
impl Core {
    fn commit_record(&self, library: &str) -> Result<Option<Evidence>, save::RecoveryHold> {
        if self.draft_salt.is_none() {
            return Ok(None);
        }
        let Some(data) = self.local_data.get() else {
            return Ok(None);
        };
        data.recovery
            .evidence(library)
            .map_err(|_| save::RecoveryHold::Storage)
    }

    pub(super) fn begin_unlock(
        &self,
        state: &mut State,
        target: &RecentVault,
        digest: Zeroizing<[u8; 32]>,
        quick: bool,
        reply: &mut Reply,
    ) {
        let recovery = match self.commit_record(&target.id) {
            Ok(recovery) => recovery,
            Err(hold) => {
                state.hold_commit_recovery(hold);
                return;
            }
        };
        let mut file = FileSelection::from(target);
        let borrowed_reference = recovery.is_some();
        if let Some(evidence) = &recovery {
            file.reference = evidence.location_reference().to_owned();
        }
        let mut job = Job::new(
            state.epoch,
            Task::Unlock {
                digest,
                quick,
                key: state.access.key.clone(),
                recovery: recovery.map(Box::new),
            },
        );
        job.borrowed_reference = borrowed_reference;
        state.begin(job, file, reply);
    }
    pub fn access_view(&self) -> AccessView {
        self.with(|s| self.project_access(s))
    }

    fn project_access(&self, s: &State) -> AccessView {
        let mut target = s.access.target.as_ref().map(VaultSummary::from);
        if let Some(t) = &mut target {
            t.key_file_name = s.access.key.as_ref().map(|k| k.file_name.clone());
        }
        let recent = self.recent_vaults();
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
        let sign_in_available = available && s.access.credential_recovery.is_none();
        add(A::OpenFile, None, available);
        for record in &recent {
            let id = Some(record.id.as_str());
            add(
                A::SelectRecent,
                id,
                !s.access.stopped && phase != AccessPhase::Unlocked,
            );
            add(A::ForgetRecent, id, !s.access.stopped);
            add(A::RevealRecent, id, !s.access.stopped);
        }
        if let Some(v) = &s.access.target {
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
                        crate::recent::RecoveryAction::ChooseOther => {}
                    }
                }
            }
            add(
                A::UnlockWithPassword,
                id,
                sign_in_available && v.unavailable_reason.is_none(),
            );
            add(A::ChooseKeyFile, id, sign_in_available);
            if s.access.key.is_some() {
                add(A::ClearKeyFile, id, sign_in_available);
            }
            if !s.access.invalidated.contains(&v.id)
                && let Some(q) = self.recent().and_then(|r| r.registration(&v.id))
            {
                add(
                    A::QuickUnlock,
                    id,
                    sign_in_available
                        && s.quick.is_none()
                        && v.unavailable_reason.is_none()
                        && v.identity.is_some()
                        && s.access.biometric.is_some()
                        && !s.access.suspended.contains(&v.id)
                        && !q.requires_password
                        && s.access.key == v.key_file,
                );
            }
        }
        if let Some(original) = s
            .close_request
            .as_ref()
            .and_then(close::PendingClose::authentication_target)
        {
            actions.retain(|action| {
                action.id.as_deref() == Some(original)
                    && matches!(
                        action.kind,
                        A::Retry
                            | A::Reauthorize
                            | A::ChooseKeyFile
                            | A::ClearKeyFile
                            | A::UnlockWithPassword
                            | A::QuickUnlock
                    )
            });
        }
        AccessView {
            biometric: s.access.biometric,
            phase,
            target,
            recent: recent.iter().map(VaultSummary::from).collect(),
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
        if before != self.access_view() && reply.events.is_empty() {
            reply.events.push(Event::AccessChanged);
        }
        reply
    }

    pub fn start(&self, path: PathBuf) -> Reply {
        self.track_access(|| self.start_inner(path))
    }
    fn start_inner(&self, path: PathBuf) -> Reply {
        let corrupted = self.load_app_data(path);
        let mut reply = self.with(|s| {
            let mut reply = Reply::default();
            if s.access.started || s.access.stopped {
                return None;
            }
            s.access.started = true;
            if corrupted {
                s.issue(AccessIssueKind::SaveFailed);
            }
            if let Some(v) = self.recent().and_then(RecentVaults::startup_selection) {
                let file = FileSelection::from(&v);
                let recovery = self.commit_record(&v.id);
                self.select(s, v, &mut reply);
                match recovery {
                    // The durable location is opened at authentication, never adopted on a header read.
                    Ok(Some(_)) => {}
                    Err(hold) => s.hold_commit_recovery(hold),
                    Ok(None) => s.begin(
                        Job::new(s.epoch, Task::Inspect(Inspect::Restore)),
                        file,
                        &mut reply,
                    ),
                }
            }
            if s.access.capability_query.is_none() {
                s.refresh_capability(&mut reply);
            }
            Some(reply)
        });
        if let Some(reply) = &mut reply
            && !corrupted
        {
            reply.effects.extend(self.sweep_quick_unlock().effects);
        }
        reply.unwrap_or_default()
    }

    pub fn shutdown(&self) -> Reply {
        self.track_access(|| self.shutdown_inner())
    }
    fn shutdown_inner(&self) -> Reply {
        self.with(|s| {
            let mut reply = Reply::default();
            s.access.stopped = true;
            s.access.capability_query = None;
            s.sweep = None;
            s.lock(&mut reply, LockReason::Manual);
            s.drafts.clear();
            s.close_request = None;
            let refs = self.take_selection(s);
            self.release_access_refs(s, refs, &mut reply);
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

    fn take_selection(&self, s: &mut State) -> Vec<String> {
        let mut refs = Vec::new();
        if let Some(v) = s.access.target.take() {
            refs.push(v.reference);
            if let Some(key) = v.key_file {
                refs.push(key.reference);
            }
        }
        if let Some(k) = s.access.key.take() {
            refs.push(k.reference);
        }
        refs
    }

    pub(super) fn select(&self, s: &mut State, record: RecentVault, reply: &mut Reply) {
        let refs = self.take_selection(s);
        s.lock(reply, LockReason::Switched);
        s.access.key = record.key_file.clone();
        s.access.target = Some(record);
        s.access.issue = None;
        s.refresh_capability(reply);
        self.release_access_refs(s, refs, reply);
    }

    pub(super) fn release_access_refs(&self, s: &State, refs: Vec<String>, reply: &mut Reply) {
        let history = self.recent_vaults();
        let all = self
            .recent()
            .map(RecentVaults::all_entries)
            .unwrap_or_default();
        let mut seen = std::collections::HashSet::new();
        for reference in refs {
            if !seen.insert(reference.clone())
                || s.create.as_ref().is_some_and(|p| p.reference == reference)
                || s.draft_picker
                    .as_ref()
                    .is_some_and(|picker| picker.retains(&reference))
                || s.credential_picker.retains(&reference)
                || s.pending_save
                    .as_ref()
                    .is_some_and(|save| save.uses_reference(&reference))
                || s.access_retains_reference(&reference)
                || history.iter().any(|v| v.reference == reference)
                || all.iter().any(|v| {
                    v.key_file
                        .as_ref()
                        .is_some_and(|f| f.reference == reference)
                })
                || s.access
                    .inflight
                    .values()
                    .any(|j| j.file.as_ref().is_some_and(|f| f.reference == reference))
                || s.access.reading.values().any(|r| r.reference == reference)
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
        self.track_access(|| self.dropped_inner(handle))
    }
    fn dropped_inner(&self, handle: String) -> Reply {
        self.with(|s| {
            let mut reply = Reply::default();
            if s.access.stopped
                || !matches!(s.phase(), AccessPhase::Welcome | AccessPhase::Locked)
                || s.close_request
                    .as_ref()
                    .and_then(close::PendingClose::authentication_target)
                    .is_some()
            {
                reply.effects.push(Effect::ReleaseDrop { handle });
            } else {
                s.queue(
                    Job::new(s.epoch, Task::Inspect(Inspect::Open)),
                    FileRequest::CreateReference { handle },
                    &mut reply,
                );
            }
            reply
        })
    }

    pub fn submit_access(&self, intent: AccessIntent) -> Reply {
        self.track_access(|| self.submit_inner(intent))
    }
    fn submit_inner(&self, intent: AccessIntent) -> Reply {
        self.with(|s| {
            let mut reply = Reply::default();
            if s.external_modification.is_some() {
                return reply;
            }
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
                        match r.forget_id(&v.id) {
                            Ok(true) => {
                                let mut refs = vec![v.reference];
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
                    if let Some(v) = history.into_iter().find(|v| v.id == id) {
                        reply.effects.push(Effect::RevealInFileManager {
                            reference: v.reference,
                        });
                    }
                }
                I::OpenFile => {
                    s.access.issue = None;
                    s.queue(
                        Job::new(s.epoch, Task::Inspect(Inspect::Open)),
                        FileRequest::PickOpenFile {
                            extensions: vec!["kdbx".into()],
                        },
                        &mut reply,
                    );
                }
                I::Retry(_) => {
                    let v = target.unwrap();
                    s.begin(
                        Job::new(s.epoch, Task::Inspect(Inspect::Retry)),
                        FileSelection::from(&v),
                        &mut reply,
                    );
                }
                I::Reauthorize(_) => s.queue(
                    Job::new(s.epoch, Task::Inspect(Inspect::Reauthorize)),
                    FileRequest::PickOpenFile {
                        extensions: vec!["kdbx".into()],
                    },
                    &mut reply,
                ),
                I::ChooseKeyFile(_) => s.queue(
                    Job::new(s.epoch, Task::ChooseKey),
                    FileRequest::PickOpenFile { extensions: vec![] },
                    &mut reply,
                ),
                I::ClearKeyFile(_) => {
                    if s.access.key.is_some() {
                        self.change_key(s, None, &mut reply);
                    }
                }
                I::UnlockWithPassword { secret, .. } => {
                    let v = target.unwrap();
                    if secret.is_empty() {
                        s.issue(AccessIssueKind::Password(OpenError::EmptyPassword));
                        return reply;
                    }
                    if secret.len() > kdbx::MAX_PASSWORD_BYTES {
                        s.issue(AccessIssueKind::Password(OpenError::Read(
                            ReadError::PasswordTooLong,
                        )));
                        return reply;
                    }
                    s.access.issue = None;
                    self.begin_unlock(
                        s,
                        &v,
                        Zeroizing::new(password_digest(&secret)),
                        false,
                        &mut reply,
                    );
                }
                I::QuickUnlock(_) => {
                    let v = target.unwrap();
                    if let Some(q) = self.recent().and_then(|r| r.registration(&v.id))
                        && !q.requires_password
                    {
                        s.access.issue = None;
                        let token = s.token();
                        reply.effects.push(Effect::KeychainGet {
                            account: q.account.clone(),
                            token,
                        });
                        s.quick = Some(PendingQuick::Unlock {
                            token,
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
    pub(super) fn check_created(&mut self, p: PendingCreate, reply: &mut Reply) {
        let path = Path::new(&p.path);
        let selection = FileSelection {
            reference: p.reference,
            file_name: path
                .file_name()
                .map(|n| n.to_string_lossy().into_owned())
                .unwrap_or_default(),
            directory: path.parent().map(|p| p.to_string_lossy().into_owned()),
            writable: Some(true),
        };
        let task = Task::Created {
            name: p.name,
            digest: p
                .digest
                .expect("active creation retains its verification digest"),
        };
        self.begin(Job::new(self.epoch, task), selection, reply);
    }
    pub(super) fn refresh_capability(&mut self, reply: &mut Reply) {
        if self.access.stopped {
            return;
        }
        let token = self.token();
        self.access.capability_query = Some(token);
        reply.effects.push(Effect::BiometricCapability { token });
    }
}
