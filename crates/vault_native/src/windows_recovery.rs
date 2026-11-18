use crate::api::{BridgeRecoveryState, BridgeRecoveryStateError as Error};
use crate::{Status, guard, hosts};
use sha2::{Digest, Sha256};
use std::{
    collections::BTreeMap,
    io::Read,
    path::{Path, PathBuf},
    sync::{Arc, Mutex},
};
use vault_application::{
    allocate_handle,
    save::{RecoveryBlob, RecoveryId},
};

pub(crate) fn recovery_id_for_checked_path(path: &Path) -> Result<RecoveryId, Status> {
    RecoveryId::new(Sha256::digest(path.as_os_str().as_encoded_bytes()).into())
        .map_err(|_| Status::InvalidArgument)
}

struct Lease {
    owner: u64,
    source: u64,
    epoch: u64,
    generation: u64,
    directory: PathBuf,
    original: PathBuf,
    cleanup: bool,
    id: RecoveryId,
    active: Mutex<bool>,
}

impl Lease {
    fn keep_other_host(&self, owner: u64) -> bool {
        if self.owner != owner {
            return true;
        }
        self.revoke();
        false
    }

    fn revoke(&self) {
        *self
            .active
            .lock()
            .unwrap_or_else(|error| error.into_inner()) = false;
    }
}

static LEASES: Mutex<BTreeMap<u64, Arc<Lease>>> = Mutex::new(BTreeMap::new());

pub fn clear(owner: u64) {
    LEASES
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .retain(|_, lease| lease.keep_other_host(owner));
}

