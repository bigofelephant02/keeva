//! Device-local ciphertext cache. No decrypted fields or credentials are stored.

use std::collections::{BTreeMap, HashMap, HashSet};
use std::fmt;
use std::fs::{self, OpenOptions};
use std::io::{self, Read as _, Write as _};
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::sync::atomic::{AtomicU64, Ordering};

use serde::{Deserialize, Serialize};
use sha2::{Digest as _, Sha256};
use zeroize::Zeroizing;

use crate::storage::write_json;

use super::{RemoteError, RemoteVersion, VaultSource};

#[derive(Clone)]
pub struct CacheMetadata {
    pub vault_id: String,
    pub source: VaultSource,
    pub remote_version: Option<RemoteVersion>,
    pub updated_at_ms: u64,
}

impl fmt::Debug for CacheMetadata {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("CacheMetadata").finish_non_exhaustive()
    }
}

pub struct CachedCiphertext {
    pub bytes: Zeroizing<Vec<u8>>,
    pub remote_version: Option<RemoteVersion>,
    pub updated_at_ms: u64,
}

impl fmt::Debug for CachedCiphertext {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("CachedCiphertext").finish_non_exhaustive()
    }
}

const INDEX_FILE_NAME: &str = "remote-cache-v1.json";
const MAX_INDEX_BYTES: usize = 4 * 1024 * 1024;
const MAX_CIPHERTEXT_BYTES: usize = 32 * 1024 * 1024;
static NEXT_TEMP_ID: AtomicU64 = AtomicU64::new(0);

#[derive(Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct CacheEntry {
    vault_id: String,
    connection_id: String,
    source_fingerprint: String,
    remote_version: Option<RemoteVersion>,
    sha256_hex: String,
    byte_len: u64,
    updated_at_ms: u64,
    file_name: String,
}

#[derive(Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct CacheIndex {
    version: u32,
    entries: Vec<CacheEntry>,
}

impl Default for CacheIndex {
    fn default() -> Self {
        Self {
            version: 1,
            entries: Vec::new(),
        }
    }
}

impl CacheIndex {
    fn valid(&self) -> bool {
        let mut ids = HashSet::new();
        self.version == 1
            && self.entries.iter().all(|entry| {
                valid_identifier(&entry.vault_id)
                    && valid_identifier(&entry.connection_id)
                    && ids.insert(&entry.vault_id)
                    && valid_hash(&entry.source_fingerprint)
                    && valid_hash(&entry.sha256_hex)
                    && entry.byte_len > 0
                    && entry.byte_len <= MAX_CIPHERTEXT_BYTES as u64
                    && entry.file_name == ciphertext_name(&entry.vault_id)
                    && entry
                        .remote_version
                        .as_ref()
                        .is_none_or(|version| !version.0.is_empty())
            })
    }
}

struct CacheState {
    index: CacheIndex,
    by_vault: HashMap<String, usize>,
    complete: bool,
}

impl CacheState {
    fn new(index: CacheIndex, complete: bool) -> Self {
        let by_vault = index
            .entries
            .iter()
            .enumerate()
            .map(|(position, entry)| (entry.vault_id.clone(), position))
            .collect();
        Self {
            index,
            by_vault,
            complete,
        }
    }

    fn entry(&self, vault_id: &str, fingerprint: &str, connection_id: &str) -> Option<&CacheEntry> {
        if !self.complete {
            return None;
        }
        let entry = self.index.entries.get(*self.by_vault.get(vault_id)?)?;
        (entry.source_fingerprint == fingerprint && entry.connection_id == connection_id)
            .then_some(entry)
    }
}

pub struct RemoteCacheStore {
    dir: PathBuf,
    state: Mutex<CacheState>,
}

impl fmt::Debug for RemoteCacheStore {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("RemoteCacheStore").finish_non_exhaustive()
    }
}

fn sha256_hex(bytes: &[u8]) -> String {
    hex::encode(Sha256::digest(bytes))
}

fn ciphertext_name(vault_id: &str) -> String {
    format!("{}.kdbx", sha256_hex(vault_id.as_bytes()))
}

fn source_fingerprint(source: &VaultSource) -> Result<String, RemoteError> {
    let value = serde_json::to_value(source).map_err(|_| RemoteError::Storage)?;
    let fields = value.as_object().ok_or(RemoteError::Storage)?;
    let sorted: BTreeMap<_, _> = fields.iter().collect();
    let canonical = serde_json::to_vec(&sorted).map_err(|_| RemoteError::Storage)?;
    Ok(sha256_hex(&canonical))
}

fn valid_identifier(value: &str) -> bool {
    !value.is_empty() && value.trim() == value && !value.chars().any(char::is_control)
}

fn valid_hash(value: &str) -> bool {
    value.len() == 64
        && value
            .bytes()
            .all(|byte| byte.is_ascii_digit() || (b'a'..=b'f').contains(&byte))
}

fn check_dir(dir: &Path) -> io::Result<()> {
    if !fs::symlink_metadata(dir)?.is_dir() {
        return Err(io::Error::other("invalid cache directory"));
    }
    Ok(())
}

