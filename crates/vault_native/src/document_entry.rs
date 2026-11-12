//! Document-provider entry adapter. Only encrypted staging files cross platforms.
use crate::api::BridgeReadError as Error;
#[cfg(unix)]
use std::io::Read;

#[cfg(unix)]
fn open_regular_document(path: &str) -> Result<std::fs::File, Error> {
    use std::os::unix::fs::OpenOptionsExt;

    let mut options = std::fs::OpenOptions::new();
    options.read(true);
    // A FIFO can block open before the regular-file check on any Unix host.
    options.custom_flags(libc::O_NONBLOCK);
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

#[cfg(unix)]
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
    let source = host.source_create().map_err(Error::from)?;
    let result = (|| {
        let ticket = host.source_read_begin(source).map_err(Error::from)?;
        super::publish_kdbx_source(&host, ticket, &bytes).map_err(Error::from)?;
        Ok(source)
    })();
    if result.is_err() {
        let _ = host.source_revoke(source);
    }
    result
}

#[cfg(not(unix))]
pub fn open(_owner: u64, _path: &str) -> Result<u64, Error> {
    // TODO: Require a stable file identity and modification witness on this host.
    Err(Error::Internal)
}

#[cfg(all(test, unix, feature = "local-product"))]
mod tests {
    use super::*;
    use crate::api::{lock_vault_sessions, unlock_document_source};
    #[test]
    fn document_unlock_validates_credentials_and_revocation() {
        let _gate = crate::ABI_TEST_GATE.lock().unwrap();
        let dir = tempfile::tempdir().unwrap();
        let owner = crate::hosts().create().unwrap();
        let mut db = keepass::db::Database::new();
        db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        let path = dir.path().join("vault.kdbx");
        db.save(
            &mut std::fs::File::create(&path).unwrap(),
            keepass::DatabaseKey::new().with_password("fixture-only"),
        )
        .unwrap();
        let source = open(owner, path.to_str().unwrap()).unwrap();
        assert!(matches!(
            unlock_document_source(owner, source, "wrong-synthetic".to_owned(), false),
            Err(Error::AuthenticationFailed)
        ));
        let token = unlock_document_source(owner, source, "fixture-only".to_owned(), false).unwrap();
        assert!(!token.editable);
        lock_vault_sessions(owner).unwrap();
        let host = crate::hosts().get(owner).unwrap();
        assert!(host.host_snapshot().unwrap().sessions.is_empty());
        let reopened =
            unlock_document_source(owner, source, "fixture-only".to_owned(), false).unwrap();
        assert_ne!(
            (token.session_handle, token.epoch),
            (reopened.session_handle, reopened.epoch)
        );
        assert_eq!(crate::kl_host_destroy(owner), 0);
        assert!(unlock_document_source(owner, source, "fixture-only".to_owned(), false).is_err());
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
