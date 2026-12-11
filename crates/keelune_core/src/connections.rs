//! Device-local remote connection metadata. Secrets remain in Keychain.

use std::collections::HashSet;
use std::fmt;
use std::fs;
use std::io::{self, Read};
use std::path::{Path, PathBuf};
use std::sync::{Mutex, MutexGuard};

use crate::storage::write_bytes;

use serde::{Deserialize, Serialize};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ConnectionKind {
    WebDav,
    Dropbox,
}

#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ConnectionRecord {
    pub connection_id: String,
    pub kind: ConnectionKind,
    pub display_name: String,
    pub webdav_base_url: Option<String>,
    pub dropbox_account_id: Option<String>,
    pub keychain_account: String,
}

impl ConnectionRecord {
    fn valid(&self) -> bool {
        !self.connection_id.is_empty()
            && self.connection_id.trim() == self.connection_id
            && !self.connection_id.chars().any(char::is_control)
            && !self.display_name.trim().is_empty()
            && self.keychain_account == format!("remote-connection-v1:{}", self.connection_id)
            && match self.kind {
                ConnectionKind::WebDav => {
                    self.dropbox_account_id.is_none()
                        && self.webdav_base_url.as_deref().is_some_and(|url| {
                            crate::remote::normalize_webdav_base_url(url).is_ok()
                        })
                }
                ConnectionKind::Dropbox => {
                    self.webdav_base_url.is_none()
                        && self
                            .dropbox_account_id
                            .as_deref()
                            .is_some_and(|account| !account.trim().is_empty())
                }
            }
    }
}

impl fmt::Debug for ConnectionRecord {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("ConnectionRecord").finish_non_exhaustive()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ConnectionStoreError {
    InvalidConnection,
    IncompleteCatalog,
    TooLarge,
    Storage,
}

impl fmt::Display for ConnectionStoreError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            Self::InvalidConnection => "invalid connection metadata",
            Self::IncompleteCatalog => "connection catalog is incomplete",
            Self::TooLarge => "connection catalog exceeds the size limit",
            Self::Storage => "connection catalog storage failed",
        })
    }
}

impl std::error::Error for ConnectionStoreError {}

const FILE_NAME: &str = "connections-v1.json";
const MAX_CATALOG_BYTES: usize = 4 * 1024 * 1024;

fn read_catalog(path: &Path) -> io::Result<Vec<u8>> {
    // A present but unreadable entry must never become an empty, complete catalog.
    let entry = fs::symlink_metadata(path)?;
    if !entry.is_file() || entry.len() > MAX_CATALOG_BYTES as u64 {
        return Err(io::Error::other("invalid connection catalog entry"));
    }
    let file =
        fs::File::open(path).map_err(|_| io::Error::other("connection catalog open failed"))?;
    let metadata = file.metadata()?;
    if !metadata.is_file() || metadata.len() > MAX_CATALOG_BYTES as u64 {
        return Err(io::Error::other("invalid connection catalog file"));
    }
    let mut bytes = Vec::new();
    file.take(MAX_CATALOG_BYTES as u64 + 1)
        .read_to_end(&mut bytes)?;
    if bytes.len() > MAX_CATALOG_BYTES {
        return Err(io::Error::other(
            "connection catalog exceeds the size limit",
        ));
    }
    Ok(bytes)
}

#[derive(Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Stored {
    version: u32,
    connections: Vec<ConnectionRecord>,
}

impl Stored {
    fn valid(&self) -> bool {
        let mut ids = HashSet::new();
        self.version == 1
            && self
                .connections
                .iter()
                .all(|record| record.valid() && ids.insert(&record.connection_id))
    }
}

struct State {
    stored: Stored,
    complete: bool,
}

struct BoundedCatalogBuffer {
    bytes: Vec<u8>,
    overflowed: bool,
}

impl BoundedCatalogBuffer {
    fn encode(stored: &Stored) -> Result<Vec<u8>, ConnectionStoreError> {
        let mut buffer = Self {
            bytes: Vec::with_capacity(256),
            overflowed: false,
        };
        match serde_json::to_writer_pretty(&mut buffer, stored) {
            Ok(()) => Ok(buffer.bytes),
            Err(_) if buffer.overflowed => Err(ConnectionStoreError::TooLarge),
            Err(_) => Err(ConnectionStoreError::Storage),
        }
    }
}

