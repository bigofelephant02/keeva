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
const LEGACY_INDEX_NAME: &str = "index.json";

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
        match fs::symlink_metadata(workspace.root.join(workspace.index_name())) {
            Ok(metadata) if metadata.is_file() => {}
            Ok(_) => return Err(BackupError::Invalid),
            Err(error) if error.kind() == io::ErrorKind::NotFound => {
                // A legacy single-vault index is copied only for its owner.
                // Leave the original metadata and every unrelated vault intact.
                workspace.save_index(&workspace.load_index()?)?;
            }
            Err(_) => return Err(BackupError::Io),
        }
        Ok(workspace)
    }

    pub fn vault_id(&self) -> &str {
        &self.vault_id
    }

    fn index_name(&self) -> String {
        format!("index-{}.json", self.vault_id)
    }

    pub fn load_index(&self) -> Result<BackupIndex, BackupError> {
        let (bytes, legacy) =
            match read_bounded(&self.root.join(self.index_name()), MAX_INDEX_BYTES) {
                Ok(bytes) => (bytes, false),
                Err(error) if error.kind() == io::ErrorKind::NotFound => {
                    match read_bounded(&self.root.join(LEGACY_INDEX_NAME), MAX_INDEX_BYTES) {
                        Ok(bytes) => (bytes, true),
                        Err(error) if error.kind() == io::ErrorKind::NotFound => {
                            return BackupIndex::new(&self.vault_id, self.limit)
                                .map_err(|_| BackupError::Invalid);
                        }
                        Err(_) => return Err(BackupError::Io),
                    }
                }
                Err(_) => return Err(BackupError::Io),
            };
        let stored = BackupIndex::decode(&bytes).map_err(|_| BackupError::Corrupt)?;
        BackupIndex::new(stored.vault_id(), stored.limit()).map_err(|_| BackupError::Corrupt)?;
        if stored.vault_id() != self.vault_id && !legacy {
            return Err(BackupError::Corrupt);
        }
        // The current preference controls the next rotation. Merely changing
        // settings or browsing never removes older snapshots.
        let mut current =
            BackupIndex::new(&self.vault_id, self.limit).map_err(|_| BackupError::Invalid)?;
        if stored.vault_id() == self.vault_id {
            for descriptor in stored.entries() {
                current
                    .add(descriptor.clone())
                    .map_err(|_| BackupError::Corrupt)?;
            }
        }
        Ok(current)
    }

    fn validate_name(&self, name: &str) -> Result<(), BackupError> {
        let descriptor =
            vault_application::backup::parse_backup_name(name).map_err(|_| BackupError::Invalid)?;
        if descriptor.vault_id != self.vault_id {
            return Err(BackupError::Invalid);
        }
        Ok(())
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
        self.validate_name(name)?;
        let metadata = fs::symlink_metadata(self.root.join(name)).map_err(|_| BackupError::Io)?;
        if !metadata.is_file() || metadata.len() > MAX_BACKUP_BYTES as u64 {
            return Err(BackupError::Invalid);
        }
        Ok(metadata.len())
    }

    pub fn read_snapshot(&self, name: &str) -> Result<Vec<u8>, BackupError> {
        self.validate_name(name)?;
        read_bounded(&self.root.join(name), MAX_BACKUP_BYTES).map_err(|_| BackupError::Io)
    }

    pub fn remove_snapshot(&self, name: &str) -> Result<(), BackupError> {
        self.validate_name(name)?;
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
        let temporary = self.root.join(format!("{}.tmp", self.index_name()));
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
        fs::rename(&temporary, self.root.join(self.index_name())).map_err(|_| BackupError::Io)?;
        File::open(&self.root)
            .and_then(|directory| directory.sync_all())
            .map_err(|_| BackupError::Io)
    }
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
    fn two_vaults_share_a_directory_without_sharing_indexes_or_rotation() {
        let (dir, first) = workspace();
        let first_point = first
            .create_snapshot(1, BackupKind::Automatic, b"first-ciphertext")
            .unwrap();
        let second = BackupWorkspace::open(dir.path(), "fedcba9876543210", 1).unwrap();
        assert!(second.load_index().unwrap().entries().is_empty());
        assert!(second.automatic_due(1).unwrap());
        for now in 1..=3 {
            second
                .create_snapshot(now, BackupKind::Automatic, b"second-ciphertext")
                .unwrap();
        }
        assert_eq!(second.load_index().unwrap().entries().len(), 1);
        assert_eq!(
            first.load_index().unwrap().entries(),
            std::slice::from_ref(&first_point)
        );
        assert_eq!(
            first
                .read_snapshot(&first_point.file_name().unwrap())
                .unwrap(),
            b"first-ciphertext"
        );
    }

    #[test]
    fn a_vault_cannot_read_or_remove_another_vaults_named_backup() {
        let (dir, first) = workspace();
        let point = first
            .create_snapshot(1, BackupKind::Automatic, b"first-ciphertext")
            .unwrap();
        let name = point.file_name().unwrap();
        let second = BackupWorkspace::open(dir.path(), "fedcba9876543210", 1).unwrap();
        assert!(second.read_snapshot(&name).is_err());
        assert!(second.snapshot_size(&name).is_err());
        assert!(second.remove_snapshot(&name).is_err());
        assert_eq!(first.read_snapshot(&name).unwrap(), b"first-ciphertext");
    }

    #[test]
    fn changing_retention_applies_to_the_next_snapshot_without_eager_deletion() {
        let (dir, first) = workspace();
        for day in 0..4 {
            first
                .create_snapshot(day * 86_400, BackupKind::Automatic, b"ciphertext")
                .unwrap();
        }
        let reduced = BackupWorkspace::open(dir.path(), "0123456789abcdef", 1).unwrap();
        assert_eq!(reduced.load_index().unwrap().entries().len(), 4);
        assert_eq!(reduced.load_index().unwrap().limit(), 1);
        reduced
            .create_snapshot(5 * 86_400, BackupKind::Automatic, b"latest")
            .unwrap();
        assert_eq!(reduced.load_index().unwrap().entries().len(), 1);
        let increased = BackupWorkspace::open(dir.path(), "0123456789abcdef", 3).unwrap();
        increased
            .create_snapshot(6 * 86_400, BackupKind::Automatic, b"later")
            .unwrap();
        increased
            .create_snapshot(7 * 86_400, BackupKind::Automatic, b"later-still")
            .unwrap();
        assert_eq!(increased.load_index().unwrap().entries().len(), 3);
    }

    #[test]
    fn legacy_index_is_imported_only_by_its_owner_and_left_unchanged() {
        let (dir, first) = workspace();
        let point = first
            .create_snapshot(1, BackupKind::Automatic, b"legacy-ciphertext")
            .unwrap();
        let old = dir.path().join(LEGACY_INDEX_NAME);
        fs::rename(dir.path().join(first.index_name()), &old).unwrap();
        let before = fs::read(&old).unwrap();
        let second = BackupWorkspace::open(dir.path(), "fedcba9876543210", 3).unwrap();
        assert!(second.load_index().unwrap().entries().is_empty());
        second
            .create_snapshot(2, BackupKind::Automatic, b"second-ciphertext")
            .unwrap();
        let reopened = BackupWorkspace::open(dir.path(), "0123456789abcdef", 1).unwrap();
        assert_eq!(
            reopened.load_index().unwrap().entries(),
            std::slice::from_ref(&point)
        );
        assert_eq!(reopened.load_index().unwrap().limit(), 1);
        assert_eq!(fs::read(&old).unwrap(), before);
        assert_eq!(
            reopened.read_snapshot(&point.file_name().unwrap()).unwrap(),
            b"legacy-ciphertext"
        );
        assert!(dir.path().join(second.index_name()).is_file());
        assert!(dir.path().join(reopened.index_name()).is_file());
    }

    #[test]
    fn a_foreign_or_corrupt_owned_index_is_never_silently_replaced() {
        let (dir, first) = workspace();
        let foreign = BackupIndex::new("fedcba9876543210", 3)
            .unwrap()
            .encode()
            .unwrap();
        fs::write(dir.path().join(first.index_name()), &foreign).unwrap();
        assert!(matches!(first.load_index(), Err(BackupError::Corrupt)));
        assert!(matches!(
            first.create_snapshot(1, BackupKind::Automatic, b"refused"),
            Err(BackupError::Corrupt)
        ));
        assert_eq!(
            fs::read(dir.path().join(first.index_name())).unwrap(),
            foreign
        );
        let before: Vec<_> = fs::read_dir(dir.path())
            .unwrap()
            .map(|x| x.unwrap().file_name())
            .collect();
        assert_eq!(before.len(), 1);
    }

    #[test]
    fn symbolic_link_indexes_cannot_escape_the_workspace() {
        let (dir, first) = workspace();
        let outside = tempfile::tempdir().unwrap();
        let target = outside.path().join("outside.json");
        fs::write(&target, b"preserve").unwrap();
        fs::remove_file(dir.path().join(first.index_name())).unwrap();
        symlink(&target, dir.path().join(first.index_name())).unwrap();
        assert!(BackupWorkspace::open(dir.path(), "0123456789abcdef", 3).is_err());
        assert!(first.load_index().is_err());
        assert_eq!(fs::read(&target).unwrap(), b"preserve");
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
        fs::write(dir.path().join("index-0123456789abcdef.json"), b"not json").unwrap();
        let workspace = BackupWorkspace::open(dir.path(), "0123456789abcdef", 4).unwrap();
        assert!(matches!(workspace.load_index(), Err(BackupError::Corrupt)));
        assert!(matches!(
            workspace.create_snapshot(1, BackupKind::Automatic, b"x"),
            Err(BackupError::Corrupt)
        ));
    }
}
