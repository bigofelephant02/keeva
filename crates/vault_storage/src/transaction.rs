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
pub(crate) const JOURNAL_BYTES: usize = 161;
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
    #[cfg(windows)]
    pub(crate) file_id: [u8; 16],
    pub(crate) len: u64,
    pub(crate) modified: (i64, i64),
    pub(crate) changed: (i64, i64),
}

#[cfg(all(windows, feature = "windows-transaction"))]
impl Stamp {
    fn file_identity(&self) -> [u8; 24] {
        let mut bytes = [0; 24];
        bytes[..8].copy_from_slice(&self.dev.to_le_bytes());
        bytes[8..].copy_from_slice(&self.file_id);
        bytes
    }
}

pub(crate) struct Loaded {
    pub(crate) bytes: Vec<u8>,
    pub(crate) stamp: Stamp,
}

struct Intent {
    scope: Option<Hash>,
    old: Option<Hash>,
    new: Hash,
    old_file_identity: Option<[u8; 24]>,
}

impl Intent {
    fn encode(&self) -> Vec<u8> {
        let mut bytes = if self.old_file_identity.is_some() {
            b"KLSTORE3".to_vec()
        } else if self.scope.is_some() {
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
        if let Some(identity) = self.old_file_identity {
            bytes.extend_from_slice(&identity);
        }
        let hash = Sha256::digest(&bytes);
        bytes.extend_from_slice(&hash);
        bytes
    }
    fn decode(bytes: &[u8]) -> Result<Self, StorageError> {
        let scope = match (bytes.len(), bytes.get(..8)) {
            (105, Some(b"KLSTORE1")) => None,
            (137, Some(b"KLSTORE2")) | (161, Some(b"KLSTORE3")) => Some(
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
        if bytes[offset] == 0 && (old != [0; 32] || bytes.len() == 161) {
            return Err(StorageError::RecoveryRequired);
        }
        Ok(Self {
            scope,
            old: (bytes[offset] == 1).then_some(old),
            new: bytes[offset + 33..offset + 65]
                .try_into()
                .map_err(|_| StorageError::RecoveryRequired)?,
            old_file_identity: if bytes.len() == 161 {
                Some(
                    bytes[105..129]
                        .try_into()
                        .map_err(|_| StorageError::RecoveryRequired)?,
                )
            } else {
                None
            },
        })
    }
}

#[cfg(all(windows, feature = "windows-transaction"))]
pub(crate) fn windows_intent_matches(bytes: &[u8], scope: Option<Hash>) -> bool {
    Intent::decode(bytes).is_ok_and(|intent| intent.scope == scope)
}

pub(crate) type ObservationBook = Mutex<BTreeMap<String, (StorageVersion, Stamp)>>;

pub(crate) trait Directory: Send + Sync {
    type Location;
    fn conditional_replace(&self) -> ConditionalReplace {
        ConditionalReplace::CooperatingWriters
    }
    fn paths(&self, name: &str) -> Result<Paths<Self::Location>, StorageError>;
    fn exists(&self, path: &Self::Location) -> Result<bool, StorageError>;
    fn load(&self, path: &Self::Location, maximum: usize) -> Result<Option<Loaded>, StorageError>;
    fn create_new(&self, path: &Self::Location) -> Result<File, StorageError>;
    fn lock(&self, path: &Self::Location) -> Result<File, StorageError>;
    fn rename(&self, from: &Self::Location, to: &Self::Location) -> io::Result<()>;
    fn replace_observed(
        &self,
        from: &Self::Location,
        to: &Self::Location,
        _observed: &Stamp,
        _candidate: Hash,
    ) -> Result<(), StorageError> {
        self.rename(from, to).map_err(uncertain)
    }
    fn link(&self, from: &Self::Location, to: &Self::Location) -> io::Result<()>;
    /// Publish without replacement. May consume the staged source; cleanup is idempotent.
    fn publish_new(&self, from: &Self::Location, to: &Self::Location) -> io::Result<()> {
        self.link(from, to)
    }
    #[cfg(all(windows, feature = "windows-transaction"))]
    fn restore_observed(
        &self,
        _from: &Self::Location,
        _to: &Self::Location,
        _observed: &Stamp,
    ) -> Result<(), StorageError> {
        Err(StorageError::Unavailable)
    }
    fn remove(&self, path: &Self::Location) -> Result<(), StorageError>;
    fn sync(&self) -> Result<(), StorageError>;
    #[cfg(all(unix, feature = "recovery-store"))]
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
    #[cfg(all(unix, feature = "dev-fixtures"))]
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

    #[cfg(unix)]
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
    #[cfg(any(
        all(
            unix,
            any(test, feature = "dev-fixtures", feature = "acceptance-probe")
        ),
        all(windows, feature = "windows-transaction-probe")
    ))]
    pub fn commit_with_hook(
        &self,
        name: &str,
        bytes: &[u8],
        expected: Option<StorageVersion>,
        hook: impl FnMut(Stage) -> io::Result<()>,
    ) -> Result<StorageVersion, StorageError> {
        self.commit_receipt_with_hook(name, bytes, expected, hook)
            .map(|receipt| receipt.version)
    }

