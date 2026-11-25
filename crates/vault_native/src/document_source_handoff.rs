//! Owns candidates and adopted document sources independently of the UI.
use crate::api::{
    BridgeDocumentSource, BridgeReadError, adopt_vault_source, close_document_host,
    create_document_host, lock_vault_sessions, open_document_source,
};
use crate::creation_flow::{CreationWindow, FormOwner, drain_retired};
use std::{
    collections::BTreeSet,
    future::Future,
    marker::PhantomData,
    sync::{Arc, Mutex},
};

struct PendingSource<E, W: FnOnce(u64) -> Result<(), E>> {
    host: u64,
    withdraw: Option<W>,
    _error: PhantomData<fn() -> E>,
}

impl<E, W: FnOnce(u64) -> Result<(), E>> PendingSource<E, W> {
    fn withdraw(&mut self) -> Result<(), E> {
        self.withdraw
            .take()
            .map_or(Ok(()), |withdraw| withdraw(self.host))
    }
}

impl<E, W: FnOnce(u64) -> Result<(), E>> Drop for PendingSource<E, W> {
    fn drop(&mut self) {
        let _ = self.withdraw();
    }
}

/// Own one replacement from admission through publication. Every adapter
/// supplies a candidate host and a source capability; only the owner may
/// publish that pair. A stale read still withdraws its exact candidate.
pub(crate) async fn replace_source<
    T,
    E,
    F: Future<Output = bool>,
    P: Future<Output = Result<Option<T>, E>>,
>(
    current: impl Fn() -> F,
    reserve: impl FnOnce() -> Result<u64, E>,
    load: impl FnOnce(u64) -> Result<u64, E>,
    publish: impl FnOnce(u64, u64) -> P,
    withdraw: impl FnOnce(u64) -> Result<(), E>,
) -> Result<Option<T>, E> {
    if !current().await {
        return Ok(None);
    }
    let candidate = reserve()?;
    let mut pending = PendingSource {
        host: candidate,
        withdraw: Some(withdraw),
        _error: PhantomData,
    };
    let source = load(candidate);
    let result = if current().await {
        match source {
            Ok(source) => publish(candidate, source).await,
            Err(error) => Err(error),
        }
    } else {
        Ok(None)
    };
    if matches!(result, Ok(Some(_))) {
        pending.withdraw = None;
    } else {
        pending.withdraw()?;
    }
    result
}

#[derive(Default)]
pub(crate) struct Owner {
    state: Mutex<State>,
    creation_window: Arc<CreationWindow>,
    withdrawals: futures::lock::Mutex<()>,
}

#[derive(Default)]
struct State {
    creation: Option<Arc<FormOwner>>,
    opening: Option<u64>,
    active: Option<BridgeDocumentSource>,
    pending: BTreeSet<u64>,
    clipboard_pending: bool,
    retired_selections: BTreeSet<String>,
}

struct PendingWithdrawal<'a> {
    state: &'a Mutex<State>,
    clipboard: bool,
    selections: BTreeSet<String>,
}

impl Drop for PendingWithdrawal<'_> {
    fn drop(&mut self) {
        if !self.clipboard && self.selections.is_empty() {
            return;
        }
        // Dropping an async operation before its reply leaves its effects unconfirmed.
        let mut state = self.state.lock().unwrap_or_else(|error| error.into_inner());
        state.clipboard_pending |= self.clipboard;
        state.retired_selections.append(&mut self.selections);
    }
}

impl State {
    fn close(&mut self, host: u64) -> Result<(), BridgeReadError> {
        self.pending.insert(host);
        close_document_host(host)?;
        self.pending.remove(&host);
        Ok(())
    }

    fn retry(&mut self) -> Result<(), BridgeReadError> {
        let mut failed = None;
        for host in self.pending.clone() {
            if let Err(error) = self.close(host) {
                failed.get_or_insert(error);
            }
        }
        failed.map_or(Ok(()), Err)
    }

    fn cancel_open(&mut self) -> Result<(), BridgeReadError> {
        match self.opening.take() {
            Some(host) => self.close(host),
            None => Ok(()),
        }
    }
}

