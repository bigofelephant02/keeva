//! Windows directory primitives for the shared transaction acceptance probe.
use crate::{
    transaction::{Directory, Loaded, Paths, Stamp, Transaction},
    windows_file::{WindowsFile, lock_regular_file, open_directory_for_sync},
};
use sha2::{Digest, Sha256};
use std::{
    fs::{self, File, OpenOptions},
    io,
    os::windows::fs::MetadataExt,
    path::{Path, PathBuf},
};
use vault_application::storage::{
    ConditionalReplace, EncryptedSnapshot, StorageError, StorageProvider, StorageVersion,
};

#[cfg(feature = "windows-transaction-probe")]
pub use crate::transaction::Stage;
pub use crate::{
    transaction::Recovery,
    windows_file::{
        WindowsMetadataDirectory, open_rename_source, rename_noreplace, snapshot_matches,
    },
};

#[derive(PartialEq, Eq)]
pub struct WindowsFileStamp {
    pub volume: u64,
    pub file_id: [u8; 16],
    pub last_write: i64,
    pub change_time: i64,
}

type IdentifyFile = fn(&File) -> Result<WindowsFileStamp, StorageError>;

pub struct NamespaceMutation<'a>(Mutation<'a>);

pub struct WindowsReplacement<'a> {
    pub from: &'a Path,
    pub to: &'a Path,
    pub displaced: &'a Path,
    pub original_hash: [u8; 32],
    pub original_identity: WindowsFileStamp,
    pub candidate_hash: [u8; 32],
}

#[derive(Debug)]
pub struct ReplacementConflict;

impl std::fmt::Display for ReplacementConflict {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        formatter.write_str("replacement target changed")
    }
}

impl std::error::Error for ReplacementConflict {}

enum Mutation<'a> {
    Rename(&'a Path, &'a Path),
    Replace(&'a Path, &'a Path, &'a Path, &'a Stamp, [u8; 32]),
    Link(&'a Path, &'a Path),
    PublishNew(&'a Path, &'a Path),
    Remove(&'a Path),
    Restore(&'a File, &'a Path),
}

impl NamespaceMutation<'_> {
    pub fn is_removal(&self) -> bool {
        matches!(self.0, Mutation::Remove(_))
    }

    pub fn replacement(&self) -> Option<WindowsReplacement<'_>> {
        match self.0 {
            Mutation::Replace(from, to, displaced, stamp, candidate_hash) => {
                Some(WindowsReplacement {
                    from,
                    to,
                    displaced,
                    original_hash: stamp.hash,
                    original_identity: WindowsFileStamp {
                        volume: stamp.dev,
                        file_id: stamp.file_id,
                        last_write: stamp.modified.0,
                        change_time: stamp.changed.0,
                    },
                    candidate_hash,
                })
            }
            _ => None,
        }
    }

    pub fn links_to(&self, target: &Path) -> bool {
        matches!(self.0, Mutation::Link(_, destination) | Mutation::PublishNew(_, destination)
            if destination == target)
    }

    pub fn execute(self) -> io::Result<()> {
        match self.0 {
            Mutation::Rename(from, to) => fs::rename(from, to),
            Mutation::Replace(..) => Err(io::Error::new(
                io::ErrorKind::Unsupported,
                "conditional replacement requires a native publication provider",
            )),
            Mutation::Link(from, to) => fs::hard_link(from, to),
            Mutation::PublishNew(from, to) => rename_noreplace(&open_rename_source(from)?, to),
            Mutation::Remove(path) => fs::remove_file(path),
            Mutation::Restore(file, path) => rename_noreplace(file, path),
        }
    }
}

pub trait WindowsTransaction: StorageProvider {
    fn read_selected_snapshot(
        &self,
        selected_path: &Path,
        selected: &WindowsFileStamp,
        allow_pending_intent: bool,
    ) -> Result<EncryptedSnapshot, StorageError>;
    fn commit_receipt(
        &self,
        name: &str,
        bytes: &[u8],
        expected: Option<StorageVersion>,
    ) -> Result<EncryptedSnapshot, StorageError>;
    fn recover(&self, name: &str) -> Result<Recovery, StorageError>;
    fn settle_observed(&self, name: &str, version: StorageVersion) -> Result<(), StorageError>;
}

