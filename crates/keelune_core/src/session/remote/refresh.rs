use super::http::Receipt;
use super::*;
use crate::http::{HttpError, HttpResponse};
use crate::remote::dropbox;

enum RefreshNext {
    Reply(Reply),
    Retry(PendingRemote),
    Failed(PendingRemote, RemoteError),
}

enum RefreshReceiptNext {
    Reply(Reply),
    Failed(PendingRefresh, RemoteError, Option<SystemErrorDetail>),
    Retry(Vec<PendingRemote>, Credential),
}

impl Core {
    pub(super) fn begin_remote_refresh(&self, mut pending: PendingRemote, now_ms: u64) -> Reply {
        let next = self.with(|state| {
            if state.epoch != pending.epoch
                || state.access.stopped
                || state.connections.dropbox_app_key.is_none()
            {
                return RefreshNext::Reply(Reply::default());
            }
            let connection_id = pending.connection.connection_id.clone();
            if let Some(refresh) = state.connections.remote.refreshes.get_mut(&connection_id) {
                refresh.waiting.push(pending);
                return RefreshNext::Reply(Reply::default());
            }
            if let Some(outcome) =
                Self::try_retry_refresh_credential(state, &connection_id, &mut pending)
            {
                return outcome;
            }
            Self::start_refresh_request(state, connection_id, pending)
        });
        match next {
            RefreshNext::Reply(reply) => reply,
            RefreshNext::Failed(pending, error) => self.fail_remote(pending, error, None, now_ms),
            RefreshNext::Retry(pending) => match Self::dropbox_request(&pending) {
                Ok(request) => self.start_remote_http(pending, request),
                Err(error) => self.fail_remote(pending, error, None, now_ms),
            },
        }
    }

    fn try_retry_refresh_credential(
        state: &mut State,
        connection_id: &str,
        pending: &mut PendingRemote,
    ) -> Option<RefreshNext> {
        let current = state
            .connections
            .remote
            .credentials
            .get(connection_id)
            .filter(|credential| credential.generation > pending.credential_generation)
            .cloned()?;
        pending.secret = Some(current.secret);
        pending.credential_generation = current.generation;
        pending.retried = true;
        let retry = match &pending.kind {
            RemoteKind::Write { owner_token, .. } => state.prepare_remote_write_retry(*owner_token),
            RemoteKind::CreateWrite { owner_token, .. } => {
                state.prepare_remote_create_write_retry(*owner_token)
            }
            _ => true,
        };
        if retry {
            Some(RefreshNext::Retry(std::mem::replace(
                pending,
                PendingRemote {
                    epoch: 0,
                    connection: pending.connection.clone(),
                    kind: RemoteKind::Browse {
                        folder_path: String::new(),
                        entries: Vec::new(),
                        pages: 0,
                        entry_count: 0,
                        cursor: None,
                    },
                    http: false,
                    secret: None,
                    credential_generation: 0,
                    retried: false,
                },
            )))
        } else {
            Some(RefreshNext::Reply(Reply::default()))
        }
    }

    fn start_refresh_request(
        state: &mut State,
        connection_id: String,
        pending: PendingRemote,
    ) -> RefreshNext {
        let Some(secret) = pending.secret.clone() else {
            return RefreshNext::Failed(pending, RemoteError::AuthExpired);
        };
        let Some(client_id) = state.connections.dropbox_app_key.as_deref() else {
            return RefreshNext::Failed(pending, RemoteError::DropboxNotConfigured);
        };
        let request = match dropbox::refresh_request(client_id, &secret) {
            Ok(request) => request,
            Err(error) => return RefreshNext::Failed(pending, error),
        };
        let token = state.tokens.issue(TokenOwner::Remote);
        state.connections.remote.refreshes.insert(
            connection_id,
            PendingRefresh {
                token,
                epoch: state.epoch,
                previous: secret,
                waiting: vec![pending],
                phase: RefreshPhase::Request,
                cancelled: false,
            },
        );
        let spec = state.register_http_task(token, request);
        RefreshNext::Reply(Reply {
            http_tasks: vec![spec],
            ..Default::default()
        })
    }

    pub(super) fn report_remote_refresh(&self, receipt: Receipt, now_ms: u64) -> Reply {
        let Some(token) = receipt_token(&receipt).filter(|_| {
            matches!(
                receipt,
                Receipt::HttpResponse { .. } | Receipt::KeychainStored { .. }
            )
        }) else {
            return Reply::default();
        };
        // Metadata parsing and phase publication are one atomic state transition.
        // Effects perform network and Keychain work only after this lock is released.
        let next = self.with(|state| match Self::take_refresh_for_receipt(state, token) {
            None => RefreshReceiptNext::Reply(Reply::default()),
            Some((connection_id, refresh)) => match receipt {
                Receipt::HttpResponse { result, detail, .. } => Self::handle_refresh_http_response(
                    state,
                    connection_id,
                    refresh,
                    result,
                    detail,
                    now_ms,
                ),
                Receipt::KeychainStored { result, .. } => {
                    Self::handle_refresh_keychain_stored(state, connection_id, refresh, result)
                }
                _ => RefreshReceiptNext::Reply(Reply::default()),
            },
        });
        match next {
            RefreshReceiptNext::Reply(reply) => reply,
            RefreshReceiptNext::Failed(refresh, error, detail) => {
                self.fail_refresh(refresh, error, detail, now_ms)
            }
            RefreshReceiptNext::Retry(waiting, credential) => {
                self.retry_waiting_after_refresh(waiting, credential, now_ms)
            }
        }
    }

