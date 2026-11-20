use super::*;

#[cfg(any(test, feature = "legacy-write-harness"))]
#[repr(C)]
#[derive(Clone, Copy)]
pub struct KlNewAttachment {
    name: *const u8,
    name_len: usize,
    data: *const u8,
    data_len: usize,
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn borrowed_descriptors_validate_bounds_utf8_and_empty_binary_without_copying() {
        unsafe {
            assert!(
                borrowed_attachments(std::ptr::null(), 0)
                    .unwrap()
                    .is_empty()
            );
            assert!(matches!(
                borrowed_attachments(std::ptr::null(), 1),
                Err(Status::InvalidArgument)
            ));
            assert!(matches!(
                borrowed_attachments(std::ptr::null(), usize::MAX),
                Err(Status::ResourceLimit)
            ));
            let name = b"synthetic.bin";
            let bytes = [9u8, 0, 253];
            let mut input = KlNewAttachment {
                name: name.as_ptr(),
                name_len: name.len(),
                data: bytes.as_ptr(),
                data_len: bytes.len(),
            };
            let borrowed = borrowed_attachments(&input, 1).unwrap();
            assert_eq!(borrowed[0].data.as_ptr(), bytes.as_ptr());
            input.data = std::ptr::null();
            input.data_len = 0;
            assert!(borrowed_attachments(&input, 1).unwrap()[0].data.is_empty());
            input.data_len = 1;
            assert!(matches!(
                borrowed_attachments(&input, 1),
                Err(Status::InvalidArgument)
            ));
            input.data_len = 0;
            let invalid_name = [255u8];
            input.name = invalid_name.as_ptr();
            input.name_len = 1;
            assert!(matches!(
                borrowed_attachments(&input, 1),
                Err(Status::InvalidArgument)
            ));
        }
    }
}

#[cfg(any(test, feature = "legacy-write-harness"))]
unsafe fn borrowed_attachments<'a>(
    inputs: *const KlNewAttachment,
    count: usize,
) -> Result<Vec<vault_domain::NewAttachment<'a>>, Status> {
    if count > 1024 {
        return Err(Status::ResourceLimit);
    }
    let inputs = if count == 0 {
        &[][..]
    } else {
        if inputs.is_null() || !inputs.is_aligned() {
            return Err(Status::InvalidArgument);
        }
        unsafe { std::slice::from_raw_parts(inputs, count) }
    };
    inputs
        .iter()
        .map(|input| unsafe {
            Ok(vault_domain::NewAttachment {
                name: text(input.name, input.name_len, vault_domain::input_policy::MAX_ATTACHMENT_NAME_BYTES)?,
                data: bytes(input.data, input.data_len, vault_kdbx::MAX_DATABASE_BYTES)?,
            })
        })
        .collect()
}

#[cfg(any(test, feature = "legacy-write-harness"))]
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct EntryEditInput {
    id: String,
    revision: u64,
    fields: FieldList,
    #[serde(default)]
    group: Option<String>,
    #[serde(default)]
    tags: Option<Vec<String>>,
    #[serde(default)]
    remove_attachments: Vec<String>,
}

/// # Safety
/// Caller lends bounded JSON and aligned attachment descriptors/buffers until
/// return, under the same scoped recovery/lifecycle contract as local_edit.
#[cfg(any(test, feature = "legacy-write-harness"))]
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_edit_with_attachments(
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
        let attachments = borrowed_attachments(attachments, attachment_count)?;
        let json = bytes(input, input_len, 5 * 1024 * 1024)?;
        let mut input: EntryEditInput =
            serde_json::from_slice(json).map_err(|_| Status::InvalidArgument)?;
        if input.remove_attachments.len() > 1024 {
            return Err(Status::ResourceLimit);
        }
        let edits: Vec<_> = input
            .fields
            .0
            .iter_mut()
            .map(|field| vault_domain::FieldEdit {
                name: std::mem::take(&mut field.name),
                value: std::mem::take(&mut field.value),
                protected: field.protected,
                remove: field.remove,
            })
            .collect();
        let removals: Vec<_> = input
            .remove_attachments
            .iter()
            .map(String::as_str)
            .collect();
        let (fd, fence) = scope(recovery)?;
        let store = c.recovery.bind(fd, &fence).map_err(storage)?;
        let tracked = Tracked {
            inner: &store,
            error: AtomicU32::new(0),
        };
        let plan = c
            .host
            .edit_prepare_recoverable_with_attachments(
                c.token,
                c.binding,
                input.revision,
                vault_domain::EntryEdit {
                    id: &input.id,
                    fields: &edits,
                    group: input.group.as_deref(),
                    tags: input.tags.as_deref(),
                    remove_attachments: &removals,
                    add_attachments: &attachments,
                },
                c.id,
                &tracked,
            )
            .map_err(|error| match tracked.error.load(Ordering::Relaxed) {
                0 => fence.error(Status::from(error)),
                9 => Status::ResourceLimit,
                10 => Status::Conflict,
                _ => fence.error(Status::RecoveryRequired),
            })?;
        c.host
            .save_cancel_prepared(plan.ticket)
            .map_err(Status::from)
    })
}

/// # Safety
/// Caller lends create-entry JSON and an aligned readable attachment array,
/// including every UTF-8 name and binary buffer, until return. No pointer is retained.
#[cfg(any(test, feature = "legacy-write-harness"))]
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
        let attachments = borrowed_attachments(attachments, attachment_count)?;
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
#[cfg(any(test, feature = "legacy-write-harness"))]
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
        let name = text(name, name_len, vault_domain::input_policy::MAX_ATTACHMENT_NAME_BYTES)?;
        let data = bytes(data, data_len, vault_kdbx::MAX_DATABASE_BYTES)?;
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
#[cfg(any(test, feature = "legacy-write-harness"))]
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
        export_attachment_scoped(
            &host,
            SessionToken {
                handle: token.handle,
                epoch: token.epoch,
            },
            id,
            name,
            revision,
            destination,
            filename,
        )
    })
}

struct ObservedExport<'a> {
    file: vault_storage::attachment::AttachmentFile<'a>,
    published: std::sync::atomic::AtomicBool,
}
impl vault_application::attachments::AttachmentExport for ObservedExport<'_> {
    fn write(
        &self,
        bytes: &[u8],
        publication: &vault_application::attachments::AttachmentPublication<'_>,
    ) -> Result<(), StorageError> {
        let result = self.file.write(bytes, publication);
        if result.is_ok() || matches!(result, Err(StorageError::CommitUncertain)) {
            self.published.store(true, Ordering::SeqCst);
        }
        result
    }
}
/// Same complete borrowed-scope contract as the public C entrypoint.
#[allow(clippy::too_many_arguments)]
pub(super) unsafe fn export_attachment_scoped(
    host: &CoreHost,
    token: SessionToken,
    id: &str,
    name: &str,
    revision: u64,
    destination: KlLocalScope,
    filename: &str,
) -> Result<(), Status> {
    let (fd, fence) = unsafe { scope(destination)? };
    let output = ObservedExport {
        file: vault_storage::attachment::AttachmentFile {
            directory: fd,
            name: filename,
            fence: &fence,
        },
        published: std::sync::atomic::AtomicBool::new(false),
    };
    let result = host
        .export_attachment(token, id, name, revision, &output)
        .map_err(|e| match e {
            vault_application::attachments::ExportError::Core(e) => Status::from(e),
            vault_application::attachments::ExportError::Storage(e) => fence.error(storage(e)),
        });
    if result.is_err() && output.published.load(Ordering::SeqCst) {
        Err(Status::CommitUncertain)
    } else {
        result
    }
}
