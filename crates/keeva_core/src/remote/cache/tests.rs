use super::{CacheMetadata, RemoteCacheStore};
use crate::remote::{RemoteError, RemoteVersion, VaultSource};

fn ciphertext_path(dir: &std::path::Path) -> std::path::PathBuf {
    std::fs::read_dir(dir.join("remote-cache"))
        .unwrap()
        .map(|entry| entry.unwrap().path())
        .find(|path| {
            path.extension()
                .is_some_and(|extension| extension == "kdbx")
        })
        .unwrap()
}

fn no_temporary_files(dir: &std::path::Path) -> bool {
    std::fs::read_dir(dir.join("remote-cache"))
        .unwrap()
        .all(|entry| {
            !entry
                .unwrap()
                .file_name()
                .to_string_lossy()
                .ends_with(".tmp")
        })
}

fn metadata(vault_id: &str, connection_id: &str) -> CacheMetadata {
    CacheMetadata {
        vault_id: vault_id.into(),
        source: VaultSource::WebDav {
            connection_id: connection_id.into(),
            remote_path: "/synthetic.kdbx".into(),
        },
        remote_version: Some(RemoteVersion("synthetic-version".into())),
        updated_at_ms: 42,
    }
}

#[cfg(unix)]
#[test]
fn cache_files_are_private_to_the_current_user() {
    use std::os::unix::fs::PermissionsExt as _;

    let dir = tempfile::tempdir().unwrap();
    let cache_dir = dir.path().join("remote-cache");
    std::fs::create_dir(&cache_dir).unwrap();
    std::fs::set_permissions(&cache_dir, std::fs::Permissions::from_mode(0o777)).unwrap();
    let cache = RemoteCacheStore::load(dir.path().into());
    cache
        .put(
            &metadata("synthetic-vault", "synthetic-connection"),
            b"synthetic ciphertext",
        )
        .unwrap();
    assert_eq!(
        std::fs::metadata(&cache_dir).unwrap().permissions().mode() & 0o777,
        0o700
    );
    for entry in std::fs::read_dir(&cache_dir).unwrap() {
        assert_eq!(
            entry.unwrap().metadata().unwrap().permissions().mode() & 0o777,
            0o600
        );
    }
}

#[test]
fn cached_version_metadata_requires_version_and_matching_ciphertext_file() {
    let dir = tempfile::tempdir().unwrap();
    let cache = RemoteCacheStore::load(dir.path().into());
    let mut metadata = metadata("synthetic-vault", "synthetic-connection");
    cache.put(&metadata, b"synthetic ciphertext").unwrap();
    let hint = cache
        .cached_version_meta(&metadata.vault_id, &metadata.source)
        .unwrap();
    assert_eq!(Some(hint.remote_version), metadata.remote_version);
    assert_eq!(hint.byte_len, b"synthetic ciphertext".len() as u64);
    let path = ciphertext_path(dir.path());
    std::fs::write(&path, b"short").unwrap();
    assert!(
        cache
            .cached_version_meta(&metadata.vault_id, &metadata.source)
            .is_none()
    );
    std::fs::remove_file(path).unwrap();
    assert!(
        cache
            .cached_version_meta(&metadata.vault_id, &metadata.source)
            .is_none()
    );
    metadata.remote_version = None;
    cache.put(&metadata, b"synthetic ciphertext").unwrap();
    assert!(
        cache
            .cached_version_meta(&metadata.vault_id, &metadata.source)
            .is_none()
    );
}

#[test]
fn changed_source_identity_cannot_reuse_cached_ciphertext() {
    let dir = tempfile::tempdir().unwrap();
    let cache = RemoteCacheStore::load(dir.path().into());
    let metadata = metadata("synthetic-vault", "synthetic-connection");
    cache.put(&metadata, b"synthetic ciphertext").unwrap();
    for source in [
        VaultSource::WebDav {
            connection_id: "synthetic-connection".into(),
            remote_path: "/changed.kdbx".into(),
        },
        VaultSource::WebDav {
            connection_id: "changed-connection".into(),
            remote_path: "/synthetic.kdbx".into(),
        },
        VaultSource::Dropbox {
            connection_id: "synthetic-connection".into(),
            file_id: "synthetic-id".into(),
            path_display: "/synthetic.kdbx".into(),
        },
        VaultSource::Local {
            reference: "/synthetic.kdbx".into(),
        },
    ] {
        assert!(!cache.has_valid_entry(&metadata.vault_id, &source));
        assert!(cache.read_verified(&metadata.vault_id, &source).is_none());
    }
}