fn prepare_dir(dir: &Path) -> io::Result<()> {
    match fs::symlink_metadata(dir) {
        Ok(metadata) if !metadata.is_dir() => {
            return Err(io::Error::other("invalid cache directory"));
        }
        Ok(_) => {}
        Err(error) if error.kind() == io::ErrorKind::NotFound => {
            let mut builder = fs::DirBuilder::new();
            builder.recursive(true);
            #[cfg(unix)]
            {
                use std::os::unix::fs::DirBuilderExt as _;
                builder.mode(0o700);
            }
            builder.create(dir)?;
        }
        Err(error) => return Err(error),
    }
    check_dir(dir)?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt as _;
        fs::set_permissions(dir, fs::Permissions::from_mode(0o700))?;
    }
    Ok(())
}

fn regular_metadata(path: &Path, max_bytes: usize) -> io::Result<fs::Metadata> {
    let metadata = fs::symlink_metadata(path)?;
    if !metadata.is_file() || metadata.len() > max_bytes as u64 {
        return Err(io::Error::other("invalid cache file"));
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt as _;
        if metadata.permissions().mode() & 0o777 != 0o600 {
            return Err(io::Error::other("unsafe cache file permissions"));
        }
    }
    Ok(metadata)
}

fn read_regular(path: &Path, max_bytes: usize) -> io::Result<Zeroizing<Vec<u8>>> {
    let entry = regular_metadata(path, max_bytes)?;
    let file = fs::File::open(path)?;
    let opened = file.metadata()?;
    if !opened.is_file() || opened.len() > max_bytes as u64 {
        return Err(io::Error::other("invalid opened cache file"));
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt as _;
        if entry.dev() != opened.dev() || entry.ino() != opened.ino() {
            return Err(io::Error::other("cache file identity changed"));
        }
    }
    let mut bytes = Zeroizing::new(Vec::new());
    file.take(max_bytes as u64 + 1).read_to_end(&mut bytes)?;
    if bytes.len() > max_bytes || bytes.len() as u64 != entry.len() {
        return Err(io::Error::other("cache file size changed"));
    }
    Ok(bytes)
}

fn check_write_target(path: &Path, max_bytes: usize) -> io::Result<()> {
    match regular_metadata(path, max_bytes) {
        Ok(_) => Ok(()),
        Err(error) if error.kind() == io::ErrorKind::NotFound => Ok(()),
        Err(error) => Err(error),
    }
}

fn write_ciphertext(path: &Path, bytes: &[u8]) -> io::Result<()> {
    let parent = path
        .parent()
        .ok_or_else(|| io::Error::other("missing cache directory"))?;
    let name = path
        .file_name()
        .ok_or_else(|| io::Error::other("missing cache file name"))?;
    check_dir(parent)?;
    check_write_target(path, MAX_CIPHERTEXT_BYTES)?;
    let mut options = OpenOptions::new();
    options.write(true).create_new(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt as _;
        options.mode(0o600);
    }
    let (temp, mut file) = loop {
        let id = NEXT_TEMP_ID.fetch_add(1, Ordering::Relaxed);
        let mut temp_name = name.to_os_string();
        temp_name.push(format!(".{}.{id}.tmp", std::process::id()));
        let temp = parent.join(temp_name);
        match options.open(&temp) {
            Ok(file) => break (temp, file),
            Err(error) if error.kind() == io::ErrorKind::AlreadyExists => continue,
            Err(error) => return Err(error),
        }
    };
    let written = file.write_all(bytes).and_then(|()| file.sync_all());
    drop(file);
    let result = written.and_then(|()| {
        check_dir(parent)?;
        check_write_target(path, MAX_CIPHERTEXT_BYTES)?;
        fs::rename(&temp, path)
    });
    if result.is_err() {
        let _ = fs::remove_file(temp);
    }
    result
}

fn delete_ciphertexts(dir: &Path, names: &[String]) -> Result<(), RemoteError> {
    let mut failed = false;
    for name in names {
        // Do not follow a replaced cache directory to delete an external file.
        if check_dir(dir).is_err() {
            failed = true;
            continue;
        }
        match fs::remove_file(dir.join(name)) {
            Ok(()) => {}
            Err(error) if error.kind() == io::ErrorKind::NotFound => {}
            Err(_) => failed = true,
        }
    }
    if failed {
        Err(RemoteError::Storage)
    } else {
        Ok(())
    }
}

impl RemoteCacheStore {
    pub fn load(app_data_dir: PathBuf) -> Self {
        let dir = app_data_dir.join("remote-cache");
        let (index, complete) = if prepare_dir(&dir).is_err() {
            (CacheIndex::default(), false)
        } else {
            match read_regular(&dir.join(INDEX_FILE_NAME), MAX_INDEX_BYTES) {
                Ok(bytes) => match serde_json::from_slice::<CacheIndex>(&bytes) {
                    Ok(index) if index.valid() => (index, true),
                    _ => (CacheIndex::default(), false),
                },
                Err(error) if error.kind() == io::ErrorKind::NotFound => {
                    (CacheIndex::default(), true)
                }
                Err(_) => (CacheIndex::default(), false),
            }
        };
        Self {
            dir,
            state: Mutex::new(CacheState::new(index, complete)),
        }
    }

    fn write_index(&self, index: &CacheIndex) -> Result<(), RemoteError> {
        if !index.valid()
            || serde_json::to_vec_pretty(index)
                .map_err(|_| RemoteError::Storage)?
                .len()
                > MAX_INDEX_BYTES
        {
            return Err(RemoteError::Storage);
        }
        check_dir(&self.dir).map_err(|_| RemoteError::Storage)?;
        let path = self.dir.join(INDEX_FILE_NAME);
        check_write_target(&path, MAX_INDEX_BYTES).map_err(|_| RemoteError::Storage)?;
        write_json(&path, index).map_err(|_| RemoteError::Storage)
    }

