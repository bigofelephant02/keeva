//! Owned private-directory write lease for exact ordinary-copy finalization.
use super::*;
use crate::api::{BridgeSessionCopyCompletion, BridgeSessionCopyError};
use std::sync::atomic::{AtomicBool, AtomicUsize};
pub(super) type MutationAction = unsafe extern "C" fn(*mut c_void, KlLocalScope) -> u32;
#[repr(C)]
#[derive(Clone, Copy)]
pub struct KlRecoveryMutationScopePort {
    pub(super) abi_version: u32,
    pub(super) reserved: u32,
    pub(super) context: *mut c_void,
    pub(super) retain: Option<unsafe extern "C" fn(*mut c_void)>,
    pub(super) release: Option<unsafe extern "C" fn(*mut c_void)>,
    pub(super) with_scope:
        Option<unsafe extern "C" fn(*mut c_void, MutationAction, *mut c_void) -> u32>,
}
struct Owned(KlRecoveryMutationScopePort);
unsafe impl Send for Owned {}
unsafe impl Sync for Owned {}
impl Drop for Owned {
    fn drop(&mut self) {
        unsafe { self.0.release.expect("validated provider")(self.0.context) }
    }
}
struct Registration {
    owner: u64,
    request: u64,
    port: Owned,
    active: Mutex<bool>,
    operation: Mutex<()>,
}
static PORTS: Mutex<BTreeMap<u64, Arc<Registration>>> = Mutex::new(BTreeMap::new());
pub(super) fn clear(owner: Option<u64>) {
    let removed = {
        let mut ports = PORTS.lock().unwrap_or_else(|p| p.into_inner());
        let ids: Vec<_> = ports
            .iter()
            .filter(|(_, r)| owner.is_none_or(|h| h == r.owner))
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
pub(super) fn remove_request(owner: u64, request: u64) {
    let removed = {
        let mut ports = PORTS.lock().unwrap_or_else(|p| p.into_inner());
        let ids: Vec<_> = ports
            .iter()
            .filter(|(_, r)| r.owner == owner && r.request == request)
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
fn validate(r: &Registration) -> Result<(), Status> {
    if !*r.active.lock().map_err(|_| Status::Internal)? {
        return Err(Status::StaleEpoch);
    }
    save_as::any_copy_finalization(r.owner, r.request, || ())
}
/// # Safety
/// Complete synchronous owned provider and aligned writable nonaliasing output.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_recovery_mutation_scope_register(
    owner: u64,
    request: u64,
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
        save_as::any_copy_finalization(owner, request, || ())?;
        unsafe { port.retain.expect("validated provider")(port.context) };
        let r = Arc::new(Registration {
            owner,
            request,
            port: Owned(port),
            active: Mutex::new(true),
            operation: Mutex::new(()),
        });
        let id = allocate_handle().map_err(Status::from)?;
        let removed = {
            let mut ports = PORTS.lock().map_err(|_| Status::Internal)?;
            let old: Vec<_> = ports
                .iter()
                .filter(|(_, r)| r.owner == owner)
                .map(|(id, _)| *id)
                .collect();
            let removed = old
                .into_iter()
                .filter_map(|id| ports.remove(&id))
                .collect::<Vec<_>>();
            ports.insert(id, r.clone());
            removed
        };
        for old in removed {
            *old.active.lock().unwrap_or_else(|p| p.into_inner()) = false;
        }
        if let Err(error) = validate(&r) {
            let _ = kl_recovery_mutation_scope_unregister(owner, id);
            return Err(error);
        }
        unsafe { out.write(id) };
        Ok(())
    })
}
#[unsafe(no_mangle)]
pub extern "C" fn kl_recovery_mutation_scope_unregister(owner: u64, registration: u64) -> u32 {
    guard(|| {
        let r = {
            let mut ports = PORTS.lock().map_err(|_| Status::Internal)?;
            if ports.get(&registration).is_none_or(|r| r.owner != owner) {
                return Err(Status::InvalidHandle);
            }
            ports.remove(&registration).ok_or(Status::InvalidHandle)?
        };
        *r.active.lock().unwrap_or_else(|p| p.into_inner()) = false;
        Ok(())
    })
}
struct Lease<'a> {
    reg: &'a Registration,
    original: KlLocalScope,
}
unsafe extern "C" fn check(raw: *mut c_void) -> u32 {
    let lease = unsafe { &*raw.cast::<Lease<'_>>() };
    guard(|| {
        validate(lease.reg)?;
        backup_read::raw_status(unsafe {
            lease
                .original
                .callbacks
                .check
                .ok_or(Status::InvalidArgument)?(lease.original.callbacks.context)
        })
    })
}
unsafe extern "C" fn publish(raw: *mut c_void, action: Action, context: *mut c_void) -> u32 {
    let lease = unsafe { &*raw.cast::<Lease<'_>>() };
    guard(|| {
        let active = lease.reg.active.lock().map_err(|_| Status::Internal)?;
        if !*active {
            return Err(Status::StaleEpoch);
        }
        save_as::any_copy_finalization(lease.reg.owner, lease.reg.request, || {
            // Core fence surrounds only the platform's short namespace action.
            // This callback cannot call Core recursively.
            unsafe {
                lease.original.callbacks.publish.expect("validated scope")(
                    lease.original.callbacks.context,
                    action,
                    context,
                )
            }
        })
        .and_then(backup_read::raw_status)
    })
}
unsafe extern "C" fn denied(raw: *mut c_void) {
    let lease = unsafe { &*raw.cast::<Lease<'_>>() };
    if let Some(action) = lease.original.callbacks.io_denied {
        unsafe { action(lease.original.callbacks.context) }
    }
}
#[derive(Clone, Copy)]
enum CompletionIdentity {
    Session(SessionToken, u64),
    Recovery(u64, u64),
}
impl CompletionIdentity {
    fn check(self, owner: u64, request: u64) -> Result<(), Status> {
        match self {
            Self::Session(token, revision) => {
                save_as::session_copy_completion_identity(owner, request, token, revision)
            }
            Self::Recovery(source, revision) => {
                save_as::recovery_copy_completion_identity(owner, request, source, revision)
            }
        }
    }
}
struct Call<'a> {
    reg: &'a Registration,
    identity: CompletionIdentity,
    thread: std::thread::ThreadId,
    count: AtomicUsize,
    invoked: AtomicBool,
    result: Mutex<Option<Result<(), Status>>>,
}
unsafe extern "C" fn action(raw: *mut c_void, value: KlLocalScope) -> u32 {
    let call = unsafe { &*raw.cast::<Call<'_>>() };
    guard(|| {
        if call.count.fetch_add(1, Ordering::SeqCst) != 0
            || call.thread != std::thread::current().id()
        {
            return Err(Status::InvalidArgument);
        }
        let result = (|| {
            validate(call.reg)?;
            call.identity.check(call.reg.owner, call.reg.request)?;
            let _ = unsafe { scope(value)? };
            let lease = Lease {
                reg: call.reg,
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
            call.invoked.store(true, Ordering::SeqCst);
            backup_read::raw_status(unsafe {
                save_as::kl_save_as_finish(call.reg.owner, call.reg.request, guarded)
            })?;
            // Includes no-draft completion: the full accessor must remain valid.
            backup_read::raw_status(unsafe {
                check(std::ptr::from_ref(&lease).cast_mut().cast())
            })?;
            Ok(())
        })();
        let status = result.as_ref().map(|_| ()).map_err(|e| *e);
        *call.result.lock().map_err(|_| Status::Internal)? = Some(result);
        status
    })
}
fn finish_internal(
    owner: u64,
    request: u64,
    registration: u64,
    identity: CompletionIdentity,
) -> Result<(), Status> {
    let run = || {
        let reg = PORTS
            .lock()
            .map_err(|_| Status::Internal)?
            .get(&registration)
            .cloned()
            .ok_or(Status::InvalidHandle)?;
        if reg.owner != owner || reg.request != request {
            return Err(Status::InvalidHandle);
        }
        validate(&reg)?;
        identity.check(owner, request)?;
        let _operation = reg.operation.try_lock().map_err(|_| Status::Conflict)?;
        let call = Call {
            reg: &reg,
            identity,
            thread: std::thread::current().id(),
            count: AtomicUsize::new(0),
            invoked: AtomicBool::new(false),
            result: Mutex::new(None),
        };
        let outer = unsafe {
            reg.port.0.with_scope.expect("validated provider")(
                reg.port.0.context,
                action,
                std::ptr::from_ref(&call).cast_mut().cast(),
            )
        };
        let result = (|| {
            if call.count.load(Ordering::SeqCst) != 1 {
                return Err(Status::InvalidArgument);
            }
            backup_read::raw_status(outer)?;
            call.result
                .lock()
                .map_err(|_| Status::Internal)?
                .take()
                .ok_or(Status::InvalidArgument)??;
            validate(&reg)?;
            Ok(())
        })();
        result.map_err(|e| {
            if call.invoked.load(Ordering::SeqCst) {
                Status::CommitUncertain
            } else {
                e
            }
        })
    };
    run()
}
pub(crate) fn finish(
    owner: u64,
    session_handle: u64,
    epoch: u64,
    request: u64,
    registration: u64,
    revision: u64,
) -> Result<BridgeSessionCopyCompletion, BridgeSessionCopyError> {
    finish_internal(
        owner,
        request,
        registration,
        CompletionIdentity::Session(
            SessionToken {
                handle: session_handle,
                epoch,
            },
            revision,
        ),
    )
    .map_err(super::output_scope::manual_backup::session_status_error)?;
    Ok(BridgeSessionCopyCompletion {
        host: owner,
        session_handle,
        epoch,
        request,
        registration,
        revision,
    })
}
pub(crate) fn finish_recovery(
    owner: u64,
    source: u64,
    request: u64,
    registration: u64,
    revision: u64,
) -> Result<crate::api::BridgeRecoveryCopyCompletion, crate::api::BridgeRecoveryCopyError> {
    finish_internal(
        owner,
        request,
        registration,
        CompletionIdentity::Recovery(source, revision),
    )
    .map_err(super::recovery_copy_auth::error)?;
    Ok(crate::api::BridgeRecoveryCopyCompletion {
        host: owner,
        source,
        request,
        registration,
        revision,
    })
}

#[cfg(test)]
#[path = "recovery_mutation_tests.rs"]
mod tests;
