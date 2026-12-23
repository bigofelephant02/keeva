use super::super::super::{Core, Event as SessionEvent, Reply, State, Token, workspace};
use super::super::{Event, FileVersion, Operation, Pending, VerifiedModel};
use super::identity::{RecentIdentityOutcome, RecentIdentityPlan};
use super::verify::{PublishedRead, resolve_draft_save_outcome};
use crate::diagnostics::{
    DiagnosticEvent, DiagnosticLevel, DiagnosticOp, DiagnosticOutcome, DiagnosticStage,
    identity_fingerprint,
};

struct PublishedPersistPlan {
    observed_epoch: u64,
    cache_target: Option<crate::recent::RecentVault>,
    draft_target: Option<(String, String)>,
    recent_plan: Option<RecentIdentityPlan>,
}

struct PublishedPersistResult {
    cache_ok: bool,
    recent_outcome: Option<RecentIdentityOutcome>,
    pre_save_nav: Option<(workspace::Scope, bool)>,
}

impl Core {
    pub(in crate::session::save) fn finish_published_save_read(
        &self,
        token: Token,
        published: PublishedRead,
        release: Vec<String>,
        reply: &mut Reply,
    ) {
        let _persist_guard = self.disk_persist_guard();
        let PublishedRead {
            model,
            version,
            ciphertext,
            updated_at_ms,
        } = published;
        let Some(plan) =
            self.with(|state| self.plan_published_persist(state, token, &model, &version))
        else {
            self.with(|state| self.release_access_refs(state, release, reply));
            return;
        };
        let persisted =
            self.persist_published_off_lock(token, &plan, &version, &ciphertext, updated_at_ms);
        self.with(|state| {
            self.commit_published_save_outcome(
                state,
                token,
                plan.observed_epoch,
                model,
                version,
                persisted,
                release,
                reply,
            );
        });
    }

    fn plan_published_persist(
        &self,
        state: &State,
        token: Token,
        model: &Option<Box<VerifiedModel>>,
        version: &FileVersion,
    ) -> Option<PublishedPersistPlan> {
        let save = state.save.pending.as_ref().filter(|s| s.token == token)?;
        save.read_kind()?;
        let observed_epoch = state.epoch;
        let same_epoch_before = save.epoch == state.epoch;
        let cache_target =
            (same_epoch_before && model.is_some() && save.source.connection_id().is_some())
                .then(|| {
                    state
                        .access
                        .target
                        .as_ref()
                        .filter(|target| target.id == save.library)
                        .cloned()
                })
                .flatten();
        let draft_target = if same_epoch_before
            && model.is_some()
            && let Operation::Draft { entry, .. } = &save.operation
        {
            Some((save.session.clone(), format!("{}/{entry}", save.session)))
        } else {
            None
        };
        let recent_plan = self.plan_published_identity_write(state, save, version);
        Some(PublishedPersistPlan {
            observed_epoch,
            cache_target,
            draft_target,
            recent_plan,
        })
    }

    fn persist_published_off_lock(
        &self,
        token: Token,
        plan: &PublishedPersistPlan,
        version: &FileVersion,
        ciphertext: &[u8],
        updated_at_ms: u64,
    ) -> PublishedPersistResult {
        let cache_ok = match &plan.cache_target {
            Some(target) => self.cache_authenticated_remote_raw(
                target,
                version.remote_version.clone(),
                ciphertext,
                updated_at_ms,
            ),
            None => true,
        };
        let mut still_current = self.with(|state| {
            state.epoch == plan.observed_epoch
                && !state.access.stopped
                && state
                    .save
                    .pending
                    .as_ref()
                    .is_some_and(|s| s.token == token)
        });
        let recent_outcome = if still_current && let Some(recent_plan) = plan.recent_plan.as_ref() {
            Some(self.write_published_identity_to_recent(recent_plan))
        } else {
            None
        };
        if recent_outcome.is_some() {
            still_current = self.with(|state| {
                state.epoch == plan.observed_epoch
                    && !state.access.stopped
                    && state
                        .save
                        .pending
                        .as_ref()
                        .is_some_and(|s| s.token == token)
            });
        }
        let pre_save_nav =
            if still_current && let Some((session, entry_ref)) = plan.draft_target.as_ref() {
                Some(self.capture_pre_save_navigation(session, entry_ref))
            } else {
                None
            };
        PublishedPersistResult {
            cache_ok,
            recent_outcome,
            pre_save_nav,
        }
    }

