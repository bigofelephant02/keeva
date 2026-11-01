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

// Metadata-only catalog reads must not create a lock or settle transactions.
struct CatalogRead<'a> {
    directory: BorrowedFd<'a>,
    identity: (u64, u64),
    path: String,
    authority: &'a dyn NamespaceFence,
}
impl StorageProvider for CatalogRead<'_> {
    fn capabilities(&self) -> vault_application::storage::StorageCapabilities {
        vault_application::storage::StorageCapabilities {
            read_only: true,
            atomic_publish: false,
            create_no_replace: false,
            conditional_replace: vault_application::storage::ConditionalReplace::Unsupported,
            file_and_directory_sync: false,
            power_loss_durability_verified: false,
        }
    }
    fn read_snapshot(
        &self,
        _: &str,
    ) -> Result<vault_application::storage::EncryptedSnapshot, StorageError> {
        use crate::transaction::Directory;
        self.authority.check().map_err(|e| {
            self.authority.observe_io_error(&e);
            StorageError::Unavailable
        })?;
        if directory_identity(self.directory, true)? != self.identity {
            return Err(StorageError::InvalidLocator);
        }
        let directory = crate::fd_directory::FdDirectory {
            descriptor: self.directory,
            identity: self.identity,
            fence: Some(self.authority),
            policy: crate::fd_directory::NamePolicy::Authorized("catalog.kdbx"),
        };
        let observed = directory
            .load(&self.path, MAX_CATALOG_BYTES)?
            .ok_or(StorageError::NotFound)?;
        Ok(vault_application::storage::EncryptedSnapshot {
            bytes: observed.bytes,
            version: vault_application::storage::StorageVersion(1),
        })
    }
    fn commit(
        &self,
        _: &str,
        _: &[u8],
        _: Option<vault_application::storage::StorageVersion>,
    ) -> Result<vault_application::storage::StorageVersion, StorageError> {
        Err(StorageError::ReadOnly)
    }
}
const MAX_CATALOG_BYTES: usize = vault_application::storage::MAX_SNAPSHOT_BYTES;
fn catalog_directory<'a>(
    directory: BorrowedFd<'a>,
    authority: &'a dyn NamespaceFence,
) -> Result<crate::fd_directory::FdDirectory<'a>, StorageError> {
    authority.check().map_err(|e| {
        authority.observe_io_error(&e);
        StorageError::Unavailable
    })?;
    Ok(crate::fd_directory::FdDirectory {
        descriptor: directory,
        identity: directory_identity(directory, true)?,
        fence: Some(authority),
        policy: crate::fd_directory::NamePolicy::Authorized("catalog.kdbx"),
    })
}
#[allow(clippy::unnecessary_cast)] // Darwin/Linux stat field widths differ.
fn pending_catalog_stamps(
    directory: &crate::fd_directory::FdDirectory<'_>,
) -> Result<Vec<(String, crate::transaction::Stamp)>, StorageError> {
    use crate::transaction::Directory;
    let paths = directory.paths("catalog.kdbx")?;
    let mut stamps = vec![];
    for path in [
        paths.intent,
        paths.intent_new,
        paths.new,
        paths.backup_new,
        paths.restore,
    ] {
        if let Some(s) = directory.named(&path)? {
            stamps.push((
                path,
                crate::transaction::Stamp {
                    hash: [0; 32],
                    dev: s.st_dev as u64,
                    inode: s.st_ino as u64,
                    len: s.st_size as u64,
                    modified: (s.st_mtime as i64, s.st_mtime_nsec as i64),
                    changed: (s.st_ctime as i64, s.st_ctime_nsec as i64),
                },
            ));
        }
    }
    Ok(stamps)
}
fn catalog_hex32(bytes: &[u8]) -> Option<[u8; 32]> {
    if bytes.len() != 64 {
        return None;
    }
    let mut id = [0; 32];
    for (i, pair) in bytes.chunks_exact(2).enumerate() {
        let digit = |v: u8| match v {
            b'0'..=b'9' => Some(v - b'0'),
            b'a'..=b'f' => Some(v - b'a' + 10),
            _ => None,
        };
        id[i] = (digit(pair[0])? << 4) | digit(pair[1])?;
    }
    Some(id)
}
fn catalog_find_pending_active(
    directory: BorrowedFd<'_>,
    identity: (u64, u64),
    scopes: &[[u8; 32]],
    authority: &dyn NamespaceFence,
) -> Result<Option<RecoveryId>, StorageError> {
    use sha2::Digest;
    let mut entries =
        rustix::fs::Dir::read_from(directory).map_err(|_| StorageError::Unavailable)?;
    let mut scanned = 0usize;
    let mut found = None;
    for entry in &mut entries {
        let entry = entry.map_err(|_| StorageError::Unavailable)?;
        let bytes = entry.file_name().to_bytes();
        if bytes == b"." || bytes == b".." {
            continue;
        }
        scanned += 1;
        if scanned > 8192 {
            return Err(StorageError::ResourceLimit);
        }
        let active = bytes
            .strip_prefix(b"recovery-")
            .and_then(|s| s.strip_suffix(b".klr"))
            .and_then(catalog_hex32);
        let backup = bytes
            .strip_prefix(b".keeplune-backup-")
            .and_then(|s| s.strip_suffix(b".kdbx"))
            .and_then(catalog_hex32);
        let expected = if let Some(id) = active {
            if RecoveryId::new(id).is_err() {
                continue;
            }
            let scope: [u8; 32] = sha2::Sha256::digest(bytes).into();
            if !scopes.contains(&scope) {
                continue;
            }
            Some((Some(id), scope))
        } else {
            backup
                .filter(|hash| scopes.contains(hash))
                .map(|scope| (None, scope))
        };
        let Some((expected_id, scope)) = expected else {
            continue;
        };
        // Only exact canonical ASCII metadata names reach the fixed read port.
        let name = std::str::from_utf8(bytes)
            .map_err(|_| StorageError::InvalidLocator)?
            .to_owned();
        let provider = CatalogRead {
            directory,
            identity,
            path: name,
            authority,
        };
        let blob = RecoveryBlob::read(&provider, "pending-catalog")
            .map_err(|error| {
                if error == StorageError::NotFound {
                    StorageError::RecoveryRequired
                } else {
                    error
                }
            })?
            .0;
        let id = blob.source();
        if expected_id.is_some_and(|expected| expected != id.bytes()) {
            return Err(StorageError::RecoveryRequired);
        }
        let canonical = format!(
            "recovery-{}.klr",
            id.bytes()
                .iter()
                .map(|b| format!("{b:02x}"))
                .collect::<String>()
        );
        let verified_scope: [u8; 32] = sha2::Sha256::digest(canonical.as_bytes()).into();
        if verified_scope != scope || found.is_some_and(|previous| previous != id) {
            return Err(StorageError::RecoveryRequired);
        }
        found = Some(id);
    }
    authority.check().map_err(|_| StorageError::Unavailable)?;
    Ok(found)
}

