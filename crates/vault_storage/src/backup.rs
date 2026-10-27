//! Encrypted automatic-backup files and their index in one private directory.
//! Native owns when to call this store; this module owns only bounded file IO.
use std::{
    fs::{self, File, OpenOptions},
    io::{self, Read, Write},
    os::unix::fs::{OpenOptionsExt, PermissionsExt},
    path::{Path, PathBuf},
};
use vault_application::backup::{BackupDescriptor, BackupIndex, BackupKind, MAX_INDEX_BYTES};

const MAX_BACKUP_BYTES: usize = 32 * 1024 * 1024;
const INDEX_NAME: &str = "index.json";
const INDEX_TEMP: &str = "index.json.tmp";

#[derive(Debug)]
pub enum BackupError {
    Io,
    Invalid,
    ResourceLimit,
    Corrupt,
}
impl std::fmt::Display for BackupError {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        formatter.write_str(match self {
            Self::Io => "backup io failed",
            Self::Invalid => "invalid backup request",
            Self::ResourceLimit => "backup limit reached",
            Self::Corrupt => "backup index is corrupt",
        })
    }
}
impl std::error::Error for BackupError {}

pub struct BackupWorkspace {
    root: PathBuf,
    vault_id: String,
    limit: usize,
}

impl BackupWorkspace {
    pub fn open(root: &Path, vault_id: &str, limit: usize) -> Result<Self, BackupError> {
        let index = BackupIndex::new(vault_id, limit).map_err(|_| BackupError::Invalid)?;
        fs::create_dir_all(root).map_err(|_| BackupError::Io)?;
        let metadata = fs::symlink_metadata(root).map_err(|_| BackupError::Io)?;
        if !metadata.is_dir() || metadata.permissions().mode() & 0o077 != 0 {
            return Err(BackupError::Invalid);
        }
        let workspace = Self {
            root: root.to_owned(),
            vault_id: index.vault_id().to_owned(),
            limit,
        };
        if !workspace.root.join(INDEX_NAME).exists() {
            workspace.save_index(&index)?;
        }
        Ok(workspace)
    }

    pub fn vault_id(&self) -> &str {
        &self.vault_id
    }

    pub fn load_index(&self) -> Result<BackupIndex, BackupError> {
        let path = self.root.join(INDEX_NAME);
        let bytes = match read_bounded(&path, MAX_INDEX_BYTES) {
            Ok(bytes) => bytes,
            Err(error) if error.kind() == io::ErrorKind::NotFound => {
                return BackupIndex::new(&self.vault_id, self.limit)
                    .map_err(|_| BackupError::Invalid);
            }
            Err(_) => return Err(BackupError::Io),
        };
        BackupIndex::decode(&bytes).map_err(|_| BackupError::Corrupt)
    }

    /// Write the encrypted bytes first, then atomically replace the index. Old
    /// files are removed only after the new index is durable; a crash can leave
    /// an orphan backup but never an index pointing at missing bytes.
    pub fn create_snapshot(
        &self,
        now: u64,
        kind: BackupKind,
        bytes: &[u8],
    ) -> Result<BackupDescriptor, BackupError> {
        if kind == BackupKind::Manual || bytes.is_empty() || bytes.len() > MAX_BACKUP_BYTES {
            return Err(BackupError::ResourceLimit);
        }
        let mut index = self.load_index()?;
        let sequence = index
            .entries()
            .iter()
            .map(|entry| entry.sequence)
            .max()
            .unwrap_or(0)
            .checked_add(1)
            .ok_or(BackupError::ResourceLimit)?;
        let descriptor = BackupDescriptor {
            vault_id: self.vault_id.clone(),
            unix_seconds: now,
            kind,
            sequence,
        };
        let name = descriptor.file_name().map_err(|_| BackupError::Invalid)?;
        self.write_file(&name, bytes)?;
        index
            .add(descriptor.clone())
            .map_err(|_| BackupError::Invalid)?;
        let removed = index.prune(now);
        self.save_index(&index)?;
        for entry in removed {
            if let Ok(name) = entry.file_name() {
                let _ = fs::remove_file(self.root.join(name));
            }
        }
        Ok(descriptor)
    }

    /// True when no automatic/high-risk backup has been recorded for the UTC
    /// day containing `now`. Manual points never suppress the daily snapshot.
    pub fn automatic_due(&self, now: u64) -> Result<bool, BackupError> {
        let index = self.load_index()?;
        let day = now / 86_400;
        Ok(index
            .entries()
            .iter()
            .filter(|entry| entry.kind != BackupKind::Manual)
            .all(|entry| entry.unix_seconds / 86_400 != day))
    }

    pub fn snapshot_size(&self, name: &str) -> Result<u64, BackupError> {
        validate_name(name)?;
        let metadata = fs::symlink_metadata(self.root.join(name)).map_err(|_| BackupError::Io)?;
        if !metadata.is_file() || metadata.len() > MAX_BACKUP_BYTES as u64 {
            return Err(BackupError::Invalid);
        }
        Ok(metadata.len())
    }

