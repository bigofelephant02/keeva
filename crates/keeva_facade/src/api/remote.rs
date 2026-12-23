//! Remote selection projections. HTTP requests, credentials and versions stay in Rust.

use keeva_core::{self as domain, connections::ConnectionKind, remote};

use super::access::{AccessIntentKind, AccessIssue};
use super::session::{EventView, core};
use super::ui::{CommandResultView, dispatch_reply_wait};
use super::vault::UnavailableReasonView;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum VaultSourceKindView {
    Local,
    WebDav,
    Dropbox,
}

impl From<domain::VaultSourceKind> for VaultSourceKindView {
    fn from(value: domain::VaultSourceKind) -> Self {
        match value {
            domain::VaultSourceKind::Local => Self::Local,
            domain::VaultSourceKind::WebDav => Self::WebDav,
            domain::VaultSourceKind::Dropbox => Self::Dropbox,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ConnectionKindView {
    WebDav,
    Dropbox,
}

impl From<ConnectionKind> for ConnectionKindView {
    fn from(value: ConnectionKind) -> Self {
        match value {
            ConnectionKind::WebDav => Self::WebDav,
            ConnectionKind::Dropbox => Self::Dropbox,
        }
    }
}

pub struct ConnectionSummaryView {
    pub id: String,
    pub kind: ConnectionKindView,
    pub display_name: String,
}

impl From<domain::ConnectionSummary> for ConnectionSummaryView {
    fn from(value: domain::ConnectionSummary) -> Self {
        Self {
            id: value.id,
            kind: value.kind.into(),
            display_name: value.display_name,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RemoteEntryKindView {
    Folder,
    Vault,
}

impl From<remote::RemoteEntryKind> for RemoteEntryKindView {
    fn from(value: remote::RemoteEntryKind) -> Self {
        match value {
            remote::RemoteEntryKind::Folder => Self::Folder,
            remote::RemoteEntryKind::Vault => Self::Vault,
        }
    }
}

pub struct RemoteEntryView {
    pub path: String,
    pub display_name: String,
    pub kind: RemoteEntryKindView,
    pub file_id: Option<String>,
}

impl From<remote::RemoteEntry> for RemoteEntryView {
    fn from(value: remote::RemoteEntry) -> Self {
        Self {
            path: value.path,
            display_name: value.display_name,
            kind: value.kind.into(),
            file_id: value.file_id,
        }
    }
}

pub struct RemoteBrowseView {
    pub connection_id: String,
    pub folder_path: String,
    pub entries: Vec<RemoteEntryView>,
}

impl From<remote::RemoteBrowse> for RemoteBrowseView {
    fn from(value: remote::RemoteBrowse) -> Self {
        Self {
            connection_id: value.connection_id,
            folder_path: value.folder_path,
            entries: value.entries.into_iter().map(Into::into).collect(),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RemoteErrorView {
    InvalidUrl,
    InvalidPath,
    InvalidResponse,
    TooLarge,
    TlsFailed,
    InsecureTransport,
    InvalidConnection,
    NotStarted,
    Busy,
    Keychain,
    Storage,
    NotFound,
    Unsupported,
    DropboxNotConfigured,
    AuthExpired,
    NetworkUnavailable,
}

impl From<domain::RemoteError> for RemoteErrorView {
    fn from(value: domain::RemoteError) -> Self {
        match value {
            domain::RemoteError::InvalidUrl => Self::InvalidUrl,
            domain::RemoteError::InvalidPath => Self::InvalidPath,
            domain::RemoteError::InvalidResponse => Self::InvalidResponse,
            domain::RemoteError::TooLarge => Self::TooLarge,
            domain::RemoteError::TlsFailed => Self::TlsFailed,
            domain::RemoteError::InsecureTransport => Self::InsecureTransport,
            domain::RemoteError::InvalidConnection => Self::InvalidConnection,
            domain::RemoteError::NotStarted => Self::NotStarted,
            domain::RemoteError::Busy => Self::Busy,
            domain::RemoteError::Keychain => Self::Keychain,
            domain::RemoteError::Storage => Self::Storage,
            domain::RemoteError::NotFound => Self::NotFound,
            domain::RemoteError::Unsupported => Self::Unsupported,
            domain::RemoteError::DropboxNotConfigured => Self::DropboxNotConfigured,
            domain::RemoteError::AuthExpired => Self::AuthExpired,
            domain::RemoteError::NetworkUnavailable => Self::NetworkUnavailable,
        }
    }
}

impl From<RemoteErrorView> for domain::RemoteError {
    fn from(value: RemoteErrorView) -> Self {
        match value {
            RemoteErrorView::InvalidUrl => Self::InvalidUrl,
            RemoteErrorView::InvalidPath => Self::InvalidPath,
            RemoteErrorView::InvalidResponse => Self::InvalidResponse,
            RemoteErrorView::TooLarge => Self::TooLarge,
            RemoteErrorView::TlsFailed => Self::TlsFailed,
            RemoteErrorView::InsecureTransport => Self::InsecureTransport,
            RemoteErrorView::InvalidConnection => Self::InvalidConnection,
            RemoteErrorView::NotStarted => Self::NotStarted,
            RemoteErrorView::Busy => Self::Busy,
            RemoteErrorView::Keychain => Self::Keychain,
            RemoteErrorView::Storage => Self::Storage,
            RemoteErrorView::NotFound => Self::NotFound,
            RemoteErrorView::Unsupported => Self::Unsupported,
            RemoteErrorView::DropboxNotConfigured => Self::DropboxNotConfigured,
            RemoteErrorView::AuthExpired => Self::AuthExpired,
            RemoteErrorView::NetworkUnavailable => Self::NetworkUnavailable,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum RemoteSubmitErrorView {
    Remote {
        error: RemoteErrorView,
    },
    AccessIssue {
        issue: AccessIssue,
        unavailable_reason: Option<UnavailableReasonView>,
    },
    DropboxDisabled,
}

impl From<domain::RemoteSubmitError> for RemoteSubmitErrorView {
    fn from(value: domain::RemoteSubmitError) -> Self {
        match value {
            domain::RemoteSubmitError::Remote(error) => Self::Remote {
                error: error.into(),
            },
            domain::RemoteSubmitError::AccessIssue {
                issue,
                unavailable_reason,
            } => Self::AccessIssue {
                issue: issue.into(),
                unavailable_reason: unavailable_reason.map(Into::into),
            },
            domain::RemoteSubmitError::DropboxDisabled => Self::DropboxDisabled,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum RemoteSubmitKindView {
    AddWebDav,
    ReauthorizeWebDav {
        connection_id: String,
        from_browser: bool,
        browse_folder: String,
        modal_reauthorize: bool,
    },
    ConnectDropbox,
    ReauthorizeDropbox {
        connection_id: String,
        from_browser: bool,
        browse_folder: String,
    },
    BrowseFolder {
        connection_id: String,
        folder_path: String,
    },
    OpenVault,
    RecoverAccess {
        action: AccessIntentKind,
    },
}

impl From<RemoteSubmitKindView> for domain::RemoteSubmitKind {
    fn from(value: RemoteSubmitKindView) -> Self {
        match value {
            RemoteSubmitKindView::AddWebDav => Self::AddWebDav,
            RemoteSubmitKindView::ReauthorizeWebDav {
                connection_id,
                from_browser,
                browse_folder,
                modal_reauthorize,
            } => Self::ReauthorizeWebDav {
                connection_id,
                from_browser,
                browse_folder,
                modal_reauthorize,
            },
            RemoteSubmitKindView::ConnectDropbox => Self::ConnectDropbox,
            RemoteSubmitKindView::ReauthorizeDropbox {
                connection_id,
                from_browser,
                browse_folder,
            } => Self::ReauthorizeDropbox {
                connection_id,
                from_browser,
                browse_folder,
            },
            RemoteSubmitKindView::BrowseFolder {
                connection_id,
                folder_path,
            } => Self::BrowseFolder {
                connection_id,
                folder_path,
            },
            RemoteSubmitKindView::OpenVault => Self::OpenVault,
            RemoteSubmitKindView::RecoverAccess { action } => Self::RecoverAccess {
                action: action.into(),
            },
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum RemoteSubmitNavigationView {
    Unchanged,
    Connections,
    Browser {
        connection_id: String,
        browse_folder: String,
    },
    Close,
}

impl From<domain::RemoteSubmitNavigation> for RemoteSubmitNavigationView {
    fn from(value: domain::RemoteSubmitNavigation) -> Self {
        match value {
            domain::RemoteSubmitNavigation::Unchanged => Self::Unchanged,
            domain::RemoteSubmitNavigation::Connections => Self::Connections,
            domain::RemoteSubmitNavigation::Browser {
                connection_id,
                browse_folder,
            } => Self::Browser {
                connection_id,
                browse_folder,
            },
            domain::RemoteSubmitNavigation::Close => Self::Close,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RemoteSubmitOutcomeView {
    pub navigation: RemoteSubmitNavigationView,
    pub error: Option<RemoteSubmitErrorView>,
    pub clear_credentials: bool,
    pub connections_changed: bool,
    pub needs_access_refresh: bool,
    pub cancelled: bool,
}

impl From<domain::RemoteSubmitOutcome> for RemoteSubmitOutcomeView {
    fn from(value: domain::RemoteSubmitOutcome) -> Self {
        Self {
            navigation: value.navigation.into(),
            error: value.error.map(Into::into),
            clear_credentials: value.clear_credentials,
            connections_changed: value.connections_changed,
            needs_access_refresh: value.needs_access_refresh,
            cancelled: value.cancelled,
        }
    }
}

fn remote_events_from_views(events: Vec<EventView>) -> Vec<domain::Event> {
    events
        .into_iter()
        .filter_map(|event| match event {
            EventView::ConnectionsChanged => Some(domain::Event::ConnectionsChanged),
            EventView::ConnectionAdded { id } => Some(domain::Event::ConnectionAdded { id }),
            EventView::ConnectionUpdated { id } => Some(domain::Event::ConnectionUpdated { id }),
            EventView::ConnectionFailed { error } => {
                Some(domain::Event::ConnectionFailed(error.into()))
            }
            EventView::RemoteBrowseChanged => Some(domain::Event::RemoteBrowseChanged),
            EventView::RemoteBrowseFailed { error } => {
                Some(domain::Event::RemoteBrowseFailed(error.into()))
            }
            EventView::RemoteReauthorized { id } => Some(domain::Event::RemoteReauthorized { id }),
            EventView::RemoteVaultOpened { id } => Some(domain::Event::RemoteVaultOpened { id }),
            EventView::DropboxAuthCancelled => Some(domain::Event::DropboxAuthCancelled),
            _ => None,
        })
        .collect()
}

#[flutter_rust_bridge::frb(sync)]
pub fn list_connections() -> Vec<ConnectionSummaryView> {
    core()
        .list_connections()
        .into_iter()
        .map(Into::into)
        .collect()
}

/// The form values are transient. No credential or server URL is projected back to Dart.
pub fn add_webdav_connection(
    display_name: String,
    base_url: String,
    username: String,
    password: String,
) -> Result<CommandResultView, RemoteErrorView> {
    core()
        .add_webdav_connection(
            display_name,
            base_url,
            domain::Zeroizing::new(username),
            domain::Zeroizing::new(password),
        )
        .map(dispatch_reply_wait)
        .map_err(Into::into)
}

pub fn update_webdav_credentials(
    connection_id: String,
    username: String,
    password: String,
) -> Result<CommandResultView, RemoteErrorView> {
    core()
        .update_webdav_credentials(
            &connection_id,
            domain::Zeroizing::new(username),
            domain::Zeroizing::new(password),
        )
        .map(dispatch_reply_wait)
        .map_err(Into::into)
}

pub fn reauthorize_dropbox_connection(
    connection_id: String,
) -> Result<CommandResultView, RemoteErrorView> {
    core()
        .reauthorize_dropbox_connection(&connection_id)
        .map(dispatch_reply_wait)
        .map_err(Into::into)
}

pub(crate) fn begin_dropbox_connect_with(
    target: &domain::Core,
) -> Result<CommandResultView, RemoteSubmitErrorView> {
    target
        .begin_dropbox_connect()
        .map(dispatch_reply_wait)
        .map_err(Into::into)
}

pub fn begin_dropbox_connect() -> Result<CommandResultView, RemoteSubmitErrorView> {
    begin_dropbox_connect_with(core())
}

pub(crate) fn resolve_remote_submit_with(
    target: &domain::Core,
    kind: RemoteSubmitKindView,
    events: Vec<EventView>,
) -> RemoteSubmitOutcomeView {
    let core_kind = kind.into();
    let core_events = remote_events_from_views(events);
    target
        .resolve_remote_submit(&core_kind, &core_events)
        .into()
}

#[flutter_rust_bridge::frb(sync)]
pub fn resolve_remote_submit(
    kind: RemoteSubmitKindView,
    events: Vec<EventView>,
) -> RemoteSubmitOutcomeView {
    resolve_remote_submit_with(core(), kind, events)
}

#[flutter_rust_bridge::frb(sync)]
pub fn remote_error_for_unavailable(reason: UnavailableReasonView) -> RemoteErrorView {
    domain::remote_error_for_unavailable(reason.into()).into()
}

pub fn delete_connection(connection_id: String) -> Result<CommandResultView, RemoteErrorView> {
    core()
        .delete_connection(&connection_id)
        .map(dispatch_reply_wait)
        .map_err(Into::into)
}

pub fn browse_remote_folder(
    connection_id: String,
    folder_path: String,
) -> Result<CommandResultView, RemoteErrorView> {
    core()
        .browse_remote_folder(&connection_id, &folder_path)
        .map(dispatch_reply_wait)
        .map_err(Into::into)
}

#[flutter_rust_bridge::frb(sync)]
pub fn remote_browse() -> Option<RemoteBrowseView> {
    core().remote_browse().map(Into::into)
}

pub fn open_remote_vault(
    connection_id: String,
    path: String,
    file_id: Option<String>,
    now_ms: u64,
) -> Result<CommandResultView, RemoteErrorView> {
    core()
        .open_remote_entry(&connection_id, &path, file_id.as_deref(), now_ms)
        .map(dispatch_reply_wait)
        .map_err(Into::into)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn remote_browse_projection_keeps_selection_identity_without_remote_versions() {
        let view = RemoteBrowseView::from(remote::RemoteBrowse {
            connection_id: "synthetic-connection".into(),
            folder_path: "/synthetic".into(),
            entries: vec![
                remote::RemoteEntry {
                    path: "/synthetic/nested".into(),
                    display_name: "nested".into(),
                    kind: remote::RemoteEntryKind::Folder,
                    file_id: None,
                    remote_version: None,
                },
                remote::RemoteEntry {
                    path: "/synthetic/vault.kdbx".into(),
                    display_name: "vault.kdbx".into(),
                    kind: remote::RemoteEntryKind::Vault,
                    file_id: Some("id:synthetic-file".into()),
                    remote_version: Some(domain::RemoteVersion("synthetic-revision".into())),
                },
            ],
        });
        assert_eq!(view.connection_id, "synthetic-connection");
        assert_eq!(view.folder_path, "/synthetic");
        assert_eq!(view.entries.len(), 2);
        assert_eq!(view.entries[0].kind, RemoteEntryKindView::Folder);
        assert!(view.entries[0].file_id.is_none());
        assert_eq!(view.entries[1].kind, RemoteEntryKindView::Vault);
        assert_eq!(view.entries[1].path, "/synthetic/vault.kdbx");
        assert_eq!(view.entries[1].display_name, "vault.kdbx");
        assert_eq!(
            view.entries[1].file_id.as_deref(),
            Some("id:synthetic-file")
        );
    }

    #[test]
    fn connection_projection_keeps_the_core_kind_and_display_name() {
        for (kind, expected) in [
            (ConnectionKind::WebDav, ConnectionKindView::WebDav),
            (ConnectionKind::Dropbox, ConnectionKindView::Dropbox),
        ] {
            let view = ConnectionSummaryView::from(domain::ConnectionSummary {
                id: "synthetic-connection".into(),
                kind,
                display_name: "Synthetic source".into(),
            });
            assert_eq!(view.id, "synthetic-connection");
            assert_eq!(view.kind, expected);
            assert_eq!(view.display_name, "Synthetic source");
        }
    }

    #[test]
    fn remote_submit_projection_and_unavailable_mapping_delegate_to_core() {
        use crate::api::access::AccessIntentKind;
        use crate::api::session_views::EventView;
        use crate::api::vault::UnavailableReasonView;

        assert_eq!(
            remote_error_for_unavailable(UnavailableReasonView::AuthExpired),
            RemoteErrorView::AuthExpired
        );
        assert_eq!(
            remote_error_for_unavailable(UnavailableReasonView::NetworkUnavailable),
            RemoteErrorView::NetworkUnavailable
        );
        assert_eq!(
            remote_error_for_unavailable(UnavailableReasonView::NotFound),
            RemoteErrorView::NotFound
        );
        assert_eq!(
            remote_error_for_unavailable(UnavailableReasonView::Unreadable),
            RemoteErrorView::InvalidResponse
        );

        let local = domain::Core::with_config(domain::CoreConfig {
            dropbox_client_id: None,
        });
        assert_eq!(
            begin_dropbox_connect_with(&local).err(),
            Some(RemoteSubmitErrorView::DropboxDisabled)
        );

        let added = resolve_remote_submit_with(
            &local,
            RemoteSubmitKindView::AddWebDav,
            vec![EventView::ConnectionAdded {
                id: "conn-1".into(),
            }],
        );
        assert_eq!(
            added.navigation,
            RemoteSubmitNavigationView::Browser {
                connection_id: "conn-1".into(),
                browse_folder: "/".into(),
            }
        );
        assert!(added.clear_credentials);
        assert!(added.connections_changed);
        assert_eq!(added.error, None);

        let cancelled = resolve_remote_submit_with(
            &local,
            RemoteSubmitKindView::ConnectDropbox,
            vec![EventView::DropboxAuthCancelled],
        );
        assert!(cancelled.cancelled);
        assert_eq!(cancelled.navigation, RemoteSubmitNavigationView::Unchanged);

        let recovered = resolve_remote_submit_with(
            &local,
            RemoteSubmitKindView::RecoverAccess {
                action: AccessIntentKind::Retry,
            },
            vec![EventView::RemoteVaultOpened {
                id: "vault-1".into(),
            }],
        );
        assert_eq!(recovered.navigation, RemoteSubmitNavigationView::Close);
        assert!(recovered.needs_access_refresh);
    }
}