impl io::Write for BoundedCatalogBuffer {
    fn write(&mut self, chunk: &[u8]) -> io::Result<usize> {
        let next_len = self
            .bytes
            .len()
            .checked_add(chunk.len())
            .filter(|&len| len <= MAX_CATALOG_BYTES);
        if next_len.is_none() {
            self.overflowed = true;
            return Err(io::Error::new(
                io::ErrorKind::FileTooLarge,
                "connection catalog exceeds size limit",
            ));
        }
        self.bytes.extend_from_slice(chunk);
        Ok(chunk.len())
    }

    fn flush(&mut self) -> io::Result<()> {
        Ok(())
    }
}

/// Thread-safe catalog. Each mutation is published after its disk commit.
pub struct ConnectionsStore {
    dir: PathBuf,
    state: Mutex<State>,
}

impl ConnectionsStore {
    /// The second value reports catalog corruption or an unreadable catalog.
    pub fn load(dir: PathBuf) -> (Self, bool) {
        let empty = || Stored {
            version: 1,
            connections: Vec::new(),
        };
        let (stored, complete) = match read_catalog(&dir.join(FILE_NAME)) {
            Ok(bytes) => match serde_json::from_slice::<Stored>(&bytes) {
                Ok(stored) if stored.valid() => (stored, true),
                _ => (empty(), false),
            },
            Err(error) if error.kind() == io::ErrorKind::NotFound => (empty(), true),
            Err(_) => (empty(), false),
        };
        (
            Self {
                dir,
                state: Mutex::new(State { stored, complete }),
            },
            !complete,
        )
    }

    /// Only a complete catalog can authorize a Keychain cleanup.
    pub fn is_complete(&self) -> bool {
        self.lock().complete
    }

    pub fn list(&self) -> Vec<ConnectionRecord> {
        self.lock().stored.connections.clone()
    }

    pub fn get(&self, connection_id: &str) -> Option<ConnectionRecord> {
        self.lock()
            .stored
            .connections
            .iter()
            .find(|record| record.connection_id == connection_id)
            .cloned()
    }

    pub fn keychain_accounts(&self) -> Vec<String> {
        self.lock()
            .stored
            .connections
            .iter()
            .map(|record| record.keychain_account.clone())
            .collect()
    }

    pub fn upsert(&self, record: ConnectionRecord) -> Result<(), ConnectionStoreError> {
        self.update(|stored| {
            if let Some(existing) = stored
                .connections
                .iter_mut()
                .find(|existing| existing.connection_id == record.connection_id)
            {
                *existing = record;
            } else {
                stored.connections.push(record);
            }
        })
    }

    pub fn remove(
        &self,
        connection_id: &str,
    ) -> Result<Option<ConnectionRecord>, ConnectionStoreError> {
        self.update(|stored| {
            stored
                .connections
                .iter()
                .position(|record| record.connection_id == connection_id)
                .map(|index| stored.connections.remove(index))
        })
    }

    fn update<T>(&self, change: impl FnOnce(&mut Stored) -> T) -> Result<T, ConnectionStoreError> {
        let mut state = self.lock();
        if !state.complete {
            return Err(ConnectionStoreError::IncompleteCatalog);
        }
        let mut candidate = state.stored.clone();
        let result = change(&mut candidate);
        if !candidate.valid() {
            return Err(ConnectionStoreError::InvalidConnection);
        }
        let encoded = BoundedCatalogBuffer::encode(&candidate)?;
        write_bytes(&self.dir.join(FILE_NAME), &encoded)
            .map_err(|_| ConnectionStoreError::Storage)?;
        state.stored = candidate;
        Ok(result)
    }