    pub(crate) fn commit_receipt(
        &self,
        name: &str,
        bytes: &[u8],
        expected: Option<StorageVersion>,
    ) -> Result<EncryptedSnapshot, StorageError> {
        self.commit_receipt_with_hook(name, bytes, expected, |_| Ok(()))
    }

    fn commit_receipt_with_hook(
        &self,
        name: &str,
        bytes: &[u8],
        expected: Option<StorageVersion>,
        mut hook: impl FnMut(Stage) -> io::Result<()>,
    ) -> Result<EncryptedSnapshot, StorageError> {
        #[cfg(all(unix, feature = "acceptance-probe"))]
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
                    eprintln!("[save-conflict] stage=storage reason=observation-version-mismatch");
                    return Err(StorageError::Conflict);
                }
                Some(stamp.clone())
            }
            None => None,
        };
        if current.as_ref().map(|file| &file.stamp) != expected_stamp.as_ref() {
            eprintln!("[save-conflict] stage=storage reason=file-stamp-changed");
            return Err(if expected_stamp.is_some() {
                StorageError::ExternalModification
            } else {
                StorageError::Conflict
            });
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
        drop(pending);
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
            #[cfg(all(windows, feature = "windows-transaction"))]
            old_file_identity: expected_stamp.as_ref().map(Stamp::file_identity),
            #[cfg(not(all(windows, feature = "windows-transaction")))]
            old_file_identity: None,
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
            return Err(if expected_stamp.is_some() {
                StorageError::ExternalModification
            } else {
                StorageError::Conflict
            });
        }
        if let Some(stamp) = &expected_stamp {
            self.directory
                .replace_observed(&paths.new, &paths.target, stamp, intent.new)?;
        } else {
            // Create-only publication also excludes non-cooperating creators.
            self.directory
                .publish_new(&paths.new, &paths.target)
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
        let version = self.remember(name, final_file.stamp).map_err(uncertain)?;
        Ok(EncryptedSnapshot {
            bytes: final_file.bytes,
            version,
        })
    }

    /// Explicit reconciliation. Unknown external content is never overwritten automatically.
    pub fn recover(&self, name: &str) -> Result<Recovery, StorageError> {
        self.recover_inner(name, None)
    }

    /// Clear an intent only after confirming that its candidate is already at
    /// the target. Retirement never publishes or restores the selected file.
    #[cfg(all(unix, feature = "authorized-storage"))]
    pub(crate) fn settle_published(&self, name: &str, expected: &[u8]) -> Result<(), StorageError> {
        let paths = self.directory.paths(name)?;
        let _lock = self.directory.lock(&paths.lock)?;
        let current = self.directory.load(&paths.target, MAX_SNAPSHOT_BYTES)?
            .filter(|file| file.bytes.as_slice() == expected)
            .ok_or(StorageError::ExternalModification)?;
        let Some(journal) = self.directory.load(&paths.intent, JOURNAL_BYTES)? else {
            return Ok(());
        };
        let intent = Intent::decode(&journal.bytes)?;
        if intent.scope != paths.scope || intent.new != current.stamp.hash {
            return Err(StorageError::Conflict);
        }
        self.cleanup(&paths)
    }

    /// Reconcile scratch files for an authenticated, still-present original.
    /// The storage observation also fences replacements with identical bytes.
    #[cfg(any(
        all(unix, feature = "authorized-storage"),
        all(windows, feature = "windows-transaction")
    ))]
    pub(crate) fn settle_observed(
        &self,
        name: &str,
        version: StorageVersion,
    ) -> Result<(), StorageError> {
        let paths = self.directory.paths(name)?;
        let _lock = self.directory.lock(&paths.lock)?;
        let current = self
            .directory
            .load(&paths.target, MAX_SNAPSHOT_BYTES)?
            .ok_or(StorageError::ExternalModification)?;
        if !self
            .observed
            .lock()
            .map_err(|_| StorageError::Unavailable)?
            .get(name)
            .is_some_and(|(known, stamp)| *known == version && *stamp == current.stamp)
        {
            return Err(StorageError::ExternalModification);
        }
        for path in [&paths.intent, &paths.intent_new] {
            if let Some(journal) = self.directory.load(path, JOURNAL_BYTES)? {
                let intent = Intent::decode(&journal.bytes)?;
                if intent.scope != paths.scope
                    || (intent.old != Some(current.stamp.hash) && intent.new != current.stamp.hash)
                {
                    return Err(StorageError::Conflict);
                }
            }
        }
        self.cleanup(&paths)
    }

    /// Repair just the name displaced by an interrupted Win32 publication.
    /// Keep the intent for the ordinary authenticated recovery to reconcile.
    #[cfg(all(windows, feature = "windows-transaction"))]
    pub(crate) fn restore_displaced_name(&self, name: &str) -> Result<(), StorageError> {
        let paths = self.directory.paths(name)?;
        if !self.directory.exists(&paths.intent)? {
            return Err(StorageError::NotFound);
        }
        let _lock = self.directory.lock(&paths.lock)?;
        if self.directory.exists(&paths.target)? {
            return Ok(());
        }
        let journal = self
            .directory
            .load(&paths.intent, JOURNAL_BYTES)?
            .ok_or(StorageError::RecoveryRequired)?;
        let intent = Intent::decode(&journal.bytes)?;
        if intent.scope != paths.scope {
            return Err(StorageError::Conflict);
        }
        let old = intent.old.ok_or(StorageError::NotFound)?;
        let identity = intent
            .old_file_identity
            .ok_or(StorageError::RecoveryRequired)?;
        let candidate = self
            .directory
            .load(&paths.new, MAX_SNAPSHOT_BYTES)?
            .map(|file| file.stamp)
            .ok_or(StorageError::RecoveryRequired)?;
        if candidate.hash != intent.new {
            return Err(StorageError::Conflict);
        }
        let displaced = self
            .directory
            .load(&paths.restore, MAX_SNAPSHOT_BYTES)?
            .map(|file| file.stamp)
            .ok_or(StorageError::RecoveryRequired)?;
        // The intent is durable before the first rename. Only the exact old
        // file at the displacement name proves that publication passed it.
        if displaced.file_identity() != identity || displaced.hash != old {
            return Err(StorageError::Conflict);
        }
        let backup = self
            .directory
            .load(&paths.backup, MAX_SNAPSHOT_BYTES)?
            .ok_or(StorageError::RecoveryRequired)?;
        if backup.stamp.hash != old {
            return Err(StorageError::Conflict);
        }
        self.directory
            .restore_observed(&paths.restore, &paths.target, &displaced)?;
        self.directory.sync().map_err(uncertain)
    }
    /// Reconcile only this create-only candidate. Validate before cleanup or
    /// namespace recovery; a foreign replace transaction must remain untouched.
    #[cfg(all(unix, feature = "authorized-storage"))]
    pub fn recover_create_only(
        &self,
        name: &str,
        candidate: &[u8],
    ) -> Result<Recovery, StorageError> {
        if candidate.is_empty() || candidate.len() > MAX_SNAPSHOT_BYTES {
            return Err(StorageError::ResourceLimit);
        }
        self.recover_inner(name, Some(candidate))
    }
    fn recover_inner(
        &self,
        name: &str,
        candidate: Option<&[u8]>,
    ) -> Result<Recovery, StorageError> {
        let paths = self.directory.paths(name)?;
        let _lock = self.directory.lock(&paths.lock)?;
        let journal = self.directory.load(&paths.intent, JOURNAL_BYTES)?;
        if let Some(candidate) = candidate {
            let expected: Hash = Sha256::digest(candidate).into();
            let pending_intent = self.directory.load(&paths.intent_new, JOURNAL_BYTES)?;
            for encoded in [journal.as_ref(), pending_intent.as_ref()]
                .into_iter()
                .flatten()
            {
                let intent = Intent::decode(&encoded.bytes)?;
                if intent.scope != paths.scope || intent.old.is_some() || intent.new != expected {
                    return Err(StorageError::Conflict);
                }
            }
            // These files belong to replace/restore, never create-only copies.
            for foreign in [&paths.backup_new, &paths.restore] {
                if self.directory.exists(foreign)? {
                    return Err(StorageError::Conflict);
                }
            }
            for location in [&paths.new, &paths.target] {
                if let Some(observed) = self.directory.load(location, MAX_SNAPSHOT_BYTES)?
                    && observed.bytes.as_slice() != candidate
                {
                    return Err(StorageError::Conflict);
                }
            }
        }
        let Some(journal) = journal else {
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
                .publish_new(&paths.restore, &paths.target)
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
    #[cfg(all(unix, feature = "recovery-store"))]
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
        vault_application::recovery_retirement::archive_recovery_record(
            hash,
            || {
                self.directory.load(&paths.target, MAX_SNAPSHOT_BYTES).map(|file| {
                    // Linking changes ctime, but not this identity or the content hash.
                    file.map(|file| (file.stamp.hash, (file.stamp.dev, file.stamp.inode)))
                })
            },
            || {
                self.directory.load(&archive, MAX_SNAPSHOT_BYTES)
                    .map(|file| file.map(|file| (file.stamp.hash, ())))
            },
            || self.directory.link(&paths.target, &archive).map_err(|error| {
                if error.kind() == io::ErrorKind::AlreadyExists {
                    StorageError::Conflict
                } else {
                    self.directory.failed_io(error)
                }
            }),
            || self.directory.sync(),
            || self.directory.remove(&paths.target),
        )?;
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
            conditional_replace: self.directory.conditional_replace(),
            file_and_directory_sync: true,
            power_loss_durability_verified: false,
        }
    }
    fn read_snapshot(&self, name: &str) -> Result<EncryptedSnapshot, StorageError> {
        self.read_snapshot_checked(name, false, |_, _| Ok(()))
    }
    fn commit(
        &self,
        name: &str,
        encrypted: &[u8],
        expected: Option<StorageVersion>,
    ) -> Result<StorageVersion, StorageError> {
        self.commit_receipt(name, encrypted, expected)
            .map(|receipt| receipt.version)
    }
}