    pub fn put(&self, metadata: &CacheMetadata, bytes: &[u8]) -> Result<(), RemoteError> {
        if bytes.is_empty()
            || bytes.len() > MAX_CIPHERTEXT_BYTES
            || !valid_identifier(&metadata.vault_id)
        {
            return Err(RemoteError::Storage);
        }
        let connection_id = metadata
            .source
            .connection_id()
            .ok_or(RemoteError::Unsupported)?;
        if !valid_identifier(connection_id) {
            return Err(RemoteError::Storage);
        }
        let mut state = self.state.lock().map_err(|_| RemoteError::Storage)?;
        if !state.complete {
            return Err(RemoteError::Storage);
        }
        let mut next = state.index.clone();
        let entry = CacheEntry {
            vault_id: metadata.vault_id.clone(),
            connection_id: connection_id.to_owned(),
            source_fingerprint: source_fingerprint(&metadata.source)?,
            remote_version: metadata.remote_version.clone(),
            sha256_hex: sha256_hex(bytes),
            byte_len: bytes.len() as u64,
            updated_at_ms: metadata.updated_at_ms,
            file_name: ciphertext_name(&metadata.vault_id),
        };
        next.entries.retain(|old| old.vault_id != entry.vault_id);
        next.entries.push(entry.clone());
        // Validate the bounded index before replacing any ciphertext.
        if !next.valid()
            || serde_json::to_vec_pretty(&next)
                .map_err(|_| RemoteError::Storage)?
                .len()
                > MAX_INDEX_BYTES
        {
            return Err(RemoteError::Storage);
        }
        check_dir(&self.dir).map_err(|_| RemoteError::Storage)?;
        check_write_target(&self.dir.join(INDEX_FILE_NAME), MAX_INDEX_BYTES)
            .map_err(|_| RemoteError::Storage)?;
        write_ciphertext(&self.dir.join(entry.file_name), bytes)
            .map_err(|_| RemoteError::Storage)?;
        self.write_index(&next)?;
        *state = CacheState::new(next, true);
        Ok(())
    }

    pub fn read_verified(&self, vault_id: &str, source: &VaultSource) -> Option<CachedCiphertext> {
        check_dir(&self.dir).ok()?;
        let connection_id = source.connection_id()?;
        let fingerprint = source_fingerprint(source).ok()?;
        let state = self.state.lock().ok()?;
        let entry = state.entry(vault_id, &fingerprint, connection_id)?;
        let bytes = read_regular(&self.dir.join(&entry.file_name), MAX_CIPHERTEXT_BYTES).ok()?;
        if bytes.len() as u64 != entry.byte_len || sha256_hex(&bytes) != entry.sha256_hex {
            return None;
        }
        Some(CachedCiphertext {
            bytes,
            remote_version: entry.remote_version.clone(),
            updated_at_ms: entry.updated_at_ms,
        })
    }

    /// Check availability without loading ciphertext or computing its hash.
    pub fn has_valid_entry(&self, vault_id: &str, source: &VaultSource) -> bool {
        if check_dir(&self.dir).is_err() {
            return false;
        }
        let Some(connection_id) = source.connection_id() else {
            return false;
        };
        let Some(fingerprint) = source_fingerprint(source).ok() else {
            return false;
        };
        let Ok(state) = self.state.lock() else {
            return false;
        };
        let Some(entry) = state.entry(vault_id, &fingerprint, connection_id) else {
            return false;
        };
        regular_metadata(&self.dir.join(&entry.file_name), MAX_CIPHERTEXT_BYTES)
            .ok()
            .is_some_and(|metadata| metadata.len() == entry.byte_len)
    }

    pub fn remove_vault(&self, vault_id: &str) -> Result<(), RemoteError> {
        let mut state = self.state.lock().map_err(|_| RemoteError::Storage)?;
        if !state.complete {
            return Err(RemoteError::Storage);
        }
        let Some(position) = state.by_vault.get(vault_id).copied() else {
            return Ok(());
        };
        let mut next = state.index.clone();
        let removed = next.entries.remove(position);
        self.write_index(&next)?;
        *state = CacheState::new(next, true);
        delete_ciphertexts(&self.dir, &[removed.file_name])
    }

    pub fn remove_by_connection(&self, connection_id: &str) -> Result<(), RemoteError> {
        let mut state = self.state.lock().map_err(|_| RemoteError::Storage)?;
        if !state.complete {
            return Err(RemoteError::Storage);
        }
        let removed: Vec<_> = state
            .index
            .entries
            .iter()
            .filter(|entry| entry.connection_id == connection_id)
            .map(|entry| entry.file_name.clone())
            .collect();
        if removed.is_empty() {
            return Ok(());
        }
        let mut next = state.index.clone();
        next.entries
            .retain(|entry| entry.connection_id != connection_id);
        self.write_index(&next)?;
        *state = CacheState::new(next, true);
        delete_ciphertexts(&self.dir, &removed)
    }
}

#[cfg(test)]
mod tests {
    use super::{CacheMetadata, RemoteCacheStore};
    use crate::remote::{RemoteError, RemoteVersion, VaultSource};

    fn ciphertext_path(dir: &std::path::Path) -> std::path::PathBuf {
        std::fs::read_dir(dir.join("remote-cache"))
            .unwrap()
            .map(|entry| entry.unwrap().path())
            .find(|path| {
                path.extension()
                    .is_some_and(|extension| extension == "kdbx")
            })
            .unwrap()
    }

