use super::*;

struct ScannedRemoteEvents<'a> {
    connections_changed: bool,
    added_id: Option<&'a str>,
    updated_id: Option<&'a str>,
    reauthorized_id: Option<&'a str>,
    vault_opened: bool,
    browse_changed: bool,
    remote_error: Option<RemoteError>,
    cancelled: bool,
}

fn scan_remote_events(events: &[Event]) -> ScannedRemoteEvents<'_> {
    let mut scanned = ScannedRemoteEvents {
        connections_changed: false,
        added_id: None,
        updated_id: None,
        reauthorized_id: None,
        vault_opened: false,
        browse_changed: false,
        remote_error: None,
        cancelled: false,
    };
    for event in events {
        match event {
            Event::ConnectionsChanged => scanned.connections_changed = true,
            Event::ConnectionAdded { id } => {
                scanned.connections_changed = true;
                scanned.added_id = Some(id.as_str());
            }
            Event::ConnectionUpdated { id } => {
                scanned.connections_changed = true;
                scanned.updated_id = Some(id.as_str());
            }
            Event::RemoteReauthorized { id } => scanned.reauthorized_id = Some(id.as_str()),
            Event::RemoteVaultOpened { .. } => scanned.vault_opened = true,
            Event::RemoteBrowseChanged => scanned.browse_changed = true,
            Event::ConnectionFailed(error) | Event::RemoteBrowseFailed(error) => {
                scanned.remote_error = Some(*error);
            }
            Event::DropboxAuthCancelled => scanned.cancelled = true,
            _ => {}
        }
    }
    scanned
}

impl Core {
    /// Starts Dropbox OAuth authorization, distinguishing disabled app-key configuration from generic failures.
    pub fn begin_dropbox_connect(&self) -> Result<Reply, RemoteSubmitError> {
        if !self.is_dropbox_enabled() {
            return Err(RemoteSubmitError::DropboxDisabled);
        }
        self.begin_dropbox_auth().map_err(RemoteSubmitError::Remote)
    }

    /// Resolves controller navigation, transient/persistent error state, and credential cleanup from Core events.
    pub fn resolve_remote_submit(
        &self,
        kind: &RemoteSubmitKind,
        events: &[Event],
    ) -> RemoteSubmitOutcome {
        let scanned = scan_remote_events(events);
        match kind {
            RemoteSubmitKind::AddWebDav => self.resolve_add_webdav(&scanned),
            RemoteSubmitKind::ReauthorizeWebDav {
                connection_id,
                from_browser,
                browse_folder,
                modal_reauthorize,
            } => self.resolve_reauthorize_webdav(
                connection_id,
                *from_browser,
                browse_folder,
                *modal_reauthorize,
                &scanned,
            ),
            RemoteSubmitKind::ConnectDropbox => self.resolve_connect_dropbox(&scanned),
            RemoteSubmitKind::ReauthorizeDropbox {
                connection_id,
                from_browser,
                browse_folder,
            } => Self::resolve_reauthorize_dropbox(
                connection_id,
                *from_browser,
                browse_folder,
                &scanned,
            ),
            RemoteSubmitKind::BrowseFolder {
                connection_id,
                folder_path,
            } => self.resolve_browse_folder(connection_id, folder_path, &scanned),
            RemoteSubmitKind::OpenVault => self.resolve_open_remote_vault(&scanned),
            RemoteSubmitKind::RecoverAccess { action } => {
                self.resolve_recover_access(*action, &scanned)
            }
        }
    }

    fn resolve_add_webdav(&self, scanned: &ScannedRemoteEvents<'_>) -> RemoteSubmitOutcome {
        let has_update = scanned.updated_id.is_some()
            || scanned.reauthorized_id.is_some()
            || scanned.connections_changed
            || scanned.browse_changed;
        if let Some(error) = scanned.remote_error {
            return RemoteSubmitOutcome {
                navigation: RemoteSubmitNavigation::Unchanged,
                error: Some(RemoteSubmitError::Remote(error)),
                clear_credentials: false,
                connections_changed: scanned.connections_changed,
                needs_access_refresh: false,
                cancelled: false,
            };
        }
        if !has_update {
            return RemoteSubmitOutcome {
                navigation: RemoteSubmitNavigation::Unchanged,
                error: None,
                clear_credentials: false,
                connections_changed: false,
                needs_access_refresh: false,
                cancelled: false,
            };
        }
        let navigation = if scanned.browse_changed
            && let Some(browse) = self.remote_browse()
        {
            RemoteSubmitNavigation::Browser {
                connection_id: browse.connection_id,
                browse_folder: browse.folder_path,
            }
        } else if let Some(id) = scanned.added_id {
            RemoteSubmitNavigation::Browser {
                connection_id: id.to_owned(),
                browse_folder: "/".into(),
            }
        } else {
            RemoteSubmitNavigation::Connections
        };
        RemoteSubmitOutcome {
            navigation,
            error: None,
            clear_credentials: true,
            connections_changed: scanned.connections_changed,
            needs_access_refresh: false,
            cancelled: false,
        }
    }

