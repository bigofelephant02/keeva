//! Bounded local JSONL file storage, cached append handle, rotation, and snapshots.

use std::fs::{self, File, OpenOptions};
use std::io::{self, Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};

use super::model::{DIAGNOSTICS_FILE_NAME, MAX_DIAGNOSTIC_FILE_BYTES, MAX_DIAGNOSTIC_FILES};
use super::sanitize::parse_complete_line;

/// Cheap per-file identity (length, mtime, mode); a stat, never a read.
pub(super) type SlotStamp = Option<(u64, Option<std::time::SystemTime>, u32)>;
pub(super) type DirStamp = [SlotStamp; MAX_DIAGNOSTIC_FILES];

pub(super) struct CachedLogHandle {
    file: File,
    #[cfg(unix)]
    dev: u64,
    #[cfg(unix)]
    ino: u64,
    len: u64,
}

impl CachedLogHandle {
    fn from_file(file: File, len: u64) -> io::Result<Self> {
        let meta = file.metadata()?;
        validate_existing_log_meta(&meta)?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::MetadataExt as _;
            Ok(Self {
                file,
                dev: meta.dev(),
                ino: meta.ino(),
                len,
            })
        }
        #[cfg(not(unix))]
        {
            Ok(Self { file, len })
        }
    }

    fn matches_meta(&self, meta: &fs::Metadata) -> bool {
        #[cfg(unix)]
        {
            use std::os::unix::fs::MetadataExt as _;
            self.dev == meta.dev() && self.ino == meta.ino()
        }
        #[cfg(not(unix))]
        {
            let _ = meta;
            true
        }
    }
}

pub(super) fn file_slots_oldest_to_newest(dir: &Path) -> [PathBuf; MAX_DIAGNOSTIC_FILES] {
    [
        dir.join(format!("{DIAGNOSTICS_FILE_NAME}.2")),
        dir.join(format!("{DIAGNOSTICS_FILE_NAME}.1")),
        dir.join(DIAGNOSTICS_FILE_NAME),
    ]
}

pub(super) fn dir_stamp(dir: &Path) -> DirStamp {
    file_slots_oldest_to_newest(dir).map(|path| {
        let meta = fs::symlink_metadata(path).ok()?;
        #[cfg(unix)]
        let mode = {
            use std::os::unix::fs::PermissionsExt as _;
            meta.permissions().mode()
        };
        #[cfg(not(unix))]
        let mode = u32::from(meta.permissions().readonly());
        Some((meta.len(), meta.modified().ok(), mode))
    })
}

fn ensure_diagnostics_dir(dir: &Path) -> io::Result<()> {
    match fs::symlink_metadata(dir) {
        Ok(meta) if meta.is_dir() => Ok(()),
        Ok(_) => Err(io::Error::new(
            io::ErrorKind::AlreadyExists,
            "diagnostics path is not a directory",
        )),
        Err(e) if e.kind() == io::ErrorKind::NotFound => {
            fs::create_dir_all(dir)?;
            set_dir_perms_0700(dir)
        }
        Err(e) => Err(e),
    }
}

#[cfg(unix)]
fn set_dir_perms_0700(path: &Path) -> io::Result<()> {
    use std::os::unix::fs::PermissionsExt as _;
    fs::set_permissions(path, fs::Permissions::from_mode(0o700))
}

#[cfg(not(unix))]
fn set_dir_perms_0700(_path: &Path) -> io::Result<()> {
    Ok(())
}

#[cfg(unix)]
fn set_new_file_perms_0600(file: &File) -> io::Result<()> {
    use std::os::unix::fs::PermissionsExt as _;
    file.set_permissions(fs::Permissions::from_mode(0o600))
}

#[cfg(not(unix))]
fn set_new_file_perms_0600(_file: &File) -> io::Result<()> {
    Ok(())
}

fn validate_existing_log_meta(meta: &fs::Metadata) -> io::Result<()> {
    if !meta.is_file() {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "diagnostics log target is not a regular file",
        ));
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt as _;
        if meta.permissions().mode() & 0o777 != 0o600 {
            return Err(io::Error::new(
                io::ErrorKind::PermissionDenied,
                "unsafe diagnostic log permissions",
            ));
        }
    }
    Ok(())
}

