//! Create-only copy destination. No original-file locator, replacement API,
//! retained descriptor or platform capability is held by this adapter.
use crate::authorized::{AuthorizedFileState, NamespaceFence, NamespaceMutation};
use std::{io, os::fd::BorrowedFd};
use vault_application::{
    CoreHost, allocate_handle,
    copy_upgrade::{UpgradeCopyPhase, UpgradeCopyPlan, UpgradeCopyPublication},
    storage::{StorageError, StorageProvider},
};
use vault_domain::CoreError;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum UpgradeCopyError {
    Core(CoreError),
    Storage(StorageError),
}
impl From<CoreError> for UpgradeCopyError {
    fn from(value: CoreError) -> Self {
        Self::Core(value)
    }
}
impl From<StorageError> for UpgradeCopyError {
    fn from(value: StorageError) -> Self {
        Self::Storage(value)
    }
}
impl std::fmt::Display for UpgradeCopyError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{self:?}")
    }
}
impl std::error::Error for UpgradeCopyError {}

pub struct UpgradeCopyDestination {
    file: AuthorizedFileState,
    name: String,
    identity: u64,
}
struct PublicationFence<'a> {
    core: &'a UpgradeCopyPublication<'a>,
    platform: &'a dyn NamespaceFence,
}
impl NamespaceFence for PublicationFence<'_> {
    fn check(&self) -> io::Result<()> {
        self.core
            .with_fence(|| ())
            .map_err(|_| io::Error::other("copy revoked"))?;
        self.platform.check()
    }
    fn publish(&self, mutation: NamespaceMutation<'_>) -> io::Result<()> {
        self.core
            .with_fence(|| self.platform.publish(mutation))
            .map_err(|_| io::Error::other("copy revoked"))?
    }
    fn observe_io_error(&self, error: &io::Error) {
        self.platform.observe_io_error(error);
    }
}
impl UpgradeCopyDestination {
    pub fn accessor_failed(&self, plan: &UpgradeCopyPlan) -> Result<(), UpgradeCopyError> {
        Ok(plan.require_copy_reconciliation(self.identity)?)
    }

    pub fn new(
        descriptor: BorrowedFd<'_>,
        name: &str,
        fence: &dyn NamespaceFence,
    ) -> Result<Self, UpgradeCopyError> {
        Ok(Self {
            file: AuthorizedFileState::new(descriptor, name, fence)?,
            name: name.into(),
            identity: allocate_handle()?,
        })
    }
    /// Must run inside one complete platform accessor. The platform fence must
    /// latch errors without reentering Core. An outer accessor failure must
    /// still be reported by Native as uncertain, even if this returned Created.
    pub fn create(
        &self,
        host: &CoreHost,
        plan: &UpgradeCopyPlan,
        descriptor: BorrowedFd<'_>,
        platform: &dyn NamespaceFence,
    ) -> Result<UpgradeCopyPhase, UpgradeCopyError> {
        let publication = host.begin_upgrade_copy(plan, self.identity)?;
        let joint = PublicationFence {
            core: &publication,
            platform,
        };
        let provider = self.file.bind(descriptor, &joint)?;
        // None is create-no-replace. Existing original or any other file cannot
        // be replaced, including a raced-in file after staging.
        provider.commit(&self.name, publication.encrypted(), None)?;
        let observed = provider.read_snapshot(&self.name)?;
        drop(provider);
        Ok(publication.complete(Some(observed))?)
    }
    /// Explicit same-target recovery. Unknown bytes are retained and refused;
    /// absence permits a fresh create attempt only after transaction recovery.
    pub fn reconcile(
        &self,
        host: &CoreHost,
        plan: &UpgradeCopyPlan,
        descriptor: BorrowedFd<'_>,
        platform: &dyn NamespaceFence,
    ) -> Result<UpgradeCopyPhase, UpgradeCopyError> {
        let publication = host.begin_upgrade_copy_reconciliation(plan, self.identity)?;
        let joint = PublicationFence {
            core: &publication,
            platform,
        };
        let provider = self.file.bind(descriptor, &joint)?;
        provider.recover(&self.name)?;
        let observed = match provider.read_snapshot(&self.name) {
            Ok(snapshot) => Some(snapshot),
            Err(StorageError::NotFound) => None,
            Err(error) => return Err(error.into()),
        };
        drop(provider);
        Ok(publication.complete(observed)?)
    }
}

#[cfg(test)]
mod tests;
