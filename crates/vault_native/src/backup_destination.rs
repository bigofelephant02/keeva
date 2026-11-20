//! Shared backup-destination coordination. UI and OS backends do not own
//! reservation, confirmation, retry, cancellation or publication decisions.
use crate::{
    Status,
    backup_location::{self, SelectionState},
};
use std::{
    collections::BTreeMap,
    future::Future,
    path::{Path, PathBuf},
    sync::{Arc, Mutex, OnceLock},
};
use vault_application::storage::StorageError;
#[cfg(any(test, feature = "windows-local-write"))]
use vault_application::{
    backup::{BackupKind, workflow::BackupPort},
    save::RecoveryId,
};
#[cfg(any(test, feature = "windows-local-write"))]
pub(crate) type BackupAction<'a> = Box<dyn FnOnce() -> Result<(), StorageError> + 'a>;
/// UI-independent business result; each transport maps this into its own DTO.
pub(crate) struct Location {
    pub is_default: bool,
    pub path: String,
    pub available: bool,
    pub can_change: bool,
}
pub(crate) trait DestinationBackend: Sync {
    type Directory: Send + Sync;
    fn application_key(&self, app: &Path) -> Result<PathBuf, Status>;
    fn resolve(&self, app: &Path, external: Option<&[u8]>) -> Result<PathBuf, Status>;
    fn create_default(&self, path: &Path) -> Result<(), Status>;
    fn pin(&self, path: &Path) -> Result<Self::Directory, StorageError>;
    fn available(&self, path: &Path) -> bool;
    #[cfg(any(test, feature = "windows-local-write"))]
    fn check(&self, directory: &Self::Directory) -> Result<(), StorageError>;
    #[cfg(any(test, feature = "windows-local-write"))]
    fn now(&self) -> Result<u64, StorageError>;
    #[cfg(any(test, feature = "windows-local-write"))]
    fn borrow<'a>(
        &self,
        directory: &'a Self::Directory,
        id: &str,
        check: &'a dyn Fn() -> Result<(), StorageError>,
        publication: &'a dyn for<'b> Fn(BackupAction<'b>) -> Result<(), StorageError>,
    ) -> Result<Box<dyn BackupPort + 'a>, StorageError>;
}
static SELECTIONS: OnceLock<Mutex<BTreeMap<PathBuf, Arc<SelectionState>>>> = OnceLock::new();
pub(crate) fn state(
    backend: &impl DestinationBackend,
    app: &Path,
) -> Result<Arc<SelectionState>, Status> {
    let root = backend.application_key(app)?;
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
fn reference(state: &SelectionState, app: &Path) -> Result<Vec<u8>, Status> {
    match backup_location::load_for_selection(app, state) {
        Ok(value) => Ok(value),
        Err(Status::NotFound) => Ok(Vec::new()),
        Err(error) => Err(error),
    }
}
fn reconcile(state: &SelectionState, app: &Path) -> Result<(), Status> {
    state.recover(|initial| {
        if initial {
            open_reference(app).map(drop)
        } else {
            backup_location::load_committed(app).map(drop)
        }
    })
}
fn open_reference(app: &Path) -> Result<Vec<u8>, Status> {
    backup_location::open(app, || Ok(Vec::new()))
}
fn root(
    backend: &impl DestinationBackend,
    app: &Path,
    reference: &[u8],
) -> Result<PathBuf, Status> {
    let path = backend.resolve(app, (!reference.is_empty()).then_some(reference))?;
    if reference.is_empty() {
        backend.create_default(&path)?;
    }
    Ok(path)
}

pub(crate) fn snapshot(backend: &impl DestinationBackend, app: &Path) -> Result<Location, Status> {
    let _application = backend.pin(app).map_err(|_| Status::StorageUnavailable)?;
    let state = state(backend, app)?;
    reconcile(&state, app)?;
    let lease = state.lease()?;
    let reference = reference(&state, app).inspect_err(|_| lease.observe(false))?;
    let selected = root(backend, app, &reference)?;
    lease.check()?;
    let available = backend.available(&selected);
    lease.observe(available);
    drop(lease);
    Ok(Location {
        is_default: reference.is_empty(),
        path: selected.to_str().ok_or(Status::InvalidArgument)?.into(),
        available,
        can_change: state.can_change(),
    })
}
pub(crate) async fn select<C, F>(
    backend: &impl DestinationBackend,
    app: &Path,
    use_default: bool,
    choose: C,
) -> Result<Option<Location>, Status>
where
    C: Fn() -> F,
    F: Future<Output = Option<String>>,
{
    let _application = backend.pin(app).map_err(|_| Status::StorageUnavailable)?;
    let selection = state(backend, app)?;
    reconcile(&selection, app)?;
    let change = selection.begin_change()?;
    // Persist the implicit default before asking for a replacement. Later
    // readback of a change must find an actual record, never infer a fallback.
    match backup_location::load_for_selection(app, &selection) {
        Err(Status::NotFound) => selection.initialize(|| open_reference(app)).map(drop),
        result => result.map(drop),
    }?;
    let reference = if use_default {
        Vec::new()
    } else {
        let Some(selected) = choose().await else {
            return Ok(None);
        };
        selected.into_bytes()
    };
    change.commit(|| {
        let path = root(backend, app, &reference)?;
        // Hold the exact directory through validation, durable selection and
        // read-back confirmation; an outside rename cannot substitute it.
        let _directory = backend.pin(&path).map_err(|_| Status::StorageUnavailable)?;
        backup_location::select(app, &reference, || Ok(()))
    })?;
    snapshot(backend, app).map(Some)
}

#[cfg(any(test, feature = "windows-local-write"))]
pub(crate) fn ensure(
    backend: &impl DestinationBackend,
    app: &Path,
    flow: &crate::safe_save_flow::SaveFlow<'_>,
    limit: usize,
    kind: BackupKind,
    id: RecoveryId,
    encrypted: &[u8],
) -> Result<(), Status> {
    let _application = backend.pin(app).map_err(|_| Status::BackupFailed)?;
    let state = state(backend, app).map_err(|_| Status::BackupFailed)?;
    reconcile(&state, app).map_err(|_| Status::BackupFailed)?;
    let lease = state.lease()?;
    let reference = reference(&state, app)
        .inspect_err(|_| lease.observe(false))
        .map_err(|_| Status::BackupFailed)?;
    let selected = root(backend, app, &reference).map_err(|_| Status::BackupFailed)?;
    let directory = match backend.pin(&selected) {
        Ok(directory) => directory,
        Err(_) => {
            lease.observe(false);
            return Err(Status::BackupFailed);
        }
    };
    let now = backend.now().map_err(|_| Status::BackupFailed)?;
    let check = || {
        lease.check().map_err(|_| StorageError::Unavailable)?;
        backend.check(&directory)?;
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
    let publication = |action: BackupAction<'_>| {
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
    };
    let result = (|| {
        let id = backup_location::vault_id(id);
        let port = backend.borrow(&directory, &id, &check, &publication)?;
        vault_application::backup::workflow::ensure_snapshot(
            port.as_ref(),
            &id,
            limit,
            now,
            kind,
            encrypted,
        )
    })();
    lease.observe(backend.available(&selected));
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
