//! Bind the result of an OS read to one exact, revocable Core read ticket.
use crate::{CoreError, CoreHost, Status, bytes, guard, host, publish_kdbx_source};
use std::ffi::c_void;
use vault_application::{source::SourceReadTicket, storage::StorageVersion};

pub(crate) fn refresh<B, T, E>(
    host: &CoreHost,
    source: u64,
    read: impl FnOnce(SourceReadTicket) -> Result<(B, T), E>,
) -> Result<(StorageVersion, T), E>
where
    B: AsRef<[u8]>,
    E: From<CoreError>,
{
    struct Pending<'a>(&'a CoreHost, SourceReadTicket);
    impl Drop for Pending<'_> {
        fn drop(&mut self) {
            // A consumed or superseded ticket cannot cancel the newer read.
            let _ = self.0.source_read_cancel(self.1);
        }
    }
    let pending = Pending(host, host.source_read_begin(source)?);
    let (encrypted, resource) = read(pending.1)?;
    let version = publish_kdbx_source(host, pending.1, encrypted.as_ref())?;
    Ok((version, resource))
}

type ReadEncrypted = unsafe extern "C" fn(*mut c_void, *mut *const u8, *mut usize) -> bool;

/// # Safety
/// The callback must return synchronously, without unwinding. On success its
/// bytes are immutable and readable until kl_source_refresh returns. The
/// output version is writable, aligned and disjoint from all borrowed inputs.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_source_refresh(
    owner: u64,
    source: u64,
    read: Option<ReadEncrypted>,
    context: *mut c_void,
    out_version: *mut u64,
) -> u32 {
    guard(|| {
        if out_version.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe { out_version.write(0) };
        let read = read.ok_or(Status::InvalidArgument)?;
        let host = host(owner)?;
        let (version, ()) = refresh(&host, source, |_| {
            let mut data = std::ptr::null();
            let mut len = 0;
            if !unsafe { read(context, &mut data, &mut len) } {
                return Err(Status::StorageUnavailable);
            }
            Ok((unsafe { bytes(data, len, crate::MAX_DATABASE_BYTES)? }, ()))
        })?;
        unsafe { out_version.write(version.0) };
        Ok(())
    })
}
