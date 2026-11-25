//! Document-provider entry adapter. Only encrypted staging files cross platforms.
use crate::api::BridgeReadError as Error;
#[cfg(target_os = "macos")]
use std::io::Read;

#[cfg(target_os = "macos")]
pub(super) fn open_regular_document(path: &str) -> Result<std::fs::File, Error> {
    let mut options = std::fs::OpenOptions::new();
    options.read(true);
    use std::os::unix::fs::OpenOptionsExt;
    // A FIFO can block open before the regular-file check.
    options.custom_flags(libc::O_NONBLOCK);
    let file = options.open(path).map_err(|_| Error::NotFound)?;
    let metadata = file.metadata().map_err(|_| Error::NotFound)?;
    if !metadata.is_file() {
        return Err(Error::InvalidDatabase);
    }
    Ok(file)
}

#[cfg(target_os = "macos")]
pub(crate) fn same_document(before: &std::fs::Metadata, after: &std::fs::Metadata) -> bool {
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

#[cfg(target_os = "macos")]
pub fn open(owner: u64, path: &str) -> Result<u64, Error> {
    let host = crate::hosts().get(owner).map_err(Error::from)?;
    let source = host.source_create().map_err(Error::from)?;
    let result = (|| {
        let (_, _resources) = super::source_snapshot::refresh(&host, source, |_ticket| {
            let opened = open_regular_document(path);
            let mut file = opened?;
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
            if bytes.len() as u64 != before.len() || before.len() != after.len() {
                return Err(Error::Conflict);
            }
            {
                let selected = std::fs::metadata(path).map_err(|_| Error::Conflict)?;
                if !same_document(&before, &after) || !same_document(&after, &selected) {
                    return Err(Error::Conflict);
                }
            }
            let resources = file;
            Ok::<_, Error>((bytes, resources))
        })?;
        Ok(source)
    })();
    if result.is_err() {
        let _ = host.source_revoke(source);
    }
    result
}

#[cfg(not(target_os = "macos"))]
pub fn open(_owner: u64, _path: &str) -> Result<u64, Error> {
    // TODO(Windows, Linux, Android): Supply stable identity and access through the platform port.
    Err(Error::StorageUnavailable)
}

#[cfg(all(test, target_os = "macos", feature = "local-product"))]
mod tests {
    use super::*;
    use crate::api::{BridgeUnlockError, lock_vault_sessions};
    use crate::typed_unlock::attempts::unlock_and_claim;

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
            unlock_and_claim(owner, source, "wrong-synthetic", false),
            Err(BridgeUnlockError::AuthenticationFailed)
        ));
        let token = unlock_and_claim(owner, source, "fixture-only", false).unwrap();
        assert!(!token.editable);
        lock_vault_sessions(owner).unwrap();
        let host = crate::hosts().get(owner).unwrap();
        assert!(host.host_snapshot().unwrap().sessions.is_empty());
        let reopened = unlock_and_claim(owner, source, "fixture-only", false).unwrap();
        assert_ne!(
            (token.session_handle, token.epoch),
            (reopened.session_handle, reopened.epoch)
        );
        assert_eq!(crate::kl_host_destroy(owner), 0);
        assert!(unlock_and_claim(owner, source, "fixture-only", false).is_err());
    }
    #[test]
    fn workspace_queries_use_the_group_or_persisted_favorites_before_sorting() {
        use crate::api::{
            BridgeEntryOrder, BridgeEntryQuery, BridgeEntryQueryKind, BridgeMetadataScope,
            BridgeWorkspaceEntryOptions, query_entry_page, query_favorite_entry_page,
            workspace_favorites,
        };

        let _gate = crate::ABI_TEST_GATE.lock().unwrap();
        let directory = tempfile::tempdir().unwrap();
        let owner = crate::hosts().create().unwrap();
        let mut db = keepass::db::Database::new();
        db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        let mut root = db.root_mut();
        root.add_entry()
            .set_unprotected("Title", "needle elsewhere");
        let mut group = root.add_group();
        group.name = "Synthetic".into();
        let group_id = group.id().uuid().to_string();
        let mut favorite = group.add_entry();
        favorite.set_unprotected("Title", "张 needle");
        let favorite_id = favorite.id().uuid().to_string();
        group.add_entry().set_unprotected("Title", "Alice needle");
        group.add_entry().set_unprotected("Title", "Bob");
        let mut bin = root.add_group();
        let bin_id = bin.id().uuid();
        let mut recycled = bin.add_entry();
        recycled.set_unprotected("Title", "Recycled needle");
        let recycled_id = recycled.id().uuid().to_string();
        db.meta.recyclebin_uuid = Some(bin_id);
        db.meta.recyclebin_enabled = Some(true);
        let path = directory.path().join("workspace.kdbx");
        db.save(
            &mut std::fs::File::create(&path).unwrap(),
            keepass::DatabaseKey::new().with_password("fixture-only"),
        )
        .unwrap();
        let source = open(owner, path.to_str().unwrap()).unwrap();
        let session = unlock_and_claim(owner, source, "fixture-only", false).unwrap();
        let matches = query_entry_page(
            owner,
            session.session_handle,
            session.epoch,
            0,
            BridgeEntryQuery {
                kind: BridgeEntryQueryKind::All,
                value: String::new(),
                workspace: Some(BridgeWorkspaceEntryOptions {
                    search: "needle".into(),
                    group: Some(group_id),
                    tag: None,
                    order: BridgeEntryOrder::Title,
                    descending: false,
                }),
            },
        )
        .unwrap();
        assert_eq!(matches.total, 2);
        assert_eq!(matches.entries[0].title.as_deref(), Some("Alice needle"));
        assert_eq!(matches.entries[1].title_group.as_deref(), Some("Z"));
        let metadata_directory = directory.path().to_str().unwrap().to_owned();
        let scope = BridgeMetadataScope {
            host: owner,
            session: session.session_handle,
            epoch: session.epoch,
        };
        for id in [&favorite_id, &recycled_id] {
            futures::executor::block_on(workspace_favorites(
                metadata_directory.clone(),
                scope.clone(),
                || Box::pin(async { Some("null".into()) }),
                Some(id.clone()),
            ))
            .unwrap();
        }
        let favorites = |search: &str, offset| {
            futures::executor::block_on(query_favorite_entry_page(
                metadata_directory.clone(),
                scope.clone(),
                || panic!("an existing Rust record must supersede the legacy provider"),
                offset,
                search.into(),
                BridgeEntryOrder::Title,
                false,
            ))
        };
        let matching = favorites("needle", 100).unwrap();
        assert_eq!(matching.total, 1);
        assert_eq!(matching.offset, 0);
        assert_eq!(matching.entries[0].id, favorite_id);
        assert_eq!(favorites("elsewhere", 0).unwrap().total, 0);
        futures::executor::block_on(workspace_favorites(
            metadata_directory.clone(),
            scope.clone(),
            || panic!("legacy migration already completed"),
            Some(favorite_id),
        ))
        .unwrap();
        assert_eq!(favorites("needle", 0).unwrap().total, 0);
        lock_vault_sessions(owner).unwrap();
        assert!(favorites("", 0).is_err());
        assert_eq!(crate::kl_host_destroy(owner), 0);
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
