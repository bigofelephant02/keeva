//! Path fixture adapter. The transaction engine is shared with borrowed-FD IO.
use crate::transaction::{Directory, Loaded, Paths, Stamp, Transaction, unavailable};
pub use crate::transaction::{Recovery, Stage};
use sha2::{Digest, Sha256};
use std::{
    fs::{self, File, OpenOptions},
    io::{self, Read, Write},
    os::unix::fs::{MetadataExt, OpenOptionsExt, PermissionsExt},
    path::{Path, PathBuf},
    sync::Arc,
};
use tempfile::TempDir;
use vault_application::storage::{
    EncryptedSnapshot, StorageCapabilities, StorageError, StorageProvider, StorageVersion,
};
pub(crate) const MARKER: &[u8] = b"Keeplune synthetic storage workspace v1\n";
/// Owns a newly-created private temporary directory, never an existing password directory.
pub struct FixtureWorkspace(Arc<TempDir>);

impl FixtureWorkspace {
    pub fn create() -> Result<Self, StorageError> {
        let dir = tempfile::Builder::new()
            .prefix("keeplune-storage-fixture-")
            .permissions(fs::Permissions::from_mode(0o700))
            .tempdir()
            .map_err(unavailable)?;
        write_synced(&dir.path().join(".synthetic-workspace"), MARKER)?;
        sync_directory(dir.path())?;
        Ok(Self(Arc::new(dir)))
    }
    pub fn path(&self) -> &Path {
        self.0.path()
    }
    pub fn provider(&self) -> Result<LocalFixtureProvider, StorageError> {
        let mut provider = LocalFixtureProvider::open_fixture(self.path())?;
        provider._workspace = Some(self.0.clone());
        Ok(provider)
    }
}

