use super::*;
/// # Safety
/// Caller lends bounded id/name/data and recovery directory scope until return.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_attachment_add(
    owner: u64,
    context_handle: u64,
    recovery: KlLocalScope,
    id: *const u8,
    id_len: usize,
    name: *const u8,
    name_len: usize,
    data: *const u8,
    data_len: usize,
    revision: u64,
) -> u32 {
    guard(|| unsafe {
        let c = context(owner, context_handle)?;
        let id = text(id, id_len, 256)?;
        let name = text(name, name_len, 255)?;
        let data = bytes(
            data,
            data_len,
            vault_application::attachments::MAX_ATTACHMENT_BYTES,
        )?;
        mutate_command(
            &c,
            recovery,
            vault_domain::VaultMutation::AddAttachment {
                id,
                name,
                data,
                revision,
            },
        )
    })
}
/// # Safety
/// Borrowed directory scope, UTF8 names and session obey normal local contracts.
/// Explicit plaintext export creates a new file; no existing destination replaced.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_attachment_export(
    owner: u64,
    token: KlSessionToken,
    id: *const u8,
    id_len: usize,
    name: *const u8,
    name_len: usize,
    revision: u64,
    destination: KlLocalScope,
    filename: *const u8,
    filename_len: usize,
) -> u32 {
    guard(|| unsafe {
        let host = host(owner)?;
        let id = text(id, id_len, 256)?;
        let name = text(name, name_len, 4096)?;
        let filename = text(filename, filename_len, 255)?;
        let (fd, fence) = scope(destination)?;
        let file = vault_storage::attachment::AttachmentFile {
            directory: fd,
            name: filename,
            fence: &fence,
        };
        host.export_attachment(
            SessionToken {
                handle: token.handle,
                epoch: token.epoch,
            },
            id,
            name,
            revision,
            &file,
        )
        .map_err(|e| match e {
            vault_application::attachments::ExportError::Core(e) => Status::from(e),
            vault_application::attachments::ExportError::Storage(e) => fence.error(storage(e)),
        })
    })
}