#[test]
fn dropbox_ciphertext_round_trips_without_persisting_source_paths() {
    let dir = tempfile::tempdir().unwrap();
    let mut metadata = metadata("synthetic-dropbox-vault", "synthetic-connection");
    metadata.source = VaultSource::Dropbox {
        connection_id: "synthetic-connection".into(),
        file_id: "synthetic-sensitive-file-id".into(),
        path_display: "/synthetic-sensitive-path.kdbx".into(),
    };
    let cache = RemoteCacheStore::load(dir.path().into());
    cache.put(&metadata, b"synthetic ciphertext").unwrap();
    let reloaded = RemoteCacheStore::load(dir.path().into());
    assert!(
        reloaded
            .read_verified(&metadata.vault_id, &metadata.source)
            .is_some()
    );
    let index =
        std::fs::read_to_string(dir.path().join("remote-cache/remote-cache-v1.json")).unwrap();
    assert!(!index.contains("synthetic-sensitive-file-id"));
    assert!(!index.contains("synthetic-sensitive-path"));
    assert!(!index.contains("synthetic ciphertext"));
}

#[test]
fn invalid_index_schema_and_entries_fail_closed() {
    for corruption in [
        "version",
        "unknown_index_field",
        "unknown_entry_field",
        "duplicate",
        "traversal",
        "empty_connection",
        "invalid_hash",
        "invalid_fingerprint",
        "invalid_size",
        "empty_version",
    ] {
        let dir = tempfile::tempdir().unwrap();
        let cache = RemoteCacheStore::load(dir.path().into());
        let metadata = metadata("synthetic-vault", "synthetic-connection");
        cache.put(&metadata, b"synthetic ciphertext").unwrap();
        let path = dir.path().join("remote-cache/remote-cache-v1.json");
        let mut index: serde_json::Value =
            serde_json::from_slice(&std::fs::read(&path).unwrap()).unwrap();
        match corruption {
            "version" => index["version"] = 2.into(),
            "unknown_index_field" => index["unexpected"] = true.into(),
            "unknown_entry_field" => index["entries"][0]["unexpected"] = true.into(),
            "duplicate" => {
                let duplicate = index["entries"][0].clone();
                index["entries"].as_array_mut().unwrap().push(duplicate);
            }
            "traversal" => index["entries"][0]["file_name"] = "../../synthetic-outside.kdbx".into(),
            "empty_connection" => index["entries"][0]["connection_id"] = "".into(),
            "invalid_hash" => index["entries"][0]["sha256_hex"] = "not-a-hash".into(),
            "invalid_fingerprint" => {
                index["entries"][0]["source_fingerprint"] = "not-a-hash".into()
            }
            "invalid_size" => index["entries"][0]["byte_len"] = (32 * 1024 * 1024 + 1_u64).into(),
            "empty_version" => index["entries"][0]["remote_version"] = "".into(),
            _ => unreachable!(),
        }
        let corrupt_bytes = serde_json::to_vec(&index).unwrap();
        std::fs::write(&path, &corrupt_bytes).unwrap();
        let reloaded = RemoteCacheStore::load(dir.path().into());
        assert!(
            !reloaded.has_valid_entry(&metadata.vault_id, &metadata.source),
            "{corruption}"
        );
        assert!(
            reloaded
                .read_verified(&metadata.vault_id, &metadata.source)
                .is_none(),
            "{corruption}"
        );
        assert_eq!(
            reloaded.put(&metadata, b"synthetic ciphertext"),
            Err(RemoteError::Storage),
            "{corruption}"
        );
        assert_eq!(
            reloaded.remove_vault(&metadata.vault_id),
            Err(RemoteError::Storage),
            "{corruption}"
        );
        assert_eq!(std::fs::read(&path).unwrap(), corrupt_bytes);
    }
}

#[test]
fn oversized_index_is_not_read_or_replaced() {
    let dir = tempfile::tempdir().unwrap();
    let cache = RemoteCacheStore::load(dir.path().into());
    let metadata = metadata("synthetic-vault", "synthetic-connection");
    cache.put(&metadata, b"synthetic ciphertext").unwrap();
    let path = dir.path().join("remote-cache/remote-cache-v1.json");
    std::fs::OpenOptions::new()
        .write(true)
        .open(&path)
        .unwrap()
        .set_len(4 * 1024 * 1024 + 1)
        .unwrap();
    let reloaded = RemoteCacheStore::load(dir.path().into());
    assert!(
        reloaded
            .read_verified(&metadata.vault_id, &metadata.source)
            .is_none()
    );
    assert_eq!(
        reloaded.put(&metadata, b"synthetic ciphertext"),
        Err(RemoteError::Storage)
    );
    assert_eq!(std::fs::metadata(path).unwrap().len(), 4 * 1024 * 1024 + 1);
}

