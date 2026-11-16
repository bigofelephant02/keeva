use crate::{Status, guard};

/// Writers can only be returned for an existing host and session registration.
/// Both output pointers must be writable and distinct.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_windows_save_scope_identity(
    host: u64,
    session: u64,
    epoch: u64,
    writer: *mut u64,
    registration: *mut u64,
) -> u32 {
    guard(|| {
        if writer.is_null() || registration.is_null() || writer == registration {
            return Err(Status::InvalidArgument);
        }
        unsafe {
            writer.write(0);
            registration.write(0);
        }
        #[cfg(any(test, feature = "windows-local-write"))]
        {
            let request = crate::document_entry::windows_save_scope::request_for_session(
                host,
                vault_application::SessionToken {
                    handle: session,
                    epoch,
                },
            )?;
            unsafe {
                writer.write(request.writer);
                registration.write(request.registration);
            }
            Ok(())
        }
        #[cfg(not(any(test, feature = "windows-local-write")))]
        {
            let _ = (host, session, epoch);
            Err(Status::UnsupportedFormat)
        }
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn kl_windows_refresh_saved_location(
    host: u64,
    writer: u64,
    session: u64,
    epoch: u64,
    revision: u64,
) -> u32 {
    guard(|| {
        #[cfg(any(test, feature = "windows-local-write"))]
        {
            crate::document_entry::windows_save_scope::refresh_registered(
                host, writer, session, epoch, revision,
            )
        }
        #[cfg(not(any(test, feature = "windows-local-write")))]
        {
            let _ = (host, writer, session, epoch, revision);
            Err(Status::UnsupportedFormat)
        }
    })
}

/// Inspect the write capability for the recent-vault display. No grant is made.
#[cfg(feature = "windows-local-write")]
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_windows_document_write_available(
    selection: *const u8,
    length: usize,
    available: *mut u8,
) -> u32 {
    guard(|| {
        if available.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe { available.write(0) };
        let path = canonical_path(unsafe { crate::bytes(selection, length, PATH_BYTES)? })?;
        unsafe {
            available.write(u8::from(crate::document_entry::windows_path_can_write(
                &path,
            )))
        };
        Ok(())
    })
}

/// Reopen-time reconciliation of an interrupted no-clobber rename.
/// Leaves the saved intent for authenticated recovery or cleanup.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_windows_restore_displaced_document(
    selection: *const u8,
    length: usize,
) -> u32 {
    guard(|| {
        #[cfg(feature = "windows-local-write")]
        {
            let selection = unsafe { crate::bytes(selection, length, PATH_BYTES)? };
            let path = std::str::from_utf8(selection).map_err(|_| Status::InvalidArgument)?;
            vault_storage::windows_transaction::restore_displaced_name(
                std::path::Path::new(path),
                crate::document_entry::windows_publication::transaction_file_stamp,
            )
            .map_err(crate::recovery_inspection::storage_status)
        }
        #[cfg(not(feature = "windows-local-write"))]
        {
            let _ = (selection, length);
            Err(Status::UnsupportedFormat)
        }
    })
}

#[cfg(feature = "windows-local-write")]
#[repr(C)]
pub struct WindowsEditingIdentity {
    source: u64,
    writer: u64,
    authority: u64,
}

/// Borrows no scope. Confirms the selected Windows path and returns the Core
/// identity needed by the shared editing handoff.
#[cfg(feature = "windows-local-write")]
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_windows_document_editing_identity(
    host: u64,
    session: u64,
    epoch: u64,
    selection: *const u8,
    length: usize,
    identity: *mut WindowsEditingIdentity,
) -> u32 {
    guard(|| {
        if identity.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe {
            identity.write(WindowsEditingIdentity {
                source: 0,
                writer: 0,
                authority: 0,
            })
        };
        let path = canonical_path(unsafe { crate::bytes(selection, length, PATH_BYTES)? })?;
        let (source, previous) = crate::document_entry::windows_save_scope::editing_identity(
            host,
            vault_application::SessionToken {
                handle: session,
                epoch,
            },
            &path,
        )?;
        if !crate::document_entry::windows_path_can_write(&path) {
            return Err(Status::StorageUnavailable);
        }
        let (writer, authority) = previous.unwrap_or_default();
        unsafe {
            identity.write(WindowsEditingIdentity {
                source,
                writer,
                authority,
            })
        };
        Ok(())
    })
}

/// Acceptance host only. The input path must be contained in the isolated fixture root.
#[cfg(feature = "windows-write-acceptance")]
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_windows_acceptance_prepare_restore(
    host: u64,
    source: u64,
    selection: *const u8,
    length: usize,
    registration: *mut u64,
) -> u32 {
    guard(|| {
        if registration.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe { registration.write(0) };
        let (path, app_data) =
            acceptance_paths(unsafe { crate::bytes(selection, length, PATH_BYTES)? })?;
        let id = prepare_restore(host, source, path, app_data)?;
        unsafe { registration.write(id) };
        Ok(())
    })
}

/// Windows product runner grants its private data directory and one selected
/// document. The transaction registration verifies the exact adopted source.
#[cfg(all(
    feature = "windows-local-write",
    not(feature = "windows-write-acceptance")
))]
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_windows_prepare_restore(
    host: u64,
    source: u64,
    selection: *const u8,
    length: usize,
    app_data: *const u8,
    app_data_len: usize,
    registration: *mut u64,
) -> u32 {
    guard(|| {
        if registration.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe { registration.write(0) };
        let path = canonical_path(unsafe { crate::bytes(selection, length, PATH_BYTES)? })?;
        let app_data =
            canonical_path(unsafe { crate::bytes(app_data, app_data_len, PATH_BYTES)? })?;
        let id = prepare_restore(host, source, path, app_data)?;
        unsafe { registration.write(id) };
        Ok(())
    })
}

