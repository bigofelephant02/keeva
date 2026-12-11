//! Bounded device-local ciphertext and directory filesystem helpers.

use std::fs::{self, OpenOptions};
use std::io::{self, Read as _, Write as _};
use std::path::Path;
use std::sync::atomic::{AtomicU64, Ordering};

use sha2::{Digest as _, Sha256};
use zeroize::Zeroizing;

use super::super::RemoteError;
use super::CacheEntry;

static NEXT_TEMP_ID: AtomicU64 = AtomicU64::new(0);

pub(super) fn sha256_hex(bytes: &[u8]) -> String {
    hex::encode(Sha256::digest(bytes))
}

pub(super) fn next_ciphertext_file_name(
    dir: &Path,
    existing_entries: &[CacheEntry],
    vault_id: &str,
    content_sha256_hex: &str,
) -> io::Result<String> {
    loop {
        let seq = NEXT_TEMP_ID.fetch_add(1, Ordering::Relaxed);
        let mut hasher = Sha256::new();
        hasher.update(b"keelune-remote-cache-entry-v1\0");
        hasher.update((vault_id.len() as u64).to_le_bytes());
        hasher.update(vault_id.as_bytes());
        hasher.update(content_sha256_hex.as_bytes());
        hasher.update(std::process::id().to_le_bytes());
        hasher.update(seq.to_le_bytes());
        let candidate = format!("{}.kdbx", hex::encode(hasher.finalize()));
        if existing_entries
            .iter()
            .any(|entry| entry.file_name == candidate)
        {
            continue;
        }
        match fs::symlink_metadata(dir.join(&candidate)) {
            Err(error) if error.kind() == io::ErrorKind::NotFound => return Ok(candidate),
            Ok(_) => continue,
            Err(error) => return Err(error),
        }
    }
}

pub(super) fn check_dir(dir: &Path) -> io::Result<()> {
    if !fs::symlink_metadata(dir)?.is_dir() {
        return Err(io::Error::other("invalid cache directory"));
    }
    Ok(())
}

pub(super) fn prepare_dir(dir: &Path) -> io::Result<()> {
    match fs::symlink_metadata(dir) {
        Ok(metadata) if !metadata.is_dir() => {
            return Err(io::Error::other("invalid cache directory"));
        }
        Ok(_) => {}
        Err(error) if error.kind() == io::ErrorKind::NotFound => {
            let mut builder = fs::DirBuilder::new();
            builder.recursive(true);
            #[cfg(unix)]
            {
                use std::os::unix::fs::DirBuilderExt as _;
                builder.mode(0o700);
            }
            builder.create(dir)?;
        }
        Err(error) => return Err(error),
    }
    check_dir(dir)?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt as _;
        fs::set_permissions(dir, fs::Permissions::from_mode(0o700))?;
    }
    Ok(())
}

pub(super) fn regular_metadata(path: &Path, max_bytes: usize) -> io::Result<fs::Metadata> {
    let metadata = fs::symlink_metadata(path)?;
    if !metadata.is_file() || metadata.len() > max_bytes as u64 {
        return Err(io::Error::other("invalid cache file"));
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt as _;
        if metadata.permissions().mode() & 0o777 != 0o600 {
            return Err(io::Error::other("unsafe cache file permissions"));
        }
    }
    Ok(metadata)
}

pub(super) fn read_regular(path: &Path, max_bytes: usize) -> io::Result<Zeroizing<Vec<u8>>> {
    let entry = regular_metadata(path, max_bytes)?;
    let file = fs::File::open(path)?;
    let opened = file.metadata()?;
    if !opened.is_file() || opened.len() > max_bytes as u64 {
        return Err(io::Error::other("invalid opened cache file"));
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt as _;
        if entry.dev() != opened.dev() || entry.ino() != opened.ino() {
            return Err(io::Error::other("cache file identity changed"));
        }
    }
    let mut bytes = Zeroizing::new(Vec::new());
    file.take(max_bytes as u64 + 1).read_to_end(&mut bytes)?;
    if bytes.len() > max_bytes || bytes.len() as u64 != entry.len() {
        return Err(io::Error::other("cache file size changed"));
    }
    Ok(bytes)
}

pub(super) fn check_write_target(path: &Path, max_bytes: usize) -> io::Result<()> {
    match regular_metadata(path, max_bytes) {
        Ok(_) => Ok(()),
        Err(error) if error.kind() == io::ErrorKind::NotFound => Ok(()),
        Err(error) => Err(error),
    }
}

fn check_new_target(path: &Path) -> io::Result<()> {
    match fs::symlink_metadata(path) {
        Err(error) if error.kind() == io::ErrorKind::NotFound => Ok(()),
        Ok(_) => Err(io::Error::new(
            io::ErrorKind::AlreadyExists,
            "cache file already exists",
        )),
        Err(error) => Err(error),
    }
}

pub(super) fn write_ciphertext(path: &Path, bytes: &[u8]) -> io::Result<()> {
    let parent = path
        .parent()
        .ok_or_else(|| io::Error::other("missing cache directory"))?;
    let name = path
        .file_name()
        .ok_or_else(|| io::Error::other("missing cache file name"))?;
    check_dir(parent)?;
    check_new_target(path)?;
    let mut options = OpenOptions::new();
    options.write(true).create_new(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt as _;
        options.mode(0o600);
    }
    let (temp, mut file) = loop {
        let id = NEXT_TEMP_ID.fetch_add(1, Ordering::Relaxed);
        let mut temp_name = name.to_os_string();
        temp_name.push(format!(".{}.{id}.tmp", std::process::id()));
        let temp = parent.join(temp_name);
        match options.open(&temp) {
            Ok(file) => break (temp, file),
            Err(error) if error.kind() == io::ErrorKind::AlreadyExists => continue,
            Err(error) => return Err(error),
        }
    };
    let written = file.write_all(bytes).and_then(|()| file.sync_all());
    drop(file);
    let result = written.and_then(|()| {
        check_dir(parent)?;
        check_new_target(path)?;
        fs::rename(&temp, path)
    });
    if result.is_err() {
        let _ = fs::remove_file(temp);
    }
    result
}

pub(super) fn delete_ciphertexts(dir: &Path, names: &[String]) -> Result<(), RemoteError> {
    let mut failed = false;
    for name in names {
        // Do not follow a replaced cache directory to delete an external file.
        if check_dir(dir).is_err() {
            failed = true;
            continue;
        }
        match fs::remove_file(dir.join(name)) {
            Ok(()) => {}
            Err(error) if error.kind() == io::ErrorKind::NotFound => {}
            Err(_) => failed = true,
        }
    }
    if failed {
        Err(RemoteError::Storage)
    } else {
        Ok(())
    }
}