    fn lock(&self) -> MutexGuard<'_, State> {
        // The live state changes only after a completed disk commit.
        self.state.lock().unwrap_or_else(|error| error.into_inner())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn synthetic_record() -> ConnectionRecord {
        ConnectionRecord {
            connection_id: "synthetic-connection".into(),
            kind: ConnectionKind::WebDav,
            display_name: "Synthetic connection".into(),
            webdav_base_url: Some("https://synthetic.example/dav/".into()),
            dropbox_account_id: None,
            keychain_account: "remote-connection-v1:synthetic-connection".into(),
        }
    }

    #[test]
    fn connection_debug_redacts_all_metadata() {
        let record = synthetic_record();
        assert!(
            format!("{record:?}") == "ConnectionRecord { .. }",
            "Debug must not disclose connection metadata"
        );
    }

    #[cfg(unix)]
    #[test]
    fn catalog_creation_and_replacement_use_private_permissions() {
        use std::os::unix::fs::PermissionsExt as _;

        let dir = tempfile::tempdir().unwrap();
        let (store, _) = ConnectionsStore::load(dir.path().to_owned());
        assert!(
            store.upsert(synthetic_record()).is_ok(),
            "valid catalog must persist"
        );
        let path = dir.path().join(FILE_NAME);
        assert!(
            fs::metadata(&path).unwrap().permissions().mode() & 0o777 == 0o600,
            "new catalog permissions must be 0600"
        );
        fs::set_permissions(&path, fs::Permissions::from_mode(0o644)).unwrap();
        assert!(
            store.upsert(synthetic_record()).is_ok(),
            "catalog replacement must persist"
        );
        assert!(
            fs::metadata(path).unwrap().permissions().mode() & 0o777 == 0o600,
            "replacement catalog permissions must be 0600"
        );
    }

    #[test]
    fn failed_catalog_commits_do_not_publish_updates_or_removals() {
        let dir = tempfile::tempdir().unwrap();
        let (store, _) = ConnectionsStore::load(dir.path().to_owned());
        let original = synthetic_record();
        assert!(
            store.upsert(original.clone()).is_ok(),
            "valid catalog must persist"
        );
        let path = dir.path().join(FILE_NAME);
        let backup = dir.path().join("synthetic-catalog-backup.json");
        fs::rename(&path, &backup).unwrap();
        fs::create_dir(&path).unwrap();
        let mut updated = original.clone();
        updated.display_name = "Synthetic updated connection".into();
        assert!(
            store.upsert(updated) == Err(ConnectionStoreError::Storage),
            "failed commit must report storage failure"
        );
        assert!(
            store.get(&original.connection_id) == Some(original.clone()),
            "failed update must retain committed state"
        );
        assert!(
            store.remove(&original.connection_id) == Err(ConnectionStoreError::Storage),
            "failed removal must report storage failure"
        );
        assert!(
            store.get(&original.connection_id) == Some(original),
            "failed removal must retain committed state"
        );
        assert!(
            path.is_dir(),
            "failed commit must preserve damaged catalog entry"
        );
        assert!(
            fs::read_dir(dir.path()).unwrap().count() == 2,
            "failed commit must remove temporary files"
        );
        let (reloaded, corrupted) = ConnectionsStore::load(dir.path().to_owned());
        assert!(
            corrupted && !reloaded.is_complete(),
            "catalog directory must not authorize credential cleanup"
        );
        assert!(
            reloaded.list().is_empty(),
            "catalog directory must expose no records"
        );
    }

    #[test]
    fn malformed_or_unknown_fields_fail_closed() {
        for bytes in [
            b"{".as_slice(),
            br#"{"version":1,"connections":[],"password":"synthetic-secret"}"#.as_slice(),
            br#"{"version":1,"connections":[{"connection_id":"synthetic-id","kind":"dropbox","display_name":"Synthetic","webdav_base_url":null,"dropbox_account_id":"synthetic-account","keychain_account":"remote-connection-v1:synthetic-id","access_token":"synthetic-token"}]}"#.as_slice(),
        ] {
            let dir = tempfile::tempdir().unwrap();
            let path = dir.path().join(FILE_NAME);
            fs::write(&path, bytes).unwrap();
            let (store, corrupted) = ConnectionsStore::load(dir.path().to_owned());
            assert!(corrupted && !store.is_complete(), "malformed or credential-bearing metadata must fail closed");
            assert!(store.list().is_empty(), "untrusted metadata must expose no records");
            assert!(fs::read(path).unwrap() == bytes, "corrupt metadata must remain unchanged");
        }
    }

