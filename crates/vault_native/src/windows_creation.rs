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

/// # Safety
/// The host supplies a readable UTF-8 path and an aligned writable output.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_windows_creation_register(
    owner: u64,
    path: *const u8,
    length: usize,
    output: *mut u64,
) -> u32 {
    crate::guard(|| {
        if output.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe { output.write(0) };
        let path = unsafe { crate::bytes(path, length, 128 * 1024)? };
        let path = std::str::from_utf8(path).map_err(|_| Status::InvalidArgument)?;
        let handle = register(owner, PathBuf::from(path))?;
        unsafe { output.write(handle) };
        Ok(())
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn kl_windows_creation_release(owner: u64, registration: u64) -> u32 {
    crate::guard(|| cancel_destination(owner, registration))
}

/// # Safety
/// The output points to one writable byte.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_windows_creation_verify(
    owner: u64,
    request: u64,
    registration: u64,
    output: *mut u8,
) -> u32 {
    use vault_application::creation::NewVaultPhase;
    crate::guard(|| {
        if output.is_null() || request != registration {
            return Err(Status::InvalidArgument);
        }
        unsafe { output.write(0) };
        let entry = destination(owner, registration)?;
        let mut slot = entry
            .authority
            .plan
            .try_lock()
            .map_err(|_| Status::Conflict)?;
        let plan = slot.as_mut().ok_or(Status::NotFound)?;
        if plan.phase() != NewVaultPhase::Created {
            return Err(Status::Conflict);
        }
        let store = WindowsNewVaultFile {
            destination: &entry.path,
        };
        if plan
            .execute(&entry.authority.host, &store, true)
            .map_err(creation_error)?
            != NewVaultPhase::Created
        {
            return Err(Status::NotFound);
        }
        unsafe { output.write(1) };
        Ok(())
    })
}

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
    cancel_destination(owner, handle).map_err(error)
}

fn cancel_destination(owner: u64, handle: u64) -> Result<(), Status> {
    let entry = destination(owner, handle)?;
    entry
        .authority
        .host
        .cancel_new_vault(&entry.authority.ticket)
        .map_err(Status::from)?;
    DESTINATIONS
        .lock()
        .map_err(|_| Status::Internal)?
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
        let original = std::fs::read(&path).unwrap();
        assert_eq!(
            kl_windows_creation_release(owner, handle),
            Status::Ok as u32
        );
        let occupied = register(owner, path.clone()).unwrap();
        let prepared =
            prepare(owner, occupied, "Synthetic different vault", "fixture-only").unwrap();
        assert!(matches!(
            run(owner, prepared.request, prepared.registration, false),
            Err(Error::Conflict)
        ));
        assert_eq!(std::fs::read(&path).unwrap(), original);
        crate::api::lock_vault_sessions(owner).unwrap();
        assert!(matches!(query(owner, occupied), Err(Error::InvalidHandle)));
        let next = register(owner, directory.path().join("next.kdbx")).unwrap();
        crate::api::close_document_host(owner).unwrap();
        assert!(matches!(query(owner, next), Err(Error::InvalidHandle)));
    }
}