fn same_file_identity(expected: &fs::Metadata, opened: &fs::Metadata) -> bool {
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt as _;
        expected.dev() == opened.dev() && expected.ino() == opened.ino()
    }
    #[cfg(not(unix))]
    {
        let _ = (expected, opened);
        true
    }
}

fn open_verified_read(path: &Path, expected: &fs::Metadata) -> io::Result<File> {
    let file = File::open(path)?;
    let opened = file.metadata()?;
    validate_existing_log_meta(&opened)?;
    if !same_file_identity(expected, &opened) {
        return Err(io::Error::other("diagnostic log identity changed"));
    }
    Ok(file)
}

fn create_new_append_0600(path: &Path) -> io::Result<CachedLogHandle> {
    let mut options = OpenOptions::new();
    options.write(true).create_new(true).append(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt as _;
        options.mode(0o600);
    }
    let file = options.open(path)?;
    set_new_file_perms_0600(&file)?;
    CachedLogHandle::from_file(file, 0)
}

fn open_existing_append_0600(
    path: &Path,
    expected: &fs::Metadata,
    len: u64,
) -> io::Result<CachedLogHandle> {
    let file = OpenOptions::new().append(true).open(path)?;
    let opened = file.metadata()?;
    validate_existing_log_meta(&opened)?;
    if !same_file_identity(expected, &opened) {
        return Err(io::Error::other("diagnostic log identity changed"));
    }
    CachedLogHandle::from_file(file, len)
}

fn ends_with_newline_checked(path: &Path, expected: &fs::Metadata, len: u64) -> io::Result<bool> {
    if len == 0 {
        return Ok(true);
    }
    let mut file = open_verified_read(path, expected)?;
    file.seek(SeekFrom::Start(len - 1))?;
    let mut last = [0u8; 1];
    file.read_exact(&mut last)?;
    Ok(last[0] == b'\n')
}

fn truncate_to_last_newline_checked(path: &Path, expected: &fs::Metadata) -> io::Result<u64> {
    let mut file = OpenOptions::new().read(true).write(true).open(path)?;
    let opened = file.metadata()?;
    validate_existing_log_meta(&opened)?;
    if !same_file_identity(expected, &opened) {
        return Err(io::Error::other("diagnostic log identity changed"));
    }
    let len = opened.len();
    if len == 0 {
        return Ok(0);
    }
    let mut pos = len;
    let mut buf = [0u8; 8192];
    while pos > 0 {
        let chunk_len = pos.min(buf.len() as u64) as usize;
        pos -= chunk_len as u64;
        file.seek(SeekFrom::Start(pos))?;
        file.read_exact(&mut buf[..chunk_len])?;
        if let Some(rel) = buf[..chunk_len].iter().rposition(|&b| b == b'\n') {
            let new_len = pos + rel as u64 + 1;
            file.set_len(new_len)?;
            return Ok(new_len);
        }
    }
    file.set_len(0)?;
    Ok(0)
}

fn remove_file_if_exists(path: &Path) -> io::Result<()> {
    match fs::remove_file(path) {
        Ok(()) => Ok(()),
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(()),
        Err(e) => Err(e),
    }
}

fn check_existing_log_if_present(path: &Path) -> io::Result<bool> {
    match fs::symlink_metadata(path) {
        Ok(meta) => {
            validate_existing_log_meta(&meta)?;
            Ok(true)
        }
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(false),
        Err(e) => Err(e),
    }
}

fn rotate_files(dir: &Path) -> io::Result<()> {
    let p2 = dir.join(format!("{DIAGNOSTICS_FILE_NAME}.2"));
    let p1 = dir.join(format!("{DIAGNOSTICS_FILE_NAME}.1"));
    let p0 = dir.join(DIAGNOSTICS_FILE_NAME);

    let p1_exists = check_existing_log_if_present(&p1)?;
    let p0_exists = check_existing_log_if_present(&p0)?;
    remove_file_if_exists(&p2)?;
    if p1_exists {
        fs::rename(&p1, &p2)?;
    }
    if p0_exists {
        fs::rename(&p0, &p1)?;
    }
    Ok(())
}

