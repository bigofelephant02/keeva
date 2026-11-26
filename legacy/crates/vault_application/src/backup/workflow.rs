//! One backup transaction for every platform. Ports expose bounded encrypted
//! reads, durable staging/atomic publication, removal, sync and lease checks.
use super::{BackupDescriptor, BackupIndex, BackupKind, BackupPlanError, MAX_INDEX_BYTES};
use crate::storage::{MAX_SNAPSHOT_BYTES, StorageError};
use sha2::{Digest, Sha256};

pub trait BackupPort {
    fn check(&self) -> Result<(), StorageError>;
    fn read(&self, name: &str, maximum: usize) -> Result<Vec<u8>, StorageError>;
    fn length(&self, name: &str, maximum: usize) -> Result<u64, StorageError>;
    /// Stage and sync bytes, then publish without replacing any existing name.
    fn create(&self, name: &str, encrypted: &[u8]) -> Result<(), StorageError>;
    /// Stage and sync bytes, then atomically replace this exact name.
    fn replace(&self, name: &str, encrypted: &[u8]) -> Result<(), StorageError>;
    fn remove(&self, name: &str) -> Result<(), StorageError>;
    fn sync(&self) -> Result<(), StorageError>;
}

pub fn load_index(
    port: &dyn BackupPort,
    id: &str,
    limit: usize,
) -> Result<BackupIndex, StorageError> {
    let empty = BackupIndex::new(id, limit).map_err(|_| StorageError::InvalidLocator)?;
    let (bytes, legacy) = match port.read(&format!("index-{id}.json"), MAX_INDEX_BYTES) {
        Ok(bytes) => (bytes, false),
        Err(StorageError::NotFound) => match port.read("index.json", MAX_INDEX_BYTES) {
            Ok(bytes) => (bytes, true),
            Err(StorageError::NotFound) => return Ok(empty),
            Err(error) => return Err(error),
        },
        Err(error) => return Err(error),
    };
    BackupIndex::reopen(&bytes, id, limit, legacy).map_err(|_| StorageError::RecoveryRequired)
}

fn verify(port: &dyn BackupPort, name: &str, bytes: &[u8]) -> Result<(), StorageError> {
    if port.read(name, MAX_SNAPSHOT_BYTES)? != bytes {
        return Err(StorageError::Conflict);
    }
    Ok(())
}

fn retire(
    port: &dyn BackupPort,
    index: &BackupIndex,
    removed: &[BackupDescriptor],
) -> Result<(), StorageError> {
    for entry in removed {
        if entry.vault_id != index.vault_id() || index.entries().contains(entry) {
            return Err(StorageError::RecoveryRequired);
        }
        port.check().map_err(|_| StorageError::CommitUncertain)?;
        match port.remove(
            &entry
                .file_name()
                .map_err(|_| StorageError::InvalidLocator)?,
        ) {
            Ok(()) | Err(StorageError::NotFound) => {}
            Err(_) => return Err(StorageError::CommitUncertain),
        }
    }
    Ok(())
}

fn finish_committed(
    port: &dyn BackupPort,
    index: &BackupIndex,
    removed: &[BackupDescriptor],
    pending_name: &str,
) -> Result<(), StorageError> {
    let uncertain = |_| StorageError::CommitUncertain;
    port.sync().map_err(uncertain)?;
    retire(port, index, removed)?;
    if !removed.is_empty() {
        port.sync().map_err(uncertain)?;
    }
    port.check().map_err(uncertain)?;
    port.remove(pending_name).map_err(uncertain)?;
    port.sync().map_err(uncertain)?;
    port.check().map_err(uncertain)
}

