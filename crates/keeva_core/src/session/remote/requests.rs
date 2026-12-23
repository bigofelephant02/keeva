use super::types::ReadCondition;
use super::*;
use crate::http::HttpRequest;
use crate::remote::{DropboxSecret, VaultSource, dropbox, webdav};

impl Core {
    pub(super) fn webdav_request(
        pending: &PendingRemote,
        secret: &WebDavSecret,
    ) -> Result<HttpRequest, RemoteError> {
        match &pending.kind {
            RemoteKind::Browse { folder_path, .. } => {
                webdav::build_propfind_request(&pending.connection, secret, folder_path)
            }
            RemoteKind::Read {
                source: VaultSource::WebDav { remote_path, .. },
                condition,
                ..
            } => {
                let expected = match condition {
                    ReadCondition::WebDavIfNoneMatch { version, .. } => Some(version),
                    _ => None,
                };
                webdav::build_conditional_get_request(
                    &pending.connection,
                    secret,
                    remote_path,
                    expected,
                )
            }
            RemoteKind::CreateCheck { path, .. } => {
                webdav::build_exists_request(&pending.connection, secret, path)
            }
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

    pub(super) fn dropbox_request(pending: &PendingRemote) -> Result<HttpRequest, RemoteError> {
        let secret = pending.secret.as_ref().ok_or(RemoteError::AuthExpired)?;
        match &pending.kind {
            RemoteKind::Browse {
                folder_path,
                cursor,
                ..
            } => dropbox::list_request(secret, folder_path, cursor.as_deref().map(String::as_str)),
            RemoteKind::Read {
                source, condition, ..
            } => {
                if matches!(condition, ReadCondition::DropboxMetadataCheck { .. }) {
                    dropbox::metadata_request(&pending.connection, secret, source)
                } else {
                    dropbox::download_request(&pending.connection, secret, source)
                }
            }
            RemoteKind::CreateCheck { .. } => Err(RemoteError::Unsupported),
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

    pub(super) fn start_dropbox_from_credential(
        &self,
        mut pending: PendingRemote,
        secret: DropboxSecret,
        now_ms: u64,
    ) -> Reply {
        let pending = self.with(|state| {
            if state.epoch != pending.epoch
                || state.access.stopped
                || state.connections.dropbox_app_key.is_none()
            {
                return None;
            }
            let connection_id = pending.connection.connection_id.clone();
            if let Some(refresh) = state.connections.remote.refreshes.get_mut(&connection_id) {
                refresh.waiting.push(pending);
                return None;
            }
            let credential = state
                .connections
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
            Err(error) => self.fail_remote(pending, error, None, now_ms),
        }
    }

    pub(super) fn start_remote_http(
        &self,
        mut pending: PendingRemote,
        request: HttpRequest,
    ) -> Reply {
        self.with(|state| {
            if pending.epoch != state.epoch
                || state.access.stopped
                || (pending.connection.kind == crate::connections::ConnectionKind::Dropbox
                    && state.connections.dropbox_app_key.is_none())
            {
                return Reply::default();
            }
            let token = state.tokens.issue(TokenOwner::Remote);
            pending.http = true;
            let spec = state.register_http_task(token, request);
            state.connections.remote.pending.insert(token, pending);
            Reply {
                http_tasks: vec![spec],
                ..Default::default()
            }
        })
    }
}