impl Owner {
    fn state(&self) -> Result<std::sync::MutexGuard<'_, State>, BridgeReadError> {
        self.state.lock().map_err(|_| BridgeReadError::Internal)
    }

    pub(crate) fn creation_form(&self) -> Result<Arc<FormOwner>, BridgeReadError> {
        let mut state = self.state()?;
        if let Some(previous) = state.creation.as_ref() {
            previous
                .withdraw(true)
                .map_err(|_| BridgeReadError::RetirementUnconfirmed)?;
        }
        let form = Arc::new(FormOwner::for_window(self.creation_window.clone()));
        state.creation = Some(form.clone());
        Ok(form)
    }

    pub(crate) async fn withdraw_creation<C, CF>(&self, release: C) -> Result<(), BridgeReadError>
    where
        C: Fn(String) -> CF,
        CF: Future<Output = bool>,
    {
        let cancelled = self
            .state()?
            .creation
            .take()
            .map_or(Ok(()), |form| form.withdraw(true));
        let released = drain_retired(Some(&self.creation_window), &release).await;
        cancelled
            .and(released)
            .map_err(|_| BridgeReadError::RetirementUnconfirmed)
    }

    pub(crate) fn current(&self) -> Result<Option<BridgeDocumentSource>, BridgeReadError> {
        Ok(self.state()?.active.clone())
    }

    pub(crate) fn withdraw_failed_unlock(
        &self,
        expected: &BridgeDocumentSource,
    ) -> Result<(), BridgeReadError> {
        let mut state = self.state()?;
        if state
            .active
            .as_ref()
            .is_some_and(|active| active == expected)
        {
            state.active = None;
            state.close(expected.host)?;
        }
        Ok(())
    }

    fn withdraw_candidate(&self, host: u64) -> Result<(), BridgeReadError> {
        let mut state = self.state()?;
        if state.opening == Some(host) {
            state.opening = None;
        } else if state
            .active
            .as_ref()
            .is_some_and(|active| active.host == host)
        {
            state.active = None;
        } else {
            return Ok(());
        }
        state.close(host)
    }

    pub(crate) fn retry(&self) -> Result<(), BridgeReadError> {
        self.state()?.retry()
    }

    pub(crate) fn retire(
        &self,
        retain: bool,
        observed: Option<String>,
    ) -> Result<(), BridgeReadError> {
        let mut state = self.state()?;
        state.clipboard_pending = true;
        if !retain {
            let selected = state
                .active
                .as_ref()
                .map(|source| source.selection.clone())
                .or(observed);
            if let Some(selected) = selected {
                state.retired_selections.insert(selected);
            }
        }
        let creation = state.creation.take().map_or(Ok(()), |form| {
            form.withdraw(true)
                .map_err(|_| BridgeReadError::RetirementUnconfirmed)
        });
        let retry = state.retry();
        let opening = state.cancel_open();
        let adopted = match (retain, state.active.as_ref().map(|active| active.host)) {
            (true, Some(host)) => lock_vault_sessions(host),
            (false, Some(host)) => {
                state.active = None;
                state.close(host)
            }
            (_, None) => Ok(()),
        };
        adopted.and(opening).and(retry).and(creation)
    }

    pub(crate) async fn finish_withdrawal<F, Fut, R, RFut, C, CFut>(
        &self,
        available: bool,
        replacement: Option<u64>,
        source_retired: bool,
        clear: F,
        release: R,
        release_creation: C,
    ) -> Result<(), BridgeReadError>
    where
        F: Fn() -> Fut,
        Fut: Future<Output = bool>,
        R: Fn(String) -> RFut,
        RFut: Future<Output = bool>,
        C: Fn(String) -> CFut,
        CFut: Future<Output = bool>,
    {
        let _serial = self.withdrawals.lock().await;
        let mut pending = {
            let mut state = self.state()?;
            if let Some(candidate) = replacement {
                if state.opening != Some(candidate) {
                    return Ok(());
                }
                if state.active.is_some() {
                    state.clipboard_pending = true;
                }
            }
            PendingWithdrawal {
                state: &self.state,
                clipboard: std::mem::take(&mut state.clipboard_pending),
                selections: std::mem::take(&mut state.retired_selections),
            }
        };
        let creation = drain_retired(Some(&self.creation_window), &release_creation).await;
        if pending.clipboard && (!available || clear().await) {
            pending.clipboard = false;
        }
        let locations: Vec<_> = pending.selections.iter().cloned().collect();
        for location in locations {
            if release(location.clone()).await {
                pending.selections.remove(&location);
            }
        }
        if source_retired && creation.is_ok() && !pending.clipboard && pending.selections.is_empty()
        {
            Ok(())
        } else {
            Err(BridgeReadError::RetirementUnconfirmed)
        }
    }

    pub(crate) async fn adopt<F, Fut, W, WFut, P, PFut>(
        &self,
        path: String,
        selection: String,
        current: F,
        withdraw: W,
        present: P,
    ) -> Result<Option<BridgeDocumentSource>, BridgeReadError>
    where
        F: Fn() -> Fut,
        Fut: Future<Output = bool>,
        W: FnOnce(u64) -> WFut,
        WFut: Future<Output = Result<(), BridgeReadError>>,
        P: FnOnce() -> PFut,
        PFut: Future<Output = bool>,
    {
        let current = &current;
        replace_source(
            current,
            || {
                let mut state = self.state()?;
                let retry = state.retry();
                retry.and(state.cancel_open())?;
                let host = create_document_host()?;
                state.opening = Some(host);
                Ok(host)
            },
            |candidate| open_document_source(candidate, path),
            |candidate, source| async move {
                let previous = {
                    let state = self.state()?;
                    if state.opening != Some(candidate) {
                        return Ok(None);
                    }
                    let previous = state.active.as_ref().map(|binding| binding.host);
                    crate::hosts().check_source_adoption(candidate, source, previous)?;
                    previous
                };
                withdraw(candidate).await?;
                if !current().await {
                    return Ok(None);
                }
                let binding = {
                    let mut state = self.state()?;
                    if state.opening != Some(candidate)
                        || state.active.as_ref().map(|binding| binding.host) != previous
                    {
                        return Ok(None);
                    }
                    adopt_vault_source(candidate, source, previous)?;
                    let binding = BridgeDocumentSource {
                        host: candidate,
                        source,
                        selection,
                    };
                    state.active = Some(binding.clone());
                    state.opening = None;
                    binding
                };
                if !current().await || !present().await || !current().await {
                    return Ok(None);
                }
                Ok((self.state()?.active.as_ref() == Some(&binding)).then_some(binding))
            },
            |candidate| self.withdraw_candidate(candidate),
        )
        .await
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{
        cell::{Cell, RefCell},
        future::{pending, ready},
        task::{Context, Waker},
    };

    #[test]
    fn cancelled_withdrawal_retries_only_effects_without_receipts() {
        for cancel_during_clipboard in [true, false] {
            let owner = Owner::default();
            owner.retire(false, Some("synthetic-a".into())).unwrap();
            owner.retire(false, Some("synthetic-b".into())).unwrap();
            let mut withdrawal = Box::pin(owner.finish_withdrawal(
                true,
                None,
                true,
                || async {
                    if cancel_during_clipboard {
                        pending::<()>().await;
                    }
                    true
                },
                |location| async move {
                    if location == "synthetic-b" {
                        pending::<()>().await;
                    }
                    true
                },
                |_| ready(true),
            ));
            assert!(
                withdrawal
                    .as_mut()
                    .poll(&mut Context::from_waker(Waker::noop()))
                    .is_pending()
            );
            drop(withdrawal);

            let cleared = Cell::new(false);
            let released = RefCell::new(Vec::new());
            futures::executor::block_on(owner.finish_withdrawal(
                true,
                None,
                true,
                || {
                    cleared.set(true);
                    ready(true)
                },
                |location| {
                    released.borrow_mut().push(location);
                    ready(true)
                },
                |_| ready(true),
            ))
            .unwrap();
            assert_eq!(cleared.get(), cancel_during_clipboard);
            assert_eq!(
                released.into_inner(),
                if cancel_during_clipboard {
                    vec!["synthetic-a", "synthetic-b"]
                } else {
                    vec!["synthetic-b"]
                }
            );
        }
    }

    #[test]
    fn unreadable_replacement_preserves_the_active_source_and_native_grants() {
        let owner = Owner::default();
        let previous = create_document_host().unwrap();
        let selected = BridgeDocumentSource {
            host: previous,
            source: 9,
            selection: "synthetic".into(),
        };
        owner.state().unwrap().active = Some(selected.clone());
        let directory = tempfile::tempdir().unwrap();
        let missing = directory.path().join("synthetic-missing.kdbx");
        let result = futures::executor::block_on(owner.adopt(
            missing.to_string_lossy().into_owned(),
            "replacement".into(),
            || std::future::ready(true),
            |_| -> std::future::Ready<Result<(), BridgeReadError>> {
                panic!("a failed read cannot withdraw the active source's grants")
            },
            || ready(true),
        ));
        assert!(result.is_err());
        assert!(owner.current().unwrap().as_ref() == Some(&selected));
        assert!(owner.state().unwrap().opening.is_none());
        assert!(crate::hosts().get(previous).is_ok());
        close_document_host(previous).unwrap();
    }

    #[cfg(target_os = "macos")]
    #[test]
    fn cancelled_adoption_withdraws_its_host_before_or_during_presentation() {
        let directory = tempfile::tempdir().unwrap();
        let path = directory.path().join("synthetic.kdbx");
        let mut db = keepass::db::Database::new();
        db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        db.save(
            &mut std::fs::File::create(&path).unwrap(),
            keepass::DatabaseKey::new().with_password("fixture-only"),
        )
        .unwrap();

        for cancel_before_publish in [true, false] {
            let owner = Owner::default();
            let candidate = Cell::new(None);
            let mut adoption = Box::pin(owner.adopt(
                path.to_str().unwrap().into(),
                "synthetic".into(),
                || ready(true),
                |host| {
                    candidate.set(Some(host));
                    async {
                        if cancel_before_publish {
                            pending::<()>().await;
                        }
                        Ok(())
                    }
                },
                pending::<bool>,
            ));
            assert!(
                adoption
                    .as_mut()
                    .poll(&mut Context::from_waker(Waker::noop()))
                    .is_pending()
            );
            let host = candidate.get().unwrap();
            assert!(crate::hosts().get(host).is_ok());
            assert_eq!(owner.current().unwrap().is_none(), cancel_before_publish);
            drop(adoption);
            assert!(crate::hosts().get(host).is_err());
            assert!(owner.current().unwrap().is_none());
            assert!(owner.state().unwrap().opening.is_none());
        }
    }

    #[test]
    fn failed_unlock_only_withdraws_the_exact_adopted_source() {
        let owner = Owner::default();
        let previous = create_document_host().unwrap();
        let host = create_document_host().unwrap();
        let active = BridgeDocumentSource {
            host,
            source: 9,
            selection: "synthetic".into(),
        };
        owner.state().unwrap().active = Some(active.clone());

        for stale in [
            BridgeDocumentSource {
                host: previous,
                ..active.clone()
            },
            BridgeDocumentSource {
                source: 8,
                ..active.clone()
            },
            BridgeDocumentSource {
                selection: "previous".into(),
                ..active.clone()
            },
        ] {
            owner.withdraw_failed_unlock(&stale).unwrap();
            assert!(owner.current().unwrap().as_ref() == Some(&active));
        }
        assert!(crate::hosts().get(previous).is_ok());
        owner.withdraw_failed_unlock(&active).unwrap();
        assert!(owner.current().unwrap().is_none());
        assert!(crate::hosts().get(host).is_err());
        close_document_host(previous).unwrap();
    }
}

