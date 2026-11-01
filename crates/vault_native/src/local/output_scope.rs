//! Owned create-only output capabilities; no vault writer authorization needed.
use super::*;
pub(crate) mod manual_backup;
use crate::api::{BridgeAttachmentExportError, BridgeAttachmentExportResult};
use std::sync::atomic::{AtomicBool, AtomicUsize};
type OutputAction = unsafe extern "C" fn(*mut c_void, KlLocalScope) -> u32;
#[repr(C)]
#[derive(Clone, Copy)]
pub struct KlOutputScopePort {
    pub(super) abi_version: u32,
    pub(super) reserved: u32,
    pub(super) context: *mut c_void,
    pub(super) retain: Option<unsafe extern "C" fn(*mut c_void)>,
    pub(super) release: Option<unsafe extern "C" fn(*mut c_void)>,
    pub(super) with_scope:
        Option<unsafe extern "C" fn(*mut c_void, OutputAction, *mut c_void) -> u32>,
}
struct Owned(KlOutputScopePort);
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
    token: Option<SessionToken>,
    recovery: Option<(u64, u64)>,
    name: String,
    port: Owned,
    active: Mutex<bool>,
    claimed: AtomicBool,
    pending_manual: Mutex<Option<(manual_backup::Purpose, u64)>>,
    manual_request: Mutex<Option<u64>>,
}
impl Registration {
    fn retire(&self) {
        *self.active.lock().unwrap_or_else(|p| p.into_inner()) = false;
        let pending = self
            .pending_manual
            .lock()
            .unwrap_or_else(|p| p.into_inner())
            .take();
        if let Some((purpose, request)) = pending {
            let _ = purpose.cancel(self.owner, request);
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
            .filter(|(_, r)| owner.is_none_or(|h| h == r.owner))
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
fn validate(r: &Registration) -> Result<u64, Status> {
    if !*r.active.lock().map_err(|_| Status::Internal)? {
        return Err(Status::StaleEpoch);
    }
    if !Arc::ptr_eq(&hosts().get(r.owner).map_err(Status::from)?, &r.host) {
        return Err(Status::InvalidHandle);
    }
    match (r.token, r.recovery) {
        (Some(token), None) => r.host.session_revision(token).map_err(Status::from),
        (None, Some((source, request))) => {
            save_as::recovery_copy_execution_check(r.owner, request, source)
        }
        _ => Err(Status::InvalidArgument),
    }
}
fn get(owner: u64, id: u64, token: SessionToken) -> Result<Arc<Registration>, Status> {
    let r = PORTS
        .lock()
        .map_err(|_| Status::Internal)?
        .get(&id)
        .cloned()
        .ok_or(Status::InvalidHandle)?;
    if r.owner != owner {
        return Err(Status::InvalidHandle);
    }
    if r.token != Some(token) || r.recovery.is_some() {
        return Err(Status::StaleEpoch);
    }
    validate(&r)?;
    Ok(r)
}
/// # Safety
/// Complete synchronous owned provider; borrowed UTF8 basename, writable out.
/// Callback and retain/release contracts are specified in keeplune.h.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_output_scope_register(
    owner: u64,
    token: KlSessionToken,
    name: *const u8,
    len: usize,
    port: KlOutputScopePort,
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
        let name = unsafe { text(name, len, 255)? }.to_owned();
        if name.is_empty()
            || name == "."
            || name == ".."
            || name
                .chars()
                .any(|c| c.is_control() || c == '/' || c == '\\')
        {
            return Err(Status::InvalidArgument);
        }
        let host = host(owner)?;
        let token = SessionToken {
            handle: token.handle,
            epoch: token.epoch,
        };
        host.session_revision(token).map_err(Status::from)?;
        unsafe { port.retain.expect("validated provider")(port.context) };
        let r = Arc::new(Registration {
            owner,
            host,
            token: Some(token),
            recovery: None,
            name,
            port: Owned(port),
            active: Mutex::new(true),
            claimed: AtomicBool::new(false),
            pending_manual: Mutex::new(None),
            manual_request: Mutex::new(None),
        });
        validate(&r)?;
        let id = allocate_handle().map_err(Status::from)?;
        let old = {
            let mut ports = PORTS.lock().map_err(|_| Status::Internal)?;
            if ports.len() >= 16 && !ports.values().any(|p| p.owner == owner) {
                return Err(Status::ResourceLimit);
            }
            let ids: Vec<_> = ports
                .iter()
                .filter(|(_, p)| p.owner == owner)
                .map(|(id, _)| *id)
                .collect();
            let old = ids
                .into_iter()
                .filter_map(|id| ports.remove(&id))
                .collect::<Vec<_>>();
            ports.insert(id, r.clone());
            old
        };
        for previous in old {
            previous.retire();
        }
        if let Err(e) = validate(&r) {
            let removed = PORTS.lock().map_err(|_| Status::Internal)?.remove(&id);
            drop(removed);
            return Err(e);
        }
        unsafe { out.write(id) };
        Ok(())
    })
}
#[unsafe(no_mangle)]
pub extern "C" fn kl_output_scope_unregister(owner: u64, id: u64) -> u32 {
    guard(|| {
        let r = {
            let mut ports = PORTS.lock().map_err(|_| Status::Internal)?;
            if ports.get(&id).is_none_or(|r| r.owner != owner) {
                return Err(Status::InvalidHandle);
            }
            ports.remove(&id).ok_or(Status::InvalidHandle)?
        };
        r.retire();
        Ok(())
    })
}
struct Call<'a> {
    reg: &'a Registration,
    id: &'a str,
    name: &'a str,
    revision: u64,
    thread: std::thread::ThreadId,
    count: AtomicUsize,
    result: Mutex<Option<Result<(), Status>>>,
}
struct Lease<'a> {
    original: KlLocalScope,
    reg: &'a Registration,
}
unsafe extern "C" fn lease_check(raw: *mut c_void) -> u32 {
    guard(|| {
        let p = unsafe { &*raw.cast::<Lease<'_>>() };
        if !*p.reg.active.lock().map_err(|_| Status::Internal)? {
            return Err(Status::StaleEpoch);
        }
        backup_read::raw_status(unsafe {
            p.original.callbacks.check.ok_or(Status::InvalidArgument)?(p.original.callbacks.context)
        })
    })
}
unsafe extern "C" fn lease_publish(raw: *mut c_void, action: Action, context: *mut c_void) -> u32 {
    guard(|| {
        let p = unsafe { &*raw.cast::<Lease<'_>>() };
        let active = p.reg.active.lock().map_err(|_| Status::Internal)?;
        if !*active {
            return Err(Status::StaleEpoch);
        }
        backup_read::raw_status(unsafe {
            p.original
                .callbacks
                .publish
                .ok_or(Status::InvalidArgument)?(
                p.original.callbacks.context, action, context
            )
        })
    })
}
unsafe extern "C" fn lease_denied(raw: *mut c_void) {
    let p = unsafe { &*raw.cast::<Lease<'_>>() };
    if let Some(f) = p.original.callbacks.io_denied {
        unsafe { f(p.original.callbacks.context) }
    }
}
unsafe extern "C" fn action(raw: *mut c_void, destination: KlLocalScope) -> u32 {
    let call = unsafe { &*raw.cast::<Call<'_>>() };
    guard(|| {
        if call.count.fetch_add(1, Ordering::SeqCst) != 0
            || call.thread != std::thread::current().id()
        {
            return Err(Status::InvalidArgument);
        }
        validate(call.reg)?;
        let _ = unsafe { scope(destination)? };
        let lease = Lease {
            original: destination,
            reg: call.reg,
        };
        let guarded = KlLocalScope {
            descriptor: destination.descriptor,
            reserved: 0,
            callbacks: KlLocalCallbacks {
                context: std::ptr::from_ref(&lease).cast_mut().cast(),
                check: Some(lease_check),
                publish: Some(lease_publish),
                io_denied: Some(lease_denied),
            },
        };
        *call.result.lock().map_err(|_| Status::Internal)? = Some(Err(Status::CommitUncertain));
        let result = unsafe {
            attachments::export_attachment_scoped(
                &call.reg.host,
                call.reg.token.ok_or(Status::InvalidArgument)?,
                call.id,
                call.name,
                call.revision,
                guarded,
                &call.reg.name,
            )
        };
        *call.result.lock().map_err(|_| Status::Internal)? = Some(result);
        result
    })
}
pub(crate) fn export_entry_attachment_typed(
    owner: u64,
    session: u64,
    epoch: u64,
    registration: u64,
    id: &str,
    name: &str,
    revision: u64,
) -> Result<BridgeAttachmentExportResult, BridgeAttachmentExportError> {
    let run = || {
        if id.len() > 256 || name.len() > 4096 {
            return Err(Status::ResourceLimit);
        }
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
        let call = Call {
            reg: &r,
            id,
            name,
            revision,
            thread: std::thread::current().id(),
            count: AtomicUsize::new(0),
            result: Mutex::new(None),
        };
        let outer = unsafe {
            r.port.0.with_scope.expect("validated provider")(
                r.port.0.context,
                action,
                std::ptr::from_ref(&call).cast_mut().cast(),
            )
        };
        let result = call.result.lock().map_err(|_| Status::Internal)?.take();
        let tail = backup_read::raw_status(outer)
            .and_then(|()| {
                validate(&r).and_then(|current| {
                    if current == revision {
                        Ok(())
                    } else {
                        Err(Status::Conflict)
                    }
                })
            })
            .and_then(|()| {
                if call.count.load(Ordering::SeqCst) == 1 {
                    Ok(())
                } else {
                    Err(Status::InvalidArgument)
                }
            });
        match result {
            Some(Ok(())) => tail.map_err(|_| Status::CommitUncertain)?,
            Some(Err(e)) => return Err(e),
            None => {
                tail?;
                return Err(Status::InvalidArgument);
            }
        }
        Ok(BridgeAttachmentExportResult {
            host: owner,
            session_handle: session,
            epoch,
            registration,
            revision,
        })
    };
    run().map_err(|e| match e {
        Status::InvalidArgument => BridgeAttachmentExportError::InvalidArgument,
        Status::InvalidHandle => BridgeAttachmentExportError::InvalidHandle,
        Status::Locked => BridgeAttachmentExportError::Locked,
        Status::StaleEpoch => BridgeAttachmentExportError::StaleEpoch,
        Status::Conflict => BridgeAttachmentExportError::Conflict,
        Status::NotFound => BridgeAttachmentExportError::NotFound,
        Status::ResourceLimit | Status::BufferTooSmall => {
            BridgeAttachmentExportError::ResourceLimit
        }
        Status::StorageUnavailable => BridgeAttachmentExportError::StorageUnavailable,
        Status::CommitUncertain => BridgeAttachmentExportError::CommitUncertain,
        _ => BridgeAttachmentExportError::Internal,
    })
}

#[cfg(test)]
#[path = "output_scope_tests.rs"]
mod tests;

/// # Safety
/// Owned output provider ABI1, borrowed basename and writable registration.
/// This registration binds one confirmed private-recovery copy, never a session.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_recovery_copy_output_scope_register(
    owner: u64,
    source: u64,
    request: u64,
    name: *const u8,
    len: usize,
    port: KlOutputScopePort,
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
        let name = unsafe { text(name, len, 255)? }.to_owned();
        if name.is_empty()
            || name == "."
            || name == ".."
            || name
                .chars()
                .any(|c| c.is_control() || c == '/' || c == '\\')
        {
            return Err(Status::InvalidArgument);
        }
        let host = host(owner)?;
        save_as::recovery_copy_execution_check(owner, request, source)?;
        unsafe { port.retain.expect("validated provider")(port.context) };
        let r = Arc::new(Registration {
            owner,
            host,
            token: None,
            recovery: Some((source, request)),
            name,
            port: Owned(port),
            active: Mutex::new(true),
            claimed: AtomicBool::new(false),
            pending_manual: Mutex::new(None),
            manual_request: Mutex::new(None),
        });
        let id = allocate_handle().map_err(Status::from)?;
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
            ports.insert(id, r.clone());
            old
        };
        for old in old {
            old.retire();
        }
        if let Err(e) = validate(&r) {
            let _ = kl_output_scope_unregister(owner, id);
            return Err(e);
        }
        unsafe { out.write(id) };
        Ok(())
    })
}
fn get_recovery(
    owner: u64,
    source: u64,
    request: u64,
    id: u64,
) -> Result<Arc<Registration>, Status> {
    let r = PORTS
        .lock()
        .map_err(|_| Status::Internal)?
        .get(&id)
        .cloned()
        .ok_or(Status::InvalidHandle)?;
    if r.owner != owner || r.token.is_some() || r.recovery != Some((source, request)) {
        return Err(Status::InvalidHandle);
    }
    validate(&r)?;
    Ok(r)
}

pub(super) fn remove_recovery_request(owner: u64, request: u64) {
    let removed = {
        let mut ports = PORTS.lock().unwrap_or_else(|p| p.into_inner());
        let ids: Vec<_> = ports
            .iter()
            .filter(|(_, r)| r.owner == owner && r.recovery.is_some_and(|(_, id)| id == request))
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
