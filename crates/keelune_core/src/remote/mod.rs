//! Remote vault source values and redacted credentials.

pub mod cache;
pub mod dropbox;
pub mod webdav;

use std::fmt;

use keelune_platform::{FileRead, FileSelection};
use serde::{Deserialize, Serialize};
use zeroize::Zeroizing;

use crate::connections::ConnectionKind;

pub const BUILTIN_DROPBOX_CLIENT_ID: Option<&str> = option_env!("KEELUNE_DROPBOX_CLIENT_ID");

pub fn sanitize_dropbox_app_key(raw: &str) -> Option<&str> {
    let trimmed = raw.trim();
    (!trimmed.is_empty() && trimmed.len() <= 256 && !trimmed.chars().any(char::is_control))
        .then_some(trimmed)
}

/// Build-time or host-supplied core configuration.
#[derive(Clone, Default, PartialEq, Eq)]
pub struct CoreConfig {
    pub dropbox_client_id: Option<String>,
}

impl CoreConfig {
    pub fn from_env() -> Self {
        Self {
            dropbox_client_id: BUILTIN_DROPBOX_CLIENT_ID
                .and_then(sanitize_dropbox_app_key)
                .map(str::to_owned),
        }
    }
}

impl fmt::Debug for CoreConfig {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("CoreConfig").finish_non_exhaustive()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum VaultSourceKind {
    Local,
    WebDav,
    Dropbox,
}

/// Persisted source identity. Remote credentials are never part of this value.
#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case", deny_unknown_fields)]
pub enum VaultSource {
    Local {
        reference: String,
    },
    WebDav {
        connection_id: String,
        remote_path: String,
    },
    Dropbox {
        connection_id: String,
        file_id: String,
        path_display: String,
    },
}

impl VaultSource {
    pub fn kind(&self) -> VaultSourceKind {
        match self {
            Self::Local { .. } => VaultSourceKind::Local,
            Self::WebDav { .. } => VaultSourceKind::WebDav,
            Self::Dropbox { .. } => VaultSourceKind::Dropbox,
        }
    }

    pub fn local_reference(&self) -> Option<&str> {
        match self {
            Self::Local { reference } => Some(reference),
            _ => None,
        }
    }

    pub fn connection_id(&self) -> Option<&str> {
        match self {
            Self::Local { .. } => None,
            Self::WebDav { connection_id, .. } | Self::Dropbox { connection_id, .. } => {
                Some(connection_id)
            }
        }
    }
}

impl fmt::Debug for VaultSource {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("VaultSource")
            .field("kind", &self.kind())
            .finish_non_exhaustive()
    }
}

#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct RemoteVersion(pub String);

impl fmt::Debug for RemoteVersion {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_tuple("RemoteVersion").finish_non_exhaustive()
    }
}

/// A bounded directory listing. Paths are normalized by the source protocol.
#[derive(Clone, PartialEq, Eq)]
pub struct RemoteBrowse {
    pub connection_id: String,
    pub folder_path: String,
    pub entries: Vec<RemoteEntry>,
}

impl fmt::Debug for RemoteBrowse {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("RemoteBrowse").finish_non_exhaustive()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RemoteEntryKind {
    Folder,
    Vault,
}

#[derive(Clone, PartialEq, Eq)]
pub struct RemoteEntry {
    pub path: String,
    pub display_name: String,
    pub kind: RemoteEntryKind,
    pub remote_version: Option<RemoteVersion>,
    /// Stable Dropbox file identity. WebDAV entries use their normalized path.
    pub file_id: Option<String>,
}

impl fmt::Debug for RemoteEntry {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("RemoteEntry").finish_non_exhaustive()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SourceMode {
    Online,
    OfflineCache,
}

#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct SourceSelection {
    pub source: VaultSource,
    #[serde(default)]
    pub display_name: Option<String>,
    pub directory: Option<String>,
    pub writable: Option<bool>,
}

impl fmt::Debug for SourceSelection {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("SourceSelection").finish_non_exhaustive()
    }
}

impl From<FileSelection> for SourceSelection {
    fn from(file: FileSelection) -> Self {
        Self {
            source: VaultSource::Local {
                reference: file.reference,
            },
            display_name: file.display_name,
            directory: file.directory,
            writable: file.writable,
        }
    }
}

