//! Rust owns one registration and one transport identity per Core. Acquire this
//! mutex before the vault state. Never enter it from a `Core::with` closure.
use super::{Core, Event, Outcome, Reply, Token};
use crate::autofill::{AutofillView, registration::Registration, runtime::Runtime};
use keelune_platform::LocalIpcEvent;
use std::{path::Path, time::Instant};

#[derive(Default)]
pub(super) struct Service {
    registration: Option<Registration>,
    runtime: Runtime,
    clock: Option<(u64, Instant)>,
    epoch: u64,
    open: Option<Token>,
    stopped: bool,
}

impl Service {
    fn now(&mut self, supplied: Option<u64>) -> u64 {
        if let Some(now) = supplied {
            self.clock = Some((now, Instant::now()));
            return now;
        }
        self.clock.map_or(0, |(now, at)| {
            now.saturating_add(at.elapsed().as_millis().try_into().unwrap_or(u64::MAX))
        })
    }

    fn view(&self) -> AutofillView {
        let reg = self.registration.as_ref();
        AutofillView {
            enabled: reg.is_some_and(Registration::enabled),
            listening: reg.is_some_and(Registration::accepts_ipc),
            busy: reg.is_some_and(Registration::busy) || self.runtime.busy(),
            issue: reg
                .and_then(Registration::issue)
                .or_else(|| self.runtime.issue()),
            pairing: self.runtime.prompt(),
            client_ids: self.runtime.clients(),
        }
    }

    fn reconcile(&mut self, core: &Core, now: u64, reply: &mut Reply) {
        let (epoch, open, stopped, verified, failed) = core.with(|s| {
            (
                s.epoch,
                s.unlocked.as_ref().map(|v| v.snapshot),
                s.access.stopped,
                s.verified_web_totp_save.take(),
                s.failed_web_totp_save.take(),
            )
        });
        if let Some((bind_id, code)) = failed {
            self.runtime
                .failed_web_save(core, &bind_id, code, now, reply);
            // Failed and uncertain saves never retain any browser grant. Their
            // safe terminal view is not a request or a release authorization.
            self.runtime.invalidate(core, now, reply);
        }
        if stopped && !self.stopped {
            self.stopped = true;
            if let Some(reg) = &mut self.registration {
                reply.effects.extend(reg.shutdown(core.autofill_token()));
            }
        }
        self.runtime.set_active(
            core,
            !stopped
                && self
                    .registration
                    .as_ref()
                    .is_some_and(Registration::accepts_ipc),
            now,
            reply,
        );
        if !stopped {
            if self.epoch != epoch || (self.open.is_some() && self.open != open) {
                let preserved = verified.as_ref().is_some_and(|save| {
                    save.epoch == epoch
                        && open == Some(save.new_snapshot)
                        && self
                            .runtime
                            .verified_web_save(core, save, self.epoch, self.open, now, reply)
                });
                if !preserved {
                    self.runtime.invalidate(core, now, reply);
                    if let Some(save) = verified
                        .as_ref()
                        .filter(|save| save.epoch == epoch && open == Some(save.new_snapshot))
                    {
                        self.runtime.recovered_web_save(core, save, now, reply);
                    }
                }
            }
            if self.open.is_none() && open.is_some() {
                self.runtime.resume(core, now, reply);
            }
        }
        self.epoch = epoch;
        self.open = open;
    }
}

impl Core {
    pub fn web_totp_bind_view(&self, now_ms: i64) -> Option<crate::WebTotpBindView> {
        self.autofill
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .runtime
            .web_view(self, now_ms)
    }
    pub fn confirm_web_totp_bind(&self, confirm: crate::WebTotpBindConfirm) -> Reply {
        self.autofill_action(None, |s, now, r| {
            s.runtime.confirm_web(self, confirm, now, r)
        })
    }
    pub fn cancel_web_totp_bind(&self, bind_id: &str) -> Reply {
        self.autofill_action(None, |s, now, r| {
            s.runtime.cancel_web(self, bind_id, now, r)
        })
    }
    pub fn dismiss_web_totp_bind(&self, bind_id: &str) -> Reply {
        self.cancel_web_totp_bind(bind_id)
    }

    pub(crate) fn autofill_token(&self) -> Token {
        self.with(|s| s.token())
    }

    fn autofill_action(
        &self,
        time: Option<u64>,
        f: impl FnOnce(&mut Service, u64, &mut Reply),
    ) -> Reply {
        let mut service = self.autofill.lock().unwrap_or_else(|e| e.into_inner());
        let before = service.view();
        let now = service.now(time);
        let mut reply = Reply::default();
        service.reconcile(self, now, &mut reply);
        f(&mut service, now, &mut reply);
        service.reconcile(self, now, &mut reply);
        if before != service.view() {
            reply.events.push(Event::AutofillChanged);
        }
        reply
    }

