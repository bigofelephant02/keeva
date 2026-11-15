use crate::windows_file::{
    WindowsFile, open_directory_for_sync, publish_staged_file, stage_encrypted,
};
use std::path::Path;
use vault_application::{
    creation::{NewVaultPublication, NewVaultStore},
    storage::{EncryptedSnapshot, MAX_SNAPSHOT_BYTES, StorageError},
};

pub fn read_pinned_snapshot(destination: &Path) -> Result<EncryptedSnapshot, StorageError> {
    WindowsFile::read_pinned(destination)
}

pub struct WindowsNewVaultFile<'a> {
    pub destination: &'a Path,
}

impl NewVaultStore for WindowsNewVaultFile<'_> {
    fn create(
        &self,
        encrypted: &[u8],
        publication: &NewVaultPublication<'_>,
    ) -> Result<EncryptedSnapshot, StorageError> {
        let file = WindowsFile {
            destination: self.destination,
        };
        let (parent, _directories) = file.pin_destination()?;
        let directory = open_directory_for_sync(parent)?;
        let mut staged = Some(stage_encrypted(parent, encrypted)?);
        publication
            .with_fence(|| publish_staged_file(&mut staged, self.destination, false))
            .map_err(|_| StorageError::Unavailable)??;
        directory
            .sync_all()
            .map_err(|_| StorageError::CommitUncertain)?;
        file.read().map_err(|_| StorageError::CommitUncertain)
    }

    fn reconcile(
        &self,
        encrypted: &[u8],
        publication: &NewVaultPublication<'_>,
    ) -> Result<Option<EncryptedSnapshot>, StorageError> {
        let file = WindowsFile {
            destination: self.destination,
        };
        let (parent, _directories) = file.pin_destination()?;
        publication
            .with_fence(|| ())
            .map_err(|_| StorageError::Unavailable)?;
        let (result, _observed_file) = match file.read_guarded(MAX_SNAPSHOT_BYTES) {
            Ok((snapshot, observed_file)) if snapshot.bytes == encrypted => {
                open_directory_for_sync(parent)?
                    .sync_all()
                    .map_err(|_| StorageError::CommitUncertain)?;
                (Ok(Some(snapshot)), Some(observed_file))
            }
            Ok(_) => (Err(StorageError::Conflict), None),
            Err(StorageError::NotFound) => (Ok(None), None),
            Err(error) => (Err(error), None),
        };
        publication
            .with_fence(|| ())
            .map_err(|_| StorageError::Unavailable)?;
        result
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::windows_file::FILE_SHARE_READ;
    use std::{fs::OpenOptions, io::Write, os::windows::fs::OpenOptionsExt};
    use vault_application::{CoreHost, UnlockCredentials, creation::CreationError};
    use vault_kdbx::NewKdbxVault;

    #[test]
    fn staged_replacement_preserves_original_when_another_reader_denies_delete() {
        let directory = tempfile::tempdir().unwrap();
        let original = directory.path().join("synthetic.kdbx");
        use vault_application::creation::NewVaultCodec;
        let encode = |name| {
            NewKdbxVault
                .create(
                    name,
                    UnlockCredentials {
                        password: Some("fixture-only"),
                        keyfile: None,
                    },
                )
                .unwrap()
        };
        let before = encode("Synthetic original");
        let after = encode("Synthetic replacement");
        std::fs::write(&original, &before).unwrap();
        let staged = stage_encrypted(directory.path(), &after).unwrap();
        let independent_read = || {
            use std::os::windows::process::CommandExt;
            use std::process::{Command, Stdio};
            if let Some(cli) = std::env::var_os("KEELUNE_KEEPASSXC_CLI") {
                let mut child = Command::new(cli)
                    .args(["db-info", "--quiet"])
                    .arg(&original)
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
                assert!(child.wait().unwrap().success());
            }
        };
        let reader = OpenOptions::new()
            .read(true)
            .share_mode(FILE_SHARE_READ)
            .open(&original)
            .unwrap();
        let failure = staged.persist(&original).unwrap_err();
        assert_eq!(std::fs::read(&original).unwrap(), before);
        assert_eq!(std::fs::read(&failure.path).unwrap(), after);
        drop(reader);
        independent_read();
        failure.path.persist(&original).unwrap();
        assert_eq!(std::fs::read(&original).unwrap(), after);
        independent_read();
    }

    #[test]
    fn rejects_alternate_streams_and_device_paths() {
        for path in [
            r"C:\vault.kdbx:stream",
            r"\\.\C:\vault.kdbx",
            r"C:\NUL.kdbx",
            r"C:\COM¹.kdbx",
            r"C:\vault.kdbx.",
        ] {
            let store = WindowsNewVaultFile {
                destination: Path::new(path),
            };
            assert!(matches!(
                WindowsFile {
                    destination: store.destination
                }
                .pin_destination(),
                Err(StorageError::InvalidLocator)
            ));
        }
    }

    struct LostReceipt<'a>(WindowsNewVaultFile<'a>);

    impl NewVaultStore for LostReceipt<'_> {
        fn create(
            &self,
            encrypted: &[u8],
            publication: &NewVaultPublication<'_>,
        ) -> Result<EncryptedSnapshot, StorageError> {
            self.0.create(encrypted, publication)?;
            Err(StorageError::CommitUncertain)
        }
    }

    #[test]
    fn reconciles_a_published_candidate_after_losing_the_receipt() {
        use std::sync::Arc;
        use vault_application::creation::NewVaultPhase;

        let directory = tempfile::tempdir().unwrap();
        let destination = directory.path().join("synthetic.kdbx");
        let store = LostReceipt(WindowsNewVaultFile {
            destination: &destination,
        });
        let host = CoreHost::default();
        let mut plan = host
            .prepare_new_vault(
                Arc::new(host.new_vault_ticket().unwrap()),
                &NewKdbxVault,
                "Synthetic",
                UnlockCredentials {
                    password: Some("fixture-only"),
                    keyfile: None,
                },
            )
            .unwrap();

        assert!(matches!(
            plan.execute(&host, &store, false),
            Err(CreationError::Storage(StorageError::CommitUncertain))
        ));
        assert_eq!(plan.phase(), NewVaultPhase::NeedsReconciliation);
        let published = std::fs::read(&destination).unwrap();
        let foreign = b"unrelated synthetic file";
        std::fs::write(&destination, foreign).unwrap();
        assert!(matches!(
            plan.execute(&host, &store.0, true),
            Err(CreationError::Storage(StorageError::Conflict))
        ));
        assert_eq!(std::fs::read(&destination).unwrap(), foreign);
        std::fs::write(&destination, &published).unwrap();
        assert_eq!(
            plan.execute(&host, &store.0, true).unwrap(),
            NewVaultPhase::Created
        );
        assert_eq!(std::fs::read(&destination).unwrap(), published);
    }

    #[test]
    fn creates_a_vault_and_preserves_an_existing_destination() {
        let directory = tempfile::tempdir().unwrap();
        let destination = directory.path().join("synthetic.kdbx");
        let store = WindowsNewVaultFile {
            destination: &destination,
        };
        let host = CoreHost::default();
        let create = || {
            host.create_vault(
                &host.new_vault_ticket().unwrap(),
                &NewKdbxVault,
                "Synthetic",
                UnlockCredentials {
                    password: Some("fixture-only"),
                    keyfile: None,
                },
                &store,
            )
        };
        create().unwrap();
        let before = std::fs::read(&destination).unwrap();
        assert!(!before.is_empty());
        assert!(matches!(
            create(),
            Err(CreationError::Storage(StorageError::Conflict))
        ));
        assert_eq!(std::fs::read(&destination).unwrap(), before);
    }

    #[test]
    fn locking_revokes_a_prepared_creation_before_publication() {
        let directory = tempfile::tempdir().unwrap();
        let destination = directory.path().join("synthetic.kdbx");
        let store = WindowsNewVaultFile {
            destination: &destination,
        };
        let host = CoreHost::default();
        let mut plan = host
            .prepare_new_vault(
                std::sync::Arc::new(host.new_vault_ticket().unwrap()),
                &NewKdbxVault,
                "Synthetic",
                UnlockCredentials {
                    password: Some("fixture-only"),
                    keyfile: None,
                },
            )
            .unwrap();
        host.lock_sessions().unwrap();
        assert!(matches!(
            plan.execute(&host, &store, false),
            Err(CreationError::Core(vault_domain::CoreError::StaleEpoch))
        ));
        assert!(!destination.exists());
    }
}
