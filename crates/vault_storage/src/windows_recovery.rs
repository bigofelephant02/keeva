use crate::windows_file::{
    WindowsFile, lock_regular_file, open_directory_for_sync, publish_new_file, stage_encrypted,
};
use std::path::Path;
use vault_application::{
    save::{RecoveryBlob, RecoveryDraft, RecoveryPublication, RecoveryStore},
    storage::{
        ConditionalReplace, EncryptedSnapshot, StorageCapabilities, StorageError, StorageProvider,
        StorageVersion,
    },
};

/// The caller supplies a private application recovery directory.
pub struct WindowsRecoveryStore<'a> {
    pub directory: &'a Path,
}

impl RecoveryStore for WindowsRecoveryStore<'_> {
    fn persist(
        &self,
        draft: RecoveryDraft<'_>,
        publication: &RecoveryPublication<'_>,
    ) -> Result<(), StorageError> {
        publication.check().map_err(|_| StorageError::Unavailable)?;
        let name = draft.source().file_name();
        let destination = self.directory.join(&name);
        let file = WindowsFile {
            destination: &destination,
        };
        let (parent, _directories) = file.pin_destination()?;
        let directory = open_directory_for_sync(parent)?;
        let _lock = lock_regular_file(&parent.join(format!("{name}.lock")))?;
        let provider = ScopedRecord {
            file: &file,
            parent,
            directory: &directory,
            publication,
        };
        RecoveryBlob::persist_draft(&provider, draft)?;
        publication
            .check()
            .map_err(|_| StorageError::CommitUncertain)
    }
}

struct ScopedRecord<'a> {
    file: &'a WindowsFile<'a>,
    parent: &'a Path,
    directory: &'a std::fs::File,
    publication: &'a RecoveryPublication<'a>,
}

impl StorageProvider for ScopedRecord<'_> {
    fn capabilities(&self) -> StorageCapabilities {
        StorageCapabilities {
            read_only: false,
            atomic_publish: true,
            create_no_replace: true,
            conditional_replace: ConditionalReplace::CooperatingWriters,
            file_and_directory_sync: true,
            power_loss_durability_verified: false,
        }
    }

    fn read_snapshot(&self, name: &str) -> Result<EncryptedSnapshot, StorageError> {
        if self
            .file
            .destination
            .file_name()
            .and_then(|value| value.to_str())
            != Some(name)
        {
            return Err(StorageError::InvalidLocator);
        }
        let mut observed = self.file.read()?;
        observed.version = version_of(&observed.bytes);
        Ok(observed)
    }

    fn commit(
        &self,
        name: &str,
        encrypted: &[u8],
        expected: Option<StorageVersion>,
    ) -> Result<StorageVersion, StorageError> {
        let staged = stage_encrypted(self.parent, encrypted)?;
        // Observe the active record after staging, just before publication.
        match (self.read_snapshot(name), expected) {
            (Err(StorageError::NotFound), None) => {}
            (Ok(snapshot), Some(version)) if snapshot.version == version => {}
            (Err(error), _) => return Err(error),
            _ => return Err(StorageError::Conflict),
        }
        self.publication
            .publish(|| {
                if expected.is_some() {
                    staged
                        .persist(self.file.destination)
                        .map_err(|_| StorageError::CommitUncertain)
                } else {
                    publish_new_file(staged, self.file.destination)
                }
            })
            .map_err(|_| StorageError::Unavailable)??;
        self.directory
            .sync_all()
            .map_err(|_| StorageError::CommitUncertain)?;
        Ok(version_of(encrypted))
    }
}

fn version_of(bytes: &[u8]) -> StorageVersion {
    use sha2::{Digest, Sha256};
    let digest = Sha256::digest(bytes);
    StorageVersion(u64::from_le_bytes(digest[..8].try_into().unwrap()))
}

use vault_application::save::RecoveryId;
pub struct RecoveryDirectory<'a> {
    pub directory: &'a Path,
    pub id: RecoveryId,
}

