//! Unix attachment entrypoints; the staging lifecycle is shared.
use super::*;
use crate::{api::BridgeSafeSaveRequest, attachment_stage_store as store};

#[cfg(test)]
pub(super) use store::contains_for_test;
pub(super) use store::{clear_host, clear_registration, clear_session, lifecycle};

pub(super) fn borrow(
    request: &BridgeSafeSaveRequest,
    tokens: &[String],
) -> Result<store::AttachmentLease, Status> {
    if tokens.len() > 8 {
        return Err(Status::ResourceLimit);
    }
    let registered = exact_registration(request)?;
    store::borrow(request, tokens, || validate(&registered).map(|_| ()))
}

pub(crate) fn discard(request: &BridgeSafeSaveRequest, tokens: &[String]) -> Result<(), Status> {
    let registered = exact_registration(request)?;
    store::discard(request, tokens, || validate(&registered).map(|_| ()))
}
fn request(
    host: u64,
    writer: u64,
    session: u64,
    epoch: u64,
    registration: u64,
) -> BridgeSafeSaveRequest {
    BridgeSafeSaveRequest {
        host_handle: host,
        writer,
        session_handle: session,
        epoch,
        registration,
    }
}
/// # Safety
/// Bounded borrowed UTF-8 name/bytes and writable output >=65 bytes; no pointer retained.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_stage_attachment(
    host: u64,
    writer: u64,
    session: u64,
    epoch: u64,
    registration: u64,
    name: *const u8,
    name_len: usize,
    data: *const u8,
    data_len: usize,
    output: *mut u8,
    capacity: usize,
) -> u32 {
    guard(|| {
        if output.is_null() || capacity < 65 {
            return Err(Status::InvalidArgument);
        }
        unsafe { output.write(0) };
        let request = request(host, writer, session, epoch, registration);
        let r = exact_registration(&request)?;
        let name = unsafe { text(name, name_len, 255)? };
        crate::entry_workspace_flow::validate_attachment_name(name)?;
        let bytes = unsafe { bytes(data, data_len, vault_kdbx::MAX_DATABASE_BYTES)? };
        let token = store::stage(&request, name, bytes, || validate(&r).map(|_| ()))?;
        unsafe {
            std::ptr::copy_nonoverlapping(token.as_ptr(), output, 64);
            output.add(64).write(0);
        }
        Ok(())
    })
}
/// # Safety
/// Token is borrowed bounded UTF-8; exact registration is required, no pointer retained.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_discard_staged_attachment(
    host: u64,
    writer: u64,
    session: u64,
    epoch: u64,
    registration: u64,
    token: *const u8,
    len: usize,
) -> u32 {
    guard(|| {
        discard(
            &request(host, writer, session, epoch, registration),
            &[unsafe { text(token, len, 64)? }.into()],
        )
    })
}
/// Discard this exact registration's entire workspace; no file IO or callbacks.
#[unsafe(no_mangle)]
pub extern "C" fn kl_local_discard_all_staged_attachments(
    host: u64,
    writer: u64,
    session: u64,
    epoch: u64,
    registration: u64,
) -> u32 {
    guard(|| {
        let request = request(host, writer, session, epoch, registration);
        let r = exact_registration(&request)?;
        store::discard_all(&request, || validate(&r).map(|_| ()))
    })
}
