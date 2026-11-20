//! Windows atomic directory, file and clock capabilities. Product steps live
//! in backup_destination and vault_application::backup::workflow.
#[cfg(any(test, feature = "windows-local-write"))]
use crate::backup_destination::BackupAction;
#[cfg(test)]
use crate::backup_location::SelectionState;
use crate::{
    Status,
    backup_destination::{self, DestinationBackend},
};
use std::{
    future::Future,
    path::{Path, PathBuf},
    pin::Pin,
};
type SelectionReply = Pin<Box<dyn Future<Output = Option<String>> + Send + 'static>>;
#[cfg(test)]
use std::sync::Arc;
#[cfg(any(test, feature = "windows-local-write"))]
use vault_application::backup::workflow::BackupPort;
use vault_application::storage::StorageError;
pub(crate) struct WindowsBackend;
pub(crate) struct WindowsDirectory {
    #[cfg(any(test, feature = "windows-local-write"))]
    path: PathBuf,
    _lease: vault_storage::windows_backup::DirectoryLease,
}
impl DestinationBackend for WindowsBackend {
    type Directory = WindowsDirectory;
    fn application_key(&self, app: &Path) -> Result<PathBuf, Status> {
        app.canonicalize().map_err(|_| Status::StorageUnavailable)
    }
    fn resolve(&self, app: &Path, external: Option<&[u8]>) -> Result<PathBuf, Status> {
        let Some(reference) = external else {
            return Ok(app.join("Backups"));
        };
        let value = std::str::from_utf8(reference).map_err(|_| Status::InvalidArgument)?;
        let path = PathBuf::from(value);
        if value.contains('\0') || !path.is_absolute() {
            return Err(Status::InvalidArgument);
        }
        Ok(path)
    }
    fn create_default(&self, path: &Path) -> Result<(), Status> {
        std::fs::create_dir_all(path).map_err(|_| Status::StorageUnavailable)
    }
    fn pin(&self, path: &Path) -> Result<Self::Directory, StorageError> {
        Ok(WindowsDirectory {
            #[cfg(any(test, feature = "windows-local-write"))]
            path: path.into(),
            _lease: vault_storage::windows_backup::lease_directory(path)?,
        })
    }
    fn available(&self, path: &Path) -> bool {
        vault_storage::windows_backup::check_directory(path).is_ok()
    }
    #[cfg(any(test, feature = "windows-local-write"))]
    fn check(&self, directory: &Self::Directory) -> Result<(), StorageError> {
        directory._lease.check()
    }
    #[cfg(any(test, feature = "windows-local-write"))]
    fn now(&self) -> Result<u64, StorageError> {
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|value| value.as_secs())
            .map_err(|_| StorageError::Unavailable)
    }
    #[cfg(any(test, feature = "windows-local-write"))]
    fn borrow<'a>(
        &self,
        directory: &'a Self::Directory,
        id: &str,
        check: &'a dyn Fn() -> Result<(), StorageError>,
        publication: &'a dyn for<'b> Fn(BackupAction<'b>) -> Result<(), StorageError>,
    ) -> Result<Box<dyn BackupPort + 'a>, StorageError> {
        Ok(Box::new(vault_storage::windows_backup::borrow_workspace(
            &directory.path,
            id,
            check,
            publication,
        )?))
    }
}
pub(crate) fn snapshot(app: &Path) -> Result<backup_destination::Location, Status> {
    backup_destination::snapshot(&WindowsBackend, app)
}
pub(crate) async fn select(
    app: &Path,
    use_default: bool,
    choose: impl Fn() -> SelectionReply,
) -> Result<Option<backup_destination::Location>, Status> {
    backup_destination::select(&WindowsBackend, app, use_default, choose).await
}
#[cfg(any(test, feature = "windows-local-write"))]
pub(crate) fn ensure(
    app: &Path,
    flow: &crate::safe_save_flow::SaveFlow<'_>,
    limit: usize,
    kind: vault_application::backup::BackupKind,
    id: vault_application::save::RecoveryId,
    encrypted: &[u8],
) -> Result<(), Status> {
    backup_destination::ensure(&WindowsBackend, app, flow, limit, kind, id, encrypted)
}
#[cfg(test)]
fn state(app: &Path) -> Result<Arc<SelectionState>, Status> {
    backup_destination::state(&WindowsBackend, app)
}
#[cfg(test)]
fn reference(app: &Path) -> Result<Vec<u8>, Status> {
    crate::backup_location::load(app)
}
#[cfg(test)]
mod tests {
    use super::*;
    use futures::executor::block_on;

    #[test]
    fn cancelling_the_first_picker_preserves_a_durable_default() {
        let app = tempfile::tempdir().unwrap();
        assert_eq!(reference(app.path()), Err(Status::NotFound));
        let selected = block_on(select(app.path(), false, || {
            assert_eq!(
                crate::backup_location::load_committed(app.path()),
                Ok(Vec::new())
            );
            Box::pin(async { None })
        }))
        .unwrap();
        assert!(selected.is_none());
        assert!(snapshot(app.path()).unwrap().is_default);
    }

    #[test]
    fn losing_an_observed_backup_location_does_not_select_the_default() {
        let app = tempfile::tempdir().unwrap();
        let external = tempfile::tempdir().unwrap();
        let destination = external.path().to_str().unwrap();
        block_on(select(app.path(), false, || {
            let destination = destination.to_owned();
            Box::pin(async move { Some(destination) })
        }))
        .unwrap();
        let record = app.path().join("backup-location-v1");
        let unavailable = app.path().join("synthetic-held-record");
        std::fs::rename(&record, &unavailable).unwrap();

        assert_eq!(snapshot(app.path()).err(), Some(Status::StorageUnavailable));
        assert_eq!(
            block_on(select(app.path(), false, || panic!("a missing record must block the picker")))
                .err(),
            Some(Status::StorageUnavailable)
        );
        assert!(!app.path().join("Backups").exists());

        std::fs::rename(unavailable, record).unwrap();
        let restored = snapshot(app.path()).unwrap();
        assert!(!restored.is_default);
        assert_eq!(restored.path, destination);
    }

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
            let path = path.clone();
            Box::pin(async move { Some(path) })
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
            block_on(select(app.path(), false, || {
                let path = missing.clone();
                Box::pin(async move { Some(path) })
            }))
            .is_err()
        );
        assert_eq!(reference(app.path()).unwrap(), before);
        assert!(snapshot(app.path()).unwrap().can_change);
        assert!(!app.path().join("missing-external").exists());
    }
}
