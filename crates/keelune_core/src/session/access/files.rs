//! File grants, checked identity and decryption flow.
use super::*;

enum Receipt {
    Selection(Result<Option<FileSelection>, FileError>),
    Read(Result<SourceRead, FileError>),
}

fn stored_selection(state: &State, recent: &RecentVaults, mut record: RecentVault) -> RecentVault {
    if state.access.source_mode == Some(SourceMode::OfflineCache) {
        record.unavailable_reason = recent
            .all_entries()
            .into_iter()
            .find(|durable| durable.id == record.id)
            .and_then(|durable| durable.unavailable_reason);
    }
    record
}

impl Core {
    pub(in crate::session) fn report_remote_access_read(
        &self,
        token: Token,
        result: Result<SourceRead, RemoteError>,
        now_ms: u64,
    ) -> Reply {
        match result {
            Ok(read) => self.report_access_fact(
                token,
                ReceiptKind::Read,
                Receipt::Read(Ok(read)),
                None,
                now_ms,
            ),
            Err(error) => {
                let mut reply = Reply::default();
                self.edit_access(&mut reply, |state, reply| {
                    let Some(job) = state.access.inflight.remove(&token) else {
                        return;
                    };
                    if job.epoch != state.epoch || state.access.stopped {
                        return;
                    }
                    let reason = match error {
                        RemoteError::AuthExpired => crate::UnavailableReason::AuthExpired,
                        RemoteError::NetworkUnavailable => {
                            crate::UnavailableReason::NetworkUnavailable
                        }
                        RemoteError::NotFound => crate::UnavailableReason::NotFound,
                        _ => crate::UnavailableReason::Unreadable,
                    };
                    if let Some(target) = state.access.target.as_mut().filter(|target| {
                        job.file
                            .as_ref()
                            .is_some_and(|file| file.source == target.source)
                    }) {
                        target.unavailable_reason = Some(reason);
                        self.mark_recent(&target.id, Some(reason), reply);
                    }
                    state.issue(AccessIssueKind::Open(remote::open_error(error)));
                });
                reply
            }
        }
    }

    /// Select verified ciphertext without publishing it as a current remote fact.
    pub fn open_offline_cache(&self, vault_id: &str, _now_ms: u64) -> Result<Reply, RemoteError> {
        let (epoch, mut target) = self.with(|state| {
            if !state.access.started || state.access.stopped {
                return Err(RemoteError::NotStarted);
            }
            if !matches!(state.phase(), AccessPhase::Welcome | AccessPhase::Locked) {
                return Err(RemoteError::Busy);
            }
            let target = self
                .recent()
                .and_then(|recent| {
                    recent
                        .all_entries()
                        .into_iter()
                        .find(|vault| vault.id == vault_id)
                })
                .filter(|vault| vault.source.connection_id().is_some())
                .ok_or(RemoteError::NotFound)?;
            if target.source.kind() == crate::remote::VaultSourceKind::Dropbox
                && state.dropbox_app_key.is_none()
            {
                return Err(RemoteError::DropboxNotConfigured);
            }
            Ok((state.epoch, target))
        })?;
        let cache = self.local_data.get().ok_or(RemoteError::NotStarted)?;
        let ciphertext = cache
            .cache
            .read_verified(vault_id, &target.source)
            .ok_or(RemoteError::NotFound)?;
        let minor = kdbx::inspect_header(&ciphertext.bytes).map_err(|_| RemoteError::NotFound)?;
        let kdf = kdbx::inspect_kdf(&ciphertext.bytes).map_err(|_| RemoteError::NotFound)?;
        target.kdbx_minor = Some(minor);
        target.kdf = Some(kdf);
        target.unavailable_reason = None;
        let mut reply = Reply::default();
        self.edit_access(&mut reply, |state, reply| {
            if state.access.stopped {
                return Err(RemoteError::NotStarted);
            }
            if state.epoch != epoch
                || !matches!(state.phase(), AccessPhase::Welcome | AccessPhase::Locked)
            {
                return Err(RemoteError::Busy);
            }
            if target.source.kind() == crate::remote::VaultSourceKind::Dropbox
                && state.dropbox_app_key.is_none()
            {
                return Err(RemoteError::DropboxNotConfigured);
            }
            self.select(state, target, reply);
            state.access.source_mode = Some(SourceMode::OfflineCache);
            Ok(())
        })?;
        self.autofill_session_changed(&mut reply);
        Ok(reply)
    }

