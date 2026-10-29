use super::*;

#[repr(C)]
#[derive(Clone, Copy)]
pub struct KlNewAttachment {
    name: *const u8,
    name_len: usize,
    data: *const u8,
    data_len: usize,
}

/// # Safety
/// Caller lends create-entry JSON and an aligned readable attachment array,
/// including every UTF-8 name and binary buffer, until return. No pointer is retained.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_create_with_attachments(
    owner: u64,
    context_handle: u64,
    recovery: KlLocalScope,
    input: *const u8,
    input_len: usize,
    attachments: *const KlNewAttachment,
    attachment_count: usize,
) -> u32 {
    guard(|| unsafe {
        let c = context(owner, context_handle)?;
        if attachment_count > 1024 {
            return Err(Status::ResourceLimit);
        }
        let inputs = if attachment_count == 0 {
            &[][..]
        } else {
            if attachments.is_null() || !attachments.is_aligned() {
                return Err(Status::InvalidArgument);
            }
            std::slice::from_raw_parts(attachments, attachment_count)
        };
        let attachments = inputs
            .iter()
            .map(|input| {
                Ok(vault_domain::NewAttachment {
                    name: text(input.name, input.name_len, 255)?,
                    data: bytes(
                        input.data,
                        input.data_len,
                        vault_application::attachments::MAX_ATTACHMENT_BYTES,
                    )?,
                })
            })
            .collect::<Result<Vec<_>, Status>>()?;
        let json = bytes(input, input_len, 5 * 1024 * 1024)?;
        let parsed: MutationInput =
            serde_json::from_slice(json).map_err(|_| Status::InvalidArgument)?;
        let MutationInput::CreateEntry {
            group,
            fields: FieldList(mut fields),
            tags,
        } = parsed
        else {
            return Err(Status::InvalidArgument);
        };
        if fields.iter().any(|field| field.remove) {
            return Err(Status::InvalidArgument);
        }
        let edits: Vec<_> = fields
            .iter_mut()
            .map(|field| vault_domain::FieldEdit {
                name: std::mem::take(&mut field.name),
                value: std::mem::take(&mut field.value),
                protected: field.protected,
                remove: false,
            })
            .collect();
        mutate_command(
            &c,
            recovery,
            vault_domain::VaultMutation::CreateEntry {
                group: group.as_deref(),
                fields: &edits,
                tags: &tags,
                attachments: &attachments,
            },
        )
    })
}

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
