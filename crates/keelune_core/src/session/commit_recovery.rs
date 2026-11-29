//! Persist the evidence needed to reconcile a conditionally published save.
use std::{
    fs::{self, File, OpenOptions, TryLockError},
    io::{self, Read, Write},
    path::{Path, PathBuf},
};

use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

use super::{FileIdentity, save::FileVersion};

pub(super) mod staging;

const LOCK_NAME: &str = "commit-recovery.lock";
const MAX_ID_BYTES: usize = 1024;
const MAX_REFERENCE_BYTES: usize = 16 * 1024;
const MAX_RECORD_BYTES: usize = 256 * 1024;

#[derive(Serialize, Deserialize)]
#[serde(remote = "FileIdentity", deny_unknown_fields)]
struct DiskIdentity {
    scope: String,
    value: String,
}

#[derive(Serialize, Deserialize)]
#[serde(remote = "FileVersion", deny_unknown_fields)]
struct DiskFileVersion {
    #[serde(with = "DiskIdentity")]
    identity: FileIdentity,
    digest: [u8; 32],
}

#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub(super) struct Record {
    pub library: String,
    pub location_reference: String,
    #[serde(with = "DiskFileVersion")]
    pub original: FileVersion,
    pub staged_reference: String,
    #[serde(with = "DiskFileVersion")]
    pub staged: FileVersion,
    #[serde(default)]
    pub changes_credentials: bool,
    #[serde(default)]
    pub discarding: bool,
}

#[derive(Debug, PartialEq, Eq)]
pub(super) enum Decision {
    Finish,
    RetryConditionally,
    StopConflict,
    WaitForReadableSource,
    StageUnavailable,
}

impl Record {
    pub(super) fn reconcile(
        &self,
        target: Option<&FileVersion>,
        stage: Option<&FileVersion>,
    ) -> Decision {
        if self.discarding {
            return Decision::StageUnavailable;
        }
        let Some(target) = target else {
            return Decision::WaitForReadableSource;
        };
        if target == &self.staged {
            return Decision::Finish;
        }
        if target != &self.original {
            return Decision::StopConflict;
        }
        if stage == Some(&self.staged) {
            Decision::RetryConditionally
        } else {
            Decision::StageUnavailable
        }
    }

    fn validate(&self) -> Result<(), Error> {
        for value in [
            &self.library,
            &self.original.identity.scope,
            &self.original.identity.value,
            &self.staged.identity.scope,
            &self.staged.identity.value,
        ] {
            bounded(value, MAX_ID_BYTES)?;
        }
        for reference in [&self.location_reference, &self.staged_reference] {
            bounded(reference, MAX_REFERENCE_BYTES)?;
        }
        if self.original.identity == self.staged.identity {
            return Err(Error::Invalid);
        }
        Ok(())
    }
}

#[derive(Debug, PartialEq, Eq)]
pub(super) enum Error {
    Invalid,
    Limit,
    Corrupt,
    Busy,
    Conflict,
    Io(io::ErrorKind),
    /// The record may already have been installed or removed.
    Durability(io::ErrorKind),
}

impl From<io::Error> for Error {
    fn from(error: io::Error) -> Self {
        Self::Io(error.kind())
    }
}

/// The directory belongs to the application. Every process must use its same
/// lock file. This lock covers record persistence only. The platform still
/// checks the source at publication against writers outside the application.
pub(super) struct Store {
    directory: PathBuf,
}

impl Store {
    pub(super) fn new(directory: PathBuf) -> Self {
        Self { directory }
    }

    pub(super) fn get(&self, library: &str) -> Result<Option<Record>, Error> {
        let path = self.path(library)?;
        let Some(_lock) = self.lock()? else {
            return Ok(None);
        };
        read_record(&path, library)
    }

    #[cfg(test)]
    pub(super) fn remember(&self, record: &Record) -> Result<(), Error> {
        record.validate()?;
        let path = self.path(&record.library)?;
        let bytes = serde_json::to_vec(record).map_err(|_| Error::Invalid)?;
        if bytes.len() > MAX_RECORD_BYTES {
            return Err(Error::Limit);
        }
        ensure_directory(&self.directory)?;
        let _lock = self.lock()?.ok_or(Error::Io(io::ErrorKind::NotFound))?;
        let directory = open_directory(&self.directory)?;
        match read_record(&path, &record.library)? {
            Some(existing) if existing != *record => return Err(Error::Conflict),
            Some(_) => return sync_edit(&directory),
            None => {}
        }
        Self::install(&path, &bytes, &directory)
    }