pub(crate) fn clear_source(owner: u64, source: u64) {
    LEASES
        .lock()
        .unwrap_or_else(|error| error.into_inner())
        .retain(|_, lease| lease.source != source || lease.keep_other_host(owner));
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
    unsafe {
        register_scope(
            owner,
            source,
            directory,
            directory_len,
            selected,
            selected_len,
            out,
            false,
        )
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_windows_recovery_cleanup_scope_register(
    owner: u64,
    source: u64,
    directory: *const u8,
    directory_len: usize,
    selected: *const u8,
    selected_len: usize,
    out: *mut u64,
) -> u32 {
    unsafe {
        register_scope(
            owner,
            source,
            directory,
            directory_len,
            selected,
            selected_len,
            out,
            true,
        )
    }
}

#[allow(clippy::too_many_arguments)]
unsafe fn register_scope(
    owner: u64,
    source: u64,
    directory: *const u8,
    directory_len: usize,
    selected: *const u8,
    selected_len: usize,
    out: *mut u64,
    cleanup: bool,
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
        let _original = crate::document_entry::open_checked_path(owner, source, &selected)?;
        let id = recovery_id_for_checked_path(&selected)?;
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
        leases.retain(|_, lease| lease.keep_other_host(owner));
        leases.insert(
            handle,
            Arc::new(Lease {
                owner,
                source,
                epoch: entry.epoch,
                generation: state.generation,
                directory,
                original: selected,
                cleanup,
                id,
                active: Mutex::new(true),
            }),
        );
        unsafe { out.write(handle) };
        Ok(())
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn kl_recovery_read_scope_unregister(owner: u64, registration: u64) -> u32 {
    guard(|| {
        let mut leases = LEASES.lock().map_err(|_| Status::Internal)?;
        let lease = leases
            .get(&registration)
            .filter(|lease| lease.owner == owner)
            .ok_or(Status::InvalidHandle)?;
        lease.revoke();
        leases.remove(&registration);
        Ok(())
    })
}

pub fn query(owner: u64, source: u64, registration: u64) -> Result<BridgeRecoveryState, Error> {
    let lease = LEASES
        .lock()
        .map_err(|_| Error::Internal)?
        .get(&registration)
        .filter(|lease| lease.owner == owner && lease.source == source && !lease.cleanup)
        .cloned()
        .ok_or(Error::InvalidHandle)?;
    let host = hosts().get(owner).map_err(|_| Error::InvalidHandle)?;
    let original = crate::document_entry::open_checked_path(owner, source, &lease.original)
        .map_err(|error| match error {
            Status::Conflict => Error::Conflict,
            _ => Error::Internal,
        })?;
    let disposition = host
        .with_source_snapshot(source, lease.epoch, lease.generation, |observed| {
            let directory = vault_storage::windows_recovery::RecoveryDirectory {
                directory: &lease.directory,
                id: lease.id,
            };
            let record =
                RecoveryBlob::read(&directory, &lease.id.file_name()).map(|(blob, _)| blob);
            if record.is_ok() && !matches_snapshot(&original, observed)? {
                return Err(Error::Conflict);
            }
            crate::recovery_inspection::inspect(record, lease.id, observed)
                .map(|(disposition, _)| disposition)
                .map_err(|status| match status {
                    Status::ResourceLimit => Error::ResourceLimit,
                    Status::RecoveryRequired => Error::RecoveryRequired,
                    Status::Conflict => Error::Conflict,
                    _ => Error::StorageUnavailable,
                })
        })
        .map_err(|failure| match failure {
            vault_domain::CoreError::InvalidHandle => Error::InvalidHandle,
            vault_domain::CoreError::StaleEpoch => Error::StaleEpoch,
            vault_domain::CoreError::Conflict => Error::Conflict,
            vault_domain::CoreError::NotFound => Error::NotFound,
            vault_domain::CoreError::ResourceLimit => Error::ResourceLimit,
            _ => Error::Internal,
        })?;
    if hosts().get(owner).is_err()
        || !LEASES
            .lock()
            .map_err(|_| Error::Internal)?
            .contains_key(&registration)
    {
        return Err(Error::InvalidHandle);
    }
    Ok(BridgeRecoveryState {
        host: owner,
        source,
        source_epoch: lease.epoch,
        registration,
        disposition: disposition?,
    })
}

fn matches_snapshot(mut file: &std::fs::File, observed: &[u8]) -> Result<bool, Error> {
    if file
        .metadata()
        .map_err(|_| Error::StorageUnavailable)?
        .len()
        != observed.len() as u64
    {
        return Ok(false);
    }
    let mut buffer = [0; 64 * 1024];
    for expected in observed.chunks(buffer.len()) {
        let actual = &mut buffer[..expected.len()];
        file.read_exact(actual)
            .map_err(|_| Error::StorageUnavailable)?;
        if actual != expected {
            return Ok(false);
        }
    }
    Ok(true)
}

pub(crate) fn cleanup(
    owner: u64,
    source: u64,
    registration: u64,
) -> Result<crate::api::BridgeRecoveryCleanupResult, crate::api::BridgeRecoveryCleanupError> {
    use crate::api::{BridgeRecoveryCleanupError as Failure, BridgeRecoveryCleanupResult};
    use vault_application::storage::StorageError;
    use vault_storage::windows_recovery::RecoveryDirectory;

    let lease = LEASES
        .lock()
        .map_err(|_| Failure::Internal)?
        .get(&registration)
        .filter(|lease| lease.owner == owner && lease.source == source && lease.cleanup)
        .cloned()
        .ok_or(Failure::InvalidHandle)?;
    let host = hosts().get(owner).map_err(|_| Failure::InvalidHandle)?;
    let directory = RecoveryDirectory {
        directory: &lease.directory,
        id: lease.id,
    };
    let (record, _) =
        RecoveryBlob::read(&directory, &lease.id.file_name()).map_err(cleanup_error)?;
    let ticket = host
        .prepare_recovery_retirement(source, lease.epoch, lease.generation)
        .map_err(|error| match error {
            vault_domain::CoreError::Conflict => Failure::Conflict,
            _ => Failure::StaleEpoch,
        })?;
    let retired = directory.retire_saved(
        &host,
        ticket,
        &lease.original,
        record.fingerprint(),
        &lease.active,
        |file| {
            crate::document_entry::check_open_file(owner, source, &lease.original, file)
                .map_err(|_| StorageError::Conflict)
        },
    );
    let epoch = host.finish_recovery_retirement(ticket);
    retired.map_err(cleanup_error)?;
    let source_epoch = epoch.map_err(|_| Failure::CommitUncertain)?;
    return Ok(BridgeRecoveryCleanupResult {
        host: owner,
        source,
        registration,
        source_epoch,
    });

    fn cleanup_error(error: StorageError) -> Failure {
        match error {
            StorageError::Conflict => Failure::Conflict,
            StorageError::NotFound => Failure::NotFound,
            StorageError::ResourceLimit => Failure::ResourceLimit,
            StorageError::RecoveryRequired => Failure::RecoveryRequired,
            StorageError::CommitUncertain => Failure::CommitUncertain,
            StorageError::InvalidLocator => Failure::InvalidArgument,
            _ => Failure::StorageUnavailable,
        }
    }
}

#[cfg(test)]
mod cleanup_tests {
    use super::*;
    use crate::api::{BridgeRecoveryCleanupError, cleanup_saved_recovery};
    use vault_application::{
        CoreHost, UnlockCredentials,
        creation::NewVaultCodec,
        storage::{EncryptedSnapshot, StorageVersion},
    };
    use vault_kdbx::{EditableKdbxCodec, NewKdbxVault};

    #[test]
    fn snapshot_comparison_detects_a_same_length_change_after_the_first_chunk() {
        let directory = tempfile::tempdir().unwrap();
        let path = directory.path().join("synthetic.bin");
        let mut bytes = vec![0; 64 * 1024 + 1];
        std::fs::write(&path, &bytes).unwrap();
        assert!(matches_snapshot(&std::fs::File::open(&path).unwrap(), &bytes).unwrap());
        *bytes.last_mut().unwrap() = 1;
        assert!(!matches_snapshot(&std::fs::File::open(&path).unwrap(), &bytes).unwrap());
    }

    #[test]
    fn cleanup_requires_its_own_lease_and_retires_a_saved_record() {
        let _guard = crate::ABI_TEST_GATE.lock().unwrap();
        let directory = tempfile::tempdir().unwrap();
        let path = directory.path().join("synthetic.kdbx");
        let credentials = UnlockCredentials {
            password: Some("fixture-only"),
            keyfile: None,
        };
        let original = NewKdbxVault.create("Synthetic", credentials).unwrap();
        std::fs::write(&path, &original).unwrap();
        let canonical = path.canonicalize().unwrap();
        let id = RecoveryId::new(Sha256::digest(canonical.as_os_str().as_encoded_bytes()).into())
            .unwrap();
        let editor = CoreHost::default();
        let token = editor
            .unlock(&EditableKdbxCodec, &original, "fixture-only")
            .unwrap();
        let binding = editor
            .save_attach_formal(
                token,
                &EncryptedSnapshot {
                    bytes: original,
                    version: StorageVersion(1),
                },
            )
            .unwrap();
        let store = vault_storage::windows_recovery::WindowsRecoveryStore {
            directory: directory.path(),
        };
        let (plan, _) = editor
            .create_entry_recoverable_revision(
                token,
                binding,
                vault_domain::VaultMutation::CreateEntry {
                    group: None,
                    fields: &[],
                    tags: &[],
                    attachments: &[],
                },
                id,
                &store,
                0,
            )
            .unwrap();
        std::fs::write(&path, plan.encrypted()).unwrap();
        let owner = crate::api::create_document_host().unwrap();
        let source = crate::document_entry::open(owner, path.to_str().unwrap()).unwrap();
        let root = directory.path().to_str().unwrap().as_bytes();
        let selected = path.to_str().unwrap().as_bytes();
        let register = |source, cleanup| {
            let mut handle = 0;
            let status = unsafe {
                register_scope(
                    owner,
                    source,
                    root.as_ptr(),
                    root.len(),
                    selected.as_ptr(),
                    selected.len(),
                    &mut handle,
                    cleanup,
                )
            };
            assert_eq!(status, 0);
            handle
        };
        let reading = register(source, false);
        assert!(matches!(
            cleanup_saved_recovery(owner, source, reading),
            Err(BridgeRecoveryCleanupError::InvalidHandle)
        ));
        assert!(matches!(
            query(owner, source, reading).unwrap().disposition,
            crate::api::BridgeRecoveryDisposition::AlreadySaved
        ));
        let cleanup = register(source, true);
        assert!(matches!(
            query(owner, source, cleanup),
            Err(Error::InvalidHandle)
        ));
        let moved = directory.path().join("previous.kdbx");
        std::fs::rename(&path, &moved).unwrap();
        std::fs::copy(&moved, &path).unwrap();
        assert!(matches!(
            cleanup_saved_recovery(owner, source, cleanup),
            Err(BridgeRecoveryCleanupError::Conflict)
        ));
        assert!(directory.path().join(id.file_name()).exists());
        assert_eq!(kl_recovery_read_scope_unregister(owner, cleanup), 0);
        std::fs::remove_file(&path).unwrap();
        std::fs::rename(moved, &path).unwrap();
        let source = crate::document_entry::open(owner, path.to_str().unwrap()).unwrap();
        let cleanup = register(source, true);
        let result = cleanup_saved_recovery(owner, source, cleanup).unwrap();
        assert_eq!(result.registration, cleanup);
        assert_eq!(kl_recovery_read_scope_unregister(owner, cleanup), 0);
        let reading = register(source, false);
        let state = query(owner, source, reading).unwrap();
        assert_eq!(state.source_epoch, result.source_epoch);
        assert!(matches!(
            state.disposition,
            crate::api::BridgeRecoveryDisposition::None
        ));
        assert_eq!(kl_recovery_read_scope_unregister(owner, reading), 0);
        let opened =
            crate::typed_unlock::attempts::unlock_and_claim(owner, source, "fixture-only", false)
                .unwrap();
        assert!(!opened.editable);
        assert!(!directory.path().join(id.file_name()).exists());
        assert_eq!(std::fs::read(&path).unwrap(), plan.encrypted());
        crate::api::close_document_host(owner).unwrap();
    }
}