pub struct LocalFixtureProvider {
    _workspace: Option<Arc<TempDir>>,
    inner: Transaction<PathDirectory>,
}
struct PathDirectory {
    root: PathBuf,
    root_id: (u64, u64),
}
impl LocalFixtureProvider {
    pub fn open_fixture(root: &Path) -> Result<Self, StorageError> {
        let metadata = fs::symlink_metadata(root).map_err(unavailable)?;
        if !metadata.is_dir() || metadata.mode() & 0o077 != 0 {
            return Err(StorageError::InvalidLocator);
        }
        if load(&root.join(".synthetic-workspace"), MARKER.len())?
            .map(|file| file.bytes)
            .as_deref()
            != Some(MARKER)
        {
            return Err(StorageError::InvalidLocator);
        }
        sync_directory(root)?;
        Ok(Self {
            _workspace: None,
            inner: Transaction::new(PathDirectory {
                root: root.into(),
                root_id: (metadata.dev(), metadata.ino()),
            }),
        })
    }
    #[cfg(test)]
    fn paths(&self, name: &str) -> Result<Paths<PathBuf>, StorageError> {
        self.inner.directory.paths(name)
    }
    pub fn backup_bytes(&self, name: &str) -> Result<Vec<u8>, StorageError> {
        self.inner.backup_bytes(name)
    }
    pub fn commit_with_hook(
        &self,
        name: &str,
        bytes: &[u8],
        expected: Option<StorageVersion>,
        hook: impl FnMut(Stage) -> io::Result<()>,
    ) -> Result<StorageVersion, StorageError> {
        self.inner.commit_with_hook(name, bytes, expected, hook)
    }
    pub fn recover(&self, name: &str) -> Result<Recovery, StorageError> {
        self.inner.recover(name)
    }
}
impl StorageProvider for LocalFixtureProvider {
    fn capabilities(&self) -> StorageCapabilities {
        self.inner.capabilities()
    }
    fn read_snapshot(&self, name: &str) -> Result<EncryptedSnapshot, StorageError> {
        self.inner.read_snapshot(name)
    }
    fn commit(
        &self,
        name: &str,
        bytes: &[u8],
        expected: Option<StorageVersion>,
    ) -> Result<StorageVersion, StorageError> {
        self.inner.commit(name, bytes, expected)
    }
}
impl Directory for PathDirectory {
    type Location = PathBuf;
    fn paths(&self, name: &str) -> Result<Paths<PathBuf>, StorageError> {
        let metadata = fs::symlink_metadata(&self.root).map_err(unavailable)?;
        if !metadata.is_dir() || (metadata.dev(), metadata.ino()) != self.root_id {
            return Err(StorageError::InvalidLocator);
        }
        Ok(Paths::names(name)?.map(|name| self.root.join(name)))
    }
    fn exists(&self, p: &PathBuf) -> Result<bool, StorageError> {
        exists(p)
    }
    fn load(&self, p: &PathBuf, max: usize) -> Result<Option<Loaded>, StorageError> {
        load(p, max)
    }
    fn create_new(&self, p: &PathBuf) -> Result<File, StorageError> {
        create_new(p)
    }
    fn lock(&self, p: &PathBuf) -> Result<File, StorageError> {
        lock(p)
    }
    fn rename(&self, a: &PathBuf, b: &PathBuf) -> io::Result<()> {
        fs::rename(a, b)
    }
    fn link(&self, a: &PathBuf, b: &PathBuf) -> io::Result<()> {
        fs::hard_link(a, b)
    }
    fn remove(&self, p: &PathBuf) -> Result<(), StorageError> {
        remove(p)
    }
    fn sync(&self) -> Result<(), StorageError> {
        sync_directory(&self.root)
    }
}
fn exists(path: &Path) -> Result<bool, StorageError> {
    match fs::symlink_metadata(path) {
        Ok(metadata) if metadata.is_file() => Ok(true),
        Ok(_) => Err(StorageError::InvalidLocator),
        Err(error) if error.kind() == io::ErrorKind::NotFound => Ok(false),
        Err(error) => Err(unavailable(error)),
    }
}
fn stamp(metadata: &fs::Metadata, bytes: &[u8]) -> Stamp {
    Stamp {
        hash: Sha256::digest(bytes).into(),
        dev: metadata.dev(),
        inode: metadata.ino(),
        len: metadata.len(),
        modified: (metadata.mtime(), metadata.mtime_nsec()),
        changed: (metadata.ctime(), metadata.ctime_nsec()),
    }
}
fn load(path: &Path, maximum: usize) -> Result<Option<Loaded>, StorageError> {
    if !exists(path)? {
        return Ok(None);
    }
    let mut file = OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_NOFOLLOW)
        .open(path)
        .map_err(unavailable)?;
    let before = file.metadata().map_err(unavailable)?;
    if !before.is_file() {
        return Err(StorageError::InvalidLocator);
    }
    if before.len() > maximum as u64 {
        return Err(StorageError::ResourceLimit);
    }
    let mut bytes = Vec::new();
    (&mut file)
        .take(maximum as u64 + 1)
        .read_to_end(&mut bytes)
        .map_err(unavailable)?;
    if bytes.len() > maximum {
        return Err(StorageError::ResourceLimit);
    }
    let after = file.metadata().map_err(unavailable)?;
    let path_metadata = fs::symlink_metadata(path).map_err(unavailable)?;
    let result = stamp(&after, &bytes);
    if result != stamp(&before, &bytes) || result != stamp(&path_metadata, &bytes) {
        return Err(StorageError::Conflict);
    }
    Ok(Some(Loaded {
        bytes,
        stamp: result,
    }))
}
fn create_new(path: &Path) -> Result<File, StorageError> {
    OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .custom_flags(libc::O_NOFOLLOW)
        .open(path)
        .map_err(unavailable)
}
fn write_synced(path: &Path, bytes: &[u8]) -> Result<(), StorageError> {
    let mut file = create_new(path)?;
    file.write_all(bytes).map_err(unavailable)?;
    file.sync_all().map_err(unavailable)
}
fn lock(path: &Path) -> Result<File, StorageError> {
    let file = OpenOptions::new()
        .read(true)
        .write(true)
        .create(true)
        .truncate(false)
        .mode(0o600)
        .custom_flags(libc::O_NOFOLLOW)
        .open(path)
        .map_err(unavailable)?;
    file.try_lock().map_err(|error| match error {
        fs::TryLockError::WouldBlock => StorageError::Conflict,
        fs::TryLockError::Error(error) => unavailable(error),
    })?;
    Ok(file)
}
fn sync_directory(path: &Path) -> Result<(), StorageError> {
    OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_DIRECTORY | libc::O_NOFOLLOW)
        .open(path)
        .map_err(unavailable)?
        .sync_all()
        .map_err(unavailable)
}
fn remove(path: &Path) -> Result<(), StorageError> {
    if exists(path)? {
        fs::remove_file(path).map_err(unavailable)?;
    }
    Ok(())
}

#[cfg(test)]
mod tests;