    pub(super) fn clear(&self, record: &Record) -> Result<(), Error> {
        record.validate()?;
        let path = self.path(&record.library)?;
        let Some(_lock) = self.lock()? else {
            return Ok(());
        };
        let directory = open_directory(&self.directory)?;
        if let Some(existing) = read_record(&path, &record.library)? {
            if existing != *record {
                return Err(Error::Conflict);
            }
            // The current file reference was written into this directory first.
            sync_edit(&directory)?;
            fs::remove_file(&path)?;
        }
        // An absent record could be the result of a prior unlink whose
        // directory sync failed. Confirm that the absence is durable.
        sync_edit(&directory)
    }

    fn path(&self, library: &str) -> Result<PathBuf, Error> {
        bounded(library, MAX_ID_BYTES)?;
        if self.directory.as_os_str().is_empty() {
            return Err(Error::Invalid);
        }
        let filename = format!(
            "commit-recovery-v1-{}.json",
            hex::encode(Sha256::digest(library))
        );
        Ok(self.directory.join(filename))
    }

    fn lock(&self) -> Result<Option<File>, Error> {
        let path = self.directory.join(LOCK_NAME);
        if let Ok(metadata) = fs::symlink_metadata(&path)
            && !metadata.is_file()
        {
            return Err(Error::Corrupt);
        }
        // Never remove this file. Waiters must all lock the same inode.
        let file = match private_options()
            .read(true)
            .write(true)
            .create(true)
            .truncate(false)
            .open(path)
        {
            Ok(file) => file,
            Err(error) if error.kind() == io::ErrorKind::NotFound => return Ok(None),
            Err(error) => return Err(error.into()),
        };
        file.try_lock().map_err(|error| match error {
            TryLockError::WouldBlock => Error::Busy,
            TryLockError::Error(error) => error.into(),
        })?;
        Ok(Some(file))
    }

    fn install(path: &Path, bytes: &[u8], directory: &File) -> Result<(), Error> {
        let temporary = path.with_extension("tmp");
        match fs::remove_file(&temporary) {
            Ok(()) => {}
            Err(error) if error.kind() == io::ErrorKind::NotFound => {}
            Err(error) => return Err(error.into()),
        }
        let result = (|| {
            let mut file = private_options()
                .write(true)
                .create_new(true)
                .open(&temporary)?;
            file.write_all(bytes)?;
            file.sync_all()?;
            drop(file);
            fs::rename(&temporary, path)?;
            sync_edit(directory)
        })();
        if result.is_err() {
            let _ = fs::remove_file(&temporary);
        }
        result
    }
}

fn bounded(value: &str, limit: usize) -> Result<(), Error> {
    if value.is_empty() {
        return Err(Error::Invalid);
    }
    if value.len() > limit {
        return Err(Error::Limit);
    }
    Ok(())
}

fn read_record(path: &Path, library: &str) -> Result<Option<Record>, Error> {
    let metadata = match fs::symlink_metadata(path) {
        Ok(metadata) => metadata,
        Err(error) if error.kind() == io::ErrorKind::NotFound => return Ok(None),
        Err(error) => return Err(error.into()),
    };
    if !metadata.is_file() || metadata.len() > MAX_RECORD_BYTES as u64 {
        return Err(Error::Corrupt);
    }
    let mut bytes = Vec::new();
    File::open(path)?
        .take(MAX_RECORD_BYTES as u64 + 1)
        .read_to_end(&mut bytes)?;
    if bytes.len() > MAX_RECORD_BYTES {
        return Err(Error::Corrupt);
    }
    let record: Record = serde_json::from_slice(&bytes).map_err(|_| Error::Corrupt)?;
    if record.library != library || record.validate().is_err() {
        return Err(Error::Corrupt);
    }
    Ok(Some(record))
}

fn private_options() -> OpenOptions {
    let mut options = OpenOptions::new();
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    options
}

fn open_directory(path: &Path) -> io::Result<File> {
    #[cfg(unix)]
    {
        let directory = File::open(path)?;
        if !directory.metadata()?.is_dir() {
            return Err(io::ErrorKind::NotADirectory.into());
        }
        Ok(directory)
    }
    #[cfg(not(unix))]
    {
        let _ = path;
        Err(io::ErrorKind::Unsupported.into())
    }
}

fn ensure_directory(path: &Path) -> Result<(), Error> {
    let mut missing = Vec::new();
    let mut current = path;
    while !current.try_exists()? {
        let parent = current
            .parent()
            .filter(|path| !path.as_os_str().is_empty())
            .unwrap_or(Path::new("."));
        missing.push(parent);
        current = parent;
    }
    fs::create_dir_all(path)?;
    for parent in missing.into_iter().rev() {
        open_directory(parent)?.sync_all()?;
    }
    Ok(())
}

fn sync_edit(directory: &File) -> Result<(), Error> {
    directory
        .sync_all()
        .map_err(|error| Error::Durability(error.kind()))
}

#[cfg(test)]
mod tests;
