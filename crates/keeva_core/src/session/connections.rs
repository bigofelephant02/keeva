//! Remote connection registry and WebDAV credential operations on `Core`.
use super::*;

#[derive(Clone, Copy, PartialEq, Eq)]
pub(super) enum PendingConnectionMode {
    Create,
    Update,
}

pub(super) struct PendingConnection {
    pub(super) token: Token,
    pub(super) epoch: u64,
    pub(super) record: ConnectionRecord,
    pub(super) claimed: bool,
    pub(super) mode: PendingConnectionMode,
}

pub(super) struct RetiredConnectionWrite {
    pub(super) account: String,
    pub(super) mode: PendingConnectionMode,
}

impl Core {
    pub fn list_connections(&self) -> Vec<ConnectionSummary> {
        self.with(|state| {
            self.connections()
                .map(|store| {
                    store
                        .list()
                        .into_iter()
                        .filter(|record| {
                            record.kind != ConnectionKind::Dropbox
                                || state.connections.dropbox_app_key.is_some()
                        })
                        .map(|record| ConnectionSummary {
                            id: record.connection_id,
                            kind: record.kind,
                            display_name: record.display_name,
                        })
                        .collect()
                })
                .unwrap_or_default()
        })
    }

    pub fn add_webdav_connection(
        &self,
        display_name: String,
        base_url: String,
        username: Zeroizing<String>,
        password: Zeroizing<String>,
    ) -> Result<Reply, RemoteError> {
        self.with(|state| {
            if !state.access.started || state.access.stopped {
                return Err(RemoteError::NotStarted);
            }
            if state.connections.pending.is_some() || state.connections.dropbox_auth.active() {
                return Err(RemoteError::Busy);
            }
            let store = self.connections().ok_or(RemoteError::NotStarted)?;
            if !store.is_complete() {
                return Err(RemoteError::Storage);
            }
            let display_name = display_name.trim().to_owned();
            if display_name.is_empty() {
                return Err(RemoteError::InvalidConnection);
            }
            let base_url = crate::remote::normalize_webdav_base_url(&base_url)?;
            let mut secret = WebDavSecret {
                username: username.to_string(),
                password,
            };
            let encoded = serde_json::to_vec(&secret);
            secret.username.zeroize();
            let bytes = Zeroizing::new(encoded.map_err(|_| RemoteError::Storage)?);
            let connection_id = uuid::Uuid::new_v4().to_string();
            let account = format!("remote-connection-v1:{connection_id}");
            let token = state.tokens.issue(TokenOwner::ConnectionStore);
            state.connections.pending = Some(PendingConnection {
                token,
                epoch: state.epoch,
                claimed: false,
                mode: PendingConnectionMode::Create,
                record: ConnectionRecord {
                    connection_id,
                    kind: ConnectionKind::WebDav,
                    display_name,
                    webdav_base_url: Some(base_url),
                    dropbox_account_id: None,
                    keychain_account: account.clone(),
                },
            });
            Ok(Reply {
                http_tasks: Vec::new(),
                effects: vec![Effect::KeychainPut {
                    token,
                    account,
                    bytes,
                    policy: KeychainPolicy::WhenUnlockedThisDeviceOnly,
                }],
                events: Vec::new(),
            })
        })
    }