impl StorageProvider for RecoveryDirectory<'_> {
    fn capabilities(&self) -> StorageCapabilities {
        StorageCapabilities {
            read_only: true,
            atomic_publish: false,
            create_no_replace: false,
            conditional_replace: ConditionalReplace::Unsupported,
            file_and_directory_sync: false,
            power_loss_durability_verified: false,
        }
    }

    fn read_snapshot(&self, name: &str) -> Result<EncryptedSnapshot, StorageError> {
        if name != self.id.file_name() {
            return Err(StorageError::InvalidLocator);
        }
        WindowsFile::read_pinned(&self.directory.join(name))
    }

    fn commit(
        &self,
        _: &str,
        _: &[u8],
        _: Option<StorageVersion>,
    ) -> Result<StorageVersion, StorageError> {
        Err(StorageError::ReadOnly)
    }
}

impl RecoveryDirectory<'_> {
    /// Keeps an exact encrypted archive before removing the active record.
    /// The caller holds the source retirement ticket until this returns.
    pub fn retire_saved(
        &self,
        host: &vault_application::CoreHost,
        ticket: vault_application::recovery_retirement::RecoveryRetirementTicket,
        original: &Path,
        fingerprint: [u8; 32],
        grant: &std::sync::Mutex<bool>,
        check_file: impl FnOnce(&std::fs::File) -> Result<(), StorageError>,
    ) -> Result<(), StorageError> {
        use vault_application::save::RecoveryDisposition;
        use vault_application::storage::MAX_SNAPSHOT_BYTES;
        let original = WindowsFile {
            destination: original,
        };
        let (_, _original_directories) = original.pin_destination()?;
        let (snapshot, original_guard) = original.read_guarded(MAX_SNAPSHOT_BYTES)?;
        check_file(&original_guard)?;
        let observed = &snapshot.bytes;
        let check = || {
            let active = *grant.lock().map_err(|_| StorageError::Unavailable)?;
            if !active {
                return Err(StorageError::Unavailable);
            }
            host.check_recovery_retirement_original(ticket, observed)
                .map_err(|_| StorageError::Conflict)
        };
        check()?;
        let name = self.id.file_name();
        let active = self.directory.join(&name);
        let file = WindowsFile {
            destination: &active,
        };
        let (parent, _directories) = file.pin_destination()?;
        let directory = open_directory_for_sync(parent)?;
        let _lock = lock_regular_file(&parent.join(format!("{name}.lock")))?;
        let hex: String = fingerprint
            .iter()
            .map(|byte| format!("{byte:02x}"))
            .collect();
        let archive = parent.join(format!("{name}.{hex}.retired"));
        let archived = WindowsFile {
            destination: &archive,
        };
        let active_bytes = match RecoveryBlob::read(self, &name) {
            Ok((record, _))
                if record.fingerprint() == fingerprint
                    && record.disposition(self.id, observed)?
                        == RecoveryDisposition::AlreadySaved =>
            {
                record
            }
            Ok(_) => return Err(StorageError::Conflict),
            Err(StorageError::NotFound) => {
                use sha2::{Digest, Sha256};
                let (snapshot, _archive_guard) = archived.read_guarded(MAX_SNAPSHOT_BYTES)?;
                let digest: [u8; 32] = Sha256::digest(&snapshot.bytes).into();
                if digest != fingerprint {
                    return Err(StorageError::Conflict);
                }
                directory
                    .sync_all()
                    .map_err(|_| StorageError::CommitUncertain)?;
                return check();
            }
            Err(error) => return Err(error),
        };
        let staged = stage_encrypted(parent, active_bytes.encoded())?;
        check()?;
        match host
            .publish_recovery_retirement(ticket, || {
                let active = grant.lock().map_err(|_| StorageError::Unavailable)?;
                if !*active {
                    return Err(StorageError::Unavailable);
                }
                publish_new_file(staged, &archive)
            })
            .map_err(|_| StorageError::Conflict)?
        {
            Ok(()) | Err(StorageError::Conflict) => {}
            Err(error) => return Err(error),
        }
        // Keep the verified archive protected through removal of the active record.
        let (archive_snapshot, _archive_guard) = archived.read_guarded(MAX_SNAPSHOT_BYTES)?;
        if archive_snapshot.bytes != active_bytes.encoded() {
            return Err(StorageError::Conflict);
        }
        directory
            .sync_all()
            .map_err(|_| StorageError::CommitUncertain)?;
        let (current, _) = RecoveryBlob::read(self, &name)?;
        if current.fingerprint() != fingerprint {
            return Err(StorageError::Conflict);
        }
        check()?;
        host.publish_recovery_retirement(ticket, || {
            let granted = grant.lock().map_err(|_| StorageError::Unavailable)?;
            if !*granted {
                return Err(StorageError::Unavailable);
            }
            std::fs::remove_file(&active).map_err(|_| StorageError::CommitUncertain)
        })
        .map_err(|_| StorageError::Conflict)??;
        directory
            .sync_all()
            .map_err(|_| StorageError::CommitUncertain)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{fs::OpenOptions, os::windows::fs::OpenOptionsExt};
    use vault_application::{CoreHost, UnlockCredentials, creation::NewVaultCodec};
    use vault_kdbx::{EditableKdbxCodec, NewKdbxVault};

    #[test]
    #[ignore = "launched by the Windows recovery integration test"]
    fn recovery_from_disk_child() {
        let directory =
            std::path::PathBuf::from(std::env::var_os("KEELUNE_RECOVERY_TEST_DIR").unwrap());
        let id = RecoveryId::new([73; 32]).unwrap();
        let read = RecoveryDirectory {
            directory: &directory,
            id,
        };
        let observed = WindowsFile::read_pinned(&directory.join("synthetic.kdbx")).unwrap();
        let (record, _) = RecoveryBlob::read(&read, &id.file_name()).unwrap();
        let host = CoreHost::default();
        let source = host.source_create().unwrap();
        let ticket = host.source_read_begin(source).unwrap();
        host.source_read_publish(ticket, &observed.bytes).unwrap();
        let recovered = host.unlock_recovery_source(
            &EditableKdbxCodec,
            source,
            id,
            &record,
            &observed,
            UnlockCredentials {
                password: Some("fixture-only"),
                keyfile: None,
            },
        );
        let (token, binding) = match recovered {
            Err(vault_domain::CoreError::Conflict)
                if std::env::var_os("KEELUNE_RECOVERY_TEST_INTERRUPT").as_deref()
                    == Some(std::ffi::OsStr::new("conflict")) =>
            {
                std::process::exit(74)
            }
            result => result.unwrap(),
        };
        let plan = host.save_prepare_recovery(token, binding, &record).unwrap();
        assert_eq!(plan.encrypted(), record.encrypted());
        let destination = directory.join("synthetic.kdbx");
        let file = WindowsFile {
            destination: &destination,
        };
        let (parent, _directories) = file.pin_destination().unwrap();
        let directory_for_sync = open_directory_for_sync(parent).unwrap();
        host.save_check_base(binding, &file.read().unwrap())
            .unwrap();
        let staged = stage_encrypted(parent, plan.encrypted()).unwrap();
        let interruption = std::env::var("KEELUNE_RECOVERY_TEST_INTERRUPT").ok();
        if interruption.as_deref() == Some("before") {
            std::process::exit(72);
        }
        if interruption.as_deref() == Some("late-conflict") {
            let replacement = std::fs::read(directory.join("external.kdbx")).unwrap();
            std::fs::write(&destination, replacement).unwrap();
        }
        host.save_begin(plan.ticket).unwrap();
        let latest = file.read().unwrap();
        match host.save_check_base(binding, &latest) {
            Err(vault_domain::CoreError::Conflict)
                if interruption.as_deref() == Some("late-conflict") =>
            {
                let status = host
                    .save_complete(
                        plan.ticket,
                        vault_application::save::CommitOutcome::Failed(StorageError::Conflict),
                    )
                    .unwrap();
                assert_eq!(status.phase, vault_application::save::SavePhase::Conflict);
                drop(staged);
                std::process::exit(75);
            }
            result => result.unwrap(),
        }
        host.save_publication(plan.ticket, || staged.persist(&destination))
            .unwrap()
            .unwrap();
        if interruption.as_deref() == Some("after") {
            // Stop without running Core completion or dropping Rust guards.
            std::process::exit(73);
        }
        directory_for_sync.sync_all().unwrap();
        if interruption.as_deref() == Some("after-sync") {
            std::process::exit(76);
        }
        let committed = file.read().unwrap();
        let status = host
            .save_complete(
                plan.ticket,
                vault_application::save::CommitOutcome::Committed(committed),
            )
            .unwrap();
        assert!(status.is_clean_at(1));
    }

    #[test]
    fn shared_edit_writes_recovery_and_saves_a_synthetic_vault() {
        let directory = tempfile::tempdir().unwrap();
        let original = NewKdbxVault
            .create(
                "Synthetic",
                UnlockCredentials {
                    password: Some("fixture-only"),
                    keyfile: None,
                },
            )
            .unwrap();
        let host = CoreHost::default();
        let token = host
            .unlock(&EditableKdbxCodec, &original, "fixture-only")
            .unwrap();
        let binding = host
            .save_attach_formal(
                token,
                &EncryptedSnapshot {
                    bytes: original.clone(),
                    version: StorageVersion(1),
                },
            )
            .unwrap();
        let id = RecoveryId::new([73; 32]).unwrap();
        let store = WindowsRecoveryStore {
            directory: directory.path(),
        };
        let title = "Synthetic Windows save entry";
        let fields = [vault_domain::FieldEdit {
            name: "Title".into(),
            value: title.into(),
            protected: None,
            remove: false,
        }];
        let (plan, _) = host
            .create_entry_recoverable_revision(
                token,
                binding,
                vault_domain::VaultMutation::CreateEntry {
                    group: None,
                    fields: &fields,
                    tags: &[],
                    attachments: &[],
                },
                id,
                &store,
                0,
            )
            .unwrap();
        let read = RecoveryDirectory {
            directory: directory.path(),
            id,
        };
        let (record, _) = RecoveryBlob::read(&read, &id.file_name()).unwrap();
        assert_eq!(record.encrypted(), plan.encrypted());
        assert!(matches!(
            record.disposition(id, &original).unwrap(),
            vault_application::save::RecoveryDisposition::Unsaved
        ));
        let destination = directory.path().join("synthetic.kdbx");
        std::fs::write(&destination, &original).unwrap();
        let file = WindowsFile {
            destination: &destination,
        };
        let (parent, _directories) = file.pin_destination().unwrap();
        let observed = file.read().unwrap();
        host.save_check_base(binding, &observed).unwrap();
        let backup_root = parent.join("backups");
        let make_backup = || {
            crate::windows_backup::ensure_scoped_snapshot(
                &backup_root,
                "0123456789abcdef",
                4,
                1,
                vault_application::backup::BackupKind::Automatic,
                &observed.bytes,
                || Ok(()),
            )
        };
        assert!(matches!(make_backup(), Err(StorageError::Unavailable)));
        assert_eq!(file.read().unwrap().bytes, original);
        assert_eq!(
            RecoveryBlob::read(&read, &id.file_name())
                .unwrap()
                .0
                .fingerprint(),
            record.fingerprint()
        );
        std::fs::create_dir(&backup_root).unwrap();
        let backup = make_backup().unwrap();
        let staged = stage_encrypted(parent, plan.encrypted()).unwrap();
        host.save_begin(plan.ticket).unwrap();
        let reader = OpenOptions::new()
            .read(true)
            .share_mode(1)
            .open(&destination)
            .unwrap();
        let failed = host
            .save_publication(plan.ticket, || staged.persist(&destination))
            .unwrap()
            .unwrap_err();
        let status = host
            .save_complete(
                plan.ticket,
                vault_application::save::CommitOutcome::Failed(StorageError::CommitUncertain),
            )
            .unwrap();
        drop(reader);
        let unchanged = file.read().unwrap();
        assert_eq!(unchanged.bytes, original);
        assert_eq!(
            host.save_reconcile(binding, status.attempt.unwrap(), &unchanged)
                .unwrap(),
            vault_application::save::SaveResolution::OriginalPresent
        );
        drop(failed);
        host.shutdown();
        drop(host);
        drop(record);
        {
            use std::{os::windows::process::CommandExt, process::Command};
            let resume = |point| {
                Command::new(std::env::current_exe().unwrap())
                    .args([
                        "--ignored",
                        "--exact",
                        "windows_recovery::tests::recovery_from_disk_child",
                    ])
                    .env("KEELUNE_RECOVERY_TEST_DIR", directory.path())
                    .env("KEELUNE_RECOVERY_TEST_INTERRUPT", point)
                    .creation_flags(0x08000000)
                    .output()
                    .unwrap()
            };
            assert_eq!(resume("before").status.code(), Some(72));
            assert_eq!(file.read().unwrap().bytes, original);
            let (pending, _) = RecoveryBlob::read(&read, &id.file_name()).unwrap();
            assert!(matches!(
                pending.disposition(id, &original).unwrap(),
                vault_application::save::RecoveryDisposition::Unsaved
            ));
            let external = NewKdbxVault
                .create(
                    "Synthetic external change",
                    UnlockCredentials {
                        password: Some("fixture-only"),
                        keyfile: None,
                    },
                )
                .unwrap();
            std::fs::write(&destination, &external).unwrap();
            if let Some(cli) = std::env::var_os("KEELUNE_KEEPASSXC_CLI") {
                use std::{io::Write, process::Stdio};
                let mut client = Command::new(cli)
                    .args(["add", "--quiet"])
                    .arg(&destination)
                    .arg("Synthetic external entry")
                    .stdin(Stdio::piped())
                    .stdout(Stdio::null())
                    .stderr(Stdio::null())
                    .creation_flags(0x08000000)
                    .spawn()
                    .unwrap();
                client
                    .stdin
                    .take()
                    .unwrap()
                    .write_all(b"fixture-only\n")
                    .unwrap();
                assert!(client.wait().unwrap().success());
            }
            let external = file.read().unwrap().bytes;
            assert_eq!(resume("conflict").status.code(), Some(74));
            assert_eq!(file.read().unwrap().bytes, external);
            std::fs::write(&destination, &original).unwrap();
            std::fs::write(directory.path().join("external.kdbx"), &external).unwrap();
            assert_eq!(resume("late-conflict").status.code(), Some(75));
            assert_eq!(file.read().unwrap().bytes, external);
            std::fs::write(&destination, &original).unwrap();
            assert_eq!(
                RecoveryBlob::read(&read, &id.file_name())
                    .unwrap()
                    .0
                    .fingerprint(),
                pending.fingerprint()
            );
            assert_eq!(
                resume("after").status.code(),
                Some(73),
                "expected interruption after publication"
            );
            let published = file.read().unwrap();
            let (after_publish, _) = RecoveryBlob::read(&read, &id.file_name()).unwrap();
            assert!(matches!(
                after_publish.disposition(id, &published.bytes).unwrap(),
                vault_application::save::RecoveryDisposition::AlreadySaved
            ));
            std::fs::write(&destination, &original).unwrap();
            assert_eq!(resume("after-sync").status.code(), Some(76));
            assert_eq!(file.read().unwrap().bytes, published.bytes);
        }
        let committed = file.read().unwrap();
        let (record, _) = RecoveryBlob::read(&read, &id.file_name()).unwrap();
        assert!(matches!(
            record.disposition(id, &committed.bytes).unwrap(),
            vault_application::save::RecoveryDisposition::AlreadySaved
        ));
        let backup_path = backup_root.join(backup.file_name().unwrap());
        let host = CoreHost::default();
        let source = host.source_create().unwrap();
        let ticket = host.source_read_begin(source).unwrap();
        host.source_read_publish(ticket, &committed.bytes).unwrap();
        let state = host.host_snapshot().unwrap();
        let epoch = state
            .sources
            .iter()
            .find(|entry| entry.handle == source)
            .unwrap()
            .epoch;
        let ticket = host
            .prepare_recovery_retirement(source, epoch, state.generation)
            .unwrap();
        let grant = std::sync::Mutex::new(true);
        assert_eq!(
            read.retire_saved(
                &host,
                ticket,
                &destination,
                record.fingerprint(),
                &grant,
                |_| {
                    *grant.lock().unwrap() = false;
                    Ok(())
                }
            ),
            Err(StorageError::Unavailable)
        );
        assert_eq!(
            RecoveryBlob::read(&read, &id.file_name())
                .unwrap()
                .0
                .fingerprint(),
            record.fingerprint()
        );
        *grant.lock().unwrap() = true;
        for _ in 0..2 {
            read.retire_saved(
                &host,
                ticket,
                &destination,
                record.fingerprint(),
                &grant,
                |_| Ok(()),
            )
            .unwrap();
        }
        host.finish_recovery_retirement(ticket).unwrap();
        assert!(matches!(
            RecoveryBlob::read(&read, &id.file_name()),
            Err(StorageError::NotFound)
        ));
        assert_eq!(std::fs::read(&backup_path).unwrap(), original);
        if let Some(cli) = std::env::var_os("KEELUNE_KEEPASSXC_CLI") {
            use std::{
                io::Write,
                os::windows::process::CommandExt,
                process::{Command, Stdio},
            };
            let open = |path: &Path| {
                let mut child = Command::new(&cli)
                    .args(["db-info", "--quiet"])
                    .arg(path)
                    .stdin(Stdio::piped())
                    .stdout(Stdio::piped())
                    .stderr(Stdio::null())
                    .creation_flags(0x08000000)
                    .spawn()
                    .unwrap();
                child
                    .stdin
                    .take()
                    .unwrap()
                    .write_all(b"fixture-only\n")
                    .unwrap();
                let result = child.wait_with_output().unwrap();
                assert!(result.status.success());
            };
            open(&backup_path);
            open(&destination);
            let contains_entry = |path: &Path| {
                let mut child = Command::new(&cli)
                    .args(["show", "--quiet"])
                    .arg(path)
                    .arg(title)
                    .stdin(Stdio::piped())
                    .stdout(Stdio::null())
                    .stderr(Stdio::null())
                    .creation_flags(0x08000000)
                    .spawn()
                    .unwrap();
                child
                    .stdin
                    .take()
                    .unwrap()
                    .write_all(b"fixture-only\n")
                    .unwrap();
                child.wait().unwrap().success()
            };
            assert!(!contains_entry(&backup_path));
            assert!(contains_entry(&destination));
            let round_trip = directory.path().join("independent-round-trip.kdbx");
            std::fs::copy(&destination, &round_trip).unwrap();
            let mut client = Command::new(&cli)
                .args(["add", "--quiet"])
                .arg(&round_trip)
                .arg("Synthetic independent round trip")
                .stdin(Stdio::piped())
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .creation_flags(0x08000000)
                .spawn()
                .unwrap();
            client
                .stdin
                .take()
                .unwrap()
                .write_all(b"fixture-only\n")
                .unwrap();
            assert!(client.wait().unwrap().success());
            assert!(contains_entry(&round_trip));
            let reopened = WindowsFile::read_pinned(&round_trip).unwrap();
            assert_ne!(reopened.bytes, committed.bytes);
            let independent_host = CoreHost::default();
            let token = independent_host
                .unlock(&EditableKdbxCodec, &reopened.bytes, "fixture-only")
                .unwrap();
            for expected_title in [title, "Synthetic independent round trip"] {
                let page = independent_host
                    .search(token, expected_title, 0, 10)
                    .unwrap();
                assert_eq!(page.total, 1);
            }
            assert_eq!(file.read().unwrap().bytes, committed.bytes);
        }
    }
}
