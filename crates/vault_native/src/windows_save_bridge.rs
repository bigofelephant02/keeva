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
        #[cfg(test)]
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
        #[cfg(not(test))]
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
        #[cfg(test)]
        {
            crate::document_entry::windows_save_scope::refresh_registered(
                host, writer, session, epoch, revision,
            )
        }
        #[cfg(not(test))]
        {
            let _ = (host, writer, session, epoch, revision);
            Err(Status::UnsupportedFormat)
        }
    })
}