impl<D: Directory> Transaction<D> {
    pub(crate) fn read_snapshot_checked(
        &self,
        name: &str,
        allow_pending_intent: bool,
        check: impl FnOnce(&D::Location, &Stamp) -> Result<(), StorageError>,
    ) -> Result<EncryptedSnapshot, StorageError> {
        let paths = self.directory.paths(name)?;
        let _lock = self.directory.lock(&paths.lock)?;
        if !allow_pending_intent && self.directory.exists(&paths.intent)? {
            return Err(StorageError::RecoveryRequired);
        }
        let file = self
            .directory
            .load(&paths.target, MAX_SNAPSHOT_BYTES)?
            .ok_or(StorageError::NotFound)?;
        check(&paths.target, &file.stamp)?;
        let version = self.remember(name, file.stamp)?;
        Ok(EncryptedSnapshot {
            bytes: file.bytes,
            version,
        })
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
    #[cfg(all(unix, feature = "dev-fixtures"))]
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
    #[cfg(all(windows, feature = "windows-transaction"))]
    pub(crate) fn windows(name: &str) -> Result<Self, StorageError> {
        let mut paths = Self::authorized(name)?;
        let key: String = paths
            .scope
            .unwrap()
            .iter()
            .map(|byte| format!("{byte:02x}"))
            .collect();
        let prefix = format!(".keeplune-transaction-{key}");
        paths.new = format!("{prefix}.new");
        paths.backup_new = format!("{prefix}.backup-new");
        paths.intent = format!("{prefix}.intent");
        paths.intent_new = format!("{prefix}.intent-new");
        paths.restore = format!("{prefix}.restore");
        // Keep the same directory lock for legacy/raw file aliases.
        Ok(paths)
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
#[cfg(any(
    feature = "dev-fixtures",
    all(windows, feature = "windows-transaction")
))]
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