    pub(super) fn unlock_offline_cache(
        &self,
        vault_id: &str,
        secret: Zeroizing<String>,
        now_ms: u64,
    ) -> Reply {
        let mut reply = Reply::default();
        let pending = self.edit_access(&mut reply, |state, _reply| {
            if state.access.source_mode != Some(SourceMode::OfflineCache)
                || !self.project_access(state).actions.iter().any(|action| {
                    action.kind == AccessActionKind::UnlockWithPassword
                        && action.id.as_deref() == Some(vault_id)
                        && action.enabled
                })
            {
                return None;
            }
            if secret.is_empty() {
                state.issue(AccessIssueKind::Password(OpenError::EmptyPassword));
                return None;
            }
            if secret.len() > kdbx::MAX_PASSWORD_BYTES {
                state.issue(AccessIssueKind::Password(OpenError::Read(
                    ReadError::PasswordTooLong,
                )));
                return None;
            }
            let target = state.access.target.as_ref()?;
            let Some(ciphertext) = self
                .local_data
                .get()?
                .cache
                .read_verified(vault_id, &target.source)
            else {
                state.issue(AccessIssueKind::Open(OpenError::NotFound));
                return None;
            };
            let read = SourceRead {
                file: FileRead {
                    bytes: ciphertext.bytes,
                    identity: target.identity.clone(),
                    writable: Some(false),
                },
                remote_version: ciphertext.remote_version,
                mode: SourceMode::OfflineCache,
            };
            let mut job = Job::new(
                state.epoch,
                self.diagnostics.next_op_id(),
                Some(vault_id.into()),
                None,
                Task::Unlock {
                    digest: password_digest(&secret),
                    quick: false,
                    key: state.access.key.clone(),
                },
            );
            job.file = Some(SourceSelection::from(target));
            job.kind = ReceiptKind::Read;
            let token = state.token();
            let source = job.file.as_ref()?.source.clone();
            state.access.issue = None;
            state.access.reading.insert(
                token,
                ActiveRead {
                    epoch: state.epoch,
                    vault_id: job.vault_id.clone(),
                    source,
                    phase: AccessPhase::Unlocking,
                    quick: false,
                },
            );
            Some((token, job, read))
        });
        if let Some((token, job, read)) = pending {
            self.finish_access_read(token, job, read, now_ms, reply)
        } else {
            reply
        }
    }

    pub(super) fn change_key(&self, s: &mut State, new: Option<FileSelection>, reply: &mut Reply) {
        let Some(mut v) = s.access.target.clone() else {
            return;
        };
        if s.access.key == new {
            return;
        }
        let mut retired = Vec::new();
        if let Some(r) = self.recent() {
            v.quick_unlock = r.registration(&v.id);
            let pause = v
                .quick_unlock
                .as_ref()
                .is_some_and(|q| !q.requires_password);
            if let Some(q) = &mut v.quick_unlock {
                q.requires_password = true;
            }
            // A newly chosen reference becomes durable only after successful decryption.
            // Explicitly clearing a remembered reference takes effect immediately.
            if new.is_none()
                && let Some(key) = v.key_file.take()
            {
                retired.push(key.reference);
            }
            if (pause || !retired.is_empty())
                && r.store_entry(stored_selection(s, r, v.clone()), false)
                    .is_err()
            {
                s.issue(AccessIssueKind::SaveFailed);
                return;
            }
        }
        let old = s.access.key.take();
        s.access.target = Some(v);
        s.access.key = new;
        s.access.issue = None;
        if let Some(old) = old {
            retired.push(old.reference);
        }
        self.release_access_refs(s, retired, reply);
    }

    pub(in crate::session) fn report_access_receipt(
        &self,
        outcome: Outcome,
        system_error: Option<SystemErrorDetail>,
        now_ms: u64,
    ) -> Reply {
        let (token, kind, receipt) = match outcome {
            Outcome::OpenFilePicked { token, result } => {
                (token, ReceiptKind::Pick, Receipt::Selection(result))
            }
            Outcome::ReferenceCreated { token, result } => (
                token,
                ReceiptKind::Drop,
                Receipt::Selection(result.map(Some)),
            ),
            Outcome::FileRead { token, result } => (
                token,
                ReceiptKind::Read,
                Receipt::Read(result.map(SourceRead::from)),
            ),
            _ => return Reply::default(),
        };
        self.report_access_fact(token, kind, receipt, system_error, now_ms)
    }

