use crate::windows_file::{
    WindowsFile, lock_regular_file, open_directory_for_sync, publish_staged_file, stage_encrypted,
};
use sha2::{Digest, Sha256};
use std::path::Path;
use vault_application::{
    backup::{BackupDescriptor, BackupIndex, BackupKind, MAX_INDEX_BYTES},
    storage::{MAX_SNAPSHOT_BYTES, StorageError},
};

type BackupAction<'a> = Box<dyn FnOnce() -> Result<(), StorageError> + 'a>;

pub fn check_directory(root: &Path) -> Result<(), StorageError> {
    let probe = root.join(".keeplune-backup-directory");
    let target = WindowsFile {
        destination: &probe,
    };
    let (_, _ancestors) = target.pin_destination()?;
    open_directory_for_sync(root)?;
    Ok(())
}

#[cfg(test)]
#[test]
fn directory_check_uses_the_backup_storage_scope_without_creating_files() {
    let root = tempfile::tempdir().unwrap();
    check_directory(root.path()).unwrap();
    assert_eq!(std::fs::read_dir(root.path()).unwrap().count(), 0);
    assert!(check_directory(&root.path().join("missing")).is_err());
    let file = root.path().join("synthetic-file");
    std::fs::write(&file, b"fixture").unwrap();
    assert!(check_directory(&file).is_err());
}

#[cfg(test)]
#[test]
fn backup_preserves_existing_snapshot_when_windows_write_permission_is_revoked() {
    use std::{os::windows::process::CommandExt, process::Command};

    const CREATE_NO_WINDOW: u32 = 0x08000000;
    let root = tempfile::tempdir().unwrap();
    let identity = Command::new("whoami.exe")
        .creation_flags(CREATE_NO_WINDOW)
        .output()
        .unwrap();
    assert!(identity.status.success());
    let identity = String::from_utf8(identity.stdout).unwrap();
    let identity = identity.trim();
    let change_acl = |action: &str, permission: &str| {
        Command::new("icacls.exe")
            .creation_flags(CREATE_NO_WINDOW)
            .arg(root.path())
            .args([action, permission])
            .output()
            .unwrap()
            .status
    };

    check_directory(root.path()).unwrap();
    let id = "0123456789abcdef";
    let initial =
        ensure_snapshot(root.path(), id, 1, 1, BackupKind::Automatic, b"first").unwrap();
    let initial_path = root.path().join(initial.file_name().unwrap());
    let retry = || ensure_snapshot(root.path(), id, 1, 86_401, BackupKind::Automatic, b"next");
    assert!(change_acl("/deny", &format!("{identity}:(W)")).success());
    let revoked = check_directory(root.path());
    let denied = retry();
    assert!(change_acl("/remove:d", identity).success());
    assert!(matches!(revoked, Err(StorageError::Unavailable)));
    assert!(matches!(denied, Err(StorageError::Unavailable)));
    assert_eq!(std::fs::read(&initial_path).unwrap(), b"first");
    assert_eq!(read_index(root.path(), id, 1).unwrap().entries().len(), 1);
    check_directory(root.path()).unwrap();
    let next = retry().unwrap();
    assert_eq!(
        std::fs::read(root.path().join(next.file_name().unwrap())).unwrap(),
        b"next"
    );
    assert!(!initial_path.exists());
    assert_eq!(read_index(root.path(), id, 1).unwrap().entries().len(), 1);
}

#[cfg(test)]
fn ensure_snapshot(
    root: &Path,
    vault_id: &str,
    limit: usize,
    now: u64,
    kind: BackupKind,
    encrypted: &[u8],
) -> Result<BackupDescriptor, StorageError> {
    ensure_scoped_snapshot(root, vault_id, limit, now, kind, encrypted, || Ok(()))
}

#[cfg(test)]
pub(crate) fn ensure_scoped_snapshot(
    root: &Path,
    vault_id: &str,
    limit: usize,
    now: u64,
    kind: BackupKind,
    encrypted: &[u8],
    check: impl Fn() -> Result<(), StorageError>,
) -> Result<BackupDescriptor, StorageError> {
    ensure_scoped_snapshot_with_publication(
        root,
        vault_id,
        limit,
        now,
        kind,
        encrypted,
        check,
        |action| action(),
    )
}