#[derive(Clone, PartialEq, Eq)]
pub struct SourceRead {
    pub file: FileRead,
    pub remote_version: Option<RemoteVersion>,
    pub mode: SourceMode,
}

impl fmt::Debug for SourceRead {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("SourceRead").finish_non_exhaustive()
    }
}

impl From<FileRead> for SourceRead {
    fn from(file: FileRead) -> Self {
        Self {
            file,
            remote_version: None,
            mode: SourceMode::Online,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RemoteError {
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

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum RemoteWriteError {
    Conflict,
    OutcomeUncertain,
    Failed(RemoteError),
}

impl fmt::Display for RemoteError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            Self::InvalidUrl => "invalid remote URL",
            Self::InvalidPath => "invalid remote path",
            Self::InvalidResponse => "invalid remote response",
            Self::TooLarge => "remote data exceeds its size limit",
            Self::TlsFailed => "remote certificate validation failed",
            Self::InsecureTransport => "remote transport requires HTTPS",
            Self::InvalidConnection => "invalid remote connection",
            Self::NotStarted => "remote operation has not started",
            Self::Busy => "remote operation is busy",
            Self::Keychain => "remote credential storage failed",
            Self::Storage => "remote metadata storage failed",
            Self::NotFound => "remote item was not found",
            Self::Unsupported => "remote operation is unsupported",
            Self::DropboxNotConfigured => "Dropbox is not configured",
            Self::AuthExpired => "remote authorization has expired",
            Self::NetworkUnavailable => "remote network is unavailable",
        })
    }
}

impl std::error::Error for RemoteError {}

#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ConnectionSummary {
    pub id: String,
    pub kind: ConnectionKind,
    pub display_name: String,
}

impl fmt::Debug for ConnectionSummary {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("ConnectionSummary").finish_non_exhaustive()
    }
}

#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct WebDavSecret {
    pub username: String,
    pub password: Zeroizing<String>,
}

impl fmt::Debug for WebDavSecret {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("WebDavSecret").finish_non_exhaustive()
    }
}

#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct DropboxSecret {
    pub access_token: Zeroizing<String>,
    pub refresh_token: Zeroizing<String>,
    pub expires_at_ms: u64,
}

impl fmt::Debug for DropboxSecret {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("DropboxSecret").finish_non_exhaustive()
    }
}

/// Normalize an HTTPS directory base without credentials or query tokens.
pub fn normalize_webdav_base_url(input: &str) -> Result<String, RemoteError> {
    webdav::validate_base_path(input).map_err(|_| RemoteError::InvalidUrl)?;
    let mut url = url::Url::parse(input).map_err(|_| RemoteError::InvalidUrl)?;
    if url.scheme() != "https" {
        return Err(RemoteError::InsecureTransport);
    }
    // The URL parser removes an empty userinfo marker. Check the input authority too.
    let (_, remainder) = input.split_once(':').ok_or(RemoteError::InvalidUrl)?;
    let authority = remainder
        .trim_start_matches(['/', '\\'])
        .split(['/', '\\', '?', '#'])
        .next()
        .unwrap_or_default();
    if input.chars().any(char::is_control) || authority.contains('@') {
        return Err(RemoteError::InvalidUrl);
    }
    if url.host_str().is_none()
        || !url.username().is_empty()
        || url.password().is_some()
        || url.query().is_some()
        || url.fragment().is_some()
    {
        return Err(RemoteError::InvalidUrl);
    }
    if !url.path().ends_with('/') {
        let path = format!("{}/", url.path());
        url.set_path(&path);
    }
    Ok(url.into())
}

/// Validates and appends a single `.kdbx` suffix to a user-provided vault name.
pub(super) fn join_vault_file_name(name: &str) -> Result<String, RemoteError> {
    let name = name.trim();
    if name.is_empty()
        || name == "."
        || name.len() > 255
        || name.contains(['/', '\\'])
        || name.contains("..")
        || name.chars().any(char::is_control)
    {
        return Err(RemoteError::InvalidPath);
    }
    let file_name = if name.to_ascii_lowercase().ends_with(".kdbx") {
        name.to_owned()
    } else {
        format!("{name}.kdbx")
    };
    if file_name.len() > 255 {
        return Err(RemoteError::InvalidPath);
    }
    Ok(file_name)
}

