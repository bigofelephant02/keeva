//! Encrypted automatic-backup files in a private or explicitly authorized directory.
//! Rust owns daily ensure/create policy and bounded file IO. Native supplies
//! authorized scopes, the clock and the already-encrypted source bytes.
use std::{
    collections::BTreeMap,
    fs::{self, File, OpenOptions},
    io::{self, Read, Write},
    os::{
        fd::{AsFd, BorrowedFd},
        unix::fs::{OpenOptionsExt, PermissionsExt},
    },
    path::Path,
    sync::{Arc, Mutex, OnceLock, Weak},
};
use vault_application::backup::{
    BackupDescriptor, BackupIndex, BackupKind, BackupPoint, MAX_INDEX_BYTES, rotation_keep,
};

use crate::fd_directory::{
    NamespaceFence, NamespaceMutation, backup_remove, backup_rename, directory_identity,
};
use rustix::fs::{self as fd_fs, AtFlags, FileType, Mode, OFlags};

/// Ciphertext identity only; never hashes or returns plaintext credentials.
pub fn ciphertext_fingerprint(bytes: &[u8]) -> [u8; 32] {
    use sha2::{Digest, Sha256};
    Sha256::digest(bytes).into()
}

const MAX_BACKUP_BYTES: usize = 32 * 1024 * 1024;
const LEGACY_INDEX_NAME: &str = "index.json";
const MAX_WORKSPACE_LOCKS: usize = 256;

type WorkspaceKey = (u64, u64, String);
#[derive(Default)]
struct WorkspaceLocks(BTreeMap<WorkspaceKey, Weak<Mutex<()>>>);
impl WorkspaceLocks {
    fn acquire(&mut self, key: WorkspaceKey) -> Result<Arc<Mutex<()>>, BackupError> {
        self.0.retain(|_, lock| lock.strong_count() != 0);
        if let Some(lock) = self.0.get(&key).and_then(Weak::upgrade) {
            return Ok(lock);
        }
        if self.0.len() >= MAX_WORKSPACE_LOCKS {
            return Err(BackupError::ResourceLimit);
        }
        let lock = Arc::new(Mutex::new(()));
        self.0.insert(key, Arc::downgrade(&lock));
        Ok(lock)
    }
}
static WORKSPACE_LOCKS: OnceLock<Mutex<WorkspaceLocks>> = OnceLock::new();

fn operation_lock(root: &BackupRoot<'_>, vault_id: &str) -> Result<Arc<Mutex<()>>, BackupError> {
    let (device, inode) =
        directory_identity(root.descriptor(), false).map_err(|_| BackupError::Invalid)?;
    WORKSPACE_LOCKS
        .get_or_init(|| Mutex::new(WorkspaceLocks::default()))
        .lock()
        .map_err(|_| BackupError::Io)?
        .acquire((device, inode, vault_id.to_owned()))
}

#[derive(Debug)]
pub enum BackupError {
    Io,
    Invalid,
    ResourceLimit,
    Corrupt,
    Uncertain,
}
impl std::fmt::Display for BackupError {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        formatter.write_str(match self {
            Self::Io => "backup io failed",
            Self::Invalid => "invalid backup request",
            Self::ResourceLimit => "backup limit reached",
            Self::Corrupt => "backup index is corrupt",
            Self::Uncertain => "backup index publication is uncertain",
        })
    }
}
impl std::error::Error for BackupError {}

pub struct BackupWorkspace<'a> {
    root: BackupRoot<'a>,
    vault_id: String,
    limit: usize,
    // Same process, same directory inode and vault: protect index RMW across
    // both Native entry points. This is not an interprocess file lock/authority.
    operation_lock: Arc<Mutex<()>>,
}

impl BackupWorkspace<'static> {
    pub fn open(root: &Path, vault_id: &str, limit: usize) -> Result<Self, BackupError> {
        let index = BackupIndex::new(vault_id, limit).map_err(|_| BackupError::Invalid)?;
        fs::create_dir_all(root).map_err(|_| BackupError::Io)?;
        let directory = OpenOptions::new()
            .read(true)
            .custom_flags(libc::O_DIRECTORY | libc::O_NOFOLLOW | libc::O_CLOEXEC)
            .open(root)
            .map_err(|_| BackupError::Io)?;
        if !directory.metadata().map_err(|_| BackupError::Io)?.is_dir()
            || directory
                .metadata()
                .map_err(|_| BackupError::Io)?
                .permissions()
                .mode()
                & 0o077
                != 0
        {
            return Err(BackupError::Invalid);
        }
        let root = BackupRoot::Private(directory);
        let operation_lock = operation_lock(&root, index.vault_id())?;
        let workspace = Self {
            root,
            vault_id: index.vault_id().to_owned(),
            limit,
            operation_lock,
        };
        workspace.initialize()?;
        Ok(workspace)
    }
}
impl<'a> BackupWorkspace<'a> {
    /// Native borrows the live scope for the entire synchronous call. Neither
    /// path resolution nor descriptor duplication/retention grants authority.
    pub fn bind(
        descriptor: BorrowedFd<'a>,
        fence: &'a dyn NamespaceFence,
        vault_id: &str,
        limit: usize,
    ) -> Result<Self, BackupError> {
        Self::bind_mode(descriptor, fence, vault_id, limit, true)
    }
    /// Browsing/verification must never create an index or rotate snapshots.
    pub fn bind_read_only(
        descriptor: BorrowedFd<'a>,
        fence: &'a dyn NamespaceFence,
        vault_id: &str,
    ) -> Result<Self, BackupError> {
        Self::bind_mode(descriptor, fence, vault_id, 100, false)
    }
    fn bind_mode(
        descriptor: BorrowedFd<'a>,
        fence: &'a dyn NamespaceFence,
        vault_id: &str,
        limit: usize,
        initialize: bool,
    ) -> Result<Self, BackupError> {
        let index = BackupIndex::new(vault_id, limit).map_err(|_| BackupError::Invalid)?;
        fence.check().map_err(|error| {
            fence.observe_io_error(&error);
            BackupError::Io
        })?;
        let identity = directory_identity(descriptor, false).map_err(|_| BackupError::Invalid)?;
        let root = BackupRoot::Authorized {
            descriptor,
            identity,
            fence,
        };
        let operation_lock = operation_lock(&root, index.vault_id())?;
        let workspace = Self {
            root,
            vault_id: index.vault_id().to_owned(),
            limit,
            operation_lock,
        };
        if initialize {
            workspace.initialize()?;
        }
        Ok(workspace)
    }
    fn initialize(&self) -> Result<(), BackupError> {
        let _guard = self.operation_lock.lock().map_err(|_| BackupError::Io)?;
        match self.root.metadata(&self.index_name()) {
            Ok(metadata) if FileType::from_raw_mode(metadata.st_mode) == FileType::RegularFile => {
                Ok(())
            }
            Ok(_) => Err(BackupError::Invalid),
            Err(error) if error.kind() == io::ErrorKind::NotFound => {
                self.save_index(&self.load_index()?)
            }
            Err(_) => Err(BackupError::Io),
        }
    }