    fn report_access_fact(
        &self,
        token: Token,
        kind: ReceiptKind,
        receipt: Receipt,
        system_error: Option<SystemErrorDetail>,
        now_ms: u64,
    ) -> Reply {
        let mut reply = Reply::default();
        let opened = self.edit_access(&mut reply, |s, reply| {
            let accepted = s
                .access
                .inflight
                .get(&token)
                .is_some_and(|job| job.kind == kind);
            let job = accepted.then(|| s.access.inflight.remove(&token)).flatten();
            let Some(mut job) = job else {
                if let Receipt::Selection(Ok(Some(file))) = receipt {
                    self.release_access_refs(s, vec![file.reference], reply);
                }
                return None;
            };
            if s.epoch != job.epoch || s.access.stopped || matches!(job.task, Task::Revoked) {
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::WARN,
                        job.op,
                        DiagnosticStage::LateReceipt,
                        DiagnosticOutcome::Revoked,
                        job.op_id,
                    )
                    .vault(job.vault_id.clone())
                    .related_op(job.related_op_id)
                    .system_error(system_error),
                );
                let mut refs = job
                    .file
                    .into_iter()
                    .filter_map(|file| file.source.local_reference().map(str::to_owned))
                    .collect::<Vec<_>>();
                if let Receipt::Selection(Ok(Some(file))) = receipt {
                    refs.push(file.reference);
                }
                self.release_access_refs(s, refs, reply);
                return None;
            }
            let error = match receipt {
                Receipt::Selection(Ok(Some(file))) if matches!(job.task, Task::ChooseKey) => {
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::INFO,
                            job.op,
                            DiagnosticStage::SystemPick,
                            DiagnosticOutcome::Succeeded,
                            job.op_id,
                        )
                        .vault(job.vault_id.clone()),
                    );
                    let reference = file.reference.clone();
                    self.change_key(s, Some(file), reply);
                    self.release_access_refs(s, vec![reference], reply);
                    return None;
                }
                Receipt::Selection(Ok(Some(file))) => {
                    let stage = if kind == ReceiptKind::Drop {
                        DiagnosticStage::ReferenceResolve
                    } else {
                        DiagnosticStage::SystemPick
                    };
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::INFO,
                            job.op,
                            stage,
                            DiagnosticOutcome::Succeeded,
                            job.op_id,
                        )
                        .vault(job.vault_id.clone())
                        .related_op(job.related_op_id)
                        .meta(DiagnosticMeta {
                            writable: file.writable,
                            ..DiagnosticMeta::default()
                        }),
                    );
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::INFO,
                            job.op,
                            DiagnosticStage::FileRead,
                            DiagnosticOutcome::Started,
                            job.op_id,
                        )
                        .vault(job.vault_id.clone())
                        .related_op(job.related_op_id),
                    );
                    s.begin(self, job, SourceSelection::from(file), reply);
                    return None;
                }
                Receipt::Selection(Ok(None)) => {
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::INFO,
                            job.op,
                            DiagnosticStage::SystemPick,
                            DiagnosticOutcome::Cancelled,
                            job.op_id,
                        )
                        .vault(job.vault_id.clone())
                        .related_op(job.related_op_id),
                    );
                    return None;
                }
                Receipt::Selection(Err(raw_err)) => {
                    let stage = if kind == ReceiptKind::Drop {
                        DiagnosticStage::ReferenceResolve
                    } else {
                        DiagnosticStage::SystemPick
                    };
                    if let Some(id) = job.vault_id.as_ref() {
                        s.access.last_failure_op_id.insert(id.clone(), job.op_id);
                    }
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::ERROR,
                            job.op,
                            stage,
                            DiagnosticOutcome::Failed,
                            job.op_id,
                        )
                        .vault(job.vault_id.clone())
                        .related_op(job.related_op_id)
                        .reason(Some(reason_from_file_error(raw_err)))
                        .system_error(system_error),
                    );
                    file_error(raw_err)
                }
                Receipt::Read(Err(raw_err)) => {
                    let stage = match raw_err {
                        FileError::TooLarge => DiagnosticStage::PreflightSize,
                        _ => DiagnosticStage::FileRead,
                    };
                    if let Some(id) = job.vault_id.as_ref() {
                        s.access.last_failure_op_id.insert(id.clone(), job.op_id);
                    }
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::ERROR,
                            job.op,
                            stage,
                            DiagnosticOutcome::Failed,
                            job.op_id,
                        )
                        .vault(job.vault_id.clone())
                        .related_op(job.related_op_id)
                        .reason(Some(reason_from_file_error(raw_err)))
                        .system_error(system_error),
                    );
                    file_error(raw_err)
                }
                Receipt::Read(Ok(mut read)) => {
                    let selection = job.file.as_mut()?;
                    selection.writable = read.file.writable;
                    read.file.identity = read
                        .file
                        .identity
                        .filter(|id| !id.scope.is_empty() && !id.value.is_empty());
                    let observed_fp = read.file.identity.as_ref().and_then(identity_fingerprint);
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::INFO,
                            job.op,
                            DiagnosticStage::FileRead,
                            DiagnosticOutcome::Succeeded,
                            job.op_id,
                        )
                        .vault(job.vault_id.clone())
                        .related_op(job.related_op_id)
                        .fingerprint(observed_fp.clone())
                        .meta(DiagnosticMeta {
                            writable: read.file.writable,
                            ..DiagnosticMeta::default()
                        }),
                    );
                    let expected = s.access.target.as_ref().and_then(|v| v.identity.as_ref());
                    let reauthorize = matches!(job.task, Task::Inspect(Inspect::Reauthorize));
                    let compare = reauthorize
                        || matches!(
                            job.task,
                            Task::Inspect(Inspect::Retry | Inspect::Restore) | Task::Unlock { .. }
                        ) && expected.is_some();
                    if compare && (expected.is_none() || expected != read.file.identity.as_ref()) {
                        let reason = if read.file.identity.is_none() || expected.is_none() {
                            DiagnosticReason::IdentityMissing
                        } else {
                            DiagnosticReason::IdentityMismatch
                        };
                        if let Some(id) = job.vault_id.as_ref() {
                            s.access.last_failure_op_id.insert(id.clone(), job.op_id);
                        }
                        self.diagnostics.record(
                            DiagnosticEvent::new(
                                DiagnosticLevel::WARN,
                                job.op,
                                DiagnosticStage::IdentityCheck,
                                DiagnosticOutcome::Failed,
                                job.op_id,
                            )
                            .vault(job.vault_id.clone())
                            .related_op(job.related_op_id)
                            .fingerprint(observed_fp)
                            .reason(Some(reason)),
                        );
                        if !reauthorize && let Some(v) = &mut s.access.target {
                            v.unavailable_reason = Some(crate::UnavailableReason::Unreadable);
                            self.mark_recent(&v.id, v.unavailable_reason, reply);
                        }
                        s.issue(AccessIssueKind::DifferentFile);
                        self.release_access_refs(
                            s,
                            selection
                                .source
                                .local_reference()
                                .map(str::to_owned)
                                .into_iter()
                                .collect(),
                            reply,
                        );
                        return None;
                    }
                    if compare {
                        self.diagnostics.record(
                            DiagnosticEvent::new(
                                DiagnosticLevel::INFO,
                                job.op,
                                DiagnosticStage::IdentityCheck,
                                DiagnosticOutcome::Succeeded,
                                job.op_id,
                            )
                            .vault(job.vault_id.clone())
                            .related_op(job.related_op_id)
                            .fingerprint(observed_fp),
                        );
                    } else if !matches!(job.task, Task::KeyForUnlock { .. }) {
                        let (outcome, reason) = if observed_fp.is_some() {
                            (DiagnosticOutcome::Succeeded, None)
                        } else {
                            (
                                DiagnosticOutcome::Skipped,
                                Some(DiagnosticReason::IdentityMissing),
                            )
                        };
                        self.diagnostics.record(
                            DiagnosticEvent::new(
                                DiagnosticLevel::INFO,
                                job.op,
                                DiagnosticStage::IdentityCheck,
                                outcome,
                                job.op_id,
                            )
                            .vault(job.vault_id.clone())
                            .related_op(job.related_op_id)
                            .fingerprint(observed_fp)
                            .reason(reason),
                        );
                    }
                    s.access.reading.insert(
                        token,
                        ActiveRead {
                            epoch: s.epoch,
                            vault_id: job.vault_id.clone(),
                            source: selection.source.clone(),
                            phase: job.task.phase(),
                            quick: job.task.is_quick(),
                        },
                    );
                    return Some((job, read));
                }
            };
            self.file_failure(s, &job.task, error, reply);
            if let Some(file) = job.file {
                self.release_access_refs(
                    s,
                    file.source
                        .local_reference()
                        .map(str::to_owned)
                        .into_iter()
                        .collect(),
                    reply,
                );
            }
            None
        });
        let Some((job, read)) = opened else {
            return reply;
        };
        self.finish_access_read(token, job, read, now_ms, reply)
    }

    fn finish_access_read(
        &self,
        token: Token,
        job: Job,
        read: SourceRead,
        now_ms: u64,
        mut reply: Reply,
    ) -> Reply {
        let result = job.task.read_diagnosed(
            &self.diagnostics,
            job.op,
            job.op_id,
            job.vault_id.as_deref(),
            job.related_op_id,
            read,
        );
        self.edit_access(&mut reply, |s, reply| {
            let active = s.access.reading.remove(&token).is_some();
            let selected = job.file.expect("read jobs have a file reference");
            let source_enabled = selected.source.kind() != crate::remote::VaultSourceKind::Dropbox
                || s.dropbox_app_key.is_some();
            if active && source_enabled && s.epoch == job.epoch && !s.access.stopped {
                match result {
                    Err(error) => {
                        if let Some(id) = job.vault_id.as_ref() {
                            s.access.last_failure_op_id.insert(id.clone(), job.op_id);
                        }
                        self.file_failure(s, &job.task, error, reply);
                    }
                    Ok(Decoded::Header {
                        mode,
                        header,
                        remote_version,
                    }) => {
                        self.checked(
                            s,
                            mode,
                            &selected,
                            remote_version,
                            header,
                            Some((job.op, job.op_id, job.related_op_id)),
                            now_ms,
                            reply,
                        );
                    }
                    Ok(Decoded::NeedKey { file, task }) => {
                        self.diagnostics.record(
                            DiagnosticEvent::new(
                                DiagnosticLevel::INFO,
                                job.op,
                                DiagnosticStage::FileRead,
                                DiagnosticOutcome::Started,
                                job.op_id,
                            )
                            .vault(job.vault_id.clone())
                            .related_op(job.related_op_id)
                            .meta(DiagnosticMeta {
                                has_key_file: Some(true),
                                ..DiagnosticMeta::default()
                            }),
                        );
                        s.begin(
                            self,
                            Job::new(
                                s.epoch,
                                job.op_id,
                                job.vault_id.clone(),
                                job.related_op_id,
                                task,
                            ),
                            file,
                            reply,
                        );
                    }
                    Ok(Decoded::Unlocked(unlocked)) => {
                        self.publish_unlock(
                            s,
                            unlocked,
                            job.op,
                            job.op_id,
                            job.related_op_id,
                            now_ms,
                            reply,
                        );
                    }
                }
            } else {
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::WARN,
                        job.op,
                        DiagnosticStage::LateReceipt,
                        DiagnosticOutcome::Revoked,
                        job.op_id,
                    )
                    .vault(job.vault_id.clone())
                    .related_op(job.related_op_id),
                );
            }
            self.release_access_refs(
                s,
                selected
                    .source
                    .local_reference()
                    .map(str::to_owned)
                    .into_iter()
                    .collect(),
                reply,
            );
        });
        reply
    }

    pub(in crate::session) fn record_created(
        &self,
        state: &mut State,
        file: &FileSelection,
        header: CheckedHeader,
        now: u64,
        reply: &mut Reply,
    ) -> Option<String> {
        self.checked(
            state,
            Inspect::Open,
            &SourceSelection::from(file.clone()),
            None,
            header,
            None,
            now,
            reply,
        );
        state
            .access
            .issue
            .is_none()
            .then(|| state.access.target.as_ref().map(|v| v.id.clone()))
            .flatten()
    }

    #[allow(clippy::too_many_arguments)]
    fn checked(
        &self,
        s: &mut State,
        mode: Inspect,
        file: &SourceSelection,
        remote_version: Option<RemoteVersion>,
        header: CheckedHeader,
        diag: Option<(DiagnosticOp, u64, Option<u64>)>,
        now: u64,
        reply: &mut Reply,
    ) {
        let CheckedHeader {
            identity,
            minor,
            kdf,
            created,
        } = header;
        let Some(recent) = self.recent() else {
            s.issue(AccessIssueKind::SaveFailed);
            return;
        };
        let old = if mode == Inspect::Open {
            if identity.is_some() {
                recent
                    .all_entries()
                    .into_iter()
                    .chain(s.access.target.clone())
                    .find(|v| v.source.kind() == file.source.kind() && v.identity == identity)
            } else {
                None
            }
        } else {
            s.access.target.clone()
        };
        let reload_changed_identity = mode == Inspect::Reload
            && identity.as_ref() != old.as_ref().and_then(|v| v.identity.as_ref());
        let mut v = old.unwrap_or_else(|| RecentVault {
            id: crate::recent::new_vault_id(),
            identity: None,
            key_file: None,
            source: file.source.clone(),
            remote_version: remote_version.clone(),
            display_name: None,
            file_name: String::new(),
            directory: String::new(),
            kdbx_minor: None,
            kdf: None,
            unavailable_reason: None,
            last_opened_ms: None,
            read_only: false,
            quick_unlock: None,
        });
        v.quick_unlock = recent.registration(&v.id);
        if reload_changed_identity && let Some(q) = &mut v.quick_unlock {
            q.requires_password = true;
        }
        if let Some(created) = created {
            v.display_name = Some(created.name);
            v.key_file = created.key_file;
        }
        v.source = file.source.clone();
        v.remote_version = remote_version;
        v.file_name = file.display_name.clone();
        v.directory = file.directory.clone().unwrap_or_default();
        v.read_only = file.writable == Some(false);
        v.identity = identity;
        v.kdf = kdf;
        v.kdbx_minor = Some(minor);
        v.unavailable_reason = None;
        if mode == Inspect::Open {
            v.last_opened_ms = Some(now);
        }
        match recent.store_entry(v.clone(), mode == Inspect::Open) {
            Ok(released) => {
                let saved_id = v.id.clone();
                s.access.last_failure_op_id.remove(&saved_id);
                if let Some((op, op_id, related_op_id)) = diag {
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::INFO,
                            op,
                            DiagnosticStage::RustVerify,
                            DiagnosticOutcome::Succeeded,
                            op_id,
                        )
                        .vault(Some(saved_id))
                        .related_op(related_op_id)
                        .fingerprint(v.identity.as_ref().and_then(identity_fingerprint))
                        .meta(DiagnosticMeta {
                            kdbx_minor: v.kdbx_minor,
                            kdf: v.kdf,
                            writable: Some(!v.read_only),
                            ..DiagnosticMeta::default()
                        }),
                    );
                }
                if mode == Inspect::Open {
                    self.select(s, v, reply);
                } else {
                    let previous = s.access.target.replace(v);
                    s.access.issue = None;
                    if let Some(v) = previous {
                        self.release_access_refs(
                            s,
                            v.source
                                .local_reference()
                                .map(str::to_owned)
                                .into_iter()
                                .collect(),
                            reply,
                        );
                    }
                }
                self.release_access_refs(s, released, reply);
            }
            Err(_) => {
                if let Some((op, op_id, related_op_id)) = diag {
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::ERROR,
                            op,
                            DiagnosticStage::RustVerify,
                            DiagnosticOutcome::Failed,
                            op_id,
                        )
                        .vault(Some(v.id))
                        .related_op(related_op_id)
                        .reason(Some(DiagnosticReason::RecentSaveFailed)),
                    );
                }
                s.issue(AccessIssueKind::SaveFailed);
            }
        }
    }

    fn file_failure(&self, s: &mut State, task: &Task, error: OpenError, reply: &mut Reply) {
        match task {
            Task::Revoked => unreachable!("revoked requests never publish failures"),
            Task::Inspect(Inspect::Restore | Inspect::Retry | Inspect::Reload) => {
                if let Some(v) = &mut s.access.target {
                    let reason = unavailable_reason(error);
                    v.unavailable_reason = Some(reason);
                    self.mark_recent(&v.id, Some(reason), reply);
                }
                s.issue(AccessIssueKind::Open(error));
            }
            Task::Inspect(_) => s.issue(AccessIssueKind::Open(error)),
            Task::KeyForUnlock { .. }
                if matches!(
                    error,
                    OpenError::Io
                        | OpenError::PermissionDenied
                        | OpenError::NotFound
                        | OpenError::Read(ReadError::InvalidKeyFile)
                ) =>
            {
                s.issue(AccessIssueKind::KeyFile)
            }
            Task::Unlock { .. }
                if matches!(
                    error,
                    OpenError::NotFound | OpenError::PermissionDenied | OpenError::Io
                ) =>
            {
                if let Some(v) = &mut s.access.target {
                    v.unavailable_reason = Some(unavailable_reason(error));
                    self.mark_recent(&v.id, v.unavailable_reason, reply);
                }
                s.issue(AccessIssueKind::Open(error));
            }
            Task::Unlock { quick: true, .. } | Task::KeyForUnlock { quick: true, .. }
                if error == OpenError::Read(ReadError::WrongPassword) =>
            {
                if let Some(v) = &mut s.access.target {
                    s.access.suspended.insert(v.id.clone());
                }
                if let Some(v) = &mut s.access.target
                    && let Some(r) = self.recent()
                    && let Some(mut q) = r.registration(&v.id)
                {
                    q.requires_password = true;
                    v.quick_unlock = Some(q.clone());
                    if r.register(v, Some(q)).is_err() {
                        reply.events.push(Event::RecentSaveFailed);
                    }
                }
                s.issue(AccessIssueKind::RequiresPassword);
            }
            Task::Unlock { .. } | Task::KeyForUnlock { .. } => {
                let issue = if error == OpenError::Read(ReadError::WrongPassword) {
                    AccessIssueKind::Password(error)
                } else {
                    AccessIssueKind::Open(error)
                };
                s.issue(issue);
            }
            Task::ChooseKey => s.issue(AccessIssueKind::KeyFile),
        }
    }

    #[allow(clippy::too_many_arguments)]
    fn publish_unlock(
        &self,
        s: &mut State,
        unlocked: AuthenticatedRead,
        op: DiagnosticOp,
        op_id: u64,
        related_op_id: Option<u64>,
        now: u64,
        reply: &mut Reply,
    ) {
        let AuthenticatedRead {
            ciphertext,
            database,
            digest,
            quick,
            draft_auth,
            writable,
            remote_version,
            mode,
        } = unlocked;
        let vault_id = s.access.target.as_ref().map(|v| v.id.clone());
        if mode == SourceMode::Online
            && let Some(target) = s
                .access
                .target
                .as_ref()
                .filter(|target| target.source.connection_id().is_some())
        {
            self.cache_authenticated_remote(
                target,
                remote_version.clone(),
                &ciphertext,
                now,
                reply,
            );
        }
        if let Some(id) = vault_id.as_ref() {
            s.access.last_failure_op_id.remove(id);
        }
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::INFO,
                op,
                DiagnosticStage::RustVerify,
                DiagnosticOutcome::Succeeded,
                op_id,
            )
            .vault(vault_id)
            .related_op(related_op_id)
            .meta(DiagnosticMeta {
                quick: Some(quick),
                writable,
                ..DiagnosticMeta::default()
            }),
        );
        let lock_at_ms = now.saturating_add(s.idle_ms);
        let snapshot = s.token();
        let mut live = Unlocked {
            workspace: uuid::Uuid::new_v4().to_string(),
            generator: None,
            draft_auth,
            source_mode: mode,
            structure_command: None,
            structure_history: Default::default(),
            drafts: Default::default(),
            draft_picker: None,
            totp_setup: None,
            credential_picker: Default::default(),
            settings_preview: None,
            last_positive_history_items: None,
            last_positive_history_size: None,
            pending_url: None,
            pending_export: None,
            snapshot,
            database: *database,
            digest: digest.clone(),
            last_activity_ms: now,
            lock_at_ms,
        };
        live.remember_history_limits();
        s.unlocked = Some(live);
        s.access.issue = None;
        reply.events.push(Event::Unlocked);
        reply.effects.extend(s.wake());
        let Some(mut v) = s.access.target.clone() else {
            return;
        };
        let Some(r) = self.recent() else { return };
        v.quick_unlock = r.registration(&v.id);
        let old = v.key_file.clone();
        // Cache authentication is not evidence about the current remote source.
        let (read_only, remote_version) = if mode == SourceMode::OfflineCache {
            (v.read_only, v.remote_version.clone())
        } else {
            (writable.map_or(v.read_only, |value| !value), remote_version)
        };
        if !quick {
            v.key_file = s.access.key.clone();
        }
        if old != v.key_file || read_only != v.read_only || remote_version != v.remote_version {
            v.remote_version = remote_version;
            v.read_only = read_only;
            if r.store_entry(stored_selection(s, r, v.clone()), false)
                .is_err()
            {
                s.issue(AccessIssueKind::SaveFailed);
                return;
            }
            s.access.target = Some(v.clone());
            if let Some(old) = old {
                self.release_access_refs(s, vec![old.reference], reply);
            }
        }
        if !quick
            && mode == SourceMode::Online
            && s.access.biometric.is_some()
            && v.identity.is_some()
            && !s.access.invalidated.contains(&v.id)
            && v.quick_unlock
                .as_ref()
                .is_some_and(|q| q.requires_password || s.access.suspended.contains(&v.id))
        {
            self.begin_enrollment(s, &v, reply);
        }
    }
}

