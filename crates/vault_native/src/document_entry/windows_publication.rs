//! Windows transactional file publication. The caller owns authorization.
use super::{document_stamp, file_identity, file_write_times};
use std::io::Read;
use std::os::windows::io::{AsRawHandle, OwnedHandle, RawHandle};

pub(crate) fn transaction_file_stamp(
    file: &std::fs::File,
) -> Result<
    vault_storage::windows_transaction::WindowsFileStamp,
    vault_application::storage::StorageError,
> {
    use vault_application::storage::StorageError;
    let stamp = document_stamp(file).ok_or(StorageError::Unavailable)?;
    Ok(vault_storage::windows_transaction::WindowsFileStamp {
        volume: stamp.identity.volume,
        file_id: stamp.identity.identifier,
        last_write: stamp.last_write,
        change_time: stamp.change_time,
    })
}

pub(crate) struct PreparedReplacement(OwnedHandle);

impl PreparedReplacement {
    pub(crate) fn commit(&self) -> std::io::Result<()> {
        #[link(name = "ktmw32")]
        unsafe extern "system" {
            fn CommitTransaction(transaction: RawHandle) -> i32;
        }
        if unsafe { CommitTransaction(self.0.as_raw_handle()) } == 0 {
            return Err(std::io::Error::last_os_error());
        }
        Ok(())
    }
}

pub(crate) fn prepare_replacement(
    replacement: vault_storage::windows_transaction::WindowsReplacement<'_>,
    after_validation: impl FnOnce() -> std::io::Result<()>,
) -> std::io::Result<PreparedReplacement> {
    use sha2::{Digest, Sha256};
    use std::{
        fs::File,
        io,
        os::windows::{ffi::OsStrExt, io::FromRawHandle},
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
    let displaced = encode(
        &replacement
            .to
            .with_file_name(".keeplune-transaction.displaced"),
    );
    let from = encode(replacement.from);
    let to = encode(replacement.to);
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
    let open_locked = |path: &[u16]| {
        let handle = unsafe {
            CreateFileTransactedW(
                path.as_ptr(),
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
        if handle as isize == -1 {
            return Err(io::Error::last_os_error());
        }
        Ok(unsafe { File::from_raw_handle(handle) })
    };
    let file = match open_locked(&to) {
        Err(error) if error.kind() == io::ErrorKind::NotFound => return Err(conflict()),
        result => result?,
    };
    let expected_identity = replacement.original_identity;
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
    let matches_hash = |file: File, expected: [u8; 32]| {
        let limit = vault_application::storage::MAX_SNAPSHOT_BYTES as u64;
        let mut reader = file.take(limit + 1);
        let mut hasher = Sha256::new();
        let mut buffer = [0; 64 * 1024];
        loop {
            let count = match reader.read(&mut buffer) {
                Err(error) if error.kind() == io::ErrorKind::Interrupted => continue,
                result => result?,
            };
            if count == 0 {
                break;
            }
            hasher.update(&buffer[..count]);
        }
        Ok::<_, io::Error>(
            reader.limit() != 0 && <[u8; 32]>::from(hasher.finalize()) == expected,
        )
    };
    if !matches_hash(file, replacement.original_hash)?
        || !matches_hash(open_locked(&from)?, replacement.candidate_hash)?
    {
        return Err(conflict());
    }
    after_validation()?;
    if unsafe { MoveFileTransactedW(to.as_ptr(), displaced.as_ptr(), null, null, 0, tx) } == 0 {
        return Err(io::Error::last_os_error());
    }
    if unsafe { MoveFileTransactedW(from.as_ptr(), to.as_ptr(), null, null, 0, tx) } == 0 {
        return Err(io::Error::last_os_error());
    }
    if unsafe { DeleteFileTransactedW(displaced.as_ptr(), tx) } == 0 {
        return Err(io::Error::last_os_error());
    }
    Ok(PreparedReplacement(transaction))
}

pub(super) type NamespaceAction<'a> = Box<dyn FnOnce() -> std::io::Result<()> + 'a>;

pub(super) fn publish(
    mutation: vault_storage::windows_transaction::NamespaceMutation<'_>,
    fence: impl FnOnce(NamespaceAction<'_>) -> std::io::Result<()>,
    checkpoint: impl Fn(&str) -> std::io::Result<()>,
) -> std::io::Result<()> {
    let Some(replacement) = mutation.replacement() else {
        return fence(Box::new(|| mutation.execute()));
    };
    let prepared = prepare_replacement(replacement, || checkpoint("NativeFilesVerified"))?;
    checkpoint("BeforeNativeCommit")?;
    fence(Box::new(|| prepared.commit()))?;
    checkpoint("AfterNativeCommit")
}

pub(super) fn publish_save(
    mutation: vault_storage::windows_transaction::NamespaceMutation<'_>,
    host: &vault_application::CoreHost,
    ticket: vault_application::save::SaveTicket,
    before_fence: impl FnOnce(),
    checkpoint: impl Fn(&str) -> std::io::Result<()>,
) -> std::io::Result<()> {
    publish(
        mutation,
        |action| {
            before_fence();
            host.save_publication(ticket, action)
                .map_err(|_| std::io::ErrorKind::PermissionDenied)?
        },
        checkpoint,
    )
}