    pub fn vault_id(&self) -> &str {
        &self.vault_id
    }

    fn index_name(&self) -> String {
        format!("index-{}.json", self.vault_id)
    }

    pub fn load_index(&self) -> Result<BackupIndex, BackupError> {
        let (bytes, legacy) = match self.root.read_bounded(&self.index_name(), MAX_INDEX_BYTES) {
            Ok(bytes) => (bytes, false),
            Err(error) if error.kind() == io::ErrorKind::NotFound => {
                match self.root.read_bounded(LEGACY_INDEX_NAME, MAX_INDEX_BYTES) {
                    Ok(bytes) => (bytes, true),
                    Err(error) if error.kind() == io::ErrorKind::NotFound => {
                        return BackupIndex::new(&self.vault_id, self.limit)
                            .map_err(|_| BackupError::Invalid);
                    }
                    Err(_) => return Err(BackupError::Io),
                }
            }
            Err(_) => return Err(BackupError::Io),
        };
        let stored = BackupIndex::decode(&bytes).map_err(|_| BackupError::Corrupt)?;
        BackupIndex::new(stored.vault_id(), stored.limit()).map_err(|_| BackupError::Corrupt)?;
        if stored.vault_id() != self.vault_id && !legacy {
            return Err(BackupError::Corrupt);
        }
        // The current preference controls the next rotation. Merely changing
        // settings or browsing never removes older snapshots.
        let mut current =
            BackupIndex::new(&self.vault_id, self.limit).map_err(|_| BackupError::Invalid)?;
        if stored.vault_id() == self.vault_id {
            for descriptor in stored.entries() {
                current
                    .add(descriptor.clone())
                    .map_err(|_| BackupError::Corrupt)?;
            }
        }
        Ok(current)
    }

    fn validate_name(&self, name: &str) -> Result<(), BackupError> {
        let descriptor =
            vault_application::backup::parse_backup_name(name).map_err(|_| BackupError::Invalid)?;
        if descriptor.vault_id != self.vault_id {
            return Err(BackupError::Invalid);
        }
        Ok(())
    }

    /// Write the encrypted bytes first, then atomically replace the index. Old
    /// files are removed only after the new index is durable; a crash can leave
    /// an orphan backup but never an index pointing at missing bytes.
    pub fn create_snapshot(
        &self,
        now: u64,
        kind: BackupKind,
        bytes: &[u8],
    ) -> Result<BackupDescriptor, BackupError> {
        self.create_snapshot_preserving(now, kind, bytes, None)
    }
    /// Ensure a daily point, or always create an explicit high-risk point.
    /// A same-UTC-day Automatic/HighRisk descriptor is reusable only while its
    /// named snapshot is a regular, nonempty bounded file. Reuse does not rewrite
    /// its bytes/index or apply pending retention changes. Manual is still not
    /// accepted by the automatic store. Concurrent cooperating operations in
    /// this process are serialized by directory inode + vault ID, not across
    /// processes or uncooperative external filesystem writers.
    pub fn ensure_snapshot(
        &self,
        now: u64,
        kind: BackupKind,
        bytes: &[u8],
    ) -> Result<BackupDescriptor, BackupError> {
        self.validate_snapshot_input(kind, bytes)?;
        let _guard = self.operation_lock.lock().map_err(|_| BackupError::Io)?;
        if kind == BackupKind::Automatic {
            let index = self.load_index()?;
            if let Some(descriptor) = Self::daily_snapshot(&index, now) {
                let name = descriptor.file_name().map_err(|_| BackupError::Corrupt)?;
                if self.snapshot_size(&name)? == 0 {
                    return Err(BackupError::Corrupt);
                }
                self.root.check().map_err(|_| BackupError::Io)?;
                return Ok(descriptor.clone());
            }
        }
        self.create_snapshot_preserving_locked(now, kind, bytes, None, true)
    }

    fn validate_snapshot_input(&self, kind: BackupKind, bytes: &[u8]) -> Result<(), BackupError> {
        if self.limit == 0
            || kind == BackupKind::Manual
            || bytes.is_empty()
            || bytes.len() > MAX_BACKUP_BYTES
        {
            return Err(BackupError::ResourceLimit);
        }
        Ok(())
    }

