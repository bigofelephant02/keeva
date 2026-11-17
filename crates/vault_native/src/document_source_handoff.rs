//! Owns candidates and adopted document sources independently of the UI.
use crate::api::{
    BridgeDocumentSource, BridgeReadError, adopt_vault_source, close_document_host,
    create_document_host, lock_vault_sessions, open_document_source,
};
use std::{collections::BTreeSet, future::Future, sync::Mutex};

#[derive(Default)]
pub(crate) struct Owner {
    state: Mutex<State>,
}

#[derive(Default)]
struct State {
    opening: Option<u64>,
    active: Option<BridgeDocumentSource>,
    pending: BTreeSet<u64>,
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

    pub(crate) fn current(&self) -> Result<Option<BridgeDocumentSource>, BridgeReadError> {
        Ok(self.state()?.active.clone())
    }

    pub(crate) fn close(&self, host: u64) -> Result<(), BridgeReadError> {
        let mut state = self.state()?;
        if state
            .active
            .as_ref()
            .is_some_and(|active| active.host == host)
        {
            state.active = None;
        }
        state.close(host)
    }

    pub(crate) fn retry(&self) -> Result<(), BridgeReadError> {
        self.state()?.retry()
    }

    pub(crate) fn retire(&self, retain: bool) -> Result<(), BridgeReadError> {
        let mut state = self.state()?;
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
        adopted.and(opening).and(retry)
    }

    pub(crate) async fn adopt<F, Fut>(
        &self,
        path: String,
        selection: String,
        current: F,
    ) -> Result<Option<BridgeDocumentSource>, BridgeReadError>
    where
        F: Fn() -> Fut,
        Fut: Future<Output = bool>,
    {
        if !current().await {
            return Ok(None);
        }
        let candidate = {
            let mut state = self.state()?;
            let retry = state.retry();
            retry.and(state.cancel_open())?;
            let host = create_document_host()?;
            state.opening = Some(host);
            host
        };
        let opened = open_document_source(candidate, path);
        let active = current().await;
        let mut state = self.state()?;
        if state.opening != Some(candidate) {
            return Ok(None);
        }
        let result = match (active, opened) {
            (false, _) => Ok(None),
            (true, Err(error)) => Err(error),
            (true, Ok(source)) => {
                let previous = state.active.as_ref().map(|binding| binding.host);
                adopt_vault_source(candidate, source, previous).map(|()| {
                    let binding = BridgeDocumentSource {
                        host: candidate,
                        source,
                        selection,
                    };
                    state.active = Some(binding.clone());
                    Some(binding)
                })
            }
        };
        state.opening = None;
        if !matches!(result, Ok(Some(_))) {
            state.close(candidate)?;
        }
        result
    }
}
