//! Shared descriptor IO. No path resolution or descriptor retention.
use crate::transaction::{Directory, Loaded, Paths, Stamp, unavailable};
use rustix::fs::{self, AtFlags, FileType, Mode, OFlags};
use sha2::{Digest, Sha256};
use std::{
    fs::File,
    io::{self, Read},
    os::{fd::BorrowedFd, unix::fs::MetadataExt},
};
use vault_application::storage::StorageError;
/// A sealed, single namespace syscall. Construction stays in the FD adapter.
/// Executing this value cannot hash, sync, stage bytes or call Core.
pub struct NamespaceMutation<'a> {
    directory: BorrowedFd<'a>,
    operation: MutationKind<'a>,
}
enum MutationKind<'a> {
    Rename(&'a str, &'a str),
    Link(&'a str, &'a str),
    #[cfg(target_os = "android")]
    RenameNew(&'a str, &'a str),
    Remove(&'a str),
    #[cfg(feature = "quick-unlock-store")]
    Enrollment {
        operation: EnrollmentNamespace<'a>,
        namespace: Option<&'a dyn crate::quick_unlock::EnrollmentAtomicNamespace>,
        success: &'a std::sync::atomic::AtomicBool,
    },
}
#[cfg(feature = "quick-unlock-store")]
pub(crate) enum EnrollmentNamespace<'a> {
    Rename {
        from: &'a str,
        to: &'a str,
        create_only: bool,
    },
    Remove(&'a str),
}
#[cfg(feature = "quick-unlock-store")]
pub(crate) fn enrollment_namespace<'a>(
    directory: BorrowedFd<'a>,
    operation: EnrollmentNamespace<'a>,
    namespace: Option<&'a dyn crate::quick_unlock::EnrollmentAtomicNamespace>,
    success: &'a std::sync::atomic::AtomicBool,
) -> NamespaceMutation<'a> {
    NamespaceMutation {
        directory,
        operation: MutationKind::Enrollment {
            operation,
            namespace,
            success,
        },
    }
}
#[cfg(feature = "quick-unlock-store")]
fn enrollment_rename_new(
    directory: BorrowedFd<'_>,
    from: &str,
    to: &str,
    create_only: bool,
) -> io::Result<()> {
    #[cfg(any(target_os = "linux", target_os = "android", target_os = "redox"))]
    {
        fs::renameat_with(
            directory,
            from,
            directory,
            to,
            if create_only {
                fs::RenameFlags::NOREPLACE
            } else {
                fs::RenameFlags::EXCHANGE
            },
        )
        .map_err(Into::into)
    }
    #[cfg(not(any(target_os = "linux", target_os = "android", target_os = "redox")))]
    {
        let _ = (directory, from, to, create_only);
        Err(io::Error::from(io::ErrorKind::Unsupported))
    }
}
impl NamespaceMutation<'_> {
    pub fn execute(self) -> io::Result<()> {
        match self.operation {
            MutationKind::Rename(from, to) => {
                fs::renameat(self.directory, from, self.directory, to)
            }
            MutationKind::Link(from, to) => {
                fs::linkat(self.directory, from, self.directory, to, AtFlags::empty())
            }
            #[cfg(target_os = "android")]
            MutationKind::RenameNew(from, to) => fs::renameat_with(
                self.directory,
                from,
                self.directory,
                to,
                fs::RenameFlags::NOREPLACE,
            ),
            MutationKind::Remove(name) => fs::unlinkat(self.directory, name, AtFlags::empty()),
            #[cfg(feature = "quick-unlock-store")]
            MutationKind::Enrollment {
                operation,
                namespace,
                success,
            } => {
                let result: io::Result<()> = match operation {
                    EnrollmentNamespace::Rename {
                        from,
                        to,
                        create_only,
                    } => match namespace {
                        Some(namespace) => namespace.rename(self.directory, from, to, create_only),
                        None => enrollment_rename_new(self.directory, from, to, create_only),
                    },
                    EnrollmentNamespace::Remove(name) => {
                        fs::unlinkat(self.directory, name, AtFlags::empty()).map_err(Into::into)
                    }
                };
                if result.is_ok() {
                    success.store(true, std::sync::atomic::Ordering::SeqCst);
                }
                return result;
            }
        }
        .map_err(Into::into)
    }
}
#[cfg(feature = "authorized-storage")]
pub(crate) fn link_new<'a>(
    directory: BorrowedFd<'a>,
    from: &'a str,
    to: &'a str,
) -> NamespaceMutation<'a> {
    NamespaceMutation {
        directory,
        operation: MutationKind::Link(from, to),
    }
}
#[cfg(feature = "backup-store")]
pub(crate) fn backup_rename<'a>(
    directory: BorrowedFd<'a>,
    from: &'a str,
    to: &'a str,
) -> NamespaceMutation<'a> {
    NamespaceMutation {
        directory,
        operation: MutationKind::Rename(from, to),
    }
}
#[cfg(feature = "backup-store")]
pub(crate) fn backup_publish_new<'a>(
    directory: BorrowedFd<'a>,
    from: &'a str,
    to: &'a str,
) -> NamespaceMutation<'a> {
    NamespaceMutation {
        directory,
        #[cfg(target_os = "android")]
        operation: MutationKind::RenameNew(from, to),
        #[cfg(not(target_os = "android"))]
        operation: MutationKind::Link(from, to),
    }
}

