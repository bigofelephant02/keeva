//! Remote source operations at the authenticated session boundary.
use super::*;
use crate::connections::{ConnectionKind, ConnectionRecord};
use crate::remote::{
    DropboxSecret, RemoteBrowse, RemoteEntry, RemoteWriteError, SourceSelection, VaultSource,
    dropbox,
    webdav::{self, WebDavError},
};
use keelune_platform::{HttpError, HttpRequest, HttpResponse};
use std::collections::HashMap;

#[derive(Default)]
pub(super) struct RemoteState {
    pending: HashMap<Token, PendingRemote>,
    refreshes: HashMap<String, PendingRefresh>,
    credentials: HashMap<String, Credential>,
    browse: Option<RemoteBrowse>,
    creation_connection: Option<String>,
}
#[derive(Clone)]
struct Credential {
    secret: DropboxSecret,
    generation: u64,
}
struct PendingRemote {
    epoch: u64,
    connection: ConnectionRecord,
    kind: RemoteKind,
    http: bool,
    secret: Option<DropboxSecret>,
    credential_generation: u64,
    retried: bool,
}
enum RemoteKind {
    Browse {
        folder_path: String,
        entries: Vec<RemoteEntry>,
        pages: usize,
        entry_count: usize,
        cursor: Option<Zeroizing<String>>,
    },
    Read {
        owner_token: Token,
        source: VaultSource,
        owner: ReadOwner,
    },
    CreateWrite {
        owner_token: Token,
        path: String,
        bytes: Zeroizing<Vec<u8>>,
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
    Create,
}
struct PendingRefresh {
    token: Token,
    epoch: u64,
    previous: DropboxSecret,
    waiting: Vec<PendingRemote>,
    phase: RefreshPhase,
    cancelled: bool,
}
enum RefreshPhase {
    Request,
    Persist {
        secret: DropboxSecret,
        claimed: bool,
    },
}
impl RemoteState {
    pub(super) fn create_write_owner(&self, token: Token) -> Option<Token> {
        match &self.pending.get(&token)?.kind {
            RemoteKind::CreateWrite { owner_token, .. } => Some(*owner_token),
            _ => None,
        }
    }
    pub(super) fn begin_create_connection(&mut self, connection_id: &str) {
        self.creation_connection = Some(connection_id.to_owned());
    }
    pub(super) fn finish_create_connection(&mut self) {
        self.creation_connection = None;
    }
    pub(super) fn disable_dropbox(&mut self, ids: &[String]) -> Vec<Token> {
        let mut tokens = Vec::new();
        self.pending.retain(|token, pending| {
            let keep = !ids.contains(&pending.connection.connection_id);
            if !keep && pending.http {
                tokens.push(*token);
            }
            keep
        });
        self.refreshes.retain(|id, refresh| {
            if !ids.contains(id) {
                return true;
            }
            if matches!(refresh.phase, RefreshPhase::Request) {
                tokens.push(refresh.token);
            }
            if matches!(refresh.phase, RefreshPhase::Persist { claimed: true, .. }) {
                refresh.cancelled = true;
                true
            } else {
                false
            }
        });
        self.credentials.retain(|id, _| !ids.contains(id));
        if self
            .browse
            .as_ref()
            .is_some_and(|browse| ids.contains(&browse.connection_id))
        {
            self.browse = None;
        }
        if self
            .creation_connection
            .as_ref()
            .is_some_and(|id| ids.contains(id))
        {
            self.creation_connection = None;
        }
        tokens
    }
    pub(super) fn write_owner(&self, token: Token) -> Option<Token> {
        match &self.pending.get(&token)?.kind {
            RemoteKind::Write { owner_token, .. } => Some(*owner_token),
            _ => None,
        }
    }
    pub(super) fn revoke(&mut self) {
        self.pending.clear();
        self.refreshes.retain(|_, refresh| {
            if matches!(refresh.phase, RefreshPhase::Persist { claimed: true, .. }) {
                // The OS can still finish this store. Keep its account owned until receipt.
                refresh.cancelled = true;
                true
            } else {
                false
            }
        });
        self.credentials.clear();
        self.browse = None;
        self.creation_connection = None;
    }
    pub(super) fn forget_connection(&mut self, connection_id: &str) {
        self.credentials.remove(connection_id);
        if self
            .browse
            .as_ref()
            .is_some_and(|browse| browse.connection_id == connection_id)
        {
            self.browse = None;
        }
    }
    pub(super) fn connection_is_active(&self, connection_id: &str) -> bool {
        self.pending
            .values()
            .any(|pending| pending.connection.connection_id == connection_id)
            || self.refreshes.contains_key(connection_id)
            || self.creation_connection.as_deref() == Some(connection_id)
    }
    pub(super) fn owns(&self, outcome: &Outcome) -> bool {
        match outcome {
            Outcome::KeychainRead { token, .. } => {
                self.pending.get(token).is_some_and(|pending| !pending.http)
            }
            Outcome::HttpResponse { token, .. } => {
                self.pending.get(token).is_some_and(|pending| pending.http)
                    || self.refreshes.values().any(|refresh| {
                        refresh.token == *token && matches!(refresh.phase, RefreshPhase::Request)
                    })
            }
            Outcome::KeychainStored { token, .. } => self.refreshes.values().any(|refresh| {
                refresh.token == *token && matches!(refresh.phase, RefreshPhase::Persist { .. })
            }),
            _ => false,
        }
    }
    pub(super) fn claim_refresh(&mut self, token: Token, epoch: u64) -> Option<bool> {
        let refresh = self
            .refreshes
            .values_mut()
            .find(|refresh| refresh.token == token)?;
        Some(match &mut refresh.phase {
            RefreshPhase::Persist { claimed, .. }
                if refresh.epoch == epoch && !refresh.cancelled && !*claimed =>
            {
                *claimed = true;
                true
            }
            _ => false,
        })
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
fn webdav_write_error(error: WebDavError) -> RemoteWriteError {
    match error {
        WebDavError::Conflict => RemoteWriteError::Conflict,
        WebDavError::OutcomeUncertain => RemoteWriteError::OutcomeUncertain,
        error => RemoteWriteError::Failed(protocol_error(error)),
    }
}
pub(super) fn transport_error(error: HttpError) -> RemoteError {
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
    fn remote_connection(&self, connection_id: &str) -> Result<ConnectionRecord, RemoteError> {
        let connection = self
            .local_data
            .get()
            .ok_or(RemoteError::NotStarted)?
            .connections
            .get(connection_id)
            .ok_or(RemoteError::NotFound)?;
        Ok(connection)
    }
    fn ensure_remote_connection_enabled(
        &self,
        connection: &ConnectionRecord,
    ) -> Result<(), RemoteError> {
        if connection.kind == ConnectionKind::Dropbox && !self.is_dropbox_enabled() {
            return Err(RemoteError::DropboxNotConfigured);
        }
        Ok(())
    }
    fn validate_remote_source(
        &self,
        source: &mut VaultSource,
    ) -> Result<ConnectionRecord, RemoteError> {
        let connection =
            self.remote_connection(source.connection_id().ok_or(RemoteError::Unsupported)?)?;
        match source {
            VaultSource::WebDav { remote_path, .. }
                if connection.kind == ConnectionKind::WebDav =>
            {
                *remote_path =
                    webdav::normalize_path(&connection, remote_path).map_err(protocol_error)?;
            }
            VaultSource::Dropbox { .. } if connection.kind == ConnectionKind::Dropbox => {
                dropbox::validate_source(&connection, source)?;
            }
            _ => return Err(RemoteError::Unsupported),
        }
        Ok(connection)
    }
    fn queue_remote(
        &self,
        state: &mut State,
        connection: ConnectionRecord,
        kind: RemoteKind,
    ) -> Result<Effect, RemoteError> {
        if connection.kind == ConnectionKind::Dropbox && state.dropbox_app_key.is_none() {
            return Err(RemoteError::DropboxNotConfigured);
        }
        if state.connection_credentials_busy(&connection.connection_id)
            || state
                .remote
                .refreshes
                .get(&connection.connection_id)
                .is_some_and(|refresh| refresh.cancelled)
        {
            return Err(RemoteError::Busy);
        }
        let token = state.token();
        let account = connection.keychain_account.clone();
        state.remote.pending.insert(
            token,
            PendingRemote {
                epoch: state.epoch,
                connection,
                kind,
                http: false,
                secret: None,
                credential_generation: 0,
                retried: false,
            },
        );
        Ok(Effect::KeychainGet {
            token,
            account,
            prompt: "Read remote connection credential".into(),
        })
    }
    pub(super) fn prepare_remote_create_destination(
        &self,
        connection_id: &str,
        folder_path: &str,
        name: &str,
    ) -> Result<create::RemoteCreateDestination, RemoteError> {
        let connection = self.remote_connection(connection_id)?;
        self.ensure_remote_connection_enabled(&connection)?;
        let (path, display_name) = match connection.kind {
            ConnectionKind::WebDav => {
                webdav::join_vault_path(&connection, folder_path, name).map_err(protocol_error)?
            }
            ConnectionKind::Dropbox => dropbox::join_vault_path(folder_path, name)?,
        };
        let folder_path = match connection.kind {
            ConnectionKind::WebDav => {
                webdav::normalize_path(&connection, folder_path).map_err(protocol_error)?
            }
            ConnectionKind::Dropbox => dropbox::normalize_folder(folder_path)?,
        };
        Ok(create::RemoteCreateDestination {
            connection_id: connection.connection_id,
            kind: connection.kind,
            path,
            display_name,
            folder_path,
        })
    }
    pub(super) fn queue_remote_create_write(
        &self,
        state: &mut State,
        owner_token: Token,
        target: &create::RemoteCreateDestination,
        bytes: Zeroizing<Vec<u8>>,
    ) -> Result<Effect, RemoteError> {
        let connection = self
            .local_data
            .get()
            .ok_or(RemoteError::NotStarted)?
            .connections
            .get(&target.connection_id)
            .ok_or(RemoteError::NotFound)?;
        if connection.kind != target.kind {
            return Err(RemoteError::InvalidConnection);
        }
        self.queue_remote(
            state,
            connection,
            RemoteKind::CreateWrite {
                owner_token,
                path: target.path.clone(),
                bytes,
            },
        )
    }
    pub(super) fn queue_remote_create_read(
        &self,
        state: &mut State,
        owner_token: Token,
        source: VaultSource,
    ) -> Result<Effect, RemoteError> {
        // The source was normalized and bound by the exclusive create receipt.
        let connection = self
            .local_data
            .get()
            .ok_or(RemoteError::NotStarted)?
            .connections
            .get(source.connection_id().ok_or(RemoteError::Unsupported)?)
            .ok_or(RemoteError::NotFound)?;
        self.queue_remote(
            state,
            connection,
            RemoteKind::Read {
                owner_token,
                source,
                owner: ReadOwner::Create,
            },
        )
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
        mut source: VaultSource,
        owner: ReadOwner,
    ) -> Result<Effect, RemoteError> {
        let connection = self.validate_remote_source(&mut source)?;
        self.queue_remote(
            state,
            connection,
            RemoteKind::Read {
                owner_token,
                source,
                owner,
            },
        )
    }
    pub(super) fn queue_remote_save_write(
        &self,
        state: &mut State,
        owner_token: Token,
        mut source: VaultSource,
        version: Option<crate::remote::RemoteVersion>,
        bytes: Zeroizing<Vec<u8>>,
    ) -> Result<Effect, save::Error> {
        let version = version.ok_or(save::Error::Unsupported)?;
        let connection = self
            .validate_remote_source(&mut source)
            .map_err(|error| save::Error::Read(file_error(error)))?;
        self.queue_remote(
            state,
            connection,
            RemoteKind::Write {
                owner_token,
                source,
                version,
                bytes,
            },
        )
        .map_err(|error| {
            if error == RemoteError::Busy {
                save::Error::Busy
            } else {
                save::Error::Read(file_error(error))
            }
        })
    }
    pub(super) fn queue_remote_root_browse_locked(
        &self,
        state: &mut State,
        connection: ConnectionRecord,
    ) -> Result<Effect, RemoteError> {
        let folder_path = match connection.kind {
            ConnectionKind::WebDav => {
                webdav::normalize_path(&connection, "/").map_err(protocol_error)?
            }
            ConnectionKind::Dropbox => dropbox::normalize_folder("/")?,
        };
        self.queue_remote(
            state,
            connection,
            RemoteKind::Browse {
                folder_path,
                entries: vec![],
                pages: 0,
                entry_count: 0,
                cursor: None,
            },
        )
    }

    pub fn browse_remote_folder(
        &self,
        connection_id: &str,
        folder_path: &str,
    ) -> Result<Reply, RemoteError> {
        let connection = self.remote_connection(connection_id)?;
        self.ensure_remote_connection_enabled(&connection)?;
        let folder_path = match connection.kind {
            ConnectionKind::WebDav => {
                webdav::normalize_path(&connection, folder_path).map_err(protocol_error)?
            }
            ConnectionKind::Dropbox => dropbox::normalize_folder(folder_path)?,
        };
        self.with(|state| {
            if !state.access.started || state.access.stopped {
                return Err(RemoteError::NotStarted);
            }
            if connection.kind == ConnectionKind::WebDav
                && state.remote.connection_is_active(connection_id)
            {
                return Err(RemoteError::Busy);
            }
            let effect = self.queue_remote(
                state,
                connection,
                RemoteKind::Browse {
                    folder_path,
                    entries: vec![],
                    pages: 0,
                    entry_count: 0,
                    cursor: None,
                },
            )?;
            Ok(Reply {
                effects: vec![effect],
                events: vec![],
            })
        })
    }
    pub fn remote_browse(&self) -> Option<RemoteBrowse> {
        self.with(|state| state.remote.browse.clone())
    }
    /// Open only an exact vault identity from the current checked directory projection.
    pub fn open_remote_entry(
        &self,
        connection_id: &str,
        path: &str,
        file_id: Option<&str>,
        now_ms: u64,
    ) -> Result<Reply, RemoteError> {
        let selection = self.with(|state| {
            let browse = state
                .remote
                .browse
                .as_ref()
                .filter(|browse| browse.connection_id == connection_id)
                .ok_or(RemoteError::NotFound)?;
            let entry = browse
                .entries
                .iter()
                .find(|entry| {
                    entry.kind == crate::remote::RemoteEntryKind::Vault
                        && entry.path == path
                        && entry.file_id.as_deref() == file_id
                })
                .ok_or(RemoteError::NotFound)?;
            let connection = self.remote_connection(connection_id)?;
            let source = match connection.kind {
                ConnectionKind::WebDav => VaultSource::WebDav {
                    connection_id: connection_id.into(),
                    remote_path: entry.path.clone(),
                },
                ConnectionKind::Dropbox => VaultSource::Dropbox {
                    connection_id: connection_id.into(),
                    file_id: entry.file_id.clone().ok_or(RemoteError::NotFound)?,
                    path_display: entry.path.clone(),
                },
            };
            Ok(SourceSelection {
                source,
                display_name: entry.display_name.clone(),
                directory: Some(browse.folder_path.clone()),
                writable: None,
            })
        })?;
        self.open_remote_vault(selection, now_ms)
    }

    pub fn open_remote_vault(
        &self,
        mut selection: SourceSelection,
        _now_ms: u64,
    ) -> Result<Reply, RemoteError> {
        let connection = self.validate_remote_source(&mut selection.source)?;
        self.ensure_remote_connection_enabled(&connection)?;
        self.with(|state| {
            if !state.access.started || state.access.stopped {
                return Err(RemoteError::NotStarted);
            }
            if state.connection_credentials_busy(&connection.connection_id)
                || !matches!(state.phase(), AccessPhase::Welcome | AccessPhase::Locked)
            {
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
            Outcome::KeychainRead { token, .. }
            | Outcome::HttpResponse { token, .. }
            | Outcome::KeychainStored { token, .. } => *token,
            _ => return Reply::default(),
        };
        let refresh_owned = self.with(|state| {
            state
                .remote
                .refreshes
                .values()
                .any(|refresh| refresh.token == token)
        });
        if refresh_owned {
            return self.report_remote_refresh(outcome, now_ms);
        }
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
        if self.with(|state| {
            state.epoch != pending.epoch
                || state.access.stopped
                || (pending.connection.kind == ConnectionKind::Dropbox
                    && state.dropbox_app_key.is_none())
        }) {
            return Reply::default();
        }
        match outcome {
            Outcome::KeychainRead { result, .. } => {
                let bytes = match result {
                    Ok(bytes) if bytes.len() <= dropbox::MAX_METADATA_BYTES => bytes,
                    _ => return self.fail_remote(pending, RemoteError::AuthExpired, now_ms),
                };
                if pending.connection.kind == ConnectionKind::Dropbox {
                    let secret: DropboxSecret = match serde_json::from_slice(&bytes) {
                        Ok(secret) => secret,
                        Err(_) => {
                            return self.fail_remote(pending, RemoteError::AuthExpired, now_ms);
                        }
                    };
                    self.start_dropbox_from_credential(pending, secret, now_ms)
                } else {
                    let secret: WebDavSecret = match serde_json::from_slice(&bytes) {
                        Ok(secret) => secret,
                        Err(_) => {
                            return self.fail_remote(pending, RemoteError::AuthExpired, now_ms);
                        }
                    };
                    match Self::webdav_request(&pending, &secret) {
                        Ok(request) => self.start_remote_http(pending, request),
                        Err(error) => self.fail_remote(pending, error, now_ms),
                    }
                }
            }
            Outcome::HttpResponse { result, .. } => {
                if pending.connection.kind == ConnectionKind::Dropbox
                    && result.as_ref().is_ok_and(|response| response.status == 401)
                {
                    if pending.retried {
                        return self.fail_remote(pending, RemoteError::AuthExpired, now_ms);
                    }
                    return self.begin_remote_refresh(pending, now_ms);
                }
                self.complete_remote_http(pending, result, now_ms)
            }
            _ => Reply::default(),
        }
    }
    fn webdav_request(
        pending: &PendingRemote,
        secret: &WebDavSecret,
    ) -> Result<HttpRequest, RemoteError> {
        match &pending.kind {
            RemoteKind::Browse { folder_path, .. } => {
                webdav::build_propfind_request(&pending.connection, secret, folder_path)
            }
            RemoteKind::Read {
                source: VaultSource::WebDav { remote_path, .. },
                ..
            } => webdav::build_get_request(&pending.connection, secret, remote_path),
            RemoteKind::CreateWrite { path, bytes, .. } => webdav::build_put_request(
                &pending.connection,
                secret,
                path,
                webdav::PutCondition::Create,
                bytes.clone(),
            ),
            RemoteKind::Write {
                source: VaultSource::WebDav { remote_path, .. },
                version,
                bytes,
                ..
            } => webdav::build_put_request(
                &pending.connection,
                secret,
                remote_path,
                webdav::PutCondition::Update(version),
                bytes.clone(),
            ),
            _ => return Err(RemoteError::Unsupported),
        }
        .map_err(protocol_error)
    }
    fn dropbox_request(pending: &PendingRemote) -> Result<HttpRequest, RemoteError> {
        let secret = pending.secret.as_ref().ok_or(RemoteError::AuthExpired)?;
        match &pending.kind {
            RemoteKind::Browse {
                folder_path,
                cursor,
                ..
            } => dropbox::list_request(secret, folder_path, cursor.as_deref().map(String::as_str)),
            RemoteKind::Read { source, .. } => {
                dropbox::download_request(&pending.connection, secret, source)
            }
            RemoteKind::CreateWrite { path, bytes, .. } => {
                dropbox::upload_create_request(&pending.connection, secret, path, bytes.clone())
            }
            RemoteKind::Write {
                source,
                version,
                bytes,
                ..
            } => {
                dropbox::upload_request(&pending.connection, secret, source, version, bytes.clone())
            }
        }
    }
    fn start_dropbox_from_credential(
        &self,
        mut pending: PendingRemote,
        secret: DropboxSecret,
        now_ms: u64,
    ) -> Reply {
        let pending = self.with(|state| {
            if state.epoch != pending.epoch
                || state.access.stopped
                || state.dropbox_app_key.is_none()
            {
                return None;
            }
            let connection_id = pending.connection.connection_id.clone();
            if let Some(refresh) = state.remote.refreshes.get_mut(&connection_id) {
                refresh.waiting.push(pending);
                return None;
            }
            let credential = state
                .remote
                .credentials
                .entry(connection_id)
                .or_insert(Credential {
                    secret,
                    generation: 0,
                })
                .clone();
            pending.secret = Some(credential.secret);
            pending.credential_generation = credential.generation;
            Some(pending)
        });
        let Some(pending) = pending else {
            return Reply::default();
        };
        match Self::dropbox_request(&pending) {
            Ok(request) => self.start_remote_http(pending, request),
            Err(error) => self.fail_remote(pending, error, now_ms),
        }
    }
    fn complete_remote_http(
        &self,
        mut pending: PendingRemote,
        result: Result<HttpResponse, HttpError>,
        now_ms: u64,
    ) -> Reply {
        match &mut pending.kind {
            RemoteKind::Browse {
                folder_path,
                entries,
                pages,
                entry_count,
                cursor,
            } => {
                if pending.connection.kind == ConnectionKind::Dropbox {
                    let page = match result
                        .map_err(transport_error)
                        .and_then(dropbox::parse_list)
                    {
                        Ok(page) => page,
                        Err(error) => return self.fail_remote(pending, error, now_ms),
                    };
                    *pages += 1;
                    *entry_count += page.entry_count;
                    if *entry_count > 5000 || (*pages >= 20 && page.cursor.is_some()) {
                        return self.fail_remote(pending, RemoteError::TooLarge, now_ms);
                    }
                    entries.extend(page.entries);
                    let mut ids = std::collections::HashSet::new();
                    if entries
                        .iter()
                        .any(|entry| !ids.insert(entry.file_id.as_deref()))
                    {
                        return self.fail_remote(pending, RemoteError::InvalidResponse, now_ms);
                    }
                    *cursor = page.cursor;
                    if cursor.is_some() {
                        return match Self::dropbox_request(&pending) {
                            Ok(request) => self.start_remote_http(pending, request),
                            Err(error) => self.fail_remote(pending, error, now_ms),
                        };
                    }
                    let browse = RemoteBrowse {
                        connection_id: pending.connection.connection_id.clone(),
                        folder_path: folder_path.clone(),
                        entries: std::mem::take(entries),
                    };
                    self.publish_remote_browse(pending.epoch, browse)
                } else {
                    match result.map_err(transport_error).and_then(|response| {
                        webdav::parse_propfind_response(&pending.connection, folder_path, response)
                            .map_err(protocol_error)
                    }) {
                        Ok(browse) => self.publish_remote_browse(pending.epoch, browse),
                        Err(error) => self.fail_remote(pending, error, now_ms),
                    }
                }
            }
            RemoteKind::Read {
                owner_token,
                source,
                owner,
            } => {
                let result = result.map_err(transport_error).and_then(|response| {
                    match pending.connection.kind {
                        ConnectionKind::Dropbox => {
                            dropbox::parse_download(&pending.connection, source, response)
                        }
                        ConnectionKind::WebDav => {
                            let VaultSource::WebDav { remote_path, .. } = source else {
                                return Err(RemoteError::InvalidPath);
                            };
                            webdav::parse_get_response(&pending.connection, remote_path, response)
                                .map_err(protocol_error)
                        }
                    }
                });
                match owner {
                    ReadOwner::Access => {
                        self.report_remote_access_read(*owner_token, result, now_ms)
                    }
                    ReadOwner::Save => self.report_remote_save_read(*owner_token, result, now_ms),
                    ReadOwner::Create => {
                        self.report_remote_create_read(*owner_token, source.clone(), result, now_ms)
                    }
                }
            }
            RemoteKind::CreateWrite {
                owner_token, path, ..
            } => {
                let result = match result {
                    Ok(response) if pending.connection.kind == ConnectionKind::Dropbox => {
                        dropbox::parse_upload_create(response).and_then(|created| {
                            if !created.path_display.eq_ignore_ascii_case(path) {
                                return Err(RemoteWriteError::OutcomeUncertain);
                            }
                            Ok((
                                VaultSource::Dropbox {
                                    connection_id: pending.connection.connection_id.clone(),
                                    file_id: created.file_id,
                                    path_display: created.path_display,
                                },
                                Some(created.rev),
                            ))
                        })
                    }
                    Ok(response) => webdav::classify_put_response(&response)
                        .map_err(webdav_write_error)
                        .map(|()| {
                            (
                                VaultSource::WebDav {
                                    connection_id: pending.connection.connection_id.clone(),
                                    remote_path: path.clone(),
                                },
                                None,
                            )
                        }),
                    Err(HttpError::Network | HttpError::Timeout | HttpError::OutcomeUncertain) => {
                        Err(RemoteWriteError::OutcomeUncertain)
                    }
                    Err(error) => Err(RemoteWriteError::Failed(transport_error(error))),
                };
                self.report_remote_create_write(*owner_token, result, now_ms)
            }
            RemoteKind::Write { owner_token, .. } => {
                let result = match result {
                    Ok(response) if pending.connection.kind == ConnectionKind::Dropbox => {
                        dropbox::classify_upload(&response)
                    }
                    Ok(response) => {
                        webdav::classify_put_response(&response).map_err(webdav_write_error)
                    }
                    Err(HttpError::Network | HttpError::Timeout | HttpError::OutcomeUncertain) => {
                        Err(RemoteWriteError::OutcomeUncertain)
                    }
                    Err(error) => {
                        return self
                            .report_remote_save_failure(*owner_token, transport_error(error));
                    }
                };
                self.report_remote_save_write(*owner_token, result, now_ms)
            }
        }
    }
    fn publish_remote_browse(&self, epoch: u64, mut browse: RemoteBrowse) -> Reply {
        let is_dropbox = self
            .local_data
            .get()
            .and_then(|local| local.connections.get(&browse.connection_id))
            .is_some_and(|connection| connection.kind == ConnectionKind::Dropbox);
        browse.entries.sort_by(|a, b| {
            let priority = |entry: &RemoteEntry| {
                if entry.kind == crate::remote::RemoteEntryKind::Vault {
                    0
                } else {
                    1
                }
            };
            priority(a)
                .cmp(&priority(b))
                .then_with(|| {
                    a.display_name
                        .to_lowercase()
                        .cmp(&b.display_name.to_lowercase())
                })
                .then_with(|| a.path.to_lowercase().cmp(&b.path.to_lowercase()))
                .then_with(|| a.path.cmp(&b.path))
        });
        self.with(|state| {
            if state.epoch != epoch
                || state.access.stopped
                || (is_dropbox && state.dropbox_app_key.is_none())
            {
                return Reply::default();
            }
            state.remote.browse = Some(browse);
            Reply {
                effects: vec![],
                events: vec![Event::RemoteBrowseChanged],
            }
        })
    }
    fn start_remote_http(&self, mut pending: PendingRemote, request: HttpRequest) -> Reply {
        self.with(|state| {
            if pending.epoch != state.epoch
                || state.access.stopped
                || (pending.connection.kind == ConnectionKind::Dropbox
                    && state.dropbox_app_key.is_none())
            {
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
                if state.epoch != pending.epoch
                    || state.access.stopped
                    || (pending.connection.kind == ConnectionKind::Dropbox
                        && state.dropbox_app_key.is_none())
                {
                    return Reply::default();
                }
                Reply {
                    effects: vec![],
                    events: vec![Event::RemoteBrowseFailed(error)],
                }
            }),
            RemoteKind::Read {
                owner_token,
                owner,
                source,
            } => match owner {
                ReadOwner::Access => {
                    self.report_remote_access_read(owner_token, Err(error), now_ms)
                }
                ReadOwner::Save => self.report_remote_save_read(owner_token, Err(error), now_ms),
                ReadOwner::Create => {
                    self.report_remote_create_read(owner_token, source, Err(error), now_ms)
                }
            },
            RemoteKind::CreateWrite { owner_token, .. } => self.report_remote_create_write(
                owner_token,
                Err(RemoteWriteError::Failed(error)),
                now_ms,
            ),
            RemoteKind::Write { owner_token, .. } => {
                self.report_remote_save_failure(owner_token, error)
            }
        }
    }
    fn begin_remote_refresh(&self, mut pending: PendingRemote, now_ms: u64) -> Reply {
        enum Next {
            Reply(Reply),
            Retry(PendingRemote),
            Failed(PendingRemote, RemoteError),
        }
        let next = self.with(|state| {
            if state.epoch != pending.epoch
                || state.access.stopped
                || state.dropbox_app_key.is_none()
            {
                return Next::Reply(Reply::default());
            }
            let connection_id = pending.connection.connection_id.clone();
            if let Some(refresh) = state.remote.refreshes.get_mut(&connection_id) {
                refresh.waiting.push(pending);
                return Next::Reply(Reply::default());
            }
            if let Some(current) = state
                .remote
                .credentials
                .get(&connection_id)
                .filter(|credential| credential.generation > pending.credential_generation)
                .cloned()
            {
                pending.secret = Some(current.secret);
                pending.credential_generation = current.generation;
                pending.retried = true;
                let retry = match &pending.kind {
                    RemoteKind::Write { owner_token, .. } => {
                        state.prepare_remote_write_retry(*owner_token)
                    }
                    RemoteKind::CreateWrite { owner_token, .. } => {
                        state.prepare_remote_create_write_retry(*owner_token)
                    }
                    _ => true,
                };
                if !retry {
                    return Next::Reply(Reply::default());
                }
                return Next::Retry(pending);
            }
            let Some(secret) = pending.secret.clone() else {
                return Next::Failed(pending, RemoteError::AuthExpired);
            };
            let Some(client_id) = state.dropbox_app_key.as_deref() else {
                return Next::Failed(pending, RemoteError::DropboxNotConfigured);
            };
            let request = match dropbox::refresh_request(client_id, &secret) {
                Ok(request) => request,
                Err(error) => return Next::Failed(pending, error),
            };
            let token = state.token();
            state.remote.refreshes.insert(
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
            state.register_http_task(token, false);
            Next::Reply(Reply {
                effects: vec![Effect::HttpRequest { token, request }],
                events: vec![],
            })
        });
        match next {
            Next::Reply(reply) => reply,
            Next::Failed(pending, error) => self.fail_remote(pending, error, now_ms),
            Next::Retry(pending) => match Self::dropbox_request(&pending) {
                Ok(request) => self.start_remote_http(pending, request),
                Err(error) => self.fail_remote(pending, error, now_ms),
            },
        }
    }
    fn report_remote_refresh(&self, outcome: Outcome, now_ms: u64) -> Reply {
        let token = match &outcome {
            Outcome::HttpResponse { token, .. } | Outcome::KeychainStored { token, .. } => *token,
            _ => return Reply::default(),
        };
        enum Next {
            Reply(Reply),
            Failed(PendingRefresh, RemoteError),
            Retry(Vec<PendingRemote>, Credential),
        }
        // Metadata parsing and phase publication are one atomic state transition.
        // Effects perform network and Keychain work only after this lock is released.
        let next = self.with(|state| {
            if state.active_http_tasks.contains_key(&token) {
                return Next::Reply(Reply::default());
            }
            let Some(connection_id) = state
                .remote
                .refreshes
                .iter()
                .find(|(_, refresh)| refresh.token == token)
                .map(|(id, _)| id.clone())
            else {
                return Next::Reply(Reply::default());
            };
            if state
                .remote
                .refreshes
                .get(&connection_id)
                .is_some_and(|refresh| {
                    matches!(refresh.phase, RefreshPhase::Persist { claimed: false, .. })
                })
            {
                return Next::Reply(Reply::default());
            }
            let Some(mut refresh) = state.remote.refreshes.remove(&connection_id) else {
                return Next::Reply(Reply::default());
            };
            if state.epoch != refresh.epoch
                || state.access.stopped
                || refresh.cancelled
                || state.dropbox_app_key.is_none()
            {
                return Next::Reply(Reply::default());
            }
            match outcome {
                Outcome::HttpResponse { result, .. } => {
                    let (secret, account_id) = match result
                        .map_err(|_| RemoteError::AuthExpired)
                        .and_then(|response| {
                            dropbox::parse_tokens(response, now_ms, Some(&refresh.previous))
                                .map_err(|_| RemoteError::AuthExpired)
                        }) {
                        Ok(tokens) => tokens,
                        Err(error) => return Next::Failed(refresh, error),
                    };
                    if account_id.as_deref().is_some_and(|account| {
                        Some(account) != refresh.waiting[0].connection.dropbox_account_id.as_deref()
                    }) {
                        return Next::Failed(refresh, RemoteError::AuthExpired);
                    }
                    let bytes = match serde_json::to_vec(&secret) {
                        Ok(bytes) => Zeroizing::new(bytes),
                        Err(_) => return Next::Failed(refresh, RemoteError::AuthExpired),
                    };
                    let token = state.token();
                    let account = refresh.waiting[0].connection.keychain_account.clone();
                    refresh.token = token;
                    refresh.phase = RefreshPhase::Persist {
                        secret,
                        claimed: false,
                    };
                    state.remote.refreshes.insert(connection_id, refresh);
                    Next::Reply(Reply {
                        effects: vec![Effect::KeychainPut {
                            token,
                            account,
                            bytes,
                            policy: KeychainPolicy::WhenUnlockedThisDeviceOnly,
                        }],
                        events: vec![],
                    })
                }
                Outcome::KeychainStored { result, .. } => {
                    if result.is_err() {
                        return Next::Failed(refresh, RemoteError::AuthExpired);
                    }
                    let generation = match state
                        .remote
                        .credentials
                        .get(&connection_id)
                        .map_or(Some(1), |credential| credential.generation.checked_add(1))
                    {
                        Some(generation) => generation,
                        None => return Next::Failed(refresh, RemoteError::AuthExpired),
                    };
                    let RefreshPhase::Persist {
                        secret,
                        claimed: true,
                    } = refresh.phase
                    else {
                        return Next::Reply(Reply::default());
                    };
                    let credential = Credential { secret, generation };
                    state
                        .remote
                        .credentials
                        .insert(connection_id, credential.clone());
                    Next::Retry(refresh.waiting, credential)
                }
                _ => Next::Reply(Reply::default()),
            }
        });
        match next {
            Next::Reply(reply) => reply,
            Next::Failed(refresh, error) => self.fail_refresh(refresh, error, now_ms),
            Next::Retry(waiting, credential) => {
                let mut reply = Reply::default();
                for mut pending in waiting {
                    pending.secret = Some(credential.secret.clone());
                    pending.credential_generation = credential.generation;
                    if pending.http {
                        pending.retried = true;
                    }
                    if pending.http {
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
                        Err(error) => reply.append(self.fail_remote(pending, error, now_ms)),
                    }
                }
                reply
            }
        }
    }
    fn fail_refresh(&self, refresh: PendingRefresh, error: RemoteError, now_ms: u64) -> Reply {
        let mut reply = Reply::default();
        for pending in refresh.waiting {
            reply.append(self.fail_remote(pending, error, now_ms));
        }
        reply
    }
}
