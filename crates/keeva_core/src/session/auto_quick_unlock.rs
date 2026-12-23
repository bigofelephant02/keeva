//! Auto quick unlock trigger policy and state machine owned by Core.
use super::*;

/// Suppresses OS focus churn (e.g. closing a system biometric sheet) from re-triggering.
pub const AUTO_QUICK_POST_BUSY_COOLDOWN_MS: u64 = 800;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum WindowVisibility {
    #[default]
    Foreground,
    Inactive,
    Hidden,
    Detached,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub(in crate::session) enum AutoQuickArm {
    #[default]
    Disarmed,
    /// Locked while foreground due to screen lock or sleep; arm on next foreground return.
    AwaitingResume,
    /// Eligible to fire once presentation facts permit and cooldown/close suppression clear.
    Armed,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct UnlockPresentation {
    pub intro_done: bool,
    pub page_unobstructed: bool,
    pub has_password_draft: bool,
}

#[derive(Default)]
pub(in crate::session) struct AutoQuickUnlockState {
    pub(in crate::session) arm: AutoQuickArm,
    pub(in crate::session) visibility: WindowVisibility,
    pub(in crate::session) suppress_until_ms: Option<u64>,
}

impl AutoQuickUnlockState {
    pub(in crate::session) fn is_suppressed(&self, now_ms: u64) -> bool {
        self.suppress_until_ms.is_some_and(|until| now_ms < until)
    }

    pub(in crate::session) fn disarm(&mut self) {
        self.arm = AutoQuickArm::Disarmed;
    }

    pub(in crate::session) fn disarm_with_cooldown(&mut self, now_ms: u64) {
        self.arm = AutoQuickArm::Disarmed;
        self.suppress_until_ms = Some(now_ms.saturating_add(AUTO_QUICK_POST_BUSY_COOLDOWN_MS));
    }

    pub(in crate::session) fn on_start(&mut self) {
        self.arm = AutoQuickArm::Armed;
        self.suppress_until_ms = None;
    }

    pub(in crate::session) fn on_unlocked(&mut self) {
        self.arm = AutoQuickArm::Disarmed;
        self.suppress_until_ms = None;
    }

    pub(in crate::session) fn on_locked(&mut self, reason: LockReason) {
        self.arm = match reason {
            LockReason::Manual => AutoQuickArm::Disarmed,
            LockReason::ScreenLocked | LockReason::Sleep => {
                if self.visibility != WindowVisibility::Foreground {
                    AutoQuickArm::Armed
                } else {
                    AutoQuickArm::AwaitingResume
                }
            }
            LockReason::Idle | LockReason::Switched => {
                if self.visibility != WindowVisibility::Foreground {
                    AutoQuickArm::Armed
                } else {
                    AutoQuickArm::Disarmed
                }
            }
        };
    }

    pub(in crate::session) fn on_visibility(
        &mut self,
        visibility: WindowVisibility,
        page_unobstructed: bool,
        phase: AccessPhase,
        close_active: bool,
        now_ms: u64,
    ) {
        self.visibility = visibility;
        let is_busy = matches!(phase, AccessPhase::Unlocking | AccessPhase::Checking);
        match visibility {
            WindowVisibility::Detached => {
                self.arm = AutoQuickArm::Disarmed;
            }
            WindowVisibility::Inactive => {
                if !is_busy
                    && !close_active
                    && !self.is_suppressed(now_ms)
                    && phase != AccessPhase::Unlocked
                    && page_unobstructed
                {
                    self.arm = AutoQuickArm::Armed;
                }
            }
            WindowVisibility::Hidden => {
                // Keep suppress_until_ms so an immediate bounce within the cooldown window
                // cannot re-trigger, while a genuine reopen after the window succeeds.
                if !is_busy && !close_active && phase != AccessPhase::Unlocked && page_unobstructed
                {
                    self.arm = AutoQuickArm::Armed;
                }
            }
            WindowVisibility::Foreground => {
                if self.arm == AutoQuickArm::AwaitingResume
                    && !is_busy
                    && !close_active
                    && !self.is_suppressed(now_ms)
                    && phase != AccessPhase::Unlocked
                {
                    self.arm = AutoQuickArm::Armed;
                }
            }
        }
    }

    pub(in crate::session) fn arm_for_external_activation(
        &mut self,
        phase: AccessPhase,
        close_active: bool,
        now_ms: u64,
    ) -> bool {
        if close_active
            || matches!(
                phase,
                AccessPhase::Unlocking | AccessPhase::Checking | AccessPhase::Unlocked
            )
            || self.is_suppressed(now_ms)
        {
            return false;
        }
        let changed = self.arm != AutoQuickArm::Armed;
        self.arm = AutoQuickArm::Armed;
        changed
    }
}

impl Core {
    pub fn report_window_visibility(
        &self,
        visibility: WindowVisibility,
        page_unobstructed: bool,
    ) -> Reply {
        self.track_access(|| {
            let now_ms = self.clock.monotonic_ms();
            self.with(|s| {
                if !s.access.stopped {
                    s.quick.auto_unlock.on_visibility(
                        visibility,
                        page_unobstructed,
                        s.phase(),
                        s.close_coordination_active(),
                        now_ms,
                    );
                }
            });
            Reply::default()
        })
    }

    pub fn report_auto_quick_unlock_input(&self) -> Reply {
        self.track_access(|| {
            self.with(|s| {
                s.quick.auto_unlock.disarm();
            });
            Reply::default()
        })
    }

    pub fn arm_auto_quick_unlock_for_autofill(&self) -> Reply {
        self.track_access(|| {
            let now_ms = self.clock.monotonic_ms();
            self.with(|s| {
                if !s.access.stopped {
                    s.quick.auto_unlock.arm_for_external_activation(
                        s.phase(),
                        s.close_coordination_active(),
                        now_ms,
                    );
                }
            });
            Reply::default()
        })
    }

    pub(crate) fn arm_auto_quick_unlock_from_autofill(&self, reply: &mut Reply) {
        let now_ms = self.clock.monotonic_ms();
        self.with(|s| {
            let before_ready = self.auto_quick_unlock_ready_in(s);
            if !s.access.stopped {
                s.quick.auto_unlock.arm_for_external_activation(
                    s.phase(),
                    s.close_coordination_active(),
                    now_ms,
                );
            }
            if !before_ready && self.auto_quick_unlock_ready_in(s) {
                reply.events.push(Event::AccessChanged);
            }
        });
    }

    pub(crate) fn disarm_auto_quick_unlock_from_autofill(&self, reply: &mut Reply) {
        self.with(|s| {
            let before_ready = self.auto_quick_unlock_ready_in(s);
            s.quick.auto_unlock.disarm();
            if before_ready && !self.auto_quick_unlock_ready_in(s) {
                reply.events.push(Event::AccessChanged);
            }
        });
    }

    pub fn try_auto_quick_unlock(&self, presentation: UnlockPresentation) -> Reply {
        self.track_access(|| {
            let now_ms = self.clock.monotonic_ms();
            self.with(|s| {
                let mut reply = Reply::default();
                if s.access.stopped || s.close_coordination_active() {
                    s.quick.auto_unlock.disarm();
                    return reply;
                }
                if s.quick.auto_unlock.arm != AutoQuickArm::Armed
                    || s.quick.auto_unlock.is_suppressed(now_ms)
                    || s.quick.auto_unlock.visibility != WindowVisibility::Foreground
                {
                    return reply;
                }
                if presentation.has_password_draft || !presentation.page_unobstructed {
                    s.quick.auto_unlock.disarm();
                    return reply;
                }
                let phase = s.phase();
                if !presentation.intro_done || phase == AccessPhase::Restoring {
                    return reply;
                }
                if phase != AccessPhase::Locked {
                    return reply;
                }
                let Some(target) = self.visible_target(s).cloned() else {
                    s.quick.auto_unlock.disarm();
                    return reply;
                };
                if !self.quick_unlock_enabled_for_target(s, &target, true) {
                    let pending_probe = s.access.capability_query.is_some()
                        || s.quick.sweep.is_some()
                        || s.quick.startup_unverified.contains_key(&target.id);
                    if pending_probe && target.unavailable_reason.is_none() {
                        return reply;
                    }
                    s.quick.auto_unlock.disarm();
                    return reply;
                }
                s.quick.auto_unlock.disarm_with_cooldown(now_ms);
                self.submit_quick_unlock(s, target, &mut reply);
                reply
            })
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::Clock;
    use crate::VaultSource;
    use crate::session::close::CloseCoordinationKind;
    use std::sync::atomic::{AtomicU64, Ordering};

    struct TestClock {
        mono_ms: AtomicU64,
        wall_ms: AtomicU64,
    }

    impl TestClock {
        fn new(initial_ms: u64) -> Arc<Self> {
            Arc::new(Self {
                mono_ms: AtomicU64::new(initial_ms),
                wall_ms: AtomicU64::new(initial_ms),
            })
        }

        fn advance(&self, delta_ms: u64) {
            self.mono_ms.fetch_add(delta_ms, Ordering::SeqCst);
            self.wall_ms.fetch_add(delta_ms, Ordering::SeqCst);
        }
    }

    impl crate::Clock for TestClock {
        fn wall_ms(&self) -> u64 {
            self.wall_ms.load(Ordering::SeqCst)
        }

        fn monotonic_ms(&self) -> u64 {
            self.mono_ms.load(Ordering::SeqCst)
        }
    }

    fn ready_presentation() -> UnlockPresentation {
        UnlockPresentation {
            intro_done: true,
            page_unobstructed: true,
            has_password_draft: false,
        }
    }

    fn setup_enrolled_locked_core(
        clock: Arc<TestClock>,
    ) -> (tempfile::TempDir, Core, String, String) {
        let dir = tempfile::tempdir().unwrap();
        let core = Core::with_config_and_clock(CoreConfig::default(), clock);
        let start_reply = core.start(dir.path().to_owned());
        let cap_token = start_reply
            .effects
            .iter()
            .find_map(|e| match e {
                Effect::BiometricCapability { token } => Some(*token),
                _ => None,
            })
            .expect("start emits BiometricCapability");
        let sweep_token = start_reply.effects.iter().find_map(|e| match e {
            Effect::KeychainList { token } => Some(*token),
            _ => None,
        });
        let account = "synthetic-account".to_owned();
        let quick = QuickUnlock {
            requires_password: false,
            account: account.clone(),
            version: 1,
        };
        let vault = RecentVault {
            id: "synthetic-vault".into(),
            identity: Some(FileIdentity {
                scope: "test".into(),
                value: "synthetic-vault".into(),
            }),
            key_file: None,
            source: VaultSource::Local {
                reference: "synthetic-ref".into(),
            },
            remote_version: None,
            display_name: Some("Synthetic".into()),
            file_name: Some("synthetic.kdbx".into()),
            directory: "/".into(),
            kdbx_minor: Some(1),
            kdf: Some(crate::KdfKind::AesKdf),
            unavailable_reason: None,
            last_opened_ms: Some(1),
            read_only: false,
            quick_unlock: Some(quick.clone()),
        };
        core.recent()
            .unwrap()
            .register(&vault, Some(quick))
            .unwrap();
        core.with(|s| {
            s.access.target = Some(vault.clone());
        });
        if let Some(sweep_token) = sweep_token {
            core.report(
                Outcome::KeychainListed {
                    token: sweep_token,
                    result: Ok(vec![account.clone()]),
                },
                core.clock.wall_ms(),
            );
        }
        core.report(
            Outcome::BiometricCapability {
                token: cap_token,
                method: Some(BiometricMethod::WindowsHello),
            },
            core.clock.wall_ms(),
        );
        (dir, core, vault.id, account)
    }

    fn has_interactive_keychain_get(reply: &Reply, expected_account: &str) -> Option<Token> {
        reply.effects.iter().find_map(|e| match e {
            Effect::KeychainGet {
                account,
                token,
                interactive: true,
            } if account == expected_account => Some(*token),
            _ => None,
        })
    }

    #[test]
    fn startup_waits_for_capability_probe_then_fires_once() {
        let clock = TestClock::new(1_000);
        let dir = tempfile::tempdir().unwrap();
        let core = Core::with_config_and_clock(CoreConfig::default(), clock.clone());
        let start_reply = core.start(dir.path().to_owned());
        let cap_token = start_reply
            .effects
            .iter()
            .find_map(|e| match e {
                Effect::BiometricCapability { token } => Some(*token),
                _ => None,
            })
            .unwrap();
        let sweep_token = start_reply.effects.iter().find_map(|e| match e {
            Effect::KeychainList { token } => Some(*token),
            _ => None,
        });
        let account = "acct-startup".to_owned();
        let quick = QuickUnlock {
            requires_password: false,
            account: account.clone(),
            version: 1,
        };
        let vault = RecentVault {
            id: "v-startup".into(),
            identity: Some(FileIdentity {
                scope: "test".into(),
                value: "v-startup".into(),
            }),
            key_file: None,
            source: VaultSource::Local {
                reference: "ref-startup".into(),
            },
            remote_version: None,
            display_name: Some("Startup".into()),
            file_name: Some("startup.kdbx".into()),
            directory: "/".into(),
            kdbx_minor: Some(1),
            kdf: Some(crate::KdfKind::AesKdf),
            unavailable_reason: None,
            last_opened_ms: Some(1),
            read_only: false,
            quick_unlock: Some(quick.clone()),
        };
        core.recent()
            .unwrap()
            .register(&vault, Some(quick))
            .unwrap();
        core.with(|s| {
            s.access.target = Some(vault);
            s.quick
                .startup_unverified
                .insert("v-startup".into(), account.clone());
        });

        // Probe and sweep are still pending: view must not be ready, and try must stay armed.
        assert!(!core.access_view().auto_quick_unlock_ready);
        let early = core.try_auto_quick_unlock(ready_presentation());
        assert!(has_interactive_keychain_get(&early, &account).is_none());

        if let Some(sweep_token) = sweep_token {
            core.report(
                Outcome::KeychainListed {
                    token: sweep_token,
                    result: Ok(vec![account.clone()]),
                },
                clock.wall_ms(),
            );
        }
        assert!(!core.access_view().auto_quick_unlock_ready);

        let cap_reply = core.report(
            Outcome::BiometricCapability {
                token: cap_token,
                method: Some(BiometricMethod::TouchId),
            },
            clock.wall_ms(),
        );
        assert!(cap_reply.events.contains(&Event::AccessChanged));
        assert!(core.access_view().auto_quick_unlock_ready);

        let first = core.try_auto_quick_unlock(ready_presentation());
        assert!(has_interactive_keychain_get(&first, &account).is_some());
        assert!(!core.access_view().auto_quick_unlock_ready);

        let second = core.try_auto_quick_unlock(ready_presentation());
        assert!(has_interactive_keychain_get(&second, &account).is_none());
    }

    #[test]
    fn lock_reason_matrix_controls_auto_unlock_arming() {
        let clock = TestClock::new(10_000);
        let (_dir, core, _vault_id, account) = setup_enrolled_locked_core(clock.clone());

        // Manual lock in foreground or background always disarms.
        core.with(|s| {
            let mut reply = Reply::default();
            core.lock_state(s, &mut reply, LockReason::Manual);
        });
        assert!(!core.access_view().auto_quick_unlock_ready);
        assert!(
            has_interactive_keychain_get(
                &core.try_auto_quick_unlock(ready_presentation()),
                &account
            )
            .is_none()
        );

        // Idle lock while foreground stays disarmed.
        core.report_window_visibility(WindowVisibility::Foreground, true);
        core.with(|s| {
            let mut reply = Reply::default();
            core.lock_state(s, &mut reply, LockReason::Idle);
        });
        assert!(!core.access_view().auto_quick_unlock_ready);

        // Idle lock while hidden arms for next foreground return.
        core.report_window_visibility(WindowVisibility::Hidden, true);
        core.with(|s| {
            let mut reply = Reply::default();
            core.lock_state(s, &mut reply, LockReason::Idle);
        });
        assert!(!core.access_view().auto_quick_unlock_ready);
        let fg_reply = core.report_window_visibility(WindowVisibility::Foreground, true);
        assert!(fg_reply.events.contains(&Event::AccessChanged));
        assert!(core.access_view().auto_quick_unlock_ready);

        // ScreenLocked while foreground waits for next foreground return.
        core.with(|s| {
            let mut reply = Reply::default();
            core.lock_state(s, &mut reply, LockReason::ScreenLocked);
        });
        assert!(!core.access_view().auto_quick_unlock_ready);
        let resume_reply = core.report_window_visibility(WindowVisibility::Foreground, true);
        assert!(resume_reply.events.contains(&Event::AccessChanged));
        assert!(core.access_view().auto_quick_unlock_ready);

        // Sleep while foreground waits for next foreground return.
        core.with(|s| {
            let mut reply = Reply::default();
            core.lock_state(s, &mut reply, LockReason::Sleep);
        });
        assert!(!core.access_view().auto_quick_unlock_ready);
        let wake_reply = core.report_window_visibility(WindowVisibility::Foreground, true);
        assert!(wake_reply.events.contains(&Event::AccessChanged));
        assert!(core.access_view().auto_quick_unlock_ready);

        // Switched while background arms.
        core.report_window_visibility(WindowVisibility::Hidden, true);
        core.with(|s| {
            let mut reply = Reply::default();
            core.lock_state(s, &mut reply, LockReason::Switched);
        });
        core.report_window_visibility(WindowVisibility::Foreground, true);
        assert!(core.access_view().auto_quick_unlock_ready);
    }

    #[test]
    fn close_coordination_suppresses_auto_unlock_until_hidden_and_reopened() {
        let clock = TestClock::new(20_000);
        let (_dir, core, _vault_id, account) = setup_enrolled_locked_core(clock.clone());
        assert!(core.access_view().auto_quick_unlock_ready);

        let step = core.begin_close_coordination(CloseCoordinationKind::Window, vec![]);
        let request_id = match step {
            close::CloseCoordinationStep::PromptWindow { request_id, .. } => request_id,
            other => panic!("expected PromptWindow, got {other:?}"),
        };
        assert!(!core.access_view().auto_quick_unlock_ready);

        // Visibility bounce and try attempts during close coordination must never fire.
        core.report_window_visibility(WindowVisibility::Inactive, true);
        core.report_window_visibility(WindowVisibility::Foreground, true);
        assert!(!core.access_view().auto_quick_unlock_ready);
        assert!(
            has_interactive_keychain_get(
                &core.try_auto_quick_unlock(ready_presentation()),
                &account
            )
            .is_none()
        );

        let _ = core.request_close_with_input(request_id.clone(), CloseScope::Window, false);
        assert!(!core.access_view().auto_quick_unlock_ready);

        // Approving close keeps it disarmed before hideWindow executes.
        let _ = core.advance_close_coordination(&request_id, true);
        assert!(!core.access_view().auto_quick_unlock_ready);
        assert!(
            has_interactive_keychain_get(
                &core.try_auto_quick_unlock(ready_presentation()),
                &account
            )
            .is_none()
        );

        // Once hidden, it arms while staying non-ready until foreground reopen.
        core.report_window_visibility(WindowVisibility::Hidden, true);
        assert!(!core.access_view().auto_quick_unlock_ready);
        assert!(
            has_interactive_keychain_get(
                &core.try_auto_quick_unlock(ready_presentation()),
                &account
            )
            .is_none()
        );

        // Reopening the window later triggers cleanly.
        let reopen_reply = core.report_window_visibility(WindowVisibility::Foreground, true);
        assert!(reopen_reply.events.contains(&Event::AccessChanged));
        assert!(core.access_view().auto_quick_unlock_ready);
        let triggered = core.try_auto_quick_unlock(ready_presentation());
        assert!(has_interactive_keychain_get(&triggered, &account).is_some());
    }

    #[test]
    fn cancel_cooldown_blocks_inactive_loop_but_allows_hide_and_reopen_after_cooldown() {
        let clock = TestClock::new(30_000);
        let (_dir, core, _vault_id, account) = setup_enrolled_locked_core(clock.clone());

        let first = core.try_auto_quick_unlock(ready_presentation());
        let token = has_interactive_keychain_get(&first, &account).expect("first prompt");

        // Cancel returns to Locked with an 800ms cooldown.
        core.report(
            Outcome::KeychainRead {
                token,
                result: Err(KeychainError::Cancelled),
            },
            clock.wall_ms(),
        );
        assert!(!core.access_view().auto_quick_unlock_ready);

        // Immediate Inactive -> Foreground churn within 800ms must not re-arm.
        clock.advance(200);
        core.report_window_visibility(WindowVisibility::Inactive, true);
        core.report_window_visibility(WindowVisibility::Foreground, true);
        assert!(!core.access_view().auto_quick_unlock_ready);

        // Hiding within cooldown arms, but reopening before 800ms stays suppressed.
        core.report_window_visibility(WindowVisibility::Hidden, true);
        clock.advance(200);
        let early_reopen = core.report_window_visibility(WindowVisibility::Foreground, true);
        assert!(!early_reopen.events.contains(&Event::AccessChanged));
        assert!(!core.access_view().auto_quick_unlock_ready);

        // Hiding again and reopening after cooldown expires emits AccessChanged and fires once.
        core.report_window_visibility(WindowVisibility::Hidden, true);
        clock.advance(AUTO_QUICK_POST_BUSY_COOLDOWN_MS);
        let reply = core.report_window_visibility(WindowVisibility::Foreground, true);
        assert!(reply.events.contains(&Event::AccessChanged));
        assert!(core.access_view().auto_quick_unlock_ready);
        let second = core.try_auto_quick_unlock(ready_presentation());
        assert!(has_interactive_keychain_get(&second, &account).is_some());
    }

    #[test]
    fn presentation_guards_and_user_input_disarm() {
        let clock = TestClock::new(40_000);
        let (_dir, core, _vault_id, account) = setup_enrolled_locked_core(clock.clone());

        // intro_done=false waits without disarming.
        let waiting = core.try_auto_quick_unlock(UnlockPresentation {
            intro_done: false,
            page_unobstructed: true,
            has_password_draft: false,
        });
        assert!(has_interactive_keychain_get(&waiting, &account).is_none());
        assert!(core.access_view().auto_quick_unlock_ready);

        // Password draft disarms.
        let drafted = core.try_auto_quick_unlock(UnlockPresentation {
            intro_done: true,
            page_unobstructed: true,
            has_password_draft: true,
        });
        assert!(has_interactive_keychain_get(&drafted, &account).is_none());
        assert!(!core.access_view().auto_quick_unlock_ready);

        // Re-arm via autofill entry, then verify obstructed page disarms.
        core.arm_auto_quick_unlock_for_autofill();
        assert!(core.access_view().auto_quick_unlock_ready);
        let obstructed = core.try_auto_quick_unlock(UnlockPresentation {
            intro_done: true,
            page_unobstructed: false,
            has_password_draft: false,
        });
        assert!(has_interactive_keychain_get(&obstructed, &account).is_none());
        assert!(!core.access_view().auto_quick_unlock_ready);

        // Re-arm via tray OpenMain, then verify explicit user input disarms.
        let context = menu::Context {
            window: "background".into(),
            ..Default::default()
        };
        let snapshot = core.menu_snapshot(context.clone());
        let open_main = snapshot.items.iter().find(|i| i.id == "openMain").unwrap();
        let open_result = core.menu_execute(&open_main.reference, &context);
        assert!(open_result.reply.effects.contains(&Effect::ActivateWindow));
        assert!(open_result.reply.events.contains(&Event::AccessChanged));
        assert!(core.access_view().auto_quick_unlock_ready);

        let input_reply = core.report_auto_quick_unlock_input();
        assert!(input_reply.events.contains(&Event::AccessChanged));
        assert!(!core.access_view().auto_quick_unlock_ready);
    }

    #[test]
    fn autofill_manual_lock_stays_disarmed_until_new_request_arms() {
        let clock = TestClock::new(50_000);
        let (_dir, core, _vault_id, account) = setup_enrolled_locked_core(clock.clone());

        core.with(|s| {
            let mut reply = Reply::default();
            core.lock_state(s, &mut reply, LockReason::Manual);
        });
        assert!(!core.access_view().auto_quick_unlock_ready);
        assert!(
            has_interactive_keychain_get(
                &core.try_auto_quick_unlock(ready_presentation()),
                &account
            )
            .is_none()
        );

        let arm_reply = core.arm_auto_quick_unlock_for_autofill();
        assert!(arm_reply.events.contains(&Event::AccessChanged));
        assert!(core.access_view().auto_quick_unlock_ready);
        let triggered = core.try_auto_quick_unlock(ready_presentation());
        assert!(has_interactive_keychain_get(&triggered, &account).is_some());
    }

    #[test]
    fn autofill_activation_arms_while_pairing_prompt_disarms_and_hidden_blocks_try() {
        let clock = TestClock::new(60_000);
        let (_dir, core, _vault_id, account) = setup_enrolled_locked_core(clock.clone());

        // Pairing confirmation disarms and emits AccessChanged.
        let mut disarm_reply = Reply::default();
        core.disarm_auto_quick_unlock_from_autofill(&mut disarm_reply);
        assert!(disarm_reply.events.contains(&Event::AccessChanged));
        assert!(!core.access_view().auto_quick_unlock_ready);

        // Browser unlock request arms and emits AccessChanged.
        let mut arm_reply = Reply::default();
        core.arm_auto_quick_unlock_from_autofill(&mut arm_reply);
        assert!(arm_reply.events.contains(&Event::AccessChanged));
        assert!(core.access_view().auto_quick_unlock_ready);

        // Hidden window never fires try_auto_quick_unlock even when armed.
        core.report_window_visibility(WindowVisibility::Hidden, true);
        assert!(!core.access_view().auto_quick_unlock_ready);
        let hidden_try = core.try_auto_quick_unlock(ready_presentation());
        assert!(has_interactive_keychain_get(&hidden_try, &account).is_none());

        // Returning to foreground fires once.
        core.report_window_visibility(WindowVisibility::Foreground, true);
        assert!(core.access_view().auto_quick_unlock_ready);
        let fg_try = core.try_auto_quick_unlock(ready_presentation());
        assert!(has_interactive_keychain_get(&fg_try, &account).is_some());
    }
}
