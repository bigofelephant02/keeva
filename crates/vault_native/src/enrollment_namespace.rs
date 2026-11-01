//! macOS atomic namespace syscalls for private enrollment metadata only.
//! This port never owns credentials, interprets journal phases, or invokes Core.
use std::{io, os::fd::BorrowedFd};
use vault_storage::quick_unlock::EnrollmentAtomicNamespace;

pub struct MacEnrollmentNamespace;
impl EnrollmentAtomicNamespace for MacEnrollmentNamespace {
    fn rename(
        &self,
        directory: BorrowedFd<'_>,
        from: &str,
        to: &str,
        create_only: bool,
    ) -> io::Result<()> {
        #[cfg(target_os = "macos")]
        {
            use std::{ffi::CStr, os::fd::AsRawFd};
            // Canonical adapter filenames fit NAME_MAX; repeat only the syscall
            // safety validation, using stack memory while inside the Core gate.
            fn name<'a>(value: &str, buffer: &'a mut [u8; 256]) -> io::Result<&'a CStr> {
                if value.is_empty()
                    || value.len() > 255
                    || value == "."
                    || value == ".."
                    || value.bytes().any(|v| v == 0 || v == b'/')
                {
                    return Err(io::ErrorKind::InvalidInput.into());
                }
                buffer[..value.len()].copy_from_slice(value.as_bytes());
                CStr::from_bytes_with_nul(&buffer[..=value.len()])
                    .map_err(|_| io::ErrorKind::InvalidInput.into())
            }
            let mut from_buffer = [0; 256];
            let mut to_buffer = [0; 256];
            let from = name(from, &mut from_buffer)?;
            let to = name(to, &mut to_buffer)?;
            // SAFETY: both NUL-terminated paths remain live on this stack; the
            // borrowed directory fd remains live for this synchronous syscall.
            // EXCL never overwrites; SWAP preserves both names atomically.
            let status = unsafe {
                libc::renameatx_np(
                    directory.as_raw_fd(),
                    from.as_ptr(),
                    directory.as_raw_fd(),
                    to.as_ptr(),
                    if create_only {
                        libc::RENAME_EXCL
                    } else {
                        libc::RENAME_SWAP
                    },
                )
            };
            if status == 0 {
                Ok(())
            } else {
                Err(io::Error::last_os_error())
            }
        }
        #[cfg(not(target_os = "macos"))]
        {
            let _ = (directory, from, to, create_only);
            Err(io::ErrorKind::Unsupported.into())
        }
    }
}

#[cfg(all(test, target_os = "macos"))]
mod tests;