pub fn ensure_scoped_snapshot_with_publication(
    root: &Path,
    vault_id: &str,
    limit: usize,
    now: u64,
    kind: BackupKind,
    encrypted: &[u8],
    check: impl Fn() -> Result<(), StorageError>,
    publication: impl Fn(BackupAction<'_>) -> Result<(), StorageError>,
) -> Result<BackupDescriptor, StorageError> {
    let publish = |action: BackupAction<'_>| {
        check()?;
        publication(action)
    };
    check()?;
    if limit == 0 || encrypted.is_empty() || encrypted.len() > MAX_SNAPSHOT_BYTES {
        return Err(StorageError::ResourceLimit);
    }
    let identity = BackupIndex::new(vault_id, limit).map_err(|_| StorageError::InvalidLocator)?;
    let lock_path = root.join(format!("index-{}.lock", identity.vault_id()));
    let lock_target = WindowsFile {
        destination: &lock_path,
    };
    let (_, _directories) = lock_target.pin_destination()?;
    let directory = open_directory_for_sync(root)?;
    let sync = || {
        directory
            .sync_all()
            .map_err(|_| StorageError::CommitUncertain)
    };
    let _lock = lock_regular_file(&lock_path)?;
    check()?;
    let mut index = read_index(root, vault_id, limit)?;
    let pending_path = root.join(format!("pending-{}.json", identity.vault_id()));
    let pending = WindowsFile {
        destination: &pending_path,
    };
    let fingerprint: [u8; 32] = Sha256::digest(encrypted).into();
    let recovered = match pending.read_bounded(2 * MAX_INDEX_BYTES + 33) {
        Ok(snapshot) => {
            let (expected, encoded) = snapshot
                .bytes
                .split_at_checked(32)
                .ok_or(StorageError::RecoveryRequired)?;
            let mut records = encoded.splitn(2, |byte| *byte == b'\n');
            let encoded = records.next().ok_or(StorageError::RecoveryRequired)?;
            let retired = records
                .next()
                .map(BackupIndex::decode)
                .transpose()
                .map_err(|_| StorageError::RecoveryRequired)?;
            let journal =
                BackupIndex::decode(encoded).map_err(|_| StorageError::RecoveryRequired)?;
            let [point] = journal.entries() else {
                return Err(StorageError::RecoveryRequired);
            };
            if point.vault_id != vault_id {
                return Err(StorageError::RecoveryRequired);
            }
            if index.entries().contains(point) {
                sync()?;
                let same_request = point.kind == kind && expected == fingerprint;
                if same_request {
                    let path = root.join(
                        point
                            .file_name()
                            .map_err(|_| StorageError::InvalidLocator)?,
                    );
                    let observed = (WindowsFile { destination: &path }).read()?;
                    if observed.bytes != encrypted {
                        return Err(StorageError::Conflict);
                    }
                }
                if let Some(retired) = retired {
                    retire_snapshots(root, &index, retired.entries(), &publish)?;
                    sync()?;
                }
                publish(Box::new(|| {
                    std::fs::remove_file(&pending_path).map_err(|_| StorageError::CommitUncertain)
                }))?;
                sync()?;
                if same_request {
                    check().map_err(|_| StorageError::CommitUncertain)?;
                    return Ok(point.clone());
                }
                None
            } else {
                if point.kind != kind {
                    return Err(StorageError::RecoveryRequired);
                }
                if expected != fingerprint {
                    return Err(StorageError::Conflict);
                }
                index = read_index(root, vault_id, journal.limit())?;
                Some((point.clone(), retired))
            }
        }
        Err(StorageError::NotFound) => None,
        Err(error) => return Err(error),
    };
    if recovered.is_none() && kind == BackupKind::Automatic {
        if let Some(previous) = index.latest_snapshot_on_utc_day(now) {
            let path = root.join(
                previous
                    .file_name()
                    .map_err(|_| StorageError::InvalidLocator)?,
            );
            let (_snapshot, length) =
                (WindowsFile { destination: &path }).open_bounded(MAX_SNAPSHOT_BYTES)?;
            if length == 0 {
                return Err(StorageError::RecoveryRequired);
            }
            check()?;
            return Ok(previous.clone());
        }
    }
    let resuming = recovered.is_some();
    let (point, original_retirements) = if let Some(recovered) = recovered {
        recovered
    } else {
        let point = index
            .next_descriptor(kind, now)
            .map_err(|_| StorageError::ResourceLimit)?;
        (point, None)
    };
    let now = point.unix_seconds;
    if kind == BackupKind::Automatic && !index.retains_candidate(&point, now) {
        return Err(StorageError::ResourceLimit);
    }
    index
        .add(point.clone())
        .map_err(|_| StorageError::InvalidLocator)?;
    let removed = if kind == BackupKind::HighRisk {
        index
            .prune_with_new_high_risk(&point, now)
            .map_err(|_| StorageError::InvalidLocator)?
    } else {
        index.prune(now)
    };
    if let Some(original) = original_retirements {
        if original.vault_id() != vault_id || original.entries() != removed {
            return Err(StorageError::RecoveryRequired);
        }
    }
    let mut journal = identity;
    journal
        .add(point.clone())
        .map_err(|_| StorageError::InvalidLocator)?;
    if !resuming {
        let mut bytes = fingerprint.to_vec();
        bytes.extend(journal.encode().map_err(|_| StorageError::ResourceLimit)?);
        let mut retired =
            BackupIndex::new(vault_id, limit).map_err(|_| StorageError::InvalidLocator)?;
        for entry in &removed {
            retired
                .add(entry.clone())
                .map_err(|_| StorageError::InvalidLocator)?;
        }
        bytes.push(b'\n');
        bytes.extend(retired.encode().map_err(|_| StorageError::ResourceLimit)?);
        let staged = stage_encrypted(root, &bytes)?;
        persist_staged(staged, &pending_path, false, &publish)?;
    }
    sync()?;
    match publish_snapshot(root, &point, encrypted, &publish) {
        Ok(()) => {}
        Err(StorageError::Conflict) => {
            let path = root.join(
                point
                    .file_name()
                    .map_err(|_| StorageError::InvalidLocator)?,
            );
            let observed = (WindowsFile { destination: &path }).read()?;
            if observed.bytes != encrypted {
                return Err(StorageError::Conflict);
            }
        }
        Err(error) => return Err(error),
    }
    sync()?;
    write_index(root, &index, &publish).map_err(|_| StorageError::CommitUncertain)?;
    sync()?;
    retire_snapshots(root, &index, &removed, &publish)?;
    if !removed.is_empty() {
        sync()?;
    }
    publish(Box::new(|| {
        std::fs::remove_file(&pending_path).map_err(|_| StorageError::CommitUncertain)
    }))
    .map_err(|_| StorageError::CommitUncertain)?;
    sync()?;
    Ok(point)
}

