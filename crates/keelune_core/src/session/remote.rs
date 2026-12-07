//! Remote source operations at the authenticated session boundary.
use std::collections::HashMap;

use keelune_platform::{HttpError, HttpRequest};

use super::*;
use crate::connections::{ConnectionKind, ConnectionRecord};
use crate::remote::{
    RemoteBrowse, SourceSelection, VaultSource,
    webdav::{self, WebDavError},
};

#[derive(Default)]
pub(super) struct RemoteState {
    pending: HashMap<Token, PendingRemote>,
    browse: Option<RemoteBrowse>,
}

struct PendingRemote {
    epoch: u64,
    connection: ConnectionRecord,
    kind: RemoteKind,
    http: bool,
}

enum RemoteKind {
    Browse {
        folder_path: String,
    },
    Read {
        owner_token: Token,
        source: VaultSource,
        owner: ReadOwner,
    },
    Write {
        owner_token: Token,
        source: VaultSource,
        version: crate::remote::RemoteVersion,
        bytes: Zeroizing<Vec<u8>>,
    },
}

#[derive(Clone, Copy)]
enum ReadOwner {
    Access,
    Save,
}

impl RemoteState {
    pub(super) fn write_owner(&self, token: Token) -> Option<Token> {
        match &self.pending.get(&token)?.kind {
            RemoteKind::Write { owner_token, .. } => Some(*owner_token),
            _ => None,
        }
    }

    pub(super) fn revoke(&mut self) {
        self.pending.clear();
        self.browse = None;
    }

    pub(super) fn connection_is_active(&self, connection_id: &str) -> bool {
        self.pending
            .values()
            .any(|pending| pending.connection.connection_id == connection_id)
    }

    pub(super) fn owns(&self, outcome: &Outcome) -> bool {
        match outcome {
            Outcome::KeychainRead { token, .. } => {
                self.pending.get(token).is_some_and(|pending| !pending.http)
            }
            Outcome::HttpResponse { token, .. } => {
                self.pending.get(token).is_some_and(|pending| pending.http)
            }
            _ => false,
        }
    }
}

pub(super) fn protocol_error(error: WebDavError) -> RemoteError {
    match error {
        WebDavError::InvalidPath => RemoteError::InvalidPath,
        WebDavError::InvalidConnection => RemoteError::InvalidConnection,
        WebDavError::InvalidResponse => RemoteError::InvalidResponse,
        WebDavError::TooLarge => RemoteError::TooLarge,
        WebDavError::AuthExpired => RemoteError::AuthExpired,
        WebDavError::NotFound => RemoteError::NotFound,
        WebDavError::NetworkUnavailable | WebDavError::OutcomeUncertain => {
            RemoteError::NetworkUnavailable
        }
        WebDavError::Conflict | WebDavError::Unsupported => RemoteError::Unsupported,
    }
}

fn transport_error(error: HttpError) -> RemoteError {
    match error {
        HttpError::InvalidUrl => RemoteError::InvalidUrl,
        HttpError::PlaintextDisallowed => RemoteError::InsecureTransport,
        HttpError::Tls => RemoteError::TlsFailed,
        HttpError::TooLarge => RemoteError::TooLarge,
        HttpError::Network
        | HttpError::Timeout
        | HttpError::TooManyRedirects
        | HttpError::OutcomeUncertain => RemoteError::NetworkUnavailable,
        HttpError::Unsupported => RemoteError::Unsupported,
    }
}

pub(super) fn open_error(error: RemoteError) -> OpenError {
    match error {
        RemoteError::NotFound => OpenError::NotFound,
        RemoteError::AuthExpired => OpenError::PermissionDenied,
        RemoteError::TooLarge => OpenError::Read(ReadError::TooLarge),
        RemoteError::Unsupported => OpenError::Unsupported,
        _ => OpenError::Io,
    }
}

pub(super) fn file_error(error: RemoteError) -> FileError {
    match error {
        RemoteError::NotFound => FileError::NotFound,
        RemoteError::AuthExpired => FileError::PermissionDenied,
        RemoteError::TooLarge => FileError::TooLarge,
        RemoteError::Unsupported => FileError::Unsupported,
        _ => FileError::Io,
    }
}

impl Core {
    fn webdav_connection(&self, connection_id: &str) -> Result<ConnectionRecord, RemoteError> {
        let local = self.local_data.get().ok_or(RemoteError::NotStarted)?;
        let connection = local
            .connections
            .get(connection_id)
            .ok_or(RemoteError::NotFound)?;
        if connection.kind != ConnectionKind::WebDav {
            return Err(RemoteError::Unsupported);
        }
        Ok(connection)
    }

    fn queue_remote(
        &self,
        state: &mut State,
        connection: ConnectionRecord,
        kind: RemoteKind,
    ) -> Effect {
        let token = state.token();
        let account = connection.keychain_account.clone();
        state.remote.pending.insert(
            token,
            PendingRemote {
                epoch: state.epoch,
                connection,
                kind,
                http: false,
            },
        );
        Effect::KeychainGet {
            token,
            account,
            prompt: "Read remote connection credential".into(),
        }
    }