#[derive(Default)]
pub(crate) struct SelectionIntents {
    pub(crate) manual: u64,
    pub(crate) startup: u64,
    pub(crate) startup_manual: u64,
    pub(crate) startup_window: i64,
    pub(crate) recent_list: u64,
    pub(crate) startup_recent_list: u64,
    pub(crate) recent_removals: usize,
}

impl SelectionIntents {
    pub(crate) fn owns_startup(&self, ticket: u64) -> bool {
        ticket != 0
            && self.startup == ticket
            && self.startup_manual == self.manual
            && self.startup_recent_list == self.recent_list
            && self.recent_removals == 0
    }
}

/// Owns the lock receipt until every requested withdrawal has returned.
/// A new selection or a newer lock fences all earlier replies.
#[derive(Default)]
pub(crate) struct WindowLock {
    generation: u64,
    pending: bool,
    pub(crate) event: Option<crate::api::BridgeWindowLockEvent>,
    interrupted: bool,
    authentication_epoch: u64,
    next_password_submission: u64,
    password_submission: Option<u64>,
    authentication: Option<u64>,
    conflict_exit: Option<u64>,
    conflict_exit_generation: u64,
}

impl WindowLock {
    pub(crate) fn begin_conflict_exit(&mut self) -> Result<Option<u64>, BridgeReadError> {
        if self.conflict_exit.is_some() {
            return Ok(None);
        }
        let ticket = self
            .conflict_exit_generation
            .checked_add(1)
            .ok_or(BridgeReadError::ResourceLimit)?;
        self.conflict_exit_generation = ticket;
        self.conflict_exit = Some(ticket);
        Ok(Some(ticket))
    }

