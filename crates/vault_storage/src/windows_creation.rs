use std::{
    fs::{File, OpenOptions},
    io::{ErrorKind, Read, Write},
    os::windows::fs::{MetadataExt, OpenOptionsExt},
    path::Path,
};
use vault_application::{
    creation::{NewVaultPublication, NewVaultStore},
    storage::{EncryptedSnapshot, MAX_SNAPSHOT_BYTES, StorageError, StorageVersion},
};

const FILE_SHARE_READ: u32 = 1;
const FILE_FLAG_OPEN_REPARSE_POINT: u32 = 0x00200000;
const FILE_FLAG_BACKUP_SEMANTICS: u32 = 0x02000000;
const FILE_ATTRIBUTE_REPARSE_POINT: u32 = 0x400;

pub struct WindowsNewVaultFile<'a> {
    pub destination: &'a Path,
}

impl WindowsNewVaultFile<'_> {
    fn open_parent(&self) -> Result<(&Path, File), StorageError> {
        let parent = self
            .destination
            .parent()
            .filter(|_| self.destination.is_absolute())
            .ok_or(StorageError::InvalidLocator)?;
        let directory = OpenOptions::new()
            .read(true)
            .share_mode(3) // Allow reads and writes, but deny rename and deletion.
            .custom_flags(FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT)
            .open(parent)
            .map_err(|_| StorageError::Unavailable)?;
        let metadata = directory
            .metadata()
            .map_err(|_| StorageError::Unavailable)?;
        if !metadata.is_dir() || metadata.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT != 0 {
            return Err(StorageError::Conflict);
        }
        Ok((parent, directory))
    }

    fn read(&self) -> Result<EncryptedSnapshot, StorageError> {
        let file = OpenOptions::new()
            .read(true)
            .share_mode(FILE_SHARE_READ)
            .custom_flags(FILE_FLAG_OPEN_REPARSE_POINT)
            .open(self.destination)
            .map_err(|error| match error.kind() {
                ErrorKind::NotFound => StorageError::NotFound,
                _ => StorageError::Unavailable,
            })?;
        let metadata = file.metadata().map_err(|_| StorageError::Unavailable)?;
        if !metadata.is_file() || metadata.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT != 0 {
            return Err(StorageError::Conflict);
        }
        if metadata.len() > MAX_SNAPSHOT_BYTES as u64 {
            return Err(StorageError::ResourceLimit);
        }
        let mut bytes = vec![0; metadata.len() as usize];
        (&file)
            .read_exact(&mut bytes)
            .map_err(|_| StorageError::Unavailable)?;
        Ok(EncryptedSnapshot {
            bytes,
            version: StorageVersion(1),
        })
    }
}

impl NewVaultStore for WindowsNewVaultFile<'_> {
    fn create(
        &self,
        encrypted: &[u8],
        publication: &NewVaultPublication<'_>,
    ) -> Result<EncryptedSnapshot, StorageError> {
        let (parent, _directory) = self.open_parent()?;
        let mut staged =
            tempfile::NamedTempFile::new_in(parent).map_err(|_| StorageError::Unavailable)?;
        staged
            .write_all(encrypted)
            .map_err(|_| StorageError::Unavailable)?;
        staged
            .as_file()
            .sync_all()
            .map_err(|_| StorageError::Unavailable)?;
        let staged = staged.into_temp_path();
        publication
            .with_fence(|| staged.persist_noclobber(self.destination))
            .map_err(|_| StorageError::Unavailable)?
            .map_err(|error| match error.error.kind() {
                ErrorKind::AlreadyExists => StorageError::Conflict,
                _ => StorageError::CommitUncertain,
            })?;
        self.read().map_err(|_| StorageError::CommitUncertain)
    }

    fn reconcile(
        &self,
        encrypted: &[u8],
        publication: &NewVaultPublication<'_>,
    ) -> Result<Option<EncryptedSnapshot>, StorageError> {
        let (_, _directory) = self.open_parent()?;
        publication
            .with_fence(|| ())
            .map_err(|_| StorageError::Unavailable)?;
        let result = match self.read() {
            Ok(snapshot) if snapshot.bytes == encrypted => Ok(Some(snapshot)),
            Ok(_) => Err(StorageError::Conflict),
            Err(StorageError::NotFound) => Ok(None),
            Err(error) => Err(error),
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
    use vault_application::{CoreHost, UnlockCredentials, creation::CreationError};
    use vault_kdbx::NewKdbxVault;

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
}
