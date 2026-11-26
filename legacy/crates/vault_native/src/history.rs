use super::*;
unsafe fn id<'a>(value: *const u8, len: usize) -> Result<&'a str, Status> {
    std::str::from_utf8(unsafe { bytes(value, len, 256)? }).map_err(|_| Status::InvalidArgument)
}
/// # Safety
/// Same caller-owned bounded JSON/zero-output-on-error contract as entry_detail.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_entry_history(
    owner: u64,
    token: KlSessionToken,
    entry: *const u8,
    len: usize,
    offset: u64,
    limit: u32,
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    guard(|| unsafe {
        json_output(buffer, capacity, out_len, || {
            let value = host(owner)?
                .history_page(
                    SessionToken {
                        handle: token.handle,
                        epoch: token.epoch,
                    },
                    id(entry, len)?,
                    offset,
                    limit,
                )
                .map_err(Status::from)?;
            serde_json::to_vec(&value).map_err(|_| Status::Internal)
        })
    })
}
/// # Safety
/// Metadata only; index is bound to the exact revision from entry_history.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_history_detail(
    owner: u64,
    token: KlSessionToken,
    entry: *const u8,
    len: usize,
    index: u64,
    revision: u64,
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    guard(|| unsafe {
        json_output(buffer, capacity, out_len, || {
            let value = host(owner)?
                .history_detail(
                    SessionToken {
                        handle: token.handle,
                        epoch: token.epoch,
                    },
                    id(entry, len)?,
                    index,
                    revision,
                )
                .map_err(Status::from)?;
            serde_json::to_vec(&value).map_err(|_| Status::Internal)
        })
    })
}
/// # Safety
/// Secret output; clear caller copies and reject late selection/lifecycle results.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_history_field(
    owner: u64,
    token: KlSessionToken,
    entry: *const u8,
    len: usize,
    index: u64,
    revision: u64,
    field: *const u8,
    field_len: usize,
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    guard(|| unsafe {
        json_output(buffer, capacity, out_len, || {
            let field = std::str::from_utf8(bytes(field, field_len, 4096)?)
                .map_err(|_| Status::InvalidArgument)?;
            let value = host(owner)?
                .history_field(
                    SessionToken {
                        handle: token.handle,
                        epoch: token.epoch,
                    },
                    id(entry, len)?,
                    index,
                    revision,
                    field,
                )
                .map_err(Status::from)?;
            serde_json::to_vec(&value).map_err(|_| Status::Internal)
        })
    })
}