    fn daily_snapshot(index: &BackupIndex, now: u64) -> Option<&BackupDescriptor> {
        index
            .entries()
            .iter()
            .filter(|entry| {
                matches!(entry.kind, BackupKind::Automatic | BackupKind::HighRisk)
                    && entry.unix_seconds / 86_400 == now / 86_400
            })
            .max_by_key(|entry| (entry.unix_seconds, entry.sequence))
    }
    /// Pin the explicitly selected restore input until original replacement has
    /// completed. A failed restore must remain retryable even with limit=1.
    pub fn create_restore_snapshot(
        &self,
        now: u64,
        bytes: &[u8],
        selected: &str,
    ) -> Result<BackupDescriptor, BackupError> {
        self.validate_name(selected)?;
        self.create_snapshot_preserving(now, BackupKind::HighRisk, bytes, Some(selected))
    }
    fn create_snapshot_preserving(
        &self,
        now: u64,
        kind: BackupKind,
        bytes: &[u8],
        selected: Option<&str>,
    ) -> Result<BackupDescriptor, BackupError> {
        self.validate_snapshot_input(kind, bytes)?;
        let _guard = self.operation_lock.lock().map_err(|_| BackupError::Io)?;
        self.create_snapshot_preserving_locked(now, kind, bytes, selected, false)
    }
    // Caller holds operation_lock across the complete index RMW and rotation.
    fn create_snapshot_preserving_locked(
        &self,
        now: u64,
        kind: BackupKind,
        bytes: &[u8],
        selected: Option<&str>,
        require_retained: bool,
    ) -> Result<BackupDescriptor, BackupError> {
        let mut index = self.load_index()?;
        let protected = selected
            .map(|name| {
                index
                    .entries()
                    .iter()
                    .find(|entry| entry.file_name().is_ok_and(|candidate| candidate == name))
                    .cloned()
                    .ok_or(BackupError::Invalid)
            })
            .transpose()?;
        let sequence = index
            .entries()
            .iter()
            .map(|entry| entry.sequence)
            .max()
            .unwrap_or(0)
            .checked_add(1)
            .ok_or(BackupError::ResourceLimit)?;
        let descriptor = BackupDescriptor {
            vault_id: self.vault_id.clone(),
            unix_seconds: now,
            kind,
            sequence,
        };
        let name = descriptor.file_name().map_err(|_| BackupError::Invalid)?;
        if require_retained && kind == BackupKind::Automatic {
            let mut points: Vec<_> = index
                .entries()
                .iter()
                .map(|entry| BackupPoint {
                    sequence: entry.sequence,
                    unix_seconds: entry.unix_seconds,
                    kind: entry.kind,
                })
                .collect();
            points.push(BackupPoint {
                sequence,
                unix_seconds: now,
                kind,
            });
            if !rotation_keep(&points, index.limit(), now).contains(&sequence) {
                // A clock rollback plus a protected future HighRisk point can
                // occupy the entire limit. Never publish a point that would be
                // deleted by this same operation or evict that protection point.
                return Err(BackupError::ResourceLimit);
            }
        }
        self.write_file(&name, bytes)?;
        index
            .add(descriptor.clone())
            .map_err(|_| BackupError::Invalid)?;
        let mut removed = if kind == BackupKind::HighRisk {
            Self::prune_with_new_high_risk(&mut index, &descriptor, now)?
        } else {
            index.prune(now)
        };
        if let Some(protected) = protected
            && removed
                .iter()
                .any(|entry| entry.sequence == protected.sequence)
        {
            index
                .add(protected.clone())
                .map_err(|_| BackupError::Invalid)?;
            removed.retain(|entry| entry.sequence != protected.sequence);
        }
        self.save_index(&index)?;
        for entry in removed {
            if let Ok(name) = entry.file_name() {
                let _ = self.root.remove(&name);
            }
        }
        Ok(descriptor)
    }

    // Keep the existing retention ranking unchanged unless it would discard
    // the protection point just created (e.g. after a wall-clock rollback).
    // In that case replace only its lowest-priority retained slot, respecting
    // the limit. Restore's separately protected input is re-added by the caller.
    fn prune_with_new_high_risk(
        index: &mut BackupIndex,
        required: &BackupDescriptor,
        now: u64,
    ) -> Result<Vec<BackupDescriptor>, BackupError> {
        let points: Vec<_> = index
            .entries()
            .iter()
            .map(|entry| BackupPoint {
                sequence: entry.sequence,
                unix_seconds: entry.unix_seconds,
                kind: entry.kind,
            })
            .collect();
        let mut keep = rotation_keep(&points, index.limit(), now);
        if !keep.contains(&required.sequence) {
            if keep.len() >= index.limit() {
                keep.pop();
            }
            keep.push(required.sequence);
        }
        let mut retained =
            BackupIndex::new(index.vault_id(), index.limit()).map_err(|_| BackupError::Invalid)?;
        let mut removed = Vec::new();
        for entry in index.entries() {
            if keep.contains(&entry.sequence) {
                retained
                    .add(entry.clone())
                    .map_err(|_| BackupError::Invalid)?;
            } else {
                removed.push(entry.clone());
            }
        }
        *index = retained;
        Ok(removed)
    }

    /// Only after the selected bytes are durably present in the original file.
    /// Failure keeps both the selected input and pre-restore protection point.
    pub fn complete_restore_rotation(&self, now: u64) -> Result<(), BackupError> {
        let _guard = self.operation_lock.lock().map_err(|_| BackupError::Io)?;
        let mut index = self.load_index()?;
        let removed = index.prune(now);
        self.save_index(&index)?;
        for entry in removed {
            if let Ok(name) = entry.file_name() {
                let _ = self.root.remove(&name);
            }
        }
        Ok(())
    }

    /// True when no automatic/high-risk backup has been recorded for the UTC
    /// day containing `now`. Manual points never suppress the daily snapshot.
    pub fn automatic_due(&self, now: u64) -> Result<bool, BackupError> {
        let index = self.load_index()?;
        Ok(Self::daily_snapshot(&index, now).is_none())
    }

    pub fn snapshot_size(&self, name: &str) -> Result<u64, BackupError> {
        self.validate_name(name)?;
        let metadata = self.root.metadata(name).map_err(|_| BackupError::Io)?;
        if FileType::from_raw_mode(metadata.st_mode) != FileType::RegularFile
            || metadata.st_size < 0
            || metadata.st_size as u64 > MAX_BACKUP_BYTES as u64
        {
            return Err(BackupError::Invalid);
        }
        Ok(metadata.st_size as u64)
    }

    pub fn read_snapshot(&self, name: &str) -> Result<Vec<u8>, BackupError> {
        self.validate_name(name)?;
        self.root
            .read_bounded(name, MAX_BACKUP_BYTES)
            .map_err(|_| BackupError::Io)
    }

    pub fn remove_snapshot(&self, name: &str) -> Result<(), BackupError> {
        self.validate_name(name)?;
        let _guard = self.operation_lock.lock().map_err(|_| BackupError::Io)?;
        self.root.remove(name).map_err(|_| BackupError::Io)
    }

    fn write_file(&self, name: &str, bytes: &[u8]) -> Result<(), BackupError> {
        self.root
            .write_new(name, bytes)
            .map_err(|_| BackupError::Io)
    }

