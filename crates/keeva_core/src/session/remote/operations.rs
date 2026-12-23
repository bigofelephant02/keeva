use super::types::ReadCondition;
use super::*;
use crate::connections::{ConnectionKind, ConnectionRecord};
use crate::remote::{RemoteBrowse, SourceSelection, VaultSource, dropbox, webdav};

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

    pub(super) fn queue_remote(
        &self,
        state: &mut State,
        connection: ConnectionRecord,
        kind: RemoteKind,
    ) -> Result<Reply, RemoteError> {
        if connection.kind == ConnectionKind::Dropbox && state.connections.dropbox_app_key.is_none()
        {
            return Err(RemoteError::DropboxNotConfigured);
        }
        if state.connection_credentials_busy(&connection.connection_id)
            || state
                .connections
                .remote
                .refreshes
                .get(&connection.connection_id)
                .is_some_and(|refresh| refresh.cancelled)
        {
            return Err(RemoteError::Busy);
        }
        let mut pending = PendingRemote {
            epoch: state.epoch,
            connection,
            kind,
            http: false,
            secret: None,
            credential_generation: 0,
            retried: false,
        };
        // A live in-memory credential replaces the Keychain read. Lock, epoch change, reauth,
        // and connection removal clear it. A running refresh keeps ownership of the credential,
        // so that case and any request-building error use the Keychain path.
        let connection_id = &pending.connection.connection_id;
        if pending.connection.kind == ConnectionKind::Dropbox
            && !state
                .connections
                .remote
                .refreshes
                .contains_key(connection_id)
            && let Some(credential) = state.connections.remote.credentials.get(connection_id)
        {
            pending.secret = Some(credential.secret.clone());
            pending.credential_generation = credential.generation;
            if let Ok(request) = Self::dropbox_request(&pending) {
                let token = state.tokens.issue(TokenOwner::Remote);
                pending.http = true;
                let spec = state.register_http_task(token, request);
                state.connections.remote.pending.insert(token, pending);
                return Ok(Reply {
                    http_tasks: vec![spec],
                    ..Default::default()
                });
            }
            pending.secret = None;
            pending.credential_generation = 0;
        }
        let token = state.tokens.issue(TokenOwner::Remote);
        let account = pending.connection.keychain_account.clone();
        state.connections.remote.pending.insert(token, pending);
        Ok(Reply {
            effects: vec![Effect::KeychainGet {
                token,
                account,
                interactive: false,
            }],
            ..Default::default()
        })
    }

    pub(in crate::session) fn prepare_remote_create_destination(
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

    pub(in crate::session) fn queue_remote_create_check(
        &self,
        state: &mut State,
        owner_token: Token,
        target: &create::RemoteCreateDestination,
    ) -> Result<Reply, RemoteError> {
        let connection = self
            .local_data
            .get()
            .ok_or(RemoteError::NotStarted)?
            .connections
            .get(&target.connection_id)
            .ok_or(RemoteError::NotFound)?;
        if connection.kind != ConnectionKind::WebDav || connection.kind != target.kind {
            return Err(RemoteError::InvalidConnection);
        }
        self.queue_remote(
            state,
            connection,
            RemoteKind::CreateCheck {
                owner_token,
                path: target.path.clone(),
            },
        )
    }

    pub(in crate::session) fn queue_remote_create_write(
        &self,
        state: &mut State,
        owner_token: Token,
        target: &create::RemoteCreateDestination,
        bytes: Zeroizing<Vec<u8>>,
    ) -> Result<Reply, RemoteError> {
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

    pub(in crate::session) fn queue_remote_create_read(
        &self,
        state: &mut State,
        owner_token: Token,
        source: VaultSource,
    ) -> Result<Reply, RemoteError> {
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
                condition: ReadCondition::Unconditional,
            },
        )
    }

    pub(in crate::session) fn queue_remote_read(
        &self,
        state: &mut State,
        owner_token: Token,
        source: VaultSource,
        cache_vault_id: Option<String>,
    ) -> Result<Reply, RemoteError> {
        self.queue_remote_read_owned(
            state,
            owner_token,
            source,
            ReadOwner::Access,
            cache_vault_id,
        )
    }

    pub(in crate::session) fn queue_remote_save_read(
        &self,
        state: &mut State,
        owner_token: Token,
        source: VaultSource,
    ) -> Result<Reply, RemoteError> {
        self.queue_remote_read_owned(state, owner_token, source, ReadOwner::Save, None)
    }

    fn queue_remote_read_owned(
        &self,
        state: &mut State,
        owner_token: Token,
        mut source: VaultSource,
        owner: ReadOwner,
        cache_vault_id: Option<String>,
    ) -> Result<Reply, RemoteError> {
        let connection = self.validate_remote_source(&mut source)?;
        let condition = if matches!(owner, ReadOwner::Access)
            && let Some(vault_id) = cache_vault_id
            && let Some(meta) = self
                .local_data
                .get()
                .and_then(|local| local.cache.cached_version_meta(&vault_id, &source))
        {
            match connection.kind {
                ConnectionKind::WebDav if webdav::is_strong_version(&meta.remote_version) => {
                    ReadCondition::WebDavIfNoneMatch {
                        vault_id,
                        version: meta.remote_version,
                    }
                }
                ConnectionKind::Dropbox if meta.byte_len >= dropbox::METADATA_CHECK_MIN_BYTES => {
                    ReadCondition::DropboxMetadataCheck {
                        vault_id,
                        version: meta.remote_version,
                    }
                }
                _ => ReadCondition::Unconditional,
            }
        } else {
            ReadCondition::Unconditional
        };
        self.queue_remote(
            state,
            connection,
            RemoteKind::Read {
                owner_token,
                source,
                owner,
                condition,
            },
        )
    }

    pub(in crate::session) fn queue_remote_save_write(
        &self,
        state: &mut State,
        owner_token: Token,
        mut source: VaultSource,
        version: Option<crate::remote::RemoteVersion>,
        bytes: Zeroizing<Vec<u8>>,
    ) -> Result<Reply, save::Error> {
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

    pub(in crate::session) fn queue_remote_root_browse_locked(
        &self,
        state: &mut State,
        connection: ConnectionRecord,
    ) -> Result<Reply, RemoteError> {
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
            state.revoke_background_restore(Some(connection_id));
            if connection.kind == ConnectionKind::WebDav
                && state.connections.remote.connection_is_active(connection_id)
            {
                return Err(RemoteError::Busy);
            }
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
        })
    }

    pub fn remote_browse(&self) -> Option<RemoteBrowse> {
        self.with(|state| state.connections.remote.browse.clone())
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
                .connections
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
                display_name: Some(entry.display_name.clone()),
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

    pub(in crate::session) fn cache_authenticated_remote_raw(
        &self,
        target: &RecentVault,
        remote_version: Option<crate::remote::RemoteVersion>,
        ciphertext: &[u8],
        now_ms: u64,
    ) -> bool {
        let metadata = crate::remote::cache::CacheMetadata {
            vault_id: target.id.clone(),
            source: target.source.clone(),
            remote_version,
            updated_at_ms: now_ms,
        };
        #[cfg(test)]
        super::notify_disk_persist(super::DiskPersistHookPoint::RemoteCachePut, self);
        self.local_data
            .get()
            .is_none_or(|local| local.cache.put(&metadata, ciphertext).is_ok())
    }
}