    fn no_temporary_files(dir: &std::path::Path) -> bool {
        std::fs::read_dir(dir.join("remote-cache"))
            .unwrap()
            .all(|entry| {
                !entry
                    .unwrap()
                    .file_name()
                    .to_string_lossy()
                    .ends_with(".tmp")
            })
    }

    fn metadata(vault_id: &str, connection_id: &str) -> CacheMetadata {
        CacheMetadata {
            vault_id: vault_id.into(),
            source: VaultSource::WebDav {
                connection_id: connection_id.into(),
                remote_path: "/synthetic.kdbx".into(),
            },
            remote_version: Some(RemoteVersion("synthetic-version".into())),
            updated_at_ms: 42,
        }
    }

    #[cfg(unix)]
    #[test]
    fn cache_files_are_private_to_the_current_user() {
        use std::os::unix::fs::PermissionsExt as _;

        let dir = tempfile::tempdir().unwrap();
        let cache_dir = dir.path().join("remote-cache");
        std::fs::create_dir(&cache_dir).unwrap();
        std::fs::set_permissions(&cache_dir, std::fs::Permissions::from_mode(0o777)).unwrap();
        let cache = RemoteCacheStore::load(dir.path().into());
        cache
            .put(
                &metadata("synthetic-vault", "synthetic-connection"),
                b"synthetic ciphertext",
            )
            .unwrap();
        assert_eq!(
            std::fs::metadata(&cache_dir).unwrap().permissions().mode() & 0o777,
            0o700
        );
        for entry in std::fs::read_dir(&cache_dir).unwrap() {
            assert_eq!(
                entry.unwrap().metadata().unwrap().permissions().mode() & 0o777,
                0o600
            );
        }
    }

    #[test]
    fn changed_source_identity_cannot_reuse_cached_ciphertext() {
        let dir = tempfile::tempdir().unwrap();
        let cache = RemoteCacheStore::load(dir.path().into());
        let metadata = metadata("synthetic-vault", "synthetic-connection");
        cache.put(&metadata, b"synthetic ciphertext").unwrap();
        for source in [
            VaultSource::WebDav {
                connection_id: "synthetic-connection".into(),
                remote_path: "/changed.kdbx".into(),
            },
            VaultSource::WebDav {
                connection_id: "changed-connection".into(),
                remote_path: "/synthetic.kdbx".into(),
            },
            VaultSource::Dropbox {
                connection_id: "synthetic-connection".into(),
                file_id: "synthetic-id".into(),
                path_display: "/synthetic.kdbx".into(),
            },
            VaultSource::Local {
                reference: "/synthetic.kdbx".into(),
            },
        ] {
            assert!(!cache.has_valid_entry(&metadata.vault_id, &source));
            assert!(cache.read_verified(&metadata.vault_id, &source).is_none());
        }
    }

    #[test]
    fn dropbox_ciphertext_round_trips_without_persisting_source_paths() {
        let dir = tempfile::tempdir().unwrap();
        let mut metadata = metadata("synthetic-dropbox-vault", "synthetic-connection");
        metadata.source = VaultSource::Dropbox {
            connection_id: "synthetic-connection".into(),
            file_id: "synthetic-sensitive-file-id".into(),
            path_display: "/synthetic-sensitive-path.kdbx".into(),
        };
        let cache = RemoteCacheStore::load(dir.path().into());
        cache.put(&metadata, b"synthetic ciphertext").unwrap();
        let reloaded = RemoteCacheStore::load(dir.path().into());
        assert!(
            reloaded
                .read_verified(&metadata.vault_id, &metadata.source)
                .is_some()
        );
        let index =
            std::fs::read_to_string(dir.path().join("remote-cache/remote-cache-v1.json")).unwrap();
        assert!(!index.contains("synthetic-sensitive-file-id"));
        assert!(!index.contains("synthetic-sensitive-path"));
        assert!(!index.contains("synthetic ciphertext"));
    }

    #[test]
    fn invalid_index_schema_and_entries_fail_closed() {
        for corruption in [
            "version",
            "unknown_index_field",
            "unknown_entry_field",
            "duplicate",
            "traversal",
            "empty_connection",
            "invalid_hash",
            "invalid_fingerprint",
            "invalid_size",
            "empty_version",
        ] {
            let dir = tempfile::tempdir().unwrap();
            let cache = RemoteCacheStore::load(dir.path().into());
            let metadata = metadata("synthetic-vault", "synthetic-connection");
            cache.put(&metadata, b"synthetic ciphertext").unwrap();
            let path = dir.path().join("remote-cache/remote-cache-v1.json");
            let mut index: serde_json::Value =
                serde_json::from_slice(&std::fs::read(&path).unwrap()).unwrap();
            match corruption {
                "version" => index["version"] = 2.into(),
                "unknown_index_field" => index["unexpected"] = true.into(),
                "unknown_entry_field" => index["entries"][0]["unexpected"] = true.into(),
                "duplicate" => {
                    let duplicate = index["entries"][0].clone();
                    index["entries"].as_array_mut().unwrap().push(duplicate);
                }
                "traversal" => {
                    index["entries"][0]["file_name"] = "../../synthetic-outside.kdbx".into()
                }
                "empty_connection" => index["entries"][0]["connection_id"] = "".into(),
                "invalid_hash" => index["entries"][0]["sha256_hex"] = "not-a-hash".into(),
                "invalid_fingerprint" => {
                    index["entries"][0]["source_fingerprint"] = "not-a-hash".into()
                }
                "invalid_size" => {
                    index["entries"][0]["byte_len"] = (32 * 1024 * 1024 + 1_u64).into()
                }
                "empty_version" => index["entries"][0]["remote_version"] = "".into(),
                _ => unreachable!(),
            }
            let corrupt_bytes = serde_json::to_vec(&index).unwrap();
            std::fs::write(&path, &corrupt_bytes).unwrap();
            let reloaded = RemoteCacheStore::load(dir.path().into());
            assert!(
                !reloaded.has_valid_entry(&metadata.vault_id, &metadata.source),
                "{corruption}"
            );
            assert!(
                reloaded
                    .read_verified(&metadata.vault_id, &metadata.source)
                    .is_none(),
                "{corruption}"
            );
            assert_eq!(
                reloaded.put(&metadata, b"synthetic ciphertext"),
                Err(RemoteError::Storage),
                "{corruption}"
            );
            assert_eq!(
                reloaded.remove_vault(&metadata.vault_id),
                Err(RemoteError::Storage),
                "{corruption}"
            );
            assert_eq!(std::fs::read(&path).unwrap(), corrupt_bytes);
        }
    }