#[test]
fn oversized_metadata_cannot_replace_a_committed_entry() {
    let dir = tempfile::tempdir().unwrap();
    let cache = RemoteCacheStore::load(dir.path().into());
    let mut metadata = metadata("synthetic-vault", "synthetic-connection");
    cache.put(&metadata, b"synthetic ciphertext").unwrap();
    metadata.remote_version = Some(RemoteVersion("x".repeat(4 * 1024 * 1024)));
    assert_eq!(
        cache.put(&metadata, b"synthetic replacement"),
        Err(RemoteError::Storage)
    );
    let cached = cache
        .read_verified(&metadata.vault_id, &metadata.source)
        .unwrap();
    assert_eq!(cached.bytes.as_slice(), b"synthetic ciphertext");
    assert!(no_temporary_files(dir.path()));
}

#[test]
fn oversized_and_truncated_ciphertext_are_unavailable() {
    for length in [1, 32 * 1024 * 1024 + 1] {
        let dir = tempfile::tempdir().unwrap();
        let cache = RemoteCacheStore::load(dir.path().into());
        let metadata = metadata("synthetic-vault", "synthetic-connection");
        cache.put(&metadata, b"synthetic ciphertext").unwrap();
        std::fs::OpenOptions::new()
            .write(true)
            .open(ciphertext_path(dir.path()))
            .unwrap()
            .set_len(length)
            .unwrap();
        assert!(!cache.has_valid_entry(&metadata.vault_id, &metadata.source));
        assert!(
            cache
                .read_verified(&metadata.vault_id, &metadata.source)
                .is_none()
        );
    }
}

#[cfg(unix)]
#[test]
fn ciphertext_symlinks_are_not_read_or_overwritten() {
    use std::os::unix::fs::{PermissionsExt as _, symlink};
    let dir = tempfile::tempdir().unwrap();
    let cache = RemoteCacheStore::load(dir.path().into());
    let metadata = metadata("synthetic-vault", "synthetic-connection");
    cache.put(&metadata, b"synthetic ciphertext").unwrap();
    let path = ciphertext_path(dir.path());
    let outside = dir.path().join("synthetic-outside.kdbx");
    std::fs::write(&outside, b"synthetic ciphertext").unwrap();
    std::fs::set_permissions(&outside, std::fs::Permissions::from_mode(0o600)).unwrap();
    std::fs::remove_file(&path).unwrap();
    symlink(&outside, &path).unwrap();
    assert!(!cache.has_valid_entry(&metadata.vault_id, &metadata.source));
    assert!(
        cache
            .read_verified(&metadata.vault_id, &metadata.source)
            .is_none()
    );
    assert_eq!(
        cache.put(&metadata, b"synthetic replacement"),
        Err(RemoteError::Storage)
    );
    assert_eq!(std::fs::read(outside).unwrap(), b"synthetic ciphertext");
    assert!(no_temporary_files(dir.path()));
}

#[cfg(unix)]
#[test]
fn directory_and_index_symlinks_fail_closed_without_touching_targets() {
    use std::os::unix::fs::{PermissionsExt as _, symlink};
    for symlink_index in [false, true] {
        let dir = tempfile::tempdir().unwrap();
        let metadata = metadata("synthetic-vault", "synthetic-connection");
        let outside = dir.path().join("synthetic-outside");
        if symlink_index {
            let cache = RemoteCacheStore::load(dir.path().into());
            cache.put(&metadata, b"synthetic ciphertext").unwrap();
            let index = dir.path().join("remote-cache/remote-cache-v1.json");
            std::fs::rename(&index, &outside).unwrap();
            symlink(&outside, &index).unwrap();
        } else {
            std::fs::create_dir(&outside).unwrap();
            std::fs::set_permissions(&outside, std::fs::Permissions::from_mode(0o777)).unwrap();
            symlink(&outside, dir.path().join("remote-cache")).unwrap();
        }
        let reloaded = RemoteCacheStore::load(dir.path().into());
        assert!(!reloaded.has_valid_entry(&metadata.vault_id, &metadata.source));
        assert!(
            reloaded
                .read_verified(&metadata.vault_id, &metadata.source)
                .is_none()
        );
        assert_eq!(
            reloaded.put(&metadata, b"synthetic ciphertext"),
            Err(RemoteError::Storage)
        );
        if !symlink_index {
            assert_eq!(
                std::fs::metadata(outside).unwrap().permissions().mode() & 0o777,
                0o777
            );
        }
    }
}

#[test]
fn vault_identifiers_cannot_escape_the_cache_directory() {
    let dir = tempfile::tempdir().unwrap();
    let metadata = metadata("../../synthetic-outside.kdbx", "synthetic-connection");
    let outside = dir.path().join("synthetic-outside.kdbx");
    std::fs::write(&outside, b"synthetic sentinel").unwrap();
    let cache = RemoteCacheStore::load(dir.path().into());
    cache.put(&metadata, b"synthetic ciphertext").unwrap();
    let file = ciphertext_path(dir.path());
    let name = file.file_name().unwrap().to_str().unwrap();
    assert_eq!(name.len(), 69);
    assert!(
        name[..64]
            .bytes()
            .all(|byte| byte.is_ascii_digit() || (b'a'..=b'f').contains(&byte))
    );
    assert!(
        cache
            .read_verified(&metadata.vault_id, &metadata.source)
            .is_some()
    );
    cache.remove_vault(&metadata.vault_id).unwrap();
    assert_eq!(std::fs::read(outside).unwrap(), b"synthetic sentinel");
}