/// Shared remote vault path builder parameterized by provider folder normalization
/// and final path-segment verification.
pub(super) fn join_vault_path_with<E>(
    folder_path: &str,
    name: &str,
    invalid_path: E,
    normalize_folder: impl Fn(&str) -> Result<String, E>,
    verify_segment: impl FnOnce(&str, &str) -> Result<(), E>,
) -> Result<(String, String), E> {
    let file_name = join_vault_file_name(name).map_err(|_| invalid_path)?;
    let folder = normalize_folder(folder_path)?;
    let path = normalize_folder(&format!("{}/{file_name}", folder.trim_end_matches('/')))?;
    verify_segment(&path, &file_name)?;
    Ok((path, file_name))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn local_adapters_preserve_platform_selection_and_read_semantics() {
        let file = FileSelection {
            reference: "synthetic-local-reference".into(),
            display_name: Some("Synthetic local vault".into()),
            directory: Some("synthetic-directory".into()),
            writable: Some(false),
        };
        let selection = SourceSelection::from(file.clone());
        assert!(
            selection.source.kind() == VaultSourceKind::Local,
            "local selection must remain local"
        );
        assert!(
            selection.source.local_reference() == Some(file.reference.as_str()),
            "local adapter must preserve opaque reference"
        );
        assert!(
            selection.source.connection_id().is_none(),
            "local source must not acquire a remote connection"
        );
        assert!(
            selection.display_name == file.display_name
                && selection.directory == file.directory
                && selection.writable == file.writable,
            "local adapter must preserve display and permission metadata"
        );
        let file = FileRead {
            bytes: Zeroizing::new(vec![1, 2, 3]),
            identity: None,
            writable: Some(false),
        };
        let read = SourceRead::from(file.clone());
        assert!(
            read.file == file,
            "local adapter must preserve file receipt"
        );
        assert!(
            read.mode == SourceMode::Online && read.remote_version.is_none(),
            "local read must remain online without remote version"
        );
        assert!(
            format!("{selection:?}") == "SourceSelection { .. }",
            "selection Debug must redact metadata"
        );
        assert!(
            format!("{read:?}") == "SourceRead { .. }",
            "read Debug must redact file contents"
        );
    }

    #[test]
    fn remote_source_identity_roundtrips_without_debug_disclosure() {
        for source in [
            VaultSource::WebDav {
                connection_id: "synthetic-webdav".into(),
                remote_path: "synthetic-path/vault.kdbx".into(),
            },
            VaultSource::Dropbox {
                connection_id: "synthetic-dropbox".into(),
                file_id: "synthetic-file-id".into(),
                path_display: "/synthetic-vault.kdbx".into(),
            },
        ] {
            assert!(
                source.local_reference().is_none(),
                "remote sources must not act as local references"
            );
            assert!(
                source.connection_id().is_some(),
                "remote sources must retain connection identity"
            );
            let bytes = serde_json::to_vec(&source).unwrap();
            let restored: VaultSource = serde_json::from_slice(&bytes).unwrap();
            assert!(
                restored == source,
                "source serialization must preserve remote identity"
            );
            let debug = format!("{source:?}");
            assert!(
                !debug.contains("synthetic"),
                "source Debug must redact all identifiers and paths"
            );
        }
        assert!(
            format!("{:?}", RemoteVersion("synthetic-version".into())) == "RemoteVersion(..)",
            "remote version Debug must redact token"
        );
        let summary = ConnectionSummary {
            id: "synthetic-connection".into(),
            kind: ConnectionKind::Dropbox,
            display_name: "Synthetic connection".into(),
        };
        assert!(
            format!("{summary:?}") == "ConnectionSummary { .. }",
            "connection summary Debug must redact metadata"
        );
    }

    #[test]
    fn remote_secrets_roundtrip_only_through_explicit_serialization() {
        let webdav = WebDavSecret {
            username: "synthetic-user".into(),
            password: Zeroizing::new("synthetic-password".into()),
        };
        let dropbox = DropboxSecret {
            access_token: Zeroizing::new("synthetic-access-token".into()),
            refresh_token: Zeroizing::new("synthetic-refresh-token".into()),
            expires_at_ms: 1_700_000_000_000,
        };
        let bytes = serde_json::to_vec(&webdav).unwrap();
        let restored: WebDavSecret = serde_json::from_slice(&bytes).unwrap();
        assert!(
            restored == webdav,
            "WebDAV secret serialization must preserve credential"
        );
        let bytes = serde_json::to_vec(&dropbox).unwrap();
        let restored: DropboxSecret = serde_json::from_slice(&bytes).unwrap();
        assert!(
            restored == dropbox,
            "Dropbox secret serialization must preserve credential"
        );
        assert!(
            format!("{webdav:?}") == "WebDavSecret { .. }",
            "WebDAV secret Debug must redact username and password"
        );
        assert!(
            format!("{dropbox:?}") == "DropboxSecret { .. }",
            "Dropbox secret Debug must redact tokens"
        );
    }

    #[test]
    fn webdav_url_rejects_query_fragment_and_controls_but_preserves_path() {
        for input in [
            "https://synthetic.example/dav/?token=synthetic-token",
            "https://synthetic.example/dav/#synthetic-fragment",
            "https://synthetic.example/\ndav/",
            "https://synthetic.example/?",
            "https://synthetic.example/#",
        ] {
            assert!(
                normalize_webdav_base_url(input).is_err(),
                "URL credentials or parser-discarded input must be rejected"
            );
        }
        assert!(
            normalize_webdav_base_url("https://synthetic.example/user@work/a%20b")
                == Ok("https://synthetic.example/user@work/a%20b/".into()),
            "normalization must preserve path characters and escaping"
        );
        assert!(
            normalize_webdav_base_url("https://synthetic.example")
                == Ok("https://synthetic.example/".into()),
            "host-only URL must normalize to root directory"
        );
    }

    #[test]
    fn empty_userinfo_is_not_allowed_in_webdav_base_url() {
        assert!(
            normalize_webdav_base_url("https://@synthetic.example/dav/").is_err(),
            "empty userinfo must be rejected, not normalized away"
        );
    }

    #[test]
    fn webdav_base_url_requires_https_without_userinfo() {
        assert!(
            normalize_webdav_base_url("HTTPS://SYNTHETIC.EXAMPLE:443/dav")
                == Ok("https://synthetic.example/dav/".into()),
            "HTTPS base must normalize to a directory"
        );
        assert!(
            normalize_webdav_base_url("http://synthetic.example/dav")
                == Err(RemoteError::InsecureTransport),
            "plaintext transport must be rejected"
        );
        assert!(
            normalize_webdav_base_url(
                "https://synthetic-user:synthetic-secret@synthetic.example/dav"
            )
            .is_err(),
            "userinfo must never enter metadata"
        );
    }

    #[test]
    fn sanitize_dropbox_app_key_trims_whitespace_and_rejects_empty_oversized_or_controls() {
        assert_eq!(
            sanitize_dropbox_app_key("  synthetic-client-id  "),
            Some("synthetic-client-id")
        );
        assert_eq!(
            sanitize_dropbox_app_key("\tsynthetic-client-id\n"),
            Some("synthetic-client-id")
        );
        let max_key = "x".repeat(256);
        assert_eq!(
            sanitize_dropbox_app_key(&format!(" {max_key} ")),
            Some(max_key.as_str())
        );
        for invalid in [
            "",
            "   ",
            "\t\r\n",
            "synthetic\nkey",
            "synthetic\tkey",
            "synthetic\rkey",
            "synthetic\0key",
            "synthetic\u{7f}key",
        ] {
            assert_eq!(sanitize_dropbox_app_key(invalid), None);
        }
        let oversized = "x".repeat(257);
        assert_eq!(sanitize_dropbox_app_key(&oversized), None);
        assert_eq!(
            CoreConfig::from_env().dropbox_client_id,
            BUILTIN_DROPBOX_CLIENT_ID
                .and_then(sanitize_dropbox_app_key)
                .map(str::to_owned)
        );
    }
}
