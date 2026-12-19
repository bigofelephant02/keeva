//! Atomic writes for device-local JSON metadata.

use std::ffi::OsStr;
use std::fs::{self, OpenOptions};
use std::io::{self, Write};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

use serde::Serialize;

static NEXT_TEMP_ID: AtomicU64 = AtomicU64::new(0);

#[derive(Debug)]
pub(crate) enum WriteError {
    NotPublished(io::Error),
    PublishedUnsynced(io::Error),
}

impl WriteError {
    pub(crate) fn into_io(self) -> io::Error {
        match self {
            Self::NotPublished(error) | Self::PublishedUnsynced(error) => error,
        }
    }
}

pub(crate) fn write_json(path: &Path, value: &impl Serialize) -> io::Result<()> {
    let data = serde_json::to_vec_pretty(value).map_err(io::Error::other)?;
    write_bytes(path, &data)
}

/// Atomically writes already serialized data. Callers serialize once and reuse the bytes.
pub(crate) fn write_bytes(path: &Path, data: &[u8]) -> io::Result<()> {
    write_bytes_checked(path, data).map_err(WriteError::into_io)
}

pub(crate) fn write_bytes_checked(path: &Path, data: &[u8]) -> Result<(), WriteError> {
    write_bytes_with(path, data, sync_parent_dir)
}

pub(crate) fn create_temp_0600(
    parent: &Path,
    base_name: &OsStr,
) -> io::Result<(PathBuf, fs::File)> {
    let mut options = OpenOptions::new();
    options.write(true).create_new(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt as _;
        options.mode(0o600);
    }
    loop {
        let id = NEXT_TEMP_ID.fetch_add(1, Ordering::Relaxed);
        let mut temp_name = base_name.to_os_string();
        temp_name.push(format!(".{}.{id}.tmp", std::process::id()));
        let temp = parent.join(temp_name);
        match options.open(&temp) {
            Ok(file) => return Ok((temp, file)),
            Err(error) if error.kind() == io::ErrorKind::AlreadyExists => continue,
            Err(error) => return Err(error),
        }
    }
}

pub(crate) fn check_regular_0600(meta: &fs::Metadata) -> io::Result<()> {
    if !meta.is_file() {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "target is not a regular file",
        ));
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt as _;
        if meta.permissions().mode() & 0o777 != 0o600 {
            return Err(io::Error::new(
                io::ErrorKind::PermissionDenied,
                "unsafe file permissions",
            ));
        }
    }
    #[cfg(windows)]
    {
        use std::os::windows::fs::MetadataExt as _;
        const FILE_ATTRIBUTE_REPARSE_POINT: u32 = 0x0400;
        if meta.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT != 0 {
            return Err(io::Error::new(
                io::ErrorKind::PermissionDenied,
                "target is a reparse point",
            ));
        }
    }
    Ok(())
}

pub(crate) fn same_file_identity(expected: &fs::Metadata, opened: &fs::Metadata) -> bool {
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt as _;
        expected.dev() == opened.dev() && expected.ino() == opened.ino()
    }
    #[cfg(windows)]
    {
        use std::os::windows::fs::MetadataExt as _;
        expected.creation_time() == opened.creation_time()
            && expected.file_attributes() == opened.file_attributes()
    }
    #[cfg(not(any(unix, windows)))]
    {
        let _ = (expected, opened);
        true
    }
}

pub(crate) fn write_bytes_with<F>(
    path: &Path,
    data: &[u8],
    sync_parent: F,
) -> Result<(), WriteError>
where
    F: FnOnce(&Path) -> io::Result<()>,
{
    let name = path
        .file_name()
        .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidInput, "missing file name"))
        .map_err(WriteError::NotPublished)?;
    let parent = path
        .parent()
        .filter(|parent| !parent.as_os_str().is_empty())
        .unwrap_or_else(|| Path::new("."));
    fs::create_dir_all(parent).map_err(WriteError::NotPublished)?;

    let (temp, mut file) = create_temp_0600(parent, name).map_err(WriteError::NotPublished)?;

    let written = file.write_all(data).and_then(|()| file.sync_all());
    drop(file);
    let published = written.and_then(|()| fs::rename(&temp, path));
    if let Err(error) = published {
        let _ = fs::remove_file(temp);
        return Err(WriteError::NotPublished(error));
    }
    sync_parent(parent).map_err(WriteError::PublishedUnsynced)
}

#[cfg(unix)]
pub(crate) fn sync_parent_dir(parent: &Path) -> io::Result<()> {
    fs::File::open(parent)?.sync_all()
}