#[cfg(unix)]
#[test]
fn ciphertext_updates_replace_the_file_atomically() {
    use std::os::unix::fs::MetadataExt as _;
    let dir = tempfile::tempdir().unwrap();
    let cache = RemoteCacheStore::load(dir.path().into());
    let metadata = metadata("synthetic-vault", "synthetic-connection");
    cache.put(&metadata, b"synthetic ciphertext").unwrap();
    let old_path = ciphertext_path(dir.path());
    // An open handle keeps the old inode allocated until the index swap removes old_path.
    let old_file = std::fs::File::open(&old_path).unwrap();
    cache.put(&metadata, b"synthetic replacement").unwrap();
    let new_path = ciphertext_path(dir.path());
    assert_ne!(old_path, new_path);
    assert!(!old_path.exists());
    assert_ne!(
        old_file.metadata().unwrap().ino(),
        std::fs::metadata(&new_path).unwrap().ino()
    );
    assert_eq!(
        cache
            .read_verified(&metadata.vault_id, &metadata.source)
            .unwrap()
            .bytes
            .as_slice(),
        b"synthetic replacement"
    );
    assert!(no_temporary_files(dir.path()));
}

#[test]
fn failed_index_commit_preserves_cache_state_and_leaves_no_temporary_files() {
    let dir = tempfile::tempdir().unwrap();
    let cache = RemoteCacheStore::load(dir.path().into());
    let metadata = metadata("synthetic-vault", "synthetic-connection");
    cache.put(&metadata, b"synthetic ciphertext").unwrap();
    let path = dir.path().join("remote-cache/remote-cache-v1.json");
    std::fs::remove_file(&path).unwrap();
    std::fs::create_dir(&path).unwrap();
    assert_eq!(
        cache.put(&metadata, b"synthetic replacement"),
        Err(RemoteError::Storage)
    );
    assert_eq!(
        cache.remove_vault(&metadata.vault_id),
        Err(RemoteError::Storage)
    );
    assert!(cache.has_valid_entry(&metadata.vault_id, &metadata.source));
    assert_eq!(
        cache
            .read_verified(&metadata.vault_id, &metadata.source)
            .unwrap()
            .bytes
            .as_slice(),
        b"synthetic ciphertext"
    );
    assert!(no_temporary_files(dir.path()));
}

#[test]
fn cleanup_errors_are_reported_after_revocation_without_rollback() {
    let dir = tempfile::tempdir().unwrap();
    let cache = RemoteCacheStore::load(dir.path().into());
    let metadata = metadata("synthetic-vault", "synthetic-connection");
    cache.put(&metadata, b"synthetic ciphertext").unwrap();
    let path = ciphertext_path(dir.path());
    std::fs::remove_file(&path).unwrap();
    std::fs::create_dir(&path).unwrap();
    assert_eq!(
        cache.remove_vault(&metadata.vault_id),
        Err(RemoteError::Storage)
    );
    assert!(!cache.has_valid_entry(&metadata.vault_id, &metadata.source));
    let reloaded = RemoteCacheStore::load(dir.path().into());
    assert!(
        reloaded
            .read_verified(&metadata.vault_id, &metadata.source)
            .is_none()
    );
}

#[test]
fn missing_ciphertext_is_already_cleaned_up() {
    let dir = tempfile::tempdir().unwrap();
    let cache = RemoteCacheStore::load(dir.path().into());
    let metadata = metadata("synthetic-vault", "synthetic-connection");
    cache.put(&metadata, b"synthetic ciphertext").unwrap();
    std::fs::remove_file(ciphertext_path(dir.path())).unwrap();
    cache.remove_vault(&metadata.vault_id).unwrap();
    assert!(!cache.has_valid_entry(&metadata.vault_id, &metadata.source));
}

