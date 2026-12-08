//! Epoch-bound Dropbox authorization. No platform adapter owns this state.
use super::*;
use crate::remote::{DropboxSecret, dropbox};

#[derive(Default)]
pub(super) struct DropboxAuthState {
    pending: Option<PendingAuth>,
}
struct PendingAuth {
    token: Token,
    epoch: u64,
    phase: AuthPhase,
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
    pub(super) fn revoke(&mut self) {
        self.pending = None;
    }
    pub(super) fn owns(&self, outcome: &Outcome) -> bool {
        self.pending
            .as_ref()
            .is_some_and(|pending| match (outcome, &pending.phase) {
                (Outcome::WebAuthOpened { token, .. }, AuthPhase::Web(_)) => {
                    *token == pending.token
                }
                (
                    Outcome::HttpResponse { token, .. },
                    AuthPhase::Exchange | AuthPhase::Account { .. },
                ) => *token == pending.token,
                _ => false,
            })
    }
}

impl Core {
    pub fn begin_dropbox_auth(&self) -> Result<Reply, RemoteError> {
        let client_id = self
            .config
            .dropbox_client_id
            .as_deref()
            .filter(|value| !value.trim().is_empty())
            .ok_or(RemoteError::DropboxNotConfigured)?;
        self.with(|state| {
            if !state.access.started || state.access.stopped {
                return Err(RemoteError::NotStarted);
            }
            if state.dropbox_auth.active() || state.pending_connection.is_some() {
                return Err(RemoteError::Busy);
            }
            if !self
                .connections()
                .is_some_and(ConnectionsStore::is_complete)
            {
                return Err(RemoteError::Storage);
            }
            let (authorization, auth_url) = dropbox::Authorization::new(client_id)?;
            let token = state.token();
            state.dropbox_auth.pending = Some(PendingAuth {
                token,
                epoch: state.epoch,
                phase: AuthPhase::Web(authorization),
            });
            Ok(Reply {
                effects: vec![Effect::OpenWebAuth {
                    token,
                    auth_url,
                    callback_scheme: "keelune".into(),
                }],
                events: vec![],
            })
        })
    }

    pub(super) fn report_dropbox_auth(&self, outcome: Outcome, now_ms: u64) -> Reply {
        let token = match &outcome {
            Outcome::WebAuthOpened { token, .. } | Outcome::HttpResponse { token, .. } => *token,
            _ => return Reply::default(),
        };
        // Bounded parsing and the next phase share one state lock.
        // No network, disk or KDF operation executes in this transition.
        self.with(|state| {
            if state.active_http_tasks.contains_key(&token) {
                return Reply::default();
            }
            let Some(pending) = state
                .dropbox_auth
                .pending
                .take_if(|pending| pending.token == token)
            else {
                return Reply::default();
            };
            if state.epoch != pending.epoch || state.access.stopped {
                return Reply::default();
            }
            match (pending.phase, outcome) {
                (AuthPhase::Web(authorization), Outcome::WebAuthOpened { result, .. }) => {
                    let callback = match result {
                        Ok(callback) => callback,
                        Err(WebAuthError::Cancelled) => {
                            return Reply {
                                effects: vec![],
                                events: vec![Event::DropboxAuthCancelled],
                            };
                        }
                        Err(WebAuthError::Unsupported) => {
                            return Self::dropbox_auth_failure(RemoteError::Unsupported);
                        }
                        Err(WebAuthError::Failed) => {
                            return Self::dropbox_auth_failure(RemoteError::AuthExpired);
                        }
                    };
                    let Some(client_id) = self.config.dropbox_client_id.as_deref() else {
                        return Self::dropbox_auth_failure(RemoteError::DropboxNotConfigured);
                    };
                    match authorization.exchange(client_id, &callback) {
                        Ok(request) => Self::queue_dropbox_auth_http(
                            state,
                            pending.epoch,
                            AuthPhase::Exchange,
                            request,
                        ),
                        Err(error) => Self::dropbox_auth_failure(error),
                    }
                }
                (AuthPhase::Exchange, Outcome::HttpResponse { result, .. }) => {
                    match result
                        .map_err(super::remote::transport_error)
                        .and_then(|response| dropbox::parse_tokens(response, now_ms, None))
                    {
                        Ok((secret, Some(account_id))) => {
                            let request = dropbox::current_account_request(&secret);
                            Self::queue_dropbox_auth_http(
                                state,
                                pending.epoch,
                                AuthPhase::Account { secret, account_id },
                                request,
                            )
                        }
                        Ok((_, None)) => Self::dropbox_auth_failure(RemoteError::InvalidResponse),
                        Err(error) => Self::dropbox_auth_failure(error),
                    }
                }
                (
                    AuthPhase::Account { secret, account_id },
                    Outcome::HttpResponse { result, .. },
                ) => {
                    let display_name = match result
                        .map_err(super::remote::transport_error)
                        .and_then(|response| dropbox::parse_current_account(response, &account_id))
                    {
                        Ok(name) => name,
                        Err(error) => return Self::dropbox_auth_failure(error),
                    };
                    let bytes = match serde_json::to_vec(&secret) {
                        Ok(bytes) => Zeroizing::new(bytes),
                        Err(_) => return Self::dropbox_auth_failure(RemoteError::Storage),
                    };
                    if state.pending_connection.is_some() {
                        return Reply::default();
                    }
                    let connection_id = uuid::Uuid::new_v4().to_string();
                    let account = format!("remote-connection-v1:{connection_id}");
                    let token = state.token();
                    state.pending_connection = Some(PendingConnection {
                        token,
                        epoch: state.epoch,
                        claimed: false,
                        record: ConnectionRecord {
                            connection_id,
                            kind: ConnectionKind::Dropbox,
                            display_name,
                            webdav_base_url: None,
                            dropbox_account_id: Some(account_id),
                            keychain_account: account.clone(),
                        },
                    });
                    Reply {
                        effects: vec![Effect::KeychainPut {
                            token,
                            account,
                            bytes,
                            policy: KeychainPolicy::WhenUnlockedThisDeviceOnly,
                        }],
                        events: vec![],
                    }
                }
                _ => Reply::default(),
            }
        })
    }
    fn queue_dropbox_auth_http(
        state: &mut State,
        epoch: u64,
        phase: AuthPhase,
        request: HttpRequest,
    ) -> Reply {
        if state.epoch != epoch || state.access.stopped {
            return Reply::default();
        }
        let token = state.token();
        state.register_http_task(token, false);
        state.dropbox_auth.pending = Some(PendingAuth {
            token,
            epoch,
            phase,
        });
        Reply {
            effects: vec![Effect::HttpRequest { token, request }],
            events: vec![],
        }
    }
    fn dropbox_auth_failure(error: RemoteError) -> Reply {
        Reply {
            effects: vec![],
            events: vec![Event::ConnectionFailed(error)],
        }
    }
}
