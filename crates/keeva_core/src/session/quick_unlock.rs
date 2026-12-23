//! Quick unlock enrollment and biometric key-read verification.
use super::quick_unlock_sweep::{decode_quick, encode_quick};
use super::*;

/// 进行中的快速解锁操作（同一时间一个）。
pub(in crate::session) enum PendingQuick {
    Enable {
        token: Token,
        op_id: u64,
        id: String,
        quick: QuickUnlock,
        claimed: bool,
    },
    Unlock {
        token: Token,
        op_id: u64,
        id: String,
        quick: QuickUnlock,
    },
}

impl Core {
    pub(super) fn begin_enrollment(&self, s: &mut State, vault: &RecentVault, reply: &mut Reply) {
        let op_id = self.diagnostics.next_op_id();
        if s.quick.pending.is_some() {
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::WARN,
                    DiagnosticOp::QuickUnlockEnroll,
                    DiagnosticStage::Request,
                    DiagnosticOutcome::Blocked,
                    op_id,
                )
                .vault(Some(vault.id.clone()))
                .reason(Some(DiagnosticReason::Busy)),
            );
            reply
                .events
                .push(Event::QuickUnlockEnableFailed(QuickUnlockError::Busy));
            return;
        }
        let Some(digest) = s.unlocked.as_ref().map(|u| u.digest.clone()) else {
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::WARN,
                    DiagnosticOp::QuickUnlockEnroll,
                    DiagnosticStage::Request,
                    DiagnosticOutcome::Blocked,
                    op_id,
                )
                .vault(Some(vault.id.clone()))
                .reason(Some(DiagnosticReason::QuickUnlockUnavailable)),
            );
            reply.events.push(Event::QuickUnlockEnableFailed(
                QuickUnlockError::NotAvailable,
            ));
            return;
        };
        let previous = self.recent().and_then(|r| r.registration(&vault.id));
        let token = s.tokens.issue(TokenOwner::QuickUnlock);
        let quick = QuickUnlock {
            requires_password: false,
            account: uuid::Uuid::new_v4().to_string(),
            version: previous.map_or(1, |q| q.version.wrapping_add(1)),
        };
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::INFO,
                DiagnosticOp::QuickUnlockEnroll,
                DiagnosticStage::DeviceAuth,
                DiagnosticOutcome::Started,
                op_id,
            )
            .vault(Some(vault.id.clone())),
        );
        let policy = match s.access.biometric {
            Some(BiometricMethod::WindowsHello) => KeychainPolicy::WindowsHello,
            _ => KeychainPolicy::BiometryCurrentSet,
        };
        reply.effects.push(Effect::KeychainPut {
            account: quick.account.clone(),
            policy,
            bytes: encode_quick(quick.version, &digest),
            token,
        });
        s.quick.pending = Some(PendingQuick::Enable {
            token,
            op_id,
            id: vault.id.clone(),
            quick,
            claimed: false,
        });
    }

    pub(super) fn disable_enrollment(&self, s: &mut State, vault: &RecentVault, reply: &mut Reply) {
        s.revoke_quick();
        self.cancel_quick_file(s, reply);
        let Some(recent) = self.recent() else { return };
        if let Some(q) = recent.registration(&vault.id) {
            let op_id = self.diagnostics.next_op_id();
            if recent.register(vault, None).is_err() {
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::ERROR,
                        DiagnosticOp::QuickUnlockDisable,
                        DiagnosticStage::RustVerify,
                        DiagnosticOutcome::Failed,
                        op_id,
                    )
                    .vault(Some(vault.id.clone()))
                    .reason(Some(DiagnosticReason::RecentSaveFailed)),
                );
                reply.events.push(Event::RecentSaveFailed);
                return;
            }
            if let Some(v) = s.access.target.as_mut() {
                v.quick_unlock = None;
            }
            s.access.suspended.remove(&vault.id);
            s.access.invalidated.remove(&vault.id);
            s.quick.startup_unverified.remove(&vault.id);
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::QuickUnlockDisable,
                    DiagnosticStage::DeviceAuth,
                    DiagnosticOutcome::Succeeded,
                    op_id,
                )
                .vault(Some(vault.id.clone())),
            );
            reply.effects.push(Effect::KeychainDelete {
                token: s.token(),
                account: q.account,
            });
            reply.events.push(Event::QuickUnlockDisabled);
        }
    }

    pub(super) fn finish_quick_store(
        &self,
        token: Token,
        result: Result<(), KeychainError>,
        system_error: Option<SystemErrorDetail>,
    ) -> Reply {
        self.with(|s| {
            let mut reply = Reply::default();
            if let Some(account) = s.quick.retired_writes.remove(&token) {
                s.tokens.remove(token);
                s.record_late_receipt(token, DiagnosticOp::QuickUnlockEnroll, system_error);
                if result.is_ok() {
                    reply.effects.push(Effect::KeychainDelete {
                        token: s.token(),
                        account,
                    });
                }
                return reply;
            }
            if !matches!(&s.quick.pending, Some(PendingQuick::Enable { token: t, claimed: true, .. }) if *t == token)
            {
                return reply;
            }
            s.tokens.remove(token);
            let Some(PendingQuick::Enable {
                op_id, id, quick, ..
            }) = s.quick.pending.take()
            else {
                unreachable!()
            };
            if let Err(e) = result {
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::ERROR,
                        DiagnosticOp::QuickUnlockEnroll,
                        DiagnosticStage::DeviceAuth,
                        DiagnosticOutcome::Failed,
                        op_id,
                    )
                    .vault(Some(id))
                    .reason(Some(reason_from_keychain_error(e)))
                    .system_error(system_error),
                );
                reply
                    .events
                    .push(Event::QuickUnlockEnableFailed(QuickUnlockError::Keychain(
                        e,
                    )));
                return reply;
            }
            self.diagnostics.record(
                DiagnosticEvent::new(
                    DiagnosticLevel::INFO,
                    DiagnosticOp::QuickUnlockEnroll,
                    DiagnosticStage::DeviceAuth,
                    DiagnosticOutcome::Succeeded,
                    op_id,
                )
                .vault(Some(id.clone())),
            );
            let Some(recent) = self.recent() else {
                return reply;
            };
            let Some(vault) = s.access.target.as_ref().filter(|v| v.id == id).cloned() else {
                reply.effects.push(Effect::KeychainDelete {
                    token: s.token(),
                    account: quick.account,
                });
                return reply;
            };
            self.complete_quick_store(s, recent, &vault, op_id, quick, &mut reply);
            reply
        })
    }

    fn complete_quick_store(
        &self,
        s: &mut State,
        recent: &RecentVaults,
        vault: &RecentVault,
        op_id: u64,
        quick: QuickUnlock,
        reply: &mut Reply,
    ) {
        let previous = recent.registration(&vault.id);
        match recent.register(vault, Some(quick.clone())) {
            Ok(()) => {
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::INFO,
                        DiagnosticOp::QuickUnlockEnroll,
                        DiagnosticStage::RustVerify,
                        DiagnosticOutcome::Succeeded,
                        op_id,
                    )
                    .vault(Some(vault.id.clone())),
                );
                if let Some(v) = s.access.target.as_mut().filter(|v| v.id == vault.id) {
                    v.quick_unlock = Some(quick.clone());
                    s.access.suspended.remove(&v.id);
                    s.access.invalidated.remove(&v.id);
                    s.quick.startup_unverified.remove(&v.id);
                }
                if let Some(old) = previous
                    && old.account != quick.account
                {
                    reply.effects.push(Effect::KeychainDelete {
                        token: s.token(),
                        account: old.account,
                    });
                }
                reply.events.push(Event::QuickUnlockEnabled);
            }
            Err(_) => {
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::ERROR,
                        DiagnosticOp::QuickUnlockEnroll,
                        DiagnosticStage::RustVerify,
                        DiagnosticOutcome::Failed,
                        op_id,
                    )
                    .vault(Some(vault.id.clone()))
                    .reason(Some(DiagnosticReason::RecentSaveFailed)),
                );
                reply.effects.push(Effect::KeychainDelete {
                    token: s.token(),
                    account: quick.account,
                });
                reply.events.push(Event::RecentSaveFailed);
                reply.events.push(Event::QuickUnlockEnableFailed(
                    QuickUnlockError::NotAvailable,
                ));
            }
        }
    }

    pub(super) fn finish_quick_read(
        &self,
        token: Token,
        result: Result<Zeroizing<Vec<u8>>, KeychainError>,
        system_error: Option<SystemErrorDetail>,
        now_ms: u64,
    ) -> Reply {
        let (reply, cached) = self.with(|s| {
            let mut reply = Reply::default();
            if matches!(
                &s.quick.pending,
                Some(PendingQuick::Enable { token: t, .. }) if *t == token
            ) {
                return (reply, None);
            }
            if !matches!(&s.quick.pending, Some(PendingQuick::Unlock { token: t, .. }) if *t == token)
            {
                s.tokens.remove(token);
                s.record_late_receipt(token, DiagnosticOp::UnlockQuick, system_error);
                return (reply, None);
            }
            s.tokens.remove(token);
            let Some(PendingQuick::Unlock {
                op_id, id, quick, ..
            }) = s.quick.pending.take()
            else {
                unreachable!()
            };
            let Some(digest) = self.decode_quick_read(
                s,
                op_id,
                &id,
                quick.version,
                result,
                system_error,
                &mut reply,
            ) else {
                s.revoke_background_restore(None);
                return (reply, None);
            };
            let Some(target) = s.access.target.as_ref().filter(|v| v.id == id).cloned() else {
                return (reply, None);
            };
            if let Some(digest) = digest {
                let cached =
                    self.begin_unlock_or_take_cached(s, &target, digest, true, op_id, &mut reply);
                (reply, cached)
            } else {
                s.revoke_background_restore(None);
                self.invalidate_quick_unlock(s, &target, op_id, quick, &mut reply);
                (reply, None)
            }
        });
        if let Some((token, job, read)) = cached {
            return self.finish_access_read(token, job, read, now_ms, reply);
        }
        reply
    }

    #[allow(clippy::too_many_arguments)]
    fn decode_quick_read(
        &self,
        s: &mut State,
        op_id: u64,
        id: &str,
        version: u32,
        result: Result<Zeroizing<Vec<u8>>, KeychainError>,
        system_error: Option<SystemErrorDetail>,
        reply: &mut Reply,
    ) -> Option<Option<Zeroizing<[u8; 32]>>> {
        match result {
            Ok(bytes) => {
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::INFO,
                        DiagnosticOp::UnlockQuick,
                        DiagnosticStage::DeviceAuth,
                        DiagnosticOutcome::Succeeded,
                        op_id,
                    )
                    .vault(Some(id.to_owned())),
                );
                Some(decode_quick(&bytes, version))
            }
            Err(KeychainError::NotFound) => {
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::WARN,
                        DiagnosticOp::UnlockQuick,
                        DiagnosticStage::DeviceAuth,
                        DiagnosticOutcome::Failed,
                        op_id,
                    )
                    .vault(Some(id.to_owned()))
                    .reason(Some(DiagnosticReason::KeychainNotFound))
                    .system_error(system_error),
                );
                Some(None)
            }
            Err(e) => {
                s.quick
                    .auto_unlock
                    .disarm_with_cooldown(self.clock.monotonic_ms());
                let (level, outcome_kind) = if e == KeychainError::Cancelled {
                    (DiagnosticLevel::INFO, DiagnosticOutcome::Cancelled)
                } else {
                    (DiagnosticLevel::ERROR, DiagnosticOutcome::Failed)
                };
                s.access.last_failure_op_id.insert(id.to_owned(), op_id);
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        level,
                        DiagnosticOp::UnlockQuick,
                        DiagnosticStage::DeviceAuth,
                        outcome_kind,
                        op_id,
                    )
                    .vault(Some(id.to_owned()))
                    .reason(Some(reason_from_keychain_error(e)))
                    .system_error(system_error),
                );
                if e != KeychainError::Cancelled && s.access.started {
                    s.issue(AccessIssueKind::Quick(QuickUnlockError::Keychain(e)));
                }
                reply
                    .events
                    .push(Event::QuickUnlockFailed(QuickUnlockError::Keychain(e)));
                None
            }
        }
    }

    fn invalidate_quick_unlock(
        &self,
        s: &mut State,
        target: &RecentVault,
        op_id: u64,
        quick: QuickUnlock,
        reply: &mut Reply,
    ) {
        s.quick
            .auto_unlock
            .disarm_with_cooldown(self.clock.monotonic_ms());
        s.access.last_failure_op_id.insert(target.id.clone(), op_id);
        self.diagnostics.record(
            DiagnosticEvent::new(
                DiagnosticLevel::WARN,
                DiagnosticOp::UnlockQuick,
                DiagnosticStage::RustVerify,
                DiagnosticOutcome::Failed,
                op_id,
            )
            .vault(Some(target.id.clone()))
            .reason(Some(DiagnosticReason::QuickUnlockInvalidated)),
        );
        if let Some(r) = self.recent()
            && r.registration(&target.id) == Some(quick.clone())
        {
            if r.register(target, None).is_err() {
                s.clear_inspected_remote();
                s.access.invalidated.insert(target.id.clone());
                reply.events.push(Event::RecentSaveFailed);
                s.issue(AccessIssueKind::SaveFailed);
                return;
            }
            reply.effects.push(Effect::KeychainDelete {
                token: s.token(),
                account: quick.account,
            });
        }
        if let Some(v) = &mut s.access.target {
            v.quick_unlock = None;
        }
        s.issue(AccessIssueKind::Quick(QuickUnlockError::Invalidated));
        reply.events.extend([
            Event::QuickUnlockFailed(QuickUnlockError::Invalidated),
            Event::QuickUnlockDisabled,
        ]);
    }
}
