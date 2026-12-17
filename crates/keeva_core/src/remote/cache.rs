//! Device-local ciphertext cache. No decrypted fields or credentials are stored.

mod io;

use std::collections::{BTreeMap, HashMap, HashSet};
use std::fmt;
use std::fs;
use std::io as std_io;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};

use serde::{Deserialize, Serialize};
use zeroize::Zeroizing;

use crate::storage;
use io::{
    check_dir, check_write_target, delete_ciphertexts, next_ciphertext_file_name, prepare_dir,
    read_regular, regular_metadata, sha256_hex, write_ciphertext,
};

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

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CachedVersionMeta {
    pub remote_version: RemoteVersion,
    pub byte_len: u64,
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

fn valid_ciphertext_file_name(file_name: &str) -> bool {
    file_name.len() == 69 && file_name.ends_with(".kdbx") && valid_hash(&file_name[..64])
}

impl CacheIndex {
    fn valid(&self) -> bool {
        let mut ids = HashSet::new();
        let mut file_names = HashSet::new();
        self.version == 1
            && self.entries.iter().all(|entry| {
                valid_identifier(&entry.vault_id)
                    && valid_identifier(&entry.connection_id)
                    && ids.insert(&entry.vault_id)
                    && file_names.insert(&entry.file_name)
                    && valid_hash(&entry.source_fingerprint)
                    && valid_hash(&entry.sha256_hex)
                    && entry.byte_len > 0
                    && entry.byte_len <= MAX_CIPHERTEXT_BYTES as u64
                    && valid_ciphertext_file_name(&entry.file_name)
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

type IndexWriterFn = Arc<dyn Fn(&Path, &[u8]) -> Result<(), storage::WriteError> + Send + Sync>;

pub struct RemoteCacheStore {
    dir: PathBuf,
    state: Mutex<CacheState>,
    index_writer: IndexWriterFn,
}

impl fmt::Debug for RemoteCacheStore {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("RemoteCacheStore").finish_non_exhaustive()
    }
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

enum CacheIndexWriteError {
    NotPublished,
    PublishedUnsynced,
}

impl RemoteCacheStore {
    pub fn load(app_data_dir: PathBuf) -> Self {
        Self::load_with_index_writer(app_data_dir, Arc::new(storage::write_bytes_checked))
    }

    fn load_with_index_writer(app_data_dir: PathBuf, index_writer: IndexWriterFn) -> Self {
        let dir = app_data_dir.join("remote-cache");
        let (index, complete) = if prepare_dir(&dir).is_err() {
            (CacheIndex::default(), false)
        } else {
            match read_regular(&dir.join(INDEX_FILE_NAME), MAX_INDEX_BYTES) {
                Ok(bytes) => match serde_json::from_slice::<CacheIndex>(&bytes) {
                    Ok(index) if index.valid() => (index, true),
                    _ => (CacheIndex::default(), false),
                },
                Err(error) if error.kind() == std_io::ErrorKind::NotFound => {
                    (CacheIndex::default(), true)
                }
                Err(_) => (CacheIndex::default(), false),
            }
        };
        Self {
            dir,
            state: Mutex::new(CacheState::new(index, complete)),
            index_writer,
        }
    }

    /// Serializes a valid, bounded index once.
    fn encode_index(index: &CacheIndex) -> Result<Vec<u8>, RemoteError> {
        if !index.valid() {
            return Err(RemoteError::Storage);
        }
        let data = serde_json::to_vec_pretty(index).map_err(|_| RemoteError::Storage)?;
        if data.len() > MAX_INDEX_BYTES {
            return Err(RemoteError::Storage);
        }
        Ok(data)
    }

    fn write_index(&self, index: &CacheIndex) -> Result<(), CacheIndexWriteError> {
        let data = Self::encode_index(index).map_err(|_| CacheIndexWriteError::NotPublished)?;
        self.write_index_data(&data)
    }

    fn write_index_data(&self, data: &[u8]) -> Result<(), CacheIndexWriteError> {
        check_dir(&self.dir).map_err(|_| CacheIndexWriteError::NotPublished)?;
        let path = self.dir.join(INDEX_FILE_NAME);
        check_write_target(&path, MAX_INDEX_BYTES)
            .map_err(|_| CacheIndexWriteError::NotPublished)?;
        (self.index_writer)(&path, data).map_err(|error| match error {
            storage::WriteError::NotPublished(_) => CacheIndexWriteError::NotPublished,
            storage::WriteError::PublishedUnsynced(_) => CacheIndexWriteError::PublishedUnsynced,
        })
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
        let old_file_name = state
            .by_vault
            .get(&metadata.vault_id)
            .map(|&position| state.index.entries[position].file_name.clone());
        check_dir(&self.dir).map_err(|_| RemoteError::Storage)?;
        if let Some(old_name) = &old_file_name {
            check_write_target(&self.dir.join(old_name), MAX_CIPHERTEXT_BYTES)
                .map_err(|_| RemoteError::Storage)?;
        }
        check_write_target(&self.dir.join(INDEX_FILE_NAME), MAX_INDEX_BYTES)
            .map_err(|_| RemoteError::Storage)?;
        let content_sha256_hex = sha256_hex(bytes);
        let fingerprint = source_fingerprint(&metadata.source)?;
        if let Some(existing) = state
            .by_vault
            .get(&metadata.vault_id)
            .map(|&position| &state.index.entries[position])
            .filter(|entry| {
                entry.connection_id == connection_id
                    && entry.source_fingerprint == fingerprint
                    && entry.remote_version == metadata.remote_version
                    && entry.sha256_hex == content_sha256_hex
                    && entry.byte_len == bytes.len() as u64
                    && entry.file_name
                        != format!("{}.kdbx", sha256_hex(metadata.vault_id.as_bytes()))
            })
            && read_regular(&self.dir.join(&existing.file_name), MAX_CIPHERTEXT_BYTES)
                .ok()
                .is_some_and(|disk| disk.as_slice() == bytes)
        {
            return Ok(());
        }
        let new_file_name = next_ciphertext_file_name(
            &self.dir,
            &state.index.entries,
            &metadata.vault_id,
            &content_sha256_hex,
        )
        .map_err(|_| RemoteError::Storage)?;
        let mut next = state.index.clone();
        let entry = CacheEntry {
            vault_id: metadata.vault_id.clone(),
            connection_id: connection_id.to_owned(),
            source_fingerprint: fingerprint,
            remote_version: metadata.remote_version.clone(),
            sha256_hex: content_sha256_hex,
            byte_len: bytes.len() as u64,
            updated_at_ms: metadata.updated_at_ms,
            file_name: new_file_name,
        };
        next.entries.retain(|old| old.vault_id != entry.vault_id);
        next.entries.push(entry.clone());
        // Validate the bounded index before writing any ciphertext.
        let index_data = Self::encode_index(&next)?;
        let new_path = self.dir.join(&entry.file_name);
        write_ciphertext(&new_path, bytes).map_err(|_| RemoteError::Storage)?;
        match self.write_index_data(&index_data) {
            Ok(()) => {
                *state = CacheState::new(next, true);
                if let Some(old_name) = old_file_name
                    && old_name != entry.file_name
                {
                    let _ = delete_ciphertexts(&self.dir, &[old_name]);
                }
                Ok(())
            }
            Err(CacheIndexWriteError::NotPublished) => {
                let _ = fs::remove_file(&new_path);
                Err(RemoteError::Storage)
            }
            Err(CacheIndexWriteError::PublishedUnsynced) => {
                // The renamed index on disk already points to `new_path`; keep both ciphertext
                // files and sync in-memory state while reporting durability failure.
                *state = CacheState::new(next, true);
                Err(RemoteError::Storage)
            }
        }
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

    /// Version hint only. Ciphertext must still pass read_verified before reuse.
    pub fn cached_version_meta(
        &self,
        vault_id: &str,
        source: &VaultSource,
    ) -> Option<CachedVersionMeta> {
        check_dir(&self.dir).ok()?;
        let connection_id = source.connection_id()?;
        let fingerprint = source_fingerprint(source).ok()?;
        let state = self.state.lock().ok()?;
        let entry = state.entry(vault_id, &fingerprint, connection_id)?;
        let remote_version = entry.remote_version.as_ref()?.clone();
        let metadata =
            regular_metadata(&self.dir.join(&entry.file_name), MAX_CIPHERTEXT_BYTES).ok()?;
        (metadata.len() == entry.byte_len).then_some(CachedVersionMeta {
            remote_version,
            byte_len: entry.byte_len,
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

    fn commit_removal(
        &self,
        state: &mut CacheState,
        next: CacheIndex,
        removed: Vec<String>,
    ) -> Result<(), RemoteError> {
        match self.write_index(&next) {
            Ok(()) => {
                *state = CacheState::new(next, true);
                delete_ciphertexts(&self.dir, &removed)
            }
            Err(CacheIndexWriteError::NotPublished) => Err(RemoteError::Storage),
            Err(CacheIndexWriteError::PublishedUnsynced) => {
                *state = CacheState::new(next, true);
                Err(RemoteError::Storage)
            }
        }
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
        self.commit_removal(&mut state, next, vec![removed.file_name])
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
        self.commit_removal(&mut state, next, removed)
    }
}

#[cfg(test)]
mod tests;
