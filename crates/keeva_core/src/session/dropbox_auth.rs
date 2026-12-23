//! Epoch-bound Dropbox authorization. No platform adapter owns this state.
use super::http::Receipt;
pub use super::*;
use crate::http::{HttpError, HttpRequest, HttpResponse};
use crate::remote::{DropboxSecret, dropbox};

pub const DROPBOX_WEB_AUTH_TIMEOUT_MS: u64 = 10 * 60 * 1000;

#[derive(Default)]
pub(super) struct DropboxAuthState {
    pending: Option<PendingAuth>,
}
struct PendingAuth {
    token: Token,
    epoch: u64,
    deadline_ms: Option<u64>,
    phase: AuthPhase,
    target: Option<ConnectionRecord>,
}
enum AuthPhase {
    Web(dropbox::Authorization),
    Exchange,
    Account {
        secret: DropboxSecret,
        account_id: String,
    },
}
impl DropboxAuthState {
    pub(super) fn active(&self) -> bool {
        self.pending.is_some()
    }
    pub(super) fn wake_at_ms(&self) -> Option<u64> {
        self.pending
            .as_ref()
            .and_then(|pending| pending.deadline_ms)
    }
    pub(super) fn reauthorizing(&self, connection_id: &str) -> bool {
        self.pending
            .as_ref()
            .and_then(|pending| pending.target.as_ref())
            .is_some_and(|record| record.connection_id == connection_id)
    }
    pub(super) fn revoke(&mut self, tokens: &mut TokenRegistry) -> Option<Token> {
        let token = self.pending.take().map(|pending| pending.token);
        if let Some(token) = token {
            tokens.remove(token);
        }
        token
    }
    pub(super) fn expire_if_due(&mut self, tokens: &mut TokenRegistry, now_ms: u64) -> bool {
        let due = self
            .pending
            .as_ref()
            .and_then(|pending| pending.deadline_ms)
            .is_some_and(|deadline| now_ms >= deadline);
        if due {
            self.revoke(tokens);
        }
        due
    }
    pub(super) fn revoke_disabled(&mut self, tokens: &mut TokenRegistry) -> Option<Token> {
        self.revoke(tokens)
    }

    pub(super) fn owns(&self, outcome: &Outcome) -> bool {
        self.pending
            .as_ref()
            .is_some_and(|pending| match (outcome, &pending.phase) {
                (Outcome::WebAuthOpened { token, .. }, AuthPhase::Web(_)) => {
                    *token == pending.token
                }
                _ => false,
            })
    }

    pub(super) fn owns_http(&self, token: Token) -> bool {
        self.pending.as_ref().is_some_and(|pending| {
            matches!(
                pending.phase,
                AuthPhase::Exchange | AuthPhase::Account { .. }
            ) && token == pending.token
        })
    }
}

impl Core {
    pub fn copy_dropbox_redirect_uri(&self) -> Reply {
        self.with(|state| {
            if state.access.stopped {
                return Reply::default();
            }
            state.queue_clipboard_write(
                Zeroizing::new(dropbox::REDIRECT_URI.to_owned()),
                ClipboardSource::Entry,
                ClipboardField::Custom("Redirect URI".to_owned()),
                None,
            )
        })
    }

    pub fn begin_dropbox_auth(&self) -> Result<Reply, RemoteError> {
        self.begin_dropbox_auth_for(None)
    }

    pub fn reauthorize_dropbox_connection(
        &self,
        connection_id: &str,
    ) -> Result<Reply, RemoteError> {
        self.begin_dropbox_auth_for(Some(connection_id))
    }

    fn begin_dropbox_auth_for(&self, connection_id: Option<&str>) -> Result<Reply, RemoteError> {
        self.with(|state| self.begin_dropbox_auth_locked(state, connection_id))
    }

