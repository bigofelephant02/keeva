//! Shared retirement reservation and outcome for scoped filesystem transports.
pub(crate) use crate::recovery_directory::ScopedSourceIdentity as Scope;
use crate::{
    Status,
    api::{BridgeRecoveryCleanupError as Error, BridgeRecoveryCleanupResult},
};
use std::sync::atomic::{AtomicBool, Ordering};
use vault_application::{CoreHost, recovery_retirement::RecoveryRetirementTicket};

struct Reservation<'a> {
    host: &'a CoreHost,
    ticket: Option<RecoveryRetirementTicket>,
}

impl Drop for Reservation<'_> {
    fn drop(&mut self) {
        if let Some(ticket) = self.ticket.take() {
            let _ = self.host.finish_recovery_retirement(ticket);
        }
    }
}

#[derive(Default)]
pub(crate) struct Effects(AtomicBool);

impl Effects {
    pub(crate) fn record(&self) {
        self.0.store(true, Ordering::SeqCst);
    }
}

pub(crate) fn run(
    host: &CoreHost,
    scope: Scope,
    retire: impl FnOnce(RecoveryRetirementTicket, &Effects) -> Result<(), Status>,
) -> Result<BridgeRecoveryCleanupResult, Status> {
    let ticket = host.prepare_recovery_retirement(scope.source, scope.epoch, scope.generation)?;
    let mut reservation = Reservation {
        host,
        ticket: Some(ticket),
    };
    let effects = Effects::default();
    if let Err(error) = retire(ticket, &effects) {
        return Err(if effects.0.load(Ordering::SeqCst) {
            Status::CommitUncertain
        } else {
            error
        });
    }
    let source_epoch = host
        .finish_recovery_retirement(ticket)
        .map_err(|_| Status::CommitUncertain)?;
    reservation.ticket = None;
    Ok(BridgeRecoveryCleanupResult {
        host: scope.owner,
        source: scope.source,
        registration: scope.registration,
        source_epoch,
    })
}

pub(crate) fn cleanup_error(error: Status) -> Error {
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
        Status::CommitUncertain => Error::CommitUncertain,
        _ => Error::Internal,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn failed_retirement_advances_the_epoch_and_preserves_uncertainty_after_an_effect() {
        for published in [false, true] {
            let host = CoreHost::default();
            let source = host.source_create().unwrap();
            let read = host.source_read_begin(source).unwrap();
            host.source_read_publish(read, b"synthetic").unwrap();
            let state = host.host_snapshot().unwrap();
            let epoch = state.sources[0].epoch;
            let outcome = run(
                &host,
                Scope {
                    owner: 1,
                    source,
                    registration: 1,
                    epoch,
                    generation: state.generation,
                },
                |_, effects| {
                    if published {
                        effects.record();
                    }
                    Err(Status::StorageUnavailable)
                },
            );
            let expected = if published {
                Status::CommitUncertain
            } else {
                Status::StorageUnavailable
            };
            assert!(matches!(outcome, Err(error) if error == expected));
            let refreshed = host.host_snapshot().unwrap();
            assert!(refreshed.sources[0].epoch > epoch);
        }
    }
}
