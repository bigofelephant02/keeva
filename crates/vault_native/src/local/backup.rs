//! Synchronous backup IO under one explicitly borrowed Native directory scope.
use super::*;
use vault_storage::backup::{BackupError, BackupWorkspace};

fn status(error: BackupError) -> Status {
    match error {
        BackupError::Io => Status::StorageUnavailable,
        other => backup_status(other),
    }
}
fn list(workspace: &BackupWorkspace<'_>) -> Result<Vec<u8>, Status> {
    let index = workspace.load_index().map_err(status)?;
    let values: Vec<_> = index.entries().iter().map(|entry| {
        let name = entry.file_name().map_err(|_| Status::InvalidArgument)?;
        let bytes = workspace.snapshot_size(&name).map_err(status)?;
        Ok(serde_json::json!({ "name": name, "bytes": bytes, "unixSeconds": entry.unix_seconds,
            "kind": match entry.kind {
                vault_application::backup::BackupKind::Automatic => "automatic",
                vault_application::backup::BackupKind::HighRisk => "highRisk",
                vault_application::backup::BackupKind::Manual => return Err(Status::InvalidArgument),
            } }))
    }).collect::<Result<_, Status>>()?;
    serde_json::to_vec(&values).map_err(|_| Status::Internal)
}

/// # Safety
/// Borrow the complete scope/callbacks and bounded identity for this call only;
/// out_due is writable and nonaliasing. No descriptor is retained or duplicated.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_backup_scope_due(
    directory: KlLocalScope,
    vault_id: *const u8,
    vault_id_len: usize,
    limit: u32,
    now: u64,
    out_due: *mut u32,
) -> u32 {
    guard(|| {
        if out_due.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe {
            out_due.write(0);
        }
        if limit > 100 {
            return Err(Status::InvalidArgument);
        }
        let vault = unsafe { text(vault_id, vault_id_len, 32)? };
        let (fd, fence) = unsafe { scope(directory)? };
        (|| {
            let workspace =
                BackupWorkspace::bind(fd, &fence, vault, limit as usize).map_err(status)?;
            let due = workspace.automatic_due(now).map_err(status)?;
            fence.check().map_err(|_| Status::StaleEpoch)?;
            unsafe {
                out_due.write(u32::from(due));
            }
            Ok(())
        })()
        .map_err(|error| fence.error(error))
    })
}

/// # Safety
/// Scope and inputs stay live synchronously; bounded JSON buffer/probe contract.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_backup_scope_list(
    directory: KlLocalScope,
    vault_id: *const u8,
    vault_id_len: usize,
    limit: u32,
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    guard(|| {
        if out_len.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe {
            out_len.write(0);
        }
        if limit > 100 {
            return Err(Status::InvalidArgument);
        }
        let vault = unsafe { text(vault_id, vault_id_len, 32)? };
        let (fd, fence) = unsafe { scope(directory)? };
        unsafe {
            json_output_limited(buffer, capacity, out_len, 64 * 1024, || {
                let workspace =
                    BackupWorkspace::bind(fd, &fence, vault, limit as usize).map_err(status)?;
                let bytes = list(&workspace)?;
                fence.check().map_err(|_| Status::StaleEpoch)?;
                Ok(bytes)
            })
        }
        .map_err(|error| fence.error(error))
    })
}