/// One pure metadata inspection lease. No lock files, transaction repair,
/// authentication, model decoding or retained write observation.
pub struct RecoveryCatalogInspection<'a> {
    directory: BorrowedFd<'a>,
    authority: &'a dyn NamespaceFence,
    identity: (u64, u64),
    pending: Option<RecoveryId>,
    stamps: Vec<(String, crate::transaction::Stamp)>,
}
impl<'a> RecoveryCatalogInspection<'a> {
    pub fn open(
        directory: BorrowedFd<'a>,
        authority: &'a dyn NamespaceFence,
        known: &[RecoveryId],
    ) -> Result<Self, StorageError> {
        let fd = catalog_directory(directory, authority)?;
        let before = pending_catalog_stamps(&fd)?;
        let paths = crate::transaction::Paths::authorized("catalog.kdbx")?;
        let mut found = None;
        for path in [
            paths.new.clone(),
            paths.backup_new.clone(),
            paths.restore.clone(),
        ] {
            if !before.iter().any(|(name, _)| name == &path) {
                continue;
            }
            let provider = CatalogRead {
                directory,
                identity: fd.identity,
                path,
                authority,
            };
            // RecoveryBlob reserves its bounded encrypted snapshot quota before IO.
            let blob = RecoveryBlob::read(&provider, "pending")
                .map_err(|error| {
                    if error == StorageError::NotFound {
                        StorageError::RecoveryRequired
                    } else {
                        error
                    }
                })?
                .0;
            let id = blob.source();
            if found.is_some_and(|previous| previous != id) {
                return Err(StorageError::Conflict);
            }
            found = Some(id);
        }
        // A completed rename can leave only intent: its scope can identify a
        // known locator's active envelope without interpreting platform metadata.
        use crate::transaction::Directory;
        let mut scopes = vec![];
        for path in [&paths.intent, &paths.intent_new] {
            if let Some(journal) = fd.load(path, 137)? {
                let scope = crate::transaction::recovery_catalog_intent_scope(&journal.bytes)?
                    .ok_or(StorageError::RecoveryRequired)?;
                scopes.push(scope);
            }
        }
        if found.is_none() {
            use sha2::Digest;
            for id in known {
                let name = format!(
                    "recovery-{}.klr",
                    id.bytes()
                        .iter()
                        .map(|b| format!("{b:02x}"))
                        .collect::<String>()
                );
                let scope: [u8; 32] = sha2::Sha256::digest(name.as_bytes()).into();
                if scopes.contains(&scope) {
                    let provider = CatalogRead {
                        directory,
                        identity: fd.identity,
                        path: name,
                        authority,
                    };
                    let blob = match RecoveryBlob::read(&provider, "pending-active") {
                        Ok((blob, _)) => blob,
                        Err(StorageError::NotFound) => continue,
                        Err(error) => return Err(error),
                    };
                    if blob.source() != *id {
                        return Err(StorageError::RecoveryRequired);
                    }
                    found = Some(*id);
                }
            }
        }
        if found.is_none() && !scopes.is_empty() {
            found = catalog_find_pending_active(directory, fd.identity, &scopes, authority)?;
        }
        if let Some(id) = found {
            use sha2::Digest;
            let name = format!(
                "recovery-{}.klr",
                id.bytes()
                    .iter()
                    .map(|b| format!("{b:02x}"))
                    .collect::<String>()
            );
            let scope: [u8; 32] = sha2::Sha256::digest(name.as_bytes()).into();
            if scopes.iter().any(|expected| *expected != scope) {
                return Err(StorageError::RecoveryRequired);
            }
        }
        if !before.is_empty() && found.is_none() {
            return Err(StorageError::RecoveryRequired);
        }
        let inspected = Self {
            directory,
            authority,
            identity: fd.identity,
            pending: found,
            stamps: before,
        };
        inspected.check()?;
        Ok(inspected)
    }
    pub fn pending_source(&self) -> Option<RecoveryId> {
        self.pending
    }
    pub fn check(&self) -> Result<(), StorageError> {
        let fd = catalog_directory(self.directory, self.authority)?;
        if fd.identity != self.identity || pending_catalog_stamps(&fd)? != self.stamps {
            return Err(StorageError::Conflict);
        }
        Ok(())
    }
    pub fn read(&self, id: RecoveryId) -> Result<RecoveryBlob, StorageError> {
        self.check()?;
        if self.pending == Some(id) {
            return Err(StorageError::RecoveryRequired);
        }
        let name = format!(
            "recovery-{}.klr",
            id.bytes()
                .iter()
                .map(|b| format!("{b:02x}"))
                .collect::<String>()
        );
        let provider = CatalogRead {
            directory: self.directory,
            identity: self.identity,
            path: name,
            authority: self.authority,
        };
        let result = RecoveryBlob::read(&provider, "catalog").map(|(blob, _)| blob);
        self.check()?;
        let blob = result?;
        if blob.source() != id {
            return Err(StorageError::RecoveryRequired);
        }
        Ok(blob)
    }
}

#[cfg(test)]
mod tests;
