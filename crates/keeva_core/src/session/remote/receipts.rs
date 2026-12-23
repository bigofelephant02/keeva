use super::http::Receipt;
use super::types::ReadCondition;
use super::*;
use crate::connections::ConnectionKind;
use crate::http::{HttpError, HttpResponse};
use crate::remote::{
    DropboxSecret, RemoteBrowse, RemoteEntry, RemoteWriteError, VaultSource, dropbox, webdav,
};

impl Core {
    pub(in crate::session) fn report_remote_receipt(&self, outcome: Outcome, now_ms: u64) -> Reply {
        let Ok(receipt) = Receipt::try_from(outcome) else {
            return Reply::default();
        };
        self.report_remote_fact(receipt, now_ms)
    }

    pub(in crate::session) fn report_remote_http(
        &self,
        token: Token,
        result: Result<HttpResponse, HttpError>,
        detail: Option<SystemErrorDetail>,
        now_ms: u64,
    ) -> Reply {
        self.report_remote_fact(
            Receipt::HttpResponse {
                token,
                result,
                detail,
            },
            now_ms,
        )
    }

    fn report_remote_fact(&self, receipt: Receipt, now_ms: u64) -> Reply {
        let Some(token) = receipt_token(&receipt) else {
            return Reply::default();
        };
        if self.with(|state| {
            state
                .connections
                .remote
                .refreshes
                .values()
                .any(|refresh| refresh.token == token)
        }) {
            return self.report_remote_refresh(receipt, now_ms);
        }
        let Some(pending) = self.take_fact_pending(token) else {
            return Reply::default();
        };
        match receipt {
            Receipt::KeychainRead { result, .. } if !pending.http => {
                self.handle_keychain_read_fact(pending, result, now_ms)
            }
            Receipt::HttpResponse { result, detail, .. } if pending.http => {
                self.handle_http_response_fact(pending, result, detail, now_ms)
            }
            _ => Reply::default(),
        }
    }

    fn take_fact_pending(&self, token: Token) -> Option<PendingRemote> {
        let pending = self.with(|state| {
            if state
                .connections
                .remote
                .pending
                .get(&token)
                .is_some_and(|pending| pending.http)
                && state.connections.active_http_tasks.contains_key(&token)
            {
                return None;
            }
            let pending = state.connections.remote.pending.remove(&token);
            if pending.is_some() {
                state.tokens.remove(token);
            }
            pending
        })?;
        let invalid = self.with(|state| {
            state.epoch != pending.epoch
                || state.access.stopped
                || (pending.connection.kind == ConnectionKind::Dropbox
                    && state.connections.dropbox_app_key.is_none())
        });
        (!invalid).then_some(pending)
    }

    fn handle_keychain_read_fact(
        &self,
        pending: PendingRemote,
        result: Result<Zeroizing<Vec<u8>>, KeychainError>,
        now_ms: u64,
    ) -> Reply {
        let bytes = match result {
            Ok(bytes) if bytes.len() <= dropbox::MAX_METADATA_BYTES => bytes,
            _ => return self.fail_remote(pending, RemoteError::AuthExpired, None, now_ms),
        };
        if pending.connection.kind == ConnectionKind::Dropbox {
            let Ok(secret) = serde_json::from_slice::<DropboxSecret>(&bytes) else {
                return self.fail_remote(pending, RemoteError::AuthExpired, None, now_ms);
            };
            return self.start_dropbox_from_credential(pending, secret, now_ms);
        }
        let Ok(secret) = serde_json::from_slice::<WebDavSecret>(&bytes) else {
            return self.fail_remote(pending, RemoteError::AuthExpired, None, now_ms);
        };
        match Self::webdav_request(&pending, &secret) {
            Ok(request) => self.start_remote_http(pending, request),
            Err(error) => self.fail_remote(pending, error, None, now_ms),
        }
    }