    fn save_index(&self, index: &BackupIndex) -> Result<(), BackupError> {
        let bytes = index.encode().map_err(|_| BackupError::ResourceLimit)?;
        let target = self.index_name();
        // Never remove a pre-existing filename in a selected directory. A
        // process/operation-specific create_new temporary either succeeds or
        // leaves the unknown existing object untouched.
        let nonce = vault_application::allocate_handle().map_err(|_| BackupError::ResourceLimit)?;
        let temporary = format!("{target}.{}-{nonce}.tmp", std::process::id());
        self.root
            .write_new(&temporary, &bytes)
            .map_err(|_| BackupError::Io)?;
        self.root
            .rename(&temporary, &target)
            .map_err(|_| BackupError::Uncertain)?;
        self.root.sync().map_err(|_| BackupError::Uncertain)
    }
}

enum BackupRoot<'a> {
    Private(File),
    Authorized {
        descriptor: BorrowedFd<'a>,
        identity: (u64, u64),
        fence: &'a dyn NamespaceFence,
    },
}
impl BackupRoot<'_> {
    fn descriptor(&self) -> BorrowedFd<'_> {
        match self {
            Self::Private(file) => file.as_fd(),
            Self::Authorized { descriptor, .. } => *descriptor,
        }
    }
    fn observed<T>(&self, result: io::Result<T>) -> io::Result<T> {
        if let (Err(error), Self::Authorized { fence, .. }) = (&result, self) {
            fence.observe_io_error(error);
        }
        result
    }
    fn check(&self) -> io::Result<()> {
        if let Self::Authorized {
            descriptor,
            identity,
            fence,
        } = self
        {
            self.observed(fence.check())?;
            if directory_identity(*descriptor, false)
                .map_err(|_| io::Error::other("backup directory unavailable"))?
                != *identity
            {
                return Err(io::Error::other("backup directory changed"));
            }
        }
        Ok(())
    }
    fn metadata(&self, name: &str) -> io::Result<fd_fs::Stat> {
        self.check()?;
        self.observed(
            fd_fs::statat(self.descriptor(), name, AtFlags::SYMLINK_NOFOLLOW).map_err(Into::into),
        )
    }
    fn open(&self, name: &str, flags: OFlags) -> io::Result<File> {
        self.check()?;
        let file = File::from(
            self.observed(
                fd_fs::openat(
                    self.descriptor(),
                    name,
                    flags | OFlags::NOFOLLOW | OFlags::CLOEXEC | OFlags::NONBLOCK,
                    Mode::RUSR | Mode::WUSR,
                )
                .map_err(Into::into),
            )?,
        );
        if !file.metadata()?.is_file() {
            return Err(io::Error::other("backup file rejected"));
        }
        Ok(file)
    }
    fn read_bounded(&self, name: &str, maximum: usize) -> io::Result<Vec<u8>> {
        let file = self.open(name, OFlags::RDONLY)?;
        if file.metadata()?.len() > maximum as u64 {
            return Err(io::Error::other("backup file too large"));
        }
        let mut bytes = Vec::new();
        self.observed(file.take(maximum as u64 + 1).read_to_end(&mut bytes))?;
        if bytes.len() > maximum {
            return Err(io::Error::other("backup file too large"));
        }
        Ok(bytes)
    }
    fn write_new(&self, name: &str, bytes: &[u8]) -> io::Result<()> {
        let mut file = self.open(name, OFlags::WRONLY | OFlags::CREATE | OFlags::EXCL)?;
        self.observed(file.write_all(bytes))?;
        self.observed(file.sync_all())
    }
    fn mutate(&self, operation: NamespaceMutation<'_>) -> io::Result<()> {
        self.check()?;
        self.observed(match self {
            Self::Private(_) => operation.execute(),
            Self::Authorized { fence, .. } => fence.publish(operation),
        })
    }
    fn remove(&self, name: &str) -> io::Result<()> {
        self.mutate(backup_remove(self.descriptor(), name))
    }
    fn rename(&self, from: &str, to: &str) -> io::Result<()> {
        self.mutate(backup_rename(self.descriptor(), from, to))
    }
    fn sync(&self) -> io::Result<()> {
        self.check()?;
        self.observed(fd_fs::fsync(self.descriptor()).map_err(Into::into))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::symlink;

    fn workspace() -> (tempfile::TempDir, BackupWorkspace<'static>) {
        let dir = tempfile::tempdir().unwrap();
        fs::set_permissions(dir.path(), fs::Permissions::from_mode(0o700)).unwrap();
        let workspace = BackupWorkspace::open(dir.path(), "0123456789abcdef", 4).unwrap();
        (dir, workspace)
    }

    fn directory_bytes(path: &Path) -> BTreeMap<String, Vec<u8>> {
        fs::read_dir(path)
            .unwrap()
            .map(|entry| {
                let path = entry.unwrap().path();
                (
                    path.file_name().unwrap().to_str().unwrap().to_owned(),
                    fs::read(path).unwrap(),
                )
            })
            .collect()
    }

    #[test]
    fn ensure_daily_reuses_existing_valid_point_without_rewrite_or_rotation() {
        let (dir, workspace) = workspace();
        let first = workspace
            .ensure_snapshot(1, BackupKind::Automatic, b"first ciphertext")
            .unwrap();
        let before = directory_bytes(dir.path());
        assert_eq!(
            workspace
                .ensure_snapshot(2, BackupKind::Automatic, b"different ciphertext")
                .unwrap(),
            first
        );
        assert_eq!(directory_bytes(dir.path()), before);
        let risk = workspace
            .ensure_snapshot(3, BackupKind::HighRisk, b"risk ciphertext")
            .unwrap();
        assert_ne!(risk, first);
        let before = directory_bytes(dir.path());
        assert_eq!(
            workspace
                .ensure_snapshot(4, BackupKind::Automatic, b"later ciphertext")
                .unwrap(),
            risk
        );
        assert_eq!(directory_bytes(dir.path()), before);
        let second_risk = workspace
            .ensure_snapshot(5, BackupKind::HighRisk, b"next risk ciphertext")
            .unwrap();
        assert_ne!(second_risk, risk);
        let next_day = workspace
            .ensure_snapshot(86_401, BackupKind::Automatic, b"next day ciphertext")
            .unwrap();
        assert_ne!(next_day, second_risk);
        assert_eq!(workspace.load_index().unwrap().entries().len(), 4);
    }

    #[test]
    fn ensure_still_validates_payload_limit_and_manual_requests_when_daily_exists() {
        let (dir, workspace) = workspace();
        workspace
            .ensure_snapshot(1, BackupKind::Automatic, b"ciphertext")
            .unwrap();
        let before = directory_bytes(dir.path());
        assert!(matches!(
            workspace.ensure_snapshot(2, BackupKind::Automatic, b""),
            Err(BackupError::ResourceLimit)
        ));
        assert!(matches!(
            workspace.ensure_snapshot(2, BackupKind::Manual, b"manual"),
            Err(BackupError::ResourceLimit)
        ));
        assert!(matches!(
            workspace.create_snapshot(2, BackupKind::Manual, b"manual"),
            Err(BackupError::ResourceLimit)
        ));
        let disabled = BackupWorkspace::open(dir.path(), workspace.vault_id(), 0).unwrap();
        assert!(matches!(
            disabled.ensure_snapshot(2, BackupKind::Automatic, b"ciphertext"),
            Err(BackupError::ResourceLimit)
        ));
        assert_eq!(directory_bytes(dir.path()), before);
    }

    #[test]
    fn ensure_refuses_missing_empty_oversized_or_symlinked_recorded_points() {
        for invalid in ["missing", "empty", "oversized", "symlink"] {
            let (dir, workspace) = workspace();
            let point = workspace
                .ensure_snapshot(1, BackupKind::Automatic, b"ciphertext")
                .unwrap();
            let name = point.file_name().unwrap();
            let index = fs::read(dir.path().join(workspace.index_name())).unwrap();
            let outside = tempfile::tempdir().unwrap();
            let target = outside.path().join("preserved");
            fs::write(&target, b"outside preserved").unwrap();
            match invalid {
                "missing" => fs::remove_file(dir.path().join(&name)).unwrap(),
                "empty" => fs::write(dir.path().join(&name), b"").unwrap(),
                "oversized" => OpenOptions::new()
                    .write(true)
                    .open(dir.path().join(&name))
                    .unwrap()
                    .set_len(MAX_BACKUP_BYTES as u64 + 1)
                    .unwrap(),
                "symlink" => {
                    fs::remove_file(dir.path().join(&name)).unwrap();
                    symlink(&target, dir.path().join(&name)).unwrap();
                }
                _ => unreachable!(),
            }
            assert!(
                workspace
                    .ensure_snapshot(2, BackupKind::Automatic, b"new ciphertext")
                    .is_err()
            );
            assert_eq!(
                fs::read(dir.path().join(workspace.index_name())).unwrap(),
                index
            );
            assert_eq!(
                fs::read_dir(dir.path()).unwrap().count(),
                if invalid == "missing" { 1 } else { 2 }
            );
            assert_eq!(fs::read(&target).unwrap(), b"outside preserved");
        }
    }

    #[test]
    fn ensure_high_risk_is_retained_when_clock_rolls_back_and_limit_is_one() {
        let (dir, _) = workspace();
        let workspace = BackupWorkspace::open(dir.path(), "0123456789abcdef", 1).unwrap();
        let old = workspace
            .ensure_snapshot(100_000, BackupKind::HighRisk, b"previous risk")
            .unwrap();
        let current = workspace
            .ensure_snapshot(1, BackupKind::HighRisk, b"current risk")
            .unwrap();
        assert_eq!(
            workspace.load_index().unwrap().entries(),
            std::slice::from_ref(&current)
        );
        assert_eq!(
            workspace
                .read_snapshot(&current.file_name().unwrap())
                .unwrap(),
            b"current risk"
        );
        assert!(!dir.path().join(old.file_name().unwrap()).exists());
        assert_eq!(
            workspace
                .ensure_snapshot(2, BackupKind::Automatic, b"later ciphertext")
                .unwrap(),
            current
        );
    }

    #[test]
    fn ensure_automatic_refuses_before_io_if_rotation_would_remove_its_point() {
        let (dir, _) = workspace();
        let workspace = BackupWorkspace::open(dir.path(), "0123456789abcdef", 1).unwrap();
        let protected = workspace
            .ensure_snapshot(100_000, BackupKind::HighRisk, b"future-clock protection")
            .unwrap();
        let before = directory_bytes(dir.path());
        assert!(workspace.automatic_due(1).unwrap());
        assert!(matches!(
            workspace.ensure_snapshot(1, BackupKind::Automatic, b"rolled-back ciphertext"),
            Err(BackupError::ResourceLimit)
        ));
        assert_eq!(directory_bytes(dir.path()), before);
        assert_eq!(
            workspace
                .read_snapshot(&protected.file_name().unwrap())
                .unwrap(),
            b"future-clock protection"
        );
    }

    #[test]
    fn ensure_serializes_independent_workspaces_and_shares_private_scoped_gate() {
        let (dir, original) = workspace();
        let file = File::open(dir.path()).unwrap();
        let grant = Granted::new();
        let scoped = BackupWorkspace::bind(file.as_fd(), &grant, original.vault_id(), 4).unwrap();
        assert!(Arc::ptr_eq(
            &original.operation_lock,
            &scoped.operation_lock
        ));
        let different = BackupWorkspace::bind(file.as_fd(), &grant, "fedcba9876543210", 4).unwrap();
        assert!(!Arc::ptr_eq(
            &original.operation_lock,
            &different.operation_lock
        ));
        let start = std::sync::Barrier::new(8);
        let points = std::thread::scope(|scope| {
            let mut workers = Vec::new();
            for now in 1..=8u64 {
                let start = &start;
                let path = dir.path();
                workers.push(scope.spawn(move || {
                    let workspace = BackupWorkspace::open(path, "0123456789abcdef", 4).unwrap();
                    start.wait();
                    workspace
                        .ensure_snapshot(now, BackupKind::Automatic, &[now as u8])
                        .unwrap()
                }));
            }
            workers
                .into_iter()
                .map(|worker| worker.join().unwrap())
                .collect::<Vec<_>>()
        });
        assert!(points.iter().all(|point| point == &points[0]));
        assert_eq!(original.load_index().unwrap().entries().len(), 1);
        assert_eq!(
            original
                .read_snapshot(&points[0].file_name().unwrap())
                .unwrap(),
            vec![points[0].unix_seconds as u8]
        );
        assert_eq!(
            fs::read_dir(dir.path())
                .unwrap()
                .filter(|entry| entry
                    .as_ref()
                    .unwrap()
                    .path()
                    .extension()
                    .is_some_and(|extension| extension == "kdbx"))
                .count(),
            1
        );
    }

    #[test]
    fn ensure_reuse_obeys_revocation_and_defers_changed_retention() {
        let (dir, original) = workspace();
        for now in [1, 86_401, 172_801] {
            original
                .create_snapshot(now, BackupKind::Automatic, b"ciphertext")
                .unwrap();
        }
        let file = File::open(dir.path()).unwrap();
        let grant = Granted::new();
        let reduced = BackupWorkspace::bind(file.as_fd(), &grant, original.vault_id(), 1).unwrap();
        let before = directory_bytes(dir.path());
        reduced
            .ensure_snapshot(172_802, BackupKind::Automatic, b"later ciphertext")
            .unwrap();
        assert_eq!(directory_bytes(dir.path()), before);
        assert_eq!(reduced.load_index().unwrap().entries().len(), 3);
        grant.revoked.store(true, Ordering::SeqCst);
        assert!(
            reduced
                .ensure_snapshot(172_803, BackupKind::Automatic, b"revoked")
                .is_err()
        );
        assert_eq!(directory_bytes(dir.path()), before);
    }

    #[test]
    fn workspace_lock_registry_is_bounded_and_does_not_retain_dead_workspaces() {
        let mut registry = WorkspaceLocks::default();
        let mut live = Vec::new();
        for index in 0..MAX_WORKSPACE_LOCKS {
            live.push(
                registry
                    .acquire((1, index as u64, "0123456789abcdef".into()))
                    .unwrap(),
            );
        }
        assert!(matches!(
            registry.acquire((2, 0, "0123456789abcdef".into())),
            Err(BackupError::ResourceLimit)
        ));
        drop(live);
        registry.acquire((2, 0, "0123456789abcdef".into())).unwrap();
        assert_eq!(registry.0.len(), 1);
    }

    use std::sync::atomic::{AtomicBool, Ordering};
    struct Granted {
        revoked: AtomicBool,
        refuse_publication: AtomicBool,
        revoke_after_publication: AtomicBool,
    }
    impl Granted {
        fn new() -> Self {
            Self {
                revoked: AtomicBool::new(false),
                refuse_publication: AtomicBool::new(false),
                revoke_after_publication: AtomicBool::new(false),
            }
        }
    }
    impl NamespaceFence for Granted {
        fn check(&self) -> io::Result<()> {
            if self.revoked.load(Ordering::SeqCst) {
                Err(io::Error::other("revoked"))
            } else {
                Ok(())
            }
        }
        fn publish(&self, mutation: NamespaceMutation<'_>) -> io::Result<()> {
            self.check()?;
            if self.refuse_publication.load(Ordering::SeqCst) {
                return Err(io::Error::other("refused"));
            }
            let result = mutation.execute();
            if result.is_ok() && self.revoke_after_publication.load(Ordering::SeqCst) {
                self.revoked.store(true, Ordering::SeqCst);
            }
            result
        }
    }

    #[test]
    fn authorized_directory_uses_its_borrowed_inode_after_path_replacement() {
        let parent = tempfile::tempdir().unwrap();
        let selected = parent.path().join("selected");
        let moved = parent.path().join("moved");
        fs::create_dir(&selected).unwrap();
        let directory = File::open(&selected).unwrap();
        let grant = Granted::new();
        let backup =
            BackupWorkspace::bind(directory.as_fd(), &grant, "0123456789abcdef", 3).unwrap();
        fs::rename(&selected, &moved).unwrap();
        fs::create_dir(&selected).unwrap();
        let point = backup
            .create_snapshot(1, BackupKind::Automatic, b"encrypted")
            .unwrap();
        assert_eq!(
            backup.read_snapshot(&point.file_name().unwrap()).unwrap(),
            b"encrypted"
        );
        assert!(moved.join(point.file_name().unwrap()).is_file());
        assert_eq!(fs::read_dir(&selected).unwrap().count(), 0);
    }

    #[test]
    fn revoked_backup_scope_cannot_read_publish_or_remove() {
        let directory = tempfile::tempdir().unwrap();
        let file = File::open(directory.path()).unwrap();
        let grant = Granted::new();
        let backup = BackupWorkspace::bind(file.as_fd(), &grant, "0123456789abcdef", 3).unwrap();
        let point = backup
            .create_snapshot(1, BackupKind::Automatic, b"encrypted")
            .unwrap();
        let name = point.file_name().unwrap();
        let index = fs::read(directory.path().join(backup.index_name())).unwrap();
        grant.revoked.store(true, Ordering::SeqCst);
        assert!(backup.load_index().is_err());
        assert!(backup.read_snapshot(&name).is_err());
        assert!(backup.remove_snapshot(&name).is_err());
        assert!(
            backup
                .create_snapshot(2, BackupKind::Automatic, b"late")
                .is_err()
        );
        assert!(BackupWorkspace::bind(file.as_fd(), &grant, "fedcba9876543210", 3).is_err());
        assert_eq!(
            fs::read(directory.path().join(backup.index_name())).unwrap(),
            index
        );
        assert_eq!(fs::read(directory.path().join(name)).unwrap(), b"encrypted");
    }

    #[test]
    fn refused_index_publication_preserves_old_index_and_rotation_targets() {
        let directory = tempfile::tempdir().unwrap();
        let file = File::open(directory.path()).unwrap();
        let grant = Granted::new();
        let backup = BackupWorkspace::bind(file.as_fd(), &grant, "0123456789abcdef", 1).unwrap();
        let point = backup
            .create_snapshot(1, BackupKind::Automatic, b"first")
            .unwrap();
        let before = fs::read(directory.path().join(backup.index_name())).unwrap();
        grant.refuse_publication.store(true, Ordering::SeqCst);
        assert!(
            backup
                .create_snapshot(2, BackupKind::Automatic, b"second")
                .is_err()
        );
        assert_eq!(
            fs::read(directory.path().join(backup.index_name())).unwrap(),
            before
        );
        assert_eq!(
            backup.read_snapshot(&point.file_name().unwrap()).unwrap(),
            b"first"
        );
        grant.refuse_publication.store(false, Ordering::SeqCst);
        backup
            .create_snapshot(3, BackupKind::Automatic, b"third")
            .unwrap();
        assert_eq!(backup.load_index().unwrap().entries().len(), 1);
    }

    #[test]
    fn revocation_after_index_rename_is_uncertain_and_preserves_the_published_snapshot() {
        let directory = tempfile::tempdir().unwrap();
        let file = File::open(directory.path()).unwrap();
        let grant = Granted::new();
        let backup = BackupWorkspace::bind(file.as_fd(), &grant, "0123456789abcdef", 1).unwrap();
        grant.revoke_after_publication.store(true, Ordering::SeqCst);
        assert!(matches!(
            backup.create_snapshot(1, BackupKind::Automatic, b"published"),
            Err(BackupError::Uncertain)
        ));
        let bytes = fs::read(directory.path().join(backup.index_name())).unwrap();
        let index = BackupIndex::decode(&bytes).unwrap();
        assert_eq!(index.entries().len(), 1);
        let name = index.entries()[0].file_name().unwrap();
        assert_eq!(fs::read(directory.path().join(name)).unwrap(), b"published");
        assert!(backup.load_index().is_err());
        grant
            .revoke_after_publication
            .store(false, Ordering::SeqCst);
        grant.revoked.store(false, Ordering::SeqCst);
        assert_eq!(backup.load_index().unwrap().entries().len(), 1);
    }

    #[test]
    fn restore_keeps_the_selected_input_retryable_with_one_retained_backup() {
        let directory = tempfile::tempdir().unwrap();
        fs::set_permissions(directory.path(), fs::Permissions::from_mode(0o700)).unwrap();
        let backup = BackupWorkspace::open(directory.path(), "0123456789abcdef", 1).unwrap();
        let selected = backup
            .create_snapshot(1, BackupKind::Automatic, b"selected")
            .unwrap()
            .file_name()
            .unwrap();
        let protection = backup
            .create_restore_snapshot(2, b"current-original", &selected)
            .unwrap()
            .file_name()
            .unwrap();
        assert_eq!(backup.read_snapshot(&selected).unwrap(), b"selected");
        assert_eq!(
            backup.read_snapshot(&protection).unwrap(),
            b"current-original"
        );
        let reopened = BackupWorkspace::open(directory.path(), "0123456789abcdef", 1).unwrap();
        assert_eq!(reopened.load_index().unwrap().entries().len(), 2);
        // Simulate successful original publication; only then apply rotation.
        reopened.complete_restore_rotation(2).unwrap();
        assert_eq!(reopened.load_index().unwrap().entries().len(), 1);
        assert_eq!(
            reopened.read_snapshot(&protection).unwrap(),
            b"current-original"
        );
    }

    #[test]
    fn zero_retention_cannot_report_a_durable_snapshot() {
        let directory = tempfile::tempdir().unwrap();
        fs::set_permissions(directory.path(), fs::Permissions::from_mode(0o700)).unwrap();
        let backup = BackupWorkspace::open(directory.path(), "0123456789abcdef", 0).unwrap();
        assert!(
            backup
                .create_snapshot(1, BackupKind::Automatic, b"refused")
                .is_err()
        );
        assert!(backup.load_index().unwrap().entries().is_empty());
        assert_eq!(fs::read_dir(directory.path()).unwrap().count(), 1);
    }

    #[test]
    fn an_unknown_legacy_temporary_is_not_removed_when_publishing_an_index() {
        let (directory, backup) = workspace();
        let unknown = directory
            .path()
            .join(format!("{}.tmp", backup.index_name()));
        fs::write(&unknown, b"unrelated-user-file").unwrap();
        backup
            .create_snapshot(1, BackupKind::Automatic, b"encrypted")
            .unwrap();
        assert_eq!(fs::read(&unknown).unwrap(), b"unrelated-user-file");
        assert_eq!(backup.load_index().unwrap().entries().len(), 1);
    }

    #[test]
    fn a_file_descriptor_and_pipe_snapshot_are_rejected_without_blocking() {
        let directory = tempfile::tempdir().unwrap();
        let ordinary = File::create(directory.path().join("ordinary")).unwrap();
        let grant = Granted::new();
        assert!(BackupWorkspace::bind(ordinary.as_fd(), &grant, "0123456789abcdef", 1).is_err());
        let root = File::open(directory.path()).unwrap();
        let backup = BackupWorkspace::bind(root.as_fd(), &grant, "0123456789abcdef", 1).unwrap();
        let name = "keeplune-backup-0123456789abcdef-1-a-1.kdbx";
        assert!(
            std::process::Command::new("mkfifo")
                .arg(directory.path().join(name))
                .status()
                .unwrap()
                .success()
        );
        assert!(backup.read_snapshot(name).is_err());
        assert!(backup.snapshot_size(name).is_err());
    }

    #[test]
    fn two_vaults_share_a_directory_without_sharing_indexes_or_rotation() {
        let (dir, first) = workspace();
        let first_point = first
            .create_snapshot(1, BackupKind::Automatic, b"first-ciphertext")
            .unwrap();
        let second = BackupWorkspace::open(dir.path(), "fedcba9876543210", 1).unwrap();
        assert!(second.load_index().unwrap().entries().is_empty());
        assert!(second.automatic_due(1).unwrap());
        for now in 1..=3 {
            second
                .create_snapshot(now, BackupKind::Automatic, b"second-ciphertext")
                .unwrap();
        }
        assert_eq!(second.load_index().unwrap().entries().len(), 1);
        assert_eq!(
            first.load_index().unwrap().entries(),
            std::slice::from_ref(&first_point)
        );
        assert_eq!(
            first
                .read_snapshot(&first_point.file_name().unwrap())
                .unwrap(),
            b"first-ciphertext"
        );
    }

    #[test]
    fn a_vault_cannot_read_or_remove_another_vaults_named_backup() {
        let (dir, first) = workspace();
        let point = first
            .create_snapshot(1, BackupKind::Automatic, b"first-ciphertext")
            .unwrap();
        let name = point.file_name().unwrap();
        let second = BackupWorkspace::open(dir.path(), "fedcba9876543210", 1).unwrap();
        assert!(second.read_snapshot(&name).is_err());
        assert!(second.snapshot_size(&name).is_err());
        assert!(second.remove_snapshot(&name).is_err());
        assert_eq!(first.read_snapshot(&name).unwrap(), b"first-ciphertext");
    }

    #[test]
    fn changing_retention_applies_to_the_next_snapshot_without_eager_deletion() {
        let (dir, first) = workspace();
        for day in 0..4 {
            first
                .create_snapshot(day * 86_400, BackupKind::Automatic, b"ciphertext")
                .unwrap();
        }
        let reduced = BackupWorkspace::open(dir.path(), "0123456789abcdef", 1).unwrap();
        assert_eq!(reduced.load_index().unwrap().entries().len(), 4);
        assert_eq!(reduced.load_index().unwrap().limit(), 1);
        reduced
            .create_snapshot(5 * 86_400, BackupKind::Automatic, b"latest")
            .unwrap();
        assert_eq!(reduced.load_index().unwrap().entries().len(), 1);
        let increased = BackupWorkspace::open(dir.path(), "0123456789abcdef", 3).unwrap();
        increased
            .create_snapshot(6 * 86_400, BackupKind::Automatic, b"later")
            .unwrap();
        increased
            .create_snapshot(7 * 86_400, BackupKind::Automatic, b"later-still")
            .unwrap();
        assert_eq!(increased.load_index().unwrap().entries().len(), 3);
    }

    #[test]
    fn legacy_index_is_imported_only_by_its_owner_and_left_unchanged() {
        let (dir, first) = workspace();
        let point = first
            .create_snapshot(1, BackupKind::Automatic, b"legacy-ciphertext")
            .unwrap();
        let old = dir.path().join(LEGACY_INDEX_NAME);
        fs::rename(dir.path().join(first.index_name()), &old).unwrap();
        let before = fs::read(&old).unwrap();
        let second = BackupWorkspace::open(dir.path(), "fedcba9876543210", 3).unwrap();
        assert!(second.load_index().unwrap().entries().is_empty());
        second
            .create_snapshot(2, BackupKind::Automatic, b"second-ciphertext")
            .unwrap();
        let reopened = BackupWorkspace::open(dir.path(), "0123456789abcdef", 1).unwrap();
        assert_eq!(
            reopened.load_index().unwrap().entries(),
            std::slice::from_ref(&point)
        );
        assert_eq!(reopened.load_index().unwrap().limit(), 1);
        assert_eq!(fs::read(&old).unwrap(), before);
        assert_eq!(
            reopened.read_snapshot(&point.file_name().unwrap()).unwrap(),
            b"legacy-ciphertext"
        );
        assert!(dir.path().join(second.index_name()).is_file());
        assert!(dir.path().join(reopened.index_name()).is_file());
    }

    #[test]
    fn a_foreign_or_corrupt_owned_index_is_never_silently_replaced() {
        let (dir, first) = workspace();
        let foreign = BackupIndex::new("fedcba9876543210", 3)
            .unwrap()
            .encode()
            .unwrap();
        fs::write(dir.path().join(first.index_name()), &foreign).unwrap();
        assert!(matches!(first.load_index(), Err(BackupError::Corrupt)));
        assert!(matches!(
            first.create_snapshot(1, BackupKind::Automatic, b"refused"),
            Err(BackupError::Corrupt)
        ));
        assert_eq!(
            fs::read(dir.path().join(first.index_name())).unwrap(),
            foreign
        );
        let before: Vec<_> = fs::read_dir(dir.path())
            .unwrap()
            .map(|x| x.unwrap().file_name())
            .collect();
        assert_eq!(before.len(), 1);
    }

    #[test]
    fn symbolic_link_indexes_cannot_escape_the_workspace() {
        let (dir, first) = workspace();
        let outside = tempfile::tempdir().unwrap();
        let target = outside.path().join("outside.json");
        fs::write(&target, b"preserve").unwrap();
        fs::remove_file(dir.path().join(first.index_name())).unwrap();
        symlink(&target, dir.path().join(first.index_name())).unwrap();
        assert!(BackupWorkspace::open(dir.path(), "0123456789abcdef", 3).is_err());
        assert!(first.load_index().is_err());
        assert_eq!(fs::read(&target).unwrap(), b"preserve");
    }

    #[test]
    fn snapshots_are_encrypted_files_with_a_persisted_pruned_index() {
        let (dir, workspace) = workspace();
        for day in 0..8 {
            workspace
                .create_snapshot(day * 86_400, BackupKind::Automatic, &[day as u8; 8])
                .unwrap();
        }
        let high = workspace
            .create_snapshot(2 * 86_400, BackupKind::HighRisk, b"high-risk")
            .unwrap();
        let index = workspace.load_index().unwrap();
        assert!(
            index
                .entries()
                .iter()
                .any(|entry| entry.sequence == high.sequence)
        );
        assert!(index.entries().len() <= 4);
        assert_eq!(
            workspace.read_snapshot(&high.file_name().unwrap()).unwrap(),
            b"high-risk"
        );
        let reopened = BackupWorkspace::open(dir.path(), "0123456789abcdef", 4).unwrap();
        assert_eq!(reopened.load_index().unwrap(), index);
    }

    #[test]
    fn invalid_names_and_symlinks_are_rejected() {
        let (dir, workspace) = workspace();
        assert!(workspace.read_snapshot("../index.json").is_err());
        assert!(
            workspace
                .remove_snapshot("keeplune-backup-0123456789abcdef-1-a-1.kdbx")
                .is_err()
        );
        let outside = dir.path().parent().unwrap().join("outside-backup");
        fs::write(&outside, b"secret").unwrap();
        let link = dir
            .path()
            .join("keeplune-backup-0123456789abcdef-1-a-1.kdbx");
        symlink(&outside, &link).unwrap();
        assert!(
            workspace
                .read_snapshot(link.file_name().unwrap().to_str().unwrap())
                .is_err()
        );
        let _ = fs::remove_file(outside);
    }

    #[test]
    fn corrupt_index_is_not_silently_replaced() {
        let (dir, _) = workspace();
        fs::write(dir.path().join("index-0123456789abcdef.json"), b"not json").unwrap();
        let workspace = BackupWorkspace::open(dir.path(), "0123456789abcdef", 4).unwrap();
        assert!(matches!(workspace.load_index(), Err(BackupError::Corrupt)));
        assert!(matches!(
            workspace.create_snapshot(1, BackupKind::Automatic, b"x"),
            Err(BackupError::Corrupt)
        ));
    }
}
