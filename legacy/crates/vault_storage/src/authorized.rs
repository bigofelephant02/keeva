//! Formal storage bound to one selected filename in an authorized directory.
//! Authority is supplied synchronously by Native, never inferred from the FD.
pub use crate::fd_directory::{NamespaceFence, NamespaceMutation};
pub use crate::transaction::Recovery;
use crate::{
    fd_directory::{FdDirectory, NamePolicy, directory_identity},
    transaction::{ObservationBook, Paths, Transaction},
};
use std::{
    collections::BTreeMap,
    os::fd::BorrowedFd,
    sync::{Arc, Mutex},
};
use vault_application::storage::{
    EncryptedSnapshot, StorageCapabilities, StorageError, StorageProvider, StorageVersion,
};

/// No path, descriptor or platform capability is retained. A new selection or
/// authority must use a new state; old observation tokens are not transferable.
pub struct AuthorizedFileState {
    identity: (u64, u64),
    name: String,
    observed: Arc<ObservationBook>,
}
pub struct AuthorizedFileProvider<'a> {
    inner: Transaction<FdDirectory<'a>>,
}
impl AuthorizedFileState {
    pub fn new(
        descriptor: BorrowedFd<'_>,
        name: &str,
        fence: &dyn NamespaceFence,
    ) -> Result<Self, StorageError> {
        fence.check().map_err(|error| {
            fence.observe_io_error(&error);
            StorageError::Unavailable
        })?;
        Paths::authorized(name)?;
        let identity = directory_identity(descriptor, false)?;
        // Construction records identity only. IO and namespace operations always
        // recheck the mandatory fence in the synchronously bound provider.
        Ok(Self {
            identity,
            name: name.into(),
            observed: Arc::new(Mutex::new(BTreeMap::new())),
        })
    }
    pub fn bind<'a>(
        &'a self,
        descriptor: BorrowedFd<'a>,
        fence: &'a dyn NamespaceFence,
    ) -> Result<AuthorizedFileProvider<'a>, StorageError> {
        fence.check().map_err(|error| {
            fence.observe_io_error(&error);
            StorageError::Unavailable
        })?;
        if directory_identity(descriptor, false)? != self.identity {
            return Err(StorageError::InvalidLocator);
        }
        Ok(AuthorizedFileProvider {
            inner: Transaction::with_book(
                FdDirectory {
                    descriptor,
                    identity: self.identity,
                    fence: Some(fence),
                    policy: NamePolicy::Authorized(&self.name),
                },
                self.observed.clone(),
            ),
        })
    }
}
impl AuthorizedFileProvider<'_> {
    #[cfg(feature = "recovery-store")]
    pub(crate) fn retire_matching(&self, name: &str, hash: [u8; 32]) -> Result<(), StorageError> {
        self.inner.retire_matching(name, hash)
    }
    pub fn backup_bytes(&self, name: &str) -> Result<Vec<u8>, StorageError> {
        self.inner.backup_bytes(name)
    }
    pub fn recover(&self, name: &str) -> Result<Recovery, StorageError> {
        self.inner.recover(name)
    }

    pub fn read_with_pending_transaction(
        &self,
        name: &str,
    ) -> Result<EncryptedSnapshot, StorageError> {
        self.inner.read_snapshot_checked(name, true, |_, _| Ok(()))
    }

    pub fn settle_observed(&self, name: &str, version: StorageVersion) -> Result<(), StorageError> {
        self.inner.settle_observed(name, version)
    }

    pub fn settle_published(&self, name: &str, expected: &[u8]) -> Result<(), StorageError> {
        self.inner.settle_published(name, expected)
    }
    /// Same candidate, create-only reconciliation. Never restores an old target.
    pub fn recover_create_only(
        &self,
        name: &str,
        candidate: &[u8],
    ) -> Result<Recovery, StorageError> {
        self.inner.recover_create_only(name, candidate)
    }
    /// Only internal validation builds expose fault injection.
    #[cfg(feature = "dev-fixtures")]
    pub fn commit_with_hook(
        &self,
        name: &str,
        bytes: &[u8],
        expected: Option<StorageVersion>,
        hook: impl FnMut(crate::fixture::Stage) -> std::io::Result<()>,
    ) -> Result<StorageVersion, StorageError> {
        self.inner.commit_with_hook(name, bytes, expected, hook)
    }
}
impl StorageProvider for AuthorizedFileProvider<'_> {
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
