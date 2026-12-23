use super::*;

struct UnlockRecentPlan {
    entry_to_store: RecentVault,
    updated_target: RecentVault,
    old_key_file: Option<FileSelection>,
}

type StoredUnlockRecent = (
    std::io::Result<Vec<String>>,
    RecentVault,
    Option<FileSelection>,
);

struct UnlockPersistPlan {
    before: AccessView,
    cache_target: Option<RecentVault>,
    recent_plan: Option<UnlockRecentPlan>,
    workspace_id: String,
    snapshot: Token,
}

fn normalized_database_name(raw: Option<&str>) -> Option<String> {
    raw.map(str::trim)
        .filter(|name| !name.is_empty())
        .map(str::to_owned)
}

fn source_is_enabled(s: &State, selected: &SourceSelection) -> bool {
    selected.source.kind() != crate::remote::VaultSourceKind::Dropbox
        || s.connections.dropbox_app_key.is_some()
}

impl Core {
    pub(super) fn finish_unlock_read(
        &self,
        token: Token,
        job: Job,
        selected: SourceSelection,
        unlocked: AuthenticatedRead,
        now_ms: u64,
        reply: &mut Reply,
    ) {
        let _persist_guard = self.disk_persist_guard();
        let selected_local_refs: Vec<String> = selected
            .source
            .local_reference()
            .map(str::to_owned)
            .into_iter()
            .collect();
        let planned = self.with(|s| {
            self.plan_unlock_persist(
                s,
                token,
                &job,
                &selected,
                &unlocked,
                &selected_local_refs,
                reply,
            )
        });
        let Some(plan) = planned else {
            return;
        };
        let cache_ok = match plan.cache_target {
            Some(target) => self.cache_authenticated_remote_raw(
                &target,
                unlocked.remote_version.clone(),
                &unlocked.ciphertext,
                now_ms,
            ),
            None => true,
        };
        let recent_outcome = plan.recent_plan.and_then(|recent_plan| {
            let still_current = self.with(|s| {
                s.access.reading.contains_key(&token)
                    && source_is_enabled(s, &selected)
                    && s.epoch == job.epoch
                    && !s.access.stopped
            });
            if !still_current {
                return None;
            }
            #[cfg(test)]
            super::notify_disk_persist(super::DiskPersistHookPoint::RecentStoreEntry, self);
            self.recent().map(|r| {
                (
                    r.store_entry(recent_plan.entry_to_store, false),
                    recent_plan.updated_target,
                    recent_plan.old_key_file,
                )
            })
        });
        let browse_index =
            workspace::BrowseIndex::build(plan.snapshot, &plan.workspace_id, &unlocked.database);
        let settings = self.settings();
        let initial_scope = match settings.unlock_landing {
            crate::UnlockLanding::All => workspace::Scope::All,
            crate::UnlockLanding::Totp => workspace::Scope::Totp,
            crate::UnlockLanding::LastSection => match settings.last_stable_section {
                crate::StableSection::All => workspace::Scope::All,
                crate::StableSection::Favorites => workspace::Scope::Favorites,
                crate::StableSection::Totp => workspace::Scope::Totp,
            },
        };
        self.with(|s| {
            self.commit_unlock_read(
                s,
                token,
                job,
                &selected,
                unlocked,
                now_ms,
                plan.before,
                plan.workspace_id,
                plan.snapshot,
                browse_index,
                initial_scope,
                cache_ok,
                recent_outcome,
                selected_local_refs,
                reply,
            );
        });
    }

    #[allow(clippy::too_many_arguments)]
    fn plan_unlock_persist(
        &self,
        s: &mut State,
        token: Token,
        job: &Job,
        selected: &SourceSelection,
        unlocked: &AuthenticatedRead,
        selected_local_refs: &[String],
        reply: &mut Reply,
    ) -> Option<UnlockPersistPlan> {
        let before = self.project_access(s);
        let active = s.access.reading.contains_key(&token);
        if !(active && source_is_enabled(s, selected) && s.epoch == job.epoch && !s.access.stopped)
        {
            s.access.reading.remove(&token);
            self.record_late_unlock_receipt(job);
            self.release_access_refs(s, selected_local_refs.to_vec(), reply);
            if reply.events.is_empty() && before != self.project_access(s) {
                reply.events.push(Event::AccessChanged);
            }
            return None;
        }
        let cache_target = (unlocked.mode == SourceMode::Online)
            .then(|| {
                s.access
                    .target
                    .as_ref()
                    .filter(|target| target.source.connection_id().is_some())
                    .cloned()
            })
            .flatten();
        let recent_plan = self.plan_unlock_recent_write(
            s,
            unlocked.quick,
            unlocked.mode,
            unlocked.writable,
            unlocked.remote_version.clone(),
            unlocked.database.meta.database_name.as_deref(),
        );
        Some(UnlockPersistPlan {
            before,
            cache_target,
            recent_plan,
            workspace_id: uuid::Uuid::new_v4().to_string(),
            snapshot: s.token(),
        })
    }

