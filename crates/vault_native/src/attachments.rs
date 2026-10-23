use super::*;
/// # Safety
/// Same bounded JSON metadata/zero length on error contract as entry_detail.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_entry_attachments(
    owner: u64,
    token: KlSessionToken,
    id: *const u8,
    id_len: usize,
    offset: u64,
    limit: u32,
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    guard(|| unsafe {
        json_output(buffer, capacity, out_len, || {
            let id = std::str::from_utf8(bytes(id, id_len, 256)?)
                .map_err(|_| Status::InvalidArgument)?;
            let page = host(owner)?
                .attachments(
                    SessionToken {
                        handle: token.handle,
                        epoch: token.epoch,
                    },
                    id,
                    offset,
                    limit,
                )
                .map_err(Status::from)?;
            serde_json::to_vec(&page).map_err(|_| Status::Internal)
        })
    })
}