fn retire_snapshots(
    root: &Path,
    index: &BackupIndex,
    removed: &[BackupDescriptor],
    publish: &impl Fn(BackupAction<'_>) -> Result<(), StorageError>,
) -> Result<(), StorageError> {
    for entry in removed {
        if entry.vault_id != index.vault_id() || index.entries().contains(entry) {
            return Err(StorageError::RecoveryRequired);
        }
        let name = entry
            .file_name()
            .map_err(|_| StorageError::CommitUncertain)?;
        let path = root.join(name);
        publish(Box::new(|| match std::fs::remove_file(path) {
            Ok(()) => Ok(()),
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(()),
            Err(_) => Err(StorageError::CommitUncertain),
        }))
        .map_err(|_| StorageError::CommitUncertain)?;
    }
    Ok(())
}

/// Publishes the shared index in an authorized backup directory.
/// The caller must serialize the complete backup transaction.
fn write_index(
    root: &Path,
    index: &BackupIndex,
    publish: &impl Fn(BackupAction<'_>) -> Result<(), StorageError>,
) -> Result<(), StorageError> {
    let destination = root.join(format!("index-{}.json", index.vault_id()));
    let file = WindowsFile {
        destination: &destination,
    };
    let (parent, _directories) = file.pin_destination()?;
    let bytes = index.encode().map_err(|_| StorageError::ResourceLimit)?;
    let staged = stage_encrypted(parent, &bytes)?;
    persist_staged(staged, &destination, true, publish)?;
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
fn publish_snapshot(
    root: &Path,
    descriptor: &BackupDescriptor,
    encrypted: &[u8],
    publish: &impl Fn(BackupAction<'_>) -> Result<(), StorageError>,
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
    persist_staged(staged, &destination, false, publish)?;
    let verified = file.read().map_err(|_| StorageError::CommitUncertain)?;
    if verified.bytes != encrypted {
        return Err(StorageError::CommitUncertain);
    }
    Ok(())
}

fn persist_staged(
    staged: tempfile::TempPath,
    destination: &Path,
    replace: bool,
    publish: &impl Fn(BackupAction<'_>) -> Result<(), StorageError>,
) -> Result<(), StorageError> {
    let mut staged = Some(staged);
    publish(Box::new(|| publish_staged_file(&mut staged, destination, replace)))
}

fn read_index(root: &Path, vault_id: &str, limit: usize) -> Result<BackupIndex, StorageError> {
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
    fn pending_backup_keeps_its_limit_until_the_next_transaction() {
        use std::os::windows::fs::OpenOptionsExt;
        let directory = tempfile::tempdir().unwrap();
        let root = directory.path();
        let id = "0123456789abcdef";
        ensure_snapshot(root, id, 2, 1, BackupKind::Automatic, b"first").unwrap();
        let path = root.join(format!("index-{id}.json"));
        let reader = std::fs::OpenOptions::new()
            .read(true)
            .share_mode(1)
            .open(path)
            .unwrap();
        assert_eq!(
            ensure_snapshot(root, id, 2, 86_401, BackupKind::HighRisk, b"second"),
            Err(StorageError::CommitUncertain),
        );
        drop(reader);
        ensure_snapshot(root, id, 1, 86_402, BackupKind::HighRisk, b"second").unwrap();
        assert_eq!(read_index(root, id, 1).unwrap().entries().len(), 2);
        ensure_snapshot(root, id, 1, 86_403, BackupKind::HighRisk, b"third").unwrap();
        assert_eq!(read_index(root, id, 1).unwrap().entries().len(), 1);
    }

    #[test]
    fn resumes_rotation_when_an_old_snapshot_was_open() {
        use std::os::windows::fs::OpenOptionsExt;

        let directory = tempfile::tempdir().unwrap();
        let root = directory.path();
        let id = "0123456789abcdef";
        let old = ensure_snapshot(root, id, 1, 1, BackupKind::Automatic, b"old").unwrap();
        let old_path = root.join(old.file_name().unwrap());
        let reader = std::fs::OpenOptions::new()
            .read(true)
            .share_mode(1)
            .open(&old_path)
            .unwrap();
        let save = || ensure_snapshot(root, id, 1, 86_401, BackupKind::HighRisk, b"next");
        assert_eq!(save(), Err(StorageError::CommitUncertain));
        assert!(old_path.exists());
        let committed = read_index(root, id, 1).unwrap();
        let [point] = committed.entries() else {
            panic!("expected one retained backup")
        };
        drop(reader);
        assert_eq!(save().unwrap(), *point);
        assert!(!old_path.exists());
        assert!(!root.join(format!("pending-{id}.json")).exists());
    }

    #[test]
    fn revocation_after_index_publication_preserves_the_committed_backup() {
        for kind in [BackupKind::Automatic, BackupKind::HighRisk] {
            let directory = tempfile::tempdir().unwrap();
            let root = directory.path();
            let id = "0123456789abcdef";
            let index_path = root.join(format!("index-{id}.json"));
            let result = ensure_scoped_snapshot(root, id, 4, 1, kind, b"synthetic", || {
                if index_path.exists() {
                    Err(StorageError::Unavailable)
                } else {
                    Ok(())
                }
            });
            assert!(matches!(result, Err(StorageError::CommitUncertain)));
            let index = read_index(root, id, 4).unwrap();
            let [point] = index.entries() else {
                panic!("expected one committed backup")
            };
            assert_eq!(
                std::fs::read(root.join(point.file_name().unwrap())).unwrap(),
                b"synthetic"
            );
            assert_eq!(
                ensure_snapshot(root, id, 4, 2, kind, b"synthetic").unwrap(),
                *point
            );
            assert_eq!(read_index(root, id, 4).unwrap().entries(), index.entries());
        }
    }

    #[test]
    fn retries_after_index_replacement_is_denied() {
        use std::os::windows::fs::OpenOptionsExt;

        let directory = tempfile::tempdir().unwrap();
        let root = directory.path();
        let id = "0123456789abcdef";
        let index = read_index(root, id, 4).unwrap();
        write_index(root, &index, &|action| action()).unwrap();
        let path = root.join(format!("index-{id}.json"));
        let reader = std::fs::OpenOptions::new()
            .read(true)
            .share_mode(1)
            .open(&path)
            .unwrap();
        let publish = || ensure_snapshot(root, id, 4, 1, BackupKind::Automatic, b"synthetic");
        assert!(matches!(publish(), Err(StorageError::CommitUncertain)));
        assert!(read_index(root, id, 4).unwrap().entries().is_empty());
        let point = index.next_descriptor(BackupKind::Automatic, 1).unwrap();
        let snapshot = root.join(point.file_name().unwrap());
        assert_eq!(std::fs::read(&snapshot).unwrap(), b"synthetic");
        drop(reader);
        assert_eq!(
            ensure_snapshot(root, id, 4, 86_401, BackupKind::Automatic, b"synthetic")
                .unwrap()
                .file_name()
                .unwrap(),
            point.file_name().unwrap()
        );
        assert_eq!(read_index(root, id, 4).unwrap().entries().len(), 1);
    }

    #[test]
    fn retry_requires_original_ciphertext_even_before_snapshot_publication() {
        let directory = tempfile::tempdir().unwrap();
        let root = directory.path();
        let id = "0123456789abcdef";
        let point = read_index(root, id, 4)
            .unwrap()
            .next_descriptor(BackupKind::Automatic, 1)
            .unwrap();
        let mut pending = BackupIndex::new(id, 4).unwrap();
        pending.add(point.clone()).unwrap();
        let mut journal = Sha256::digest(b"published").to_vec();
        journal.extend(pending.encode().unwrap());
        std::fs::write(root.join(format!("pending-{id}.json")), journal).unwrap();
        assert!(matches!(
            ensure_snapshot(root, id, 4, 1, BackupKind::Automatic, b"foreign"),
            Err(StorageError::Conflict)
        ));
        assert!(!root.join(point.file_name().unwrap()).exists());
        ensure_snapshot(root, id, 4, 86_401, BackupKind::Automatic, b"published").unwrap();
        assert_eq!(read_index(root, id, 4).unwrap().entries().len(), 1);
    }

    #[test]
    fn transaction_reuses_daily_snapshot_and_rotates_after_index_publication() {
        let directory = tempfile::tempdir().unwrap();
        let root = directory.path();
        let id = "0123456789abcdef";
        let first = ensure_snapshot(root, id, 1, 1, BackupKind::Automatic, b"first").unwrap();
        let reused = ensure_snapshot(root, id, 1, 2, BackupKind::Automatic, b"ignored").unwrap();
        assert_eq!(first.file_name().unwrap(), reused.file_name().unwrap());
        let next = ensure_snapshot(root, id, 1, 86_401, BackupKind::HighRisk, b"next").unwrap();
        assert_eq!(read_index(root, id, 1).unwrap().entries().len(), 1);
        assert!(!root.join(first.file_name().unwrap()).exists());
        assert_eq!(
            std::fs::read(root.join(next.file_name().unwrap())).unwrap(),
            b"next"
        );
    }

    #[test]
    fn checks_the_scope_after_staging_both_backup_publications() {
        let directory = tempfile::tempdir().unwrap();
        let root = directory.path();
        let index = BackupIndex::new("0123456789abcdef", 4).unwrap();
        let point = index.next_descriptor(BackupKind::Automatic, 1).unwrap();
        let revoked = |_: BackupAction<'_>| {
            assert_eq!(std::fs::read_dir(root).unwrap().count(), 1);
            Err(StorageError::Unavailable)
        };
        assert_eq!(
            publish_snapshot(root, &point, b"synthetic snapshot", &revoked),
            Err(StorageError::Unavailable)
        );
        assert_eq!(std::fs::read_dir(root).unwrap().count(), 0);
        assert_eq!(
            write_index(root, &index, &revoked),
            Err(StorageError::Unavailable)
        );
        assert_eq!(std::fs::read_dir(root).unwrap().count(), 0);
    }

    #[test]
    fn publishes_and_preserves_a_backup_on_name_conflict() {
        let directory = tempfile::tempdir().unwrap();
        let root = directory.path();
        let index = read_index(root, "0123456789abcdef", 4).unwrap();
        let point = index.next_descriptor(BackupKind::Automatic, 1).unwrap();
        publish_snapshot(root, &point, b"synthetic snapshot", &|action| action()).unwrap();
        assert_eq!(
            publish_snapshot(root, &point, b"another snapshot", &|action| {
                let result = action();
                assert_eq!(std::fs::read_dir(root).unwrap().count(), 2);
                result
            }),
            Err(StorageError::Conflict)
        );
        assert_eq!(std::fs::read_dir(root).unwrap().count(), 1);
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
        write_index(root, &index, &|action| action()).unwrap();
        assert_eq!(read_index(root, id, 4).unwrap().limit(), 4);
        let mut updated = read_index(root, id, 4).unwrap();
        updated
            .add(updated.next_descriptor(BackupKind::HighRisk, 2).unwrap())
            .unwrap();
        write_index(root, &updated, &|action| action()).unwrap();
        assert_eq!(read_index(root, id, 4).unwrap().entries().len(), 2);
        std::fs::write(path, b"damaged").unwrap();
        assert!(matches!(
            read_index(root, id, 4),
            Err(StorageError::RecoveryRequired)
        ));
    }
}