/// # Safety
/// Complete live scope; payload <=32MiB. Require >=256 writable output bytes
/// before any IO so BUFFER_TOO_SMALL cannot create a second snapshot on retry.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_backup_scope_create(
    directory: KlLocalScope,
    vault_id: *const u8,
    vault_id_len: usize,
    limit: u32,
    now: u64,
    high_risk: u32,
    payload: *const u8,
    payload_len: usize,
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    guard(|| {
        if out_len.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe {
            out_len.write(0);
        }
        if buffer.is_null() || capacity < 256 {
            return Err(Status::BufferTooSmall);
        }
        if limit == 0 || limit > 100 || high_risk > 1 {
            return Err(Status::InvalidArgument);
        }
        let vault = unsafe { text(vault_id, vault_id_len, 32)? };
        let bytes = unsafe { bytes(payload, payload_len, 32 * 1024 * 1024)? };
        let (fd, fence) = unsafe { scope(directory)? };
        (|| {
            let workspace =
                BackupWorkspace::bind(fd, &fence, vault, limit as usize).map_err(status)?;
            let kind = if high_risk == 1 {
                vault_application::backup::BackupKind::HighRisk
            } else {
                vault_application::backup::BackupKind::Automatic
            };
            let name = workspace
                .ensure_snapshot(now, kind, bytes)
                .map_err(status)?
                .file_name()
                .map_err(|_| Status::InvalidArgument)?;
            fence.check().map_err(|_| Status::CommitUncertain)?;
            unsafe {
                std::ptr::copy_nonoverlapping(name.as_ptr(), buffer, name.len());
                out_len.write(name.len());
            }
            Ok(())
        })()
        .map_err(|error| fence.error(error))
    })
}

/// # Safety
/// Complete live scope and borrowed bounded name/password. Authenticate before
/// returning name/count only; no plaintext model, fields or credentials escape.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_backup_scope_verify(
    directory: KlLocalScope,
    vault_id: *const u8,
    vault_id_len: usize,
    limit: u32,
    name: *const u8,
    name_len: usize,
    password: *const u8,
    password_len: usize,
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    guard(|| {
        if out_len.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe {
            out_len.write(0);
        }
        if limit > 100 {
            return Err(Status::InvalidArgument);
        }
        let vault = unsafe { text(vault_id, vault_id_len, 32)? };
        let name = unsafe { text(name, name_len, 256)? };
        let password = unsafe { text(password, password_len, 1024)? };
        let (fd, fence) = unsafe { scope(directory)? };
        unsafe {
            json_output_limited(buffer, capacity, out_len, 2048, || {
                let workspace =
                    BackupWorkspace::bind(fd, &fence, vault, limit as usize).map_err(status)?;
                let encrypted = workspace.read_snapshot(name).map_err(status)?;
                let verifier = CoreHost::default();
                let token = verifier
                    .unlock(&KdbxCodec, &encrypted, password)
                    .map_err(Status::from)?;
                let name = verifier.vault_name(token).map_err(Status::from)?;
                let total = verifier.page(token, 0, 1).map_err(Status::from)?.total;
                let _ = verifier.lock(token.handle);
                fence.check().map_err(|_| Status::StaleEpoch)?;
                serde_json::to_vec(&serde_json::json!({ "name": name, "total": total }))
                    .map_err(|_| Status::Internal)
            })
        }
        .map_err(|error| fence.error(error))
    })
}

/// # Safety
/// Legacy two-directory ABI refuses without filesystem IO. No input pointer
/// or callback is dereferenced. Use kl_local_restore_backup_recovery.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_restore_backup_scope(
    host_handle: u64,
    handle: u64,
    vault: KlLocalScope,
    backups: KlLocalScope,
    vault_id: *const u8,
    vault_id_len: usize,
    limit: u32,
    name: *const u8,
    name_len: usize,
    password: *const u8,
    password_len: usize,
) -> u32 {
    let _ = (
        vault,
        backups,
        vault_id,
        vault_id_len,
        name,
        name_len,
        password,
        password_len,
    );
    guard(|| {
        if limit == 0 || limit > 100 {
            return Err(Status::InvalidArgument);
        }
        let c = context(host_handle, handle)?;
        RestoreOperation::new(&c)?.complete(Err(Status::RecoveryRequired))
    })
}

