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
const FILE_SHARE_WRITE: u32 = 2;
const FILE_FLAG_OPEN_REPARSE_POINT: u32 = 0x00200000;
const FILE_FLAG_BACKUP_SEMANTICS: u32 = 0x02000000;
const FILE_ATTRIBUTE_REPARSE_POINT: u32 = 0x400;

fn stage_encrypted(parent: &Path, encrypted: &[u8]) -> Result<tempfile::TempPath, StorageError> {
    if encrypted.len() > MAX_SNAPSHOT_BYTES {
        return Err(StorageError::ResourceLimit);
    }
    let mut staged =
        tempfile::NamedTempFile::new_in(parent).map_err(|_| StorageError::Unavailable)?;
    staged
        .write_all(encrypted)
        .map_err(|_| StorageError::Unavailable)?;
    staged
        .as_file()
        .sync_all()
        .map_err(|_| StorageError::Unavailable)?;
    Ok(staged.into_temp_path())
}

fn ordinary_component(name: &std::ffi::OsStr) -> bool {
    let name = name.to_string_lossy();
    if name.ends_with([' ', '.']) || name.contains(':') {
        return false;
    }
    let stem = name
        .split('.')
        .next()
        .unwrap_or_default()
        .trim_end_matches(' ')
        .to_ascii_uppercase();
    !matches!(
        stem.as_str(),
        "CON" | "PRN" | "AUX" | "NUL" | "CONIN$" | "CONOUT$"
    ) && !stem
        .strip_prefix("COM")
        .or_else(|| stem.strip_prefix("LPT"))
        .is_some_and(|suffix| {
            matches!(
                suffix,
                "1" | "2" | "3" | "4" | "5" | "6" | "7" | "8" | "9" | "¹" | "²" | "³"
            )
        })
}

pub struct WindowsNewVaultFile<'a> {
    pub destination: &'a Path,
}

impl<'a> WindowsNewVaultFile<'a> {
    pub fn read_pinned(destination: &'a Path) -> Result<EncryptedSnapshot, StorageError> {
        let file = Self { destination };
        let (_, _directories) = file.pin_destination()?;
        file.read()
    }
    fn pin_destination(&self) -> Result<(&Path, Vec<File>), StorageError> {
        use std::path::Component;
        let mut components = self.destination.components();
        let local_drive = matches!(components.next(),
            Some(Component::Prefix(prefix)) if matches!(prefix.kind(),
                std::path::Prefix::Disk(_) | std::path::Prefix::VerbatimDisk(_)));
        if !local_drive
            || components.next() != Some(Component::RootDir)
            || components.any(|part| match part {
                Component::Normal(name) => !ordinary_component(name),
                _ => true,
            })
        {
            return Err(StorageError::InvalidLocator);
        }
        let parent = self
            .destination
            .parent()
            .filter(|_| self.destination.is_absolute())
            .ok_or(StorageError::InvalidLocator)?;
        let ancestors: Vec<_> = parent.ancestors().collect();
        let mut directories = Vec::with_capacity(ancestors.len());
        for ancestor in ancestors.into_iter().rev().filter(|path| path.has_root()) {
            let directory = OpenOptions::new()
                .read(true)
                .share_mode(FILE_SHARE_READ | FILE_SHARE_WRITE)
                .custom_flags(FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT)
                .open(ancestor)
                .map_err(|_| StorageError::Unavailable)?;
            let metadata = directory
                .metadata()
                .map_err(|_| StorageError::Unavailable)?;
            if !metadata.is_dir() || metadata.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT != 0
            {
                return Err(StorageError::Conflict);
            }
            directories.push(directory);
        }
        Ok((parent, directories))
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
        let (parent, _directories) = self.pin_destination()?;
        let staged = stage_encrypted(parent, encrypted)?;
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
        let (_, _directories) = self.pin_destination()?;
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
                store.pin_destination(),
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
