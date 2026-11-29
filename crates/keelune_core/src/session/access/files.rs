//! File grants, checked identity and decryption flow.
use super::*;
use std::io::Read;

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

    fn end_file(&self, s: &State, job: &mut Job, reply: &mut Reply) {
        if let Some(lease) = job.lease.take() {
            reply.effects.push(Effect::EndAccess { lease });
        }
        if let Some(f) = &job.file {
            self.release_access_refs(s, vec![f.reference.clone()], reply);
        }
    }

    pub(in crate::session) fn report_access(
        &self,
        token: Token,
        result: FileResult,
        now_ms: u64,
    ) -> Reply {
        let mut reply = Reply::default();
        let opened = self.edit_access(&mut reply, |s, reply| {
            let mut job = s.access.inflight.remove(&token)?;
            if let FileResult::Selected(Some(f)) = &result {
                job.file = Some(f.clone());
            }
            if let FileResult::Lease(lease) = &result {
                job.lease = Some(lease.clone());
            }
            if s.epoch != job.epoch || s.access.stopped {
                drop(result);
                self.end_file(s, &mut job, reply);
                return None;
            }
            match result {
                FileResult::Selected(Some(f)) => {
                    if matches!(job.task, Task::ChooseKey) {
                        self.change_key(s, Some(f), reply);
                        self.end_file(s, &mut job, reply);
                    } else {
                        s.begin(job, f, reply);
                    }
                }
                FileResult::Selected(None) => self.end_file(s, &mut job, reply),
                FileResult::Failed(e) => {
                    self.file_failure(s, &job.task, file_error(e), reply);
                    self.end_file(s, &mut job, reply);
                }
                FileResult::Lease(lease) => s.queue(job, FileRequest::OpenFile { lease }, reply),
                FileResult::Opened { file, identity } => {
                    let Some(selection) = job.file.as_ref() else {
                        drop(file);
                        self.end_file(s, &mut job, reply);
                        return None;
                    };
                    let identity = identity.filter(|i| !i.scope.is_empty() && !i.value.is_empty());
                    let expected = s.access.target.as_ref().and_then(|v| v.identity.as_ref());
                    let mismatch = matches!(job.task, Task::Inspect(Inspect::Reauthorize))
                        && (expected.is_none() || expected != identity.as_ref())
                        || matches!(
                            job.task,
                            Task::Inspect(Inspect::Retry | Inspect::Restore) | Task::Unlock { .. }
                        ) && expected.is_some()
                            && expected != identity.as_ref();
                    if mismatch {
                        drop(file);
                        if !matches!(job.task, Task::Inspect(Inspect::Reauthorize))
                            && let Some(v) = &mut s.access.target
                        {
                            v.unavailable_reason = Some(crate::UnavailableReason::Unreadable);
                            self.mark_recent(&v.id, v.unavailable_reason, reply);
                        }
                        s.issue(AccessIssueKind::DifferentFile);
                        self.end_file(s, &mut job, reply);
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
                    return Some((job, file, identity));
                }
            }
            None
        });
        let Some((job, file, identity)) = opened else {
            return reply;
        };
        let writable = job
            .file
            .as_ref()
            .is_some_and(|file| file.writable == Some(true));
        let result = job
            .task
            .read(file, identity, writable, self.draft_salt.as_ref());
        self.edit_access(&mut reply, |s, reply| {
            s.access.reading.remove(&token);
            let selected = job.file.expect("opened file has a grant");
            if let Some(lease) = job.lease {
                reply.effects.push(Effect::EndAccess { lease });
            }
            if s.epoch == job.epoch && !s.access.stopped {
                match result {
                    Err(e) => self.file_failure(s, &job.task, e, reply),
                    Ok(Decoded::Header { mode, header }) => {
                        let created = header.name.is_some();
                        self.checked(s, mode, &selected, header, now_ms, reply);
                        if created {
                            reply.events.push(if s.access.issue.is_none() {
                                Event::Created
                            } else {
                                Event::CreateFailed(OpenError::Io)
                            });
                        }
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
            name: created_name,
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
        if let Some(name) = created_name {
            v.display_name = (!name.is_empty()).then_some(name);
        }
        v.reference = file.reference.clone();
        v.file_name = file.file_name.clone();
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
            Task::Inspect(Inspect::Restore | Inspect::Retry) => {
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
                if matches!(error, OpenError::Read(_)) =>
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
            Task::Created { .. } => {
                s.issue(AccessIssueKind::Open(error));
                reply.events.push(Event::CreateFailed(error));
            }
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
        } = unlocked;
        let lock_at_ms = now.saturating_add(s.idle_ms);
        let snapshot = s.token();
        s.unlocked = Some(Unlocked {
            workspace: uuid::Uuid::new_v4().to_string(),
            generator: None,
            draft_auth,
            snapshot,
            database: *database,
            digest: digest.clone(),
            last_activity_ms: now,
            lock_at_ms,
        });
        s.access.issue = None;
        reply.events.push(Event::Unlocked);
        reply.effects.extend(s.wake());
        if quick {
            return;
        }
        let Some(mut v) = s.access.target.clone() else {
            return;
        };
        let Some(r) = self.recent() else { return };
        v.quick_unlock = r.registration(&v.id);
        let old = v.key_file.take();
        v.key_file = s.access.key.clone();
        if old != v.key_file {
            if r.store_entry(v.clone(), false).is_err() {
                s.issue(AccessIssueKind::SaveFailed);
                return;
            }
            s.access.target = Some(v.clone());
            if let Some(old) = old {
                self.release_access_refs(s, vec![old.reference], reply);
            }
        }
        if !s.access.invalidated.contains(&v.id)
            && v.quick_unlock
                .as_ref()
                .is_some_and(|q| q.requires_password || s.access.suspended.contains(&v.id))
        {
            self.begin_enrollment(s, &v, reply);
        }
    }
}

struct CheckedHeader {
    identity: Option<FileIdentity>,
    minor: u16,
    kdf: Option<crate::KdfKind>,
    name: Option<String>,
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
}

impl Task {
    fn read(
        &self,
        file: std::fs::File,
        identity: Option<FileIdentity>,
        writable: bool,
        draft_salt: Option<&[u8; 32]>,
    ) -> Result<Decoded, OpenError> {
        // Close the same descriptor used for identity before returning its lease to the host.
        let (limit, too_large) = match self {
            Self::KeyForUnlock { .. } => (kdbx::MAX_KEYFILE_BYTES, ReadError::InvalidKeyFile),
            _ => (kdbx::MAX_DATABASE_BYTES, ReadError::TooLarge),
        };
        let mut bytes = Zeroizing::new(Vec::new());
        file.take(limit as u64 + 1)
            .read_to_end(&mut bytes)
            .map_err(|_| OpenError::Io)?;
        if bytes.len() > limit {
            return Err(OpenError::Read(too_large));
        }
        let draft_identity = identity.as_ref().filter(|_| writable).cloned();
        let header = |mode, name| -> Result<Decoded, OpenError> {
            Ok(Decoded::Header {
                mode,
                header: CheckedHeader {
                    identity,
                    minor: kdbx::inspect_header(&bytes).map_err(OpenError::Read)?,
                    kdf: Some(kdbx::inspect_kdf(&bytes).map_err(OpenError::Read)?),
                    name,
                },
            })
        };
        let decrypt = |db: &[u8],
                       digest: &Zeroizing<[u8; 32]>,
                       key: Option<&[u8]>,
                       quick: bool,
                       identity: Option<FileIdentity>|
         -> Result<Decoded, OpenError> {
            let canonical = key
                .map(kdbx::canonical_keyfile)
                .transpose()
                .map_err(OpenError::Read)?;
            let canonical = canonical.as_deref().map(String::as_str);
            let database = kdbx::read_with_canonical_factors(db, digest, canonical)
                .map_err(OpenError::Read)?;
            let draft_auth = identity.zip(draft_salt).and_then(|(identity, salt)| {
                draft::Authenticated::derive(salt, identity, db, digest, canonical)
            });
            Ok(Decoded::Unlocked(AuthenticatedRead {
                database: Box::new(database),
                digest: digest.clone(),
                quick,
                draft_auth,
            }))
        };
        match self {
            Self::Inspect(mode) => header(*mode, None),
            Self::Created { name, digest } => {
                kdbx::read_with_factors(&bytes, digest, None).map_err(OpenError::Read)?;
                header(Inspect::Open, Some(name.clone()))
            }
            Self::Unlock {
                digest,
                quick,
                key: Some(key),
            } => Ok(Decoded::NeedKey {
                file: key.clone(),
                task: Self::KeyForUnlock {
                    digest: digest.clone(),
                    quick: *quick,
                    database: std::mem::take(&mut *bytes),
                    draft_identity,
                },
            }),
            Self::Unlock {
                digest,
                quick,
                key: None,
            } => decrypt(&bytes, digest, None, *quick, draft_identity),
            Self::KeyForUnlock {
                database,
                digest,
                quick,
                draft_identity,
            } => decrypt(
                database,
                digest,
                Some(&bytes),
                *quick,
                draft_identity.clone(),
            ),
            Self::ChooseKey | Self::Revoked => Err(OpenError::StaleSession),
        }
    }
}