    #[test]
    fn dropbox_metadata_updates_and_removal_persist() {
        let dir = tempfile::tempdir().unwrap();
        let (store, _) = ConnectionsStore::load(dir.path().to_owned());
        let mut record = synthetic_record();
        record.kind = ConnectionKind::Dropbox;
        record.webdav_base_url = None;
        record.dropbox_account_id = Some("synthetic-dropbox-account".into());
        assert!(
            store.upsert(record.clone()).is_ok(),
            "Dropbox metadata must persist"
        );
        record.display_name = "Synthetic renamed connection".into();
        assert!(
            store.upsert(record.clone()).is_ok(),
            "existing metadata must update"
        );
        let (reloaded, corrupted) = ConnectionsStore::load(dir.path().to_owned());
        assert!(
            !corrupted && reloaded.list() == [record.clone()],
            "update must preserve one record per ID"
        );
        assert!(
            reloaded.remove(&record.connection_id) == Ok(Some(record)),
            "successful removal must return committed metadata"
        );
        let (removed, corrupted) = ConnectionsStore::load(dir.path().to_owned());
        assert!(
            !corrupted && removed.is_complete(),
            "empty committed catalog must remain complete"
        );
        assert!(
            removed.list().is_empty() && removed.keychain_accounts().is_empty(),
            "removed metadata and accounts must stay removed"
        );
        assert!(
            removed.remove("synthetic-missing") == Ok(None),
            "missing removal must return no record"
        );
    }

