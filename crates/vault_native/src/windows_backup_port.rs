//! Windows capability assembly for the shared selection and backup workflows.
//! No daily, retention, retry or recovery policy is implemented here.
use crate::{
    Status,
    backup_location::{self, SelectionState},
};
use std::{
    collections::BTreeMap,
    path::{Path, PathBuf},
    sync::{Arc, Mutex, OnceLock},
};
#[cfg(any(test, feature = "windows-local-write"))]
use vault_application::{backup::BackupKind, save::RecoveryId, storage::StorageError};

static SELECTIONS: OnceLock<Mutex<BTreeMap<PathBuf, Arc<SelectionState>>>> = OnceLock::new();
fn state(app: &Path) -> Result<Arc<SelectionState>, Status> {
    let root = app.canonicalize().map_err(|_| Status::StorageUnavailable)?;
    vault_storage::windows_backup::check_directory(&root)
        .map_err(|_| Status::StorageUnavailable)?;
    let mut states = SELECTIONS
        .get_or_init(Default::default)
        .lock()
        .map_err(|_| Status::Internal)?;
    if !states.contains_key(&root) && states.len() >= 32 {
        return Err(Status::ResourceLimit);
    }
    Ok(states
        .entry(root)
        .or_insert_with(|| Arc::new(SelectionState::new()))
        .clone())
}
fn reference(app: &Path) -> Result<Vec<u8>, Status> {
    match backup_location::load(app) {
        Ok(value) => Ok(value),
        Err(Status::NotFound) => Ok(Vec::new()),
        Err(error) => Err(error),
    }
}
fn root(app: &Path, reference: &[u8]) -> Result<PathBuf, Status> {
    if reference.is_empty() {
        let root = app.join("Backups");
        std::fs::create_dir_all(&root).map_err(|_| Status::StorageUnavailable)?;
        return Ok(root);
    }
    let value = std::str::from_utf8(reference).map_err(|_| Status::InvalidArgument)?;
    let path = PathBuf::from(value);
    if value.contains('\0') || !path.is_absolute() {
        return Err(Status::InvalidArgument);
    }
    Ok(path)
}
pub(crate) fn snapshot(app: &Path) -> Result<crate::api::BridgeBackupLocation, Status> {
    let _application = vault_storage::windows_backup::lease_directory(app)
        .map_err(|_| Status::StorageUnavailable)?;
    let state = state(app)?;
    let lease = state.lease()?;
    let reference = reference(app)?;
    let selected = root(app, &reference)?;
    lease.check()?;
    let available = vault_storage::windows_backup::check_directory(&selected).is_ok();
    lease.observe(available);
    drop(lease);
    Ok(crate::api::BridgeBackupLocation {
        is_default: reference.is_empty(),
        path: selected.to_str().ok_or(Status::InvalidArgument)?.into(),
        available,
        can_change: state.can_change(),
    })
}
pub(crate) async fn select(
    app: &Path,
    use_default: bool,
    choose: impl Fn() -> flutter_rust_bridge::DartFnFuture<Option<String>>,
) -> Result<Option<crate::api::BridgeBackupLocation>, Status> {
    let _application = vault_storage::windows_backup::lease_directory(app)
        .map_err(|_| Status::StorageUnavailable)?;
    let selection = state(app)?;
    let change = selection.begin_change()?;
    let reference = if use_default {
        Vec::new()
    } else {
        let Some(selected) = choose().await else {
            return Ok(None);
        };
        selected.into_bytes()
    };
    change.commit(|| {
        let path = root(app, &reference)?;
        // Hold the exact directory through validation, durable selection and
        // read-back confirmation; an outside rename cannot substitute it.
        let _directory = vault_storage::windows_backup::lease_directory(&path)
            .map_err(|_| Status::StorageUnavailable)?;
        backup_location::select(app, &reference, || Ok(()))
    })?;
    snapshot(app).map(Some)
}

