//! Durable encrypted recovery, separate from the selected original vault.
use crate::{
    authorized::{
        AuthorizedFileProvider, AuthorizedFileState, NamespaceFence, NamespaceMutation, Recovery,
    },
    fd_directory::directory_identity,
};
use std::{io, os::fd::BorrowedFd};
use vault_application::{
    save::{
        RecoveryBlob, RecoveryDraft, RecoveryId, RecoveryPublication, RecoveryRead, RecoveryStore,
    },
    storage::{StorageError, StorageProvider},
};

pub struct RecoveryFileState {
    file: AuthorizedFileState,
    id: RecoveryId,
    name: String,
}
pub struct FileRecoveryStore<'a> {
    state: &'a RecoveryFileState,
    directory: BorrowedFd<'a>,
    authority: &'a dyn NamespaceFence,
}
impl RecoveryFileState {
    pub fn new(
        directory: BorrowedFd<'_>,
        id: RecoveryId,
        authority: &dyn NamespaceFence,
    ) -> Result<Self, StorageError> {
        directory_identity(directory, true)?;
        let hex: String = id.bytes().iter().map(|b| format!("{b:02x}")).collect();
        let name = format!("recovery-{hex}.klr");
        Ok(Self {
            file: AuthorizedFileState::new(directory, &name, authority)?,
            id,
            name,
        })
    }
    pub fn bind<'a>(
        &'a self,
        directory: BorrowedFd<'a>,
        authority: &'a dyn NamespaceFence,
    ) -> Result<FileRecoveryStore<'a>, StorageError> {
        directory_identity(directory, true)?;
        self.file.bind(directory, authority)?;
        Ok(FileRecoveryStore {
            state: self,
            directory,
            authority,
        })
    }
}
impl FileRecoveryStore<'_> {
    /// Explicit user discard of an exact observed draft. The caller must first
    /// revoke its editing session, or hold an exclusive Core restore reservation
    /// after proving the candidate equals the saved original. Archives remain encrypted.
    pub fn retire(&self, expected: [u8; 32]) -> Result<(), StorageError> {
        match self.read() {
            Ok(blob) if blob.fingerprint() == expected => {}
            Ok(_) => return Err(StorageError::Conflict),
            Err(StorageError::NotFound) => {} // Retry only succeeds with matching durable archive.
            Err(error) => return Err(error),
        }
        self.provider(self.authority)?
            .retire_matching(&self.state.name, expected)
    }

    fn provider<'a>(
        &'a self,
        fence: &'a dyn NamespaceFence,
    ) -> Result<AuthorizedFileProvider<'a>, StorageError> {
        directory_identity(self.directory, true)?;
        self.state.file.bind(self.directory, fence)
    }
    /// Explicit reconciliation of only the recovery envelope's transaction.
    /// Never touches the original vault or accepts a model into Core.
    pub fn recover_transaction(&self) -> Result<Recovery, StorageError> {
        self.provider(self.authority)?.recover(&self.state.name)
    }
    pub fn read(&self) -> Result<RecoveryBlob, StorageError> {
        let (blob, _) = RecoveryBlob::read(&self.provider(self.authority)?, &self.state.name)?;
        if blob.source() != self.state.id {
            return Err(StorageError::RecoveryRequired);
        }
        Ok(blob)
    }
}
struct Fence<'a> {
    core: &'a RecoveryPublication<'a>,
    authority: &'a dyn NamespaceFence,
}
impl NamespaceFence for Fence<'_> {
    fn check(&self) -> io::Result<()> {
        self.core.check().map_err(|_| io::Error::other("revoked"))?;
        self.authority.check()
    }
    fn publish(&self, mutation: NamespaceMutation<'_>) -> io::Result<()> {
        self.core
            .publish(|| self.authority.publish(mutation))
            .map_err(|_| io::Error::other("revoked"))?
    }
    fn observe_io_error(&self, error: &io::Error) {
        self.authority.observe_io_error(error);
    }
}
impl RecoveryStore for FileRecoveryStore<'_> {
    fn persist(
        &self,
        draft: RecoveryDraft<'_>,
        publication: &RecoveryPublication<'_>,
    ) -> Result<(), StorageError> {
        if draft.source() != self.state.id {
            return Err(StorageError::Conflict);
        }
        let fence = Fence {
            core: publication,
            authority: self.authority,
        };
        let provider = self.provider(&fence)?;
        let expected = match RecoveryBlob::read(&provider, &self.state.name) {
            Ok((old, version)) => {
                if old.source() != draft.source()
                    || (old.base() != draft.base() && old.candidate() != draft.base())
                    || match draft.previous() {
                        Some(previous) => {
                            previous != old.candidate()
                                || (old.base() == draft.base()
                                    && draft.revision() <= old.revision())
                        }
                        None => old.candidate() != draft.base(),
                    }
                {
                    return Err(StorageError::Conflict);
                }
                Some(version)
            }
            Err(StorageError::NotFound) if draft.previous().is_none() => None,
            Err(StorageError::NotFound) => return Err(StorageError::RecoveryRequired),
            Err(error) => return Err(error),
        };
        let blob = RecoveryBlob::encode(&draft)?;
        let verification = RecoveryRead::reserve()?;
        let version = provider.commit(&self.state.name, blob.encoded(), expected)?;
        // Verify complete envelope after the provider's sync/cleanup; never mark
        // an accepted edit from a bare write return or uncertain outcome.
        let (observed, actual_version) = verification
            .read(&provider, &self.state.name)
            .map_err(|_| StorageError::CommitUncertain)?;
        if version != actual_version || observed.encoded() != blob.encoded() {
            return Err(StorageError::CommitUncertain);
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests;
