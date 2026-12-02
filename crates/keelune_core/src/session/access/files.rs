//! File grants, checked identity and decryption flow.
use super::*;

impl Core {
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
            if (pause || !retired.is_empty()) && r.store_entry(v.clone(), false).is_err() {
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

    pub(in crate::session) fn report_access_receipt(&self, outcome: Outcome, now_ms: u64) -> Reply {
        enum Receipt {
            Selection(Result<Option<FileSelection>, FileError>),
            Read(Result<FileRead, FileError>),
        }
        let (token, kind, receipt) = match outcome {
            Outcome::OpenFilePicked { token, result } => {
                (token, ReceiptKind::Pick, Receipt::Selection(result))
            }
            Outcome::ReferenceCreated { token, result } => (
                token,
                ReceiptKind::Drop,
                Receipt::Selection(result.map(Some)),
            ),
            Outcome::FileRead { token, result } => {
                (token, ReceiptKind::Read, Receipt::Read(result))
            }
            _ => return Reply::default(),
        };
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
            if s.epoch != job.epoch || s.access.stopped {
                let mut refs = job
                    .file
                    .into_iter()
                    .map(|file| file.reference)
                    .collect::<Vec<_>>();
                if let Receipt::Selection(Ok(Some(file))) = receipt {
                    refs.push(file.reference);
                }
                self.release_access_refs(s, refs, reply);
                return None;
            }
            let error = match receipt {
                Receipt::Selection(Ok(Some(file))) if matches!(job.task, Task::ChooseKey) => {
                    let reference = file.reference.clone();
                    self.change_key(s, Some(file), reply);
                    self.release_access_refs(s, vec![reference], reply);
                    return None;
                }
                Receipt::Selection(Ok(Some(file))) => {
                    s.begin(job, file, reply);
                    return None;
                }
                Receipt::Selection(Ok(None)) => return None,
                Receipt::Selection(Err(error)) | Receipt::Read(Err(error)) => file_error(error),
                Receipt::Read(Ok(mut read)) => {
                    let selection = job.file.as_mut()?;
                    selection.writable = read.writable;
                    read.identity = read
                        .identity
                        .filter(|id| !id.scope.is_empty() && !id.value.is_empty());
                    let expected = s.access.target.as_ref().and_then(|v| v.identity.as_ref());
                    let reauthorize = matches!(job.task, Task::Inspect(Inspect::Reauthorize));
                    let compare = reauthorize
                        || matches!(
                            job.task,
                            Task::Inspect(Inspect::Retry | Inspect::Restore) | Task::Unlock { .. }
                        ) && expected.is_some();
                    if compare && (expected.is_none() || expected != read.identity.as_ref()) {
                        if !reauthorize && let Some(v) = &mut s.access.target {
                            v.unavailable_reason = Some(crate::UnavailableReason::Unreadable);
                            self.mark_recent(&v.id, v.unavailable_reason, reply);
                        }
                        s.issue(AccessIssueKind::DifferentFile);
                        self.release_access_refs(s, vec![selection.reference.clone()], reply);
                        return None;
                    }
                    s.access.reading.insert(
                        token,
                        ActiveRead {
                            epoch: s.epoch,
                            reference: selection.reference.clone(),
                            phase: job.task.phase(),
                            quick: job.task.is_quick(),
                        },
                    );
                    return Some((job, read));
                }
            };
            self.file_failure(s, &job.task, error, reply);
            if let Some(file) = job.file {
                self.release_access_refs(s, vec![file.reference], reply);
            }
            None
        });
        let Some((job, read)) = opened else {
            return reply;
        };
        let result = job.task.read(read);
        self.edit_access(&mut reply, |s, reply| {
            s.access.reading.remove(&token);
            let selected = job.file.expect("read jobs have a file reference");
            if s.epoch == job.epoch && !s.access.stopped {
                match result {
                    Err(error) => self.file_failure(s, &job.task, error, reply),
                    Ok(Decoded::Header { mode, header }) => {
                        self.checked(s, mode, &selected, header, now_ms, reply);
                    }
                    Ok(Decoded::NeedKey { file, task }) => {
                        s.begin(Job::new(s.epoch, task), file, reply)
                    }
                    Ok(Decoded::Unlocked(unlocked)) => {
                        self.publish_unlock(s, unlocked, now_ms, reply)
                    }
                }
            }
            self.release_access_refs(s, vec![selected.reference], reply);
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
    ) -> bool {
        self.checked(state, Inspect::Open, file, header, now, reply);
        state.access.issue.is_none()
    }

    fn checked(
        &self,
        s: &mut State,
        mode: Inspect,
        file: &FileSelection,
        header: CheckedHeader,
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
                    .find(|v| v.identity == identity)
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
            reference: String::new(),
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
        v.reference = file.reference.clone();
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
                if mode == Inspect::Open {
                    self.select(s, v, reply);
                } else {
                    let previous = s.access.target.replace(v);
                    s.access.issue = None;
                    if let Some(v) = previous {
                        self.release_access_refs(s, vec![v.reference], reply);
                    }
                }
                self.release_access_refs(s, released, reply);
            }
            Err(_) => s.issue(AccessIssueKind::SaveFailed),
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

    fn publish_unlock(
        &self,
        s: &mut State,
        unlocked: AuthenticatedRead,
        now: u64,
        reply: &mut Reply,
    ) {
        let AuthenticatedRead {
            database,
            digest,
            quick,
            draft_auth,
            writable,
        } = unlocked;
        let lock_at_ms = now.saturating_add(s.idle_ms);
        let snapshot = s.token();
        let mut live = Unlocked {
            workspace: uuid::Uuid::new_v4().to_string(),
            generator: None,
            draft_auth,
            structure_command: None,
            structure_history: Default::default(),
            drafts: Default::default(),
            draft_picker: None,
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
        let read_only = writable.map_or(v.read_only, |value| !value);
        if !quick {
            v.key_file = s.access.key.clone();
        }
        if old != v.key_file || read_only != v.read_only {
            v.read_only = read_only;
            if r.store_entry(v.clone(), false).is_err() {
                s.issue(AccessIssueKind::SaveFailed);
                return;
            }
            s.access.target = Some(v.clone());
            if let Some(old) = old {
                self.release_access_refs(s, vec![old.reference], reply);
            }
        }
        if !quick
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
    },
    NeedKey {
        file: FileSelection,
        task: Task,
    },
    Unlocked(AuthenticatedRead),
}

struct AuthenticatedRead {
    database: Box<Database>,
    digest: Zeroizing<[u8; 32]>,
    quick: bool,
    draft_auth: Option<draft::Authenticated>,
    writable: Option<bool>,
}

impl Task {
    pub(super) fn limit(&self) -> usize {
        if matches!(self, Self::KeyForUnlock { .. }) {
            kdbx::MAX_KEYFILE_BYTES
        } else {
            kdbx::MAX_DATABASE_BYTES
        }
    }

    fn read(&self, read: FileRead) -> Result<Decoded, OpenError> {
        let FileRead {
            bytes,
            identity,
            writable,
        } = read;
        if bytes.len() > self.limit() {
            return Err(OpenError::Read(
                if matches!(self, Self::KeyForUnlock { .. }) {
                    ReadError::InvalidKeyFile
                } else {
                    ReadError::TooLarge
                },
            ));
        }
        let decrypt = |db: &[u8],
                       digest: &Zeroizing<[u8; 32]>,
                       key: Option<&[u8]>,
                       quick,
                       identity,
                       writable| {
            let canonical = key
                .map(kdbx::canonical_keyfile)
                .transpose()
                .map_err(OpenError::Read)?;
            let canonical = canonical.as_deref().map(String::as_str);
            let database = kdbx::read_with_canonical_factors(db, digest, canonical)
                .map_err(OpenError::Read)?;
            let draft_auth = if writable == Some(true) {
                Option::<FileIdentity>::and_then(identity, |identity| {
                    draft::Authenticated::new(identity, db, digest, canonical)
                })
            } else {
                None
            };
            Ok(Decoded::Unlocked(AuthenticatedRead {
                database: Box::new(database),
                digest: digest.clone(),
                quick,
                draft_auth,
                writable,
            }))
        };
        match self {
            Self::Inspect(mode) => Ok(Decoded::Header {
                mode: *mode,
                header: CheckedHeader {
                    identity,
                    minor: kdbx::inspect_header(&bytes).map_err(OpenError::Read)?,
                    kdf: Some(kdbx::inspect_kdf(&bytes).map_err(OpenError::Read)?),
                    created: None,
                },
            }),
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
                },
            }),
            Self::Unlock {
                digest,
                quick,
                key: None,
            } => decrypt(&bytes, digest, None, *quick, identity, writable),
            Self::KeyForUnlock {
                database,
                digest,
                quick,
                draft_identity,
                writable,
            } => decrypt(
                database,
                digest,
                Some(&bytes),
                *quick,
                draft_identity.clone(),
                *writable,
            ),
            Self::ChooseKey | Self::Revoked => Err(OpenError::StaleSession),
        }
    }
}