fn prepare_handle_for_existing(
    dir: &Path,
    current: &Path,
    meta: &fs::Metadata,
    line_len: usize,
    cached: &mut Option<CachedLogHandle>,
) -> io::Result<()> {
    validate_existing_log_meta(meta)?;
    if !cached
        .as_ref()
        .is_some_and(|handle| handle.matches_meta(meta))
    {
        *cached = None;
    }
    let current_len = match cached.as_ref() {
        Some(handle) if handle.len == meta.len() => handle.len,
        _ => {
            *cached = None;
            let len = meta.len();
            if len > 0 && !ends_with_newline_checked(current, meta, len)? {
                truncate_to_last_newline_checked(current, meta)?
            } else {
                len
            }
        }
    };
    if current_len > 0
        && current_len.saturating_add(line_len as u64) > MAX_DIAGNOSTIC_FILE_BYTES as u64
    {
        *cached = None;
        rotate_files(dir)?;
        *cached = Some(create_new_append_0600(current)?);
    } else if cached.is_none() {
        *cached = Some(open_existing_append_0600(current, meta, current_len)?);
    }
    Ok(())
}

/// Appends one complete JSONL line using a cached handle when safe, reopening on
/// missing files, rotation, clear, or external inode replacement without repairing
/// illegal permissions.
pub(super) fn write_line_with_rotation(
    dir: &Path,
    line_bytes: &[u8],
    cached: &mut Option<CachedLogHandle>,
) -> io::Result<()> {
    ensure_diagnostics_dir(dir)?;
    let current = dir.join(DIAGNOSTICS_FILE_NAME);
    match fs::symlink_metadata(&current) {
        Ok(meta) => {
            if let Err(err) =
                prepare_handle_for_existing(dir, &current, &meta, line_bytes.len(), cached)
            {
                *cached = None;
                return Err(err);
            }
        }
        Err(e) if e.kind() == io::ErrorKind::NotFound => {
            *cached = None;
            *cached = Some(create_new_append_0600(&current)?);
        }
        Err(e) => {
            *cached = None;
            return Err(e);
        }
    }

    let Some(handle) = cached.as_mut() else {
        return Err(io::Error::other("missing diagnostic log handle"));
    };
    if let Err(err) = handle
        .file
        .write_all(line_bytes)
        .and_then(|()| handle.file.flush())
    {
        *cached = None;
        return Err(err);
    }
    handle.len += line_bytes.len() as u64;
    Ok(())
}

pub(super) fn remove_all_log_files(dir: &Path) -> io::Result<()> {
    match fs::symlink_metadata(dir) {
        Ok(meta) if meta.is_dir() => {}
        Ok(_) => {
            return Err(io::Error::new(
                io::ErrorKind::NotADirectory,
                "diagnostics path is not a directory",
            ));
        }
        Err(err) if err.kind() == io::ErrorKind::NotFound => return Ok(()),
        Err(err) => return Err(err),
    }
    for path in file_slots_oldest_to_newest(dir) {
        remove_file_if_exists(&path)?;
    }
    Ok(())
}

fn read_checked_log_bytes(path: &Path) -> io::Result<Option<Vec<u8>>> {
    let meta = match fs::symlink_metadata(path) {
        Ok(meta) => meta,
        Err(err) if err.kind() == io::ErrorKind::NotFound => return Ok(None),
        Err(err) => return Err(err),
    };
    validate_existing_log_meta(&meta)?;
    let mut file = open_verified_read(path, &meta)?;
    let mut bytes = Vec::new();
    file.read_to_end(&mut bytes)?;
    Ok(Some(bytes))
}

pub(super) fn file_has_valid_record(path: &Path) -> io::Result<bool> {
    let Some(bytes) = read_checked_log_bytes(path)? else {
        return Ok(false);
    };
    Ok(bytes
        .split_inclusive(|&b| b == b'\n')
        .any(|chunk| parse_complete_line(chunk).is_some()))
}

pub(super) fn append_valid_lines(path: &Path, out: &mut Vec<u8>) -> io::Result<()> {
    let Some(bytes) = read_checked_log_bytes(path)? else {
        return Ok(());
    };
    for chunk in bytes.split_inclusive(|&b| b == b'\n') {
        if let Some(record) = parse_complete_line(chunk)
            && serde_json::to_writer(&mut *out, &record).is_ok()
        {
            out.push(b'\n');
        }
    }
    Ok(())
}
