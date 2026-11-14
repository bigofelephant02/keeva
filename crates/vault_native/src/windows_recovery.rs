use crate::api::{BridgeRecoveryState, BridgeRecoveryStateError as Error};
use crate::{Status, guard, hosts};
use sha2::{Digest, Sha256};
use std::{
    collections::BTreeMap, fs::File, io::Read, os::windows::fs::OpenOptionsExt, path::PathBuf,
    sync::Mutex,
};
use vault_application::{
    allocate_handle,
    save::{RecoveryBlob, RecoveryId},
    storage::{
        ConditionalReplace, EncryptedSnapshot, MAX_SNAPSHOT_BYTES, StorageCapabilities,
        StorageError, StorageProvider, StorageVersion,
    },
};

struct Lease {
    owner: u64,
    source: u64,
    epoch: u64,
    generation: u64,
    directory: PathBuf,
    id: RecoveryId,
}

static LEASES: Mutex<BTreeMap<u64, Lease>> = Mutex::new(BTreeMap::new());

pub fn clear(owner: u64) {
    LEASES
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .retain(|_, lease| lease.owner != owner);
}

/// Both paths are UTF-8 buffers supplied by the native host.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_windows_recovery_read_scope_register(
    owner: u64,
    source: u64,
    directory: *const u8,
    directory_len: usize,
    selected: *const u8,
    selected_len: usize,
    out: *mut u64,
) -> u32 {
    guard(|| {
        if out.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe { out.write(0) };
        let path = |pointer, length| {
            let bytes = unsafe { crate::bytes(pointer, length, 128 * 1024)? };
            let value = std::str::from_utf8(bytes).map_err(|_| Status::InvalidArgument)?;
            if !std::path::Path::new(value).is_absolute() {
                return Err(Status::InvalidArgument);
            }
            Ok(PathBuf::from(value))
        };
        let directory = path(directory, directory_len)?;
        let selected = path(selected, selected_len)?
            .canonicalize()
            .map_err(|_| Status::NotFound)?;
        let id = RecoveryId::new(Sha256::digest(selected.as_os_str().as_encoded_bytes()).into())
            .map_err(|_| Status::InvalidArgument)?;
        let mut leases = LEASES.lock().map_err(|_| Status::Internal)?;
        let state = hosts()
            .get(owner)
            .map_err(Status::from)?
            .host_snapshot()
            .map_err(Status::from)?;
        let entry = state
            .sources
            .iter()
            .find(|entry| entry.handle == source)
            .ok_or(Status::InvalidHandle)?;
        if entry.read_pending || !entry.has_snapshot {
            return Err(Status::Conflict);
        }
        if leases.len() >= 16 && !leases.values().any(|lease| lease.owner == owner) {
            return Err(Status::ResourceLimit);
        }
        let handle = allocate_handle().map_err(Status::from)?;
        leases.retain(|_, lease| lease.owner != owner);
        leases.insert(
            handle,
            Lease {
                owner,
                source,
                epoch: entry.epoch,
                generation: state.generation,
                directory,
                id,
            },
        );
        unsafe { out.write(handle) };
        Ok(())
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn kl_recovery_read_scope_unregister(owner: u64, registration: u64) -> u32 {
    guard(|| {
        let mut leases = LEASES.lock().map_err(|_| Status::Internal)?;
        if leases
            .get(&registration)
            .is_none_or(|lease| lease.owner != owner)
        {
            return Err(Status::InvalidHandle);
        }
        leases.remove(&registration);
        Ok(())
    })
}

struct RecoveryDirectory(PathBuf);

impl StorageProvider for RecoveryDirectory {
    fn capabilities(&self) -> StorageCapabilities {
        StorageCapabilities {
            read_only: true,
            atomic_publish: false,
            create_no_replace: false,
            conditional_replace: ConditionalReplace::Unsupported,
            file_and_directory_sync: false,
            power_loss_durability_verified: false,
        }
    }

    fn read_snapshot(&self, name: &str) -> Result<EncryptedSnapshot, StorageError> {
        // Keep the directory and record open without delete sharing while reading.
        let directory = std::fs::OpenOptions::new()
            .read(true)
            .share_mode(1)
            .custom_flags(0x02000000 | 0x00200000)
            .open(&self.0)
            .map_err(|_| StorageError::Unavailable)?;
        if !directory.metadata().is_ok_and(|m| {
            m.is_dir()
                && !m.is_symlink()
                && std::os::windows::fs::MetadataExt::file_attributes(&m) & 0x400 == 0
        }) {
            return Err(StorageError::Unavailable);
        }
        let file: File = std::fs::OpenOptions::new()
            .read(true)
            .share_mode(1)
            .custom_flags(0x00200000)
            .open(self.0.join(name))
            .map_err(|error| {
                if error.kind() == std::io::ErrorKind::NotFound {
                    StorageError::NotFound
                } else {
                    StorageError::Unavailable
                }
            })?;
        let metadata = file.metadata().map_err(|_| StorageError::Unavailable)?;
        if !metadata.is_file()
            || std::os::windows::fs::MetadataExt::file_attributes(&metadata) & 0x400 != 0
        {
            return Err(StorageError::Unavailable);
        }
        if metadata.len() > MAX_SNAPSHOT_BYTES as u64 {
            return Err(StorageError::ResourceLimit);
        }
        let mut bytes = Vec::with_capacity(metadata.len() as usize);
        file.take(MAX_SNAPSHOT_BYTES as u64 + 1)
            .read_to_end(&mut bytes)
            .map_err(|_| StorageError::Unavailable)?;
        if bytes.len() as u64 != metadata.len() {
            return Err(StorageError::Conflict);
        }
        Ok(EncryptedSnapshot {
            bytes,
            version: StorageVersion(0),
        })
    }

    fn commit(
        &self,
        _: &str,
        _: &[u8],
        _: Option<StorageVersion>,
    ) -> Result<StorageVersion, StorageError> {
        Err(StorageError::ReadOnly)
    }
}

pub fn query(owner: u64, source: u64, registration: u64) -> Result<BridgeRecoveryState, Error> {
    let leases = LEASES.lock().map_err(|_| Error::Internal)?;
    let lease = leases
        .get(&registration)
        .filter(|lease| lease.owner == owner && lease.source == source)
        .ok_or(Error::InvalidHandle)?;
    let host = hosts().get(owner).map_err(|_| Error::InvalidHandle)?;
    let disposition = host
        .with_source_snapshot(source, lease.epoch, lease.generation, |observed| {
            let id = lease
                .id
                .bytes()
                .iter()
                .map(|byte| format!("{byte:02x}"))
                .collect::<String>();
            let directory = RecoveryDirectory(lease.directory.clone());
            let record =
                RecoveryBlob::read(&directory, &format!("recovery-{id}.klr")).map(|(blob, _)| blob);
            crate::recovery_inspection::inspect(record, lease.id, observed)
                .map(|(disposition, _)| disposition)
                .map_err(|status| match status {
                    Status::ResourceLimit => Error::ResourceLimit,
                    Status::RecoveryRequired => Error::RecoveryRequired,
                    Status::Conflict => Error::Conflict,
                    _ => Error::StorageUnavailable,
                })
        })
        .map_err(|_| Error::StaleEpoch)??;
    if hosts().get(owner).is_err() {
        return Err(Error::InvalidHandle);
    }
    Ok(BridgeRecoveryState {
        host: owner,
        source,
        source_epoch: lease.epoch,
        registration,
        disposition,
    })
}