    fn handle_http_response_fact(
        &self,
        pending: PendingRemote,
        result: Result<HttpResponse, HttpError>,
        detail: Option<SystemErrorDetail>,
        now_ms: u64,
    ) -> Reply {
        if pending.connection.kind == ConnectionKind::Dropbox
            && result.as_ref().is_ok_and(|response| response.status == 401)
        {
            if pending.retried {
                return self.fail_remote(pending, RemoteError::AuthExpired, detail, now_ms);
            }
            return self.begin_remote_refresh(pending, now_ms);
        }
        self.complete_remote_http(pending, result, detail, now_ms)
    }

    fn complete_remote_http(
        &self,
        pending: PendingRemote,
        result: Result<HttpResponse, HttpError>,
        detail: Option<SystemErrorDetail>,
        now_ms: u64,
    ) -> Reply {
        if matches!(pending.kind, RemoteKind::Browse { .. }) {
            return self.complete_browse_http(pending, result, detail, now_ms);
        }
        if matches!(pending.kind, RemoteKind::Read { .. }) {
            return self.complete_read_http(pending, result, detail, now_ms);
        }
        match &pending.kind {
            RemoteKind::Browse { .. } | RemoteKind::Read { .. } => unreachable!("handled above"),
            RemoteKind::CreateCheck { owner_token, .. } => {
                self.complete_create_check_http(*owner_token, result, now_ms)
            }
            RemoteKind::CreateWrite {
                owner_token, path, ..
            } => self.complete_create_write_http(&pending, *owner_token, path, result, now_ms),
            RemoteKind::Write { owner_token, .. } => {
                self.complete_write_http(&pending, *owner_token, result, now_ms)
            }
        }
    }

    fn complete_browse_http(
        &self,
        mut pending: PendingRemote,
        result: Result<HttpResponse, HttpError>,
        detail: Option<SystemErrorDetail>,
        now_ms: u64,
    ) -> Reply {
        if pending.connection.kind != ConnectionKind::Dropbox {
            let folder_path = match &pending.kind {
                RemoteKind::Browse { folder_path, .. } => folder_path,
                _ => unreachable!("called only for RemoteKind::Browse"),
            };
            return match result.map_err(transport_error).and_then(|response| {
                webdav::parse_propfind_response(&pending.connection, folder_path, response)
                    .map_err(protocol_error)
            }) {
                Ok(browse) => self.publish_remote_browse(pending.epoch, browse),
                Err(error) => self.fail_remote(pending, error, detail, now_ms),
            };
        }
        let page = match result
            .map_err(transport_error)
            .and_then(dropbox::parse_list)
        {
            Ok(page) => page,
            Err(error) => return self.fail_remote(pending, error, detail, now_ms),
        };
        let next_request = match &mut pending.kind {
            RemoteKind::Browse {
                folder_path,
                entries,
                pages,
                entry_count,
                cursor,
            } => {
                *pages += 1;
                *entry_count += page.entry_count;
                if *entry_count > 5000 || (*pages >= 20 && page.cursor.is_some()) {
                    Err(RemoteError::TooLarge)
                } else {
                    entries.extend(page.entries);
                    let mut ids = std::collections::HashSet::new();
                    if entries.iter().any(|e| !ids.insert(e.file_id.as_deref())) {
                        Err(RemoteError::InvalidResponse)
                    } else {
                        *cursor = page.cursor;
                        if cursor.is_some() {
                            Ok(None)
                        } else {
                            Ok(Some(RemoteBrowse {
                                connection_id: pending.connection.connection_id.clone(),
                                folder_path: folder_path.clone(),
                                entries: std::mem::take(entries),
                            }))
                        }
                    }
                }
            }
            _ => unreachable!("called only for RemoteKind::Browse"),
        };
        match next_request {
            Err(error) => self.fail_remote(pending, error, detail, now_ms),
            Ok(Some(browse)) => self.publish_remote_browse(pending.epoch, browse),
            Ok(None) => match Self::dropbox_request(&pending) {
                Ok(request) => self.start_remote_http(pending, request),
                Err(error) => self.fail_remote(pending, error, detail, now_ms),
            },
        }
    }

