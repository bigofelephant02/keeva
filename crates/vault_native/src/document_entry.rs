//! Document-provider entry adapter. Only encrypted staging files cross platforms.
use crate::api::{BridgeReadError as Error, BridgeUnlockError, BridgeVaultUnlock};
use std::io::Read;

fn open_regular_document(path: &str) -> Result<std::fs::File, Error> {
    let mut options = std::fs::OpenOptions::new();
    options.read(true);
    #[cfg(target_os = "linux")]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.custom_flags(libc::O_NONBLOCK);
    }
    let file = options.open(path).map_err(|_| Error::NotFound)?;
    if !file.metadata().map_err(|_| Error::NotFound)?.is_file() {
        return Err(Error::InvalidDatabase);
    }
    Ok(file)
}

#[cfg(unix)]
fn same_document(before: &std::fs::Metadata, after: &std::fs::Metadata) -> bool {
    use std::os::unix::fs::MetadataExt;

    after.is_file()
        && before.dev() == after.dev()
        && before.ino() == after.ino()
        && before.len() == after.len()
        && before.mtime() == after.mtime()
        && before.mtime_nsec() == after.mtime_nsec()
        && before.ctime() == after.ctime()
        && before.ctime_nsec() == after.ctime_nsec()
}

#[cfg(not(unix))]
fn same_document(before: &std::fs::Metadata, after: &std::fs::Metadata) -> bool {
    after.is_file()
        && before.len() == after.len()
        && before.modified().is_ok_and(|time| after.modified().ok() == Some(time))
}

pub fn open(owner: u64, path: &str) -> Result<u64, Error> {
    let host = crate::hosts().get(owner).map_err(Error::from)?;
    let mut file = open_regular_document(path)?;
    let before = file.metadata().map_err(|_| Error::NotFound)?;
    let maximum = vault_application::storage::MAX_SNAPSHOT_BYTES;
    if before.len() > maximum as u64 {
        return Err(Error::ResourceLimit);
    }
    let mut bytes = Vec::new();
    file.by_ref()
        .take(maximum as u64 + 1)
        .read_to_end(&mut bytes)
        .map_err(|_| Error::Internal)?;
    if bytes.len() > maximum {
        return Err(Error::ResourceLimit);
    }
    let after = file.metadata().map_err(|_| Error::Conflict)?;
    let selected = std::fs::metadata(path).map_err(|_| Error::Conflict)?;
    if bytes.len() as u64 != before.len()
        || !same_document(&before, &after)
        || !same_document(&after, &selected)
    {
        return Err(Error::Conflict);
    }
    // Reject unrelated documents before presenting an authentication form.
    if bytes.len() < 12 || bytes[..8] != [0x03, 0xd9, 0xa2, 0x9a, 0x67, 0xfb, 0x4b, 0xb5] {
        return Err(Error::InvalidDatabase);
    }
    let source = host.source_create().map_err(Error::from)?;
    let result = (|| {
        let ticket = host.source_read_begin(source).map_err(Error::from)?;
        host.source_read_publish(ticket, &bytes)
            .map_err(Error::from)?;
        Ok(source)
    })();
    if result.is_err() {
        let _ = host.source_revoke(source);
    }
    result
}

pub fn unlock(owner: u64, source: u64, password: &str) -> Result<BridgeVaultUnlock, Error> {
    unlock_with_mode(owner, source, password, false)
}

pub(crate) fn unlock_with_mode(
    owner: u64,
    source: u64,
    password: &str,
    request_editable: bool,
) -> Result<BridgeVaultUnlock, Error> {
    use crate::typed_unlock::attempts::{
        kl_unlock_attempt_claim, kl_unlock_attempt_close, kl_unlock_attempt_register,
        unlock as unlock_attempt,
    };

    let mut attempt = 0;
    if unsafe { kl_unlock_attempt_register(owner, source, &mut attempt) } != 0 {
        return Err(Error::StaleEpoch);
    }
    let result = unlock_attempt(owner, source, attempt, password, request_editable)
        .map_err(|error| match error {
            BridgeUnlockError::InvalidArgument => Error::InvalidArgument,
            BridgeUnlockError::InvalidHandle => Error::InvalidHandle,
            BridgeUnlockError::Locked => Error::Locked,
            BridgeUnlockError::StaleEpoch => Error::StaleEpoch,
            BridgeUnlockError::AuthenticationFailed => Error::AuthenticationFailed,
            BridgeUnlockError::InvalidDatabase => Error::InvalidDatabase,
            BridgeUnlockError::InvalidKeyFile => Error::InvalidKeyFile,
            BridgeUnlockError::UnsupportedFormat => Error::UnsupportedFormat,
            BridgeUnlockError::Conflict => Error::Conflict,
            BridgeUnlockError::NotFound => Error::NotFound,
            BridgeUnlockError::ResourceLimit => Error::ResourceLimit,
            BridgeUnlockError::Internal => Error::Internal,
        });
    let result = result.and_then(|r| {
        let token = crate::KlSessionToken {
            handle: r.session_handle,
            epoch: r.epoch,
        };
        if kl_unlock_attempt_claim(owner, source, attempt, token)
            != 0
        {
            return Err(Error::StaleEpoch);
        }
        Ok(r)
    });
    kl_unlock_attempt_close(owner, source, attempt);
    result
}

