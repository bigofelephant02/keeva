use crate::windows_file::{WindowsFile, publish_new_file, stage_encrypted};
use std::path::Path;
use vault_application::{
    backup::{BackupDescriptor, BackupIndex, MAX_INDEX_BYTES},
    storage::StorageError,
};

/// Publishes the shared index in an authorized backup directory.
/// The caller must serialize the complete backup transaction.
pub fn write_index(root: &Path, index: &BackupIndex) -> Result<(), StorageError> {
    let destination = root.join(format!("index-{}.json", index.vault_id()));
    let file = WindowsFile {
        destination: &destination,
    };
    let (parent, _directories) = file.pin_destination()?;
    let bytes = index.encode().map_err(|_| StorageError::ResourceLimit)?;
    let staged = stage_encrypted(parent, &bytes)?;
    staged
        .persist(&destination)
        .map_err(|_| StorageError::CommitUncertain)?;
    let observed = file
        .read_bounded(MAX_INDEX_BYTES)
        .map_err(|_| StorageError::CommitUncertain)?;
    if observed.bytes != bytes {
        return Err(StorageError::CommitUncertain);
    }
    Ok(())
}

/// Publishes only a newly named encrypted backup. The save workflow owns the
/// index update and must keep its backup-directory grant through both steps.
pub fn publish_snapshot(
    root: &Path,
    descriptor: &BackupDescriptor,
    encrypted: &[u8],
) -> Result<(), StorageError> {
    let name = descriptor
        .file_name()
        .map_err(|_| StorageError::InvalidLocator)?;
    let destination = root.join(name);
    let file = WindowsFile {
        destination: &destination,
    };
    let (parent, _directories) = file.pin_destination()?;
    let staged = stage_encrypted(parent, encrypted)?;
    publish_new_file(staged, &destination)?;
    let verified = file.read().map_err(|_| StorageError::CommitUncertain)?;
    if verified.bytes != encrypted {
        return Err(StorageError::CommitUncertain);
    }
    Ok(())
}

pub fn read_index(root: &Path, vault_id: &str, limit: usize) -> Result<BackupIndex, StorageError> {
    let empty = BackupIndex::new(vault_id, limit).map_err(|_| StorageError::InvalidLocator)?;
    let selected = root.join(format!("index-{}.json", empty.vault_id()));
    let file = WindowsFile {
        destination: &selected,
    };
    let (_, _directories) = file.pin_destination()?;
    let (snapshot, legacy) = match file.read_bounded(MAX_INDEX_BYTES) {
        Ok(snapshot) => (snapshot, false),
        Err(StorageError::NotFound) => {
            let legacy = root.join("index.json");
            match (WindowsFile {
                destination: &legacy,
            })
            .read_bounded(MAX_INDEX_BYTES)
            {
                Ok(snapshot) => (snapshot, true),
                Err(StorageError::NotFound) => return Ok(empty),
                Err(error) => return Err(error),
            }
        }
        Err(error) => return Err(error),
    };
    BackupIndex::reopen(&snapshot.bytes, vault_id, limit, legacy)
        .map_err(|_| StorageError::RecoveryRequired)
}

#[cfg(test)]
mod tests {
    use super::*;
    use vault_application::backup::BackupKind;

    #[test]
    fn publishes_and_preserves_a_backup_on_name_conflict() {
        let directory = tempfile::tempdir().unwrap();
        let root = directory.path();
        let index = read_index(root, "0123456789abcdef", 4).unwrap();
        let point = index.next_descriptor(BackupKind::Automatic, 1).unwrap();
        publish_snapshot(root, &point, b"synthetic snapshot").unwrap();
        assert_eq!(
            publish_snapshot(root, &point, b"another snapshot"),
            Err(StorageError::Conflict)
        );
        assert_eq!(
            std::fs::read(root.join(point.file_name().unwrap())).unwrap(),
            b"synthetic snapshot"
        );
    }

    #[test]
    fn reads_current_and_legacy_index_with_current_preferences() {
        let directory = tempfile::tempdir().unwrap();
        let root = directory.path();
        let id = "0123456789abcdef";
        let mut index = read_index(root, id, 9).unwrap();
        assert!(index.entries().is_empty());
        index
            .add(index.next_descriptor(BackupKind::Automatic, 1).unwrap())
            .unwrap();
        let bytes = index.encode().unwrap();
        std::fs::write(root.join("index.json"), &bytes).unwrap();
        assert_eq!(read_index(root, id, 4).unwrap().entries().len(), 1);
        let path = root.join(format!("index-{id}.json"));
        write_index(root, &index).unwrap();
        assert_eq!(read_index(root, id, 4).unwrap().limit(), 4);
        let mut updated = read_index(root, id, 4).unwrap();
        updated
            .add(updated.next_descriptor(BackupKind::HighRisk, 2).unwrap())
            .unwrap();
        write_index(root, &updated).unwrap();
        assert_eq!(read_index(root, id, 4).unwrap().entries().len(), 2);
        std::fs::write(path, b"damaged").unwrap();
        assert!(matches!(
            read_index(root, id, 4),
            Err(StorageError::RecoveryRequired)
        ));
    }
}