    #[test]
    fn oversized_index_is_not_read_or_replaced() {
        let dir = tempfile::tempdir().unwrap();
        let cache = RemoteCacheStore::load(dir.path().into());
        let metadata = metadata("synthetic-vault", "synthetic-connection");
        cache.put(&metadata, b"synthetic ciphertext").unwrap();
        let path = dir.path().join("remote-cache/remote-cache-v1.json");
        std::fs::OpenOptions::new()
            .write(true)
            .open(&path)
            .unwrap()
            .set_len(4 * 1024 * 1024 + 1)
            .unwrap();
        let reloaded = RemoteCacheStore::load(dir.path().into());
        assert!(
            reloaded
                .read_verified(&metadata.vault_id, &metadata.source)
                .is_none()
        );
        assert_eq!(
            reloaded.put(&metadata, b"synthetic ciphertext"),
            Err(RemoteError::Storage)
        );
        assert_eq!(std::fs::metadata(path).unwrap().len(), 4 * 1024 * 1024 + 1);
    }

    #[test]
    fn oversized_metadata_cannot_replace_a_committed_entry() {
        let dir = tempfile::tempdir().unwrap();
        let cache = RemoteCacheStore::load(dir.path().into());
        let mut metadata = metadata("synthetic-vault", "synthetic-connection");
        cache.put(&metadata, b"synthetic ciphertext").unwrap();
        metadata.remote_version = Some(RemoteVersion("x".repeat(4 * 1024 * 1024)));
        assert_eq!(
            cache.put(&metadata, b"synthetic replacement"),
            Err(RemoteError::Storage)
        );
        let cached = cache
            .read_verified(&metadata.vault_id, &metadata.source)
            .unwrap();
        assert_eq!(cached.bytes.as_slice(), b"synthetic ciphertext");
        assert!(no_temporary_files(dir.path()));
    }

    #[test]
    fn oversized_and_truncated_ciphertext_are_unavailable() {
        for length in [1, 32 * 1024 * 1024 + 1] {
            let dir = tempfile::tempdir().unwrap();
            let cache = RemoteCacheStore::load(dir.path().into());
            let metadata = metadata("synthetic-vault", "synthetic-connection");
            cache.put(&metadata, b"synthetic ciphertext").unwrap();
            std::fs::OpenOptions::new()
                .write(true)
                .open(ciphertext_path(dir.path()))
                .unwrap()
                .set_len(length)
                .unwrap();
            assert!(!cache.has_valid_entry(&metadata.vault_id, &metadata.source));
            assert!(
                cache
                    .read_verified(&metadata.vault_id, &metadata.source)
                    .is_none()
            );
        }
    }

    #[cfg(unix)]
    #[test]
    fn ciphertext_symlinks_are_not_read_or_overwritten() {
        use std::os::unix::fs::{PermissionsExt as _, symlink};
        let dir = tempfile::tempdir().unwrap();
        let cache = RemoteCacheStore::load(dir.path().into());
        let metadata = metadata("synthetic-vault", "synthetic-connection");
        cache.put(&metadata, b"synthetic ciphertext").unwrap();
        let path = ciphertext_path(dir.path());
        let outside = dir.path().join("synthetic-outside.kdbx");
        std::fs::write(&outside, b"synthetic ciphertext").unwrap();
        std::fs::set_permissions(&outside, std::fs::Permissions::from_mode(0o600)).unwrap();
        std::fs::remove_file(&path).unwrap();
        symlink(&outside, &path).unwrap();
        assert!(!cache.has_valid_entry(&metadata.vault_id, &metadata.source));
        assert!(
            cache
                .read_verified(&metadata.vault_id, &metadata.source)
                .is_none()
        );
        assert_eq!(
            cache.put(&metadata, b"synthetic replacement"),
            Err(RemoteError::Storage)
        );
        assert_eq!(std::fs::read(outside).unwrap(), b"synthetic ciphertext");
        assert!(no_temporary_files(dir.path()));
    }