#[cfg(feature = "windows-local-write")]
const PATH_BYTES: usize = 128 * 1024;

#[cfg(feature = "windows-local-write")]
fn canonical_path(value: &[u8]) -> Result<std::path::PathBuf, Status> {
    let value = std::str::from_utf8(value).map_err(|_| Status::InvalidArgument)?;
    let path = std::path::Path::new(value);
    if !path.is_absolute() || value.contains('\0') {
        return Err(Status::InvalidArgument);
    }
    path.canonicalize().map_err(|_| Status::NotFound)
}

#[cfg(feature = "windows-local-write")]
fn prepare_restore(
    host: u64,
    source: u64,
    path: std::path::PathBuf,
    app_data: std::path::PathBuf,
) -> Result<u64, Status> {
    use crate::document_entry::windows_save_scope::{
        ActivePublication, open_save_transaction, register_restore,
    };
    use std::sync::Arc;
    let publication = Arc::new(ActivePublication::default());
    let transaction = open_save_transaction(&path, &publication)
        .map_err(crate::recovery_inspection::storage_status)?;
    register_restore(
        host,
        source,
        path,
        app_data.join("Recovery"),
        app_data,
        publication,
        transaction,
    )
}

#[cfg(feature = "windows-local-write")]
#[unsafe(no_mangle)]
pub extern "C" fn kl_windows_close_restore(host: u64, registration: u64) -> u32 {
    guard(|| {
        crate::document_entry::windows_save_scope::close_restore_registration(host, registration)
    })
}

#[cfg(feature = "windows-write-acceptance")]
fn acceptance_paths(selection: &[u8]) -> Result<(std::path::PathBuf, std::path::PathBuf), Status> {
    use std::path::PathBuf;
    let app_data = PathBuf::from(
        std::env::var_os("KEELUNE_SYNTHETIC_APP_DATA").ok_or(Status::InvalidArgument)?,
    );
    let root = app_data
        .parent()
        .filter(|root| root.is_absolute() && root.parent().is_some())
        .ok_or(Status::InvalidArgument)?
        .canonicalize()
        .map_err(|_| Status::StorageUnavailable)?;
    let path = canonical_path(selection)?;
    let app_data = app_data
        .canonicalize()
        .map_err(|_| Status::StorageUnavailable)?;
    let temp = std::env::temp_dir()
        .canonicalize()
        .map_err(|_| Status::StorageUnavailable)?;
    if root == temp
        || !root.starts_with(&temp)
        || !path.starts_with(&root)
        || !app_data.starts_with(&root)
        || path.starts_with(&app_data)
    {
        return Err(Status::InvalidArgument);
    }
    Ok((path, app_data))
}

#[cfg(feature = "windows-local-write")]
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_windows_stage_attachment(
    host: u64,
    writer: u64,
    session: u64,
    epoch: u64,
    registration: u64,
    path: *const u8,
    length: usize,
    output: *mut u8,
    capacity: usize,
    size: *mut usize,
) -> u32 {
    use crate::{
        api::BridgeSafeSaveRequest, document_entry::windows_save_scope::validate_attachment_request,
    };
    use std::io::Read;
    guard(|| {
        if output.is_null() || size.is_null() || capacity < 65 {
            return Err(Status::InvalidArgument);
        }
        unsafe {
            output.write(0);
            size.write(0);
        }
        let request = BridgeSafeSaveRequest {
            host_handle: host,
            writer,
            session_handle: session,
            epoch,
            registration,
        };
        validate_attachment_request(&request)?;
        let path = unsafe { crate::bytes(path, length, PATH_BYTES)? };
        #[cfg(feature = "windows-write-acceptance")]
        let (path, _) = acceptance_paths(path)?;
        #[cfg(not(feature = "windows-write-acceptance"))]
        let path = canonical_path(path)?;
        let name = path
            .file_name()
            .and_then(|name| name.to_str())
            .ok_or(Status::InvalidArgument)?;
        let file = crate::document_entry::open_regular_document(
            path.to_str().ok_or(Status::InvalidArgument)?,
        )
        .map_err(|_| Status::StorageUnavailable)?;
        let limit = vault_kdbx::MAX_DATABASE_BYTES as u64;
        if file
            .metadata()
            .map_err(|_| Status::StorageUnavailable)?
            .len()
            > limit
        {
            return Err(Status::ResourceLimit);
        }
        let mut data = zeroize::Zeroizing::new(Vec::new());
        file.take(limit + 1)
            .read_to_end(&mut data)
            .map_err(|_| Status::StorageUnavailable)?;
        let token = crate::attachment_stage_store::stage(&request, name, &data, || {
            validate_attachment_request(&request)
        })?;
        unsafe {
            std::ptr::copy_nonoverlapping(token.as_ptr(), output, 64);
            output.add(64).write(0);
            size.write(data.len());
        }
        Ok(())
    })
}
