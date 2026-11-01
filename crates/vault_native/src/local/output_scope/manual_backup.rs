//! Typed manual backup owns the existing SaveAsPlan, never a second save state.
use super::*;
use crate::api::{
    BridgeManualBackupError as Error, BridgeManualBackupOutcome as Outcome,
    BridgeManualBackupReceipt as Receipt, BridgeManualBackupResult as ResultDto,
};

fn error(s: Status) -> Error {
    match s {
        Status::InvalidArgument => Error::InvalidArgument,
        Status::InvalidHandle => Error::InvalidHandle,
        Status::Locked => Error::Locked,
        Status::StaleEpoch => Error::StaleEpoch,
        Status::UnsupportedFormat => Error::UnsupportedFormat,
        Status::Conflict => Error::Conflict,
        Status::NotFound => Error::NotFound,
        Status::ResourceLimit | Status::BufferTooSmall => Error::ResourceLimit,
        Status::StorageUnavailable => Error::StorageUnavailable,
        Status::RecoveryRequired => Error::RecoveryRequired,
        Status::CommitUncertain => Error::CommitUncertain,
        _ => Error::Internal,
    }
}
struct Call<'a> {
    reg: &'a Registration,
    request: Option<u64>,
    revision: u64,
    reconcile: bool,
    thread: std::thread::ThreadId,
    count: AtomicUsize,
    published: AtomicBool,
    result: Mutex<Option<Result<u64, Status>>>,
}
struct ManualLease<'a> {
    base: Lease<'a>,
    published: &'a AtomicBool,
}
struct Marked<'a> {
    action: Action,
    context: *mut c_void,
    published: &'a AtomicBool,
}
unsafe extern "C" fn marked(raw: *mut c_void) -> u32 {
    let p = unsafe { &*raw.cast::<Marked<'_>>() };
    p.published.store(true, Ordering::SeqCst);
    unsafe { (p.action)(p.context) }
}
unsafe extern "C" fn check(raw: *mut c_void) -> u32 {
    let p = unsafe { &*raw.cast::<ManualLease<'_>>() };
    unsafe { lease_check(std::ptr::from_ref(&p.base).cast_mut().cast()) }
}
unsafe extern "C" fn publish(raw: *mut c_void, action: Action, context: *mut c_void) -> u32 {
    let p = unsafe { &*raw.cast::<ManualLease<'_>>() };
    let call = Marked {
        action,
        context,
        published: p.published,
    };
    unsafe {
        lease_publish(
            std::ptr::from_ref(&p.base).cast_mut().cast(),
            marked,
            std::ptr::from_ref(&call).cast_mut().cast(),
        )
    }
}
unsafe extern "C" fn denied(raw: *mut c_void) {
    let p = unsafe { &*raw.cast::<ManualLease<'_>>() };
    unsafe { lease_denied(std::ptr::from_ref(&p.base).cast_mut().cast()) }
}
unsafe extern "C" fn action(raw: *mut c_void, value: KlLocalScope) -> u32 {
    let c = unsafe { &*raw.cast::<Call<'_>>() };
    guard(|| {
        if c.count.fetch_add(1, Ordering::SeqCst) != 0 || c.thread != std::thread::current().id() {
            return Err(Status::InvalidArgument);
        }
        let run = || {
            if validate(c.reg)? != c.revision {
                return Err(Status::Conflict);
            }
            let _ = unsafe { scope(value)? };
            let lease = ManualLease {
                base: Lease {
                    original: value,
                    reg: c.reg,
                },
                published: &c.published,
            };
            let guarded = KlLocalScope {
                descriptor: value.descriptor,
                reserved: 0,
                callbacks: KlLocalCallbacks {
                    context: std::ptr::from_ref(&lease).cast_mut().cast(),
                    check: Some(check),
                    publish: Some(publish),
                    io_denied: Some(denied),
                },
            };
            match c.request {
                None => {
                    let mut request = 0;
                    backup_read::raw_status(unsafe {
                        save_as::kl_manual_backup_prepare(
                            c.reg.owner,
                            KlSessionToken {
                                handle: c.reg.token.handle,
                                epoch: c.reg.token.epoch,
                            },
                            c.revision,
                            guarded,
                            c.reg.name.as_ptr(),
                            c.reg.name.len(),
                            &mut request,
                        )
                    })?;
                    // Store ownership before leaving the platform accessor, including
                    // a lost/failed outer result. Scope retirement cancels it exactly.
                    let mut pending = c.reg.pending_manual.lock().map_err(|_| Status::Internal)?;
                    if !*c.reg.active.lock().map_err(|_| Status::Internal)? || pending.is_some() {
                        let _ = save_as::manual_cancel(c.reg.owner, request);
                        return Err(Status::StaleEpoch);
                    }
                    *c.reg.manual_request.lock().map_err(|_| Status::Internal)? = Some(request);
                    *pending = Some(request);
                    Ok(request)
                }
                Some(request) => {
                    save_as::manual_check(c.reg.owner, request, c.reg.token, c.revision)?;
                    save_as::manual_name_matches(c.reg.owner, request, &c.reg.name)?;
                    let status = unsafe {
                        if c.reconcile {
                            save_as::kl_save_as_reconcile(c.reg.owner, request, guarded)
                        } else {
                            save_as::kl_save_as_create(c.reg.owner, request, guarded)
                        }
                    };
                    backup_read::raw_status(status)?;
                    Ok(request)
                }
            }
        };
        let result = run();
        *c.result.lock().map_err(|_| Status::Internal)? = Some(result);
        result.map(|_| ())
    })
}
fn invoke(
    r: &Registration,
    request: Option<u64>,
    revision: u64,
    reconcile: bool,
) -> Result<u64, Status> {
    let c = Call {
        reg: r,
        request,
        revision,
        reconcile,
        thread: std::thread::current().id(),
        count: AtomicUsize::new(0),
        published: AtomicBool::new(false),
        result: Mutex::new(None),
    };
    let outer = unsafe {
        r.port.0.with_scope.expect("validated provider")(
            r.port.0.context,
            action,
            std::ptr::from_ref(&c).cast_mut().cast(),
        )
    };
    let inner = c.result.lock().map_err(|_| Status::Internal)?.take();
    let tail = backup_read::raw_status(outer).and_then(|()| {
        if c.count.load(Ordering::SeqCst) != 1 {
            return Err(Status::InvalidArgument);
        }
        if validate(r)? != revision {
            return Err(Status::Conflict);
        }
        Ok(())
    });
    // A namespace action may have committed even when its inner/outer return
    // fails. Preserve the plan for explicit same-target reconciliation.
    if request.is_some()
        && c.published.load(Ordering::SeqCst)
        && (inner.as_ref().is_some_and(|v| v.is_err()) || tail.is_err())
    {
        let _ = save_as::kl_save_as_scope_failed(r.owner, request.unwrap_or(0));
        return Err(Status::CommitUncertain);
    }
    match (inner, tail) {
        (Some(Ok(id)), Ok(())) => Ok(id),
        (Some(Ok(id)), Err(e)) => {
            if request.is_some() {
                let _ = save_as::kl_save_as_scope_failed(r.owner, id);
                Err(Status::CommitUncertain)
            } else {
                let _ = save_as::manual_cancel(r.owner, id);
                r.pending_manual
                    .lock()
                    .map_err(|_| Status::Internal)?
                    .take();
                Err(e)
            }
        }
        (Some(Err(e)), Err(_)) if request.is_some() => {
            let _ = save_as::kl_save_as_scope_failed(r.owner, request.unwrap_or(0));
            Err(
                if matches!(e, Status::InvalidArgument | Status::InvalidHandle) {
                    e
                } else {
                    Status::CommitUncertain
                },
            )
        }
        (Some(Err(e)), _) => Err(e),
        (None, Err(e)) => Err(e),
        (None, Ok(())) => Err(Status::InvalidArgument),
    }
}
pub(crate) fn prepare(
    owner: u64,
    session: u64,
    epoch: u64,
    registration: u64,
    revision: u64,
) -> Result<Receipt, Error> {
    (|| {
        let r = get(
            owner,
            registration,
            SessionToken {
                handle: session,
                epoch,
            },
        )?;
        if validate(&r)? != revision {
            return Err(Status::Conflict);
        }
        if r.claimed
            .compare_exchange(false, true, Ordering::SeqCst, Ordering::SeqCst)
            .is_err()
        {
            return Err(Status::StaleEpoch);
        }
        let request = invoke(&r, None, revision, false)?;
        Ok(Receipt {
            host: owner,
            session_handle: session,
            epoch,
            registration,
            request,
            revision,
        })
    })()
    .map_err(error)
}
pub(crate) fn confirm(
    owner: u64,
    session: u64,
    epoch: u64,
    registration: u64,
    request: u64,
    revision: u64,
) -> Result<(), Error> {
    (|| {
        let r = get(
            owner,
            registration,
            SessionToken {
                handle: session,
                epoch,
            },
        )?;
        save_as::manual_check(owner, request, r.token, revision)?;
        let mut pending = r.pending_manual.lock().map_err(|_| Status::Internal)?;
        // Hold the active gate through transfer. Retirement cannot strand an
        // unconfirmed request after this check.
        let active = r.active.lock().map_err(|_| Status::Internal)?;
        if !*active || *pending != Some(request) {
            return Err(Status::StaleEpoch);
        }
        *pending = None;
        Ok(())
    })()
    .map_err(error)
}
pub(crate) fn run(
    owner: u64,
    session: u64,
    epoch: u64,
    request: u64,
    registration: u64,
    revision: u64,
    reconcile: bool,
) -> Result<ResultDto, Error> {
    (|| {
        let token = SessionToken {
            handle: session,
            epoch,
        };
        let r = get(owner, registration, token)?;
        save_as::manual_check(owner, request, token, revision)?;
        save_as::manual_name_matches(owner, request, &r.name)?;
        // Initial confirmed and regranted capabilities may both run this plan;
        // their pinned SaveAsDestination enforces identical directory identity.
        if r.pending_manual
            .lock()
            .map_err(|_| Status::Internal)?
            .is_some()
        {
            return Err(Status::Conflict);
        }
        let mut bound = r.manual_request.lock().map_err(|_| Status::Internal)?;
        match *bound {
            Some(id) if id == request => {}
            Some(_) => return Err(Status::StaleEpoch),
            None => {
                if r.claimed
                    .compare_exchange(false, true, Ordering::SeqCst, Ordering::SeqCst)
                    .is_err()
                {
                    return Err(Status::StaleEpoch);
                }
                *bound = Some(request);
            }
        }
        drop(bound);
        invoke(&r, Some(request), revision, reconcile)?;
        let mut phase = 0;
        backup_read::raw_status(unsafe { save_as::kl_save_as_state(owner, request, &mut phase) })
            .map_err(|_| Status::CommitUncertain)?;
        let outcome = if phase == 4 {
            if save_as::manual_finish(owner, request).is_err() {
                let _ = save_as::kl_save_as_scope_failed(owner, request);
                return Err(Status::CommitUncertain);
            }
            Outcome::Created
        } else if reconcile && phase == 0 {
            Outcome::ReadyToCreate
        } else {
            return Err(Status::CommitUncertain);
        };
        if validate(&r).ok() != Some(revision) {
            let _ = save_as::kl_save_as_scope_failed(owner, request);
            return Err(Status::CommitUncertain);
        }
        Ok(ResultDto {
            host: owner,
            session_handle: session,
            epoch,
            registration,
            request,
            revision,
            outcome,
        })
    })()
    .map_err(error)
}
pub(crate) fn cancel(owner: u64, request: u64) -> Result<(), Error> {
    save_as::manual_cancel(owner, request).map_err(error)
}
