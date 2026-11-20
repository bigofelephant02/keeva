//! Accepted mutation receipts and retry admission outlive UI presentation state.
use crate::api::{BridgeMutationExecution, BridgeMutationRetryAction as Action};
use std::{
    future::Future,
    sync::{
        Mutex,
        atomic::{AtomicBool, Ordering},
    },
};

pub(crate) async fn submit_history<O, OF, P, PF, C, CF>(
    target: &crate::api::BridgeHistoryMutationTarget,
    open: O,
    policy: P,
    current: C,
) -> Result<u64, String>
where
    O: Fn() -> OF,
    OF: Future<Output = crate::api::BridgeSaveScopeReply>,
    P: Fn() -> PF,
    PF: Future<Output = Option<crate::api::BridgeSafeSavePolicy>>,
    C: Fn() -> CF,
    CF: Future<Output = bool>,
{
    use crate::api::{BridgeAttachmentRetirementScope, BridgeEntryContentMutation, BridgeEntryContentMutationKind};
    let (host, session, epoch) = (target.host, target.session, target.epoch);
    let scope = BridgeAttachmentRetirementScope { host, session, epoch };
    let opened = crate::attachment_handoff::prepare_write_scope(scope, open, &current).await;
    if let Some(code) = opened.failure {
        return Err(code);
    }
    let request = opened.request.ok_or("save_scope_invalid")?;
    let policy = policy().await.ok_or("preferences")?;
    if !current().await {
        return Err("core_4".into());
    }
    let result = crate::api::mutate_entry_content(
        request,
        target.revision,
        BridgeEntryContentMutation {
            kind: if target.deleting {
                BridgeEntryContentMutationKind::DeleteHistory
            } else {
                BridgeEntryContentMutationKind::RestoreHistory
            },
            id: target.entry_id.clone(),
            index: Some(target.index),
            name: None,
        },
        policy,
    )
    .map_err(crate::api::save_error_code)?;
    Ok(result.revision)
}

#[derive(Default)]
struct State {
    target: Option<crate::api::BridgeHistoryMutationTarget>,
    revision: Option<u64>,
    blocked: bool,
}
#[derive(Default)]
pub(crate) struct Receipt {
    state: Mutex<State>,
    busy: AtomicBool,
}
pub(crate) struct MutationLease<'a>(&'a AtomicBool);
impl Drop for MutationLease<'_> {
    fn drop(&mut self) {
        self.0.store(false, Ordering::SeqCst);
    }
}
impl Receipt {
    pub(crate) fn revision(&self) -> Option<u64> {
        self.state
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .revision
    }
    pub(crate) fn blocked(&self) -> bool {
        self.state.lock().unwrap_or_else(|e| e.into_inner()).blocked
    }
    pub(crate) fn accepts_target(
        &self,
        target: Option<&crate::api::BridgeHistoryMutationTarget>,
    ) -> bool {
        let state = self.state.lock().unwrap_or_else(|e| e.into_inner());
        state.revision.is_none() || state.target.as_ref() == target
    }