    /// Replace only the credential of an existing WebDAV connection.
    pub fn update_webdav_credentials(
        &self,
        connection_id: &str,
        username: Zeroizing<String>,
        password: Zeroizing<String>,
    ) -> Result<Reply, RemoteError> {
        self.with(|state| {
            if !state.access.started || state.access.stopped {
                return Err(RemoteError::NotStarted);
            }
            if state.connections.pending.is_some() || state.connections.dropbox_auth.active() {
                return Err(RemoteError::Busy);
            }
            let store = self.connections().ok_or(RemoteError::NotStarted)?;
            if !store.is_complete() {
                return Err(RemoteError::Storage);
            }
            let record = store.get(connection_id).ok_or(RemoteError::NotFound)?;
            if record.kind != ConnectionKind::WebDav {
                return Err(RemoteError::InvalidConnection);
            }
            state.revoke_background_restore(Some(connection_id));
            if state.connections.remote.connection_is_active(connection_id) {
                return Err(RemoteError::Busy);
            }
            let mut secret = WebDavSecret {
                username: username.to_string(),
                password,
            };
            // Reuse protocol validation without queuing a request or contacting the server.
            let validation = crate::remote::webdav::build_propfind_request(&record, &secret, "/");
            if validation.is_err() {
                secret.username.zeroize();
                return Err(RemoteError::InvalidConnection);
            }
            drop(validation);
            state.clear_inspected_remote_for_connection(connection_id);
            let encoded = serde_json::to_vec(&secret);
            secret.username.zeroize();
            let bytes = Zeroizing::new(encoded.map_err(|_| RemoteError::Storage)?);
            let account = record.keychain_account.clone();
            let token = state.tokens.issue(TokenOwner::ConnectionStore);
            state.connections.pending = Some(PendingConnection {
                token,
                epoch: state.epoch,
                claimed: false,
                mode: PendingConnectionMode::Update,
                record,
            });
            Ok(Reply {
                http_tasks: Vec::new(),
                effects: vec![Effect::KeychainPut {
                    token,
                    account,
                    bytes,
                    policy: KeychainPolicy::WhenUnlockedThisDeviceOnly,
                }],
                events: vec![],
            })
        })
    }

    pub fn delete_connection(&self, connection_id: &str) -> Result<Reply, RemoteError> {
        let result = self.with(|state| {
            if !state.access.started || state.access.stopped {
                return Err(RemoteError::NotStarted);
            }
            if state.connections.pending.is_some()
                || state.access.connection_is_active(connection_id)
                || state.connections.remote.connection_is_active(connection_id)
            {
                return Err(RemoteError::Busy);
            }
            let connections = self.connections().ok_or(RemoteError::NotStarted)?;
            let recent = self.recent().ok_or(RemoteError::NotStarted)?;
            if !connections.is_complete() || !recent.registrations_complete() {
                return Err(RemoteError::Storage);
            }
            if connections.get(connection_id).is_none() {
                return Err(RemoteError::NotFound);
            }
            let removed = connections
                .remove(connection_id)
                .map_err(|_| RemoteError::Storage)?
                .ok_or(RemoteError::NotFound)?;
            state.connections.remote.forget_connection(connection_id);
            state.clear_inspected_remote_for_connection(connection_id);
            let token = state.tokens.issue(TokenOwner::ConnectionDelete);
            state.connections.deletes.insert(token);
            let mut reply = Reply {
                http_tasks: Vec::new(),
                effects: vec![Effect::KeychainDelete {
                    token,
                    account: removed.keychain_account,
                }],
                events: vec![Event::ConnectionsChanged],
            };
            self.cleanup_deleted_connection_recent(state, recent, connection_id, &mut reply);
            if self
                .local_data
                .get()
                .is_some_and(|local| local.cache.remove_by_connection(connection_id).is_err())
            {
                reply
                    .events
                    .push(Event::ConnectionFailed(RemoteError::Storage));
            }
            Ok(reply)
        });
        result.map(|mut reply| {
            self.autofill_session_changed(&mut reply);
            reply
        })
    }

    fn cleanup_deleted_connection_recent(
        &self,
        state: &mut State,
        recent: &RecentVaults,
        connection_id: &str,
        reply: &mut Reply,
    ) {
        match recent.remove_by_connection(connection_id) {
            Ok(removed) => {
                for id in &removed.vault_ids {
                    state.access.suspended.remove(id);
                    state.access.invalidated.remove(id);
                    state.access.last_failure_op_id.remove(id);
                }
                self.release_access_refs(state, removed.retired_refs, reply);
                for account in removed.quick_unlock_accounts {
                    let token = state.tokens.issue(TokenOwner::ConnectionDelete);
                    state.connections.deletes.insert(token);
                    reply
                        .effects
                        .push(Effect::KeychainDelete { token, account });
                }
                if !removed.vault_ids.is_empty() {
                    reply.events.push(Event::AccessChanged);
                }
            }
            Err(_) => reply.events.push(Event::RecentSaveFailed),
        }
    }