    pub fn read_snapshot(&self, name: &str) -> Result<Vec<u8>, BackupError> {
        validate_name(name)?;
        read_bounded(&self.root.join(name), MAX_BACKUP_BYTES).map_err(|_| BackupError::Io)
    }

    pub fn remove_snapshot(&self, name: &str) -> Result<(), BackupError> {
        validate_name(name)?;
        fs::remove_file(self.root.join(name)).map_err(|_| BackupError::Io)
    }

    fn write_file(&self, name: &str, bytes: &[u8]) -> Result<(), BackupError> {
        let path = self.root.join(name);
        let mut file = OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .custom_flags(libc::O_NOFOLLOW)
            .open(path)
            .map_err(|_| BackupError::Io)?;
        file.write_all(bytes).map_err(|_| BackupError::Io)?;
        file.sync_all().map_err(|_| BackupError::Io)
    }

    fn save_index(&self, index: &BackupIndex) -> Result<(), BackupError> {
        let bytes = index.encode().map_err(|_| BackupError::ResourceLimit)?;
        let temporary = self.root.join(INDEX_TEMP);
        let _ = fs::remove_file(&temporary);
        let mut file = OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .custom_flags(libc::O_NOFOLLOW)
            .open(&temporary)
            .map_err(|_| BackupError::Io)?;
        file.write_all(&bytes).map_err(|_| BackupError::Io)?;
        file.sync_all().map_err(|_| BackupError::Io)?;
        fs::rename(&temporary, self.root.join(INDEX_NAME)).map_err(|_| BackupError::Io)?;
        File::open(&self.root)
            .and_then(|directory| directory.sync_all())
            .map_err(|_| BackupError::Io)
    }
}

fn validate_name(name: &str) -> Result<(), BackupError> {
    vault_application::backup::parse_backup_name(name).map_err(|_| BackupError::Invalid)?;
    Ok(())
}

fn read_bounded(path: &Path, maximum: usize) -> io::Result<Vec<u8>> {
    let file = OpenOptions::new()
        .read(true)
        .custom_flags(libc::O_NOFOLLOW)
        .open(path)?;
    if !file.metadata()?.is_file() || file.metadata()?.len() > maximum as u64 {
        return Err(io::Error::other("backup file rejected"));
    }
    let mut bytes = Vec::new();
    file.take(maximum as u64 + 1).read_to_end(&mut bytes)?;
    if bytes.len() > maximum {
        return Err(io::Error::other("backup file too large"));
    }
    Ok(bytes)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::symlink;

    fn workspace() -> (tempfile::TempDir, BackupWorkspace) {
        let dir = tempfile::tempdir().unwrap();
        fs::set_permissions(dir.path(), fs::Permissions::from_mode(0o700)).unwrap();
        let workspace = BackupWorkspace::open(dir.path(), "0123456789abcdef", 4).unwrap();
        (dir, workspace)
    }

    #[test]
    fn snapshots_are_encrypted_files_with_a_persisted_pruned_index() {
        let (dir, workspace) = workspace();
        for day in 0..8 {
            workspace
                .create_snapshot(day * 86_400, BackupKind::Automatic, &[day as u8; 8])
                .unwrap();
        }
        let high = workspace
            .create_snapshot(2 * 86_400, BackupKind::HighRisk, b"high-risk")
            .unwrap();
        let index = workspace.load_index().unwrap();
        assert!(
            index
                .entries()
                .iter()
                .any(|entry| entry.sequence == high.sequence)
        );
        assert!(index.entries().len() <= 4);
        assert_eq!(
            workspace.read_snapshot(&high.file_name().unwrap()).unwrap(),
            b"high-risk"
        );
        let reopened = BackupWorkspace::open(dir.path(), "0123456789abcdef", 4).unwrap();
        assert_eq!(reopened.load_index().unwrap(), index);
    }

    #[test]
    fn invalid_names_and_symlinks_are_rejected() {
        let (dir, workspace) = workspace();
        assert!(workspace.read_snapshot("../index.json").is_err());
        assert!(
            workspace
                .remove_snapshot("keeplune-backup-0123456789abcdef-1-a-1.kdbx")
                .is_err()
        );
        let outside = dir.path().parent().unwrap().join("outside-backup");
        fs::write(&outside, b"secret").unwrap();
        let link = dir
            .path()
            .join("keeplune-backup-0123456789abcdef-1-a-1.kdbx");
        symlink(&outside, &link).unwrap();
        assert!(
            workspace
                .read_snapshot(link.file_name().unwrap().to_str().unwrap())
                .is_err()
        );
        let _ = fs::remove_file(outside);
    }

    #[test]
    fn corrupt_index_is_not_silently_replaced() {
        let (dir, _) = workspace();
        fs::write(dir.path().join(INDEX_NAME), b"not json").unwrap();
        let workspace = BackupWorkspace::open(dir.path(), "0123456789abcdef", 4).unwrap();
        assert!(matches!(workspace.load_index(), Err(BackupError::Corrupt)));
        assert!(matches!(
            workspace.create_snapshot(1, BackupKind::Automatic, b"x"),
            Err(BackupError::Corrupt)
        ));
    }
}