    pub(crate) fn finish_conflict_exit(&mut self, ticket: u64) -> bool {
        if !self.owns_conflict_exit(ticket) {
            return false;
        }
        self.conflict_exit = None;
        true
    }

    pub(crate) fn owns_conflict_exit(&self, ticket: u64) -> bool {
        self.conflict_exit == Some(ticket)
    }

    pub(crate) fn invalidate_conflict_exit(&mut self) {
        self.conflict_exit = None;
    }

    pub(crate) fn begin(&mut self, host: Option<bool>) -> Result<u64, BridgeReadError> {
        self.generation = self
            .generation
            .checked_add(1)
            .ok_or(BridgeReadError::ResourceLimit)?;
        self.invalidate_conflict_exit();
        self.cancel_authentication();
        self.pending = true;
        self.event = None;
        self.observe(host);
        Ok(self.generation)
    }

    pub(crate) fn begin_background_lock(&mut self) -> Result<Option<u64>, BridgeReadError> {
        if self.password_submission.is_some() || self.authentication.is_some() {
            return self.begin(None).map(Some);
        }
        Ok(None)
    }

    pub(crate) fn begin_password_submission(&mut self) -> Result<Option<u64>, BridgeReadError> {
        if self.pending || self.password_submission.is_some() {
            return Ok(None);
        }
        let ticket = self
            .next_password_submission
            .checked_add(1)
            .ok_or(BridgeReadError::ResourceLimit)?;
        self.next_password_submission = ticket;
        self.password_submission = Some(ticket);
        Ok(Some(ticket))
    }