    pub(super) fn begin_dropbox_auth_locked(
        &self,
        state: &mut State,
        connection_id: Option<&str>,
    ) -> Result<Reply, RemoteError> {
        let client_id = state
            .connections
            .dropbox_app_key
            .as_deref()
            .ok_or(RemoteError::DropboxNotConfigured)?
            .to_owned();
        if !state.access.started || state.access.stopped {
            return Err(RemoteError::NotStarted);
        }
        if state.connections.dropbox_auth.active() || state.connections.pending.is_some() {
            return Err(RemoteError::Busy);
        }
        if !self
            .connections()
            .is_some_and(ConnectionsStore::is_complete)
        {
            return Err(RemoteError::Storage);
        }
        let target = connection_id
            .map(|id| {
                let record = self
                    .connections()
                    .and_then(|store| store.get(id))
                    .ok_or(RemoteError::NotFound)?;
                if record.kind != ConnectionKind::Dropbox || record.dropbox_account_id.is_none() {
                    return Err(RemoteError::InvalidConnection);
                }
                state.revoke_background_restore(Some(id));
                if state.connections.remote.connection_is_active(id) {
                    return Err(RemoteError::Busy);
                }
                Ok(record)
            })
            .transpose()?;
        let (authorization, auth_url) = dropbox::Authorization::new(&client_id)?;
        let token = state.tokens.issue(TokenOwner::DropboxAuth);
        let deadline_ms = self
            .clock
            .wall_ms()
            .saturating_add(DROPBOX_WEB_AUTH_TIMEOUT_MS);
        state.connections.dropbox_auth.pending = Some(PendingAuth {
            token,
            epoch: state.epoch,
            deadline_ms: Some(deadline_ms),
            phase: AuthPhase::Web(authorization),
            target,
        });
        let mut effects = Vec::with_capacity(2);
        if let Some(wake) = state.wake() {
            effects.push(wake);
        }
        effects.push(Effect::OpenWebAuth {
            token,
            auth_url,
            callback_scheme: "keeva".into(),
        });
        Ok(Reply {
            effects,
            ..Default::default()
        })
    }

    pub fn cancel_dropbox_auth(&self) -> Reply {
        self.track_access(|| {
            self.with(|state| {
                let Some(token) = state.connections.dropbox_auth.revoke(&mut state.tokens) else {
                    return Reply::default();
                };
                state.connections.active_http_tasks.remove(&token);
                Reply {
                    events: vec![Event::DropboxAuthCancelled],
                    effects: state.wake().into_iter().collect(),
                    ..Default::default()
                }
            })
        })
    }

    pub(super) fn report_dropbox_auth(&self, outcome: Outcome, now_ms: u64) -> Reply {
        let Ok(receipt) = Receipt::try_from(outcome) else {
            return Reply::default();
        };
        self.report_dropbox_receipt(receipt, now_ms)
    }

    pub(super) fn report_dropbox_http(
        &self,
        token: Token,
        result: Result<HttpResponse, HttpError>,
        detail: Option<SystemErrorDetail>,
        now_ms: u64,
    ) -> Reply {
        self.report_dropbox_receipt(
            Receipt::HttpResponse {
                token,
                result,
                detail,
            },
            now_ms,
        )
    }

