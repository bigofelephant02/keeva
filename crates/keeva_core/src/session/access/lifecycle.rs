use super::*;

impl Core {
    pub fn start(&self, path: PathBuf) -> Reply {
        let mut reply = self.track_access(|| self.start_inner(path));
        if let Some(data) = self.local_data.get() {
            reply.append(self.autofill_start(&data.directory));
        }
        reply
    }

    pub fn start_access_in_support_dir(&self, support_dir: PathBuf) -> Reply {
        self.start(app_data_dir_from_support(&support_dir))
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
            s.quick.auto_unlock.on_start();
            if recent_corrupt {
                self.record_recent_corrupt_on_start(s);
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
                        || s.connections.dropbox_app_key.is_some()
                })
            {
                self.begin_startup_restore(s, v, &mut reply);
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

    fn record_recent_corrupt_on_start(&self, s: &mut State) {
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

    fn begin_startup_restore(&self, s: &mut State, v: RecentVault, reply: &mut Reply) {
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
        let background_restore =
            v.source.connection_id().is_some() && v.unavailable_reason.is_none();
        self.select(s, v, reply);
        let mut job = Job::new(
            s.epoch,
            op_id,
            vault_id,
            None,
            Task::Inspect(Inspect::Restore),
        );
        job.background_restore = background_restore;
        s.begin(self, job, file, reply);
    }

    pub fn shutdown(&self) -> Reply {
        self.track_access(|| self.autofill_shutdown(|| self.shutdown_inner()))
    }

    fn shutdown_inner(&self) -> Reply {
        self.with(|s| {
            let mut reply = Reply::default();
            let vault_id = s.access.target.as_ref().map(|v| v.id.clone());
            s.access.stopped = true;
            s.quick.auto_unlock.disarm();
            if let Some(token) = s.access.capability_query.take() {
                s.tokens.remove(token);
            }
            if let Some(token) = s.quick.sweep.take() {
                s.tokens.remove(token);
            }
            s.quick.startup_unverified.clear();
            if let Some(export) = s.exports.pending_diagnostic.take() {
                export.revoke(s, &mut reply);
            }
            self.lock_state(s, &mut reply, LockReason::Manual);
            s.close.pending = None;
            s.close.termination.reset();
            let refs = self.take_selection(s);
            s.clear_inspected_remote();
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
}

impl Core {
    pub(in crate::session) fn begin_remote_open(&self, selection: SourceSelection) -> Reply {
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

    pub(in crate::session) fn leave_offline_selection(&self, state: &mut State) {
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

    pub(in crate::session) fn cancel_quick_file(&self, state: &mut State, reply: &mut Reply) {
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

    pub(in crate::session) fn begin_reload(
        &self,
        state: &mut State,
        file: SourceSelection,
        reply: &mut Reply,
    ) {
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

    pub(in crate::session) fn begin_unlock(
        &self,
        state: &mut State,
        target: &RecentVault,
        digest: Zeroizing<[u8; 32]>,
        quick: bool,
        op_id: u64,
        reply: &mut Reply,
    ) {
        state.clear_inspected_remote();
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
}
