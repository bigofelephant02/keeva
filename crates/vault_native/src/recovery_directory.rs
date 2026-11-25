//! Lifetime and outcome of one borrowed recovery directory. The OS supplies a
//! registration. Only Core can attest to its source generation and any deletion.
use crate::{api::*, typed_unlock::SourceFence};
use BridgeRecoveryDirectoryError as Error;
use BridgeRecoveryDirectoryTask as Task;
use std::future::Future;

#[cfg(all(target_os = "macos", feature = "local-product"))]
pub(crate) struct ScopedSourceIdentity {
    pub owner: u64,
    pub source: u64,
    pub registration: u64,
    pub epoch: u64,
    pub generation: u64,
}

impl From<BridgeRecoveryCleanupError> for Error {
    fn from(error: BridgeRecoveryCleanupError) -> Self {
        use BridgeRecoveryCleanupError as Cleanup;
        match error {
            Cleanup::InvalidArgument => Self::InvalidScope,
            Cleanup::InvalidHandle | Cleanup::Locked | Cleanup::StaleEpoch => Self::Stale,
            Cleanup::Conflict => Self::Conflict,
            Cleanup::NotFound => Self::NotFound,
            Cleanup::ResourceLimit => Self::ResourceLimit,
            Cleanup::StorageUnavailable => Self::StorageUnavailable,
            Cleanup::RecoveryRequired => Self::RecoveryRequired,
            Cleanup::Internal | Cleanup::CommitUncertain => Self::Uncertain,
        }
    }
}

impl Task {
    fn lost_result(self) -> Error {
        match self {
            Self::Inspect => Error::Stale,
            Self::Cleanup | Self::RetireForUnlock => Error::Uncertain,
        }
    }

    fn invalid_scope(self) -> Error {
        match self {
            Self::Inspect => Error::Unavailable,
            _ => Error::InvalidScope,
        }
    }

    fn borrow_error(self, reply: &BridgeRecoveryDirectoryBorrow) -> Error {
        match self {
            _ if reply.error.as_deref() == Some("core_4") => Error::Stale,
            Self::Inspect if !reply.can_reselect => Error::Unavailable,
            _ => Error::BorrowFailed,
        }
    }
}

fn dispatch(
    task: Task,
    grant: &BridgeRecoveryDirectoryGrant,
    fence: &mut SourceFence,
) -> Result<Option<BridgeRecoveryDisposition>, Error> {
    let (host, source, registration) = (grant.host, grant.source, grant.registration);
    let (identity, disposition) = match task {
        Task::Inspect => {
            let receipt =
                query_recovery_state(host, source, registration).map_err(|e| match e {
                    BridgeRecoveryStateError::InvalidHandle
                    | BridgeRecoveryStateError::Locked
                    | BridgeRecoveryStateError::StaleEpoch => Error::Stale,
                    _ => Error::Unavailable,
                })?;
            (
                (
                    receipt.host,
                    receipt.source,
                    receipt.registration,
                    receipt.source_epoch,
                ),
                Some(receipt.disposition),
            )
        }
        _ => {
            let receipt = cleanup_saved_recovery(host, source, registration)?;
            (
                (
                    receipt.host,
                    receipt.source,
                    receipt.registration,
                    receipt.source_epoch,
                ),
                None,
            )
        }
    };
    // Successful recovery retirement advances the exact source epoch once.
    // The receipt must prove that transition before we move the owned fence.
    let expected = match task {
        Task::Inspect => fence.epoch,
        _ => fence.epoch.checked_add(1).ok_or(Error::Uncertain)?,
    };
    if identity != (host, source, registration, expected) {
        return Err(if task == Task::Inspect {
            Error::Unavailable
        } else {
            Error::Uncertain
        });
    }
    fence.epoch = expected;
    Ok(disposition)
}

pub(crate) async fn run<B, BF, R, RF, C, CF, S, SF>(
    task: Task,
    selection: Option<String>,
    needs_refresh: bool,
    refresh: S,
    borrow: B,
    release: R,
    current: C,
) -> Result<Option<BridgeRecoveryDisposition>, Error>
where
    S: FnOnce(String) -> SF,
    SF: Future<Output = BridgeRecoveryDirectoryBorrow>,
    B: FnOnce(String) -> BF,
    BF: Future<Output = BridgeRecoveryDirectoryBorrow>,
    R: FnOnce() -> RF,
    RF: Future<Output = bool>,
    C: Fn() -> CF,
    CF: Future<Output = bool>,
{
    let selection = selection
        .filter(|value| !value.is_empty())
        .ok_or(Error::Stale)?;
    if !current().await {
        return Err(Error::Stale);
    }
    if task == Task::Inspect && needs_refresh {
        let snapshot = refresh(selection.clone()).await;
        if !current().await {
            return Err(Error::Stale);
        }
        if snapshot.error.is_some() {
            return Err(task.borrow_error(&snapshot));
        }
    }
    let reply = borrow(selection.clone()).await;
    let result = if let Some(grant) = &reply.grant {
        let mut fence = None;
        let mut dispatched = false;
        let result = if !current().await {
            Err(Error::Stale)
        } else if reply.error.is_some() {
            Err(task.borrow_error(&reply))
        } else if [grant.host, grant.source, grant.registration]
            .iter()
            .any(|id| *id == 0 || *id > i64::MAX as u64)
        {
            Err(task.invalid_scope())
        } else if grant.selection.as_deref() != Some(selection.as_str()) {
            Err(Error::Stale)
        } else {
            match SourceFence::capture(grant.host, grant.source) {
                Ok(mut source) => {
                    let result = dispatch(task, grant, &mut source);
                    dispatched = true;
                    fence = Some(source);
                    result
                }
                Err(_) => Err(Error::Stale),
            }
        };
        let released = release().await;
        // A failed cleanup can also cancel its reservation and advance the
        // epoch. Its typed failure is authoritative. Only a successful result
        // can authorize a continuation after the grant has been returned.
        let live = current().await
            && (result.is_err() || fence.as_ref().is_none_or(|f| f.check(None).is_ok()));
        if !released && task != Task::Inspect {
            Err(Error::Uncertain)
        } else if !live {
            Err(if dispatched {
                task.lost_result()
            } else {
                Error::Stale
            })
        } else if !released {
            Err(Error::Unavailable)
        } else {
            result
        }
    } else if !current().await {
        Err(Error::Stale)
    } else {
        Err(task.borrow_error(&reply))
    };
    match (task, result) {
        (_, Err(Error::Uncertain)) => Err(Error::Uncertain),
        (Task::RetireForUnlock, Err(_)) if !current().await => Err(Error::Stale),
        (Task::RetireForUnlock, Err(Error::Stale)) => Err(Error::Stale),
        (Task::RetireForUnlock, Err(_)) => Err(Error::UnlockUnavailable),
        (_, result) => result,
    }
}