    fn report_dropbox_receipt(&self, receipt: Receipt, now_ms: u64) -> Reply {
        let token = match &receipt {
            Receipt::WebAuthOpened { token, .. } | Receipt::HttpResponse { token, .. } => *token,
            _ => return Reply::default(),
        };
        // Bounded parsing and the next phase share one state lock.
        // No network, disk or KDF operation executes in this transition.
        self.with(|state| {
            if state.connections.active_http_tasks.contains_key(&token) {
                return Reply::default();
            }
            let Some(pending) = state
                .connections
                .dropbox_auth
                .pending
                .take_if(|pending| pending.token == token)
            else {
                return Reply::default();
            };
            state.tokens.remove(token);
            if state.epoch != pending.epoch
                || state.access.stopped
                || state.connections.dropbox_app_key.is_none()
            {
                return Reply::default();
            }
            match (pending.phase, receipt) {
                (AuthPhase::Web(authorization), Receipt::WebAuthOpened { result, .. }) => {
                    let callback = match result {
                        Ok(callback) => callback,
                        Err(WebAuthError::Cancelled) => {
                            return Reply {
                                events: vec![Event::DropboxAuthCancelled],
                                ..Default::default()
                            };
                        }
                        Err(WebAuthError::Unsupported) => {
                            return Self::dropbox_auth_failure(RemoteError::Unsupported, None);
                        }
                        Err(WebAuthError::Failed) => {
                            return Self::dropbox_auth_failure(RemoteError::AuthExpired, None);
                        }
                    };
                    if pending
                        .deadline_ms
                        .is_some_and(|deadline| now_ms >= deadline)
                    {
                        return Self::dropbox_auth_failure(RemoteError::AuthExpired, None);
                    }
                    let Some(client_id) = state.connections.dropbox_app_key.as_deref() else {
                        return Self::dropbox_auth_failure(RemoteError::DropboxNotConfigured, None);
                    };
                    match authorization.exchange(client_id, &callback) {
                        Ok(request) => Self::queue_dropbox_auth_http(
                            state,
                            pending.epoch,
                            pending.target,
                            AuthPhase::Exchange,
                            request,
                        ),
                        Err(error) => Self::dropbox_auth_failure(error, None),
                    }
                }
                (AuthPhase::Exchange, Receipt::HttpResponse { result, detail, .. }) => match result
                    .map_err(super::remote::transport_error)
                    .and_then(|response| dropbox::parse_tokens(response, now_ms, None))
                {
                    Ok((secret, Some(account_id))) => {
                        if pending.target.as_ref().is_some_and(|record| {
                            record.dropbox_account_id.as_deref() != Some(account_id.as_str())
                        }) {
                            return Self::dropbox_auth_failure(RemoteError::AuthExpired, detail);
                        }
                        let request = dropbox::current_account_request(&secret);
                        Self::queue_dropbox_auth_http(
                            state,
                            pending.epoch,
                            pending.target,
                            AuthPhase::Account { secret, account_id },
                            request,
                        )
                    }
                    Ok((_, None)) => {
                        Self::dropbox_auth_failure(RemoteError::InvalidResponse, detail)
                    }
                    Err(error) => Self::dropbox_auth_failure(error, detail),
                },
                (
                    AuthPhase::Account { secret, account_id },
                    Receipt::HttpResponse { result, detail, .. },
                ) => {
                    let display_name = match result
                        .map_err(super::remote::transport_error)
                        .and_then(|response| dropbox::parse_current_account(response, &account_id))
                    {
                        Ok(name) => name,
                        Err(error) => return Self::dropbox_auth_failure(error, detail),
                    };
                    let bytes = match serde_json::to_vec(&secret) {
                        Ok(bytes) => Zeroizing::new(bytes),
                        Err(_) => return Self::dropbox_auth_failure(RemoteError::Storage, detail),
                    };
                    if state.connections.pending.is_some() {
                        return Reply::default();
                    }
                    let (record, mode) = if let Some(record) = pending.target {
                        if record.dropbox_account_id.as_deref() != Some(account_id.as_str()) {
                            return Self::dropbox_auth_failure(RemoteError::AuthExpired, detail);
                        }
                        (record, PendingConnectionMode::Update)
                    } else {
                        let connection_id = uuid::Uuid::new_v4().to_string();
                        let account = format!("remote-connection-v1:{connection_id}");
                        (
                            ConnectionRecord {
                                connection_id,
                                kind: ConnectionKind::Dropbox,
                                display_name,
                                webdav_base_url: None,
                                dropbox_account_id: Some(account_id),
                                keychain_account: account,
                            },
                            PendingConnectionMode::Create,
                        )
                    };
                    let account = record.keychain_account.clone();
                    let token = state.tokens.issue(TokenOwner::ConnectionStore);
                    state.connections.pending = Some(PendingConnection {
                        token,
                        epoch: state.epoch,
                        claimed: false,
                        mode,
                        record,
                    });
                    Reply {
                        effects: vec![Effect::KeychainPut {
                            token,
                            account,
                            bytes,
                            policy: KeychainPolicy::WhenUnlockedThisDeviceOnly,
                        }],
                        ..Default::default()
                    }
                }
                _ => Reply::default(),
            }
        })
    }
    fn queue_dropbox_auth_http(
        state: &mut State,
        epoch: u64,
        target: Option<ConnectionRecord>,
        phase: AuthPhase,
        request: HttpRequest,
    ) -> Reply {
        if state.epoch != epoch
            || state.access.stopped
            || state.connections.dropbox_app_key.is_none()
        {
            return Reply::default();
        }
        let token = state.tokens.issue(TokenOwner::DropboxAuth);
        let spec = state.register_http_task(token, request);
        state.connections.dropbox_auth.pending = Some(PendingAuth {
            token,
            epoch,
            deadline_ms: None,
            phase,
            target,
        });
        Reply {
            http_tasks: vec![spec],
            ..Default::default()
        }
    }
    fn dropbox_auth_failure(error: RemoteError, _detail: Option<SystemErrorDetail>) -> Reply {
        Reply {
            events: vec![Event::ConnectionFailed(error)],
            ..Default::default()
        }
    }
}