#[cfg(not(unix))]
pub(crate) fn sync_parent_dir(_parent: &Path) -> io::Result<()> {
    // TODO: implement directory metadata flush when non-Unix targets are added.
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[cfg(unix)]
    #[test]
    fn parent_dir_sync_permission_failure_is_propagated_without_forging_success() {
        use std::os::unix::fs::PermissionsExt as _;

        let root = tempfile::tempdir().unwrap();
        let dir = root.path().join("meta");
        fs::create_dir(&dir).unwrap();
        let path = dir.join("state.json");
        write_bytes(&path, b"synthetic-v1").unwrap();
        assert_eq!(
            fs::metadata(&path).unwrap().permissions().mode() & 0o777,
            0o600
        );

        // Allow creating/renaming entries (wx) while denying directory read-open (r)
        // so post-rename sync_parent_dir fails with EACCES.
        fs::set_permissions(&dir, fs::Permissions::from_mode(0o300)).unwrap();
        let checked = write_bytes_checked(&path, b"synthetic-v2");
        let wrapper = write_bytes(&path, b"synthetic-v3");
        fs::set_permissions(&dir, fs::Permissions::from_mode(0o700)).unwrap();

        assert!(matches!(
            checked,
            Err(WriteError::PublishedUnsynced(ref err)) if err.kind() == io::ErrorKind::PermissionDenied
        ));
        assert_eq!(
            wrapper.as_ref().map_err(io::Error::kind),
            Err(io::ErrorKind::PermissionDenied),
            "parent dir sync failure (EACCES) must not be masked as success"
        );
        assert_eq!(fs::read(&path).unwrap(), b"synthetic-v3");
    }

    #[test]
    fn write_bytes_with_distinguishes_not_published_and_published_unsynced() {
        let root = tempfile::tempdir().unwrap();
        let path = root.path().join("state.json");
        write_bytes_checked(&path, b"synthetic-v1").unwrap();

        let pre_err = write_bytes_with(&root.path().join(""), b"synthetic-v2", |_| {
            panic!("sync_parent must not run when publication fails before rename");
        });
        assert!(matches!(pre_err, Err(WriteError::NotPublished(_))));
        assert_eq!(fs::read(&path).unwrap(), b"synthetic-v1");

        let post_err = write_bytes_with(&path, b"synthetic-v2", |_| {
            Err(io::Error::other("synthetic post-rename fsync failure"))
        });
        assert!(matches!(post_err, Err(WriteError::PublishedUnsynced(_))));
        assert_eq!(fs::read(&path).unwrap(), b"synthetic-v2");
    }

    #[test]
    fn same_file_identity_matches_after_inplace_write_and_detects_distinct_files() {
        let root = tempfile::tempdir().unwrap();
        let a = root.path().join("a.json");
        let b = root.path().join("b.json");
        write_bytes(&a, b"synthetic-a").unwrap();
        let meta_a = fs::metadata(&a).unwrap();
        // In-place truncation keeps file identity invariant across Unix and Windows.
        fs::OpenOptions::new()
            .write(true)
            .open(&a)
            .unwrap()
            .set_len(4)
            .unwrap();
        let meta_a_truncated = fs::metadata(&a).unwrap();
        assert!(same_file_identity(&meta_a, &meta_a_truncated));
        // Wait past filesystem timestamp granularity so a new file has a distinct creation time.
        std::thread::sleep(std::time::Duration::from_millis(20));
        write_bytes(&b, b"synthetic-b").unwrap();
        let meta_b = fs::metadata(&b).unwrap();
        assert!(!same_file_identity(&meta_a, &meta_b));
    }

    #[cfg(unix)]
    #[test]
    fn write_bytes_preserves_0600_and_does_not_follow_target_symlink() {
        use std::os::unix::fs::{PermissionsExt as _, symlink};

        let root = tempfile::tempdir().unwrap();
        let outside = root.path().join("outside.json");
        fs::write(&outside, b"outside-sentinel").unwrap();
        fs::set_permissions(&outside, fs::Permissions::from_mode(0o644)).unwrap();

        let target = root.path().join("state.json");
        symlink(&outside, &target).unwrap();

        write_bytes(&target, b"synthetic-inner").unwrap();

        assert_eq!(fs::read(&outside).unwrap(), b"outside-sentinel");
        let meta = fs::symlink_metadata(&target).unwrap();
        assert!(!meta.file_type().is_symlink());
        assert_eq!(meta.permissions().mode() & 0o777, 0o600);
        assert_eq!(fs::read(&target).unwrap(), b"synthetic-inner");
    }
}