#[test]
fn connection_cleanup_continues_after_a_file_delete_error() {
    let dir = tempfile::tempdir().unwrap();
    let cache = RemoteCacheStore::load(dir.path().into());
    let blocked = metadata("synthetic-blocked", "synthetic-target-connection");
    let cleaned = metadata("synthetic-cleaned", "synthetic-target-connection");
    let retained = metadata("synthetic-retained", "synthetic-other-connection");
    for metadata in [&blocked, &cleaned, &retained] {
        cache.put(metadata, b"synthetic ciphertext").unwrap();
    }
    let index: serde_json::Value = serde_json::from_slice(
        &std::fs::read(dir.path().join("remote-cache/remote-cache-v1.json")).unwrap(),
    )
    .unwrap();
    let path_for = |vault_id: &str| {
        let entry = index["entries"]
            .as_array()
            .unwrap()
            .iter()
            .find(|entry| entry["vault_id"] == vault_id)
            .unwrap();
        dir.path()
            .join("remote-cache")
            .join(entry["file_name"].as_str().unwrap())
    };
    let blocked_path = path_for(&blocked.vault_id);
    let cleaned_path = path_for(&cleaned.vault_id);
    std::fs::remove_file(&blocked_path).unwrap();
    std::fs::create_dir(&blocked_path).unwrap();
    assert_eq!(
        cache.remove_by_connection("synthetic-target-connection"),
        Err(RemoteError::Storage)
    );
    assert!(!cleaned_path.exists());
    assert!(!cache.has_valid_entry(&blocked.vault_id, &blocked.source));
    assert!(!cache.has_valid_entry(&cleaned.vault_id, &cleaned.source));
    assert!(cache.has_valid_entry(&retained.vault_id, &retained.source));
    let reloaded = RemoteCacheStore::load(dir.path().into());
    assert!(
        reloaded
            .read_verified(&blocked.vault_id, &blocked.source)
            .is_none()
    );
    assert!(reloaded.has_valid_entry(&retained.vault_id, &retained.source));
}

#[test]
fn ciphertext_size_limit_is_inclusive_and_kdbx_agnostic() {
    let dir = tempfile::tempdir().unwrap();
    let cache = RemoteCacheStore::load(dir.path().into());
    let metadata = metadata("synthetic-vault", "synthetic-connection");
    let bytes = vec![1; 32 * 1024 * 1024];
    cache.put(&metadata, &bytes).unwrap();
    let reloaded = RemoteCacheStore::load(dir.path().into());
    assert_eq!(
        reloaded
            .read_verified(&metadata.vault_id, &metadata.source)
            .unwrap()
            .bytes
            .len(),
        32 * 1024 * 1024
    );
}

#[test]
fn empty_ciphertext_and_local_sources_are_not_cached() {
    let dir = tempfile::tempdir().unwrap();
    let cache = RemoteCacheStore::load(dir.path().into());
    let mut metadata = metadata("synthetic-vault", "synthetic-connection");
    assert_eq!(cache.put(&metadata, b""), Err(RemoteError::Storage));
    metadata.source = VaultSource::Local {
        reference: "synthetic-local-reference".into(),
    };
    assert_eq!(
        cache.put(&metadata, b"synthetic ciphertext"),
        Err(RemoteError::Unsupported)
    );
    assert!(!cache.has_valid_entry(&metadata.vault_id, &metadata.source));
}

#[test]
fn cache_debug_does_not_disclose_identifiers_versions_or_ciphertext() {
    let dir = tempfile::tempdir().unwrap();
    let cache = RemoteCacheStore::load(dir.path().into());
    let metadata = metadata(
        "synthetic-sensitive-vault",
        "synthetic-sensitive-connection",
    );
    cache.put(&metadata, b"synthetic ciphertext").unwrap();
    let cached = cache
        .read_verified(&metadata.vault_id, &metadata.source)
        .unwrap();
    let debug = format!("{metadata:?} {cached:?} {cache:?}");
    for sensitive in [
        "synthetic-sensitive-vault",
        "synthetic-sensitive-connection",
        "synthetic-version",
        "synthetic ciphertext",
        dir.path().to_str().unwrap(),
    ] {
        assert!(!debug.contains(sensitive));
    }
}

#[test]
fn a_corrupt_index_is_not_overwritten_by_cache_mutations() {
    let dir = tempfile::tempdir().unwrap();
    let cache = RemoteCacheStore::load(dir.path().into());
    let metadata = metadata("synthetic-vault", "synthetic-connection");
    cache.put(&metadata, b"synthetic ciphertext").unwrap();
    let index_path = dir.path().join("remote-cache/remote-cache-v1.json");
    std::fs::write(&index_path, b"synthetic corrupt index").unwrap();
    let reloaded = RemoteCacheStore::load(dir.path().into());
    assert!(!reloaded.has_valid_entry(&metadata.vault_id, &metadata.source));
    assert!(
        reloaded
            .read_verified(&metadata.vault_id, &metadata.source)
            .is_none()
    );
    assert_eq!(
        reloaded.put(&metadata, b"synthetic replacement"),
        Err(crate::remote::RemoteError::Storage)
    );
    assert_eq!(
        reloaded.remove_vault(&metadata.vault_id),
        Err(crate::remote::RemoteError::Storage)
    );
    assert_eq!(
        reloaded.remove_by_connection("synthetic-connection"),
        Err(crate::remote::RemoteError::Storage)
    );
    assert_eq!(
        std::fs::read(index_path).unwrap(),
        b"synthetic corrupt index"
    );
}

