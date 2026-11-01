//! Typed manual backup owns the existing SaveAsPlan, never a second save state.
use super::*;
use crate::api::{
    BridgeManualBackupError as Error, BridgeManualBackupOutcome as Outcome,
    BridgeManualBackupReceipt as Receipt, BridgeManualBackupResult as ResultDto,
};

#[derive(Clone, Copy, PartialEq, Eq)]
pub(super) enum Purpose {
    ManualBackup,
    SessionCopy,
    RecoveryCopy,
}
impl Purpose {
    fn check(
        self,
        owner: u64,
        request: u64,
        token: SessionToken,
        revision: u64,
    ) -> Result<(), Status> {
        match self {
            Self::ManualBackup => save_as::manual_check(owner, request, token, revision),
            Self::SessionCopy => save_as::session_copy_check(owner, request, token, revision),
            Self::RecoveryCopy => Err(Status::InvalidArgument),
        }
    }
    fn check_registration(
        self,
        r: &Registration,
        request: u64,
        revision: u64,
    ) -> Result<(), Status> {
        if self == Self::RecoveryCopy {
            let (source, bound) = r.recovery.ok_or(Status::InvalidArgument)?;
            if bound != request
                || save_as::recovery_copy_execution_check(r.owner, request, source)? != revision
            {
                return Err(Status::Conflict);
            }
            Ok(())
        } else {
            self.check(
                r.owner,
                request,
                r.token.ok_or(Status::InvalidArgument)?,
                revision,
            )
        }
    }
    fn name_matches(self, owner: u64, request: u64, name: &str) -> Result<(), Status> {
        match self {
            Self::ManualBackup => save_as::manual_name_matches(owner, request, name),
            Self::SessionCopy => save_as::session_copy_name_matches(owner, request, name),
            Self::RecoveryCopy => Ok(()),
        }
    }
    pub(super) fn cancel(self, owner: u64, request: u64) -> Result<(), Status> {
        match self {
            Self::ManualBackup => save_as::manual_cancel(owner, request),
            Self::SessionCopy => save_as::session_copy_cancel(owner, request),
            Self::RecoveryCopy => save_as::recovery_copy_cancel(owner, request),
        }
    }
}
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
    purpose: Purpose,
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
                        (match c.purpose {
                            Purpose::ManualBackup => save_as::kl_manual_backup_prepare,
                            Purpose::SessionCopy => save_as::kl_save_as_prepare,
                            Purpose::RecoveryCopy => return Err(Status::InvalidArgument),
                        })(
                            c.reg.owner,
                            KlSessionToken {
                                handle: c.reg.token.ok_or(Status::InvalidArgument)?.handle,
                                epoch: c.reg.token.ok_or(Status::InvalidArgument)?.epoch,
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
                        let _ = c.purpose.cancel(c.reg.owner, request);
                        return Err(Status::StaleEpoch);
                    }
                    *c.reg.manual_request.lock().map_err(|_| Status::Internal)? = Some(request);
                    *pending = Some((c.purpose, request));
                    Ok(request)
                }
                Some(request) => {
                    c.purpose.check_registration(c.reg, request, c.revision)?;
                    if c.purpose == Purpose::RecoveryCopy {
                        let (source, _) = c.reg.recovery.ok_or(Status::InvalidArgument)?;
                        save_as::recovery_copy_destination(
                            c.reg.owner,
                            request,
                            source,
                            c.revision,
                            guarded,
                            &c.reg.name,
                        )?;
                    }
                    c.purpose.name_matches(c.reg.owner, request, &c.reg.name)?;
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
    purpose: Purpose,
    r: &Registration,
    request: Option<u64>,
    revision: u64,
    reconcile: bool,
) -> Result<u64, Status> {
    let c = Call {
        purpose,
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
                let _ = purpose.cancel(r.owner, id);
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
fn prepare_for(
    purpose: Purpose,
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
        let request = invoke(purpose, &r, None, revision, false)?;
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
fn confirm_for(
    purpose: Purpose,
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
        purpose.check_registration(&r, request, revision)?;
        let mut pending = r.pending_manual.lock().map_err(|_| Status::Internal)?;
        // Hold the active gate through transfer. Retirement cannot strand an
        // unconfirmed request after this check.
        let active = r.active.lock().map_err(|_| Status::Internal)?;
        if !*active || *pending != Some((purpose, request)) {
            return Err(Status::StaleEpoch);
        }
        *pending = None;
        Ok(())
    })()
    .map_err(error)
}
#[allow(clippy::too_many_arguments)]
fn run_for(
    purpose: Purpose,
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
        let outcome = run_registered(purpose, &r, request, revision, reconcile)?;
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
fn run_registered(
    purpose: Purpose,
    r: &Registration,
    request: u64,
    revision: u64,
    reconcile: bool,
) -> Result<Outcome, Status> {
    let owner = r.owner;
    purpose.check_registration(r, request, revision)?;
    purpose.name_matches(owner, request, &r.name)?;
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
    if reconcile {
        save_as::copy_reconcile_after_lost_receipt(owner, request)?;
    }
    invoke(purpose, r, Some(request), revision, reconcile)?;
    let mut phase = 0;
    backup_read::raw_status(unsafe { save_as::kl_save_as_state(owner, request, &mut phase) })
        .map_err(|_| Status::CommitUncertain)?;
    let outcome = if phase == 4 {
        if purpose == Purpose::ManualBackup && save_as::manual_finish(owner, request).is_err() {
            let _ = save_as::kl_save_as_scope_failed(owner, request);
            return Err(Status::CommitUncertain);
        }
        Outcome::Created
    } else if reconcile && phase == 0 {
        Outcome::ReadyToCreate
    } else {
        return Err(Status::CommitUncertain);
    };
    if validate(r).ok() != Some(revision) {
        let _ = save_as::kl_save_as_scope_failed(owner, request);
        return Err(Status::CommitUncertain);
    }
    Ok(outcome)
}
pub(crate) fn cancel(owner: u64, request: u64) -> Result<(), Error> {
    Purpose::ManualBackup.cancel(owner, request).map_err(error)
}

pub(crate) fn prepare(
    owner: u64,
    session: u64,
    epoch: u64,
    registration: u64,
    revision: u64,
) -> Result<Receipt, Error> {
    prepare_for(
        Purpose::ManualBackup,
        owner,
        session,
        epoch,
        registration,
        revision,
    )
}
pub(crate) fn confirm(
    owner: u64,
    session: u64,
    epoch: u64,
    registration: u64,
    request: u64,
    revision: u64,
) -> Result<(), Error> {
    confirm_for(
        Purpose::ManualBackup,
        owner,
        session,
        epoch,
        registration,
        request,
        revision,
    )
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
    run_for(
        Purpose::ManualBackup,
        owner,
        session,
        epoch,
        request,
        registration,
        revision,
        reconcile,
    )
}

fn session_error(e: Error) -> crate::api::BridgeSessionCopyError {
    match e {
        Error::InvalidArgument => crate::api::BridgeSessionCopyError::InvalidArgument,
        Error::InvalidHandle => crate::api::BridgeSessionCopyError::InvalidHandle,
        Error::Locked => crate::api::BridgeSessionCopyError::Locked,
        Error::StaleEpoch => crate::api::BridgeSessionCopyError::StaleEpoch,
        Error::UnsupportedFormat => crate::api::BridgeSessionCopyError::UnsupportedFormat,
        Error::Conflict => crate::api::BridgeSessionCopyError::Conflict,
        Error::NotFound => crate::api::BridgeSessionCopyError::NotFound,
        Error::ResourceLimit => crate::api::BridgeSessionCopyError::ResourceLimit,
        Error::StorageUnavailable => crate::api::BridgeSessionCopyError::StorageUnavailable,
        Error::RecoveryRequired => crate::api::BridgeSessionCopyError::RecoveryRequired,
        Error::CommitUncertain => crate::api::BridgeSessionCopyError::CommitUncertain,
        Error::Internal => crate::api::BridgeSessionCopyError::Internal,
    }
}

pub(crate) fn session_prepare(
    owner: u64,
    session: u64,
    epoch: u64,
    registration: u64,
    revision: u64,
) -> Result<crate::api::BridgeSessionCopyReceipt, crate::api::BridgeSessionCopyError> {
    let r = prepare_for(
        Purpose::SessionCopy,
        owner,
        session,
        epoch,
        registration,
        revision,
    )
    .map_err(session_error)?;
    Ok(crate::api::BridgeSessionCopyReceipt {
        host: r.host,
        session_handle: r.session_handle,
        epoch: r.epoch,
        registration: r.registration,
        request: r.request,
        revision: r.revision,
    })
}
pub(crate) fn session_confirm(
    owner: u64,
    session: u64,
    epoch: u64,
    registration: u64,
    request: u64,
    revision: u64,
) -> Result<(), crate::api::BridgeSessionCopyError> {
    confirm_for(
        Purpose::SessionCopy,
        owner,
        session,
        epoch,
        registration,
        request,
        revision,
    )
    .map_err(session_error)
}
pub(crate) fn session_run(
    owner: u64,
    session: u64,
    epoch: u64,
    request: u64,
    registration: u64,
    revision: u64,
    reconcile: bool,
) -> Result<crate::api::BridgeSessionCopyResult, crate::api::BridgeSessionCopyError> {
    let r = run_for(
        Purpose::SessionCopy,
        owner,
        session,
        epoch,
        request,
        registration,
        revision,
        reconcile,
    )
    .map_err(session_error)?;
    Ok(crate::api::BridgeSessionCopyResult {
        host: r.host,
        session_handle: r.session_handle,
        epoch: r.epoch,
        registration: r.registration,
        request: r.request,
        revision: r.revision,
        outcome: match r.outcome {
            Outcome::Created => crate::api::BridgeSessionCopyOutcome::Created,
            Outcome::ReadyToCreate => crate::api::BridgeSessionCopyOutcome::ReadyToCreate,
        },
    })
}
pub(crate) fn session_cancel(
    owner: u64,
    request: u64,
) -> Result<(), crate::api::BridgeSessionCopyError> {
    Purpose::SessionCopy
        .cancel(owner, request)
        .map_err(error)
        .map_err(session_error)
}

pub(crate) fn session_status_error(status: Status) -> crate::api::BridgeSessionCopyError {
    session_error(error(status))
}

pub(crate) fn recovery_run(
    owner: u64,
    source: u64,
    request: u64,
    registration: u64,
    revision: u64,
    reconcile: bool,
) -> Result<crate::api::BridgeRecoveryCopyResult, crate::api::BridgeRecoveryCopyError> {
    (|| {
        let r = get_recovery(owner, source, request, registration)?;
        let outcome = run_registered(Purpose::RecoveryCopy, &r, request, revision, reconcile)?;
        Ok(crate::api::BridgeRecoveryCopyResult {
            host: owner,
            source,
            request,
            registration,
            revision,
            outcome: match outcome {
                Outcome::Created => crate::api::BridgeRecoveryCopyOutcome::Created,
                Outcome::ReadyToCreate => crate::api::BridgeRecoveryCopyOutcome::ReadyToCreate,
            },
        })
    })()
    .map_err(super::super::recovery_copy_auth::error)
}