    fn resolve_reauthorize_webdav(
        &self,
        connection_id: &str,
        from_browser: bool,
        browse_folder: &str,
        modal_reauthorize: bool,
        scanned: &ScannedRemoteEvents<'_>,
    ) -> RemoteSubmitOutcome {
        let has_update = scanned.updated_id.is_some()
            || scanned.reauthorized_id.is_some()
            || scanned.connections_changed
            || scanned.browse_changed;
        if !has_update || scanned.remote_error.is_some() {
            return RemoteSubmitOutcome {
                navigation: RemoteSubmitNavigation::Unchanged,
                error: scanned.remote_error.map(RemoteSubmitError::Remote),
                clear_credentials: has_update && scanned.remote_error.is_some(),
                connections_changed: scanned.connections_changed,
                needs_access_refresh: false,
                cancelled: false,
            };
        }
        let default_nav = if from_browser {
            RemoteSubmitNavigation::Browser {
                connection_id: connection_id.to_owned(),
                browse_folder: browse_folder.to_owned(),
            }
        } else if modal_reauthorize {
            RemoteSubmitNavigation::Close
        } else {
            RemoteSubmitNavigation::Connections
        };
        if scanned.reauthorized_id == Some(connection_id) {
            return RemoteSubmitOutcome {
                navigation: default_nav,
                error: None,
                clear_credentials: true,
                connections_changed: scanned.connections_changed,
                needs_access_refresh: false,
                cancelled: false,
            };
        }
        self.resolve_reauthorize_webdav_target(connection_id, default_nav, scanned)
    }

    fn resolve_reauthorize_webdav_target(
        &self,
        connection_id: &str,
        default_nav: RemoteSubmitNavigation,
        scanned: &ScannedRemoteEvents<'_>,
    ) -> RemoteSubmitOutcome {
        let access = self.access_view();
        let target_matches = access
            .target
            .as_ref()
            .is_some_and(|t| t.connection_id.as_deref() == Some(connection_id));
        if !target_matches {
            return RemoteSubmitOutcome {
                navigation: default_nav,
                error: None,
                clear_credentials: true,
                connections_changed: scanned.connections_changed,
                needs_access_refresh: true,
                cancelled: false,
            };
        }
        match access.target.and_then(|t| t.unavailable_reason) {
            None => RemoteSubmitOutcome {
                navigation: RemoteSubmitNavigation::Close,
                error: None,
                clear_credentials: true,
                connections_changed: scanned.connections_changed,
                needs_access_refresh: true,
                cancelled: false,
            },
            Some(reason) => RemoteSubmitOutcome {
                navigation: RemoteSubmitNavigation::Unchanged,
                error: Some(RemoteSubmitError::Remote(remote_error_for_unavailable(
                    reason,
                ))),
                clear_credentials: true,
                connections_changed: scanned.connections_changed,
                needs_access_refresh: true,
                cancelled: false,
            },
        }
    }

    fn resolve_connect_dropbox(&self, scanned: &ScannedRemoteEvents<'_>) -> RemoteSubmitOutcome {
        if scanned.cancelled {
            return RemoteSubmitOutcome {
                navigation: RemoteSubmitNavigation::Unchanged,
                error: None,
                clear_credentials: false,
                connections_changed: false,
                needs_access_refresh: false,
                cancelled: true,
            };
        }
        if let Some(error) = scanned.remote_error {
            return RemoteSubmitOutcome {
                navigation: RemoteSubmitNavigation::Unchanged,
                error: Some(RemoteSubmitError::Remote(error)),
                clear_credentials: false,
                connections_changed: scanned.connections_changed,
                needs_access_refresh: false,
                cancelled: false,
            };
        }
        let navigation = if scanned.browse_changed
            && let Some(browse) = self.remote_browse()
        {
            RemoteSubmitNavigation::Browser {
                connection_id: browse.connection_id,
                browse_folder: browse.folder_path,
            }
        } else if let Some(id) = scanned.added_id {
            RemoteSubmitNavigation::Browser {
                connection_id: id.to_owned(),
                browse_folder: "/".into(),
            }
        } else {
            RemoteSubmitNavigation::Unchanged
        };
        RemoteSubmitOutcome {
            navigation,
            error: None,
            clear_credentials: false,
            connections_changed: scanned.connections_changed,
            needs_access_refresh: false,
            cancelled: false,
        }
    }