pub(in crate::session) struct CheckedHeader {
    pub(in crate::session) identity: Option<FileIdentity>,
    pub(in crate::session) minor: u16,
    pub(in crate::session) kdf: Option<crate::KdfKind>,
    pub(in crate::session) created: Option<CreatedMetadata>,
}

pub(in crate::session) struct CreatedMetadata {
    pub(in crate::session) name: String,
    pub(in crate::session) key_file: Option<FileSelection>,
}

enum Decoded {
    Header {
        mode: Inspect,
        header: CheckedHeader,
        remote_version: Option<RemoteVersion>,
    },
    NeedKey {
        file: FileSelection,
        task: Task,
    },
    Unlocked(AuthenticatedRead),
}

struct AuthenticatedRead {
    ciphertext: Zeroizing<Vec<u8>>,
    database: Box<Database>,
    digest: Zeroizing<[u8; 32]>,
    quick: bool,
    draft_auth: Option<draft::Authenticated>,
    writable: Option<bool>,
    remote_version: Option<RemoteVersion>,
    mode: SourceMode,
}

impl Task {
    pub(super) fn limit(&self) -> usize {
        if matches!(self, Self::KeyForUnlock { .. }) {
            kdbx::MAX_KEYFILE_BYTES
        } else {
            kdbx::MAX_DATABASE_BYTES
        }
    }

