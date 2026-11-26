//! Ports exchange encrypted snapshots only; adapters declare their actual guarantees.
use std::{collections::BTreeMap, sync::Mutex};

pub const MAX_SNAPSHOT_BYTES: usize = 32 * 1024 * 1024;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum StorageError {
    InvalidLocator,
    NotFound,
    Conflict,
    /// The selected original changed after the save observation.
    ExternalModification,
    ResourceLimit,
    Unavailable,
    RecoveryRequired,
    /// Publication may have happened; reconcile before retrying. Never report saved.
    CommitUncertain,
    ReadOnly,
}

impl std::fmt::Display for StorageError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{self:?}")
    }
}
impl std::error::Error for StorageError {}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ConditionalReplace {
    Unsupported,
    ProviderInstance,
    /// All participating writers must use the adapter's coordination protocol.
    CooperatingWriters,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct StorageCapabilities {
    pub read_only: bool,
    pub atomic_publish: bool,
    pub create_no_replace: bool,
    pub conditional_replace: ConditionalReplace,
    pub file_and_directory_sync: bool,
    pub power_loss_durability_verified: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
/// Opaque, process-local token. Re-read after reopening a provider; never persist it.
pub struct StorageVersion(pub u64);

pub struct EncryptedSnapshot {
    pub bytes: Vec<u8>,
    pub version: StorageVersion,
}

pub trait StorageProvider: Send + Sync {
    fn capabilities(&self) -> StorageCapabilities;
    fn read_snapshot(&self, locator: &str) -> Result<EncryptedSnapshot, StorageError>;
    /// None means create-only. Some means replace only this exact version.
    fn commit(
        &self,
        locator: &str,
        encrypted: &[u8],
        expected: Option<StorageVersion>,
    ) -> Result<StorageVersion, StorageError>;
}

#[derive(Default)]
pub struct MemoryStorage {
    snapshots: Mutex<BTreeMap<String, EncryptedSnapshot>>,
}

impl StorageProvider for MemoryStorage {
    fn capabilities(&self) -> StorageCapabilities {
        StorageCapabilities {
            read_only: false,
            atomic_publish: true,
            create_no_replace: true,
            conditional_replace: ConditionalReplace::ProviderInstance,
            file_and_directory_sync: false,
            power_loss_durability_verified: false,
        }
    }
    fn read_snapshot(&self, locator: &str) -> Result<EncryptedSnapshot, StorageError> {
        let snapshots = self
            .snapshots
            .lock()
            .map_err(|_| StorageError::Unavailable)?;
        let snapshot = snapshots.get(locator).ok_or(StorageError::NotFound)?;
        Ok(EncryptedSnapshot {
            bytes: snapshot.bytes.clone(),
            version: snapshot.version,
        })
    }

    fn commit(
        &self,
        locator: &str,
        encrypted: &[u8],
        expected: Option<StorageVersion>,
    ) -> Result<StorageVersion, StorageError> {
        if locator.is_empty() {
            return Err(StorageError::InvalidLocator);
        }
        if encrypted.len() > MAX_SNAPSHOT_BYTES {
            return Err(StorageError::ResourceLimit);
        }
        let mut snapshots = self
            .snapshots
            .lock()
            .map_err(|_| StorageError::Unavailable)?;
        let current = snapshots.get(locator).map(|snapshot| snapshot.version);
        if current != expected {
            return Err(StorageError::Conflict);
        }
        let version =
            StorageVersion(crate::allocate_handle().map_err(|_| StorageError::ResourceLimit)?);
        snapshots.insert(
            locator.into(),
            EncryptedSnapshot {
                bytes: encrypted.to_vec(),
                version,
            },
        );
        Ok(version)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn versions_are_not_accepted_from_other_memory_providers_or_locators() {
        let first = MemoryStorage::default();
        let second = MemoryStorage::default();
        let a = first.commit("a", b"synthetic encrypted A", None).unwrap();
        let b = first.commit("b", b"synthetic encrypted B", None).unwrap();
        let other = second
            .commit("a", b"synthetic encrypted other", None)
            .unwrap();
        assert_ne!(a, b);
        assert_ne!(a, other);
        assert_eq!(
            first.commit("b", b"wrong locator token", Some(a)),
            Err(StorageError::Conflict)
        );
        assert_eq!(
            second.commit("a", b"foreign provider token", Some(a)),
            Err(StorageError::Conflict)
        );
        assert_eq!(
            second.read_snapshot("a").unwrap().bytes,
            b"synthetic encrypted other"
        );
    }
    #[test]
    fn stale_writer_cannot_overwrite_a_newer_snapshot() {
        let storage = MemoryStorage::default();
        let v1 = storage.commit("vault", b"encrypted-v1", None).unwrap();
        let v2 = storage.commit("vault", b"encrypted-v2", Some(v1)).unwrap();
        assert_eq!(
            storage.commit("vault", b"stale", Some(v1)),
            Err(StorageError::Conflict)
        );
        assert_eq!(
            storage.commit("vault", b"duplicate", None),
            Err(StorageError::Conflict)
        );
        let snapshot = storage.read_snapshot("vault").unwrap();
        assert_eq!(snapshot.version, v2);
        assert_eq!(snapshot.bytes, b"encrypted-v2");
    }
}