    pub(super) fn queue_remote_read(
        &self,
        state: &mut State,
        owner_token: Token,
        source: VaultSource,
    ) -> Result<Effect, RemoteError> {
        self.queue_remote_read_owned(state, owner_token, source, ReadOwner::Access)
    }

    pub(super) fn queue_remote_save_read(
        &self,
        state: &mut State,
        owner_token: Token,
        source: VaultSource,
    ) -> Result<Effect, RemoteError> {
        self.queue_remote_read_owned(state, owner_token, source, ReadOwner::Save)
    }

    fn queue_remote_read_owned(
        &self,
        state: &mut State,
        owner_token: Token,
        source: VaultSource,
        owner: ReadOwner,
    ) -> Result<Effect, RemoteError> {
        let VaultSource::WebDav {
            connection_id,
            remote_path,
        } = &source
        else {
            return Err(RemoteError::Unsupported);
        };
        let connection = self.webdav_connection(connection_id)?;
        webdav::normalize_path(&connection, remote_path).map_err(protocol_error)?;
        Ok(self.queue_remote(
            state,
            connection,
            RemoteKind::Read {
                owner_token,
                source,
                owner,
            },
        ))
    }

    pub(super) fn queue_remote_save_write(
        &self,
        state: &mut State,
        owner_token: Token,
        source: VaultSource,
        version: Option<crate::remote::RemoteVersion>,
        bytes: Zeroizing<Vec<u8>>,
    ) -> Result<Effect, save::Error> {
        let version = version.ok_or(save::Error::Unsupported)?;
        let VaultSource::WebDav {
            connection_id,
            remote_path,
        } = &source
        else {
            return Err(save::Error::Unsupported);
        };
        let connection = self
            .webdav_connection(connection_id)
            .map_err(|error| save::Error::Read(file_error(error)))?;
        webdav::normalize_path(&connection, remote_path)
            .map_err(|error| save::Error::Read(file_error(protocol_error(error))))?;
        Ok(self.queue_remote(
            state,
            connection,
            RemoteKind::Write {
                owner_token,
                source,
                version,
                bytes,
            },
        ))
    }

    pub fn browse_remote_folder(
        &self,
        connection_id: &str,
        folder_path: &str,
    ) -> Result<Reply, RemoteError> {
        let connection = self.webdav_connection(connection_id)?;
        let folder_path =
            webdav::normalize_path(&connection, folder_path).map_err(protocol_error)?;
        self.with(|state| {
            if !state.access.started || state.access.stopped {
                return Err(RemoteError::NotStarted);
            }
            if state.remote.connection_is_active(connection_id) {
                return Err(RemoteError::Busy);
            }
            let effect = self.queue_remote(state, connection, RemoteKind::Browse { folder_path });
            Ok(Reply {
                effects: vec![effect],
                events: vec![],
            })
        })
    }

    pub fn remote_browse(&self) -> Option<RemoteBrowse> {
        self.with(|state| state.remote.browse.clone())
    }

    pub fn open_remote_vault(
        &self,
        mut selection: SourceSelection,
        _now_ms: u64,
    ) -> Result<Reply, RemoteError> {
        let VaultSource::WebDav {
            connection_id,
            remote_path,
        } = &mut selection.source
        else {
            return Err(RemoteError::Unsupported);
        };
        let connection = self.webdav_connection(connection_id)?;
        *remote_path = webdav::normalize_path(&connection, remote_path).map_err(protocol_error)?;
        self.with(|state| {
            if !state.access.started || state.access.stopped {
                return Err(RemoteError::NotStarted);
            }
            if !matches!(state.phase(), AccessPhase::Welcome | AccessPhase::Locked) {
                return Err(RemoteError::Busy);
            }
            Ok(())
        })?;
        Ok(self.begin_remote_open(selection))
    }

    pub(super) fn cache_authenticated_remote(
        &self,
        target: &RecentVault,
        remote_version: Option<crate::remote::RemoteVersion>,
        ciphertext: &[u8],
        now_ms: u64,
        reply: &mut Reply,
    ) {
        let metadata = crate::remote::cache::CacheMetadata {
            vault_id: target.id.clone(),
            source: target.source.clone(),
            remote_version,
            updated_at_ms: now_ms,
        };
        if self
            .local_data
            .get()
            .is_some_and(|local| local.cache.put(&metadata, ciphertext).is_err())
        {
            reply
                .events
                .push(Event::ConnectionFailed(RemoteError::Storage));
        }
    }