#[cfg(any(test, feature = "windows-local-write"))]
pub(crate) fn ensure(
    app: &Path,
    flow: &crate::safe_save_flow::SaveFlow<'_>,
    limit: usize,
    kind: BackupKind,
    id: RecoveryId,
    encrypted: &[u8],
) -> Result<(), Status> {
    let _application =
        vault_storage::windows_backup::lease_directory(app).map_err(|_| Status::BackupFailed)?;
    let state = state(app).map_err(|_| Status::BackupFailed)?;
    let lease = state.lease()?;
    let selected = root(app, &reference(app)?).map_err(|_| Status::BackupFailed)?;
    let directory = match vault_storage::windows_backup::lease_directory(&selected) {
        Ok(directory) => directory,
        Err(_) => {
            lease.observe(false);
            return Err(Status::BackupFailed);
        }
    };
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_err(|_| Status::BackupFailed)?
        .as_secs();
    let check = || {
        lease.check().map_err(|_| StorageError::Unavailable)?;
        directory.check()?;
        flow.host
            .save_scope_publication(
                flow.token,
                flow.binding,
                flow.authority,
                flow.revision,
                || (),
            )
            .map_err(|_| StorageError::Unavailable)?;
        Ok(())
    };
    let result = vault_storage::windows_backup::ensure_scoped_snapshot_with_publication(
        &selected,
        &backup_location::vault_id(id),
        limit,
        now,
        kind,
        encrypted,
        check,
        |action| {
            flow.host
                .save_scope_publication(
                    flow.token,
                    flow.binding,
                    flow.authority,
                    flow.revision,
                    || {
                        lease.check().map_err(|_| StorageError::Unavailable)?;
                        action()
                    },
                )
                .map_err(|_| StorageError::Unavailable)?
        },
    );
    lease.observe(vault_storage::windows_backup::check_directory(&selected).is_ok());
    result.map_err(|_| Status::BackupFailed)?;
    lease.check()?;
    flow.host.save_scope_publication(
        flow.token,
        flow.binding,
        flow.authority,
        flow.revision,
        || (),
    )?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use flutter_rust_bridge::for_generated::futures::executor::block_on;
    #[test]
    fn selected_destination_is_shared_by_settings_and_active_save_leases() {
        let app = tempfile::tempdir().unwrap();
        let external = tempfile::tempdir().unwrap();
        let initial = snapshot(app.path()).unwrap();
        assert!(initial.is_default && initial.available && initial.can_change);
        let selected = block_on(select(app.path(), false, || {
            assert!(!state(app.path()).unwrap().can_change());
            let path = external.path().to_str().unwrap().to_owned();
            Box::pin(async move { Some(path) })
        }))
        .unwrap()
        .unwrap();
        assert!(!selected.is_default && selected.available);
        assert_eq!(Path::new(&selected.path), external.path());
        let lease = state(app.path()).unwrap().lease().unwrap();
        assert!(!snapshot(app.path()).unwrap().can_change);
        assert!(matches!(
            block_on(select(app.path(), true, || panic!(
                "default does not open a picker"
            ))),
            Err(Status::Conflict)
        ));
        assert_eq!(
            reference(app.path()).unwrap(),
            external.path().to_str().unwrap().as_bytes()
        );
        drop(lease);
        let restored = block_on(select(app.path(), true, || {
            panic!("default does not open a picker")
        }))
        .unwrap()
        .unwrap();
        assert!(restored.is_default && restored.available && restored.can_change);
        assert!(reference(app.path()).unwrap().is_empty());
    }
    #[test]
    fn cancelled_or_failed_selection_keeps_the_exact_previous_reference() {
        let app = tempfile::tempdir().unwrap();
        let external = tempfile::tempdir().unwrap();
        let path = external.path().to_str().unwrap().to_owned();
        block_on(select(app.path(), false, || {
            Box::pin(async { Some(path.clone()) })
        }))
        .unwrap();
        let before = reference(app.path()).unwrap();
        assert!(
            block_on(select(app.path(), false, || Box::pin(async { None })))
                .unwrap()
                .is_none()
        );
        let missing = app
            .path()
            .join("missing-external")
            .to_str()
            .unwrap()
            .to_owned();
        assert!(
            block_on(select(app.path(), false, || Box::pin(async {
                Some(missing.clone())
            })))
            .is_err()
        );
        assert_eq!(reference(app.path()).unwrap(), before);
        assert!(snapshot(app.path()).unwrap().can_change);
        assert!(!app.path().join("missing-external").exists());
    }
}