#[cfg(all(unix, feature = "local-product"))]
pub fn stage(
    owner: u64,
    directory: &str,
    title: &str,
    password: &str,
) -> Result<(), crate::api::BridgeDocumentStageError> {
    use crate::api::BridgeDocumentStageError as StageError;
    use std::os::fd::AsFd;
    use vault_storage::authorized::{AuthorizedFileState, NamespaceFence, NamespaceMutation};
    struct PrivateDirectory;
    impl NamespaceFence for PrivateDirectory {
        fn check(&self) -> std::io::Result<()> {
            Ok(())
        }
        fn publish(&self, action: NamespaceMutation<'_>) -> std::io::Result<()> {
            action.execute()
        }
    }
    if password.is_empty() {
        return Err(StageError::InvalidArgument);
    }
    let host = crate::hosts().get(owner).map_err(|_| StageError::Revoked)?;
    let ticket = host.new_vault_ticket().map_err(|_| StageError::Revoked)?;
    let dir = std::fs::File::open(directory).map_err(|_| StageError::StorageUnavailable)?;
    let fence = PrivateDirectory;
    let state = AuthorizedFileState::new(dir.as_fd(), "vault.kdbx", &fence)
        .map_err(|_| StageError::StorageUnavailable)?;
    let store = vault_storage::creation::NewVaultFile {
        state: &state,
        descriptor: dir.as_fd(),
        name: "vault.kdbx",
        fence: &fence,
    };
    host.create_vault(
        &ticket,
        &vault_kdbx::NewKdbxVault,
        title,
        crate::UnlockCredentials {
            password: Some(password),
            keyfile: None,
        },
        &store,
    )
    .map_err(|e| match e {
        vault_application::creation::CreationError::Core(e) => match e {
            vault_domain::CoreError::ResourceLimit => StageError::ResourceLimit,
            vault_domain::CoreError::InvalidArgument => StageError::InvalidArgument,
            vault_domain::CoreError::StaleEpoch => StageError::Revoked,
            _ => StageError::EncodingFailed,
        },
        vault_application::creation::CreationError::Storage(e) => match e {
            vault_application::storage::StorageError::Conflict => StageError::Conflict,
            vault_application::storage::StorageError::CommitUncertain => {
                StageError::CommitUncertain
            }
            _ => StageError::StorageUnavailable,
        },
    })
}

#[cfg(all(test, unix, feature = "local-product"))]
mod tests {
    use super::*;
    #[test]
    fn new_document_is_independently_readable_and_never_replaces_staged_file() {
        let _gate = crate::ABI_TEST_GATE.lock().unwrap();
        let dir = tempfile::tempdir().unwrap();
        let owner = crate::hosts().create().unwrap();
        stage(
            owner,
            dir.path().to_str().unwrap(),
            "Synthetic Document",
            "fixture-only",
        )
        .unwrap();
        let path = dir.path().join("vault.kdbx");
        let bytes = std::fs::read(&path).unwrap();
        let db = keepass::Database::open(
            &mut bytes.as_slice(),
            keepass::DatabaseKey::new().with_password("fixture-only"),
        )
        .unwrap();
        assert_eq!(db.meta.database_name.as_deref(), Some("Synthetic Document"));
        assert!(
            stage(
                owner,
                dir.path().to_str().unwrap(),
                "Replacement",
                "other-synthetic"
            )
            .is_err()
        );
        assert_eq!(std::fs::read(&path).unwrap(), bytes);
        let source = open(owner, path.to_str().unwrap()).unwrap();
        assert!(matches!(
            unlock(owner, source, "wrong-synthetic"),
            Err(Error::AuthenticationFailed)
        ));
        let token = unlock(owner, source, "fixture-only").unwrap();
        assert!(!token.editable);
        assert_eq!(crate::kl_host_destroy(owner), 0);
        assert!(unlock(owner, source, "fixture-only").is_err());
    }
    #[test]
    fn invalid_document_does_not_create_a_source() {
        let _gate = crate::ABI_TEST_GATE.lock().unwrap();
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("not-a-vault");
        std::fs::write(&path, b"not a database").unwrap();
        let owner = crate::hosts().create().unwrap();
        assert!(matches!(
            open(owner, path.to_str().unwrap()),
            Err(Error::InvalidDatabase)
        ));
        crate::kl_host_destroy(owner);
        assert!(open(owner, path.to_str().unwrap()).is_err());
    }
}
