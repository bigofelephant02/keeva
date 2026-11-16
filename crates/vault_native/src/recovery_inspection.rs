use crate::{Status, api::BridgeRecoveryDisposition as Disposition};
use vault_application::{
    save::{RecoveryBlob, RecoveryDisposition, RecoveryId},
    storage::StorageError,
};

pub(crate) fn storage_status(error: StorageError) -> Status {
    match error {
        StorageError::Conflict => Status::Conflict,
        StorageError::ExternalModification => Status::ExternalModification,
        StorageError::ResourceLimit => Status::ResourceLimit,
        StorageError::NotFound => Status::NotFound,
        StorageError::InvalidLocator => Status::InvalidArgument,
        StorageError::RecoveryRequired => Status::RecoveryRequired,

        StorageError::CommitUncertain => Status::CommitUncertain,
        _ => Status::StorageUnavailable,
    }
}

pub(crate) fn inspect(
    record: Result<RecoveryBlob, StorageError>,
    id: RecoveryId,
    observed: &[u8],
) -> Result<(Disposition, Option<RecoveryBlob>), Status> {
    let blob = match record {
        Ok(blob) => blob,
        Err(StorageError::NotFound) => return Ok((Disposition::None, None)),
        Err(error) => return Err(storage_status(error)),
    };
    if blob.source() != id {
        return Err(Status::RecoveryRequired);
    }
    let disposition = match blob.disposition(id, observed) {
        Ok(RecoveryDisposition::Unsaved) => Disposition::Unsaved,
        Ok(RecoveryDisposition::AlreadySaved) => Disposition::AlreadySaved,
        Err(StorageError::Conflict) => Disposition::Conflict,
        Err(error) => return Err(storage_status(error)),
    };
    Ok((disposition, Some(blob)))
}