#[cfg(feature = "windows-transaction-probe")]
pub trait TransactionProbe: WindowsTransaction {
    fn commit_with_hook(
        &self,
        name: &str,
        bytes: &[u8],
        expected: Option<StorageVersion>,
        hook: &mut dyn FnMut(Stage) -> io::Result<()>,
    ) -> Result<StorageVersion, StorageError>;
}

impl<F> WindowsTransaction for Transaction<WindowsDirectory<F>>
where
    F: Fn(NamespaceMutation<'_>) -> io::Result<()> + Send + Sync,
{
    fn read_selected_snapshot(
        &self,
        selected_path: &Path,
        selected: &WindowsFileStamp,
        allow_pending_intent: bool,
    ) -> Result<EncryptedSnapshot, StorageError> {
        let name = selected_path
            .file_name()
            .and_then(|name| name.to_str())
            .ok_or(StorageError::InvalidLocator)?;
        self.read_snapshot_checked(name, allow_pending_intent, |path, stamp| {
            let resolved = path.canonicalize().map_err(|_| StorageError::Conflict)?;
            if resolved == selected_path
                && stamp.dev == selected.volume
                && stamp.file_id == selected.file_id
                && stamp.modified.0 == selected.last_write
                && stamp.changed.0 == selected.change_time
            {
                Ok(())
            } else {
                Err(StorageError::Conflict)
            }
        })
    }
    fn recover(&self, name: &str) -> Result<Recovery, StorageError> {
        Transaction::recover(self, name)
    }

    fn settle_observed(&self, name: &str, version: StorageVersion) -> Result<(), StorageError> {
        Transaction::settle_observed(self, name, version)
    }

    fn commit_receipt(
        &self,
        name: &str,
        bytes: &[u8],
        expected: Option<StorageVersion>,
    ) -> Result<EncryptedSnapshot, StorageError> {
        Transaction::commit_receipt(self, name, bytes, expected)
    }
}

#[cfg(feature = "windows-transaction-probe")]
#[deny(unconditional_recursion)]
impl<F> TransactionProbe for Transaction<WindowsDirectory<F>>
where
    F: Fn(NamespaceMutation<'_>) -> io::Result<()> + Send + Sync,
{
    fn commit_with_hook(
        &self,
        name: &str,
        bytes: &[u8],
        expected: Option<StorageVersion>,
        hook: &mut dyn FnMut(Stage) -> io::Result<()>,
    ) -> Result<StorageVersion, StorageError> {
        Transaction::commit_with_hook(self, name, bytes, expected, hook)
    }
}

struct WindowsDirectory<F> {
    parent: PathBuf,
    name: String,
    _ancestors: Vec<File>,
    directory: File,
    identify: IdentifyFile,
    publish: F,
}

/// The caller supplies the native file-ID query. The adapter keeps the selected
/// directory and its ancestors open for the lifetime of the transaction.
pub fn open_transaction<'scope>(
    destination: &Path,
    identify: IdentifyFile,
    publish: impl Fn(NamespaceMutation<'_>) -> io::Result<()> + Send + Sync + 'scope,
) -> Result<Box<dyn WindowsTransaction + 'scope>, StorageError> {
    Ok(Box::new(open(destination, identify, publish)?))
}

/// Restore a displaced name with the directory-wide lock and journal proof.
/// The caller supplies the exact path to reopen, not an alternate destination.
#[cfg(feature = "windows-transaction-probe")]
pub fn restore_displaced_name(
    destination: &Path,
    identify: IdentifyFile,
) -> Result<(), StorageError> {
    restore_displaced_name_with(destination, identify, |mutation| mutation.execute())
}

pub fn restore_displaced_name_with(
    destination: &Path,
    identify: IdentifyFile,
    publish: impl Fn(NamespaceMutation<'_>) -> io::Result<()> + Send + Sync,
) -> Result<(), StorageError> {
    let destination_file = WindowsFile { destination };
    let (parent, ancestors) = destination_file.pin_destination()?;
    let name = destination
        .file_name()
        .and_then(|part| part.to_str())
        .ok_or(StorageError::InvalidLocator)?;
    let paths = lookup_paths(parent, name)?;
    fs::symlink_metadata(&paths.intent).map_err(crate::windows_file::read_access_error)?;
    let directory = WindowsDirectory {
        parent: parent.to_owned(),
        name: name.to_owned(),
        _ancestors: ancestors,
        directory: open_directory_for_sync(parent)?,
        identify,
        publish,
    };
    Transaction::with_book(directory, Default::default()).restore_displaced_name(name)
}

fn lookup_paths(parent: &Path, name: &str) -> Result<Paths<PathBuf>, StorageError> {
    let scoped = Paths::windows(name)?.map(|part| parent.join(part));
    if [&scoped.intent, &scoped.intent_new]
        .iter()
        .any(|path| fs::symlink_metadata(path).is_ok_and(|metadata| metadata.is_file()))
    {
        return Ok(scoped);
    }
    let legacy = Paths::authorized(name)?.map(|part| parent.join(part));
    let owns_intent = |path: &Path| {
        (WindowsFile { destination: path })
            .read_bounded(crate::transaction::JOURNAL_BYTES)
            .is_ok_and(|journal| {
                crate::transaction::windows_intent_matches(&journal.bytes, legacy.scope)
            })
    };
    if owns_intent(&legacy.intent) || owns_intent(&legacy.intent_new) {
        return Ok(legacy);
    }
    Ok(scoped)
}

#[cfg(feature = "windows-transaction-probe")]
pub fn windows_transaction_artifact(
    destination: &Path,
    extension: &str,
) -> Result<PathBuf, StorageError> {
    let parent = destination.parent().ok_or(StorageError::InvalidLocator)?;
    let name = destination
        .file_name()
        .and_then(|part| part.to_str())
        .ok_or(StorageError::InvalidLocator)?;
    let paths = Paths::windows(name)?.map(|part| parent.join(part));
    match extension {
        "new" => Ok(paths.new),
        "restore" => Ok(paths.restore),
        "intent" => Ok(paths.intent),
        _ => Err(StorageError::InvalidLocator),
    }
}

#[cfg(feature = "windows-transaction-probe")]
pub fn open_probe<'scope>(
    destination: &Path,
    identify: IdentifyFile,
    publish: impl Fn(NamespaceMutation<'_>) -> io::Result<()> + Send + Sync + 'scope,
) -> Result<Box<dyn TransactionProbe + 'scope>, StorageError> {
    Ok(Box::new(open(destination, identify, publish)?))
}

fn open<F>(
    destination: &Path,
    identify: IdentifyFile,
    publish: F,
) -> Result<Transaction<WindowsDirectory<F>>, StorageError>
where
    F: Fn(NamespaceMutation<'_>) -> io::Result<()> + Send + Sync,
{
    let file = WindowsFile { destination };
    let (parent, ancestors) = file.pin_destination()?;
    let name = destination
        .file_name()
        .and_then(|part| part.to_str())
        .ok_or(StorageError::InvalidLocator)?;
    Paths::authorized(name)?;
    let directory = WindowsDirectory {
        parent: parent.to_owned(),
        name: name.to_owned(),
        _ancestors: ancestors,
        directory: open_directory_for_sync(parent)?,
        identify,
        publish,
    };
    Ok(Transaction::with_book(directory, Default::default()))
}

impl<F> Directory for WindowsDirectory<F>
where
    F: Fn(NamespaceMutation<'_>) -> io::Result<()> + Send + Sync,
{
    type Location = PathBuf;

    fn conditional_replace(&self) -> ConditionalReplace {
        // The formal writer supplies the live publication witness. Win32
        // moves plus a recovery journal do not provide a single atomic CAS.
        ConditionalReplace::Unsupported
    }

    fn paths(&self, name: &str) -> Result<Paths<PathBuf>, StorageError> {
        if name != self.name {
            return Err(StorageError::InvalidLocator);
        }
        lookup_paths(&self.parent, name)
    }

    fn exists(&self, path: &PathBuf) -> Result<bool, StorageError> {
        match fs::symlink_metadata(path) {
            Ok(metadata) if metadata.is_file() && metadata.file_attributes() & 0x400 == 0 => {
                Ok(true)
            }
            Ok(_) => Err(StorageError::Conflict),
            Err(error) if error.kind() == io::ErrorKind::NotFound => Ok(false),
            Err(_) => Err(StorageError::Unavailable),
        }
    }

    fn load(&self, path: &PathBuf, maximum: usize) -> Result<Option<Loaded>, StorageError> {
        let (snapshot, file) = match (WindowsFile { destination: path }).read_guarded(maximum) {
            Ok(loaded) => loaded,
            Err(StorageError::NotFound) => return Ok(None),
            Err(error) => return Err(error),
        };
        let identity = (self.identify)(&file)?;
        Ok(Some(Loaded {
            stamp: Stamp {
                hash: Sha256::digest(&snapshot.bytes).into(),
                dev: identity.volume,
                inode: 0,
                file_id: identity.file_id,
                len: snapshot.bytes.len() as u64,
                modified: (identity.last_write, 0),
                changed: (identity.change_time, 0),
            },
            bytes: snapshot.bytes,
        }))
    }

    fn create_new(&self, path: &PathBuf) -> Result<File, StorageError> {
        OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(path)
            .map_err(|error| {
                if error.kind() == io::ErrorKind::AlreadyExists {
                    StorageError::Conflict
                } else {
                    StorageError::Unavailable
                }
            })
    }

    fn lock(&self, path: &PathBuf) -> Result<File, StorageError> {
        lock_regular_file(path)
    }

    fn rename(&self, from: &PathBuf, to: &PathBuf) -> io::Result<()> {
        (self.publish)(NamespaceMutation(Mutation::Rename(from, to)))
    }

    fn replace_observed(
        &self,
        from: &PathBuf,
        to: &PathBuf,
        observed: &Stamp,
        candidate: [u8; 32],
    ) -> Result<(), StorageError> {
        let displaced = from.with_extension("restore");
        (self.publish)(NamespaceMutation(Mutation::Replace(
            from, to, &displaced, observed, candidate,
        )))
        .map_err(|error| {
            if error
                .get_ref()
                .is_some_and(|cause| cause.is::<ReplacementConflict>())
            {
                StorageError::ExternalModification
            } else {
                StorageError::CommitUncertain
            }
        })
    }

    fn link(&self, from: &PathBuf, to: &PathBuf) -> io::Result<()> {
        (self.publish)(NamespaceMutation(Mutation::Link(from, to)))
    }

    fn publish_new(&self, from: &PathBuf, to: &PathBuf) -> io::Result<()> {
        (self.publish)(NamespaceMutation(Mutation::PublishNew(from, to)))
    }

    fn restore_observed(
        &self,
        from: &PathBuf,
        to: &PathBuf,
        observed: &Stamp,
    ) -> Result<(), StorageError> {
        let file = open_rename_source(from).map_err(|_| StorageError::Conflict)?;
        let identity = (self.identify)(&file)?;
        if identity.volume != observed.dev
            || identity.file_id != observed.file_id
            || identity.last_write != observed.modified.0
            || identity.change_time != observed.changed.0
            || !snapshot_matches(&file, observed.hash).map_err(|_| StorageError::Unavailable)?
        {
            return Err(StorageError::Conflict);
        }
        (self.publish)(NamespaceMutation(Mutation::Restore(&file, to))).map_err(|error| {
            if error.kind() == io::ErrorKind::AlreadyExists {
                StorageError::Conflict
            } else {
                StorageError::CommitUncertain
            }
        })
    }

    fn remove(&self, path: &PathBuf) -> Result<(), StorageError> {
        match (self.publish)(NamespaceMutation(Mutation::Remove(path))) {
            Ok(()) => Ok(()),
            Err(error) if error.kind() == io::ErrorKind::NotFound => Ok(()),
            Err(_) => Err(StorageError::Unavailable),
        }
    }

    fn sync(&self) -> Result<(), StorageError> {
        self.directory
            .sync_all()
            .map_err(|_| StorageError::Unavailable)
    }
}