/// Caller holds the same destination lease and serialization guard throughout.
/// The journal binds retries to the exact ciphertext and retained protection
/// point; a changed request cannot consume an earlier operation's publication.
pub fn ensure_snapshot(
    port: &dyn BackupPort,
    id: &str,
    limit: usize,
    now: u64,
    kind: BackupKind,
    encrypted: &[u8],
) -> Result<BackupDescriptor, StorageError> {
    port.check()?;
    if limit == 0 || encrypted.is_empty() || encrypted.len() > MAX_SNAPSHOT_BYTES {
        return Err(StorageError::ResourceLimit);
    }
    let identity = BackupIndex::new(id, limit).map_err(|_| StorageError::InvalidLocator)?;
    let mut index = load_index(port, id, limit)?;
    let pending_name = format!("pending-{id}.json");
    let fingerprint: [u8; 32] = Sha256::digest(encrypted).into();
    let recovered = match port.read(&pending_name, 2 * MAX_INDEX_BYTES + 33) {
        Ok(bytes) => {
            let (expected, encoded) = bytes
                .split_at_checked(32)
                .ok_or(StorageError::RecoveryRequired)?;
            let mut records = encoded.splitn(2, |byte| *byte == b'\n');
            let encoded = records.next().ok_or(StorageError::RecoveryRequired)?;
            let retired = records
                .next()
                .map(BackupIndex::decode)
                .transpose()
                .map_err(|_| StorageError::RecoveryRequired)?;
            let journal =
                BackupIndex::decode(encoded).map_err(|_| StorageError::RecoveryRequired)?;
            let [point] = journal.entries() else {
                return Err(StorageError::RecoveryRequired);
            };
            if point.vault_id != id {
                return Err(StorageError::RecoveryRequired);
            }
            if index.entries().contains(point) {
                let name = point
                    .file_name()
                    .map_err(|_| StorageError::RecoveryRequired)?;
                let committed =
                    port.read(&name, MAX_SNAPSHOT_BYTES)
                        .map_err(|error| match error {
                            StorageError::NotFound | StorageError::ResourceLimit => {
                                StorageError::RecoveryRequired
                            }
                            _ => StorageError::CommitUncertain,
                        })?;
                let committed_fingerprint: [u8; 32] = Sha256::digest(committed).into();
                if expected != committed_fingerprint {
                    return Err(StorageError::RecoveryRequired);
                }
                finish_committed(
                    port,
                    &index,
                    retired.as_ref().map_or(&[], BackupIndex::entries),
                    &pending_name,
                )?;
                if point.kind == kind && expected == fingerprint {
                    return Ok(point.clone());
                }
                None
            } else {
                if point.kind != kind {
                    return Err(StorageError::RecoveryRequired);
                }
                if expected != fingerprint {
                    return Err(StorageError::Conflict);
                }
                index = load_index(port, id, journal.limit())?;
                Some((point.clone(), retired))
            }
        }
        Err(StorageError::NotFound) => None,
        Err(error) => return Err(error),
    };
    if recovered.is_none()
        && let Some(previous) = index.reusable_snapshot(kind, now)
    {
        if port.length(
            &previous
                .file_name()
                .map_err(|_| StorageError::InvalidLocator)?,
            MAX_SNAPSHOT_BYTES,
        )? == 0
        {
            return Err(StorageError::RecoveryRequired);
        }
        port.check()?;
        return Ok(previous.clone());
    }
    let resuming = recovered.is_some();
    let (point, original_retirements) = if let Some(recovered) = recovered {
        recovered
    } else {
        (
            index
                .next_descriptor(kind, now)
                .map_err(|_| StorageError::ResourceLimit)?,
            None,
        )
    };
    let removed = index
        .plan_snapshot(&point, true)
        .map_err(|error| match error {
            BackupPlanError::Capacity => StorageError::ResourceLimit,
            BackupPlanError::InvalidDescriptor => StorageError::InvalidLocator,
        })?;
    if let Some(original) = original_retirements
        && (original.vault_id() != id || original.entries() != removed)
    {
        return Err(StorageError::RecoveryRequired);
    }
    if !resuming {
        let mut journal = identity;
        journal
            .add(point.clone())
            .map_err(|_| StorageError::InvalidLocator)?;
        let mut bytes = fingerprint.to_vec();
        bytes.extend(journal.encode().map_err(|_| StorageError::ResourceLimit)?);
        let mut retired = BackupIndex::new(id, limit).map_err(|_| StorageError::InvalidLocator)?;
        for entry in &removed {
            retired
                .add(entry.clone())
                .map_err(|_| StorageError::InvalidLocator)?;
        }
        bytes.push(b'\n');
        bytes.extend(retired.encode().map_err(|_| StorageError::ResourceLimit)?);
        port.check()?;
        port.create(&pending_name, &bytes)?;
    }
    port.sync()?;
    let name = point
        .file_name()
        .map_err(|_| StorageError::InvalidLocator)?;
    port.check()?;
    match port.create(&name, encrypted) {
        Ok(()) | Err(StorageError::Conflict) => verify(port, &name, encrypted)?,
        Err(error) => return Err(error),
    }
    port.sync()?;
    port.check()?;
    let index_name = format!("index-{id}.json");
    let encoded = index.encode().map_err(|_| StorageError::ResourceLimit)?;
    port.replace(&index_name, &encoded)
        .map_err(|_| StorageError::CommitUncertain)?;
    verify(port, &index_name, &encoded).map_err(|_| StorageError::CommitUncertain)?;
    finish_committed(port, &index, &removed, &pending_name)?;
    Ok(point)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{
        cell::{Cell, RefCell},
        collections::BTreeMap,
    };
    #[derive(Default)]
    struct MemoryPort {
        files: RefCell<BTreeMap<String, Vec<u8>>>,
        fail_index: Cell<bool>,
        fail_retire: Cell<bool>,
        revoked: Cell<bool>,
        revoke_after_snapshot: Cell<bool>,
    }
    impl BackupPort for MemoryPort {
        fn check(&self) -> Result<(), StorageError> {
            if self.revoked.get() {
                Err(StorageError::Unavailable)
            } else {
                Ok(())
            }
        }
        fn read(&self, name: &str, maximum: usize) -> Result<Vec<u8>, StorageError> {
            self.check()?;
            let files = self.files.borrow();
            let bytes = files.get(name).ok_or(StorageError::NotFound)?;
            if bytes.len() > maximum {
                return Err(StorageError::ResourceLimit);
            }
            Ok(bytes.clone())
        }
        fn length(&self, name: &str, maximum: usize) -> Result<u64, StorageError> {
            self.read(name, maximum).map(|bytes| bytes.len() as u64)
        }
        fn create(&self, name: &str, bytes: &[u8]) -> Result<(), StorageError> {
            self.check()?;
            let mut files = self.files.borrow_mut();
            if files.contains_key(name) {
                return Err(StorageError::Conflict);
            }
            files.insert(name.into(), bytes.into());
            if name.ends_with(".kdbx") && self.revoke_after_snapshot.replace(false) {
                self.revoked.set(true);
            }
            Ok(())
        }
        fn replace(&self, name: &str, bytes: &[u8]) -> Result<(), StorageError> {
            self.check()?;
            if self.fail_index.replace(false) {
                return Err(StorageError::Unavailable);
            }
            self.files.borrow_mut().insert(name.into(), bytes.into());
            Ok(())
        }
        fn remove(&self, name: &str) -> Result<(), StorageError> {
            self.check()?;
            if name.ends_with(".kdbx") && self.fail_retire.replace(false) {
                return Err(StorageError::Unavailable);
            }
            self.files
                .borrow_mut()
                .remove(name)
                .ok_or(StorageError::NotFound)
                .map(|_| ())
        }
        fn sync(&self) -> Result<(), StorageError> {
            self.check()
        }
    }
    const ID: &str = "0123456789abcdef";
    #[test]
    fn shared_daily_and_high_risk_decisions_use_the_same_port() {
        let port = MemoryPort::default();
        let first = ensure_snapshot(&port, ID, 1, 1, BackupKind::Automatic, b"first").unwrap();
        let before = port.files.borrow().clone();
        assert_eq!(
            ensure_snapshot(&port, ID, 1, 2, BackupKind::Automatic, b"later").unwrap(),
            first
        );
        assert_eq!(*port.files.borrow(), before);
        let risk = ensure_snapshot(&port, ID, 1, 3, BackupKind::HighRisk, b"risk").unwrap();
        assert_ne!(risk, first);
        assert_eq!(load_index(&port, ID, 1).unwrap().entries(), &[risk]);
        assert!(
            !port
                .files
                .borrow()
                .contains_key(&first.file_name().unwrap())
        );
    }
    #[test]
    fn shared_index_failure_retries_exact_ciphertext_without_another_point() {
        let port = MemoryPort::default();
        port.fail_index.set(true);
        assert_eq!(
            ensure_snapshot(&port, ID, 4, 1, BackupKind::HighRisk, b"first"),
            Err(StorageError::CommitUncertain)
        );
        assert_eq!(
            ensure_snapshot(&port, ID, 4, 2, BackupKind::HighRisk, b"foreign"),
            Err(StorageError::Conflict)
        );
        let saved = ensure_snapshot(&port, ID, 4, 3, BackupKind::HighRisk, b"first").unwrap();
        assert_eq!(saved.sequence, 1);
        assert_eq!(load_index(&port, ID, 4).unwrap().entries(), &[saved]);
    }
    #[test]
    fn shared_revocation_never_publishes_a_late_index() {
        let port = MemoryPort::default();
        port.revoke_after_snapshot.set(true);
        assert!(ensure_snapshot(&port, ID, 4, 1, BackupKind::Automatic, b"first").is_err());
        assert!(
            !port
                .files
                .borrow()
                .contains_key(&format!("index-{ID}.json"))
        );
        port.revoked.set(false);
        assert_eq!(
            ensure_snapshot(&port, ID, 4, 2, BackupKind::Automatic, b"first")
                .unwrap()
                .sequence,
            1
        );
    }
    #[test]
    fn shared_retirement_retry_preserves_the_committed_protection_point() {
        let port = MemoryPort::default();
        ensure_snapshot(&port, ID, 1, 1, BackupKind::HighRisk, b"old").unwrap();
        port.fail_retire.set(true);
        assert_eq!(
            ensure_snapshot(&port, ID, 1, 2, BackupKind::HighRisk, b"new"),
            Err(StorageError::CommitUncertain)
        );
        let saved = ensure_snapshot(&port, ID, 1, 3, BackupKind::HighRisk, b"new").unwrap();
        assert_eq!(saved.sequence, 2);
        assert_eq!(load_index(&port, ID, 1).unwrap().entries(), &[saved]);
        assert!(
            !port
                .files
                .borrow()
                .contains_key(&format!("pending-{ID}.json"))
        );
    }

    #[test]
    fn shared_rotation_keeps_old_backup_if_committed_replacement_is_missing() {
        let port = MemoryPort::default();
        let old = ensure_snapshot(&port, ID, 1, 1, BackupKind::HighRisk, b"old").unwrap();
        port.fail_retire.set(true);
        assert_eq!(
            ensure_snapshot(&port, ID, 1, 2, BackupKind::HighRisk, b"replacement"),
            Err(StorageError::CommitUncertain)
        );
        let committed = load_index(&port, ID, 1).unwrap();
        let replacement = committed.entries()[0].file_name().unwrap();
        port.files.borrow_mut().remove(&replacement);

        assert_eq!(
            ensure_snapshot(&port, ID, 1, 3, BackupKind::Automatic, b"another request"),
            Err(StorageError::RecoveryRequired)
        );
        assert!(port.files.borrow().contains_key(&old.file_name().unwrap()));
        assert!(
            port.files
                .borrow()
                .contains_key(&format!("pending-{ID}.json"))
        );
    }
}