    fn complete_read_http(
        &self,
        pending: PendingRemote,
        result: Result<HttpResponse, HttpError>,
        detail: Option<SystemErrorDetail>,
        now_ms: u64,
    ) -> Reply {
        let (owner_token, source, owner, condition) = match &pending.kind {
            RemoteKind::Read {
                owner_token,
                source,
                owner,
                condition,
            } => (*owner_token, source.clone(), *owner, condition.clone()),
            _ => unreachable!("called only for RemoteKind::Read"),
        };
        let response = match result {
            Ok(response) => response,
            Err(error) => {
                return self.report_remote_read_result(
                    owner_token,
                    source,
                    owner,
                    Err(transport_error(error)),
                    now_ms,
                );
            }
        };
        let read = match condition {
            ReadCondition::DropboxMetadataCheck { vault_id, version } => {
                match dropbox::parse_metadata_version(&pending.connection, &source, response) {
                    Err(error) => Err(error),
                    Ok(remote_version) => {
                        let cached = (remote_version == version)
                            .then(|| {
                                self.local_data
                                    .get()
                                    .and_then(|local| local.cache.read_verified(&vault_id, &source))
                            })
                            .flatten()
                            .filter(|cached| {
                                cached.remote_version.as_ref() == Some(&remote_version)
                            });
                        match cached {
                            Some(cached) => dropbox::source_read_from_cached(
                                &pending.connection,
                                &source,
                                cached.bytes,
                                remote_version,
                            ),
                            None => {
                                return self
                                    .retry_unconditional_remote_read(pending, detail, now_ms);
                            }
                        }
                    }
                }
            }
            ReadCondition::WebDavIfNoneMatch { vault_id, version } => {
                let VaultSource::WebDav { remote_path, .. } = &source else {
                    return self.fail_remote(pending, RemoteError::InvalidPath, detail, now_ms);
                };
                match webdav::parse_conditional_get_response(
                    &pending.connection,
                    remote_path,
                    response,
                    Some(&version),
                )
                .map_err(protocol_error)
                {
                    Err(error) => Err(error),
                    Ok(webdav::GetOutcome::Modified(read)) => Ok(read),
                    Ok(webdav::GetOutcome::NotModified { remote_version }) => {
                        let cached = self
                            .local_data
                            .get()
                            .and_then(|local| local.cache.read_verified(&vault_id, &source))
                            .filter(|cached| {
                                cached.remote_version.as_ref() == Some(&remote_version)
                            });
                        match cached {
                            Some(cached) => webdav::source_read_from_cached(
                                &pending.connection,
                                remote_path,
                                cached.bytes,
                                remote_version,
                            )
                            .map_err(protocol_error),
                            None => {
                                return self
                                    .retry_unconditional_remote_read(pending, detail, now_ms);
                            }
                        }
                    }
                }
            }
            ReadCondition::Unconditional => match pending.connection.kind {
                ConnectionKind::Dropbox => {
                    dropbox::parse_download(&pending.connection, &source, response)
                }
                ConnectionKind::WebDav => {
                    let VaultSource::WebDav { remote_path, .. } = &source else {
                        return self.fail_remote(pending, RemoteError::InvalidPath, detail, now_ms);
                    };
                    webdav::parse_get_response(&pending.connection, remote_path, response)
                        .map_err(protocol_error)
                }
            },
        };
        self.report_remote_read_result(owner_token, source, owner, read, now_ms)
    }

    fn retry_unconditional_remote_read(
        &self,
        mut pending: PendingRemote,
        detail: Option<SystemErrorDetail>,
        now_ms: u64,
    ) -> Reply {
        if let RemoteKind::Read { condition, .. } = &mut pending.kind {
            *condition = ReadCondition::Unconditional;
        }
        if pending.connection.kind == ConnectionKind::Dropbox {
            return match Self::dropbox_request(&pending) {
                Ok(request) => self.start_remote_http(pending, request),
                Err(error) => self.fail_remote(pending, error, detail, now_ms),
            };
        }
        let (owner_token, source, owner) = match &pending.kind {
            RemoteKind::Read {
                owner_token,
                source,
                owner,
                ..
            } => (*owner_token, source.clone(), *owner),
            _ => unreachable!("called only for RemoteKind::Read"),
        };
        let reply = self.with(|state| {
            if state.epoch != pending.epoch || state.access.stopped {
                return Ok(Reply::default());
            }
            self.queue_remote(state, pending.connection, pending.kind)
        });
        match reply {
            Ok(reply) => reply,
            Err(error) => {
                self.report_remote_read_result(owner_token, source, owner, Err(error), now_ms)
            }
        }
    }

