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
        #[cfg(any(test, feature = "windows-write-acceptance"))]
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
        #[cfg(not(any(test, feature = "windows-write-acceptance")))]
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
        #[cfg(any(test, feature = "windows-write-acceptance"))]
        {
            crate::document_entry::windows_save_scope::refresh_registered(
                host, writer, session, epoch, revision,
            )
        }
        #[cfg(not(any(test, feature = "windows-write-acceptance")))]
        {
            let _ = (host, writer, session, epoch, revision);
            Err(Status::UnsupportedFormat)
        }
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
    use crate::document_entry::{
        windows_publication::transaction_file_stamp,
        windows_save_scope::{ActivePublication, publish_active_save, register_restore},
    };
    use std::sync::Arc;
    guard(|| {
        if registration.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe { registration.write(0) };
        let (path, app_data) =
            acceptance_paths(unsafe { crate::bytes(selection, length, 32768)? })?;
        let publication = Arc::new(ActivePublication::default());
        let publish = publication.clone();
        let transaction = vault_storage::windows_transaction::open_transaction(
            &path,
            transaction_file_stamp,
            move |mutation| publish_active_save(mutation, &publish, |_| Ok(())),
        )
        .map_err(crate::recovery_inspection::storage_status)?;
        let id = register_restore(
            host,
            source,
            path,
            app_data.join("Recovery"),
            app_data,
            publication,
            transaction.into(),
        )?;
        unsafe { registration.write(id) };
        Ok(())
    })
}

#[cfg(feature = "windows-write-acceptance")]
#[unsafe(no_mangle)]
pub extern "C" fn kl_windows_acceptance_close_restore(host: u64, registration: u64) -> u32 {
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
    let selection = std::str::from_utf8(selection).map_err(|_| Status::InvalidArgument)?;
    let path = PathBuf::from(selection)
        .canonicalize()
        .map_err(|_| Status::NotFound)?;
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

#[cfg(feature = "windows-write-acceptance")]
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_windows_acceptance_stage_attachment(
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
        let (path, _) = acceptance_paths(unsafe { crate::bytes(path, length, 32768)? })?;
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