    #[allow(clippy::too_many_arguments)]
    fn commit_published_save_outcome(
        &self,
        state: &mut State,
        token: Token,
        observed_epoch: u64,
        model: Option<Box<VerifiedModel>>,
        version: FileVersion,
        persisted: PublishedPersistResult,
        mut release: Vec<String>,
        reply: &mut Reply,
    ) {
        if let Some(save) = state.save.pending.as_ref().filter(|s| s.token == token) {
            save.collect_release_refs(&mut release);
        }
        let Some(save) = state.save.pending.take_if(|pending| pending.token == token) else {
            if let Some(outcome) = persisted.recent_outcome {
                self.release_access_refs(state, outcome.drop_refs, reply);
            }
            self.release_access_refs(state, release, reply);
            return;
        };
        if save.read_kind().is_none() {
            state.save.pending = Some(save);
            if let Some(outcome) = persisted.recent_outcome {
                self.release_access_refs(state, outcome.drop_refs, reply);
            }
            self.release_access_refs(state, release, reply);
            return;
        }
        let epoch_stable = state.epoch == observed_epoch && !state.access.stopped;
        let recent_saved = self.commit_published_identity(
            state,
            &save,
            epoch_stable,
            persisted.recent_outcome,
            reply,
        );
        let fp = identity_fingerprint(&version.identity);
        if epoch_stable && save.epoch == state.epoch {
            if !persisted.cache_ok {
                reply
                    .events
                    .push(SessionEvent::ConnectionFailed(crate::RemoteError::Storage));
            }
            self.complete_published_commit(
                state,
                save,
                model,
                version,
                recent_saved,
                persisted.pre_save_nav,
                fp,
                reply,
            );
        } else {
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::WARN,
                    DiagnosticOp::SafeSave,
                    DiagnosticStage::LateReceipt,
                    DiagnosticOutcome::Revoked,
                    save.op_id,
                )
                .vault(Some(save.library.clone()))
                .fingerprint(fp),
            );
            save.finish_verified(state, reply);
        }
        self.release_access_refs(state, release, reply);
    }

    fn capture_pre_save_navigation(
        &self,
        session: &str,
        entry_ref: &str,
    ) -> (workspace::Scope, bool) {
        let scope = self
            .workspace_start(0)
            .map(|start| start.scope)
            .unwrap_or_default();
        let was_favorite = if scope == workspace::Scope::Favorites {
            self.workspace_browse(
                session,
                workspace::Query {
                    scope: &workspace::Scope::Favorites,
                    text: "",
                    order: workspace::Order::Title,
                    descending: false,
                    selected: Some(entry_ref),
                },
            )
            .is_ok_and(|page| page.selected_matches)
        } else {
            false
        };
        (scope, was_favorite)
    }

    #[allow(clippy::too_many_arguments)]
    fn complete_published_commit(
        &self,
        state: &mut State,
        save: Pending,
        model: Option<Box<VerifiedModel>>,
        version: FileVersion,
        recent_saved: bool,
        pre_save_nav: Option<(workspace::Scope, bool)>,
        fp: Option<String>,
        reply: &mut Reply,
    ) {
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::INFO,
                DiagnosticOp::SafeSave,
                DiagnosticStage::Readback,
                DiagnosticOutcome::Succeeded,
                save.op_id,
            )
            .vault(Some(save.library.clone()))
            .fingerprint(fp),
        );
        let snapshot = model.as_ref().map(|_| state.token());
        let mut web_totp_receipt = None;
        let mut passkey_receipt = None;
        let is_import = matches!(save.operation, Operation::Import(_));
        let mut applied = false;
        if let Ok(live) = workspace::unlocked_mut(state, &save.session)
            && (!matches!(
                save.operation,
                Operation::WebTotpBind(_) | Operation::PasskeyCreate(_)
            ) || save.operation.is_current(live))
            && let Some((model, snapshot)) = model.zip(snapshot)
        {
            applied = true;
            (web_totp_receipt, passkey_receipt) = Self::apply_published_model_to_live(
                live,
                &save,
                *model,
                &version,
                snapshot,
                pre_save_nav.as_ref(),
                recent_saved,
                reply,
            );
        }
        let (pending_export, pending_vault_export, pending_import) =
            match workspace::unlocked_mut(state, &save.session) {
                Ok(live) => (
                    live.pending_export.take(),
                    live.pending_vault_export.take(),
                    live.pending_import.take(),
                ),
                Err(_) => (None, None, None),
            };
        if let Some(export) = pending_export {
            export.revoke(state, reply);
        }
        if let Some(vault_export) = pending_vault_export {
            vault_export.revoke(state, reply);
        }
        if let Some(import) = pending_import {
            let mut import_refs = Vec::new();
            import.revoke(state, &mut import_refs);
            self.release_access_refs(state, import_refs, reply);
            reply.events.push(SessionEvent::ImportChanged);
        } else if applied && is_import {
            reply.events.push(SessionEvent::ImportChanged);
        }
        if let Some(receipt) = web_totp_receipt {
            state.save.verified_web_totp = Some(receipt);
            state.save.failed_web_totp = None;
        }
        if let Some(receipt) = passkey_receipt {
            state.save.verified_passkey_create = Some(receipt);
            state.save.failed_passkey_create = None;
        }
        save.finish_verified(state, reply);
    }

    #[allow(clippy::too_many_arguments)]
    fn apply_published_model_to_live(
        live: &mut super::super::super::Unlocked,
        save: &Pending,
        model: VerifiedModel,
        version: &FileVersion,
        snapshot: Token,
        pre_save_nav: Option<&(workspace::Scope, bool)>,
        recent_saved: bool,
        reply: &mut Reply,
    ) -> (
        Option<super::super::VerifiedWebTotpSave>,
        Option<super::super::VerifiedPasskeySave>,
    ) {
        let draft_origin = if matches!(save.operation, Operation::Draft { .. }) {
            live.drafts.save_origin()
        } else {
            None
        };
        save.operation.complete(live, &save.original);
        let draft_outcome = resolve_draft_save_outcome(
            &save.operation,
            &save.session,
            &model.database,
            draft_origin,
            pre_save_nav,
        );
        let Some(event) =
            save.operation
                .event(&model.database, &save.session, draft_outcome.as_ref())
        else {
            return (None, None);
        };
        let web_totp_receipt = if let Operation::WebTotpBind(operation) = &save.operation
            && let Event::WebTotpSaved { entry, group, .. } = &event
        {
            Some(super::super::VerifiedWebTotpSave {
                bind_id: operation.bind_id.clone(),
                epoch: save.epoch,
                library: save.library.clone(),
                old_snapshot: live.snapshot,
                new_snapshot: snapshot,
                entry_id: operation.entry_id(),
                entry_ref: entry.clone(),
                group_ref: group.clone(),
            })
        } else {
            None
        };
        let passkey_receipt = if let Operation::PasskeyCreate(operation) = &save.operation
            && matches!(event, Event::PasskeyCreated { .. })
        {
            Some(super::super::VerifiedPasskeySave {
                session_id: operation.session_id.clone(),
                epoch: save.epoch,
                library: save.library.clone(),
                old_snapshot: live.snapshot,
                new_snapshot: snapshot,
                entry_id: operation.entry_id(),
                credential_id_b64: operation.record.credential_id_b64.clone(),
            })
        } else {
            None
        };
        save.operation.update_history(
            &mut live.structure_history,
            &live.database,
            &model.database,
            &save.original,
            version,
        );
        live.database = model.database;
        live.remember_history_limits();
        live.draft_auth = model.draft_auth;
        live.digest = model.digest;
        live.key_file = model.key_file;
        live.snapshot = snapshot;
        live.browse_index = None;
        live.structure_command = None;
        live.settings_preview = None;
        live.totp_setup = None;
        reply.events.push(SessionEvent::Save(event));
        if !recent_saved {
            reply
                .events
                .push(SessionEvent::Save(Event::RecentSaveFailed));
        }
        (web_totp_receipt, passkey_receipt)
    }
}
