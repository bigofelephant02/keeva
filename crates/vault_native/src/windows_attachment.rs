use crate::api::{BridgeAttachmentExportError as Error, BridgeAttachmentExportResult as Receipt};
use crate::{Status, guard, hosts};
use std::{
    collections::BTreeMap,
    path::PathBuf,
    sync::{
        Arc, Mutex,
        atomic::{AtomicBool, Ordering},
    },
};
use vault_application::{SessionToken, attachments::ExportError, storage::StorageError};
use vault_storage::windows_attachment::WindowsAttachmentFile;

struct Lease {
    owner: u64,
    token: SessionToken,
    destination: PathBuf,
    active: Mutex<bool>,
    claimed: AtomicBool,
}

static LEASES: Mutex<BTreeMap<u64, Arc<Lease>>> = Mutex::new(BTreeMap::new());

pub(crate) fn clear(owner: u64) {
    LEASES
        .lock()
        .unwrap_or_else(|error| error.into_inner())
        .retain(|_, lease| {
            if lease.owner != owner {
                return true;
            }
            *lease
                .active
                .lock()
                .unwrap_or_else(|error| error.into_inner()) = false;
            false
        });
}

/// # Safety
/// The host supplies a readable UTF-8 path and an aligned writable output.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_windows_attachment_register(
    owner: u64,
    session: u64,
    epoch: u64,
    path: *const u8,
    length: usize,
    out: *mut u64,
) -> u32 {
    guard(|| {
        if out.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe { out.write(0) };
        let path = unsafe { crate::bytes(path, length, 128 * 1024)? };
        let path = std::str::from_utf8(path).map_err(|_| Status::InvalidArgument)?;
        let destination = PathBuf::from(path);
        if !destination.is_absolute() {
            return Err(Status::InvalidArgument);
        }
        let token = SessionToken {
            handle: session,
            epoch,
        };
        let mut leases = LEASES.lock().map_err(|_| Status::Internal)?;
        hosts()
            .get(owner)
            .map_err(Status::from)?
            .session_revision(token)
            .map_err(Status::from)?;
        if leases.len() >= 16 || leases.values().any(|lease| lease.owner == owner) {
            return Err(Status::ResourceLimit);
        }
        let handle = vault_application::allocate_handle().map_err(Status::from)?;
        leases.insert(
            handle,
            Arc::new(Lease {
                owner,
                token,
                destination,
                active: Mutex::new(true),
                claimed: AtomicBool::new(false),
            }),
        );
        unsafe { out.write(handle) };
        Ok(())
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn kl_windows_attachment_release(owner: u64, registration: u64) -> u32 {
    guard(|| {
        let mut leases = LEASES.lock().map_err(|_| Status::Internal)?;
        let lease = leases
            .get(&registration)
            .filter(|lease| lease.owner == owner)
            .ok_or(Status::InvalidHandle)?;
        *lease.active.lock().map_err(|_| Status::Internal)? = false;
        leases.remove(&registration);
        Ok(())
    })
}

pub(crate) fn export(
    owner: u64,
    session: u64,
    epoch: u64,
    registration: u64,
    id: &str,
    name: &str,
    revision: u64,
) -> Result<Receipt, Error> {
    let token = SessionToken {
        handle: session,
        epoch,
    };
    let lease = LEASES
        .lock()
        .map_err(|_| Error::Internal)?
        .get(&registration)
        .filter(|lease| lease.owner == owner && lease.token == token)
        .cloned()
        .ok_or(Error::InvalidHandle)?;
    let host = hosts().get(owner).map_err(|_| Error::InvalidHandle)?;
    if lease.claimed.swap(true, Ordering::AcqRel) {
        return Err(Error::StaleEpoch);
    }
    host.export_attachment(
        token,
        id,
        name,
        revision,
        &WindowsAttachmentFile {
            destination: &lease.destination,
            active: &lease.active,
        },
    )
    .map_err(|error| match error {
        ExportError::Core(error) => match Status::from(error) {
            Status::InvalidArgument => Error::InvalidArgument,
            Status::InvalidHandle => Error::InvalidHandle,
            Status::Locked => Error::Locked,
            Status::StaleEpoch => Error::StaleEpoch,
            Status::Conflict => Error::Conflict,
            Status::NotFound => Error::NotFound,
            Status::ResourceLimit => Error::ResourceLimit,
            _ => Error::Internal,
        },
        ExportError::Storage(error) => match error {
            StorageError::InvalidLocator => Error::InvalidArgument,
            StorageError::Conflict => Error::Conflict,
            StorageError::ResourceLimit => Error::ResourceLimit,
            StorageError::CommitUncertain => Error::CommitUncertain,
            _ => Error::StorageUnavailable,
        },
    })?;
    let active = *lease.active.lock().map_err(|_| Error::CommitUncertain)?;
    if !active || host.session_revision(token).ok() != Some(revision) {
        return Err(Error::CommitUncertain);
    }
    Ok(Receipt {
        host: owner,
        session_handle: session,
        epoch,
        registration,
        revision,
    })
}
