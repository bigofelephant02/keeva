use std::{
    fs::{File, OpenOptions, TryLockError},
    io::{ErrorKind, Read, Write},
    os::windows::fs::{MetadataExt, OpenOptionsExt},
    path::Path,
};
use vault_application::storage::{
    EncryptedSnapshot, MAX_SNAPSHOT_BYTES, StorageError, StorageVersion,
};
pub(crate) const FILE_SHARE_READ: u32 = 1;
const FILE_SHARE_WRITE: u32 = 2;
const FILE_FLAG_OPEN_REPARSE_POINT: u32 = 0x00200000;
const FILE_FLAG_BACKUP_SEMANTICS: u32 = 0x02000000;
const FILE_ATTRIBUTE_REPARSE_POINT: u32 = 0x400;

#[cfg(feature = "windows-transaction")]
pub fn open_rename_source(path: &Path) -> std::io::Result<File> {
    const DELETE: u32 = 0x0001_0000;
    const GENERIC_READ: u32 = 0x8000_0000;
    let file = OpenOptions::new()
        .access_mode(GENERIC_READ | DELETE)
        .share_mode(FILE_SHARE_READ)
        .custom_flags(FILE_FLAG_OPEN_REPARSE_POINT)
        .open(path)?;
    let metadata = file.metadata()?;
    if !metadata.is_file() || metadata.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT != 0 {
        return Err(ErrorKind::InvalidInput.into());
    }
    Ok(file)
}

#[cfg(feature = "windows-transaction")]
#[allow(unsafe_code)]
pub fn rename_noreplace(file: &File, destination: &Path) -> std::io::Result<()> {
    use std::{
        mem::{offset_of, size_of},
        os::windows::{
            ffi::OsStrExt,
            io::{AsRawHandle, RawHandle},
        },
        ptr,
    };

    // FILE_RENAME_INFO. A zero-initialized buffer requests no replacement and
    // uses the full destination path with a null RootDirectory.
    #[repr(C)]
    struct RenameInfo {
        flags: u32,
        directory: RawHandle,
        name_bytes: u32,
        name: u16,
    }
    #[link(name = "kernel32")]
    unsafe extern "system" {
        fn SetFileInformationByHandle(
            file: RawHandle,
            class: i32,
            data: *const std::ffi::c_void,
            size: u32,
        ) -> i32;
    }
    const FILE_RENAME_INFO_CLASS: i32 = 3;
    let name: Vec<_> = destination.as_os_str().encode_wide().collect();
    if !destination.is_absolute() || name.contains(&0) || name.len() > 32_767 {
        return Err(ErrorKind::InvalidInput.into());
    }
    let name_bytes = name.len() * size_of::<u16>();
    let size =
        (offset_of!(RenameInfo, name) + name_bytes + size_of::<u16>()).max(size_of::<RenameInfo>());
    let mut buffer = vec![0usize; size.div_ceil(size_of::<usize>())];
    let data = buffer.as_mut_ptr().cast::<RenameInfo>();
    // SAFETY: the buffer is aligned, large enough for the header, name and
    // terminator, and stays alive through the synchronous system call.
    let result = unsafe {
        ptr::addr_of_mut!((*data).name_bytes).write(name_bytes as u32);
        ptr::copy_nonoverlapping(name.as_ptr(), ptr::addr_of_mut!((*data).name), name.len());
        SetFileInformationByHandle(
            file.as_raw_handle(),
            FILE_RENAME_INFO_CLASS,
            data.cast(),
            size as u32,
        )
    };
    if result == 0 {
        Err(std::io::Error::last_os_error())
    } else {
        Ok(())
    }
}

#[cfg(feature = "windows-transaction")]
pub fn snapshot_matches(file: &File, expected: [u8; 32]) -> std::io::Result<bool> {
    use sha2::{Digest, Sha256};

    let mut reader = file.take(MAX_SNAPSHOT_BYTES as u64 + 1);
    let mut hasher = Sha256::new();
    let mut buffer = [0; 64 * 1024];
    loop {
        let count = match reader.read(&mut buffer) {
            Err(error) if error.kind() == ErrorKind::Interrupted => continue,
            result => result?,
        };
        if count == 0 {
            break;
        }
        hasher.update(&buffer[..count]);
    }
    Ok(reader.limit() != 0 && <[u8; 32]>::from(hasher.finalize()) == expected)
}

pub(crate) fn read_access_error(error: std::io::Error) -> StorageError {
    match error.kind() {
        ErrorKind::NotFound => StorageError::NotFound,
        ErrorKind::PermissionDenied => StorageError::ReadOnly,
        _ => StorageError::Unavailable,
    }
}