#[cfg(all(test, unix, feature = "authorized-storage"))]
mod create_only_recovery_tests {
    use super::*;
    use crate::authorized::{AuthorizedFileState, NamespaceFence, NamespaceMutation};
    use std::{fs, os::fd::AsFd};
    struct Fence;
    impl NamespaceFence for Fence {
        fn check(&self) -> io::Result<()> {
            Ok(())
        }
        fn publish(&self, m: NamespaceMutation<'_>) -> io::Result<()> {
            m.execute()
        }
    }
    fn snapshot(dir: &std::path::Path) -> BTreeMap<String, Vec<u8>> {
        fs::read_dir(dir)
            .unwrap()
            .map(|e| {
                let p = e.unwrap().path();
                (
                    p.file_name().unwrap().to_str().unwrap().to_owned(),
                    fs::read(p).unwrap(),
                )
            })
            .collect()
    }
    const NAME: &str = "synthetic-copy.kdbx";
    const NEW: &[u8] = b"synthetic exact encrypted candidate";
    #[test]
    fn create_only_recovery_rejects_foreign_replace_or_candidate_without_touching_files() {
        for kind in ["replace", "other", "wrong-stage", "malformed", "orphan"] {
            let dir = tempfile::tempdir().unwrap();
            let paths = Paths::authorized(NAME).unwrap();
            let mut intent = Intent {
                scope: paths.scope,
                old: None,
                new: Sha256::digest(NEW).into(),
                old_file_identity: None,
            };
            if kind == "replace" {
                intent.old = Some(Sha256::digest(b"old protected bytes").into());
                fs::write(dir.path().join(&paths.backup), b"old protected bytes").unwrap();
            }
            if kind == "other" || kind == "orphan" {
                intent.new = Sha256::digest(b"other candidate").into();
            }
            let journal = if kind == "malformed" {
                b"not an intent".to_vec()
            } else {
                intent.encode()
            };
            fs::write(
                dir.path().join(if kind == "orphan" {
                    &paths.intent_new
                } else {
                    &paths.intent
                }),
                journal,
            )
            .unwrap();
            fs::write(
                dir.path().join(&paths.new),
                if kind == "wrong-stage" {
                    b"different stage".as_slice()
                } else {
                    NEW
                },
            )
            .unwrap();
            fs::write(dir.path().join(&paths.lock), b"").unwrap();
            let before = snapshot(dir.path());
            let file = File::open(dir.path()).unwrap();
            let state = AuthorizedFileState::new(file.as_fd(), NAME, &Fence).unwrap();
            let provider = state.bind(file.as_fd(), &Fence).unwrap();
            assert!(provider.recover_create_only(NAME, NEW).is_err(), "{kind}");
            assert_eq!(snapshot(dir.path()), before, "{kind}");
            assert!(!dir.path().join(NAME).exists());
        }
    }
    #[test]
    fn create_only_recovery_own_missing_target_only_aborts_staging_never_creates() {
        let dir = tempfile::tempdir().unwrap();
        let paths = Paths::authorized(NAME).unwrap();
        let intent = Intent {
            scope: paths.scope,
            old: None,
            new: Sha256::digest(NEW).into(),
            old_file_identity: None,
        };
        fs::write(dir.path().join(&paths.intent), intent.encode()).unwrap();
        fs::write(dir.path().join(&paths.new), NEW).unwrap();
        let file = File::open(dir.path()).unwrap();
        let state = AuthorizedFileState::new(file.as_fd(), NAME, &Fence).unwrap();
        let provider = state.bind(file.as_fd(), &Fence).unwrap();
        assert_eq!(
            provider.recover_create_only(NAME, NEW),
            Ok(Recovery::Aborted)
        );
        assert!(!dir.path().join(NAME).exists());
        assert!(!dir.path().join(&paths.new).exists());
        assert!(!dir.path().join(&paths.intent).exists());
    }
    #[test]
    fn create_only_recovery_own_orphan_intent_cleans_without_creating_target() {
        let dir = tempfile::tempdir().unwrap();
        let paths = Paths::authorized(NAME).unwrap();
        let intent = Intent {
            scope: paths.scope,
            old: None,
            new: Sha256::digest(NEW).into(),
            old_file_identity: None,
        };
        fs::write(dir.path().join(&paths.intent_new), intent.encode()).unwrap();
        fs::write(dir.path().join(&paths.new), NEW).unwrap();
        let file = File::open(dir.path()).unwrap();
        let state = AuthorizedFileState::new(file.as_fd(), NAME, &Fence).unwrap();
        let provider = state.bind(file.as_fd(), &Fence).unwrap();
        assert_eq!(
            provider.recover_create_only(NAME, NEW),
            Ok(Recovery::Aborted)
        );
        assert!(!dir.path().join(NAME).exists());
        assert!(!dir.path().join(&paths.intent_new).exists());
        assert!(!dir.path().join(&paths.new).exists());
    }
    #[test]
    fn create_only_recovery_own_published_target_checks_exact_bytes() {
        let dir = tempfile::tempdir().unwrap();
        let paths = Paths::authorized(NAME).unwrap();
        let intent = Intent {
            scope: paths.scope,
            old: None,
            new: Sha256::digest(NEW).into(),
            old_file_identity: None,
        };
        fs::write(dir.path().join(&paths.intent), intent.encode()).unwrap();
        fs::write(dir.path().join(NAME), NEW).unwrap();
        let file = File::open(dir.path()).unwrap();
        let state = AuthorizedFileState::new(file.as_fd(), NAME, &Fence).unwrap();
        let provider = state.bind(file.as_fd(), &Fence).unwrap();
        assert_eq!(
            provider.recover_create_only(NAME, NEW),
            Ok(Recovery::Published)
        );
        assert_eq!(fs::read(dir.path().join(NAME)).unwrap(), NEW);
        assert!(!dir.path().join(&paths.intent).exists());
        assert_eq!(
            provider.recover_create_only(NAME, b"foreign"),
            Err(StorageError::Conflict)
        );
        assert_eq!(fs::read(dir.path().join(NAME)).unwrap(), NEW);
    }
}
