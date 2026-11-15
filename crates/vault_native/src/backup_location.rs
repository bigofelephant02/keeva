//! Shared, durable selection of the automatic backup directory. External
//! references are opaque OS capabilities and are never interpreted by Rust.
use crate::{
    Status,
    recent_vaults::{lock, private_options, require_private_file},
};
use std::{
    fs::File,
    io::{ErrorKind, Read, Write},
    path::Path,
};

const INDEX: &str = "backup-location-v1";
const LOCK: &str = "backup-location.lock";
pub(crate) const MAX_REFERENCE: usize = 1024 * 1024 + 65536;

pub(crate) fn load(directory: &Path) -> Result<Vec<u8>, Status> {
    let _lock = lock(directory, LOCK).map_err(|_| Status::StorageUnavailable)?;
    let file = match private_options().open(directory.join(INDEX)) {
        Ok(file) => file,
        Err(error) if error.kind() == ErrorKind::NotFound => return Err(Status::NotFound),
        Err(_) => return Err(Status::StorageUnavailable),
    };
    require_private_file(&file).map_err(|_| Status::StorageUnavailable)?;
    let mut data = Vec::new();
    file.take(MAX_REFERENCE as u64 + 2)
        .read_to_end(&mut data)
        .map_err(|_| Status::StorageUnavailable)?;
    match data.split_first() {
        Some((0, [])) => Ok(Vec::new()),
        Some((1, reference)) if !reference.is_empty() && reference.len() <= MAX_REFERENCE => {
            Ok(reference.to_vec())
        }
        _ => Err(Status::InvalidArgument),
    }
}

pub(crate) fn save(directory: &Path, reference: &[u8], migrate_only: bool) -> Result<(), Status> {
    let _lock = lock(directory, LOCK).map_err(|_| Status::StorageUnavailable)?;
    let path = directory.join(INDEX);
    if migrate_only && path.symlink_metadata().is_ok() {
        return Ok(());
    }
    let mut staged =
        tempfile::NamedTempFile::new_in(directory).map_err(|_| Status::StorageUnavailable)?;
    staged
        .write_all(&[u8::from(!reference.is_empty())])
        .map_err(|_| Status::StorageUnavailable)?;
    staged
        .write_all(reference)
        .map_err(|_| Status::StorageUnavailable)?;
    staged
        .as_file()
        .sync_all()
        .map_err(|_| Status::StorageUnavailable)?;
    staged
        .persist(path)
        .map_err(|_| Status::StorageUnavailable)?;
    #[cfg(unix)]
    File::open(directory)
        .and_then(|file| file.sync_all())
        .map_err(|_| Status::StorageUnavailable)?;
    Ok(())
}

#[cfg(windows)]
pub(crate) struct WindowsLocation {
    pub path: std::path::PathBuf,
    pub is_default: bool,
    pub available: bool,
}

#[cfg(windows)]
pub(crate) fn windows_location(directory: &Path) -> Result<WindowsLocation, Status> {
    let reference = match load(directory) {
        Ok(reference) => reference,
        Err(Status::NotFound) => Vec::new(),
        Err(error) => return Err(error),
    };
    let is_default = reference.is_empty();
    let path = if is_default {
        directory.join("Backups")
    } else {
        let path = std::str::from_utf8(&reference).map_err(|_| Status::InvalidArgument)?;
        if path.contains('\0') || !Path::new(path).is_absolute() {
            return Err(Status::InvalidArgument);
        }
        path.into()
    };
    let available = (!is_default || std::fs::create_dir_all(&path).is_ok())
        && vault_storage::windows_backup::check_directory(&path).is_ok();
    Ok(WindowsLocation {
        path,
        is_default,
        available,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn explicit_default_cannot_be_replaced_by_a_late_legacy_reference() {
        let root = tempfile::tempdir().unwrap();
        let directory = root.path();
        assert!(matches!(load(directory), Err(Status::NotFound)));
        save(directory, b"synthetic-platform-reference", true).unwrap();
        assert_eq!(load(directory).unwrap(), b"synthetic-platform-reference");
        save(directory, b"", false).unwrap();
        save(directory, b"late-legacy", true).unwrap();
        assert!(load(directory).unwrap().is_empty());
    }
}