    #[cfg(unix)]
    #[test]
    fn directory_and_index_symlinks_fail_closed_without_touching_targets() {
        use std::os::unix::fs::{PermissionsExt as _, symlink};
        for symlink_index in [false, true] {
            let dir = tempfile::tempdir().unwrap();
            let metadata = metadata("synthetic-vault", "synthetic-connection");
            let outside = dir.path().join("synthetic-outside");
            if symlink_index {
                let cache = RemoteCacheStore::load(dir.path().into());
                cache.put(&metadata, b"synthetic ciphertext").unwrap();
                let index = dir.path().join("remote-cache/remote-cache-v1.json");
                std::fs::rename(&index, &outside).unwrap();
                symlink(&outside, &index).unwrap();
            } else {
                std::fs::create_dir(&outside).unwrap();
                std::fs::set_permissions(&outside, std::fs::Permissions::from_mode(0o777)).unwrap();
                symlink(&outside, dir.path().join("remote-cache")).unwrap();
            }
            let reloaded = RemoteCacheStore::load(dir.path().into());
            assert!(!reloaded.has_valid_entry(&metadata.vault_id, &metadata.source));
            assert!(
                reloaded
                    .read_verified(&metadata.vault_id, &metadata.source)
                    .is_none()
            );
            assert_eq!(
                reloaded.put(&metadata, b"synthetic ciphertext"),
                Err(RemoteError::Storage)
            );
            if !symlink_index {
                assert_eq!(
                    std::fs::metadata(outside).unwrap().permissions().mode() & 0o777,
                    0o777
                );
            }
        }
    }

    #[test]
    fn vault_identifiers_cannot_escape_the_cache_directory() {
        let dir = tempfile::tempdir().unwrap();
        let metadata = metadata("../../synthetic-outside.kdbx", "synthetic-connection");
        let outside = dir.path().join("synthetic-outside.kdbx");
        std::fs::write(&outside, b"synthetic sentinel").unwrap();
        let cache = RemoteCacheStore::load(dir.path().into());
        cache.put(&metadata, b"synthetic ciphertext").unwrap();
        let file = ciphertext_path(dir.path());
        let name = file.file_name().unwrap().to_str().unwrap();
        assert_eq!(name.len(), 69);
        assert!(
            name[..64]
                .bytes()
                .all(|byte| byte.is_ascii_digit() || (b'a'..=b'f').contains(&byte))
        );
        assert!(
            cache
                .read_verified(&metadata.vault_id, &metadata.source)
                .is_some()
        );
        cache.remove_vault(&metadata.vault_id).unwrap();
        assert_eq!(std::fs::read(outside).unwrap(), b"synthetic sentinel");
    }

    #[cfg(unix)]
    #[test]
    fn ciphertext_updates_replace_the_file_atomically() {
        use std::os::unix::fs::MetadataExt as _;
        let dir = tempfile::tempdir().unwrap();
        let cache = RemoteCacheStore::load(dir.path().into());
        let metadata = metadata("synthetic-vault", "synthetic-connection");
        cache.put(&metadata, b"synthetic ciphertext").unwrap();
        let path = ciphertext_path(dir.path());
        // An open handle keeps the old inode allocated through the replacement.
        let old_file = std::fs::File::open(&path).unwrap();
        cache.put(&metadata, b"synthetic replacement").unwrap();
        assert_ne!(
            old_file.metadata().unwrap().ino(),
            std::fs::metadata(&path).unwrap().ino()
        );
        assert_eq!(
            cache
                .read_verified(&metadata.vault_id, &metadata.source)
                .unwrap()
                .bytes
                .as_slice(),
            b"synthetic replacement"
        );
        assert!(no_temporary_files(dir.path()));
    }

    #[test]
    fn failed_index_commit_preserves_cache_state_and_leaves_no_temporary_files() {
        let dir = tempfile::tempdir().unwrap();
        let cache = RemoteCacheStore::load(dir.path().into());
        let metadata = metadata("synthetic-vault", "synthetic-connection");
        cache.put(&metadata, b"synthetic ciphertext").unwrap();
        let path = dir.path().join("remote-cache/remote-cache-v1.json");
        std::fs::remove_file(&path).unwrap();
        std::fs::create_dir(&path).unwrap();
        assert_eq!(
            cache.put(&metadata, b"synthetic replacement"),
            Err(RemoteError::Storage)
        );
        assert_eq!(
            cache.remove_vault(&metadata.vault_id),
            Err(RemoteError::Storage)
        );
        assert!(cache.has_valid_entry(&metadata.vault_id, &metadata.source));
        assert_eq!(
            cache
                .read_verified(&metadata.vault_id, &metadata.source)
                .unwrap()
                .bytes
                .as_slice(),
            b"synthetic ciphertext"
        );
        assert!(no_temporary_files(dir.path()));
    }

    #[test]
    fn cleanup_errors_are_reported_after_revocation_without_rollback() {
        let dir = tempfile::tempdir().unwrap();
        let cache = RemoteCacheStore::load(dir.path().into());
        let metadata = metadata("synthetic-vault", "synthetic-connection");
        cache.put(&metadata, b"synthetic ciphertext").unwrap();
        let path = ciphertext_path(dir.path());
        std::fs::remove_file(&path).unwrap();
        std::fs::create_dir(&path).unwrap();
        assert_eq!(
            cache.remove_vault(&metadata.vault_id),
            Err(RemoteError::Storage)
        );
        assert!(!cache.has_valid_entry(&metadata.vault_id, &metadata.source));
        let reloaded = RemoteCacheStore::load(dir.path().into());
        assert!(
            reloaded
                .read_verified(&metadata.vault_id, &metadata.source)
                .is_none()
        );
    }

