use crate::{
    Status,
    api::{
        BridgeRecoveryDisposition as Disposition, BridgeRecoveryState,
        BridgeRecoveryStateError as Error,
    },
    recovery_directory::ScopedSourceIdentity,
};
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
    check_original: impl FnOnce() -> Result<(), Status>,
) -> Result<(Disposition, Option<RecoveryBlob>), Status> {
    let blob = match record {
        Ok(blob) => blob,
        Err(StorageError::NotFound) => return Ok((Disposition::None, None)),
        Err(error) => return Err(storage_status(error)),
    };
    check_original()?;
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

pub(crate) fn query(
    host: &vault_application::CoreHost,
    scope: ScopedSourceIdentity,
    check_scope: impl Fn() -> Result<(), Status>,
    inspect: impl FnOnce(&[u8]) -> Result<Disposition, Status>,
) -> Result<BridgeRecoveryState, Error> {
    let read = || {
        check_scope()?;
        let observed =
            host.with_source_snapshot(scope.source, scope.epoch, scope.generation, inspect)?;
        check_scope()?;
        Ok(BridgeRecoveryState {
            host: scope.owner,
            source: scope.source,
            registration: scope.registration,
            source_epoch: scope.epoch,
            disposition: observed?,
        })
    };
    read().map_err(query_error)
}

pub(crate) fn query_error(error: Status) -> Error {
    match error {
        Status::InvalidArgument => Error::InvalidArgument,
        Status::InvalidHandle => Error::InvalidHandle,
        Status::Locked => Error::Locked,
        Status::StaleEpoch => Error::StaleEpoch,
        Status::Conflict | Status::ExternalModification => Error::Conflict,
        Status::NotFound => Error::NotFound,
        Status::ResourceLimit | Status::BufferTooSmall => Error::ResourceLimit,
        Status::StorageUnavailable => Error::StorageUnavailable,
        Status::RecoveryRequired => Error::RecoveryRequired,
        _ => Error::Internal,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::Cell;

    #[test]
    fn inspection_does_not_publish_a_reply_from_a_withdrawn_scope() {
        let host = vault_application::CoreHost::default();
        let source = host.source_create().unwrap();
        let read = host.source_read_begin(source).unwrap();
        host.source_read_publish(read, b"synthetic snapshot")
            .unwrap();
        let state = host.host_snapshot().unwrap();
        let scope = ScopedSourceIdentity {
            owner: 1,
            source,
            registration: 2,
            epoch: state.sources[0].epoch,
            generation: state.generation,
        };
        let active = Cell::new(true);
        let result = query(
            &host,
            scope,
            || {
                if active.get() {
                    Ok(())
                } else {
                    Err(Status::StaleEpoch)
                }
            },
            |observed| {
                assert_eq!(observed, b"synthetic snapshot");
                active.set(false);
                Ok(Disposition::AlreadySaved)
            },
        );
        assert!(matches!(result, Err(Error::StaleEpoch)));
    }
}
