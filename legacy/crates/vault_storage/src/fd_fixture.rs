//! Synthetic-only storage using a synchronously borrowed directory descriptor.
//! State retains observations, never a descriptor, path or platform capability.
pub use crate::fd_directory::{NamespaceFence, NamespaceMutation};
use crate::{
    fd_directory::{FdDirectory, NamePolicy, directory_identity},
    fixture::{MARKER, Recovery, Stage},
    transaction::{Directory, ObservationBook, Transaction},
};
#[cfg(test)]
use std::fs::File;
use std::{
    collections::BTreeMap,
    io,
    os::fd::BorrowedFd,
    sync::{Arc, Mutex},
};
use vault_application::storage::{
    EncryptedSnapshot, StorageCapabilities, StorageError, StorageProvider, StorageVersion,
};

/// Must be rebound to an authority-owned descriptor for each synchronous operation.
/// The fixture marker is an accidental-use guard, not an OS authorization proof.
pub struct FdFixtureState {
    identity: (u64, u64),
    observed: Arc<ObservationBook>,
}
pub struct FdFixtureProvider<'a> {
    inner: Transaction<FdDirectory<'a>>,
}
impl FdFixtureState {
    pub fn new(descriptor: BorrowedFd<'_>) -> Result<Self, StorageError> {
        let identity = directory_identity(descriptor, true)?;
        let directory = FdDirectory {
            descriptor,
            identity,
            fence: None,
            policy: NamePolicy::Fixture,
        };
        if directory
            .load(&".synthetic-workspace".into(), MARKER.len())?
            .map(|loaded| loaded.bytes)
            .as_deref()
            != Some(MARKER)
        {
            return Err(StorageError::InvalidLocator);
        }
        directory.sync()?;
        Ok(Self {
            identity,
            observed: Arc::new(Mutex::new(BTreeMap::new())),
        })
    }
    pub fn bind<'a>(
        &self,
        descriptor: BorrowedFd<'a>,
    ) -> Result<FdFixtureProvider<'a>, StorageError> {
        self.bind_inner(descriptor, None)
    }
    pub fn bind_fenced<'a>(
        &self,
        descriptor: BorrowedFd<'a>,
        fence: &'a dyn NamespaceFence,
    ) -> Result<FdFixtureProvider<'a>, StorageError> {
        self.bind_inner(descriptor, Some(fence))
    }
    fn bind_inner<'a>(
        &self,
        descriptor: BorrowedFd<'a>,
        fence: Option<&'a dyn NamespaceFence>,
    ) -> Result<FdFixtureProvider<'a>, StorageError> {
        if directory_identity(descriptor, true)? != self.identity {
            return Err(StorageError::InvalidLocator);
        }
        Ok(FdFixtureProvider {
            inner: Transaction::with_book(
                FdDirectory {
                    descriptor,
                    identity: self.identity,
                    fence,
                    policy: NamePolicy::Fixture,
                },
                self.observed.clone(),
            ),
        })
    }
}
impl FdFixtureProvider<'_> {
    pub fn backup_bytes(&self, name: &str) -> Result<Vec<u8>, StorageError> {
        self.inner.backup_bytes(name)
    }
    pub fn recover(&self, name: &str) -> Result<Recovery, StorageError> {
        self.inner.recover(name)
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
}
impl StorageProvider for FdFixtureProvider<'_> {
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

#[cfg(test)]
mod tests;
