//! Accepted mutation receipts and retry admission outlive UI presentation state.
use crate::api::{BridgeMutationExecution, BridgeMutationRetryAction as Action};
use std::{
    future::Future,
    sync::{
        Mutex,
        atomic::{AtomicBool, Ordering},
    },
};
#[derive(Default)]
struct State {
    revision: Option<u64>,
    blocked: bool,
}
#[derive(Default)]
pub(crate) struct Receipt {
    state: Mutex<State>,
    busy: AtomicBool,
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
        if state.revision.is_none()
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
    pub(crate) async fn run<E, EF, S, SF, A, AF, L, LF>(
        &self,
        staged: bool,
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
        if self.busy.swap(true, Ordering::SeqCst) {
            return false;
        }
        struct Busy<'a>(&'a AtomicBool);
        impl Drop for Busy<'_> {
            fn drop(&mut self) {
                self.0.store(false, Ordering::SeqCst)
            }
        }
        let _busy = Busy(&self.busy);
        if !current().await {
            return false;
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
}