pub(crate) fn open_directory_for_sync(path: &Path) -> Result<File, StorageError> {
    let directory = OpenOptions::new()
        .write(true)
        .share_mode(FILE_SHARE_READ | FILE_SHARE_WRITE)
        .custom_flags(FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT)
        .open(path)
        .map_err(read_access_error)?;
    let metadata = directory
        .metadata()
        .map_err(|_| StorageError::Unavailable)?;
    if !metadata.is_dir() || metadata.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT != 0 {
        return Err(StorageError::Conflict);
    }
    Ok(directory)
}

pub(crate) fn stage_encrypted(
    parent: &Path,
    encrypted: &[u8],
) -> Result<tempfile::TempPath, StorageError> {
    if encrypted.len() > MAX_SNAPSHOT_BYTES {
        return Err(StorageError::ResourceLimit);
    }
    let mut staged =
        tempfile::NamedTempFile::new_in(parent).map_err(|_| StorageError::Unavailable)?;
    staged
        .write_all(encrypted)
        .map_err(|_| StorageError::Unavailable)?;
    staged
        .as_file()
        .sync_all()
        .map_err(|_| StorageError::Unavailable)?;
    Ok(staged.into_temp_path())
}

pub(crate) fn publish_staged_file(
    staged: &mut Option<tempfile::TempPath>,
    destination: &Path,
    replace: bool,
) -> Result<(), StorageError> {
    let path = staged.take().ok_or(StorageError::CommitUncertain)?;
    let result = if replace {
        path.persist(destination)
    } else {
        path.persist_noclobber(destination)
    };
    result.map_err(|error| {
        // Leave cleanup to the caller after releasing its publication fence.
        *staged = Some(error.path);
        if !replace && error.error.kind() == ErrorKind::AlreadyExists {
            StorageError::Conflict
        } else {
            StorageError::CommitUncertain
        }
    })
}

pub fn is_windows_file_component(name: &std::ffi::OsStr) -> bool {
    let name = name.to_string_lossy();
    if name.ends_with([' ', '.']) || name.contains(':') {
        return false;
    }
    let stem = name
        .split('.')
        .next()
        .unwrap_or_default()
        .trim_end_matches(' ')
        .to_ascii_uppercase();
    !matches!(
        stem.as_str(),
        "CON" | "PRN" | "AUX" | "NUL" | "CONIN$" | "CONOUT$"
    ) && !stem
        .strip_prefix("COM")
        .or_else(|| stem.strip_prefix("LPT"))
        .is_some_and(|suffix| {
            matches!(
                suffix,
                "1" | "2" | "3" | "4" | "5" | "6" | "7" | "8" | "9" | "¹" | "²" | "³"
            )
        })
}

pub(crate) struct WindowsFile<'a> {
    pub destination: &'a Path,
}
impl<'a> WindowsFile<'a> {
    pub(crate) fn read_pinned(destination: &'a Path) -> Result<EncryptedSnapshot, StorageError> {
        let file = Self { destination };
        let (_, _directories) = file.pin_destination()?;
        file.read()
    }
    pub(crate) fn pin_destination(&self) -> Result<(&Path, Vec<File>), StorageError> {
        use std::path::Component;
        let mut components = self.destination.components();
        let local_drive = matches!(components.next(),
            Some(Component::Prefix(prefix)) if matches!(prefix.kind(),
                std::path::Prefix::Disk(_) | std::path::Prefix::VerbatimDisk(_)));
        if !local_drive
            || components.next() != Some(Component::RootDir)
            || components.any(|part| match part {
                Component::Normal(name) => !is_windows_file_component(name),
                _ => true,
            })
        {
            return Err(StorageError::InvalidLocator);
        }
        let parent = self
            .destination
            .parent()
            .filter(|_| self.destination.is_absolute())
            .ok_or(StorageError::InvalidLocator)?;
        let ancestors: Vec<_> = parent.ancestors().collect();
        let mut directories = Vec::with_capacity(ancestors.len());
        for ancestor in ancestors.into_iter().rev().filter(|path| path.has_root()) {
            let directory = OpenOptions::new()
                .read(true)
                .share_mode(FILE_SHARE_READ | FILE_SHARE_WRITE)
                .custom_flags(FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT)
                .open(ancestor)
                .map_err(read_access_error)?;
            let metadata = directory
                .metadata()
                .map_err(|_| StorageError::Unavailable)?;
            if !metadata.is_dir() || metadata.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT != 0
            {
                return Err(StorageError::Conflict);
            }
            directories.push(directory);
        }
        Ok((parent, directories))
    }