    pub(crate) fn finish_password_submission(&mut self, ticket: u64) {
        if self.password_submission == Some(ticket) {
            self.password_submission = None;
        }
    }

    pub(crate) fn begin_unlock_workflow(&mut self) -> Option<u64> {
        self.authentication_generation()?;
        self.retire_unlock_workflow();
        self.authentication_generation()
    }

    pub(crate) fn begin_authentication(&mut self, generation: u64) -> bool {
        if self.authentication_generation() != Some(generation) {
            return false;
        }
        self.authentication = Some(generation);
        true
    }

    pub(crate) fn finish_authentication(&mut self, generation: u64) {
        if self.authentication == Some(generation) {
            self.authentication = None;
        }
    }

    fn retire_unlock_workflow(&mut self) {
        self.authentication_epoch = self.authentication_epoch.saturating_add(1);
        self.authentication = None;
    }

    pub(crate) fn cancel_authentication(&mut self) {
        self.retire_unlock_workflow();
        self.password_submission = None;
    }

    pub(crate) fn observe(&mut self, receipt: Option<bool>) {
        self.interrupted |= receipt == Some(false);
    }

    pub(crate) fn reopened(&mut self) {
        self.cancel_authentication();
        self.pending = false;
        self.interrupted = false;
    }

    pub(crate) fn close_epoch(&self) -> Option<u64> {
        (!self.pending).then_some(self.authentication_epoch)
    }

    pub(crate) fn interrupted(&self) -> bool {
        self.interrupted
    }
    pub(crate) fn permits_authentication(&self) -> bool {
        !self.pending && !self.interrupted
    }
    pub(crate) fn authentication_generation(&self) -> Option<u64> {
        (self.permits_authentication() && self.authentication_epoch != u64::MAX)
            .then_some(self.authentication_epoch)
    }
    pub(crate) fn authentication_interrupted(&self, generation: u64) -> bool {
        self.authentication_epoch == generation && self.interrupted
    }
    pub(crate) fn owns(&self, ticket: u64) -> bool {
        self.pending && self.generation == ticket
    }
    pub(crate) fn completed_lock_epoch(&self, ticket: u64) -> Option<u64> {
        (self.generation == ticket && !self.pending && !self.interrupted)
            .then_some(self.authentication_epoch)
    }
    pub(crate) fn finish(
        &mut self,
        ticket: u64,
        confirmed: bool,
    ) -> crate::api::BridgeWindowLockOutcome {
        use crate::api::BridgeWindowLockOutcome::*;
        if !self.owns(ticket) {
            return Revoked;
        }
        self.pending = false;
        self.observe(Some(confirmed));
        if self.interrupted {
            Unconfirmed
        } else {
            Locked
        }
    }
}
