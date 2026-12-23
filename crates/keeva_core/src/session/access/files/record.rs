use super::*;

impl Core {
    pub(in crate::session) fn record_created(
        &self,
        state: &mut State,
        file: &FileSelection,
        header: CheckedHeader,
        now: u64,
        reply: &mut Reply,
    ) -> Option<String> {
        let _ = self.checked(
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
    pub(super) fn checked(
        &self,
        s: &mut State,
        mode: Inspect,
        file: &SourceSelection,
        remote_version: Option<RemoteVersion>,
        header: CheckedHeader,
        diag: Option<(DiagnosticOp, u64, Option<u64>)>,
        now: u64,
        reply: &mut Reply,
    ) -> bool {
        s.clear_inspected_remote();
        let Some(recent) = self.recent() else {
            s.issue(AccessIssueKind::SaveFailed);
            return false;
        };
        let (v, retry_resolved_auth) =
            Self::build_checked_record(s, recent, mode, file, remote_version, header, now);
        match recent.store_entry(v.clone(), mode == Inspect::Open) {
            Ok(released) => {
                self.commit_checked_record(s, mode, v, retry_resolved_auth, diag, released, reply);
                true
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
                false
            }
        }
    }

    fn build_checked_record(
        s: &State,
        recent: &RecentVaults,
        mode: Inspect,
        file: &SourceSelection,
        remote_version: Option<RemoteVersion>,
        header: CheckedHeader,
        now: u64,
    ) -> (RecentVault, bool) {
        let CheckedHeader {
            identity,
            minor,
            kdf,
            created,
        } = header;
        let old = if mode == Inspect::Open {
            identity.as_ref().and_then(|_| {
                recent
                    .all_entries()
                    .into_iter()
                    .chain(s.access.target.clone())
                    .find(|v| v.source.kind() == file.source.kind() && v.identity == identity)
            })
        } else {
            s.access.target.clone()
        };
        let reload_changed_identity = mode == Inspect::Reload
            && identity.as_ref() != old.as_ref().and_then(|v| v.identity.as_ref());
        let retry_resolved_auth = mode == Inspect::Retry
            && old.as_ref().is_some_and(|prev| {
                prev.unavailable_reason == Some(crate::UnavailableReason::AuthExpired)
            });
        let mut v = old.unwrap_or_else(|| RecentVault {
            id: crate::recent::new_vault_id(),
            identity: None,
            key_file: None,
            source: file.source.clone(),
            remote_version: remote_version.clone(),
            display_name: None,
            file_name: None,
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
        (v, retry_resolved_auth)
    }

    #[allow(clippy::too_many_arguments)]
    fn commit_checked_record(
        &self,
        s: &mut State,
        mode: Inspect,
        v: RecentVault,
        retry_resolved_auth: bool,
        diag: Option<(DiagnosticOp, u64, Option<u64>)>,
        released: Vec<String>,
        reply: &mut Reply,
    ) {
        let saved_id = v.id.clone();
        let remote_connection_id = v.source.connection_id().map(str::to_owned);
        let is_remote_open =
            diag.is_some() && mode == Inspect::Open && remote_connection_id.is_some();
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
                .vault(Some(saved_id.clone()))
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
            if is_remote_open {
                reply.events.push(Event::RemoteVaultOpened { id: saved_id });
            }
        } else {
            let previous = s.access.target.replace(v);
            s.access.issue = None;
            if let Some(prev) = previous {
                let refs = prev
                    .source
                    .local_reference()
                    .map(str::to_owned)
                    .into_iter()
                    .collect();
                self.release_access_refs(s, refs, reply);
            }
            if retry_resolved_auth && let Some(conn_id) = remote_connection_id {
                reply.events.push(Event::RemoteReauthorized { id: conn_id });
            }
        }
        self.release_access_refs(s, released, reply);
    }

    pub(super) fn file_failure(
        &self,
        s: &mut State,
        task: &Task,
        error: OpenError,
        reply: &mut Reply,
    ) {
        s.quick
            .auto_unlock
            .disarm_with_cooldown(self.clock.monotonic_ms());
        match task {
            Task::Revoked => unreachable!("revoked requests never publish failures"),
            Task::Inspect(Inspect::Restore | Inspect::Retry | Inspect::Reload) => {
                self.mark_target_unavailable(s, unavailable_reason(error), error, reply);
            }
            Task::Inspect(_) => {
                s.clear_inspected_remote();
                s.issue(AccessIssueKind::Open(error));
            }
            Task::KeyForUnlock { .. }
                if matches!(
                    error,
                    OpenError::Io
                        | OpenError::PermissionDenied
                        | OpenError::NotFound
                        | OpenError::Read(ReadError::InvalidKeyFile)
                ) =>
            {
                s.clear_inspected_remote();
                s.issue(AccessIssueKind::KeyFile);
            }
            Task::Unlock { .. }
                if matches!(
                    error,
                    OpenError::NotFound | OpenError::PermissionDenied | OpenError::Io
                ) =>
            {
                self.mark_target_unavailable(s, unavailable_reason(error), error, reply);
            }
            Task::Unlock { quick: true, .. } | Task::KeyForUnlock { quick: true, .. }
                if error == OpenError::Read(ReadError::WrongPassword) =>
            {
                self.suspend_quick_unlock(s, reply);
            }
            Task::Unlock { .. } | Task::KeyForUnlock { .. } => {
                if error != OpenError::Read(ReadError::WrongPassword) {
                    s.clear_inspected_remote();
                }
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

    fn mark_target_unavailable(
        &self,
        s: &mut State,
        reason: crate::UnavailableReason,
        error: OpenError,
        reply: &mut Reply,
    ) {
        s.clear_inspected_remote();
        if let Some(v) = &mut s.access.target {
            v.unavailable_reason = Some(reason);
            self.mark_recent(&v.id, Some(reason), reply);
        }
        s.issue(AccessIssueKind::Open(error));
    }

    fn suspend_quick_unlock(&self, s: &mut State, reply: &mut Reply) {
        if let Some(v) = &mut s.access.target {
            s.access.suspended.insert(v.id.clone());
            if let Some(r) = self.recent()
                && let Some(mut q) = r.registration(&v.id)
            {
                q.requires_password = true;
                v.quick_unlock = Some(q.clone());
                if r.register(v, Some(q)).is_err() {
                    reply.events.push(Event::RecentSaveFailed);
                }
            }
        }
        s.issue(AccessIssueKind::RequiresPassword);
    }
}