    pub(crate) fn record(&self, revision: u64) -> bool {
        let mut state = self.state.lock().unwrap_or_else(|e| e.into_inner());
        if state.blocked || state.revision.is_some() {
            return false;
        }
        if revision == 0 || revision > i64::MAX as u64 {
            state.blocked = true;
            return false;
        }
        state.revision = Some(revision);
        true
    }
    pub(crate) fn action(&self, staged: bool) -> Action {
        let mut state = self.state.lock().unwrap_or_else(|e| e.into_inner());
        if state.blocked || (staged && state.revision.is_none()) {
            state.blocked = true;
            return Action::RequireConfirmation;
        }
        if state.revision.is_some() {
            Action::PersistAccepted
        } else {
            Action::Submit
        }
    }
    pub(crate) fn failure(&self, code: &str) {
        let mut state = self.state.lock().unwrap_or_else(|e| e.into_inner());
        if code == "save_grant_unconfirmed" || state.revision.is_none()
            && matches!(
                code,
                "core_14"
                    | "core_15"
                    | "core_255"
                    | "mutation_unconfirmed"
                    | "workspace_unconfirmed"
                    | "credential_unconfirmed"
                    | "bridge_unavailable"
                    | "unknown"
            )
        {
            state.blocked = true;
        }
    }
    pub(crate) async fn retry_confirmed<A, AF, R, RF, L, LF>(
        &self,
        context: crate::api::BridgeSaveFailureContext,
        attempt: A,
        confirm_retry: R,
        current: L,
    ) -> crate::api::BridgeConfirmedMutationOutcome
    where
        A: Fn() -> AF,
        AF: Future<Output = crate::api::BridgeConfirmedMutationAttempt>,
        R: Fn(crate::api::BridgeMutationRetryNotice) -> RF,
        RF: Future<Output = bool>,
        L: Fn() -> LF,
        LF: Future<Output = bool>,
    {
        use crate::api::{
            BridgeConfirmedMutationOutcome as Outcome, BridgeMutationRetryNotice,
            BridgeSaveFailureAction as Save, BridgeSaveFailureContext as Context,
            is_backup_failure, save_failure_action,
        };
        while current().await {
            let result = attempt().await;
            if result.revoked || !current().await {
                return Outcome::Revoked;
            }
            if result.saved {
                return Outcome::Saved;
            }
            let accepted = self.revision().is_some();
            let code = result.failure.unwrap_or_else(|| "save_unconfirmed".into());
            let backup_failed = is_backup_failure(code.clone());
            let action = save_failure_action(accepted, code, context);
            match action {
                Save::Conflict => return Outcome::Conflict,
                Save::Retry | Save::RetryUnconfirmed
                    if (accepted || context == Context::Attachment) && !self.blocked() =>
                {
                    if !confirm_retry(BridgeMutationRetryNotice {
                        accepted,
                        unconfirmed: action == Save::RetryUnconfirmed,
                        backup_failed,
                    })
                    .await
                    {
                        return Outcome::Revoked;
                    }
                }
                _ => return Outcome::Failed,
            }
        }
        Outcome::Revoked
    }

    pub(crate) async fn run<E, EF, S, SF, A, AF, L, LF>(
        &self,
        staged: bool,
        history_target: Option<crate::api::BridgeHistoryMutationTarget>,
        execute: E,
        save: S,
        accepted: A,
        current: L,
    ) -> bool
    where
        E: Fn() -> EF,
        EF: Future<Output = BridgeMutationExecution>,
        S: Fn(u64) -> SF,
        SF: Future<Output = bool>,
        A: Fn(u64) -> AF,
        AF: Future<Output = ()>,
        L: Fn() -> LF,
        LF: Future<Output = bool>,
    {
        let Some(_busy) = self.reserve() else {
            return false;
        };
        self.run_reserved(staged, history_target, execute, save, accepted, current)
            .await
    }

