//! Shared transaction/recovery protocol. IO authority is adapter-owned.
use sha2::{Digest, Sha256};
use std::{
    collections::BTreeMap,
    fs::File,
    io::{self, Write},
    sync::{Arc, Mutex},
};
use vault_application::{
    allocate_handle,
    storage::{
        ConditionalReplace, EncryptedSnapshot, MAX_SNAPSHOT_BYTES, StorageCapabilities,
        StorageError, StorageProvider, StorageVersion,
    },
};
const JOURNAL_BYTES: usize = 137;
type Hash = [u8; 32];
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Stage {
    PartialTemp,
    TempSynced,
    BackupSynced,
    IntentSynced,
    BeforePublish,
    Published,
    DirectorySynced,
    Cleaned,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Recovery {
    Clean,
    Aborted,
    Published,
    RestoredBackup,
}

#[derive(Clone, PartialEq, Eq)]
pub(crate) struct Stamp {
    pub(crate) hash: Hash,
    pub(crate) dev: u64,
    pub(crate) inode: u64,
    pub(crate) len: u64,
    pub(crate) modified: (i64, i64),
    pub(crate) changed: (i64, i64),
}

pub(crate) struct Loaded {
    pub(crate) bytes: Vec<u8>,
    pub(crate) stamp: Stamp,
}

struct Intent {
    scope: Option<Hash>,
    old: Option<Hash>,
    new: Hash,
}

impl Intent {
    fn encode(&self) -> Vec<u8> {
        let mut bytes = if self.scope.is_some() {
            b"KLSTORE2".to_vec()
        } else {
            b"KLSTORE1".to_vec()
        };
        if let Some(scope) = self.scope {
            bytes.extend_from_slice(&scope);
        }
        bytes.push(u8::from(self.old.is_some()));
        bytes.extend_from_slice(&self.old.unwrap_or([0; 32]));
        bytes.extend_from_slice(&self.new);
        let hash = Sha256::digest(&bytes);
        bytes.extend_from_slice(&hash);
        bytes
    }
    fn decode(bytes: &[u8]) -> Result<Self, StorageError> {
        let scope = match (bytes.len(), bytes.get(..8)) {
            (105, Some(b"KLSTORE1")) => None,
            (137, Some(b"KLSTORE2")) => Some(
                bytes[8..40]
                    .try_into()
                    .map_err(|_| StorageError::RecoveryRequired)?,
            ),
            _ => return Err(StorageError::RecoveryRequired),
        };
        let offset = if scope.is_some() { 40 } else { 8 };
        let checksum = bytes.len() - 32;
        if bytes[offset] > 1 || Sha256::digest(&bytes[..checksum]).as_slice() != &bytes[checksum..]
        {
            return Err(StorageError::RecoveryRequired);
        }
        let old: Hash = bytes[offset + 1..offset + 33]
            .try_into()
            .map_err(|_| StorageError::RecoveryRequired)?;
        if bytes[offset] == 0 && old != [0; 32] {
            return Err(StorageError::RecoveryRequired);
        }
        Ok(Self {
            scope,
            old: (bytes[offset] == 1).then_some(old),
            new: bytes[offset + 33..offset + 65]
                .try_into()
                .map_err(|_| StorageError::RecoveryRequired)?,
        })
    }
}

pub(crate) type ObservationBook = Mutex<BTreeMap<String, (StorageVersion, Stamp)>>;

pub(crate) trait Directory: Send + Sync {
    type Location;
    fn paths(&self, name: &str) -> Result<Paths<Self::Location>, StorageError>;
    fn exists(&self, path: &Self::Location) -> Result<bool, StorageError>;
    fn load(&self, path: &Self::Location, maximum: usize) -> Result<Option<Loaded>, StorageError>;
    fn create_new(&self, path: &Self::Location) -> Result<File, StorageError>;
    fn lock(&self, path: &Self::Location) -> Result<File, StorageError>;
    fn rename(&self, from: &Self::Location, to: &Self::Location) -> io::Result<()>;
    fn link(&self, from: &Self::Location, to: &Self::Location) -> io::Result<()>;
    fn remove(&self, path: &Self::Location) -> Result<(), StorageError>;
    fn sync(&self) -> Result<(), StorageError>;
    #[cfg(feature = "recovery-store")]
    fn retirement_location(
        &self,
        _paths: &Paths<Self::Location>,
        _hash: Hash,
    ) -> Result<Self::Location, StorageError> {
        Err(StorageError::InvalidLocator)
    }
    fn failed_io(&self, error: io::Error) -> StorageError {
        unavailable(error)
    }
    fn write_synced(&self, path: &Self::Location, bytes: &[u8]) -> Result<(), StorageError> {
        let mut file = self.create_new(path)?;
        file.write_all(bytes).map_err(|e| self.failed_io(e))?;
        file.sync_all().map_err(|e| self.failed_io(e))
    }
}

pub(crate) struct Transaction<D: Directory> {
    pub(crate) directory: D,
    observed: Arc<ObservationBook>,
}
impl<D: Directory> Transaction<D> {
    #[cfg(feature = "dev-fixtures")]
    pub(crate) fn new(directory: D) -> Self {
        Self::with_book(directory, Arc::new(Mutex::new(BTreeMap::new())))
    }
    pub(crate) fn with_book(directory: D, observed: Arc<ObservationBook>) -> Self {
        Self {
            directory,
            observed,
        }
    }
    fn cleanup(&self, paths: &Paths<D::Location>) -> Result<(), StorageError> {
        for path in [
            &paths.new,
            &paths.backup_new,
            &paths.intent_new,
            &paths.restore,
            &paths.intent,
        ] {
            self.directory.exists(path)?;
        }
        for path in [
            &paths.new,
            &paths.backup_new,
            &paths.intent_new,
            &paths.restore,
            &paths.intent,
        ] {
            self.directory.remove(path)?;
        }
        self.directory.sync()
    }
    fn remember(&self, name: &str, stamp: Stamp) -> Result<StorageVersion, StorageError> {
        let mut observed = self
            .observed
            .lock()
            .map_err(|_| StorageError::Unavailable)?;
        if let Some((version, previous)) = observed.get(name)
            && previous == &stamp
        {
            return Ok(*version);
        }
        if !observed.contains_key(name) && observed.len() >= 64 {
            return Err(StorageError::ResourceLimit);
        }
        let version = StorageVersion(allocate_handle().map_err(|_| StorageError::ResourceLimit)?);
        observed.insert(name.into(), (version, stamp));
        Ok(version)
    }

    pub fn backup_bytes(&self, name: &str) -> Result<Vec<u8>, StorageError> {
        let paths = self.directory.paths(name)?;
        let _lock = self.directory.lock(&paths.lock)?;
        Ok(self
            .directory
            .load(&paths.backup, MAX_SNAPSHOT_BYTES)?
            .ok_or(StorageError::NotFound)?
            .bytes)
    }

    /// Hook is fixture-only: tests inject errors or terminate the child at exact stages.
    pub fn commit_with_hook(
        &self,
        name: &str,
        bytes: &[u8],
        expected: Option<StorageVersion>,
        mut hook: impl FnMut(Stage) -> io::Result<()>,
    ) -> Result<StorageVersion, StorageError> {
        #[cfg(feature = "acceptance-probe")]
        let mut hook = |stage| {
            crate::acceptance_probe::notify(name, stage);
            hook(stage)
        };
        if bytes.len() > MAX_SNAPSHOT_BYTES {
            return Err(StorageError::ResourceLimit);
        }
        let paths = self.directory.paths(name)?;
        let _lock = self.directory.lock(&paths.lock)?;
        {
            let observed = self
                .observed
                .lock()
                .map_err(|_| StorageError::Unavailable)?;
            if !observed.contains_key(name) && observed.len() >= 64 {
                return Err(StorageError::ResourceLimit);
            }
        }
        for path in [
            &paths.new,
            &paths.backup_new,
            &paths.intent,
            &paths.intent_new,
            &paths.restore,
        ] {
            if self.directory.exists(path)? {
                return Err(StorageError::RecoveryRequired);
            }
        }
        let current = self.directory.load(&paths.target, MAX_SNAPSHOT_BYTES)?;
        let expected_stamp = match expected {
            Some(version) => {
                let observed = self
                    .observed
                    .lock()
                    .map_err(|_| StorageError::Unavailable)?;
                let (known, stamp) = observed.get(name).ok_or(StorageError::Conflict)?;
                if *known != version {
                    return Err(StorageError::Conflict);
                }
                Some(stamp.clone())
            }
            None => None,
        };
        if current.as_ref().map(|file| &file.stamp) != expected_stamp.as_ref() {
            return Err(StorageError::Conflict);
        }
        let mut pending = self.directory.create_new(&paths.new)?;
        let split = bytes.len() / 2;
        pending
            .write_all(&bytes[..split])
            .map_err(|e| self.directory.failed_io(e))?;
        hook(Stage::PartialTemp).map_err(unavailable)?;
        pending
            .write_all(&bytes[split..])
            .map_err(|e| self.directory.failed_io(e))?;
        pending
            .sync_all()
            .map_err(|e| self.directory.failed_io(e))?;
        self.directory.sync()?;
        hook(Stage::TempSynced).map_err(unavailable)?;
        if let Some(file) = &current {
            self.directory
                .write_synced(&paths.backup_new, &file.bytes)?;
            self.directory
                .rename(&paths.backup_new, &paths.backup)
                .map_err(unavailable)?;
            self.directory.sync()?;
        }
        hook(Stage::BackupSynced).map_err(unavailable)?;
        let intent = Intent {
            scope: paths.scope,
            old: current.as_ref().map(|file| file.stamp.hash),
            new: Sha256::digest(bytes).into(),
        };
        self.directory
            .write_synced(&paths.intent_new, &intent.encode())?;
        self.directory
            .rename(&paths.intent_new, &paths.intent)
            .map_err(unavailable)?;
        self.directory.sync()?;
        hook(Stage::IntentSynced).map_err(unavailable)?;
        hook(Stage::BeforePublish).map_err(unavailable)?;
        // Content plus file identity/timestamps detects in-place edits and atomic replacements.
        // This is a recheck, not an atomic external-writer compare-and-swap.
        if self
            .directory
            .load(&paths.target, MAX_SNAPSHOT_BYTES)?
            .as_ref()
            .map(|file| &file.stamp)
            != expected_stamp.as_ref()
        {
            return Err(StorageError::Conflict);
        }
        if expected.is_some() {
            self.directory
                .rename(&paths.new, &paths.target)
                .map_err(uncertain)?;
        } else {
            // Unlike rename, link is create-only even against a non-cooperating creator.
            self.directory
                .link(&paths.new, &paths.target)
                .map_err(|error| {
                    if error.kind() == io::ErrorKind::AlreadyExists {
                        StorageError::Conflict
                    } else {
                        uncertain(error)
                    }
                })?;
        }
        hook(Stage::Published).map_err(uncertain)?;
        self.directory.sync().map_err(uncertain)?;
        hook(Stage::DirectorySynced).map_err(uncertain)?;
        let published = self
            .directory
            .load(&paths.target, MAX_SNAPSHOT_BYTES)
            .map_err(uncertain)?
            .ok_or(StorageError::CommitUncertain)?;
        if published.stamp.hash != intent.new {
            return Err(StorageError::CommitUncertain);
        }
        self.cleanup(&paths).map_err(uncertain)?;
        hook(Stage::Cleaned).map_err(uncertain)?;
        // Removing the create-only hard link changes ctime; observe after cleanup.
        let final_file = self
            .directory
            .load(&paths.target, MAX_SNAPSHOT_BYTES)
            .map_err(uncertain)?
            .ok_or(StorageError::CommitUncertain)?;
        if final_file.stamp.hash != intent.new {
            return Err(StorageError::CommitUncertain);
        }
        self.remember(name, final_file.stamp).map_err(uncertain)
    }

    /// Explicit reconciliation. Unknown external content is never overwritten automatically.
    pub fn recover(&self, name: &str) -> Result<Recovery, StorageError> {
        let paths = self.directory.paths(name)?;
        let _lock = self.directory.lock(&paths.lock)?;
        let Some(journal) = self.directory.load(&paths.intent, JOURNAL_BYTES)? else {
            let dirty = [
                &paths.new,
                &paths.backup_new,
                &paths.intent_new,
                &paths.restore,
            ]
            .iter()
            .try_fold(false, |dirty, path| {
                Ok::<_, StorageError>(dirty || self.directory.exists(path)?)
            })?;
            self.cleanup(&paths)?;
            return Ok(if dirty {
                Recovery::Aborted
            } else {
                Recovery::Clean
            });
        };
        let intent = Intent::decode(&journal.bytes)?;
        if intent.scope != paths.scope {
            return Err(StorageError::Conflict);
        }
        let current = self.directory.load(&paths.target, MAX_SNAPSHOT_BYTES)?;
        let hash = current.as_ref().map(|file| file.stamp.hash);
        let result = if hash == Some(intent.new) {
            Recovery::Published
        } else if hash == intent.old {
            Recovery::Aborted
        } else if current.is_none() && intent.old.is_some() {
            let backup = self
                .directory
                .load(&paths.backup, MAX_SNAPSHOT_BYTES)?
                .ok_or(StorageError::RecoveryRequired)?;
            if Some(backup.stamp.hash) != intent.old {
                return Err(StorageError::RecoveryRequired);
            }
            self.directory.remove(&paths.restore)?;
            self.directory.write_synced(&paths.restore, &backup.bytes)?;
            self.directory
                .link(&paths.restore, &paths.target)
                .map_err(|error| {
                    if error.kind() == io::ErrorKind::AlreadyExists {
                        StorageError::Conflict
                    } else {
                        unavailable(error)
                    }
                })?;
            self.directory.sync()?;
            Recovery::RestoredBackup
        } else {
            return Err(StorageError::Conflict);
        };
        self.cleanup(&paths)?;
        Ok(result)
    }

    /// Retire one exact observed envelope; preserve encrypted bytes in an
    /// immutable archive. This is NOT deletion of a selected user database.
    #[cfg(feature = "recovery-store")]
    pub(crate) fn retire_matching(&self, name: &str, hash: Hash) -> Result<(), StorageError> {
        let paths = self.directory.paths(name)?;
        let _lock = self.directory.lock(&paths.lock)?;
        for pending in [
            &paths.intent,
            &paths.new,
            &paths.backup_new,
            &paths.intent_new,
            &paths.restore,
        ] {
            if self.directory.exists(pending)? {
                return Err(StorageError::RecoveryRequired);
            }
        }
        let archive = self.directory.retirement_location(&paths, hash)?;
        let current = self
            .directory
            .load(&paths.target, MAX_SNAPSHOT_BYTES)?
            .map(|file| file.stamp);
        let archived = self
            .directory
            .load(&archive, MAX_SNAPSHOT_BYTES)?
            .map(|file| file.stamp);
        if current.as_ref().is_some_and(|file| file.hash != hash)
            || archived.as_ref().is_some_and(|file| file.hash != hash)
        {
            return Err(StorageError::Conflict);
        }
        let Some(current) = current else {
            if archived.is_none() {
                return Err(StorageError::NotFound);
            }
            // Retry after an unlink whose directory sync result was lost.
            return self.directory.sync();
        };
        if archived.is_none() {
            // link is create-only. A crash before unlink retains the active
            // draft; a crash after unlink retains the already-synced archive.
            self.directory
                .link(&paths.target, &archive)
                .map_err(|error| self.directory.failed_io(error))?;
        }
        self.directory.sync()?;
        let preserved = self
            .directory
            .load(&archive, MAX_SNAPSHOT_BYTES)?
            .map(|file| file.stamp)
            .ok_or(StorageError::RecoveryRequired)?;
        let checked = self
            .directory
            .load(&paths.target, MAX_SNAPSHOT_BYTES)?
            .map(|file| file.stamp)
            .ok_or(StorageError::Conflict)?;
        // Creating a hard link changes ctime, so compare identity and content.
        if preserved.hash != hash
            || checked.hash != hash
            || checked.dev != current.dev
            || checked.inode != current.inode
        {
            return Err(StorageError::Conflict);
        }
        self.directory.remove(&paths.target).map_err(uncertain)?;
        self.directory.sync().map_err(uncertain)?;
        self.observed
            .lock()
            .map_err(|_| StorageError::CommitUncertain)?
            .remove(name);
        Ok(())
    }
}

impl<D: Directory> StorageProvider for Transaction<D> {
    fn capabilities(&self) -> StorageCapabilities {
        StorageCapabilities {
            read_only: false,
            atomic_publish: true,
            create_no_replace: true,
            conditional_replace: ConditionalReplace::CooperatingWriters,
            file_and_directory_sync: true,
            power_loss_durability_verified: false,
        }
    }
    fn read_snapshot(&self, name: &str) -> Result<EncryptedSnapshot, StorageError> {
        let paths = self.directory.paths(name)?;
        let _lock = self.directory.lock(&paths.lock)?;
        if self.directory.exists(&paths.intent)? {
            return Err(StorageError::RecoveryRequired);
        }
        let file = self
            .directory
            .load(&paths.target, MAX_SNAPSHOT_BYTES)?
            .ok_or(StorageError::NotFound)?;
        let version = self.remember(name, file.stamp)?;
        Ok(EncryptedSnapshot {
            bytes: file.bytes,
            version,
        })
    }
    fn commit(
        &self,
        name: &str,
        encrypted: &[u8],
        expected: Option<StorageVersion>,
    ) -> Result<StorageVersion, StorageError> {
        self.commit_with_hook(name, encrypted, expected, |_| Ok(()))
    }
}

pub(crate) struct Paths<P> {
    pub(crate) scope: Option<Hash>,
    pub(crate) target: P,
    pub(crate) new: P,
    pub(crate) backup: P,
    pub(crate) backup_new: P,
    pub(crate) intent: P,
    pub(crate) intent_new: P,
    pub(crate) restore: P,
    pub(crate) lock: P,
}
impl Paths<String> {
    #[cfg(feature = "dev-fixtures")]
    pub(crate) fn names(name: &str) -> Result<Self, StorageError> {
        if name.is_empty()
            || name.len() > 128
            || name.starts_with('.')
            || !name.ends_with(".kdbx")
            || !name
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || b"-_.".contains(&b))
        {
            return Err(StorageError::InvalidLocator);
        }
        Ok(Self {
            scope: None,
            target: name.into(),
            new: format!(".{name}.new"),
            backup: format!(".{name}.bak"),
            backup_new: format!(".{name}.bak-new"),
            intent: format!(".{name}.intent"),
            intent_new: format!(".{name}.intent-new"),
            restore: format!(".{name}.restore"),
            lock: format!(".{name}.lock"),
        })
    }
    #[cfg(feature = "authorized-storage")]
    pub(crate) fn authorized(name: &str) -> Result<Self, StorageError> {
        if name.is_empty()
            || name.len() > 255
            || name.starts_with('.')
            || name.as_bytes().iter().any(|b| *b == 0 || *b == b'/')
        {
            return Err(StorageError::InvalidLocator);
        }
        let scope: Hash = Sha256::digest(name.as_bytes()).into();
        let key: String = scope.iter().map(|b| format!("{b:02x}")).collect();
        Ok(Self {
            scope: Some(scope),
            target: name.into(),
            // One directory-wide namespace avoids distinct locks/journals for
            // spelling aliases on case/normalization-insensitive volumes.
            new: ".keeplune-transaction.new".into(),
            backup: format!(".keeplune-backup-{key}.kdbx"),
            backup_new: ".keeplune-transaction.backup-new".into(),
            intent: ".keeplune-transaction.intent".into(),
            intent_new: ".keeplune-transaction.intent-new".into(),
            restore: ".keeplune-transaction.restore".into(),
            lock: ".keeplune-transaction.lock".into(),
        })
    }
}
#[cfg(feature = "dev-fixtures")]
impl<P> Paths<P> {
    pub(crate) fn map<Q>(self, mut convert: impl FnMut(P) -> Q) -> Paths<Q> {
        Paths {
            scope: self.scope,
            target: convert(self.target),
            new: convert(self.new),
            backup: convert(self.backup),
            backup_new: convert(self.backup_new),
            intent: convert(self.intent),
            intent_new: convert(self.intent_new),
            restore: convert(self.restore),
            lock: convert(self.lock),
        }
    }
}
pub(crate) fn unavailable(_: impl std::fmt::Debug) -> StorageError {
    StorageError::Unavailable
}
pub(crate) fn uncertain(_: impl std::fmt::Debug) -> StorageError {
    StorageError::CommitUncertain
}
