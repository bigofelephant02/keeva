//! Settings projection, persistence, and runtime policy updates on `Core`.
use super::*;

impl Core {
    fn stored_settings(&self) -> Option<&crate::AppSettings> {
        self.local_data.get().map(|local| &local.settings)
    }

    pub fn settings(&self) -> crate::SettingsSnapshot {
        self.stored_settings()
            .map(crate::AppSettings::snapshot)
            .unwrap_or_default()
    }

    /// Aggregate Core-owned settings values and enablement flags.
    pub fn settings_projection(&self) -> SettingsProjection {
        let snapshot = self.settings();
        let has_builtin_dropbox_app_key = self.has_builtin_dropbox_app_key();
        let custom_dropbox_app_key = snapshot.custom_dropbox_app_key().map(str::to_owned);
        let initialized = self.local_data.get().is_some();
        self.with(|state| {
            let dropbox_enabled = state.connections.dropbox_app_key.is_some();
            let dropbox_app_key_block_reason = if !initialized || state.access.stopped {
                Some(DropboxAppKeyBlockReason::Unavailable)
            } else if state.has_unlocked_dropbox_vault() {
                Some(DropboxAppKeyBlockReason::ActiveDropboxVault)
            } else {
                None
            };
            let can_change_dropbox_app_key = dropbox_app_key_block_reason.is_none();
            let can_reset_dropbox_app_key =
                can_change_dropbox_app_key && custom_dropbox_app_key.is_some();
            let target = state.access.target.as_ref();
            let quick_unlock_configured = target.is_some_and(|v| {
                !state.access.invalidated.contains(&v.id)
                    && self.recent().and_then(|r| r.registration(&v.id)).is_some()
            });
            let can_toggle_quick_unlock = !state.access.stopped
                && (quick_unlock_configured
                    || (state.unlocked.is_some()
                        && state.quick.pending.is_none()
                        && state.access.biometric.is_some()
                        && target.is_some_and(|v| v.identity.is_some())));
            SettingsProjection {
                color_style: snapshot.color_style,
                appearance_mode: snapshot.appearance_mode,
                surface_material: snapshot.surface_material,
                icon_pack: snapshot.icon_pack,
                unlock_landing: snapshot.unlock_landing,
                idle_timeout: snapshot.idle_timeout,
                lock_on_screen_sleep: snapshot.lock_on_screen_sleep,
                clipboard_timeout: snapshot.clipboard_timeout,
                diagnostic_logging_enabled: snapshot.diagnostic_logging_enabled,
                dropbox_enabled,
                has_builtin_dropbox_app_key,
                custom_dropbox_app_key,
                can_change_dropbox_app_key,
                dropbox_app_key_block_reason,
                can_reset_dropbox_app_key,
                quick_unlock_configured,
                can_toggle_quick_unlock,
            }
        })
    }

    /// Return the effective Dropbox application key (custom override or built-in default).
    #[cfg(test)]
    pub fn active_dropbox_app_key(&self) -> Option<String> {
        self.with(|state| state.connections.dropbox_app_key.clone())
    }

    pub fn has_builtin_dropbox_app_key(&self) -> bool {
        self.builtin_dropbox_app_key.is_some()
    }

    pub fn custom_dropbox_app_key(&self) -> Option<String> {
        self.settings().custom_dropbox_app_key().map(str::to_owned)
    }

    pub fn is_dropbox_enabled(&self) -> bool {
        self.with(|state| state.connections.dropbox_app_key.is_some())
    }

    pub fn has_unlocked_dropbox_vault(&self) -> bool {
        self.with(State::has_unlocked_dropbox_vault)
    }

