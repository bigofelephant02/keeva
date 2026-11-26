//! Owned create-only output capabilities; no vault writer authorization needed.
use super::*;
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
impl KlOutputScopePort {
    pub(super) fn validate(&self) -> Result<(), Status> {
        if self.abi_version != 1
            || self.reserved != 0
            || self.retain.is_none()
            || self.release.is_none()
            || self.with_scope.is_none()
        {
            return Err(Status::InvalidArgument);
        }
        Ok(())
    }
}

pub(super) struct OwnedOutputPort(KlOutputScopePort);
unsafe impl Send for OwnedOutputPort {}
unsafe impl Sync for OwnedOutputPort {}
impl OwnedOutputPort {
    /// The caller has validated the descriptor and guarantees its callbacks
    /// and context follow the synchronous C output provider contract.
    pub(super) unsafe fn retain(port: KlOutputScopePort) -> Self {
        unsafe { port.retain.expect("validated provider")(port.context) };
        Self(port)
    }

    /// The callback must interpret the context as a shared reference to T.
    /// The provider may invoke it only before returning from this call.
    pub(super) unsafe fn with_scope<T>(&self, action: OutputAction, context: &T) -> u32 {
        unsafe {
            self.0.with_scope.expect("validated provider")(
                self.0.context,
                action,
                std::ptr::from_ref(context).cast_mut().cast(),
            )
        }
    }
}
impl Drop for OwnedOutputPort {
    fn drop(&mut self) {
        unsafe { self.0.release.expect("validated provider")(self.0.context) }
    }
}
/// Enforces the same-thread, exactly-once callback contract for output ports.
pub(super) struct OutputInvocation {
    thread: std::thread::ThreadId,
    count: AtomicUsize,
}

impl OutputInvocation {
    pub(super) fn new() -> Self {
        Self {
            thread: std::thread::current().id(),
            count: AtomicUsize::new(0),
        }
    }

    pub(super) fn enter(&self) -> Result<(), Status> {
        if self.count.fetch_add(1, Ordering::SeqCst) != 0
            || self.thread != std::thread::current().id()
        {
            return Err(Status::InvalidArgument);
        }
        Ok(())
    }

    pub(super) fn confirm(&self) -> Result<(), Status> {
        if self.count.load(Ordering::SeqCst) != 1 {
            return Err(Status::InvalidArgument);
        }
        Ok(())
    }
}

pub(super) struct OutputRevocation(Mutex<bool>);

impl OutputRevocation {
    pub(super) fn new() -> Self {
        Self(Mutex::new(true))
    }

    pub(super) fn retire(&self) {
        *self.0.lock().unwrap_or_else(|p| p.into_inner()) = false;
    }

    pub(super) fn check(&self) -> Result<(), Status> {
        if !*self.0.lock().map_err(|_| Status::Internal)? {
            return Err(Status::StaleEpoch);
        }
        Ok(())
    }

    /// Keep withdrawal serialized with the platform's final publication.
    /// The original scope and action context must be live for this call.
    pub(super) unsafe fn publish(
        &self,
        original: KlLocalScope,
        action: Action,
        context: *mut c_void,
    ) -> Result<(), Status> {
        let active = self.0.lock().map_err(|_| Status::Internal)?;
        if !*active {
            return Err(Status::StaleEpoch);
        }
        let publish = original.callbacks.publish.ok_or(Status::InvalidArgument)?;
        raw_status(unsafe { publish(original.callbacks.context, action, context) })
    }
}

struct Registration {
    owner: u64,
    host: Arc<CoreHost>,
    token: SessionToken,
    name: String,
    port: OwnedOutputPort,
    revocation: OutputRevocation,
    claimed: AtomicBool,
}
impl Registration {
    fn retire(&self) {
        self.revocation.retire();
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
    r.revocation.check()?;
    if !Arc::ptr_eq(&hosts().get(r.owner).map_err(Status::from)?, &r.host) {
        return Err(Status::InvalidHandle);
    }
    r.host.session_revision(r.token).map_err(Status::from)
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
    if r.token != token {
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
        port.validate()?;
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
        let r = Arc::new(Registration {
            owner,
            host,
            token,
            name,
            port: unsafe { OwnedOutputPort::retain(port) },
            revocation: OutputRevocation::new(),
            claimed: AtomicBool::new(false),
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
    invocation: OutputInvocation,
    result: Mutex<Option<Result<(), Status>>>,
}
struct Lease<'a> {
    original: KlLocalScope,
    reg: &'a Registration,
}
unsafe extern "C" fn lease_check(raw: *mut c_void) -> u32 {
    guard(|| {
        let p = unsafe { &*raw.cast::<Lease<'_>>() };
        p.reg.revocation.check()?;
        raw_status(unsafe {
            p.original.callbacks.check.ok_or(Status::InvalidArgument)?(p.original.callbacks.context)
        })
    })
}
unsafe extern "C" fn lease_publish(raw: *mut c_void, action: Action, context: *mut c_void) -> u32 {
    guard(|| {
        let p = unsafe { &*raw.cast::<Lease<'_>>() };
        unsafe { p.reg.revocation.publish(p.original, action, context) }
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
        call.invocation.enter()?;
        validate(call.reg)?;
        let _ = unsafe { scope(destination)? };
        let lease = Lease {
            original: destination,
            reg: call.reg,
        };
        let guarded = KlLocalScope {
            descriptor: destination.descriptor,
            selected_file: std::ptr::null(),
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
                call.reg.token,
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
            invocation: OutputInvocation::new(),
            result: Mutex::new(None),
        };
        let outer = unsafe { r.port.with_scope(action, &call) };
        let result = call.result.lock().map_err(|_| Status::Internal)?.take();
        let tail = raw_status(outer)
            .and_then(|()| {
                validate(&r).and_then(|current| {
                    if current == revision {
                        Ok(())
                    } else {
                        Err(Status::Conflict)
                    }
                })
            })
            .and_then(|()| call.invocation.confirm());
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
