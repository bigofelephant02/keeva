//! Already-saved draft retirement through the existing owned two-scope port.
use super::*;
use crate::api::{BridgeRecoveryCleanupError, BridgeRecoveryCleanupResult};
use vault_application::recovery_retirement::RecoveryRetirementTicket;
struct Reservation {
    host: Arc<CoreHost>,
    ticket: Option<RecoveryRetirementTicket>,
}
impl Drop for Reservation {
    fn drop(&mut self) {
        if let Some(ticket) = self.ticket.take() {
            let _ = self.host.finish_recovery_retirement(ticket);
        }
    }
}
struct Call<'a> {
    reg: &'a Registration,
    ticket: RecoveryRetirementTicket,
    thread: std::thread::ThreadId,
    count: AtomicUsize,
    published: AtomicBool,
    result: Mutex<Option<Result<(), Status>>>,
}
fn check(call: &Call<'_>) -> Result<(), Status> {
    if !call.reg.active.load(Ordering::SeqCst) {
        return Err(Status::StaleEpoch);
    }
    if !Arc::ptr_eq(
        &hosts().get(call.reg.owner).map_err(Status::from)?,
        &call.reg.host,
    ) {
        return Err(Status::InvalidHandle);
    }
    call.reg
        .host
        .check_recovery_retirement(call.ticket)
        .map_err(Status::from)
}
struct Scoped<'a> {
    original: KlLocalScope,
    call: &'a Call<'a>,
}
unsafe extern "C" fn check_scope(raw: *mut c_void) -> u32 {
    guard(|| {
        let p = unsafe { &*raw.cast::<Scoped<'_>>() };
        check(p.call)?;
        backup_read::raw_status(unsafe {
            p.original.callbacks.check.ok_or(Status::InvalidArgument)?(p.original.callbacks.context)
        })
    })
}
unsafe extern "C" fn publish_scope(raw: *mut c_void, action: Action, context: *mut c_void) -> u32 {
    guard(|| {
        let p = unsafe { &*raw.cast::<Scoped<'_>>() };
        if !p.call.reg.active.load(Ordering::SeqCst) {
            return Err(Status::StaleEpoch);
        }
        let code = p
            .call
            .reg
            .host
            .publish_recovery_retirement(p.call.ticket, || {
                if !p.call.reg.active.load(Ordering::SeqCst) {
                    return Status::StaleEpoch as u32;
                }
                p.call.published.store(true, Ordering::SeqCst);
                unsafe {
                    p.original.callbacks.publish.expect("validated scope")(
                        p.original.callbacks.context,
                        action,
                        context,
                    )
                }
            })
            .map_err(Status::from)?;
        backup_read::raw_status(code)
    })
}
unsafe extern "C" fn denied_scope(raw: *mut c_void) {
    let p = unsafe { &*raw.cast::<Scoped<'_>>() };
    if let Some(callback) = p.original.callbacks.io_denied {
        unsafe { callback(p.original.callbacks.context) }
    }
}
impl Scoped<'_> {
    fn borrowed(&self) -> KlLocalScope {
        KlLocalScope {
            descriptor: self.original.descriptor,
            reserved: 0,
            callbacks: KlLocalCallbacks {
                context: std::ptr::from_ref(self).cast_mut().cast(),
                check: Some(check_scope),
                publish: Some(publish_scope),
                io_denied: Some(denied_scope),
            },
        }
    }
}
fn run(call: &Call<'_>, vault: KlLocalScope, recovery: KlLocalScope) -> Result<(), Status> {
    check(call)?;
    let _ = unsafe { scope(vault)? };
    let _ = unsafe { scope(recovery)? };
    let v = Scoped {
        original: vault,
        call,
    };
    let r = Scoped {
        original: recovery,
        call,
    };
    let (fd, fence) = unsafe { scope(v.borrowed())? };
    let file = AuthorizedFileState::new(fd, &call.reg.name, &fence).map_err(storage)?;
    let provider = file.bind(fd, &fence).map_err(storage)?;
    let before = provider
        .read_snapshot(&call.reg.name)
        .map_err(|e| fence.error(storage(e)))?;
    call.reg
        .host
        .check_recovery_retirement_original(call.ticket, &before.bytes)
        .map_err(Status::from)?;
    let (rfd, rfence) = unsafe { scope(r.borrowed())? };
    let id = RecoveryId::new(call.reg.id).map_err(Status::from)?;
    let recovery = RecoveryFileState::new(rfd, id, &rfence).map_err(storage)?;
    let store = recovery.bind(rfd, &rfence).map_err(storage)?;
    let fingerprint = match store.read() {
        Ok(blob) => {
            if blob.disposition(id, &before.bytes).map_err(storage)?
                != RecoveryDisposition::AlreadySaved
            {
                return Err(Status::Conflict);
            }
            Some(blob.fingerprint())
        }
        Err(StorageError::NotFound) => None,
        Err(e) => return Err(rfence.error(storage(e))),
    };
    provider
        .recover(&call.reg.name)
        .map_err(|e| fence.error(storage(e)))?;
    if provider
        .read_snapshot(&call.reg.name)
        .map_err(|e| fence.error(storage(e)))?
        .bytes
        != before.bytes
    {
        return Err(Status::Conflict);
    }
    if fingerprint.is_none() && !matches!(store.read(), Err(StorageError::NotFound)) {
        return Err(Status::Conflict);
    }
    if let Some(fingerprint) = fingerprint {
        store
            .retire(fingerprint)
            .map_err(|e| rfence.error(storage(e)))?;
    }
    if provider
        .read_snapshot(&call.reg.name)
        .map_err(|e| fence.error(storage(e)))?
        .bytes
        != before.bytes
    {
        return Err(Status::Conflict);
    }
    check(call)
}
unsafe extern "C" fn action(raw: *mut c_void, vault: KlLocalScope, recovery: KlLocalScope) -> u32 {
    let call = unsafe { &*raw.cast::<Call<'_>>() };
    guard(|| {
        if call.count.fetch_add(1, Ordering::SeqCst) != 0
            || call.thread != std::thread::current().id()
        {
            return Err(Status::InvalidArgument);
        }
        *call.result.lock().map_err(|_| Status::Internal)? = Some(Err(Status::CommitUncertain));
        let result = run(call, vault, recovery);
        *call.result.lock().map_err(|_| Status::Internal)? = Some(result);
        result
    })
}
pub(crate) fn cleanup(
    owner: u64,
    source: u64,
    registration: u64,
) -> Result<BridgeRecoveryCleanupResult, BridgeRecoveryCleanupError> {
    let operation = || {
        let reg = get(owner, registration)?;
        if reg.source != source {
            return Err(Status::InvalidHandle);
        }
        let _serial = reg.operation.try_lock().map_err(|_| Status::Conflict)?;
        let ticket = reg
            .host
            .prepare_recovery_retirement(source, reg.source_epoch, reg.generation)
            .map_err(Status::from)?;
        let mut reservation = Reservation {
            host: reg.host.clone(),
            ticket: Some(ticket),
        };
        let call = Call {
            reg: &reg,
            ticket,
            thread: std::thread::current().id(),
            count: AtomicUsize::new(0),
            published: AtomicBool::new(false),
            result: Mutex::new(None),
        };
        let outer = unsafe {
            reg.port.0.with_scopes.expect("validated provider")(
                reg.port.0.context,
                action,
                std::ptr::from_ref(&call).cast_mut().cast(),
            )
        };
        let result = call.result.lock().map_err(|_| Status::Internal)?.take();
        let tail = check(&call)
            .and_then(|()| backup_read::raw_status(outer))
            .and_then(|()| {
                if call.count.load(Ordering::SeqCst) == 1 {
                    Ok(())
                } else {
                    Err(Status::InvalidArgument)
                }
            });
        let outcome = match result {
            Some(Ok(())) => tail.map_err(|_| Status::CommitUncertain),
            Some(Err(e)) => Err(e),
            None => tail.and(Err(Status::InvalidArgument)),
        };
        if let Err(e) = outcome {
            return Err(if call.published.load(Ordering::SeqCst) {
                Status::CommitUncertain
            } else {
                e
            });
        }
        let epoch = reg
            .host
            .finish_recovery_retirement(ticket)
            .map_err(|_| Status::CommitUncertain)?;
        reservation.ticket = None;
        Ok(BridgeRecoveryCleanupResult {
            host: owner,
            source,
            registration,
            source_epoch: epoch,
        })
    };
    operation().map_err(|e| match e {
        Status::InvalidArgument => BridgeRecoveryCleanupError::InvalidArgument,
        Status::InvalidHandle => BridgeRecoveryCleanupError::InvalidHandle,
        Status::Locked => BridgeRecoveryCleanupError::Locked,
        Status::StaleEpoch => BridgeRecoveryCleanupError::StaleEpoch,
        Status::Conflict => BridgeRecoveryCleanupError::Conflict,
        Status::NotFound => BridgeRecoveryCleanupError::NotFound,
        Status::ResourceLimit | Status::BufferTooSmall => BridgeRecoveryCleanupError::ResourceLimit,
        Status::StorageUnavailable => BridgeRecoveryCleanupError::StorageUnavailable,
        Status::RecoveryRequired => BridgeRecoveryCleanupError::RecoveryRequired,
        Status::CommitUncertain => BridgeRecoveryCleanupError::CommitUncertain,
        _ => BridgeRecoveryCleanupError::Internal,
    })
}