    pub(crate) fn reserve(&self) -> Option<MutationLease<'_>> {
        (!self.busy.swap(true, Ordering::SeqCst)).then(|| MutationLease(&self.busy))
    }

    pub(crate) async fn run_reserved<E, EF, S, SF, A, AF, L, LF>(
        &self,
        staged: bool,
        history_target: Option<crate::api::BridgeHistoryMutationTarget>,
        execute: E,
        save: S,
        accepted: A,
        current: L,
    ) -> bool
    where
        E: Fn() -> EF,
        EF: Future<Output = BridgeMutationExecution>,
        S: Fn(u64) -> SF,
        SF: Future<Output = bool>,
        A: Fn(u64) -> AF,
        AF: Future<Output = ()>,
        L: Fn() -> LF,
        LF: Future<Output = bool>,
    {
        if !current().await {
            return false;
        }
        {
            // Bind the retry identity before execute can synchronously report acceptance.
            let mut state = self.state.lock().unwrap_or_else(|e| e.into_inner());
            if state.revision.is_some() && state.target != history_target {
                return false;
            }
            state.target = history_target;
        }
        match self.action(staged) {
            Action::RequireConfirmation => return false,
            Action::Submit => {
                let result = execute().await;
                if let Some(error) = result.failure {
                    self.failure(&error);
                    return false;
                }
                let Some(revision) = result.revision else {
                    self.failure("mutation_unconfirmed");
                    return false;
                };
                let fresh = self.record(revision);
                if !current().await {
                    return false;
                }
                if fresh {
                    accepted(revision).await;
                }
            }
            Action::PersistAccepted => {}
        }
        if !current().await || self.blocked() {
            return false;
        }
        let Some(revision) = self.revision() else {
            return false;
        };
        save(revision).await && current().await
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn history_save_retry_cannot_change_the_accepted_target() {
        use futures::executor::block_on;
        use std::future::ready;
        let receipt = Receipt::default();
        let target = crate::api::BridgeHistoryMutationTarget {
            host: 1,
            session: 2,
            epoch: 3,
            entry_id: "synthetic".to_owned(),
            deleting: false,
            index: 1,
            revision: 8,
        };
        let run = |target, save| {
            block_on(receipt.run(
                false,
                Some(target),
                || {
                    ready(BridgeMutationExecution {
                        revision: Some(9),
                        failure: None,
                    })
                },
                move |_| ready(save),
                |_| ready(()),
                || ready(true),
            ))
        };
        assert!(!run(target.clone(), false));
        let other = crate::api::BridgeHistoryMutationTarget {
            index: 2,
            ..target.clone()
        };
        assert!(!receipt.accepts_target(Some(&other)));
        assert!(!run(other, true));
        assert!(run(target, true));
    }

    #[test]
    fn failure_before_acceptance_cannot_request_a_save_retry() {
        use crate::api::{BridgeConfirmedMutationAttempt, BridgeConfirmedMutationOutcome};
        use futures::executor::block_on;
        use std::future::{Ready, ready};
        let receipt = Receipt::default();
        let result = block_on(receipt.retry_confirmed(
            crate::api::BridgeSaveFailureContext::Mutation,
            || {
                ready(BridgeConfirmedMutationAttempt {
                    saved: false,
                    revoked: false,
                    failure: Some("core_13".into()),
                })
            },
            |_| -> Ready<bool> { panic!("a retry requires an accepted revision") },
            || ready(true),
        ));
        assert!(matches!(result, BridgeConfirmedMutationOutcome::Failed));
    }

    #[test]
    fn accepted_revision_is_stable_and_unknown_unaccepted_mutation_blocks_retry() {
        let receipt = Receipt::default();
        assert!(receipt.record(4));
        assert!(!receipt.record(5));
        receipt.failure("core_15");
        assert_eq!(receipt.revision(), Some(4));
        assert!(!receipt.blocked());
        let receipt = Receipt::default();
        receipt.failure("mutation_unconfirmed");
        assert!(receipt.blocked());
        assert!(!receipt.record(3));
        let receipt = Receipt::default();
        receipt.failure("core_10");
        assert!(!receipt.blocked());
        assert!(matches!(receipt.action(true), Action::RequireConfirmation));
    }

    #[test]
    fn unconfirmed_grant_blocks_writing_an_accepted_edit_again() {
        let receipt = Receipt::default();
        assert!(receipt.record(7));
        receipt.failure("save_scope_unavailable");
        assert!(matches!(receipt.action(true), Action::PersistAccepted));
        receipt.failure("save_grant_unconfirmed");
        assert!(matches!(receipt.action(true), Action::RequireConfirmation));
        assert_eq!(receipt.revision(), Some(7));
    }

    #[test]
    fn failed_save_retries_only_the_accepted_draft_revision() {
        use futures::executor::block_on;
        use std::{cell::Cell, future::ready};

        let receipt = Receipt::default();
        let submits = Cell::new(0);
        let writes = Cell::new(0);
        for expected in [false, true] {
            let saved = block_on(receipt.run(
                receipt.revision().is_some(),
                None,
                || {
                    submits.set(submits.get() + 1);
                    ready(BridgeMutationExecution {
                        revision: Some(4),
                        failure: None,
                    })
                },
                |revision| {
                    assert_eq!(revision, 4);
                    writes.set(writes.get() + 1);
                    ready(writes.get() == 2)
                },
                |_| ready(()),
                || ready(true),
            ));
            assert_eq!(saved, expected);
        }
        assert_eq!(submits.get(), 1);
        assert_eq!(writes.get(), 2);
    }
}