    pub fn autofill_view(&self) -> AutofillView {
        self.autofill
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .view()
    }

    pub(super) fn autofill_start(&self, dir: &Path) -> Reply {
        self.autofill_action(None, |s, _, r| {
            if s.registration.is_none() && !s.stopped {
                let mut reg = Registration::new(dir);
                r.effects.extend(reg.start(self.autofill_token()));
                s.registration = Some(reg);
            }
        })
    }

    // Hold the same lease as claim_send and claim_write across process shutdown.
    pub(super) fn autofill_shutdown(&self, shutdown: impl FnOnce() -> Reply) -> Reply {
        self.autofill_action(None, |_, _, reply| reply.append(shutdown()))
    }

    pub fn autofill_set_enabled(&self, enabled: bool) -> Reply {
        self.autofill_action(None, |s, now, reply| {
            if !s.stopped
                && let Some(reg) = &mut s.registration
            {
                reply
                    .effects
                    .extend(reg.set_enabled(enabled, self.autofill_token()));
                if enabled && reg.accepts_ipc() {
                    s.runtime.retry(self, now, reply);
                }
            }
        })
    }
    pub fn autofill_sync_appearance(&self) -> Reply {
        self.autofill_action(None, |s, now, r| s.runtime.appearance_changed(self, now, r))
    }
    pub fn autofill_decide_pairing(&self, id: &str, approved: bool) -> Reply {
        self.autofill_action(None, |s, now, r| {
            s.runtime.decide(self, id, approved, now, r)
        })
    }
    pub fn autofill_revoke_client(&self, id: &str) -> Reply {
        self.autofill_action(None, |s, now, r| s.runtime.revoke(self, id, now, r))
    }
    pub fn autofill_local_event(&self, event: LocalIpcEvent, now_ms: u64) -> Reply {
        self.autofill_action(Some(now_ms), |s, now, reply| {
            // Retire the expired vault before the request creates a locked-query lease.
            if matches!(event, LocalIpcEvent::Message { .. }) {
                self.with(|state| {
                    if state
                        .unlocked
                        .as_ref()
                        .is_some_and(|vault| now >= vault.lock_at_ms)
                    {
                        self.lock_state(state, reply, super::LockReason::Idle);
                    }
                });
                s.reconcile(self, now, reply);
            }
            s.runtime.ipc(self, event, now, reply);
        })
    }

    pub(super) fn autofill_wake(&self) -> Reply {
        self.autofill_action(None, |s, now, reply| s.runtime.wake(self, now, reply))
    }

    pub(super) fn autofill_session_changed(&self, reply: &mut Reply) {
        let cancelled = reply.events.iter().any(|e| {
            matches!(
                e,
                Event::QuickUnlockFailed(super::QuickUnlockError::Keychain(
                    super::KeychainError::Cancelled
                ))
            )
        });
        reply.append(self.autofill_action(None, |s, now, r| {
            if cancelled {
                s.runtime.invalidate(self, now, r);
            }
        }));
    }

    pub(super) fn autofill_outcome(&self, outcome: &Outcome, now_ms: u64) -> (bool, Reply) {
        let mut handled = true;
        let reply = self.autofill_action(Some(now_ms), |s, now, r| match outcome {
            Outcome::LocalIpcListening { .. } | Outcome::LocalIpcStopped { .. } => {
                if let Some(reg) = &mut s.registration {
                    r.effects
                        .extend(reg.outcome(outcome, self.autofill_token()));
                }
            }
            Outcome::LocalIpcSent { token, result } => {
                s.runtime.report_sent(self, *token, result.is_ok(), now, r)
            }
            Outcome::LocalIpcClosed { .. } => (),
            Outcome::KeychainRead { .. } | Outcome::KeychainStored { .. } => {
                handled = s.runtime.report_keychain(self, outcome, now, r)
            }
            _ => handled = false,
        });
        (handled, reply)
    }

    pub(super) fn autofill_after_report(
        &self,
        now: u64,
        clipboard: Option<Token>,
        wake: bool,
        reply: &mut Reply,
    ) {
        reply.append(self.autofill_action(Some(now), |s, now, r| {
            if wake {
                s.runtime.wake(self, now, r);
            }
            if let Some(t) = clipboard {
                s.runtime.clipboard_reported(self, t, now, r);
            }
        }));
    }

    pub(super) fn autofill_claim(&self, token: Token) -> Option<bool> {
        let mut s = self.autofill.lock().unwrap_or_else(|e| e.into_inner());
        let now = s.now(None);
        if let Some(result) = s.runtime.claim_write(token, now) {
            return Some(result);
        }
        if let Some(result) = s.runtime.claim_copy(self, token, now) {
            return Some(result);
        }
        s.runtime.claim_send(self, token, now)
    }
}