    fn resolve_reauthorize_dropbox(
        connection_id: &str,
        from_browser: bool,
        browse_folder: &str,
        scanned: &ScannedRemoteEvents<'_>,
    ) -> RemoteSubmitOutcome {
        if scanned.cancelled {
            return RemoteSubmitOutcome {
                navigation: RemoteSubmitNavigation::Unchanged,
                error: None,
                clear_credentials: false,
                connections_changed: false,
                needs_access_refresh: false,
                cancelled: true,
            };
        }
        if let Some(error) = scanned.remote_error {
            return RemoteSubmitOutcome {
                navigation: RemoteSubmitNavigation::Unchanged,
                error: Some(RemoteSubmitError::Remote(error)),
                clear_credentials: false,
                connections_changed: scanned.connections_changed,
                needs_access_refresh: false,
                cancelled: false,
            };
        }
        let navigation = if from_browser
            && (scanned.reauthorized_id.is_some()
                || scanned.updated_id.is_some()
                || scanned.connections_changed)
        {
            RemoteSubmitNavigation::Browser {
                connection_id: connection_id.to_owned(),
                browse_folder: browse_folder.to_owned(),
            }
        } else {
            RemoteSubmitNavigation::Unchanged
        };
        RemoteSubmitOutcome {
            navigation,
            error: None,
            clear_credentials: false,
            connections_changed: scanned.connections_changed,
            needs_access_refresh: false,
            cancelled: false,
        }
    }

    fn resolve_browse_folder(
        &self,
        connection_id: &str,
        folder_path: &str,
        scanned: &ScannedRemoteEvents<'_>,
    ) -> RemoteSubmitOutcome {
        if let Some(error) = scanned.remote_error {
            return RemoteSubmitOutcome {
                navigation: RemoteSubmitNavigation::Unchanged,
                error: Some(RemoteSubmitError::Remote(error)),
                clear_credentials: false,
                connections_changed: scanned.connections_changed,
                needs_access_refresh: false,
                cancelled: false,
            };
        }
        let navigation = if scanned.browse_changed {
            let (conn, path) = self
                .remote_browse()
                .map(|b| (b.connection_id, b.folder_path))
                .unwrap_or_else(|| (connection_id.to_owned(), folder_path.to_owned()));
            RemoteSubmitNavigation::Browser {
                connection_id: conn,
                browse_folder: path,
            }
        } else {
            RemoteSubmitNavigation::Unchanged
        };
        RemoteSubmitOutcome {
            navigation,
            error: None,
            clear_credentials: false,
            connections_changed: scanned.connections_changed,
            needs_access_refresh: false,
            cancelled: false,
        }
    }

    fn resolve_open_remote_vault(&self, scanned: &ScannedRemoteEvents<'_>) -> RemoteSubmitOutcome {
        if let Some(error) = scanned.remote_error {
            return RemoteSubmitOutcome {
                navigation: RemoteSubmitNavigation::Unchanged,
                error: Some(RemoteSubmitError::Remote(error)),
                clear_credentials: false,
                connections_changed: scanned.connections_changed,
                needs_access_refresh: true,
                cancelled: false,
            };
        }
        if scanned.vault_opened {
            return RemoteSubmitOutcome {
                navigation: RemoteSubmitNavigation::Close,
                error: None,
                clear_credentials: false,
                connections_changed: scanned.connections_changed,
                needs_access_refresh: true,
                cancelled: false,
            };
        }
        let access = self.access_view();
        let error = access.issue.map(|issue| RemoteSubmitError::AccessIssue {
            issue,
            unavailable_reason: access.target.and_then(|t| t.unavailable_reason),
        });
        RemoteSubmitOutcome {
            navigation: RemoteSubmitNavigation::Unchanged,
            error,
            clear_credentials: false,
            connections_changed: scanned.connections_changed,
            needs_access_refresh: true,
            cancelled: false,
        }
    }

    fn resolve_recover_access(
        &self,
        action: AccessActionKind,
        scanned: &ScannedRemoteEvents<'_>,
    ) -> RemoteSubmitOutcome {
        let access = self.access_view();
        let reason = access.target.as_ref().and_then(|t| t.unavailable_reason);
        let recovered = scanned.reauthorized_id.is_some()
            || scanned.vault_opened
            || (action == AccessActionKind::OpenOfflineCache
                && access.target.is_some()
                && reason.is_none());
        if recovered {
            return RemoteSubmitOutcome {
                navigation: RemoteSubmitNavigation::Close,
                error: None,
                clear_credentials: false,
                connections_changed: scanned.connections_changed,
                needs_access_refresh: true,
                cancelled: false,
            };
        }
        let error = reason
            .map(remote_error_for_unavailable)
            .or(scanned.remote_error)
            .map(RemoteSubmitError::Remote);
        RemoteSubmitOutcome {
            navigation: RemoteSubmitNavigation::Unchanged,
            error,
            clear_credentials: false,
            connections_changed: scanned.connections_changed,
            needs_access_refresh: true,
            cancelled: false,
        }
    }
}
