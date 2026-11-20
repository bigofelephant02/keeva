//! Owns candidates and adopted document sources independently of the UI.
use crate::api::{
    BridgeDocumentSource, BridgeReadError, adopt_vault_source, close_document_host,
    create_document_host, lock_vault_sessions, open_document_source,
};
use crate::creation_flow::{CreationWindow, FormOwner, drain_retired};
use std::{collections::BTreeSet, future::Future, sync::{Arc, Mutex}};

/// Own one replacement from admission through publication. Every adapter
/// supplies a candidate host and a source capability; only the owner may
/// publish that pair. A stale read still withdraws its exact candidate.
pub(crate) async fn replace_source<T, E, F: Future<Output = bool>, P: Future<Output = Result<Option<T>, E>>>(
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
    let source = load(candidate);
    let result = if current().await {
        match source {
            Ok(source) => publish(candidate, source).await,
            Err(error) => Err(error),
        }
    } else {
        Ok(None)
    };
    if !matches!(result, Ok(Some(_))) {
        withdraw(candidate)?;
    }
    result
}

#[derive(Default)]
pub(crate) struct Owner {
    state: Mutex<State>,
    creation_window: Arc<CreationWindow>,
    clipboard: futures::lock::Mutex<()>,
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
            previous.withdraw(true).map_err(|_| BridgeReadError::RetirementUnconfirmed)?;
        }
        let form = Arc::new(FormOwner::for_window(self.creation_window.clone()));
        state.creation = Some(form.clone());
        Ok(form)
    }

    pub(crate) async fn withdraw_creation<C, CF>(&self, release: C) -> Result<(), BridgeReadError>
    where C: Fn(String) -> CF, CF: Future<Output = bool> {
        let cancelled = self.state()?.creation.take().map_or(Ok(()), |form| form.withdraw(true));
        let released = drain_retired(Some(&self.creation_window), &release).await;
        cancelled.and(released).map_err(|_| BridgeReadError::RetirementUnconfirmed)
    }

    pub(crate) fn current(&self) -> Result<Option<BridgeDocumentSource>, BridgeReadError> {
        Ok(self.state()?.active.clone())
    }

    pub(crate) fn withdraw_failed_unlock(&self, expected: &BridgeDocumentSource) -> Result<(), BridgeReadError> {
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

    pub(crate) fn withdraw_active(&self, host: u64) -> Result<(), BridgeReadError> {
        let mut state = self.state()?;
        if state
            .active
            .as_ref()
            .is_some_and(|active| active.host == host)
        {
            state.active = None;
            state.close(host)?;
        }
        Ok(())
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
        let creation = state.creation.take().map_or(Ok(()), |form|
            form.withdraw(true).map_err(|_| BridgeReadError::RetirementUnconfirmed)
        );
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
        let _serial = self.clipboard.lock().await;
        let (clear_needed, locations) = {
            let mut state = self.state()?;
            if let Some(candidate) = replacement {
                if state.opening != Some(candidate) { return Ok(()); }
                if state.active.is_some() { state.clipboard_pending = true; }
            }
            (
                std::mem::take(&mut state.clipboard_pending),
                std::mem::take(&mut state.retired_selections),
            )
        };
        let creation = drain_retired(Some(&self.creation_window), &release_creation).await;
        let mut confirmed = source_retired && creation.is_ok();
        if clear_needed && available && !clear().await {
            self.state()?.clipboard_pending = true;
            confirmed = false;
        }
        for location in locations {
            if !release(location.clone()).await {
                self.state()?.retired_selections.insert(location);
                confirmed = false;
            }
        }
        if confirmed {
            Ok(())
        } else {
            Err(BridgeReadError::RetirementUnconfirmed)
        }
    }

    pub(crate) async fn adopt<F, Fut, W, WFut>(
        &self,
        path: String,
        selection: String,
        current: F,
        withdraw: W,
    ) -> Result<Option<BridgeDocumentSource>, BridgeReadError>
    where
        F: Fn() -> Fut,
        Fut: Future<Output = bool>,
        W: FnOnce(u64) -> WFut,
        WFut: Future<Output = Result<(), BridgeReadError>>,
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
                    if state.opening != Some(candidate) { return Ok(None); }
                    let previous = state.active.as_ref().map(|binding| binding.host);
                    crate::hosts().check_source_adoption(candidate, source, previous)?;
                    previous
                };
                withdraw(candidate).await?;
                if !current().await { return Ok(None); }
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
                Ok(Some(binding))
            },
            |candidate| {
                let mut state = self.state()?;
                if state.opening != Some(candidate) {
                    return Ok(());
                }
                state.opening = None;
                state.close(candidate)
            },
        )
        .await
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn unreadable_replacement_preserves_the_active_source_and_native_grants() {
        let owner = Owner::default();
        let previous = create_document_host().unwrap();
        let selected = BridgeDocumentSource { host: previous, source: 9, selection: "synthetic".into() };
        owner.state().unwrap().active = Some(selected.clone());
        let directory = tempfile::tempdir().unwrap();
        let missing = directory.path().join("synthetic-missing.kdbx");
        let result = futures::executor::block_on(owner.adopt(
            missing.to_string_lossy().into_owned(), "replacement".into(),
            || std::future::ready(true), |_| -> std::future::Ready<Result<(), BridgeReadError>> {
                panic!("a failed read cannot withdraw the active source's grants")
            },
        ));
        assert!(result.is_err());
        assert!(owner.current().unwrap().as_ref() == Some(&selected));
        assert!(owner.state().unwrap().opening.is_none());
        assert!(crate::hosts().get(previous).is_ok());
        close_document_host(previous).unwrap();
    }

    #[test]
    fn failed_unlock_only_withdraws_the_exact_adopted_source() {
        let owner = Owner::default();
        let previous = create_document_host().unwrap();
        let host = create_document_host().unwrap();
        let active = BridgeDocumentSource { host, source: 9, selection: "synthetic".into() };
        owner.state().unwrap().active = Some(active.clone());

        for stale in [
            BridgeDocumentSource { host: previous, ..active.clone() },
            BridgeDocumentSource { source: 8, ..active.clone() },
            BridgeDocumentSource { selection: "previous".into(), ..active.clone() },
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
}

impl SelectionIntents {
    pub(crate) fn owns_startup(&self, ticket: u64) -> bool {
        ticket != 0 && self.startup == ticket && self.startup_manual == self.manual
    }
}


/// Owns the lock receipt until every requested withdrawal has returned.
/// A new selection or a newer lock fences all earlier replies.
#[derive(Default)]
pub(crate) struct WindowLock {
    generation: u64,
    pending: bool,
    interrupted: bool,
    authentication_epoch: u64,
    next_password_submission: u64,
    password_submission: Option<u64>,
    authentication: Option<u64>,
}

impl WindowLock {
    pub(crate) fn begin(&mut self, host: Option<bool>) -> Result<u64, BridgeReadError> {
        self.generation = self.generation.checked_add(1).ok_or(BridgeReadError::ResourceLimit)?;
        self.cancel_authentication();
        self.pending = true;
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
        if self.pending || self.password_submission.is_some() { return Ok(None); }
        let ticket = self.next_password_submission.checked_add(1).ok_or(BridgeReadError::ResourceLimit)?;
        self.next_password_submission = ticket;
        self.password_submission = Some(ticket);
        Ok(Some(ticket))
    }

    pub(crate) fn finish_password_submission(&mut self, ticket: u64) {
        if self.password_submission == Some(ticket) { self.password_submission = None; }
    }

    pub(crate) fn begin_unlock_workflow(&mut self) -> Option<u64> {
        self.authentication_generation()?;
        self.retire_unlock_workflow();
        self.authentication_generation()
    }

    pub(crate) fn begin_authentication(&mut self, generation: u64) -> bool {
        if self.authentication_generation() != Some(generation) { return false; }
        self.authentication = Some(generation);
        true
    }

    pub(crate) fn finish_authentication(&mut self, generation: u64) {
        if self.authentication == Some(generation) { self.authentication = None; }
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

    pub(crate) fn interrupted(&self) -> bool { self.interrupted }
    pub(crate) fn permits_authentication(&self) -> bool { !self.pending && !self.interrupted }
    pub(crate) fn authentication_generation(&self) -> Option<u64> {
        (self.permits_authentication() && self.authentication_epoch != u64::MAX)
            .then_some(self.authentication_epoch)
    }
    pub(crate) fn authentication_interrupted(&self, generation: u64) -> bool {
        self.authentication_epoch == generation && self.interrupted
    }
    pub(crate) fn owns(&self, ticket: u64) -> bool { self.pending && self.generation == ticket }
    pub(crate) fn finish(&mut self, ticket: u64, confirmed: bool) -> crate::api::BridgeWindowLockOutcome {
        use crate::api::BridgeWindowLockOutcome::*;
        if !self.owns(ticket) { return Revoked; }
        self.pending = false;
        self.observe(Some(confirmed));
        if self.interrupted { Unconfirmed } else { Locked }
    }
}
