//! Host system events, system autofill entry points, close coordination, and session lock/activity.
use super::*;

const fn lock_diagnostic_reason(reason: LockReason) -> DiagnosticReason {
    match reason {
        LockReason::Manual => DiagnosticReason::LockManual,
        LockReason::Idle => DiagnosticReason::LockIdle,
        LockReason::ScreenLocked => DiagnosticReason::LockScreenLocked,
        LockReason::Sleep => DiagnosticReason::LockSleep,
        LockReason::Switched => DiagnosticReason::LockSwitched,
    }
}

impl State {
    pub(super) fn lock(&mut self, reply: &mut Reply, reason: LockReason) -> Vec<String> {
        self.epoch += 1;
        self.connections.active_http_tasks.clear();
        self.connections.remote.revoke(&mut self.tokens);
        self.connections.dropbox_auth.revoke(&mut self.tokens);
        self.autofill_unlock = Default::default();
        self.system_fill.clear();
        self.passkey_session.clear();
        self.save.verified_passkey_create = None;
        self.save.failed_passkey_create = None;
        self.menus.clear();
        let had_standalone_candidate = self.standalone_generator.take().is_some();
        let vault_id = self.access.target.as_ref().map(|v| v.id.clone());
        let lock_reason = lock_diagnostic_reason(reason);
        let lock_op_id = self.record_lock_start(
            vault_id.clone(),
            reason != LockReason::Switched,
            lock_reason,
        );
        self.revoke_access();
        self.clear_inspected_remote();
        let mut refs = self.revoke_creation(reply);
        self.save.block = None;
        self.revoke_quick();
        self.revoke_connection();
        let unlocked = self.unlocked.take();
        let was_unlocked = unlocked.is_some();
        if let Some(unlocked) = unlocked {
            self.cleanup_unlocked_on_lock(unlocked, reply, &mut refs);
        }
        self.revoke_save(reply);
        self.timers.pending_timeout_notice = None;
        self.retire_clip(lock_reason, &mut reply.effects);
        self.quick.auto_unlock.on_locked(reason);
        if had_standalone_candidate
            || was_unlocked
            || (reason != LockReason::Switched && self.access.target.is_some())
        {
            reply.events.push(Event::Locked(reason));
        }
        self.record_lock_allowed(lock_op_id, vault_id, lock_reason);
        refs
    }

    fn record_lock_start(
        &self,
        vault_id: Option<String>,
        allow_locked_target: bool,
        lock_reason: DiagnosticReason,
    ) -> Option<u64> {
        if !(self.unlocked.is_some() || (allow_locked_target && vault_id.is_some())) {
            return None;
        }
        let op_id = self.diagnostics.next_op_id();
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::INFO,
                DiagnosticOp::Lock,
                DiagnosticStage::Request,
                DiagnosticOutcome::Started,
                op_id,
            )
            .vault(vault_id)
            .reason(Some(lock_reason)),
        );
        Some(op_id)
    }

    fn cleanup_unlocked_on_lock(
        &mut self,
        mut unlocked: Unlocked,
        reply: &mut Reply,
        refs: &mut Vec<String>,
    ) {
        if let Some(picker) = unlocked.draft_picker.take() {
            if let Some(token) = picker.receipt_token() {
                self.tokens.remove(token);
            }
            refs.extend(picker.cleanup());
        }
        if let Some(setup) = unlocked.totp_setup.take() {
            if let Some(token) = setup.receipt_token() {
                self.tokens.remove(token);
            }
            refs.extend(setup.cleanup());
        }
        if let Some(url) = unlocked.pending_url.take() {
            self.tokens.remove(url.token);
        }
        if let Some(export) = unlocked.pending_export.take() {
            export.revoke(self, reply);
        }
        if let Some(import) = unlocked.pending_import.take() {
            import.revoke(self, refs);
        }
        if let Some(vault_export) = unlocked.pending_vault_export.take() {
            vault_export.revoke(self, reply);
        }
        refs.extend(unlocked.credential_picker.cleanup(
            reply,
            &mut self.files.retired_new_writes,
            &mut self.tokens,
        ));
    }

    fn record_lock_allowed(
        &self,
        lock_op_id: Option<u64>,
        vault_id: Option<String>,
        lock_reason: DiagnosticReason,
    ) {
        if let Some(op_id) = lock_op_id {
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::Lock,
                    DiagnosticStage::FinalAllow,
                    DiagnosticOutcome::Allowed,
                    op_id,
                )
                .vault(vault_id)
                .reason(Some(lock_reason)),
            );
        }
    }
}

impl Core {
    /// 设置锁屏、睡眠时是否锁定。
    pub fn set_lock_on_system(&self, enabled: bool) {
        self.with(|s| s.timers.lock_on_system = enabled);
    }

    /// 平台上报系统事件。锁屏、睡眠按设置锁定；激活与失活不改变会话。
    pub fn system_event(&self, event: SystemEvent) -> Reply {
        self.track_access(|| {
            let mut reply = self.system_event_inner(event);
            if matches!(event, SystemEvent::DidWake | SystemEvent::AppActivated) {
                reply.effects.extend(self.with(|state| state.wake()));
                reply.append(self.autofill_wake());
            }
            reply
        })
    }