    fn read_diagnosed(
        &self,
        diagnostics: &crate::diagnostics::DiagnosticLogger,
        op: DiagnosticOp,
        op_id: u64,
        vault_id: Option<&str>,
        related_op_id: Option<u64>,
        read: SourceRead,
    ) -> Result<Decoded, OpenError> {
        let SourceRead {
            file,
            remote_version,
            mode,
        } = read;
        let FileRead {
            bytes,
            identity,
            writable,
        } = file;
        let vault = vault_id.map(str::to_owned);
        if bytes.len() > self.limit() {
            let err = if matches!(self, Self::KeyForUnlock { .. }) {
                ReadError::InvalidKeyFile
            } else {
                ReadError::TooLarge
            };
            diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::ERROR,
                    op,
                    DiagnosticStage::PreflightSize,
                    DiagnosticOutcome::Failed,
                    op_id,
                )
                .vault(vault)
                .related_op(related_op_id)
                .reason(Some(reason_from_read_error(err))),
            );
            return Err(OpenError::Read(err));
        }

        if !matches!(self, Self::KeyForUnlock { .. }) {
            let minor = match kdbx::inspect_header(&bytes) {
                Ok(minor) => minor,
                Err(err) => {
                    let stage = if err == ReadError::UnsupportedVersion {
                        DiagnosticStage::PreflightVersion
                    } else {
                        DiagnosticStage::PreflightHeader
                    };
                    diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::ERROR,
                            op,
                            stage,
                            DiagnosticOutcome::Failed,
                            op_id,
                        )
                        .vault(vault)
                        .related_op(related_op_id)
                        .reason(Some(reason_from_read_error(err))),
                    );
                    return Err(OpenError::Read(err));
                }
            };
            let kdf = match kdbx::inspect_kdf(&bytes) {
                Ok(kdf) => kdf,
                Err(err) => {
                    diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::ERROR,
                            op,
                            DiagnosticStage::PreflightKdf,
                            DiagnosticOutcome::Failed,
                            op_id,
                        )
                        .vault(vault)
                        .related_op(related_op_id)
                        .reason(Some(reason_from_read_error(err)))
                        .meta(DiagnosticMeta {
                            kdbx_minor: Some(minor),
                            ..DiagnosticMeta::default()
                        }),
                    );
                    return Err(OpenError::Read(err));
                }
            };
            diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    op,
                    DiagnosticStage::Preflight,
                    DiagnosticOutcome::Succeeded,
                    op_id,
                )
                .vault(vault.clone())
                .related_op(related_op_id)
                .meta(DiagnosticMeta {
                    kdbx_minor: Some(minor),
                    kdf: Some(kdf),
                    ..DiagnosticMeta::default()
                }),
            );
            if let Self::Inspect(mode) = self {
                return Ok(Decoded::Header {
                    mode: *mode,
                    remote_version,
                    header: CheckedHeader {
                        identity,
                        minor,
                        kdf: Some(kdf),
                        created: None,
                    },
                });
            }
        }

        let decrypt = |db: &[u8],
                       digest: &Zeroizing<[u8; 32]>,
                       key: Option<&[u8]>,
                       quick,
                       identity,
                       writable,
                       remote_version: Option<RemoteVersion>,
                       mode: SourceMode| {
            let result = (|| {
                let canonical = key
                    .map(kdbx::canonical_keyfile)
                    .transpose()
                    .map_err(OpenError::Read)?;
                let canonical = canonical.as_deref().map(String::as_str);
                let database = kdbx::read_with_canonical_factors(db, digest, canonical)
                    .map_err(OpenError::Read)?;
                let draft_auth = if writable == Some(true) && mode == SourceMode::Online {
                    Option::<FileIdentity>::and_then(identity, |identity| {
                        draft::Authenticated::new(
                            identity,
                            remote_version.clone(),
                            db,
                            digest,
                            canonical,
                        )
                    })
                } else {
                    None
                };
                Ok(Decoded::Unlocked(AuthenticatedRead {
                    ciphertext: Zeroizing::new(db.to_vec()),
                    database: Box::new(database),
                    digest: digest.clone(),
                    quick,
                    draft_auth,
                    writable,
                    remote_version,
                    mode,
                }))
            })();
            if let Err(err) = &result {
                diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::ERROR,
                        op,
                        DiagnosticStage::RustVerify,
                        DiagnosticOutcome::Failed,
                        op_id,
                    )
                    .vault(vault.clone())
                    .related_op(related_op_id)
                    .reason(Some(reason_from_open_error(*err)))
                    .meta(DiagnosticMeta {
                        quick: Some(quick),
                        has_key_file: Some(key.is_some()),
                        ..DiagnosticMeta::default()
                    }),
                );
            }
            result
        };
        match self {
            Self::Inspect(_) => unreachable!("inspect handled after preflight"),
            Self::Unlock {
                digest,
                quick,
                key: Some(file),
            } => Ok(Decoded::NeedKey {
                file: file.clone(),
                task: Self::KeyForUnlock {
                    digest: digest.clone(),
                    quick: *quick,
                    database: bytes,
                    draft_identity: identity,
                    writable,
                    remote_version,
                    mode,
                },
            }),
            Self::Unlock {
                digest,
                quick,
                key: None,
            } => decrypt(
                &bytes,
                digest,
                None,
                *quick,
                identity,
                writable,
                remote_version,
                mode,
            ),
            Self::KeyForUnlock {
                database,
                digest,
                quick,
                draft_identity,
                writable,
                remote_version,
                mode,
            } => decrypt(
                database,
                digest,
                Some(&bytes),
                *quick,
                draft_identity.clone(),
                *writable,
                remote_version.clone(),
                *mode,
            ),
            Self::ChooseKey | Self::Revoked => Err(OpenError::StaleSession),
        }
    }
}
