use crate::api::{BridgeVaultCreationError as Error, BridgeVaultCreationReceipt as Receipt};
use crate::{
    Status,
    creation_receipt::{CreationAuthority, creation_error, error, receipt},
    hosts,
};
use std::{
    collections::BTreeMap,
    path::PathBuf,
    sync::{Arc, Mutex},
};
use vault_storage::windows_creation::WindowsNewVaultFile;

struct Destination {
    owner: u64,
    path: PathBuf,
    authority: CreationAuthority,
}

static DESTINATIONS: Mutex<BTreeMap<u64, Arc<Destination>>> = Mutex::new(BTreeMap::new());

pub(crate) fn register(owner: u64, path: PathBuf) -> Result<u64, Status> {
    if !path.is_absolute() {
        return Err(Status::InvalidArgument);
    }
    let mut destinations = DESTINATIONS.lock().map_err(|_| Status::Internal)?;
    if destinations.len() >= 16 || destinations.values().any(|entry| entry.owner == owner) {
        return Err(Status::ResourceLimit);
    }
    let host = hosts().get(owner).map_err(Status::from)?;
    let ticket = Arc::new(host.new_vault_ticket().map_err(Status::from)?);
    let handle = vault_application::allocate_handle().map_err(Status::from)?;
    destinations.insert(
        handle,
        Arc::new(Destination {
            owner,
            path,
            authority: CreationAuthority::new(host, ticket),
        }),
    );
    Ok(handle)
}

fn destination(owner: u64, handle: u64) -> Result<Arc<Destination>, Status> {
    DESTINATIONS
        .lock()
        .map_err(|_| Status::Internal)?
        .get(&handle)
        .filter(|entry| entry.owner == owner)
        .cloned()
        .ok_or(Status::InvalidHandle)
}

pub(crate) fn clear(owner: u64) {
    DESTINATIONS
        .lock()
        .unwrap_or_else(|error| error.into_inner())
        .retain(|_, entry| entry.owner != owner);
}

pub(crate) fn cancel(owner: u64, handle: u64) -> Result<(), Error> {
    let entry = destination(owner, handle).map_err(error)?;
    entry
        .authority
        .host
        .cancel_new_vault(&entry.authority.ticket)
        .map_err(|failure| error(Status::from(failure)))?;
    DESTINATIONS
        .lock()
        .map_err(|_| Error::Internal)?
        .remove(&handle);
    Ok(())
}

pub(crate) fn query(owner: u64, handle: u64) -> Result<Receipt, Error> {
    let entry = destination(owner, handle).map_err(error)?;
    let slot = entry
        .authority
        .plan
        .try_lock()
        .map_err(|_| Error::Conflict)?;
    let plan = slot.as_ref().ok_or(Error::NotFound)?;
    plan.check(&entry.authority.host)
        .map_err(|failure| error(Status::from(failure)))?;
    Ok(receipt(owner, handle, handle, plan))
}

pub(crate) fn prepare(
    owner: u64,
    handle: u64,
    title: &str,
    password: &str,
) -> Result<Receipt, Error> {
    let entry = destination(owner, handle).map_err(error)?;
    entry
        .authority
        .prepare(&vault_kdbx::NewKdbxVault, title, password, || {
            entry
                .authority
                .host
                .check_new_vault_ticket(&entry.authority.ticket)
                .map_err(Status::from)
        })
        .map_err(error)?;
    query(owner, handle)
}

pub(crate) fn run(
    owner: u64,
    request: u64,
    handle: u64,
    reconcile: bool,
) -> Result<Receipt, Error> {
    if request != handle {
        return Err(Error::InvalidHandle);
    }
    let entry = destination(owner, handle).map_err(error)?;
    let mut slot = entry
        .authority
        .plan
        .try_lock()
        .map_err(|_| Error::Conflict)?;
    let plan = slot.as_mut().ok_or(Error::NotFound)?;
    let store = WindowsNewVaultFile {
        destination: &entry.path,
    };
    plan.execute(&entry.authority.host, &store, reconcile)
        .map_err(|failure| error(creation_error(failure)))?;
    Ok(receipt(owner, request, handle, plan))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn registered_destination_runs_shared_creation_and_revokes_on_close() {
        let directory = tempfile::tempdir().unwrap();
        let path = directory.path().join("synthetic.kdbx");
        let owner = crate::api::create_document_host().unwrap();
        let handle = register(owner, path.clone()).unwrap();
        let prepared = prepare(owner, handle, "Synthetic", "fixture-only").unwrap();
        assert!(matches!(
            prepared.phase,
            crate::api::BridgeVaultCreationPhase::ReadyToCreate
        ));
        let created = run(owner, prepared.request, prepared.registration, false).unwrap();
        assert!(matches!(
            created.phase,
            crate::api::BridgeVaultCreationPhase::Created
        ));
        assert!(path.is_file());
        crate::api::close_document_host(owner).unwrap();
        assert!(matches!(query(owner, handle), Err(Error::InvalidHandle)));
    }
}