    pub(crate) fn read(&self) -> Result<EncryptedSnapshot, StorageError> {
        self.read_bounded(MAX_SNAPSHOT_BYTES)
    }

    pub(crate) fn read_bounded(&self, limit: usize) -> Result<EncryptedSnapshot, StorageError> {
        self.read_guarded(limit).map(|(snapshot, _file)| snapshot)
    }

    pub(crate) fn read_guarded(
        &self,
        limit: usize,
    ) -> Result<(EncryptedSnapshot, File), StorageError> {
        let (file, length) = self.open_bounded(limit)?;
        let mut bytes = vec![0; length as usize];
        (&file)
            .read_exact(&mut bytes)
            .map_err(|_| StorageError::Unavailable)?;
        Ok((
            EncryptedSnapshot {
                bytes,
                version: StorageVersion(1),
            },
            file,
        ))
    }

    pub(crate) fn open_bounded(&self, limit: usize) -> Result<(File, u64), StorageError> {
        let (file, length) = self.open_regular()?;
        if length > limit.min(MAX_SNAPSHOT_BYTES) as u64 {
            return Err(StorageError::ResourceLimit);
        }
        Ok((file, length))
    }

    pub(crate) fn open_regular(&self) -> Result<(File, u64), StorageError> {
        let file = OpenOptions::new()
            .read(true)
            .share_mode(FILE_SHARE_READ)
            .custom_flags(FILE_FLAG_OPEN_REPARSE_POINT)
            .open(self.destination)
            .map_err(|error| match error.kind() {
                ErrorKind::NotFound => StorageError::NotFound,
                _ => StorageError::Unavailable,
            })?;
        let metadata = file.metadata().map_err(|_| StorageError::Unavailable)?;
        if !metadata.is_file() || metadata.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT != 0 {
            return Err(StorageError::Conflict);
        }
        Ok((file, metadata.len()))
    }
}

pub(crate) fn lock_regular_file(path: &Path) -> Result<File, StorageError> {
    let file = OpenOptions::new()
        .read(true)
        .write(true)
        .create(true)
        .truncate(false)
        .share_mode(FILE_SHARE_READ | FILE_SHARE_WRITE)
        .custom_flags(FILE_FLAG_OPEN_REPARSE_POINT)
        .open(path)
        .map_err(read_access_error)?;
    if !file.metadata().is_ok_and(|metadata| {
        metadata.is_file() && metadata.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT == 0
    }) {
        return Err(StorageError::InvalidLocator);
    }
    file.try_lock().map_err(|error| match error {
        TryLockError::WouldBlock => StorageError::Conflict,
        TryLockError::Error(_) => StorageError::Unavailable,
    })?;
    Ok(file)
}

/// Local private metadata namespace pinned against directory replacement.
/// The caller supplies an app-owned directory and fixed internal file names.
#[cfg(feature = "windows-transaction")]
pub struct WindowsMetadataDirectory {
    path: std::path::PathBuf,
    directory: File,
    _ancestors: Vec<File>,
}

#[cfg(feature = "windows-transaction")]
impl WindowsMetadataDirectory {
    pub fn open(path: &Path) -> Result<Self, StorageError> {
        let path = path.to_owned();
        let probe = path.join(".enrollment.lock");
        let (_, ancestors) = (WindowsFile {
            destination: &probe,
        })
        .pin_destination()?;
        let directory = open_directory_for_sync(&path)?;
        Ok(Self {
            path,
            directory,
            _ancestors: ancestors,
        })
    }

    pub fn handle(&self) -> &File {
        &self.directory
    }

    pub fn lock(&self) -> Result<File, StorageError> {
        lock_regular_file(&self.path.join(".enrollment.lock"))
    }

    pub fn sync(&self) -> Result<(), StorageError> {
        self.directory
            .sync_all()
            .map_err(|_| StorageError::Unavailable)
    }

    pub fn read(&self, name: &str, limit: usize) -> Result<(Vec<u8>, File), StorageError> {
        let path = self.child(name)?;
        let (snapshot, file) = (WindowsFile { destination: &path }).read_guarded(limit)?;
        Ok((snapshot.bytes, file))
    }

    pub fn child(&self, name: &str) -> Result<std::path::PathBuf, StorageError> {
        let path = Path::new(name);
        if path.file_name() != Some(path.as_os_str())
            || !is_windows_file_component(path.as_os_str())
        {
            return Err(StorageError::InvalidLocator);
        }
        Ok(self.path.join(path))
    }
}