    /// Persist custom Dropbox key override first, then revoke in-flight Dropbox work if effective key changed.
    pub fn set_custom_dropbox_app_key(
        &self,
        app_key: Option<&str>,
    ) -> Result<Reply, crate::settings::DropboxSupportError> {
        use crate::settings::DropboxSupportError;
        let op_id = self.diagnostics.next_op_id();
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::INFO,
                DiagnosticOp::SettingsSave,
                DiagnosticStage::Request,
                DiagnosticOutcome::Started,
                op_id,
            )
            .reason(Some(DiagnosticReason::SettingDropbox)),
        );
        let builtin = self.builtin_dropbox_app_key.as_deref();
        let result = self
            .stored_settings()
            .ok_or(DropboxSupportError::Storage)
            .and_then(|settings| {
                settings.update_guarded(
                    || self.state.lock().unwrap_or_else(|error| error.into_inner()),
                    |next, state| Self::validate_custom_dropbox_key(app_key, builtin, next, state),
                    |next, state| self.apply_custom_dropbox_key(builtin, next, state),
                )
            });
        self.record_dropbox_key_result(op_id, result.is_ok());
        result
    }

    fn validate_custom_dropbox_key(
        app_key: Option<&str>,
        builtin: Option<&str>,
        next: &mut crate::SettingsSnapshot,
        state: &mut State,
    ) -> Result<(), crate::settings::DropboxSupportError> {
        use crate::settings::DropboxSupportError;
        if state.access.stopped {
            return Err(DropboxSupportError::Storage);
        }
        if app_key.is_some_and(|raw| raw.chars().any(char::is_control) || raw.trim().len() > 256) {
            return Err(DropboxSupportError::InvalidAppKey);
        }
        let custom = app_key.map(str::trim).filter(|k| !k.is_empty());
        let next_effective = custom.or(builtin);
        if next_effective != state.connections.dropbox_app_key.as_deref()
            && state.has_unlocked_dropbox_vault()
        {
            return Err(DropboxSupportError::ActiveDropboxVault);
        }
        next.dropbox_app_key = custom.map(str::to_owned);
        Ok(())
    }

    fn apply_custom_dropbox_key(
        &self,
        builtin: Option<&str>,
        next: &crate::SettingsSnapshot,
        state: &mut State,
    ) -> Reply {
        let next_effective = next.effective_dropbox_app_key(builtin).map(str::to_owned);
        let effective_changed = next_effective != state.connections.dropbox_app_key;
        state.connections.dropbox_app_key = next_effective;
        let mut reply = Reply::default();
        if effective_changed {
            self.revoke_disabled_dropbox_work(state, &mut reply);
            reply.events.push(Event::RemoteBrowseChanged);
        }
        reply
            .events
            .extend([Event::AccessChanged, Event::ConnectionsChanged]);
        reply
    }

    fn revoke_disabled_dropbox_work(&self, state: &mut State, reply: &mut Reply) {
        let connection_ids: Vec<_> = self
            .connections()
            .map(ConnectionsStore::list)
            .unwrap_or_default()
            .into_iter()
            .filter(|record| record.kind == ConnectionKind::Dropbox)
            .map(|record| record.connection_id)
            .collect();
        let mut refs = state.revoke_disabled_dropbox_creation(&connection_ids, reply);
        refs.extend(self.clear_disabled_dropbox_access(state));
        for token in state
            .connections
            .remote
            .disable_dropbox(&connection_ids, &mut state.tokens)
        {
            state.connections.active_http_tasks.remove(&token);
        }
        if let Some(token) = state
            .connections
            .dropbox_auth
            .revoke_disabled(&mut state.tokens)
        {
            state.connections.active_http_tasks.remove(&token);
        }
        if state
            .connections
            .pending
            .as_ref()
            .is_some_and(|pending| pending.record.kind == ConnectionKind::Dropbox)
        {
            state.revoke_connection();
        }
        self.release_access_refs(state, refs, reply);
    }

    fn record_dropbox_key_result(&self, op_id: u64, ok: bool) {
        let (level, outcome) = if ok {
            (DiagnosticLevel::INFO, DiagnosticOutcome::Succeeded)
        } else {
            (DiagnosticLevel::ERROR, DiagnosticOutcome::Failed)
        };
        for stage in [DiagnosticStage::OsOutcome, DiagnosticStage::RustDecision] {
            self.diagnostics.record(
                DiagnosticEvent::new(level, DiagnosticOp::SettingsSave, stage, outcome, op_id)
                    .reason(Some(DiagnosticReason::SettingDropbox)),
            );
        }
    }

    /// 修改配色风格并保存；未初始化或保存失败时返回 false。
    pub fn set_color_style(&self, style: crate::ColorStyle) -> bool {
        self.update_settings_logged(DiagnosticReason::SettingColorStyle, |s| {
            s.color_style = style
        })
    }

    pub fn set_appearance_mode(&self, mode: crate::AppearanceMode) -> bool {
        self.update_settings_logged(DiagnosticReason::SettingAppearanceMode, |s| {
            s.appearance_mode = mode
        })
    }

    pub fn set_surface_material(&self, material: crate::SurfaceMaterial) -> bool {
        self.update_settings_logged(DiagnosticReason::SettingSurfaceMaterial, |s| {
            s.surface_material = material
        })
    }

    pub fn set_icon_pack(&self, pack: crate::IconPack) -> bool {
        self.update_settings_logged(DiagnosticReason::SettingIconPack, |s| s.icon_pack = pack)
    }

    pub fn set_unlock_landing(&self, landing: crate::UnlockLanding) -> bool {
        self.update_settings_logged(DiagnosticReason::SettingUnlockLanding, |s| {
            s.unlock_landing = landing
        })
    }

    pub fn set_idle_timeout(&self, timeout: crate::IdleTimeout) -> bool {
        self.update_settings_then_logged(
            DiagnosticReason::SettingIdleTimeout,
            |s| s.idle_timeout = timeout,
            || self.with(|state| state.change_idle_timeout(timeout)),
        )
    }

    pub fn set_lock_on_screen_sleep(&self, enabled: bool) -> bool {
        self.update_settings_then_logged(
            DiagnosticReason::SettingLockOnScreenSleep,
            |s| s.lock_on_screen_sleep = enabled,
            || self.set_lock_on_system(enabled),
        )
    }

    pub fn set_clipboard_timeout(&self, timeout: crate::ClipboardTimeout) -> bool {
        self.update_settings_then_logged(
            DiagnosticReason::SettingClipboardTimeout,
            |s| s.clipboard_timeout = timeout,
            || self.with(|state| state.change_clipboard_timeout(timeout)),
        )
    }

    fn update_settings_logged(
        &self,
        setting: DiagnosticReason,
        change: impl FnOnce(&mut crate::SettingsSnapshot),
    ) -> bool {
        self.update_settings_then_logged(setting, change, || {})
    }

    // 保存时不获取会话锁。提交后按设置锁 → 会话锁的顺序发布运行设置。
    pub(super) fn update_settings_then(
        &self,
        change: impl FnOnce(&mut crate::SettingsSnapshot),
        after_commit: impl FnOnce(),
    ) -> bool {
        self.stored_settings()
            .is_some_and(|s| s.update_then(change, after_commit).is_ok())
    }

    fn update_settings_then_logged(
        &self,
        setting: DiagnosticReason,
        change: impl FnOnce(&mut crate::SettingsSnapshot),
        after_commit: impl FnOnce(),
    ) -> bool {
        let op_id = self.diagnostics.next_op_id();
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::INFO,
                DiagnosticOp::SettingsSave,
                DiagnosticStage::Request,
                DiagnosticOutcome::Started,
                op_id,
            )
            .reason(Some(setting)),
        );
        let ok = self.update_settings_then(change, after_commit);
        if ok {
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::SettingsSave,
                    DiagnosticStage::OsOutcome,
                    DiagnosticOutcome::Succeeded,
                    op_id,
                )
                .reason(Some(setting)),
            );
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::SettingsSave,
                    DiagnosticStage::RustDecision,
                    DiagnosticOutcome::Succeeded,
                    op_id,
                )
                .reason(Some(setting)),
            );
        } else {
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::ERROR,
                    DiagnosticOp::SettingsSave,
                    DiagnosticStage::OsOutcome,
                    DiagnosticOutcome::Failed,
                    op_id,
                )
                .reason(Some(setting)),
            );
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::ERROR,
                    DiagnosticOp::SettingsSave,
                    DiagnosticStage::RustDecision,
                    DiagnosticOutcome::Failed,
                    op_id,
                )
                .reason(Some(DiagnosticReason::Io)),
            );
        }
        ok
    }

    /// 运行设置变更后，向会话宿主发布重算后的最早唤醒时间。
    /// 延长时长只影响下一次活动或复制，已有期限不能向后推迟。
    pub fn reschedule_settings_timers(&self) -> Reply {
        self.with(|s| Reply {
            http_tasks: Vec::new(),
            effects: s.wake().into_iter().collect(),
            events: vec![],
        })
    }
}