    #[allow(clippy::too_many_arguments)]
    fn commit_unlock_read(
        &self,
        s: &mut State,
        token: Token,
        job: Job,
        selected: &SourceSelection,
        unlocked: AuthenticatedRead,
        now_ms: u64,
        before: AccessView,
        workspace_id: String,
        snapshot: Token,
        browse_index: workspace::BrowseIndex,
        initial_scope: workspace::Scope,
        cache_ok: bool,
        recent_outcome: Option<StoredUnlockRecent>,
        selected_local_refs: Vec<String>,
        reply: &mut Reply,
    ) {
        let active = s.access.reading.remove(&token).is_some();
        if !(active && source_is_enabled(s, selected) && s.epoch == job.epoch && !s.access.stopped)
        {
            self.record_late_unlock_receipt(&job);
            let mut refs = selected_local_refs;
            if let Some((Ok(released), _, _)) = recent_outcome {
                refs.extend(released);
            }
            self.release_access_refs(s, refs, reply);
            if reply.events.is_empty() && before != self.project_access(s) {
                reply.events.push(Event::AccessChanged);
            }
            return;
        }
        if !cache_ok {
            reply
                .events
                .push(Event::ConnectionFailed(RemoteError::Storage));
        }
        self.publish_unlock(
            s,
            unlocked,
            workspace_id,
            snapshot,
            browse_index,
            initial_scope,
            job.op,
            job.op_id,
            job.related_op_id,
            now_ms,
            recent_outcome,
            reply,
        );
        self.release_access_refs(s, selected_local_refs, reply);
        if reply.events.is_empty() && before != self.project_access(s) {
            reply.events.push(Event::AccessChanged);
        }
    }

    fn record_late_unlock_receipt(&self, job: &Job) {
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

    fn plan_unlock_recent_write(
        &self,
        s: &State,
        quick: bool,
        mode: SourceMode,
        writable: Option<bool>,
        remote_version: Option<RemoteVersion>,
        database_name: Option<&str>,
    ) -> Option<UnlockRecentPlan> {
        let mut v = s.access.target.clone()?;
        let r = self.recent()?;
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
        let display_name = normalized_database_name(database_name);
        if old == v.key_file
            && read_only == v.read_only
            && remote_version == v.remote_version
            && display_name == v.display_name
        {
            return None;
        }
        v.display_name = display_name;
        v.remote_version = remote_version;
        v.read_only = read_only;
        Some(UnlockRecentPlan {
            entry_to_store: stored_selection(s, r, v.clone()),
            updated_target: v,
            old_key_file: old,
        })
    }

    #[allow(clippy::too_many_arguments)]
    fn publish_unlock(
        &self,
        s: &mut State,
        unlocked: AuthenticatedRead,
        workspace_id: String,
        snapshot: Token,
        browse_index: workspace::BrowseIndex,
        initial_scope: workspace::Scope,
        op: DiagnosticOp,
        op_id: u64,
        related_op_id: Option<u64>,
        now: u64,
        recent_outcome: Option<StoredUnlockRecent>,
        reply: &mut Reply,
    ) {
        s.clear_inspected_remote();
        let quick = unlocked.quick;
        let mode = unlocked.mode;
        let writable = unlocked.writable;
        let vault_id = s.access.target.as_ref().map(|v| v.id.clone());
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
        let mut live = Self::build_unlocked_session(
            s,
            unlocked,
            workspace_id,
            snapshot,
            browse_index,
            initial_scope,
            now,
        );
        live.remember_history_limits();
        s.unlocked = Some(live);
        s.quick.auto_unlock.on_unlocked();
        s.access.issue = None;
        reply.events.push(Event::Unlocked);
        reply.effects.extend(s.wake());
        self.apply_unlock_recent_and_enrollment(s, quick, mode, recent_outcome, reply);
    }

    fn build_unlocked_session(
        s: &mut State,
        unlocked: AuthenticatedRead,
        workspace: String,
        snapshot: Token,
        browse_index: workspace::BrowseIndex,
        active_scope: workspace::Scope,
        now: u64,
    ) -> Unlocked {
        Unlocked {
            workspace,
            generator: None,
            draft_auth: unlocked.draft_auth,
            source_mode: unlocked.mode,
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
            pending_import: None,
            pending_vault_export: None,
            browse_index: Some(browse_index),
            active_scope,
            snapshot,
            database: *unlocked.database,
            digest: unlocked.digest,
            key_file: unlocked.key_file,
            last_activity_ms: now,
            lock_at_ms: now.saturating_add(s.timers.idle_ms),
        }
    }

    fn apply_unlock_recent_and_enrollment(
        &self,
        s: &mut State,
        quick: bool,
        mode: SourceMode,
        recent_outcome: Option<StoredUnlockRecent>,
        reply: &mut Reply,
    ) {
        let Some(mut v) = s.access.target.clone() else {
            return;
        };
        let Some(r) = self.recent() else { return };
        v.quick_unlock = r.registration(&v.id);
        if let Some((store_res, mut updated_v, old)) = recent_outcome {
            match store_res {
                Ok(released) => {
                    updated_v.quick_unlock = r.registration(&updated_v.id);
                    s.access.target = Some(updated_v.clone());
                    v = updated_v;
                    if let Some(old) = old {
                        self.release_access_refs(s, vec![old.reference], reply);
                    }
                    self.release_access_refs(s, released, reply);
                }
                Err(_) => {
                    s.issue(AccessIssueKind::SaveFailed);
                    return;
                }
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