    pub(super) fn finish_connection_store(
        &self,
        token: Token,
        result: Result<(), KeychainError>,
    ) -> Reply {
        self.with(|state| {
            let mut reply = Reply::default();
            if let Some(retired) = state.connections.retired_writes.remove(&token) {
                state.tokens.remove(token);
                if result.is_ok() && retired.mode == PendingConnectionMode::Create {
                    reply.effects.push(Effect::KeychainDelete {
                        token: state.token(),
                        account: retired.account,
                    });
                }
                return reply;
            }
            if !state
                .connections
                .pending
                .as_ref()
                .is_some_and(|pending| pending.token == token && pending.claimed)
            {
                return reply;
            }
            state.tokens.remove(token);
            let pending = state
                .connections
                .pending
                .take()
                .expect("checked pending connection");
            if result.is_err() {
                reply
                    .events
                    .push(Event::ConnectionFailed(RemoteError::Keychain));
                return reply;
            }
            if pending.epoch != state.epoch || state.access.stopped {
                if pending.mode == PendingConnectionMode::Create {
                    reply.effects.push(Effect::KeychainDelete {
                        token: state.token(),
                        account: pending.record.keychain_account,
                    });
                }
                return reply;
            }
            match pending.mode {
                PendingConnectionMode::Update => {
                    self.finish_connection_update(state, pending.record, &mut reply);
                }
                PendingConnectionMode::Create => {
                    self.finish_connection_create(state, pending.record, &mut reply);
                }
            }
            reply
        })
    }

    fn finish_connection_update(
        &self,
        state: &mut State,
        record: ConnectionRecord,
        reply: &mut Reply,
    ) {
        let unchanged = self.connections().is_some_and(|store| {
            store.is_complete() && store.get(&record.connection_id).as_ref() == Some(&record)
        });
        if !unchanged {
            reply
                .events
                .push(Event::ConnectionFailed(RemoteError::Storage));
            return;
        }
        let connection_id = record.connection_id;
        state.connections.remote.forget_connection(&connection_id);
        state.clear_inspected_remote_for_connection(&connection_id);
        reply.events.push(Event::ConnectionsChanged);
        reply.events.push(Event::ConnectionUpdated {
            id: connection_id.clone(),
        });
        if state.phase() == AccessPhase::Locked
            && let Some(v) = state.access.target.clone()
            && v.source.connection_id() == Some(connection_id.as_str())
            && v.unavailable_reason == Some(crate::recent::UnavailableReason::AuthExpired)
        {
            self.begin_retry_target(state, &v, reply);
            reply.events.push(Event::AccessChanged);
        } else {
            reply
                .events
                .push(Event::RemoteReauthorized { id: connection_id });
        }
    }

    fn finish_connection_create(
        &self,
        state: &mut State,
        record: ConnectionRecord,
        reply: &mut Reply,
    ) {
        let account = record.keychain_account.clone();
        let connection_id = record.connection_id.clone();
        let stored = self
            .connections()
            .is_some_and(|store| store.upsert(record.clone()).is_ok());
        if stored {
            reply.events.push(Event::ConnectionsChanged);
            reply
                .events
                .push(Event::ConnectionAdded { id: connection_id });
            match self.queue_remote_root_browse_locked(state, record) {
                Ok(remote_reply) => reply.append(remote_reply),
                Err(error) => reply.events.push(Event::RemoteBrowseFailed(error)),
            }
        } else {
            reply.effects.push(Effect::KeychainDelete {
                token: state.token(),
                account,
            });
            reply
                .events
                .push(Event::ConnectionFailed(RemoteError::Storage));
        }
    }
}
