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
    use std::{path::PathBuf, sync::Arc};
    guard(|| {
        if registration.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe { registration.write(0) };
        let app_data = PathBuf::from(
            std::env::var_os("KEELUNE_SYNTHETIC_APP_DATA").ok_or(Status::InvalidArgument)?,
        );
        let root = app_data
            .parent()
            .filter(|root| root.is_absolute() && root.parent().is_some())
            .ok_or(Status::InvalidArgument)?
            .canonicalize()
            .map_err(|_| Status::StorageUnavailable)?;
        let selection = std::str::from_utf8(unsafe { crate::bytes(selection, length, 32768)? })
            .map_err(|_| Status::InvalidArgument)?;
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