/// # Safety
/// All three complete scopes and bounded inputs remain borrowed synchronously.
/// Recovery directory must be the one bound to this local context. No scope is retained.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_restore_backup_recovery(
    host_handle: u64,
    handle: u64,
    vault: KlLocalScope,
    backups: KlLocalScope,
    recovery: KlLocalScope,
    vault_id: *const u8,
    vault_id_len: usize,
    limit: u32,
    name: *const u8,
    name_len: usize,
    password: *const u8,
    password_len: usize,
) -> u32 {
    guard(|| {
        if limit == 0 || limit > 100 {
            return Err(Status::InvalidArgument);
        }
        let c = context(host_handle, handle)?;
        let operation = RestoreOperation::new(&c)?;
        let result = (|| {
            let vault_id = unsafe { text(vault_id, vault_id_len, 32)? };
            let name = unsafe { text(name, name_len, 256)? };
            let password = unsafe { text(password, password_len, 1024)? };
            let (fd, mut fence) = unsafe { scope(backups)? };
            fence.restore = Some((c.host.clone(), operation.ticket));
            (|| {
                let workspace =
                    BackupWorkspace::bind(fd, &fence, vault_id, limit as usize).map_err(status)?;
                unsafe {
                    restore_backup(
                        &c,
                        operation.ticket,
                        vault,
                        recovery,
                        &workspace,
                        RestoreBackupSelection {
                            name,
                            password,
                            expected: None,
                        },
                    )
                }
            })()
            .map_err(|error| fence.error(error))
        })();
        operation.complete(result)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{fs::File, os::fd::AsRawFd, sync::atomic::AtomicBool};
    struct Grant {
        live: AtomicBool,
        revoke_on_publication: AtomicBool,
    }
    unsafe extern "C" fn check(raw: *mut c_void) -> u32 {
        let grant = unsafe { &*raw.cast::<Grant>() };
        if grant.live.load(Ordering::SeqCst) {
            0
        } else {
            Status::StaleEpoch as u32
        }
    }
    unsafe extern "C" fn publish(raw: *mut c_void, action: Action, pending: *mut c_void) -> u32 {
        if unsafe { check(raw) } != 0 {
            return Status::StaleEpoch as u32;
        }
        let result = unsafe { action(pending) };
        if result == 0 {
            let grant = unsafe { &*raw.cast::<Grant>() };
            if grant.revoke_on_publication.load(Ordering::SeqCst) {
                grant.live.store(false, Ordering::SeqCst);
            }
        }
        result
    }
    fn granted(file: &File, grant: &Grant) -> KlLocalScope {
        KlLocalScope {
            descriptor: file.as_raw_fd(),
            reserved: 0,
            callbacks: KlLocalCallbacks {
                context: std::ptr::from_ref(grant).cast_mut().cast(),
                check: Some(check),
                publish: Some(publish),
                io_denied: None,
            },
        }
    }
    #[test]
    fn scoped_backup_contract_preflights_output_isolates_names_and_clears_revoked_results() {
        let directory = tempfile::tempdir().unwrap();
        let file = File::open(directory.path()).unwrap();
        let grant = Grant {
            live: AtomicBool::new(true),
            revoke_on_publication: AtomicBool::new(false),
        };
        let scope = granted(&file, &grant);
        let vault = b"0123456789abcdef";
        let other = b"fedcba9876543210";
        let bytes = b"synthetic encrypted bytes";
        let mut buffer = [0u8; 4096];
        let mut length = 999;
        assert_eq!(
            unsafe {
                kl_backup_scope_create(
                    scope,
                    vault.as_ptr(),
                    vault.len(),
                    3,
                    1,
                    0,
                    bytes.as_ptr(),
                    bytes.len(),
                    buffer.as_mut_ptr(),
                    1,
                    &mut length,
                )
            },
            Status::BufferTooSmall as u32
        );
        assert_eq!(length, 0);
        assert_eq!(std::fs::read_dir(directory.path()).unwrap().count(), 0);
        let mut due = 999;
        assert_eq!(
            unsafe { kl_backup_scope_due(scope, vault.as_ptr(), vault.len(), 3, 1, &mut due) },
            0
        );
        assert_eq!(due, 1);
        assert_eq!(
            unsafe {
                kl_backup_scope_create(
                    scope,
                    vault.as_ptr(),
                    vault.len(),
                    3,
                    1,
                    0,
                    bytes.as_ptr(),
                    bytes.len(),
                    buffer.as_mut_ptr(),
                    buffer.len(),
                    &mut length,
                )
            },
            0
        );
        let name = buffer[..length].to_vec();
        assert_eq!(
            unsafe { kl_backup_scope_due(scope, vault.as_ptr(), vault.len(), 3, 1, &mut due) },
            0
        );
        assert_eq!(due, 0);
        assert_eq!(
            unsafe {
                kl_backup_scope_list(
                    scope,
                    other.as_ptr(),
                    other.len(),
                    3,
                    buffer.as_mut_ptr(),
                    buffer.len(),
                    &mut length,
                )
            },
            0
        );
        assert_eq!(&buffer[..length], b"[]");
        let password = b"synthetic-only";
        assert_eq!(
            unsafe {
                kl_backup_scope_verify(
                    scope,
                    other.as_ptr(),
                    other.len(),
                    3,
                    name.as_ptr(),
                    name.len(),
                    password.as_ptr(),
                    password.len(),
                    buffer.as_mut_ptr(),
                    buffer.len(),
                    &mut length,
                )
            },
            Status::InvalidArgument as u32
        );
        assert_eq!(length, 0);
        grant.live.store(false, Ordering::SeqCst);
        due = 999;
        assert_eq!(
            unsafe { kl_backup_scope_due(scope, vault.as_ptr(), vault.len(), 3, 1, &mut due) },
            Status::StaleEpoch as u32
        );
        assert_eq!(due, 0);
        length = 999;
        assert_eq!(
            unsafe {
                kl_backup_scope_list(
                    scope,
                    vault.as_ptr(),
                    vault.len(),
                    3,
                    buffer.as_mut_ptr(),
                    buffer.len(),
                    &mut length,
                )
            },
            Status::StaleEpoch as u32
        );
        assert_eq!(length, 0);
        assert!(file.metadata().unwrap().is_dir());
    }
    #[test]
    fn scoped_backup_does_not_downgrade_published_uncertainty_to_revocation() {
        let directory = tempfile::tempdir().unwrap();
        let file = File::open(directory.path()).unwrap();
        let grant = Grant {
            live: AtomicBool::new(true),
            revoke_on_publication: AtomicBool::new(false),
        };
        let scope = granted(&file, &grant);
        let vault = b"0123456789abcdef";
        let mut due = 0;
        assert_eq!(
            unsafe { kl_backup_scope_due(scope, vault.as_ptr(), vault.len(), 3, 1, &mut due) },
            0
        );
        grant.revoke_on_publication.store(true, Ordering::SeqCst);
        let bytes = b"synthetic encrypted bytes";
        let mut output = [0u8; 256];
        let mut length = 999;
        assert_eq!(
            unsafe {
                kl_backup_scope_create(
                    scope,
                    vault.as_ptr(),
                    vault.len(),
                    3,
                    1,
                    0,
                    bytes.as_ptr(),
                    bytes.len(),
                    output.as_mut_ptr(),
                    output.len(),
                    &mut length,
                )
            },
            Status::CommitUncertain as u32
        );
        assert_eq!(length, 0);
        let index = std::fs::read(directory.path().join("index-0123456789abcdef.json")).unwrap();
        let index = vault_application::backup::BackupIndex::decode(&index).unwrap();
        assert_eq!(index.entries().len(), 1);
        assert_eq!(
            std::fs::read(
                directory
                    .path()
                    .join(index.entries()[0].file_name().unwrap())
            )
            .unwrap(),
            bytes
        );
    }

    #[test]
    fn scoped_backup_requires_complete_callbacks_before_touching_the_descriptor() {
        let callbacks = KlLocalCallbacks {
            context: std::ptr::null_mut(),
            check: None,
            publish: None,
            io_denied: None,
        };
        let scope = KlLocalScope {
            descriptor: -1,
            reserved: 0,
            callbacks,
        };
        let vault = b"0123456789abcdef";
        let mut due = 999;
        assert_eq!(
            unsafe { kl_backup_scope_due(scope, vault.as_ptr(), vault.len(), 3, 1, &mut due) },
            Status::InvalidArgument as u32
        );
        assert_eq!(due, 0);
    }
}
