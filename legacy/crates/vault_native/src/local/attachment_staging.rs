//! Unix attachment entrypoints; the staging lifecycle is shared.
use super::*;
use crate::{api::BridgeSafeSaveRequest, attachment_stage_store as store};
use std::{
    fs::File,
    io::ErrorKind,
    os::{fd::BorrowedFd, unix::fs::FileExt},
};
use vault_domain::input_policy::{MAX_ATTACHMENT_NAME_BYTES, validate_attachment_name};
use zeroize::Zeroizing;

#[cfg(test)]
pub(super) use store::contains_for_test;
pub(super) use store::{clear_host, clear_registration, clear_session, lifecycle};

pub(crate) fn borrow(
    request: &BridgeSafeSaveRequest,
    tokens: &[String],
) -> Result<store::AttachmentLease, Status> {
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
        let name = unsafe { text(name, name_len, MAX_ATTACHMENT_NAME_BYTES)? };
        validate_attachment_name(name)?;
        let bytes = unsafe { bytes(data, data_len, store::MAX_BYTES)? };
        let token = store::stage(&request, name, bytes, || validate(&r).map(|_| ()))?;
        unsafe {
            std::ptr::copy_nonoverlapping(token.as_ptr(), output, 64);
            output.add(64).write(0);
        }
        Ok(())
    })
}
/// # Safety
/// The descriptor must remain open during this call. Name and output ranges
/// must be valid for the call and not overlap. The size output must be aligned.
/// No pointer or descriptor is retained.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_stage_attachment_fd(
    host: u64,
    writer: u64,
    session: u64,
    epoch: u64,
    registration: u64,
    name: *const u8,
    name_len: usize,
    descriptor: i32,
    output: *mut u8,
    capacity: usize,
    out_size: *mut usize,
) -> u32 {
    unsafe {
        stage_attachment_fd(
            host,
            writer,
            session,
            epoch,
            registration,
            name,
            name_len,
            descriptor,
            output,
            capacity,
            out_size,
            || true,
        )
    }
}

type ConfirmAttachmentFile = unsafe extern "C" fn(*mut std::ffi::c_void) -> bool;

/// # Safety
/// The descriptor, buffers and callback context are live for the entire call.
/// Confirmation is synchronous and cannot retain the descriptor or reenter Core.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_stage_attachment_verified_fd(
    host: u64,
    writer: u64,
    session: u64,
    epoch: u64,
    registration: u64,
    name: *const u8,
    name_len: usize,
    descriptor: i32,
    output: *mut u8,
    capacity: usize,
    out_size: *mut usize,
    confirm: Option<ConfirmAttachmentFile>,
    context: *mut std::ffi::c_void,
) -> u32 {
    unsafe {
        stage_attachment_fd(
            host,
            writer,
            session,
            epoch,
            registration,
            name,
            name_len,
            descriptor,
            output,
            capacity,
            out_size,
            || confirm.is_some_and(|effect| effect(context)),
        )
    }
}

unsafe fn stage_attachment_fd(
    host: u64,
    writer: u64,
    session: u64,
    epoch: u64,
    registration: u64,
    name: *const u8,
    name_len: usize,
    descriptor: i32,
    output: *mut u8,
    capacity: usize,
    out_size: *mut usize,
    confirm: impl FnOnce() -> bool,
) -> u32 {
    guard(|| {
        if output.is_null() || capacity < 65 || out_size.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe {
            output.write(0);
            out_size.write(0);
        }
        if descriptor < 0 {
            return Err(Status::InvalidArgument);
        }
        let request = request(host, writer, session, epoch, registration);
        let registered = exact_registration(&request)?;
        validate(&registered)?;
        let name = unsafe { text(name, name_len, MAX_ATTACHMENT_NAME_BYTES)? };
        validate_attachment_name(name)?;

        let borrowed = unsafe { BorrowedFd::borrow_raw(descriptor) };
        let owned = borrowed
            .try_clone_to_owned()
            .map_err(|_| Status::StorageUnavailable)?;
        let file = File::from(owned);
        let before = file.metadata().map_err(|_| Status::StorageUnavailable)?;
        if !before.is_file() {
            return Err(Status::InvalidArgument);
        }
        let len = usize::try_from(before.len())
            .ok()
            .filter(|len| *len <= store::MAX_BYTES)
            .ok_or(Status::ResourceLimit)?;
        let mut data = Zeroizing::new(Vec::new());
        data.try_reserve_exact(len)
            .map_err(|_| Status::ResourceLimit)?;
        data.resize(len, 0);
        file.read_exact_at(&mut data, 0)
            .map_err(|error| match error.kind() {
                ErrorKind::UnexpectedEof => Status::Conflict,
                _ => Status::StorageUnavailable,
            })?;
        if !confirm() {
            return Err(Status::Conflict);
        }
        let after = file.metadata().map_err(|_| Status::StorageUnavailable)?;
        if !crate::document_entry::same_document(&before, &after) {
            return Err(Status::Conflict);
        }
        let token = store::stage(&request, name, &data, || validate(&registered).map(|_| ()))?;
        unsafe {
            std::ptr::copy_nonoverlapping(token.as_ptr(), output, 64);
            output.add(64).write(0);
            out_size.write(data.len());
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
