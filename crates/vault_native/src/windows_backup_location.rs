//! Windows backup directory adapter for the shared Rust backup settings store.
use crate::{Status, backup_location, bytes, guard, json_output_limited};
use std::path::Path;

const MAX_PATH_BYTES: usize = 128 * 1024;

fn path(input: &[u8]) -> Result<&Path, Status> {
    let value = std::str::from_utf8(input).map_err(|_| Status::InvalidArgument)?;
    let path = Path::new(value);
    if !path.is_absolute() || value.contains('\0') {
        return Err(Status::InvalidArgument);
    }
    Ok(path)
}

fn select(directory: &Path, reference: &[u8]) -> Result<backup_location::WindowsLocation, Status> {
    if !reference.is_empty() {
        vault_storage::windows_backup::check_directory(path(reference)?)
            .map_err(|_| Status::StorageUnavailable)?;
    }
    backup_location::save(directory, reference, false)?;
    let location = backup_location::windows_location(directory)?;
    if location.is_default != reference.is_empty()
        || (!location.is_default && location.path != path(reference)?)
    {
        return Err(Status::CommitUncertain);
    }
    Ok(location)
}

fn snapshot(location: backup_location::WindowsLocation, flags: &mut u8) -> Result<Vec<u8>, Status> {
    let path = location.path.to_str().ok_or(Status::InvalidArgument)?;
    *flags = u8::from(location.is_default) | (u8::from(location.available) << 1);
    Ok(path.as_bytes().to_vec())
}

/// # Safety
/// Caller-owned readable inputs and writable outputs must satisfy keeplune.h.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_windows_backup_location_snapshot(
    directory: *const u8,
    directory_len: usize,
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
    flags: *mut u8,
) -> u32 {
    guard(|| unsafe {
        if flags.is_null() {
            return Err(Status::InvalidArgument);
        }
        flags.write(0);
        json_output_limited(buffer, capacity, out_len, MAX_PATH_BYTES, || {
            let directory = path(bytes(directory, directory_len, MAX_PATH_BYTES)?)?;
            snapshot(backup_location::windows_location(directory)?, &mut *flags)
        })
    })
}

/// Select an external directory or reset to the default with an empty reference.
/// # Safety
/// The input buffers must satisfy the readable-range contract in keeplune.h.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_windows_backup_location_select(
    directory: *const u8,
    directory_len: usize,
    reference: *const u8,
    reference_len: usize,
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
    flags: *mut u8,
) -> u32 {
    guard(|| unsafe {
        if flags.is_null() {
            return Err(Status::InvalidArgument);
        }
        flags.write(0);
        json_output_limited(buffer, capacity, out_len, MAX_PATH_BYTES, || {
            // Reject inadequate output storage before changing the selection.
            if capacity < MAX_PATH_BYTES {
                return Err(Status::BufferTooSmall);
            }
            let directory = path(bytes(directory, directory_len, MAX_PATH_BYTES)?)?;
            let reference = bytes(reference, reference_len, MAX_PATH_BYTES)?;
            snapshot(select(directory, reference)?, &mut *flags)
        })
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn unavailable_external_directory_does_not_replace_saved_selection() {
        let metadata = tempfile::tempdir().unwrap();
        let external = tempfile::tempdir().unwrap();
        let location = external.path().to_str().unwrap().as_bytes();
        select(metadata.path(), location).unwrap();
        let unavailable = external.path().join("missing");
        assert!(matches!(
            select(metadata.path(), unavailable.to_str().unwrap().as_bytes()),
            Err(Status::StorageUnavailable)
        ));
        assert_eq!(backup_location::load(metadata.path()).unwrap(), location);
        select(metadata.path(), &[]).unwrap();
        assert!(backup_location::load(metadata.path()).unwrap().is_empty());
    }
}