#[cfg(feature = "backup-store")]
pub(crate) fn backup_remove<'a>(directory: BorrowedFd<'a>, name: &'a str) -> NamespaceMutation<'a> {
    NamespaceMutation {
        directory,
        operation: MutationKind::Remove(name),
    }
}
/// Synchronous platform fence. The mutation must execute once inside its grant
/// lock, or be refused. No retention, cross-thread dispatch or registry reentry.
pub trait NamespaceFence: Send + Sync {
    fn check(&self) -> io::Result<()>;
    /// Notification only: record the error, never revoke/reenter Core or IO.
    fn observe_io_error(&self, _error: &io::Error) {}
    fn publish(&self, mutation: NamespaceMutation<'_>) -> io::Result<()>;
}

#[derive(Clone, Copy)]
pub(crate) enum NamePolicy<'a> {
    #[cfg(feature = "dev-fixtures")]
    Fixture,
    #[cfg(feature = "authorized-storage")]
    Authorized(&'a str),
    #[cfg(not(feature = "authorized-storage"))]
    _Lifetime(std::convert::Infallible, std::marker::PhantomData<&'a ()>),
}
impl NamePolicy<'_> {
    fn is_fixture(&self) -> bool {
        match self {
            #[cfg(feature = "dev-fixtures")]
            Self::Fixture => true,
            #[cfg(feature = "authorized-storage")]
            Self::Authorized(_) => false,
            #[cfg(not(feature = "authorized-storage"))]
            Self::_Lifetime(never, _) => match *never {},
        }
    }
}
pub(crate) struct FdDirectory<'a> {
    pub(crate) descriptor: BorrowedFd<'a>,
    pub(crate) identity: (u64, u64),
    pub(crate) fence: Option<&'a dyn NamespaceFence>,
    pub(crate) policy: NamePolicy<'a>,
}
#[allow(clippy::unnecessary_cast)] // stat field widths differ across Unix targets.
pub(crate) fn directory_identity(
    descriptor: BorrowedFd<'_>,
    private: bool,
) -> Result<(u64, u64), StorageError> {
    let stat = fs::fstat(descriptor).map_err(unavailable)?;
    if FileType::from_raw_mode(stat.st_mode) != FileType::Directory
        || (private && stat.st_mode & 0o077 != 0)
    {
        return Err(StorageError::InvalidLocator);
    }
    Ok((stat.st_dev as u64, stat.st_ino as u64))
}
fn stamp(metadata: &std::fs::Metadata, bytes: &[u8]) -> Stamp {
    Stamp {
        hash: Sha256::digest(bytes).into(),
        dev: metadata.dev(),
        inode: metadata.ino(),
        len: metadata.len(),
        modified: (metadata.mtime(), metadata.mtime_nsec()),
        changed: (metadata.ctime(), metadata.ctime_nsec()),
    }
}
impl FdDirectory<'_> {
    fn observed_error(&self, error: impl Into<io::Error>) -> StorageError {
        let error = error.into();
        if let Some(fence) = self.fence {
            fence.observe_io_error(&error);
        }
        unavailable(error)
    }
    fn check(&self) -> io::Result<()> {
        self.fence.map_or(Ok(()), NamespaceFence::check)
    }
    fn mutate(&self, operation: MutationKind<'_>) -> io::Result<()> {
        let mutation = NamespaceMutation {
            directory: self.descriptor,
            operation,
        };
        let result = match self.fence {
            Some(fence) => fence.publish(mutation),
            None => mutation.execute(),
        };
        if let (Err(error), Some(fence)) = (&result, self.fence) {
            fence.observe_io_error(error);
        }
        result
    }
    pub(crate) fn named(&self, name: &str) -> Result<Option<fs::Stat>, StorageError> {
        match fs::statat(self.descriptor, name, AtFlags::SYMLINK_NOFOLLOW) {
            Ok(stat) if FileType::from_raw_mode(stat.st_mode) == FileType::RegularFile => {
                Ok(Some(stat))
            }
            Ok(_) => Err(StorageError::InvalidLocator),
            Err(rustix::io::Errno::NOENT) => Ok(None),
            Err(error) => Err(self.observed_error(error)),
        }
    }
    fn open(&self, name: &str, flags: OFlags) -> Result<File, StorageError> {
        self.check().map_err(|e| self.observed_error(e))?;
        let file = File::from(
            fs::openat(
                self.descriptor,
                name,
                flags | OFlags::NOFOLLOW | OFlags::CLOEXEC | OFlags::NONBLOCK,
                Mode::RUSR | Mode::WUSR,
            )
            .map_err(|e| self.observed_error(e))?,
        );
        if !file
            .metadata()
            .map_err(|e| self.observed_error(e))?
            .is_file()
        {
            return Err(StorageError::InvalidLocator);
        }
        Ok(file)
    }
}
impl Directory for FdDirectory<'_> {
    type Location = String;
    #[cfg(feature = "recovery-store")]
    fn retirement_location(
        &self,
        paths: &Paths<String>,
        hash: [u8; 32],
    ) -> Result<String, StorageError> {
        let scope = paths.scope.ok_or(StorageError::InvalidLocator)?;
        let hex = |bytes: [u8; 32]| bytes.iter().map(|b| format!("{b:02x}")).collect::<String>();
        Ok(format!(
            ".keeplune-retired-{}-{}.klr",
            hex(scope),
            hex(hash)
        ))
    }
    fn failed_io(&self, error: io::Error) -> StorageError {
        self.observed_error(error)
    }
    fn paths(&self, name: &str) -> Result<Paths<String>, StorageError> {
        self.check().map_err(|e| self.observed_error(e))?;
        if directory_identity(self.descriptor, self.policy.is_fixture())? != self.identity {
            return Err(StorageError::InvalidLocator);
        }
        match self.policy {
            #[cfg(feature = "dev-fixtures")]
            NamePolicy::Fixture => Paths::names(name),
            #[cfg(feature = "authorized-storage")]
            NamePolicy::Authorized(target) if name == target => Paths::authorized(name),
            #[cfg(feature = "authorized-storage")]
            NamePolicy::Authorized(_) => Err(StorageError::InvalidLocator),
            #[cfg(not(feature = "authorized-storage"))]
            NamePolicy::_Lifetime(never, _) => match never {},
        }
    }
    fn exists(&self, name: &String) -> Result<bool, StorageError> {
        Ok(self.named(name)?.is_some())
    }
    #[allow(clippy::unnecessary_cast)]
    fn load(&self, name: &String, maximum: usize) -> Result<Option<Loaded>, StorageError> {
        if self.named(name)?.is_none() {
            return Ok(None);
        }
        let mut file = self.open(name, OFlags::RDONLY)?;
        let before = file.metadata().map_err(|e| self.observed_error(e))?;
        if before.len() > maximum as u64 {
            return Err(StorageError::ResourceLimit);
        }
        let mut bytes = Vec::new();
        (&mut file)
            .take(maximum as u64 + 1)
            .read_to_end(&mut bytes)
            .map_err(|e| self.observed_error(e))?;
        if bytes.len() > maximum {
            return Err(StorageError::ResourceLimit);
        }
        let after = file.metadata().map_err(|e| self.observed_error(e))?;
        let named = self.named(name)?.ok_or(StorageError::Conflict)?;
        let result = stamp(&after, &bytes);
        if result != stamp(&before, &bytes)
            || (
                named.st_dev as u64,
                named.st_ino as u64,
                named.st_size as u64,
                named.st_mtime as i64,
                named.st_mtime_nsec as i64,
                named.st_ctime as i64,
                named.st_ctime_nsec as i64,
            ) != (
                result.dev,
                result.inode,
                result.len,
                result.modified.0,
                result.modified.1,
                result.changed.0,
                result.changed.1,
            )
        {
            return Err(StorageError::Conflict);
        }
        Ok(Some(Loaded {
            bytes,
            stamp: result,
        }))
    }
    fn create_new(&self, name: &String) -> Result<File, StorageError> {
        self.open(name, OFlags::WRONLY | OFlags::CREATE | OFlags::EXCL)
    }
    fn lock(&self, name: &String) -> Result<File, StorageError> {
        let file = self.open(name, OFlags::RDWR | OFlags::CREATE)?;
        // std::fs::File::try_lock is unsupported on Android in the pinned Rust
        // toolchain. Use the same nonblocking OS flock through the FD adapter.
        fs::flock(&file, fs::FlockOperation::NonBlockingLockExclusive).map_err(|error| {
            if error == rustix::io::Errno::WOULDBLOCK {
                StorageError::Conflict
            } else {
                self.observed_error(error)
            }
        })?;
        Ok(file)
    }
    fn rename(&self, from: &String, to: &String) -> io::Result<()> {
        self.mutate(MutationKind::Rename(from, to))
    }
    fn link(&self, from: &String, to: &String) -> io::Result<()> {
        self.mutate(MutationKind::Link(from, to))
    }

    #[cfg(target_os = "android")]
    fn publish_new(&self, from: &String, to: &String) -> io::Result<()> {
        // Android app storage disallows hard links; renameat2 NOREPLACE provides
        // the same no-overwrite publication while consuming only the staged file.
        self.mutate(MutationKind::RenameNew(from, to))
    }
    fn remove(&self, name: &String) -> Result<(), StorageError> {
        if self.exists(name)? {
            self.mutate(MutationKind::Remove(name))
                .map_err(|e| self.observed_error(e))?;
        }
        Ok(())
    }
    fn sync(&self) -> Result<(), StorageError> {
        self.check().map_err(|e| self.observed_error(e))?;
        fs::fsync(self.descriptor).map_err(|e| self.observed_error(e))
    }
}