    #[cfg(unix)]
    #[test]
    fn dangling_catalog_link_does_not_authorize_credential_cleanup() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join(FILE_NAME);
        std::os::unix::fs::symlink(dir.path().join("synthetic-missing-catalog"), &path).unwrap();
        let (store, corrupted) = ConnectionsStore::load(dir.path().to_owned());
        assert!(
            corrupted,
            "an existing catalog link is not a missing catalog"
        );
        assert!(
            !store.is_complete(),
            "unreadable catalog link cannot authorize credential cleanup"
        );
        assert!(
            store.remove("synthetic-connection") == Err(ConnectionStoreError::IncompleteCatalog),
            "unreadable catalog link must reject writes"
        );
        assert!(
            fs::symlink_metadata(path).unwrap().file_type().is_symlink(),
            "catalog link evidence must remain unchanged"
        );
    }

    #[test]
    fn catalog_size_limit_rejects_reads_and_writes() {
        let dir = tempfile::tempdir().unwrap();
        let (store, _) = ConnectionsStore::load(dir.path().to_owned());
        let record = ConnectionRecord {
            connection_id: "synthetic-large".into(),
            kind: ConnectionKind::Dropbox,
            display_name: "x".repeat(4 * 1024 * 1024),
            webdav_base_url: None,
            dropbox_account_id: Some("synthetic-account".into()),
            keychain_account: "remote-connection-v1:synthetic-large".into(),
        };
        assert!(
            store.upsert(record) == Err(ConnectionStoreError::TooLarge),
            "catalog over 4 MiB must reject persistence"
        );
        assert!(
            store.list().is_empty(),
            "oversized metadata must not publish"
        );
        let path = dir.path().join(FILE_NAME);
        assert!(
            !path.exists(),
            "oversized metadata must not create a catalog"
        );
        let prefix = br#"{"version":1,"connections":[]}"#;
        let mut bytes = vec![b' '; 4 * 1024 * 1024 + 1];
        bytes[..prefix.len()].copy_from_slice(prefix);
        fs::write(&path, &bytes).unwrap();
        let (reloaded, corrupted) = ConnectionsStore::load(dir.path().to_owned());
        assert!(corrupted, "catalog over 4 MiB must fail closed on load");
        assert!(
            !reloaded.is_complete(),
            "oversized catalog cannot authorize credential cleanup"
        );
        assert!(
            reloaded.list().is_empty(),
            "oversized catalog must not expose records"
        );
        assert!(
            fs::metadata(path).unwrap().len() == 4 * 1024 * 1024 + 1,
            "oversized evidence must remain unchanged"
        );
    }

    #[test]
    fn invalid_connection_metadata_cannot_load_or_persist() {
        let valid = ConnectionRecord {
            connection_id: "synthetic-validated".into(),
            kind: ConnectionKind::WebDav,
            display_name: "Synthetic connection".into(),
            webdav_base_url: Some("https://synthetic.example/dav/".into()),
            dropbox_account_id: None,
            keychain_account: "remote-connection-v1:synthetic-validated".into(),
        };
        let mut invalid = valid.clone();
        invalid.keychain_account = "unrelated-keychain-account".into();
        let mut cases = vec![invalid];
        for url in [
            "http://synthetic.example/dav/",
            "https://synthetic-user:synthetic-secret@synthetic.example/dav/",
            "https://synthetic.example/dav/?token=synthetic-token",
            "https://synthetic.example/dav/#synthetic-fragment",
        ] {
            let mut invalid = valid.clone();
            invalid.webdav_base_url = Some(url.into());
            cases.push(invalid);
        }
        let mut invalid = valid.clone();
        invalid.connection_id.clear();
        cases.push(invalid);
        let mut invalid = valid.clone();
        invalid.webdav_base_url = None;
        cases.push(invalid);
        let mut invalid = valid;
        invalid.kind = ConnectionKind::Dropbox;
        cases.push(invalid);
        for (index, record) in cases.into_iter().enumerate() {
            let dir = tempfile::tempdir().unwrap();
            let (store, _) = ConnectionsStore::load(dir.path().to_owned());
            assert!(
                store.upsert(record.clone()) == Err(ConnectionStoreError::InvalidConnection),
                "case {index}: invalid metadata must reject persistence"
            );
            assert!(
                store.list().is_empty(),
                "case {index}: rejected metadata must not publish"
            );
            assert!(
                !dir.path().join(FILE_NAME).exists(),
                "case {index}: rejected metadata must not create a catalog"
            );
            let catalog = serde_json::json!({"version": 1, "connections": [record]});
            fs::write(
                dir.path().join(FILE_NAME),
                serde_json::to_vec(&catalog).unwrap(),
            )
            .unwrap();
            let (reloaded, corrupted) = ConnectionsStore::load(dir.path().to_owned());
            assert!(
                corrupted,
                "case {index}: invalid metadata must fail closed on load"
            );
            assert!(
                !reloaded.is_complete(),
                "case {index}: invalid metadata cannot authorize credential cleanup"
            );
            assert!(
                reloaded.list().is_empty(),
                "case {index}: invalid metadata must not be exposed"
            );
        }
    }

    #[test]
    fn duplicate_connection_ids_fail_closed() {
        let dir = tempfile::tempdir().unwrap();
        let record = serde_json::json!({
            "connection_id": "synthetic-duplicate",
            "kind": "web_dav",
            "display_name": "Synthetic connection",
            "webdav_base_url": "https://synthetic.example/dav/",
            "dropbox_account_id": null,
            "keychain_account": "remote-connection-v1:synthetic-duplicate"
        });
        let catalog = serde_json::json!({
            "version": 1,
            "connections": [record.clone(), record]
        });
        fs::write(
            dir.path().join(FILE_NAME),
            serde_json::to_vec(&catalog).unwrap(),
        )
        .unwrap();
        let (store, corrupted) = ConnectionsStore::load(dir.path().to_owned());
        assert!(corrupted, "duplicate IDs must invalidate the whole catalog");
        assert!(
            !store.is_complete(),
            "duplicate IDs cannot authorize credential cleanup"
        );
        assert!(
            store.list().is_empty(),
            "duplicate records must not be exposed"
        );
    }

    #[test]
    fn unknown_catalog_version_fails_closed_and_preserves_evidence() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join(FILE_NAME);
        let bytes = br#"{"version":2,"connections":[]}"#;
        fs::write(&path, bytes).unwrap();
        let (store, corrupted) = ConnectionsStore::load(dir.path().to_owned());
        assert!(corrupted, "unknown schema version must report corruption");
        assert!(
            !store.is_complete(),
            "unknown schema cannot authorize credential cleanup"
        );
        assert!(
            store.list().is_empty(),
            "untrusted records must not be exposed"
        );
        assert!(
            store.keychain_accounts().is_empty(),
            "untrusted accounts must not be exposed"
        );
        let record = ConnectionRecord {
            connection_id: "synthetic-new".into(),
            kind: ConnectionKind::WebDav,
            display_name: "Synthetic connection".into(),
            webdav_base_url: Some("https://synthetic.example/dav/".into()),
            dropbox_account_id: None,
            keychain_account: "remote-connection-v1:synthetic-new".into(),
        };
        assert!(
            store.upsert(record) == Err(ConnectionStoreError::IncompleteCatalog),
            "incomplete catalog must reject writes"
        );
        assert!(
            store.remove("synthetic-new") == Err(ConnectionStoreError::IncompleteCatalog),
            "incomplete catalog must reject removal"
        );
        assert!(
            fs::read(path).unwrap() == bytes,
            "failed mutations must preserve corruption evidence"
        );
    }

    #[test]
    fn valid_connections_persist_and_reload() {
        let dir = tempfile::tempdir().unwrap();
        let (store, corrupted) = ConnectionsStore::load(dir.path().to_owned());
        assert!(!corrupted, "missing catalog must not report corruption");
        assert!(store.is_complete(), "missing catalog must be complete");
        let record = ConnectionRecord {
            connection_id: "synthetic-connection".into(),
            kind: ConnectionKind::WebDav,
            display_name: "Synthetic connection".into(),
            webdav_base_url: Some("https://synthetic.example/dav/".into()),
            dropbox_account_id: None,
            keychain_account: "remote-connection-v1:synthetic-connection".into(),
        };
        assert!(
            store.upsert(record.clone()).is_ok(),
            "valid metadata must persist"
        );
        let (reloaded, corrupted) = ConnectionsStore::load(dir.path().to_owned());
        assert!(!corrupted, "valid catalog must reload");
        assert!(reloaded.is_complete(), "valid catalog must be complete");
        assert!(
            reloaded.get("synthetic-connection") == Some(record),
            "reload must preserve metadata"
        );
        assert!(
            reloaded.keychain_accounts() == ["remote-connection-v1:synthetic-connection"],
            "account must preserve the connection namespace"
        );
    }

    #[test]
    fn exact_max_catalog_bytes_persists_pretty_and_one_byte_over_rejects_too_large() {
        let dir = tempfile::tempdir().unwrap();
        let (store, _) = ConnectionsStore::load(dir.path().to_owned());
        let mut record = synthetic_record();
        record.kind = ConnectionKind::Dropbox;
        record.webdav_base_url = None;
        record.dropbox_account_id = Some("synthetic-account".into());
        record.display_name = String::new();
        let overhead = serde_json::to_vec_pretty(&Stored {
            version: 1,
            connections: vec![record.clone()],
        })
        .unwrap()
        .len();
        let exact_fill = MAX_CATALOG_BYTES - overhead;
        record.display_name = "a".repeat(exact_fill);
        store
            .upsert(record.clone())
            .expect("catalog at exact MAX_CATALOG_BYTES must persist");
        let persisted = fs::read(dir.path().join(FILE_NAME)).unwrap();
        assert_eq!(persisted.len(), MAX_CATALOG_BYTES);

        let mut too_big = record.clone();
        too_big.display_name.push('b');
        assert_eq!(
            store.upsert(too_big),
            Err(ConnectionStoreError::TooLarge),
            "catalog one byte over MAX_CATALOG_BYTES must reject without modifying disk"
        );
        assert_eq!(fs::read(dir.path().join(FILE_NAME)).unwrap(), persisted);
        let (reloaded, corrupted) = ConnectionsStore::load(dir.path().to_owned());
        assert!(!corrupted && reloaded.list() == [record]);
    }
}