    fn take_refresh_for_receipt(
        state: &mut State,
        token: Token,
    ) -> Option<(String, PendingRefresh)> {
        if state.connections.active_http_tasks.contains_key(&token) {
            return None;
        }
        let connection_id = state
            .connections
            .remote
            .refreshes
            .iter()
            .find(|(_, refresh)| refresh.token == token)
            .map(|(id, _)| id.clone())?;
        if state
            .connections
            .remote
            .refreshes
            .get(&connection_id)
            .is_some_and(|refresh| {
                matches!(refresh.phase, RefreshPhase::Persist { claimed: false, .. })
            })
        {
            return None;
        }
        let refresh = state.connections.remote.refreshes.remove(&connection_id)?;
        state.tokens.remove(token);
        if state.epoch != refresh.epoch
            || state.access.stopped
            || refresh.cancelled
            || state.connections.dropbox_app_key.is_none()
        {
            return None;
        }
        Some((connection_id, refresh))
    }

    fn handle_refresh_http_response(
        state: &mut State,
        connection_id: String,
        mut refresh: PendingRefresh,
        result: Result<HttpResponse, HttpError>,
        detail: Option<SystemErrorDetail>,
        now_ms: u64,
    ) -> RefreshReceiptNext {
        let (secret, account_id) =
            match result
                .map_err(|_| RemoteError::AuthExpired)
                .and_then(|response| {
                    dropbox::parse_tokens(response, now_ms, Some(&refresh.previous))
                        .map_err(|_| RemoteError::AuthExpired)
                }) {
                Ok(tokens) => tokens,
                Err(error) => return RefreshReceiptNext::Failed(refresh, error, detail),
            };
        if account_id.as_deref().is_some_and(|account| {
            Some(account) != refresh.waiting[0].connection.dropbox_account_id.as_deref()
        }) {
            return RefreshReceiptNext::Failed(refresh, RemoteError::AuthExpired, detail);
        }
        let Ok(bytes) = serde_json::to_vec(&secret).map(Zeroizing::new) else {
            return RefreshReceiptNext::Failed(refresh, RemoteError::AuthExpired, detail);
        };
        let token = state.tokens.issue(TokenOwner::Remote);
        let account = refresh.waiting[0].connection.keychain_account.clone();
        refresh.token = token;
        refresh.phase = RefreshPhase::Persist {
            secret,
            claimed: false,
        };
        state
            .connections
            .remote
            .refreshes
            .insert(connection_id, refresh);
        RefreshReceiptNext::Reply(Reply {
            effects: vec![Effect::KeychainPut {
                token,
                account,
                bytes,
                policy: KeychainPolicy::WhenUnlockedThisDeviceOnly,
            }],
            ..Default::default()
        })
    }

    fn handle_refresh_keychain_stored(
        state: &mut State,
        connection_id: String,
        refresh: PendingRefresh,
        result: Result<(), KeychainError>,
    ) -> RefreshReceiptNext {
        if result.is_err() {
            return RefreshReceiptNext::Failed(refresh, RemoteError::AuthExpired, None);
        }
        let Some(generation) = state
            .connections
            .remote
            .credentials
            .get(&connection_id)
            .map_or(Some(1), |credential| credential.generation.checked_add(1))
        else {
            return RefreshReceiptNext::Failed(refresh, RemoteError::AuthExpired, None);
        };
        let RefreshPhase::Persist {
            secret,
            claimed: true,
        } = refresh.phase
        else {
            return RefreshReceiptNext::Reply(Reply::default());
        };
        let credential = Credential { secret, generation };
        state
            .connections
            .remote
            .credentials
            .insert(connection_id, credential.clone());
        RefreshReceiptNext::Retry(refresh.waiting, credential)
    }

    fn retry_waiting_after_refresh(
        &self,
        waiting: Vec<PendingRemote>,
        credential: Credential,
        now_ms: u64,
    ) -> Reply {
        let mut reply = Reply::default();
        for mut pending in waiting {
            pending.secret = Some(credential.secret.clone());
            pending.credential_generation = credential.generation;
            if pending.http {
                pending.retried = true;
                let retry = self.with(|state| match &pending.kind {
                    RemoteKind::Write { owner_token, .. } => {
                        state.prepare_remote_write_retry(*owner_token)
                    }
                    RemoteKind::CreateWrite { owner_token, .. } => {
                        state.prepare_remote_create_write_retry(*owner_token)
                    }
                    _ => true,
                });
                if !retry {
                    continue;
                }
            }
            match Self::dropbox_request(&pending) {
                Ok(request) => reply.append(self.start_remote_http(pending, request)),
                Err(error) => reply.append(self.fail_remote(pending, error, None, now_ms)),
            }
        }
        reply
    }

    fn fail_refresh(
        &self,
        refresh: PendingRefresh,
        error: RemoteError,
        detail: Option<SystemErrorDetail>,
        now_ms: u64,
    ) -> Reply {
        let mut reply = Reply::default();
        for pending in refresh.waiting {
            reply.append(self.fail_remote(pending, error, detail, now_ms));
        }
        reply
    }
}