#[test]
fn removing_a_connection_cannot_revoke_another_connections_cache() {
    let dir = tempfile::tempdir().unwrap();
    let cache = RemoteCacheStore::load(dir.path().into());
    let removed_first = metadata("synthetic-first", "synthetic-removed-connection");
    let removed_second = metadata("synthetic-second", "synthetic-removed-connection");
    let retained = metadata("synthetic-retained", "synthetic-other-connection");
    for metadata in [&removed_first, &removed_second, &retained] {
        cache.put(metadata, b"synthetic ciphertext").unwrap();
    }
    cache
        .remove_by_connection("synthetic-removed-connection")
        .unwrap();
    let reloaded = RemoteCacheStore::load(dir.path().into());
    for removed in [&removed_first, &removed_second] {
        assert!(!reloaded.has_valid_entry(&removed.vault_id, &removed.source));
        assert!(
            reloaded
                .read_verified(&removed.vault_id, &removed.source)
                .is_none()
        );
    }
    assert!(reloaded.has_valid_entry(&retained.vault_id, &retained.source));
}

#[test]
fn removing_a_vault_revokes_only_its_cached_ciphertext() {
    let dir = tempfile::tempdir().unwrap();
    let cache = RemoteCacheStore::load(dir.path().into());
    let removed = metadata("synthetic-removed", "synthetic-connection");
    let retained = metadata("synthetic-retained", "synthetic-connection");
    cache.put(&removed, b"synthetic ciphertext").unwrap();
    cache.put(&retained, b"synthetic ciphertext").unwrap();
    cache.remove_vault(&removed.vault_id).unwrap();
    let reloaded = RemoteCacheStore::load(dir.path().into());
    assert!(!reloaded.has_valid_entry(&removed.vault_id, &removed.source));
    assert!(
        reloaded
            .read_verified(&removed.vault_id, &removed.source)
            .is_none()
    );
    assert!(reloaded.has_valid_entry(&retained.vault_id, &retained.source));
}

#[test]
fn same_length_tampering_is_rejected_only_when_ciphertext_is_read() {
    let dir = tempfile::tempdir().unwrap();
    let cache = RemoteCacheStore::load(dir.path().into());
    let metadata = metadata("synthetic-vault", "synthetic-connection");
    cache.put(&metadata, b"synthetic ciphertext").unwrap();
    let ciphertext = std::fs::read_dir(dir.path().join("remote-cache"))
        .unwrap()
        .map(|entry| entry.unwrap().path())
        .find(|path| {
            path.extension()
                .is_some_and(|extension| extension == "kdbx")
        })
        .unwrap();
    std::fs::write(ciphertext, b"modified! ciphertext").unwrap();
    assert!(cache.has_valid_entry(&metadata.vault_id, &metadata.source));
    assert!(
        cache
            .read_verified(&metadata.vault_id, &metadata.source)
            .is_none()
    );
}

#[test]
fn oversized_ciphertext_cannot_replace_a_valid_cache_entry() {
    let dir = tempfile::tempdir().unwrap();
    let cache = RemoteCacheStore::load(dir.path().into());
    let metadata = metadata("synthetic-vault", "synthetic-connection");
    cache.put(&metadata, b"synthetic ciphertext").unwrap();
    let oversized = vec![0; 32 * 1024 * 1024 + 1];
    assert_eq!(
        cache.put(&metadata, &oversized),
        Err(crate::remote::RemoteError::Storage)
    );
    let reloaded = RemoteCacheStore::load(dir.path().into());
    assert!(reloaded.has_valid_entry(&metadata.vault_id, &metadata.source));
}

#[test]
fn persists_ciphertext_for_matching_remote_source() {
    let dir = tempfile::tempdir().unwrap();
    let metadata = CacheMetadata {
        vault_id: "synthetic-vault".into(),
        source: VaultSource::WebDav {
            connection_id: "synthetic-connection".into(),
            remote_path: "/synthetic.kdbx".into(),
        },
        remote_version: Some(RemoteVersion("synthetic-version".into())),
        updated_at_ms: 42,
    };
    let cache = RemoteCacheStore::load(dir.path().into());
    cache.put(&metadata, b"synthetic ciphertext").unwrap();
    let reloaded = RemoteCacheStore::load(dir.path().into());
    let cached = reloaded
        .read_verified(&metadata.vault_id, &metadata.source)
        .expect("committed ciphertext must be available after reload");
    assert_eq!(cached.bytes.as_slice(), b"synthetic ciphertext");
    assert_eq!(cached.remote_version, metadata.remote_version);
    assert_eq!(cached.updated_at_ms, 42);
}

