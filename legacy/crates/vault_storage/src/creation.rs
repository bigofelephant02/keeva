//! Borrowed selected destination for a new KDBX file. No original locator and no
//! replace option. Capability/descriptor lifetime belongs to Native.
use crate::authorized::{AuthorizedFileState, NamespaceFence, NamespaceMutation};
use std::{io, os::fd::BorrowedFd};
use vault_application::{
    creation::{NewVaultPublication, NewVaultStore},
    storage::{EncryptedSnapshot, StorageError, StorageProvider},
};
pub struct NewVaultFile<'a> {
    pub state: &'a AuthorizedFileState,
    pub descriptor: BorrowedFd<'a>,
    pub name: &'a str,
    pub fence: &'a dyn NamespaceFence,
}
struct Fence<'a> {
    publication: &'a NewVaultPublication<'a>,
    platform: &'a dyn NamespaceFence,
}
impl NamespaceFence for Fence<'_> {
    fn check(&self) -> io::Result<()> {
        self.publication
            .with_fence(|| ())
            .map_err(|_| io::Error::other("creation revoked"))?;
        self.platform.check()
    }
    fn publish(&self, action: NamespaceMutation<'_>) -> io::Result<()> {
        self.publication
            .with_fence(|| self.platform.publish(action))
            .map_err(|_| io::Error::other("creation revoked"))?
    }
    fn observe_io_error(&self, error: &io::Error) {
        self.platform.observe_io_error(error);
    }
}
impl NewVaultStore for NewVaultFile<'_> {
    fn create(
        &self,
        encrypted: &[u8],
        publication: &NewVaultPublication<'_>,
    ) -> Result<EncryptedSnapshot, StorageError> {
        let fence = Fence {
            publication,
            platform: self.fence,
        };
        let provider = self.state.bind(self.descriptor, &fence)?;
        provider.commit(self.name, encrypted, None)?;
        provider.read_snapshot(self.name)
    }
    fn reconcile(
        &self,
        encrypted: &[u8],
        publication: &NewVaultPublication<'_>,
    ) -> Result<Option<EncryptedSnapshot>, StorageError> {
        let fence = Fence {
            publication,
            platform: self.fence,
        };
        let provider = self.state.bind(self.descriptor, &fence)?;
        provider.recover_create_only(self.name, encrypted)?;
        match provider.read_snapshot(self.name) {
            Ok(snapshot) if snapshot.bytes == encrypted => Ok(Some(snapshot)),
            Ok(_) => Err(StorageError::Conflict),
            Err(StorageError::NotFound) => Ok(None),
            Err(error) => Err(error),
        }
    }
}