    pub fn system_autofill_query(
        &self,
        query: &crate::SystemFillQuery,
        now_ms: u64,
    ) -> crate::SystemFillQueryResult {
        self.with(|s| {
            let vault = autofill_connection::vault_parts(&s.access, s.unlocked.as_ref(), s.epoch);
            s.system_fill.query(query, vault, now_ms)
        })
    }

    pub fn system_autofill_confirm_candidate(
        &self,
        entry_token: &str,
        now_ms: u64,
    ) -> Result<String, crate::SystemFillReleaseError> {
        self.with(|s| {
            let vault = autofill_connection::vault_parts(&s.access, s.unlocked.as_ref(), s.epoch);
            s.system_fill.confirm_candidate(entry_token, vault, now_ms)
        })
    }

    pub fn system_autofill_release_with_confirmation(
        &self,
        entry_token: &str,
        confirmation_token: Option<&str>,
        now_ms: u64,
    ) -> Result<crate::SystemFillConfirmedRelease, crate::SystemFillReleaseError> {
        self.with(|s| {
            let vault = autofill_connection::vault_parts(&s.access, s.unlocked.as_ref(), s.epoch);
            s.system_fill
                .release_with_confirmation(entry_token, confirmation_token, vault, now_ms)
        })
    }

    pub fn system_autofill_clear(&self) {
        self.with(|s| s.system_fill.clear());
    }

    fn system_event_inner(&self, event: SystemEvent) -> Reply {
        self.with(|s| {
            let mut reply = Reply::default();
            if matches!(event, SystemEvent::AppActivated | SystemEvent::DidWake) && s.access.started
            {
                s.refresh_capability(&mut reply);
            }
            let locks = matches!(event, SystemEvent::ScreenLocked | SystemEvent::WillSleep);
            if locks && s.timers.lock_on_system {
                let reason = match event {
                    SystemEvent::WillSleep => LockReason::Sleep,
                    _ => LockReason::ScreenLocked,
                };
                self.lock_state(s, &mut reply, reason);
            }
            reply
        })
    }

    #[cfg(test)]
    pub fn configure(&self, idle_ms: u64, clipboard_ms: u64) {
        self.with(|s| {
            s.timers.idle_ms = idle_ms.max(1);
            s.timers.clipboard_ms = clipboard_ms.max(1);
        });
    }

    pub fn begin_close_coordination(
        &self,
        kind: close::CloseCoordinationKind,
        open_secondary_ids: Vec<String>,
    ) -> close::CloseCoordinationStep {
        self.with(|state| {
            if state.access.stopped {
                return close::CloseCoordinationStep::NoOp;
            }
            state.quick.auto_unlock.disarm();
            let now_ms = self.clock.monotonic_ms();
            state
                .close
                .termination
                .begin_close_coordination(kind, open_secondary_ids, now_ms)
        })
    }

    pub fn advance_close_coordination(
        &self,
        request_id: &str,
        approved: bool,
    ) -> close::CloseCoordinationStep {
        self.with(|state| {
            if state.access.stopped {
                return close::CloseCoordinationStep::NoOp;
            }
            let now_ms = self.clock.monotonic_ms();
            let (step, aborted) = state
                .close
                .termination
                .advance_with_status(request_id, approved, now_ms);
            state.quick.auto_unlock.disarm();
            if aborted {
                close::cancel_pending_close_for_request(self, state, request_id);
            }
            step
        })
    }

    pub fn timeout_close_coordination(&self, request_id: &str) -> close::CloseCoordinationStep {
        self.with(|state| {
            if state.access.stopped {
                return close::CloseCoordinationStep::NoOp;
            }
            let now_ms = self.clock.monotonic_ms();
            let (step, revoked) = state
                .close
                .termination
                .timeout_with_status(request_id, now_ms);
            if revoked {
                close::cancel_pending_close_for_request(self, state, request_id);
            }
            step
        })
    }

    /// 手动锁定：清空秘密，epoch 加 1，在途结果作废。
    pub fn lock(&self) -> Reply {
        self.track_access(|| self.lock_inner())
    }

    pub(super) fn lock_state(&self, state: &mut State, reply: &mut Reply, reason: LockReason) {
        let refs = state.lock(reply, reason);
        self.leave_offline_selection(state);
        if !refs.is_empty() {
            self.release_access_refs(state, refs, reply);
        }
    }

    fn lock_inner(&self) -> Reply {
        self.with(|s| {
            let mut reply = Reply::default();
            self.lock_state(s, &mut reply, LockReason::Manual);
            reply
        })
    }

    /// 只有未到期的会话可以延后空闲截止时间。
    pub fn activity(&self, now_ms: u64) -> Reply {
        let (mut reply, expired) = self.with(|s| {
            let mut reply = Reply::default();
            let expired = s.unlocked.as_ref().is_some_and(|u| now_ms >= u.lock_at_ms);
            if expired {
                self.lock_state(s, &mut reply, LockReason::Idle);
            } else if let Some(u) = s.unlocked.as_mut() {
                u.last_activity_ms = now_ms;
                u.lock_at_ms = now_ms.saturating_add(s.timers.idle_ms);
            }
            reply.effects.extend(s.wake());
            (reply, expired)
        });
        if expired {
            self.autofill_session_changed(&mut reply);
        }
        reply
    }
}