    fn report_remote_read_result(
        &self,
        owner_token: Token,
        source: VaultSource,
        owner: ReadOwner,
        result: Result<crate::remote::SourceRead, RemoteError>,
        now_ms: u64,
    ) -> Reply {
        match owner {
            ReadOwner::Access => self.report_remote_access_read(owner_token, result, now_ms),
            ReadOwner::Save => self.report_remote_save_read(owner_token, result, now_ms),
            ReadOwner::Create => {
                self.report_remote_create_read(owner_token, source, result, now_ms)
            }
        }
    }

    fn complete_create_check_http(
        &self,
        owner_token: Token,
        result: Result<HttpResponse, HttpError>,
        now_ms: u64,
    ) -> Reply {
        let mapped = result.map_err(transport_error).and_then(|response| {
            webdav::classify_exists_response(&response).map_err(protocol_error)
        });
        self.report_remote_create_check(owner_token, mapped, now_ms)
    }

    fn complete_create_write_http(
        &self,
        pending: &PendingRemote,
        owner_token: Token,
        path: &str,
        result: Result<HttpResponse, HttpError>,
        now_ms: u64,
    ) -> Reply {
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
                            remote_path: path.to_owned(),
                        },
                        None,
                    )
                }),
            Err(HttpError::Network | HttpError::Timeout | HttpError::OutcomeUncertain) => {
                Err(RemoteWriteError::OutcomeUncertain)
            }
            Err(error) => Err(RemoteWriteError::Failed(transport_error(error))),
        };
        self.report_remote_create_write(owner_token, result, now_ms)
    }

    fn complete_write_http(
        &self,
        pending: &PendingRemote,
        owner_token: Token,
        result: Result<HttpResponse, HttpError>,
        now_ms: u64,
    ) -> Reply {
        let result = match result {
            Ok(response) if pending.connection.kind == ConnectionKind::Dropbox => {
                dropbox::classify_upload(&response)
            }
            Ok(response) => webdav::classify_put_response(&response).map_err(webdav_write_error),
            Err(HttpError::Network | HttpError::Timeout | HttpError::OutcomeUncertain) => {
                Err(RemoteWriteError::OutcomeUncertain)
            }
            Err(error) => {
                return self.report_remote_save_failure(owner_token, transport_error(error));
            }
        };
        self.report_remote_save_write(owner_token, result, now_ms)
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
                || (is_dropbox && state.connections.dropbox_app_key.is_none())
            {
                return Reply::default();
            }
            state.connections.remote.browse = Some(browse);
            Reply {
                events: vec![Event::RemoteBrowseChanged],
                ..Default::default()
            }
        })
    }

    pub(super) fn fail_remote(
        &self,
        pending: PendingRemote,
        error: RemoteError,
        _detail: Option<SystemErrorDetail>,
        now_ms: u64,
    ) -> Reply {
        match pending.kind {
            RemoteKind::Browse { .. } => self.with(|state| {
                if state.epoch != pending.epoch
                    || state.access.stopped
                    || (pending.connection.kind == ConnectionKind::Dropbox
                        && state.connections.dropbox_app_key.is_none())
                {
                    return Reply::default();
                }
                Reply {
                    events: vec![Event::RemoteBrowseFailed(error)],
                    ..Default::default()
                }
            }),
            RemoteKind::Read {
                owner_token,
                owner,
                source,
                ..
            } => match owner {
                ReadOwner::Access => {
                    self.report_remote_access_read(owner_token, Err(error), now_ms)
                }
                ReadOwner::Save => self.report_remote_save_read(owner_token, Err(error), now_ms),
                ReadOwner::Create => {
                    self.report_remote_create_read(owner_token, source, Err(error), now_ms)
                }
            },
            RemoteKind::CreateCheck { owner_token, .. } => {
                self.report_remote_create_check(owner_token, Err(error), now_ms)
            }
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
}