    pub(super) fn report_remote_receipt(&self, outcome: Outcome, now_ms: u64) -> Reply {
        let token = match &outcome {
            Outcome::KeychainRead { token, .. } | Outcome::HttpResponse { token, .. } => *token,
            _ => return Reply::default(),
        };
        let pending = self.with(|state| {
            if state
                .remote
                .pending
                .get(&token)
                .is_some_and(|pending| pending.http)
                && state.active_http_tasks.contains_key(&token)
            {
                return None;
            }
            state.remote.pending.remove(&token)
        });
        let Some(pending) = pending else {
            return Reply::default();
        };
        if self.with(|state| state.epoch != pending.epoch || state.access.stopped) {
            return Reply::default();
        }
        match outcome {
            Outcome::KeychainRead { result, .. } => {
                let request = result
                    .map_err(|_| RemoteError::AuthExpired)
                    .and_then(|bytes| {
                        let secret: WebDavSecret =
                            serde_json::from_slice(&bytes).map_err(|_| RemoteError::AuthExpired)?;
                        match &pending.kind {
                            RemoteKind::Browse { folder_path } => webdav::build_propfind_request(
                                &pending.connection,
                                &secret,
                                folder_path,
                            ),
                            RemoteKind::Read {
                                source: VaultSource::WebDav { remote_path, .. },
                                ..
                            } => {
                                webdav::build_get_request(&pending.connection, &secret, remote_path)
                            }
                            RemoteKind::Write {
                                source: VaultSource::WebDav { remote_path, .. },
                                version,
                                bytes,
                                ..
                            } => webdav::build_put_request(
                                &pending.connection,
                                &secret,
                                remote_path,
                                webdav::PutCondition::Update(version),
                                bytes.clone(),
                            ),
                            _ => return Err(RemoteError::Unsupported),
                        }
                        .map_err(protocol_error)
                    });
                match request {
                    Ok(request) => self.start_remote_http(pending, request),
                    Err(error) => self.fail_remote(pending, error, now_ms),
                }
            }
            Outcome::HttpResponse { result, .. } => match pending.kind {
                RemoteKind::Browse { ref folder_path } => {
                    let result = result.map_err(transport_error).and_then(|response| {
                        webdav::parse_propfind_response(&pending.connection, folder_path, response)
                            .map_err(protocol_error)
                    });
                    match result {
                        Ok(browse) => self.with(|state| {
                            if state.epoch != pending.epoch || state.access.stopped {
                                return Reply::default();
                            }
                            state.remote.browse = Some(browse);
                            Reply {
                                effects: vec![],
                                events: vec![Event::RemoteBrowseChanged],
                            }
                        }),
                        Err(error) => self.fail_remote(pending, error, now_ms),
                    }
                }
                RemoteKind::Read {
                    owner_token,
                    owner,
                    source:
                        VaultSource::WebDav {
                            ref remote_path, ..
                        },
                } => {
                    let result = result.map_err(transport_error).and_then(|response| {
                        webdav::parse_get_response(&pending.connection, remote_path, response)
                            .map_err(protocol_error)
                    });
                    match owner {
                        ReadOwner::Access => {
                            self.report_remote_access_read(owner_token, result, now_ms)
                        }
                        ReadOwner::Save => {
                            self.report_remote_save_read(owner_token, result, now_ms)
                        }
                    }
                }
                RemoteKind::Write { owner_token, .. } => {
                    let result = match result {
                        Ok(response) => webdav::classify_put_response(&response),
                        Err(
                            HttpError::Network | HttpError::Timeout | HttpError::OutcomeUncertain,
                        ) => Err(WebDavError::OutcomeUncertain),
                        Err(error) => {
                            return self
                                .report_remote_save_failure(owner_token, transport_error(error));
                        }
                    };
                    self.report_remote_save_write(owner_token, result, now_ms)
                }
                _ => Reply::default(),
            },
            _ => Reply::default(),
        }
    }

    fn start_remote_http(&self, mut pending: PendingRemote, request: HttpRequest) -> Reply {
        self.with(|state| {
            if pending.epoch != state.epoch || state.access.stopped {
                return Reply::default();
            }
            let token = state.token();
            pending.http = true;
            state.register_http_task(token, request.mutating);
            state.remote.pending.insert(token, pending);
            Reply {
                effects: vec![Effect::HttpRequest { token, request }],
                events: vec![],
            }
        })
    }

    fn fail_remote(&self, pending: PendingRemote, error: RemoteError, now_ms: u64) -> Reply {
        match pending.kind {
            RemoteKind::Browse { .. } => self.with(|state| {
                if state.epoch != pending.epoch || state.access.stopped {
                    return Reply::default();
                }
                Reply {
                    effects: vec![],
                    events: vec![Event::RemoteBrowseFailed(error)],
                }
            }),
            RemoteKind::Read {
                owner_token, owner, ..
            } => match owner {
                ReadOwner::Access => {
                    self.report_remote_access_read(owner_token, Err(error), now_ms)
                }
                ReadOwner::Save => self.report_remote_save_read(owner_token, Err(error), now_ms),
            },
            RemoteKind::Write { owner_token, .. } => {
                self.report_remote_save_failure(owner_token, error)
            }
        }
    }
}