#[test]
fn failed_index_write_keeps_previous_verified_ciphertext_readable() {
    let dir = tempfile::tempdir().unwrap();
    let initial = RemoteCacheStore::load(dir.path().into());
    let metadata = metadata("synthetic-vault", "synthetic-connection");
    initial.put(&metadata, b"synthetic v1").unwrap();
    let old_path = ciphertext_path(dir.path());

    let failing = RemoteCacheStore::load_with_index_writer(
        dir.path().into(),
        std::sync::Arc::new(|_, _| {
            Err(crate::storage::WriteError::NotPublished(
                std::io::Error::other("synthetic pre-rename index write fault"),
            ))
        }),
    );
    assert_eq!(
        failing.put(&metadata, b"synthetic v2"),
        Err(RemoteError::Storage)
    );

    let kdbx_files: Vec<_> = std::fs::read_dir(dir.path().join("remote-cache"))
        .unwrap()
        .map(|entry| entry.unwrap().path())
        .filter(|path| path.extension().is_some_and(|ext| ext == "kdbx"))
        .collect();
    assert_eq!(kdbx_files, vec![old_path]);
    assert_eq!(
        failing
            .read_verified(&metadata.vault_id, &metadata.source)
            .expect("in-memory state must keep previous verified ciphertext")
            .bytes
            .as_slice(),
        b"synthetic v1"
    );
    let reloaded = RemoteCacheStore::load(dir.path().into());
    assert_eq!(
        reloaded
            .read_verified(&metadata.vault_id, &metadata.source)
            .expect("reloaded store must keep previous verified ciphertext")
            .bytes
            .as_slice(),
        b"synthetic v1"
    );
    assert!(no_temporary_files(dir.path()));
}

#[test]
fn post_rename_fsync_fault_preserves_both_ciphertexts_and_matches_renamed_index() {
    let dir = tempfile::tempdir().unwrap();
    let initial = RemoteCacheStore::load(dir.path().into());
    let metadata = metadata("synthetic-vault", "synthetic-connection");
    initial.put(&metadata, b"synthetic v1").unwrap();
    let old_path = ciphertext_path(dir.path());

    let unsynced = RemoteCacheStore::load_with_index_writer(
        dir.path().into(),
        std::sync::Arc::new(|path, data| {
            crate::storage::write_bytes_with(path, data, |_| {
                Err(std::io::Error::other("synthetic post-rename fsync fault"))
            })
        }),
    );
    assert_eq!(
        unsynced.put(&metadata, b"synthetic v2"),
        Err(RemoteError::Storage)
    );

    let kdbx_files: Vec<_> = std::fs::read_dir(dir.path().join("remote-cache"))
        .unwrap()
        .map(|entry| entry.unwrap().path())
        .filter(|path| path.extension().is_some_and(|ext| ext == "kdbx"))
        .collect();
    assert_eq!(
        kdbx_files.len(),
        2,
        "must keep both old and new ciphertexts"
    );
    assert!(old_path.exists());
    assert_eq!(
        unsynced
            .read_verified(&metadata.vault_id, &metadata.source)
            .expect("in-memory state must match already-renamed disk index")
            .bytes
            .as_slice(),
        b"synthetic v2"
    );
    let reloaded = RemoteCacheStore::load(dir.path().into());
    assert_eq!(
        reloaded
            .read_verified(&metadata.vault_id, &metadata.source)
            .expect("reloaded store must read verified ciphertext for renamed index")
            .bytes
            .as_slice(),
        b"synthetic v2"
    );
    assert!(no_temporary_files(dir.path()));
}

