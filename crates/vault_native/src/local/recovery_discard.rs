//! Rust-owned exact-envelope confirmation and explicit discard lifecycle.
use super::recovery_mutation::KlRecoveryMutationScopePort;
use super::*;
use crate::api::{
    BridgeRecoveryDiscardError as Error, BridgeRecoveryDiscardExecution as Execution,
    BridgeRecoveryDiscardTicket as Ticket,
};
use std::sync::atomic::AtomicUsize;
use vault_domain::HostCursor;
struct Owned(KlRecoveryMutationScopePort);
unsafe impl Send for Owned {}
unsafe impl Sync for Owned {}
impl Drop for Owned {
    fn drop(&mut self) {
        unsafe { self.0.release.expect("validated provider")(self.0.context) }
    }
}
#[derive(Clone, Copy)]
struct Stamp {
    cursor: HostCursor,
    generation: u64,
}
#[derive(Clone, Copy)]
struct Confirmation {
    ticket: u64,
    fingerprint: [u8; 32],
}
struct State {
    stamp: Stamp,
    confirmation: Option<Confirmation>,
    revoked: Option<u64>,
}
struct Registration {
    owner: u64,
    source: u64,
    host: Arc<CoreHost>,
    id: RecoveryId,
    port: Owned,
    active: Mutex<bool>,
    operation: Mutex<()>,
    state: Mutex<State>,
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
        *r.active.lock().unwrap_or_else(|p| p.into_inner()) = false;
    }
}
fn status_error(s: Status) -> Error {
    match s {
        Status::InvalidArgument => Error::InvalidArgument,
        Status::InvalidHandle => Error::InvalidHandle,
        Status::StaleEpoch => Error::StaleEpoch,
        Status::Conflict => Error::Conflict,
        Status::NotFound => Error::NotFound,
        Status::ResourceLimit => Error::ResourceLimit,
        Status::StorageUnavailable => Error::StorageUnavailable,
        Status::RecoveryRequired => Error::RecoveryRequired,
        Status::CommitUncertain => Error::CommitUncertain,
        _ => Error::Internal,
    }
}
fn validate(r: &Registration, stamp: Stamp) -> Result<(), Status> {
    if !*r.active.lock().map_err(|_| Status::Internal)? {
        return Err(Status::StaleEpoch);
    }
    if !Arc::ptr_eq(&hosts().get(r.owner).map_err(Status::from)?, &r.host) {
        return Err(Status::InvalidHandle);
    }
    r.host
        .explicit_discard_fence(stamp.cursor, stamp.generation, || ())
        .map_err(Status::from)
}
fn get(owner: u64, registration: u64) -> Result<Arc<Registration>, Status> {
    let r = PORTS
        .lock()
        .map_err(|_| Status::Internal)?
        .get(&registration)
        .cloned()
        .ok_or(Status::InvalidHandle)?;
    if r.owner != owner {
        return Err(Status::InvalidHandle);
    }
    Ok(r)
}
/// # Safety
/// ID32 and a complete synchronous owned private writable-directory provider.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_recovery_discard_scope_register(
    owner: u64,
    source: u64,
    id: *const u8,
    port: KlRecoveryMutationScopePort,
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
        let id = unsafe { identity(id)? };
        let host = host(owner)?;
        let snapshot = host.host_snapshot().map_err(Status::from)?;
        if source != 0
            && !snapshot
                .sources
                .iter()
                .any(|s| s.handle == source && s.has_snapshot && !s.read_pending)
        {
            return Err(Status::InvalidHandle);
        }
        if source == 0
            && (!snapshot.sources.is_empty() || snapshot.sessions.iter().any(|s| s.unlocked))
        {
            return Err(Status::Conflict);
        }
        let stamp = Stamp {
            cursor: snapshot.cursor,
            generation: snapshot.generation,
        };
        unsafe { port.retain.expect("validated provider")(port.context) };
        let r = Arc::new(Registration {
            owner,
            source,
            host,
            id,
            port: Owned(port),
            active: Mutex::new(true),
            operation: Mutex::new(()),
            state: Mutex::new(State {
                stamp,
                confirmation: None,
                revoked: None,
            }),
        });
        let handle = allocate_handle().map_err(Status::from)?;
        let removed = {
            let mut ports = PORTS.lock().map_err(|_| Status::Internal)?;
            if ports.len() >= 16 && !ports.values().any(|r| r.owner == owner) {
                return Err(Status::ResourceLimit);
            }
            let old: Vec<_> = ports
                .iter()
                .filter(|(_, r)| r.owner == owner)
                .map(|(id, _)| *id)
                .collect();
            let removed = old
                .into_iter()
                .filter_map(|id| ports.remove(&id))
                .collect::<Vec<_>>();
            ports.insert(handle, r.clone());
            removed
        };
        for old in removed {
            *old.active.lock().unwrap_or_else(|p| p.into_inner()) = false
        }
        if let Err(e) = validate(&r, stamp) {
            let _ = kl_recovery_discard_scope_unregister(owner, handle);
            return Err(e);
        }
        unsafe { out.write(handle) };
        Ok(())
    })
}
#[unsafe(no_mangle)]
pub extern "C" fn kl_recovery_discard_scope_unregister(owner: u64, registration: u64) -> u32 {
    guard(|| {
        let r = {
            let mut p = PORTS.lock().map_err(|_| Status::Internal)?;
            if p.get(&registration).is_none_or(|r| r.owner != owner) {
                return Err(Status::InvalidHandle);
            }
            p.remove(&registration).ok_or(Status::InvalidHandle)?
        };
        *r.active.lock().map_err(|_| Status::Internal)? = false;
        Ok(())
    })
}
struct Lease<'a> {
    reg: &'a Registration,
    stamp: Stamp,
    original: KlLocalScope,
}
unsafe extern "C" fn check(raw: *mut c_void) -> u32 {
    guard(|| {
        let l = unsafe { &*raw.cast::<Lease<'_>>() };
        validate(l.reg, l.stamp)?;
        backup_read::raw_status(unsafe {
            l.original.callbacks.check.ok_or(Status::InvalidArgument)?(l.original.callbacks.context)
        })
    })
}
unsafe extern "C" fn publish(raw: *mut c_void, action: Action, context: *mut c_void) -> u32 {
    guard(|| {
        let l = unsafe { &*raw.cast::<Lease<'_>>() };
        let active = l.reg.active.lock().map_err(|_| Status::Internal)?;
        if !*active {
            return Err(Status::StaleEpoch);
        }
        let result = l
            .reg
            .host
            .explicit_discard_fence(l.stamp.cursor, l.stamp.generation, || unsafe {
                l.original.callbacks.publish.expect("validated scope")(
                    l.original.callbacks.context,
                    action,
                    context,
                )
            })
            .map_err(Status::from)?;
        backup_read::raw_status(result)
    })
}
unsafe extern "C" fn denied(raw: *mut c_void) {
    let l = unsafe { &*raw.cast::<Lease<'_>>() };
    if let Some(f) = l.original.callbacks.io_denied {
        unsafe { f(l.original.callbacks.context) }
    }
}
#[derive(Clone, Copy)]
enum Work {
    Observe,
    Retire([u8; 32]),
}
struct Call<'a> {
    reg: &'a Registration,
    stamp: Stamp,
    work: Work,
    thread: std::thread::ThreadId,
    count: AtomicUsize,
    result: Mutex<Option<Result<Option<[u8; 32]>, Status>>>,
}
unsafe extern "C" fn action(raw: *mut c_void, value: KlLocalScope) -> u32 {
    guard(|| {
        let c = unsafe { &*raw.cast::<Call<'_>>() };
        if c.count.fetch_add(1, Ordering::SeqCst) != 0 || c.thread != std::thread::current().id() {
            return Err(Status::InvalidArgument);
        }
        let result = (|| {
            validate(c.reg, c.stamp)?;
            let _ = unsafe { scope(value)? };
            let lease = Lease {
                reg: c.reg,
                stamp: c.stamp,
                original: value,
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
            let (fd, fence) = unsafe { scope(guarded)? };
            let state = RecoveryFileState::new(fd, c.reg.id, &fence).map_err(storage)?;
            let store = state.bind(fd, &fence).map_err(storage)?;
            let output = match c.work {
                Work::Observe => {
                    store
                        .recover_transaction()
                        .map_err(|e| fence.error(storage(e)))?;
                    let blob = store.read().map_err(|e| fence.error(storage(e)))?;
                    if blob.source() != c.reg.id {
                        return Err(Status::Conflict);
                    }
                    Some(blob.fingerprint())
                }
                Work::Retire(fingerprint) => {
                    store
                        .retire(fingerprint)
                        .map_err(|e| fence.error(storage(e)))?;
                    None
                }
            };
            fence.check().map_err(|_| Status::StaleEpoch)?;
            validate(c.reg, c.stamp)?;
            Ok(output)
        })();
        let status = result.as_ref().map(|_| ()).map_err(|e| *e);
        *c.result.lock().map_err(|_| Status::Internal)? = Some(result);
        status
    })
}
fn run(r: &Registration, stamp: Stamp, work: Work) -> Result<Option<[u8; 32]>, Status> {
    validate(r, stamp)?;
    let c = Call {
        reg: r,
        stamp,
        work,
        thread: std::thread::current().id(),
        count: AtomicUsize::new(0),
        result: Mutex::new(None),
    };
    let outer = unsafe {
        r.port.0.with_scope.expect("validated provider")(
            r.port.0.context,
            action,
            std::ptr::from_ref(&c).cast_mut().cast(),
        )
    };
    if c.count.load(Ordering::SeqCst) != 1 {
        return Err(Status::InvalidArgument);
    }
    backup_read::raw_status(outer)?;
    let result = c
        .result
        .lock()
        .map_err(|_| Status::Internal)?
        .take()
        .ok_or(Status::InvalidArgument)??;
    validate(r, stamp)?;
    Ok(result)
}
pub(crate) fn prepare(owner: u64, source: u64, registration: u64) -> Result<Ticket, Error> {
    (|| {
        let r = get(owner, registration)?;
        if r.source != source {
            return Err(Status::InvalidHandle);
        }
        let _operation = r.operation.try_lock().map_err(|_| Status::Conflict)?;
        let stamp = r.state.lock().map_err(|_| Status::Internal)?.stamp;
        let fingerprint = run(&r, stamp, Work::Observe)?.ok_or(Status::Internal)?;
        let ticket = allocate_handle().map_err(Status::from)?;
        let mut state = r.state.lock().map_err(|_| Status::Internal)?;
        validate(&r, stamp)?;
        state.confirmation = Some(Confirmation {
            ticket,
            fingerprint,
        });
        state.revoked = None;
        Ok(Ticket {
            host: owner,
            source,
            registration,
            ticket,
        })
    })()
    .map_err(status_error)
}
fn find_confirmation(
    owner: u64,
    source: Option<u64>,
    ticket: u64,
) -> Result<Arc<Registration>, Status> {
    let candidates = PORTS
        .lock()
        .map_err(|_| Status::Internal)?
        .values()
        .filter(|r| r.owner == owner && source.is_none_or(|source| source == r.source))
        .cloned()
        .collect::<Vec<_>>();
    for r in candidates {
        let matches = r
            .state
            .lock()
            .map_err(|_| Status::Internal)?
            .confirmation
            .is_some_and(|c| c.ticket == ticket);
        if matches {
            return Ok(r);
        }
    }
    Err(Status::InvalidHandle)
}
pub(super) fn with_copy_confirmation<T>(
    owner: u64,
    source: u64,
    ticket: u64,
    action: impl FnOnce([u8; 32], [u8; 32]) -> Result<T, Status>,
) -> Result<T, Status> {
    let r = find_confirmation(owner, Some(source), ticket)?;
    let _operation = r.operation.try_lock().map_err(|_| Status::Conflict)?;
    let (stamp, c) = {
        let state = r.state.lock().map_err(|_| Status::Internal)?;
        (
            state.stamp,
            state
                .confirmation
                .filter(|c| c.ticket == ticket)
                .ok_or(Status::StaleEpoch)?,
        )
    };
    validate(&r, stamp)?;
    let result = action(r.id.bytes(), c.fingerprint);
    validate(&r, stamp)?;
    result
}
#[cfg(test)]
fn copy_confirmation(owner: u64, source: u64, ticket: u64) -> Result<([u8; 32], [u8; 32]), Status> {
    with_copy_confirmation(owner, source, ticket, |id, fingerprint| {
        Ok((id, fingerprint))
    })
}
pub(crate) fn cancel(owner: u64, ticket: u64) -> Result<(), Error> {
    (|| {
        let r = find_confirmation(owner, None, ticket)?;
        let _operation = r.operation.try_lock().map_err(|_| Status::Conflict)?;
        let mut s = r.state.lock().map_err(|_| Status::Internal)?;
        if s.confirmation.is_none_or(|c| c.ticket != ticket) {
            return Err(Status::StaleEpoch);
        }
        s.confirmation = None;
        Ok(())
    })()
    .map_err(status_error)
}
pub(crate) fn execute(owner: u64, ticket: u64, registration: u64) -> Execution {
    let mut revoked = false;
    let result = (|| {
        let r = get(owner, registration)?;
        let _operation = r.operation.try_lock().map_err(|_| Status::Conflict)?;
        let (next, confirmation) = {
            let mut state = r.state.lock().map_err(|_| Status::Internal)?;
            let confirmation = state
                .confirmation
                .filter(|c| c.ticket == ticket)
                .ok_or(Status::StaleEpoch)?;
            let stamp = state.stamp;
            validate(&r, stamp)?;
            let active = r.active.lock().map_err(|_| Status::Internal)?;
            if !*active {
                return Err(Status::StaleEpoch);
            }
            let (cursor, generation) = r
                .host
                .begin_explicit_discard(stamp.cursor, stamp.generation)
                .map_err(Status::from)?;
            let next = Stamp { cursor, generation };
            revoked = true;
            state.stamp = next;
            state.confirmation = None;
            state.revoked = Some(ticket);
            (next, confirmation)
        };
        run(&r, next, Work::Retire(confirmation.fingerprint))?;
        Ok(())
    })();
    Execution {
        host: owner,
        ticket,
        registration,
        revoked,
        error: result.err().map(status_error),
    }
}
/// # Safety
/// Writable output byte; only an exact still-owned terminal receipt may hide UI.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_recovery_discard_execution_revoked(
    owner: u64,
    ticket: u64,
    registration: u64,
    out: *mut u8,
) -> u32 {
    guard(|| {
        if out.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe { out.write(0) };
        let r = get(owner, registration)?;
        let s = r.state.lock().map_err(|_| Status::Internal)?;
        validate(&r, s.stamp)?;
        if s.revoked != Some(ticket) {
            return Err(Status::StaleEpoch);
        }
        unsafe { out.write(1) };
        Ok(())
    })
}

#[cfg(test)]
#[path = "recovery_discard_tests.rs"]
mod tests;
