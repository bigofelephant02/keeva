use super::*;

pub(super) fn stored_selection(
    state: &State,
    recent: &RecentVaults,
    mut record: RecentVault,
) -> RecentVault {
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
            Ok(read) => self.handle_access_read_receipt(token, Ok(read), None, now_ms),
            Err(error) => {
                let mut reply = Reply::default();
                self.edit_access(&mut reply, |state, reply| {
                    let Some(job) = state.access.inflight.remove(&token) else {
                        return;
                    };
                    state.tokens.remove(token);
                    if job.epoch != state.epoch
                        || state.access.stopped
                        || (job.is_background_restore()
                            && (state.unlocked.is_some()
                                || state.access.source_mode == Some(SourceMode::OfflineCache)
                                || state.has_foreground_access_work()
                                || !state.access.target.as_ref().is_some_and(|t| {
                                    Some(t.id.as_str()) == job.vault_id.as_deref()
                                        && job.file.as_ref().is_some_and(|f| f.source == t.source)
                                })))
                    {
                        return;
                    }
                    state.clear_inspected_remote();
                    let reason = match error {
                        RemoteError::AuthExpired => crate::UnavailableReason::AuthExpired,
                        RemoteError::NetworkUnavailable => {
                            crate::UnavailableReason::NetworkUnavailable
                        }
                        RemoteError::NotFound => crate::UnavailableReason::NotFound,
                        _ => crate::UnavailableReason::Unreadable,
                    };
                    let mut unchanged_background = false;
                    if let Some(target) = state.access.target.as_mut().filter(|target| {
                        job.file
                            .as_ref()
                            .is_some_and(|file| file.source == target.source)
                    }) {
                        if job.is_background_restore() && target.unavailable_reason == Some(reason)
                        {
                            unchanged_background = true;
                        } else {
                            target.unavailable_reason = Some(reason);
                            self.mark_recent(&target.id, Some(reason), reply);
                        }
                    }
                    if !unchanged_background {
                        state.issue(AccessIssueKind::Open(remote::open_error(error)));
                    }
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
                && state.connections.dropbox_app_key.is_none()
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
                && state.connections.dropbox_app_key.is_none()
            {
                return Err(RemoteError::DropboxNotConfigured);
            }
            self.select(state, target, reply);
            state.access.source_mode = Some(SourceMode::OfflineCache);
            state.clear_inspected_remote();
            Ok(())
        })?;
        self.autofill_session_changed(&mut reply);
        Ok(reply)
    }

    pub(in crate::session::access) fn unlock_offline_cache(
        &self,
        vault_id: &str,
        secret: Zeroizing<String>,
        now_ms: u64,
    ) -> Reply {
        let mut reply = Reply::default();
        let eligible = |state: &State| {
            state.access.source_mode == Some(SourceMode::OfflineCache)
                && self.project_access(state).actions.iter().any(|action| {
                    action.kind == AccessActionKind::UnlockWithPassword
                        && action.id.as_deref() == Some(vault_id)
                        && action.enabled
                })
        };
        // Cache disk I/O runs outside the session lock. The second step checks again.
        let request = self.edit_access(&mut reply, |state, _reply| {
            if !eligible(state) {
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
            self.local_data.get()?;
            Some((state.epoch, target.source.clone()))
        });
        let Some((epoch, source)) = request else {
            return reply;
        };
        let cached = self
            .local_data
            .get()
            .and_then(|local| local.cache.read_verified(vault_id, &source));
        let pending = self.edit_access(&mut reply, |state, _reply| {
            if state.epoch != epoch || !eligible(state) {
                return None;
            }
            self.prepare_offline_cache_unlock(state, vault_id, &source, &secret, cached)
        });
        if let Some((token, job, read)) = pending {
            self.finish_access_read(token, job, read, now_ms, reply)
        } else {
            reply
        }
    }

    fn prepare_offline_cache_unlock(
        &self,
        state: &mut State,
        vault_id: &str,
        source: &VaultSource,
        secret: &str,
        cached: Option<crate::remote::cache::CachedCiphertext>,
    ) -> Option<(Token, Job, SourceRead)> {
        let target = state.access.target.as_ref()?;
        if target.source != *source {
            return None;
        }
        let Some(ciphertext) = cached else {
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
                digest: password_digest(secret),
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
                background_restore: false,
            },
        );
        Some((token, job, read))
    }

    pub(in crate::session) fn begin_unlock_or_take_cached(
        &self,
        state: &mut State,
        target: &RecentVault,
        digest: Zeroizing<[u8; 32]>,
        quick: bool,
        op_id: u64,
        reply: &mut Reply,
    ) -> Option<(Token, Job, SourceRead)> {
        if let Some(read) = take_matching_inspected_remote(state, target) {
            let vault_id = Some(target.id.clone());
            let related_op_id = state.access.last_failure_op_id.get(&target.id).copied();
            self.record_cached_remote_diagnostics(
                state,
                &vault_id,
                related_op_id,
                quick,
                op_id,
                &read,
            );
            let mut job = Job::new(
                state.epoch,
                op_id,
                vault_id.clone(),
                related_op_id,
                Task::Unlock {
                    digest,
                    quick,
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
                    vault_id,
                    source,
                    phase: AccessPhase::Unlocking,
                    quick,
                    background_restore: false,
                },
            );
            return Some((token, job, read));
        }

        if let Some(job) = state.access.inflight.values_mut().find(|job| {
            job.epoch == state.epoch
                && job.is_background_restore()
                && job.vault_id.as_deref() == Some(target.id.as_str())
                && job.file.as_ref().is_some_and(|f| f.source == target.source)
        }) {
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
                .vault(vault_id)
                .related_op(related_op_id)
                .meta(DiagnosticMeta {
                    quick: Some(quick),
                    has_key_file: Some(state.access.key.is_some()),
                    ..DiagnosticMeta::default()
                }),
            );
            job.background_restore = false;
            job.op = op;
            job.op_id = op_id;
            job.related_op_id = related_op_id;
            job.task = Task::Unlock {
                digest,
                quick,
                key: state.access.key.clone(),
            };
            state.access.issue = None;
            return None;
        }

        self.begin_unlock(state, target, digest, quick, op_id, reply);
        None
    }

    fn record_cached_remote_diagnostics(
        &self,
        state: &State,
        vault_id: &Option<String>,
        related_op_id: Option<u64>,
        quick: bool,
        op_id: u64,
        read: &SourceRead,
    ) {
        let op = if quick {
            DiagnosticOp::UnlockQuick
        } else {
            DiagnosticOp::UnlockPassword
        };
        let observed_fp = read.file.identity.as_ref().and_then(identity_fingerprint);
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::INFO,
                op,
                DiagnosticStage::FileRead,
                DiagnosticOutcome::Succeeded,
                op_id,
            )
            .vault(vault_id.clone())
            .related_op(related_op_id)
            .fingerprint(observed_fp.clone())
            .meta(DiagnosticMeta {
                quick: Some(quick),
                has_key_file: Some(state.access.key.is_some()),
                writable: read.file.writable,
                ..DiagnosticMeta::default()
            }),
        );
        let (identity_outcome, identity_reason) = if observed_fp.is_some() {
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
                op,
                DiagnosticStage::IdentityCheck,
                identity_outcome,
                op_id,
            )
            .vault(vault_id.clone())
            .related_op(related_op_id)
            .fingerprint(observed_fp)
            .reason(identity_reason),
        );
    }

    pub(in crate::session::access) fn unlock_with_password(
        &self,
        vault_id: &str,
        secret: Zeroizing<String>,
        now_ms: u64,
    ) -> Reply {
        let mut reply = Reply::default();
        let cached = self.edit_access(&mut reply, |state, reply| {
            let eligible = state.access.source_mode != Some(SourceMode::OfflineCache)
                && self.project_access(state).actions.iter().any(|action| {
                    action.enabled
                        && action.kind == AccessActionKind::UnlockWithPassword
                        && action.id.as_deref() == Some(vault_id)
                });
            if !eligible {
                return None;
            }
            let target = state.access.target.clone()?;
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
                    .vault(Some(target.id))
                    .reason(Some(DiagnosticReason::EmptyPassword)),
                );
                state.issue(AccessIssueKind::Password(OpenError::EmptyPassword));
                return None;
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
                    .vault(Some(target.id))
                    .reason(Some(DiagnosticReason::PasswordTooLong)),
                );
                state.issue(AccessIssueKind::Password(OpenError::Read(
                    ReadError::PasswordTooLong,
                )));
                return None;
            }
            state.access.issue = None;
            let op_id = self.diagnostics.next_op_id();
            self.begin_unlock_or_take_cached(
                state,
                &target,
                password_digest(&secret),
                false,
                op_id,
                reply,
            )
        });
        if let Some((token, job, read)) = cached {
            self.finish_access_read(token, job, read, now_ms, reply)
        } else {
            reply
        }
    }

    pub(in crate::session::access) fn change_key(
        &self,
        s: &mut State,
        new: Option<FileSelection>,
        reply: &mut Reply,
    ) {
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
}