#[cfg(unix)]
#[test]
fn legacy_vault_id_named_index_loads_compatibly_and_retains_other_legacy_vaults() {
    use std::os::unix::fs::PermissionsExt as _;

    let dir = tempfile::tempdir().unwrap();
    let cache_dir = dir.path().join("remote-cache");
    std::fs::create_dir(&cache_dir).unwrap();
    std::fs::set_permissions(&cache_dir, std::fs::Permissions::from_mode(0o700)).unwrap();

    let meta_a = metadata("synthetic-legacy-a", "synthetic-connection");
    let meta_b = metadata("synthetic-legacy-b", "synthetic-connection");
    let bytes_a = b"synthetic legacy ciphertext a";
    let bytes_b = b"synthetic legacy ciphertext b";

    let legacy_name = |vault_id: &str| format!("{}.kdbx", super::sha256_hex(vault_id.as_bytes()));
    let file_a = legacy_name(&meta_a.vault_id);
    let file_b = legacy_name(&meta_b.vault_id);
    for (name, bytes) in [(&file_a, bytes_a.as_slice()), (&file_b, bytes_b.as_slice())] {
        let path = cache_dir.join(name);
        std::fs::write(&path, bytes).unwrap();
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600)).unwrap();
    }
    let legacy_index = serde_json::json!({
        "version": 1,
        "entries": [
            {
                "vault_id": meta_a.vault_id,
                "connection_id": "synthetic-connection",
                "source_fingerprint": super::source_fingerprint(&meta_a.source).unwrap(),
                "remote_version": "synthetic-version",
                "sha256_hex": super::sha256_hex(bytes_a),
                "byte_len": bytes_a.len(),
                "updated_at_ms": 42,
                "file_name": file_a,
            },
            {
                "vault_id": meta_b.vault_id,
                "connection_id": "synthetic-connection",
                "source_fingerprint": super::source_fingerprint(&meta_b.source).unwrap(),
                "remote_version": "synthetic-version",
                "sha256_hex": super::sha256_hex(bytes_b),
                "byte_len": bytes_b.len(),
                "updated_at_ms": 42,
                "file_name": file_b,
            }
        ]
    });
    let index_path = cache_dir.join("remote-cache-v1.json");
    std::fs::write(
        &index_path,
        serde_json::to_vec_pretty(&legacy_index).unwrap(),
    )
    .unwrap();
    std::fs::set_permissions(&index_path, std::fs::Permissions::from_mode(0o600)).unwrap();

    let cache = RemoteCacheStore::load(dir.path().into());
    assert_eq!(
        cache
            .read_verified(&meta_a.vault_id, &meta_a.source)
            .expect("legacy vault A must load and verify")
            .bytes
            .as_slice(),
        bytes_a
    );
    assert_eq!(
        cache
            .read_verified(&meta_b.vault_id, &meta_b.source)
            .expect("legacy vault B must load and verify")
            .bytes
            .as_slice(),
        bytes_b
    );

    // Update vault A even with identical bytes: must allocate a new unique file and retire old file A,
    // while keeping legacy vault B completely untouched.
    cache.put(&meta_a, bytes_a).unwrap();
    assert!(!cache_dir.join(&file_a).exists());
    assert!(cache_dir.join(&file_b).exists());
    assert_eq!(
        cache
            .read_verified(&meta_a.vault_id, &meta_a.source)
            .unwrap()
            .bytes
            .as_slice(),
        bytes_a
    );
    assert_eq!(
        cache
            .read_verified(&meta_b.vault_id, &meta_b.source)
            .unwrap()
            .bytes
            .as_slice(),
        bytes_b
    );
}

#[cfg(unix)]
#[test]
fn unchanged_put_skips_disk_rewrite_and_recovers_when_file_is_compromised() {
    use std::os::unix::fs::{MetadataExt as _, PermissionsExt as _, symlink};
    use std::sync::atomic::{AtomicUsize, Ordering};

    let dir = tempfile::tempdir().unwrap();
    let writes = std::sync::Arc::new(AtomicUsize::new(0));
    let writes_hook = std::sync::Arc::clone(&writes);
    let cache = RemoteCacheStore::load_with_index_writer(
        dir.path().into(),
        std::sync::Arc::new(move |path, data| {
            writes_hook.fetch_add(1, Ordering::Relaxed);
            crate::storage::write_bytes_checked(path, data)
        }),
    );
    let meta = metadata("synthetic-vault", "synthetic-connection");
    let payload = b"synthetic unchanged ciphertext";
    cache.put(&meta, payload).unwrap();
    assert_eq!(writes.load(Ordering::Relaxed), 1);

    let first_path = ciphertext_path(dir.path());
    let first_ino = std::fs::metadata(&first_path).unwrap().ino();

    // Repeat put with identical metadata and bytes must not rewrite index or ciphertext.
    cache.put(&meta, payload).unwrap();
    assert_eq!(writes.load(Ordering::Relaxed), 1);
    let after_path = ciphertext_path(dir.path());
    assert_eq!(after_path, first_path);
    assert_eq!(std::fs::metadata(&after_path).unwrap().ino(), first_ino);

    // Same-length corruption must also trigger a rewrite, even when index metadata matches.
    let mut corrupted = payload.to_vec();
    corrupted[0] ^= 1;
    std::fs::write(&first_path, corrupted).unwrap();
    assert!(cache.read_verified(&meta.vault_id, &meta.source).is_none());
    cache.put(&meta, payload).unwrap();
    assert_eq!(writes.load(Ordering::Relaxed), 2);
    assert_eq!(
        cache
            .read_verified(&meta.vault_id, &meta.source)
            .unwrap()
            .bytes
            .as_slice(),
        payload
    );
    let first_path = ciphertext_path(dir.path());

    // If the backing ciphertext file disappears or becomes a symlink, put must still fail closed / recover.
    std::fs::remove_file(&first_path).unwrap();
    cache.put(&meta, payload).unwrap();
    assert_eq!(writes.load(Ordering::Relaxed), 3);
    let recovered_path = ciphertext_path(dir.path());
    assert!(recovered_path.exists());

    let outside = dir.path().join("outside-symlink.kdbx");
    std::fs::write(&outside, payload).unwrap();
    std::fs::set_permissions(&outside, std::fs::Permissions::from_mode(0o600)).unwrap();
    std::fs::remove_file(&recovered_path).unwrap();
    symlink(&outside, &recovered_path).unwrap();
    assert_eq!(cache.put(&meta, payload), Err(RemoteError::Storage));
    assert_eq!(writes.load(Ordering::Relaxed), 3);
}
