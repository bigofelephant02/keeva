//! Native transactional replacement used by Windows storage acceptance.
use super::{file_identity, file_write_times, park_transaction_probe_at};
use std::io::Read;

type NamespaceAction<'a> = Box<dyn FnOnce() -> std::io::Result<()> + 'a>;

pub(super) fn transactional_replace_probe(
    from: &std::path::Path,
    to: &std::path::Path,
    expected: [u8; 32],
    expected_identity: vault_storage::windows_transaction::WindowsFileStamp,
    fence: impl FnOnce(NamespaceAction<'_>) -> std::io::Result<()>,
) -> std::io::Result<()> {
    use sha2::{Digest, Sha256};
    use std::{
        fs::File,
        io,
        os::windows::{
            ffi::OsStrExt,
            io::{AsRawHandle, FromRawHandle, OwnedHandle, RawHandle},
        },
    };
    #[link(name = "ktmw32")]
    unsafe extern "system" {
        fn CreateTransaction(
            attributes: *mut std::ffi::c_void,
            id: *mut std::ffi::c_void,
            options: u32,
            isolation: u32,
            flags: u32,
            timeout: u32,
            description: *const u16,
        ) -> RawHandle;
        fn CommitTransaction(transaction: RawHandle) -> i32;
        fn RollbackTransaction(transaction: RawHandle) -> i32;
    }
    #[link(name = "kernel32")]
    unsafe extern "system" {
        fn MoveFileTransactedW(
            from: *const u16,
            to: *const u16,
            progress: *mut std::ffi::c_void,
            context: *mut std::ffi::c_void,
            flags: u32,
            transaction: RawHandle,
        ) -> i32;
        fn DeleteFileTransactedW(path: *const u16, transaction: RawHandle) -> i32;
        fn CreateFileTransactedW(
            path: *const u16,
            access: u32,
            share: u32,
            security: *mut std::ffi::c_void,
            disposition: u32,
            flags: u32,
            template: RawHandle,
            transaction: RawHandle,
            mini_version: *mut u16,
            extended: *mut std::ffi::c_void,
        ) -> RawHandle;
    }
    let null = std::ptr::null_mut();
    let encode = |path: &std::path::Path| {
        path.as_os_str()
            .encode_wide()
            .chain([0])
            .collect::<Vec<_>>()
    };
    let displaced = encode(&to.with_file_name(".keeplune-transaction.displaced"));
    let from = encode(from);
    let to = encode(to);
    let transaction = unsafe { CreateTransaction(null, null, 0, 0, 0, 5000, std::ptr::null()) };
    if transaction as isize == -1 {
        return Err(io::Error::last_os_error());
    }
    let transaction = unsafe { OwnedHandle::from_raw_handle(transaction) };
    let tx = transaction.as_raw_handle();
    let conflict = || {
        if unsafe { RollbackTransaction(tx) } == 0 {
            io::Error::last_os_error()
        } else {
            io::Error::other(vault_storage::windows_transaction::ReplacementConflict)
        }
    };
    let old = unsafe {
        CreateFileTransactedW(
            to.as_ptr(),
            0xc0000000,
            7,
            null,
            3,
            0x00200000,
            null,
            tx,
            std::ptr::null_mut(),
            null,
        )
    };
    if old as isize == -1 {
        return Err(io::Error::last_os_error());
    }
    let file = unsafe { File::from_raw_handle(old) };
    let observed = file_identity(&file).ok_or(io::ErrorKind::Unsupported)?;
    let (last_write, change_time) = file_write_times(&file).ok_or(io::ErrorKind::Unsupported)?;
    if observed.volume != expected_identity.volume
        || observed.identifier != expected_identity.file_id
        || last_write != expected_identity.last_write
        || change_time != expected_identity.change_time
    {
        drop(file);
        return Err(conflict());
    }
    let limit = vault_application::storage::MAX_SNAPSHOT_BYTES;
    let mut bytes = Vec::new();
    file.take(limit as u64 + 1).read_to_end(&mut bytes)?;
    if bytes.len() > limit || <[u8; 32]>::from(Sha256::digest(&bytes)) != expected {
        return Err(conflict());
    }
    park_transaction_probe_at("NativeOriginalVerified")?;
    if unsafe { MoveFileTransactedW(to.as_ptr(), displaced.as_ptr(), null, null, 0, tx) } == 0 {
        return Err(io::Error::last_os_error());
    }
    if unsafe { MoveFileTransactedW(from.as_ptr(), to.as_ptr(), null, null, 0, tx) } == 0 {
        return Err(io::Error::last_os_error());
    }
    if unsafe { DeleteFileTransactedW(displaced.as_ptr(), tx) } == 0 {
        return Err(io::Error::last_os_error());
    }
    park_transaction_probe_at("BeforeNativeCommit")?;
    fence(Box::new(|| {
        if unsafe { CommitTransaction(tx) } == 0 {
            return Err(io::Error::last_os_error());
        }
        Ok(())
    }))?;
    park_transaction_probe_at("AfterNativeCommit")?;
    Ok(())
}

pub(super) fn publish_transaction_probe(
    mutation: vault_storage::windows_transaction::NamespaceMutation<'_>,
) -> std::io::Result<()> {
    publish_transaction_probe_with_fence(mutation, |action| action())
}

pub(super) fn publish_transaction_probe_with_fence(
    mutation: vault_storage::windows_transaction::NamespaceMutation<'_>,
    fence: impl FnOnce(NamespaceAction<'_>) -> std::io::Result<()>,
) -> std::io::Result<()> {
    match mutation.replacement() {
        Some((from, to, expected, identity)) => {
            transactional_replace_probe(from, to, expected, identity, fence)
        }
        None => fence(Box::new(|| mutation.execute())),
    }
}
