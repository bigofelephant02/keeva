//! Owned private recovery mutation lease for exact fresh copy authentication.
use super::*;
use crate::api::{BridgeRecoveryCopyError as Error, BridgeRecoveryCopyReceipt as Receipt};
use std::sync::atomic::{AtomicBool, AtomicUsize};
type CopyAction = unsafe extern "C" fn(*mut c_void, KlLocalScope) -> u32;
#[repr(C)]
#[derive(Clone, Copy)]
pub struct KlRecoveryCopyScopePort {
    pub(super) abi_version: u32,
    pub(super) reserved: u32,
    pub(super) context: *mut c_void,
    pub(super) retain: Option<unsafe extern "C" fn(*mut c_void)>,
    pub(super) release: Option<unsafe extern "C" fn(*mut c_void)>,
    pub(super) with_scope:
        Option<unsafe extern "C" fn(*mut c_void, CopyAction, *mut c_void) -> u32>,
}
struct Owned(KlRecoveryCopyScopePort);
unsafe impl Send for Owned {}
unsafe impl Sync for Owned {}
impl Drop for Owned {
    fn drop(&mut self) {
        unsafe { self.0.release.expect("validated provider")(self.0.context) }
    }
}
struct Registration {
    owner: u64,
    host: Arc<CoreHost>,
    source: Option<(u64, u64)>,
    generation: u64,
    id: [u8; 32],
    fingerprint: [u8; 32],
    port: Owned,
    active: Mutex<bool>,
    pending: Mutex<Option<u64>>,
    operation: Mutex<()>,
    claimed: AtomicBool,
}
impl Registration {
    fn retire(&self) {
        *self.active.lock().unwrap_or_else(|p| p.into_inner()) = false;
        let pending = self
            .pending
            .lock()
            .unwrap_or_else(|p| p.into_inner())
            .take();
        if let Some(request) = pending {
            let _ = save_as::recovery_copy_cancel(self.owner, request);
        }
    }
}
impl Drop for Registration {
    fn drop(&mut self) {
        self.retire();
    }
}
static PORTS: Mutex<BTreeMap<u64, Arc<Registration>>> = Mutex::new(BTreeMap::new());
pub(super) fn clear(owner: Option<u64>) {
    let removed = {
        let mut ports = PORTS.lock().unwrap_or_else(|p| p.into_inner());
        let ids: Vec<_> = ports
            .iter()
            .filter(|(_, r)| owner.is_none_or(|o| o == r.owner))
            .map(|(id, _)| *id)
            .collect();
        ids.into_iter()
            .filter_map(|id| ports.remove(&id))
            .collect::<Vec<_>>()
    };
    for r in removed {
        r.retire();
    }
}
fn validate(r: &Registration) -> Result<(), Status> {
    if !*r.active.lock().map_err(|_| Status::Internal)? {
        return Err(Status::StaleEpoch);
    }
    if !Arc::ptr_eq(&hosts().get(r.owner).map_err(Status::from)?, &r.host) {
        return Err(Status::InvalidHandle);
    }
    r.host
        .recovery_copy_scope_publication(r.source, r.generation, || ())
        .map_err(Status::from)
}
fn get(owner: u64, source: u64, id: u64) -> Result<Arc<Registration>, Status> {
    let r = PORTS
        .lock()
        .map_err(|_| Status::Internal)?
        .get(&id)
        .cloned()
        .ok_or(Status::InvalidHandle)?;
    if r.owner != owner || r.source.map_or(0, |(id, _)| id) != source {
        return Err(Status::InvalidHandle);
    }
    validate(&r)?;
    Ok(r)
}
/// # Safety
/// ID and fingerprint are 32 borrowed bytes. Owned provider synchronously invokes
/// exactly one same-thread action with a writable private-directory lease.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_recovery_copy_scope_register(
    owner: u64,
    source: u64,
    id: *const u8,
    fingerprint: *const u8,
    port: KlRecoveryCopyScopePort,
    out: *mut u64,
) -> u32 {
    guard(|| {
        if out.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe { out.write(0) };
        if port.abi_version != 1
            || port.reserved != 0
            || port.retain.is_none()
            || port.release.is_none()
            || port.with_scope.is_none()
        {
            return Err(Status::InvalidArgument);
        }
        let id = unsafe { identity(id)? }.bytes();
        let fingerprint: [u8; 32] = unsafe { bytes(fingerprint, 32, 32)? }
            .try_into()
            .map_err(|_| Status::InvalidArgument)?;
        let host = host(owner)?;
        let snapshot = host.host_snapshot().map_err(Status::from)?;
        let source = if source == 0 {
            None
        } else {
            let s = snapshot
                .sources
                .iter()
                .find(|s| s.handle == source)
                .ok_or(Status::InvalidHandle)?;
            Some((source, s.epoch))
        };
        host.recovery_copy_scope_publication(source, snapshot.generation, || ())
            .map_err(Status::from)?;
        unsafe { port.retain.expect("validated provider")(port.context) };
        let r = Arc::new(Registration {
            owner,
            host,
            source,
            generation: snapshot.generation,
            id,
            fingerprint,
            port: Owned(port),
            active: Mutex::new(true),
            pending: Mutex::new(None),
            operation: Mutex::new(()),
            claimed: AtomicBool::new(false),
        });
        let registration = allocate_handle().map_err(Status::from)?;
        let old = {
            let mut ports = PORTS.lock().map_err(|_| Status::Internal)?;
            if ports.len() >= 16 && !ports.values().any(|r| r.owner == owner) {
                return Err(Status::ResourceLimit);
            }
            let ids: Vec<_> = ports
                .iter()
                .filter(|(_, r)| r.owner == owner)
                .map(|(id, _)| *id)
                .collect();
            let old = ids
                .into_iter()
                .filter_map(|id| ports.remove(&id))
                .collect::<Vec<_>>();
            ports.insert(registration, r.clone());
            old
        };
        for old in old {
            old.retire();
        }
        if let Err(e) = validate(&r) {
            let _ = kl_recovery_copy_scope_unregister(owner, registration);
            return Err(e);
        }
        unsafe { out.write(registration) };
        Ok(())
    })
}
#[unsafe(no_mangle)]
pub extern "C" fn kl_recovery_copy_scope_unregister(owner: u64, registration: u64) -> u32 {
    guard(|| {
        let r = {
            let mut ports = PORTS.lock().map_err(|_| Status::Internal)?;
            if ports.get(&registration).is_none_or(|r| r.owner != owner) {
                return Err(Status::InvalidHandle);
            }
            ports.remove(&registration).ok_or(Status::InvalidHandle)?
        };
        r.retire();
        Ok(())
    })
}
struct Lease<'a> {
    reg: &'a Registration,
    original: KlLocalScope,
}
unsafe extern "C" fn check(raw: *mut c_void) -> u32 {
    guard(|| {
        let l = unsafe { &*raw.cast::<Lease<'_>>() };
        validate(l.reg)?;
        backup_read::raw_status(unsafe {
            l.original.callbacks.check.ok_or(Status::InvalidArgument)?(l.original.callbacks.context)
        })
    })
}
unsafe extern "C" fn publish(raw: *mut c_void, action: Action, context: *mut c_void) -> u32 {
    guard(|| {
        let l = unsafe { &*raw.cast::<Lease<'_>>() };
        if !Arc::ptr_eq(
            &hosts().get(l.reg.owner).map_err(Status::from)?,
            &l.reg.host,
        ) {
            return Err(Status::InvalidHandle);
        }
        l.reg
            .host
            .recovery_copy_scope_publication(l.reg.source, l.reg.generation, || {
                let active = l.reg.active.lock().map_err(|_| Status::Internal)?;
                if !*active {
                    return Err(Status::StaleEpoch);
                }
                backup_read::raw_status(unsafe {
                    l.original.callbacks.publish.expect("validated scope")(
                        l.original.callbacks.context,
                        action,
                        context,
                    )
                })
            })
            .map_err(Status::from)?
    })
}
unsafe extern "C" fn denied(raw: *mut c_void) {
    let l = unsafe { &*raw.cast::<Lease<'_>>() };
    if let Some(f) = l.original.callbacks.io_denied {
        unsafe { f(l.original.callbacks.context) }
    }
}
struct Call<'a> {
    reg: &'a Registration,
    password: &'a str,
    count: AtomicUsize,
    thread: std::thread::ThreadId,
    result: Mutex<Option<Result<u64, Status>>>,
}
unsafe extern "C" fn action(raw: *mut c_void, value: KlLocalScope) -> u32 {
    let c = unsafe { &*raw.cast::<Call<'_>>() };
    guard(|| {
        if c.count.fetch_add(1, Ordering::SeqCst) != 0 || c.thread != std::thread::current().id() {
            return Err(Status::InvalidArgument);
        }
        let result = (|| {
            validate(c.reg)?;
            let _ = unsafe { scope(value)? };
            let l = Lease {
                reg: c.reg,
                original: value,
            };
            let guarded = KlLocalScope {
                descriptor: value.descriptor,
                reserved: 0,
                callbacks: KlLocalCallbacks {
                    context: std::ptr::from_ref(&l).cast_mut().cast(),
                    check: Some(check),
                    publish: Some(publish),
                    io_denied: Some(denied),
                },
            };
            let mut request = 0;
            let status = unsafe {
                match c.reg.source {
                    Some((source, _)) => save_as::kl_save_as_prepare_recovery(
                        c.reg.owner,
                        source,
                        guarded,
                        c.reg.id.as_ptr(),
                        c.reg.fingerprint.as_ptr(),
                        c.password.as_ptr(),
                        c.password.len(),
                        std::ptr::null(),
                        0,
                        1,
                        &mut request,
                    ),
                    None => save_as::kl_save_as_prepare_detached_recovery(
                        c.reg.owner,
                        guarded,
                        c.reg.id.as_ptr(),
                        c.reg.fingerprint.as_ptr(),
                        c.password.as_ptr(),
                        c.password.len(),
                        std::ptr::null(),
                        0,
                        1,
                        &mut request,
                    ),
                }
            };
            backup_read::raw_status(status)?;
            let checked = validate(c.reg).and_then(|()| {
                save_as::recovery_copy_check(c.reg.owner, request, c.reg.source, c.reg.generation)
                    .map(|_| ())
            });
            if let Err(e) = checked {
                let _ = save_as::recovery_copy_cancel(c.reg.owner, request);
                return Err(e);
            }
            let mut pending = c.reg.pending.lock().map_err(|_| Status::Internal)?;
            let active = c.reg.active.lock().map_err(|_| Status::Internal)?;
            if !*active || pending.is_some() {
                drop(active);
                drop(pending);
                let _ = save_as::recovery_copy_cancel(c.reg.owner, request);
                return Err(Status::StaleEpoch);
            }
            *pending = Some(request);
            Ok(request)
        })();
        let status = result.map(|_| ());
        *c.result.lock().map_err(|_| Status::Internal)? = Some(result);
        status
    })
}
pub(super) fn error(s: Status) -> Error {
    match s {
        Status::InvalidArgument => Error::InvalidArgument,
        Status::InvalidHandle => Error::InvalidHandle,
        Status::Locked => Error::Locked,
        Status::StaleEpoch => Error::StaleEpoch,
        Status::AuthenticationFailed => Error::InvalidCredentials,
        Status::InvalidDatabase => Error::InvalidDatabase,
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
pub(crate) fn prepare(
    owner: u64,
    source: u64,
    registration: u64,
    password: &str,
) -> Result<Receipt, Error> {
    (|| {
        if password.len() > MAX_PASSWORD_BYTES {
            return Err(Status::ResourceLimit);
        }
        let r = get(owner, source, registration)?;
        let _operation = r.operation.try_lock().map_err(|_| Status::Conflict)?;
        if r.claimed
            .compare_exchange(false, true, Ordering::SeqCst, Ordering::SeqCst)
            .is_err()
        {
            return Err(Status::Conflict);
        }
        let c = Call {
            reg: &r,
            password,
            count: AtomicUsize::new(0),
            thread: std::thread::current().id(),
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
        let tail = backup_read::raw_status(outer)
            .and_then(|()| validate(&r))
            .and_then(|()| {
                if c.count.load(Ordering::SeqCst) == 1 {
                    Ok(())
                } else {
                    Err(Status::InvalidArgument)
                }
            });
        match (inner, tail) {
            (Some(Ok(request)), Ok(())) => {
                let revision =
                    match save_as::recovery_copy_check(owner, request, r.source, r.generation) {
                        Ok(revision) => revision,
                        Err(e) => {
                            let _ = save_as::recovery_copy_cancel(owner, request);
                            r.pending.lock().map_err(|_| Status::Internal)?.take();
                            return Err(e);
                        }
                    };
                Ok(Receipt {
                    host: owner,
                    source,
                    registration,
                    request,
                    revision,
                })
            }
            (Some(Ok(request)), Err(e)) => {
                let _ = save_as::recovery_copy_cancel(owner, request);
                r.pending.lock().map_err(|_| Status::Internal)?.take();
                Err(e)
            }
            (Some(Err(e)), _) => Err(e),
            (None, Err(e)) => Err(e),
            (None, Ok(())) => Err(Status::InvalidArgument),
        }
    })()
    .map_err(error)
}
pub(crate) fn confirm(
    owner: u64,
    source: u64,
    registration: u64,
    request: u64,
) -> Result<(), Error> {
    (|| {
        let r = get(owner, source, registration)?;
        let _operation = r.operation.try_lock().map_err(|_| Status::Conflict)?;
        // Reject another real plan before mutating its ownership bit. Do not
        // hold the pending/active mutex while entering Core; retirement can
        // still revoke this exact request before the final transfer check.
        if *r.pending.lock().map_err(|_| Status::Internal)? != Some(request) {
            return Err(Status::StaleEpoch);
        }
        save_as::recovery_copy_check(owner, request, r.source, r.generation)?;
        save_as::recovery_copy_confirm(owner, request, r.source, r.generation)?;
        let mut pending = r.pending.lock().map_err(|_| Status::Internal)?;
        let active = r.active.lock().map_err(|_| Status::Internal)?;
        if !*active || *pending != Some(request) {
            return Err(Status::StaleEpoch);
        }
        *pending = None;
        Ok(())
    })()
    .map_err(error)
}
pub(crate) fn cancel(owner: u64, request: u64) -> Result<(), Error> {
    save_as::recovery_copy_cancel(owner, request).map_err(error)
}

#[cfg(test)]
#[path = "recovery_copy_auth_tests.rs"]
mod tests;

/// # Safety
/// Owned synchronous provider and aligned writable output. Confirmation is an
/// opaque Rust observation, never a caller-provided fingerprint or model.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_recovery_copy_scope_register_discard(
    owner: u64,
    source: u64,
    confirmation: u64,
    port: KlRecoveryCopyScopePort,
    out: *mut u64,
) -> u32 {
    guard(|| {
        if out.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe { out.write(0) };
        let result = super::recovery_discard::with_copy_confirmation(
            owner,
            source,
            confirmation,
            |id, fingerprint| {
                backup_read::raw_status(unsafe {
                    kl_recovery_copy_scope_register(
                        owner,
                        source,
                        id.as_ptr(),
                        fingerprint.as_ptr(),
                        port,
                        out,
                    )
                })
            },
        );
        if result.is_err() {
            let registration = unsafe { out.read() };
            if registration != 0 {
                let _ = kl_recovery_copy_scope_unregister(owner, registration);
            }
            unsafe { out.write(0) };
        }
        result
    })
}