    #[test]
    fn missing_ciphertext_is_already_cleaned_up() {
        let dir = tempfile::tempdir().unwrap();
        let cache = RemoteCacheStore::load(dir.path().into());
        let metadata = metadata("synthetic-vault", "synthetic-connection");
        cache.put(&metadata, b"synthetic ciphertext").unwrap();
        std::fs::remove_file(ciphertext_path(dir.path())).unwrap();
        cache.remove_vault(&metadata.vault_id).unwrap();
        assert!(!cache.has_valid_entry(&metadata.vault_id, &metadata.source));
    }

    #[test]
    fn connection_cleanup_continues_after_a_file_delete_error() {
        let dir = tempfile::tempdir().unwrap();
        let cache = RemoteCacheStore::load(dir.path().into());
        let blocked = metadata("synthetic-blocked", "synthetic-target-connection");
        let cleaned = metadata("synthetic-cleaned", "synthetic-target-connection");
        let retained = metadata("synthetic-retained", "synthetic-other-connection");
        for metadata in [&blocked, &cleaned, &retained] {
            cache.put(metadata, b"synthetic ciphertext").unwrap();
        }
        let index: serde_json::Value = serde_json::from_slice(
            &std::fs::read(dir.path().join("remote-cache/remote-cache-v1.json")).unwrap(),
        )
        .unwrap();
        let path_for = |vault_id: &str| {
            let entry = index["entries"]
                .as_array()
                .unwrap()
                .iter()
                .find(|entry| entry["vault_id"] == vault_id)
                .unwrap();
            dir.path()
                .join("remote-cache")
                .join(entry["file_name"].as_str().unwrap())
        };
        let blocked_path = path_for(&blocked.vault_id);
        let cleaned_path = path_for(&cleaned.vault_id);
        std::fs::remove_file(&blocked_path).unwrap();
        std::fs::create_dir(&blocked_path).unwrap();
        assert_eq!(
            cache.remove_by_connection("synthetic-target-connection"),
            Err(RemoteError::Storage)
        );
        assert!(!cleaned_path.exists());
        assert!(!cache.has_valid_entry(&blocked.vault_id, &blocked.source));
        assert!(!cache.has_valid_entry(&cleaned.vault_id, &cleaned.source));
        assert!(cache.has_valid_entry(&retained.vault_id, &retained.source));
        let reloaded = RemoteCacheStore::load(dir.path().into());
        assert!(
            reloaded
                .read_verified(&blocked.vault_id, &blocked.source)
                .is_none()
        );
        assert!(reloaded.has_valid_entry(&retained.vault_id, &retained.source));
    }

    #[test]
    fn ciphertext_size_limit_is_inclusive_and_kdbx_agnostic() {
        let dir = tempfile::tempdir().unwrap();
        let cache = RemoteCacheStore::load(dir.path().into());
        let metadata = metadata("synthetic-vault", "synthetic-connection");
        let bytes = vec![1; 32 * 1024 * 1024];
        cache.put(&metadata, &bytes).unwrap();
        let reloaded = RemoteCacheStore::load(dir.path().into());
        assert_eq!(
            reloaded
                .read_verified(&metadata.vault_id, &metadata.source)
                .unwrap()
                .bytes
                .len(),
            32 * 1024 * 1024
        );
    }

    #[test]
    fn empty_ciphertext_and_local_sources_are_not_cached() {
        let dir = tempfile::tempdir().unwrap();
        let cache = RemoteCacheStore::load(dir.path().into());
        let mut metadata = metadata("synthetic-vault", "synthetic-connection");
        assert_eq!(cache.put(&metadata, b""), Err(RemoteError::Storage));
        metadata.source = VaultSource::Local {
            reference: "synthetic-local-reference".into(),
        };
        assert_eq!(
            cache.put(&metadata, b"synthetic ciphertext"),
            Err(RemoteError::Unsupported)
        );
        assert!(!cache.has_valid_entry(&metadata.vault_id, &metadata.source));
    }

    #[test]
    fn cache_debug_does_not_disclose_identifiers_versions_or_ciphertext() {
        let dir = tempfile::tempdir().unwrap();
        let cache = RemoteCacheStore::load(dir.path().into());
        let metadata = metadata(
            "synthetic-sensitive-vault",
            "synthetic-sensitive-connection",
        );
        cache.put(&metadata, b"synthetic ciphertext").unwrap();
        let cached = cache
            .read_verified(&metadata.vault_id, &metadata.source)
            .unwrap();
        let debug = format!("{metadata:?} {cached:?} {cache:?}");
        for sensitive in [
            "synthetic-sensitive-vault",
            "synthetic-sensitive-connection",
            "synthetic-version",
            "synthetic ciphertext",
            dir.path().to_str().unwrap(),
        ] {
            assert!(!debug.contains(sensitive));
        }
    }

