//! Remote selection projections. HTTP requests, credentials and versions stay in Rust.

use keelune_core::{self as domain, connections::ConnectionKind, remote};

use super::session::{ReplyView, core};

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
) -> Result<ReplyView, RemoteErrorView> {
    core()
        .add_webdav_connection(
            display_name,
            base_url,
            domain::Zeroizing::new(username),
            domain::Zeroizing::new(password),
        )
        .map(Into::into)
        .map_err(Into::into)
}

pub fn update_webdav_credentials(
    connection_id: String,
    username: String,
    password: String,
) -> Result<ReplyView, RemoteErrorView> {
    core()
        .update_webdav_credentials(
            &connection_id,
            domain::Zeroizing::new(username),
            domain::Zeroizing::new(password),
        )
        .map(Into::into)
        .map_err(Into::into)
}

pub fn reauthorize_dropbox_connection(connection_id: String) -> Result<ReplyView, RemoteErrorView> {
    core()
        .reauthorize_dropbox_connection(&connection_id)
        .map(Into::into)
        .map_err(Into::into)
}

pub fn begin_dropbox_auth() -> Result<ReplyView, RemoteErrorView> {
    core()
        .begin_dropbox_auth()
        .map(Into::into)
        .map_err(Into::into)
}

pub fn delete_connection(connection_id: String) -> Result<ReplyView, RemoteErrorView> {
    core()
        .delete_connection(&connection_id)
        .map(Into::into)
        .map_err(Into::into)
}

pub fn browse_remote_folder(
    connection_id: String,
    folder_path: String,
) -> Result<ReplyView, RemoteErrorView> {
    core()
        .browse_remote_folder(&connection_id, &folder_path)
        .map(Into::into)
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
) -> Result<ReplyView, RemoteErrorView> {
    core()
        .open_remote_entry(&connection_id, &path, file_id.as_deref(), now_ms)
        .map(Into::into)
        .map_err(Into::into)
}

pub fn open_offline_cache(vault_id: String, now_ms: u64) -> Result<ReplyView, RemoteErrorView> {
    core()
        .open_offline_cache(&vault_id, now_ms)
        .map(Into::into)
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
}
