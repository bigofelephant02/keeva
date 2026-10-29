//! Encrypted automatic-backup files in a private or explicitly authorized directory.
//! Native owns when to call this store; this module owns only bounded file IO.
use std::{
    fs::{self, File, OpenOptions},
    io::{self, Read, Write},
    os::{
        fd::{AsFd, BorrowedFd},
        unix::fs::{OpenOptionsExt, PermissionsExt},
    },
    path::Path,
};
use vault_application::backup::{BackupDescriptor, BackupIndex, BackupKind, MAX_INDEX_BYTES};

use crate::fd_directory::{
    NamespaceFence, NamespaceMutation, backup_remove, backup_rename, directory_identity,
};
use rustix::fs::{self as fd_fs, AtFlags, FileType, Mode, OFlags};

const MAX_BACKUP_BYTES: usize = 32 * 1024 * 1024;
const LEGACY_INDEX_NAME: &str = "index.json";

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
        let workspace = Self {
            root: BackupRoot::Private(directory),
            vault_id: index.vault_id().to_owned(),
            limit,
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
        let index = BackupIndex::new(vault_id, limit).map_err(|_| BackupError::Invalid)?;
        fence.check().map_err(|error| {
            fence.observe_io_error(&error);
            BackupError::Io
        })?;
        let identity = directory_identity(descriptor, false).map_err(|_| BackupError::Invalid)?;
        let workspace = Self {
            root: BackupRoot::Authorized {
                descriptor,
                identity,
                fence,
            },
            vault_id: index.vault_id().to_owned(),
            limit,
        };
        workspace.initialize()?;
        Ok(workspace)
    }
    fn initialize(&self) -> Result<(), BackupError> {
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
        if self.limit == 0
            || kind == BackupKind::Manual
            || bytes.is_empty()
            || bytes.len() > MAX_BACKUP_BYTES
        {
            return Err(BackupError::ResourceLimit);
        }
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
        self.write_file(&name, bytes)?;
        index
            .add(descriptor.clone())
            .map_err(|_| BackupError::Invalid)?;
        let mut removed = index.prune(now);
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

    /// Only after the selected bytes are durably present in the original file.
    /// Failure keeps both the selected input and pre-restore protection point.
    pub fn complete_restore_rotation(&self, now: u64) -> Result<(), BackupError> {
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
        let day = now / 86_400;
        Ok(index
            .entries()
            .iter()
            .filter(|entry| entry.kind != BackupKind::Manual)
            .all(|entry| entry.unix_seconds / 86_400 != day))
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