    #[test]
    fn a_corrupt_index_is_not_overwritten_by_cache_mutations() {
        let dir = tempfile::tempdir().unwrap();
        let cache = RemoteCacheStore::load(dir.path().into());
        let metadata = metadata("synthetic-vault", "synthetic-connection");
        cache.put(&metadata, b"synthetic ciphertext").unwrap();
        let index_path = dir.path().join("remote-cache/remote-cache-v1.json");
        std::fs::write(&index_path, b"synthetic corrupt index").unwrap();
        let reloaded = RemoteCacheStore::load(dir.path().into());
        assert!(!reloaded.has_valid_entry(&metadata.vault_id, &metadata.source));
        assert!(
            reloaded
                .read_verified(&metadata.vault_id, &metadata.source)
                .is_none()
        );
        assert_eq!(
            reloaded.put(&metadata, b"synthetic replacement"),
            Err(crate::remote::RemoteError::Storage)
        );
        assert_eq!(
            reloaded.remove_vault(&metadata.vault_id),
            Err(crate::remote::RemoteError::Storage)
        );
        assert_eq!(
            reloaded.remove_by_connection("synthetic-connection"),
            Err(crate::remote::RemoteError::Storage)
        );
        assert_eq!(
            std::fs::read(index_path).unwrap(),
            b"synthetic corrupt index"
        );
    }

    #[test]
    fn removing_a_connection_cannot_revoke_another_connections_cache() {
        let dir = tempfile::tempdir().unwrap();
        let cache = RemoteCacheStore::load(dir.path().into());
        let removed_first = metadata("synthetic-first", "synthetic-removed-connection");
        let removed_second = metadata("synthetic-second", "synthetic-removed-connection");
        let retained = metadata("synthetic-retained", "synthetic-other-connection");
        for metadata in [&removed_first, &removed_second, &retained] {
            cache.put(metadata, b"synthetic ciphertext").unwrap();
        }
        cache
            .remove_by_connection("synthetic-removed-connection")
            .unwrap();
        let reloaded = RemoteCacheStore::load(dir.path().into());
        for removed in [&removed_first, &removed_second] {
            assert!(!reloaded.has_valid_entry(&removed.vault_id, &removed.source));
            assert!(
                reloaded
                    .read_verified(&removed.vault_id, &removed.source)
                    .is_none()
            );
        }
        assert!(reloaded.has_valid_entry(&retained.vault_id, &retained.source));
    }

    #[test]
    fn removing_a_vault_revokes_only_its_cached_ciphertext() {
        let dir = tempfile::tempdir().unwrap();
        let cache = RemoteCacheStore::load(dir.path().into());
        let removed = metadata("synthetic-removed", "synthetic-connection");
        let retained = metadata("synthetic-retained", "synthetic-connection");
        cache.put(&removed, b"synthetic ciphertext").unwrap();
        cache.put(&retained, b"synthetic ciphertext").unwrap();
        cache.remove_vault(&removed.vault_id).unwrap();
        let reloaded = RemoteCacheStore::load(dir.path().into());
        assert!(!reloaded.has_valid_entry(&removed.vault_id, &removed.source));
        assert!(
            reloaded
                .read_verified(&removed.vault_id, &removed.source)
                .is_none()
        );
        assert!(reloaded.has_valid_entry(&retained.vault_id, &retained.source));
    }

    #[test]
    fn same_length_tampering_is_rejected_only_when_ciphertext_is_read() {
        let dir = tempfile::tempdir().unwrap();
        let cache = RemoteCacheStore::load(dir.path().into());
        let metadata = metadata("synthetic-vault", "synthetic-connection");
        cache.put(&metadata, b"synthetic ciphertext").unwrap();
        let ciphertext = std::fs::read_dir(dir.path().join("remote-cache"))
            .unwrap()
            .map(|entry| entry.unwrap().path())
            .find(|path| {
                path.extension()
                    .is_some_and(|extension| extension == "kdbx")
            })
            .unwrap();
        std::fs::write(ciphertext, b"modified! ciphertext").unwrap();
        assert!(cache.has_valid_entry(&metadata.vault_id, &metadata.source));
        assert!(
            cache
                .read_verified(&metadata.vault_id, &metadata.source)
                .is_none()
        );
    }

    #[test]
    fn oversized_ciphertext_cannot_replace_a_valid_cache_entry() {
        let dir = tempfile::tempdir().unwrap();
        let cache = RemoteCacheStore::load(dir.path().into());
        let metadata = metadata("synthetic-vault", "synthetic-connection");
        cache.put(&metadata, b"synthetic ciphertext").unwrap();
        let oversized = vec![0; 32 * 1024 * 1024 + 1];
        assert_eq!(
            cache.put(&metadata, &oversized),
            Err(crate::remote::RemoteError::Storage)
        );
        let reloaded = RemoteCacheStore::load(dir.path().into());
        assert!(reloaded.has_valid_entry(&metadata.vault_id, &metadata.source));
    }

    #[test]
    fn persists_ciphertext_for_matching_remote_source() {
        let dir = tempfile::tempdir().unwrap();
        let metadata = CacheMetadata {
            vault_id: "synthetic-vault".into(),
            source: VaultSource::WebDav {
                connection_id: "synthetic-connection".into(),
                remote_path: "/synthetic.kdbx".into(),
            },
            remote_version: Some(RemoteVersion("synthetic-version".into())),
            updated_at_ms: 42,
        };
        let cache = RemoteCacheStore::load(dir.path().into());
        cache.put(&metadata, b"synthetic ciphertext").unwrap();
        let reloaded = RemoteCacheStore::load(dir.path().into());
        let cached = reloaded
            .read_verified(&metadata.vault_id, &metadata.source)
            .expect("committed ciphertext must be available after reload");
        assert_eq!(cached.bytes.as_slice(), b"synthetic ciphertext");
        assert_eq!(cached.remote_version, metadata.remote_version);
        assert_eq!(cached.updated_at_ms, 42);
    }
}
