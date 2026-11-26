//! Private recovery metadata reads bound to Core's encrypted source snapshot.
use super::*;
use crate::api::{BridgeRecoveryDisposition, BridgeRecoveryState, BridgeRecoveryStateError};
use crate::{
    recovery_directory::ScopedSourceIdentity, recovery_inspection, typed_unlock::SourceFence,
};
use std::sync::atomic::{AtomicBool, AtomicUsize};
type ReadAction = unsafe extern "C" fn(*mut c_void, KlLocalScope) -> u32;
#[repr(C)]
#[derive(Clone, Copy)]
pub struct KlRecoveryReadScopePort {
    pub(super) abi_version: u32,
    pub(super) reserved: u32,
    pub(super) context: *mut c_void,
    pub(super) retain: Option<unsafe extern "C" fn(*mut c_void)>,
    pub(super) release: Option<unsafe extern "C" fn(*mut c_void)>,
    pub(super) with_scope:
        Option<unsafe extern "C" fn(*mut c_void, ReadAction, *mut c_void) -> u32>,
}
struct Owned(KlRecoveryReadScopePort);
unsafe impl Send for Owned {}
unsafe impl Sync for Owned {}
impl Drop for Owned {
    fn drop(&mut self) {
        unsafe { self.0.release.expect("validated provider")(self.0.context) }
    }
}
struct Registration {
    fence: SourceFence,
    id: RecoveryId,
    active: AtomicBool,
    port: Owned,
    operation: Mutex<()>,
}
static PORTS: Mutex<BTreeMap<u64, Arc<Registration>>> = Mutex::new(BTreeMap::new());
fn remove(ports: &mut BTreeMap<u64, Arc<Registration>>, id: u64) -> Option<Arc<Registration>> {
    let r = ports.get(&id)?;
    r.active.store(false, Ordering::SeqCst);
    ports.remove(&id)
}
pub(super) fn clear(owner: Option<u64>) {
    let removed = {
        let mut ports = PORTS.lock().unwrap_or_else(|p| p.into_inner());
        let ids: Vec<_> = ports
            .iter()
            .filter(|(_, r)| owner.is_none_or(|h| h == r.fence.owner))
            .map(|(id, _)| *id)
            .collect();
        ids.into_iter()
            .filter_map(|id| remove(&mut ports, id))
            .collect::<Vec<_>>()
    };
    drop(removed);
}
fn validate(r: &Registration) -> Result<(), Status> {
    if !r.active.load(Ordering::SeqCst) {
        return Err(Status::StaleEpoch);
    }
    r.fence.check(None)?;
    if !r.active.load(Ordering::SeqCst) {
        return Err(Status::StaleEpoch);
    }
    Ok(())
}
/// # Safety
/// ID32, complete synchronous owned provider and aligned writable zeroed output.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_recovery_read_scope_register(
    owner: u64,
    source: u64,
    id: *const u8,
    port: KlRecoveryReadScopePort,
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
        let fence = SourceFence::capture(owner, source)?;
        unsafe { port.retain.expect("validated provider")(port.context) };
        let r = Arc::new(Registration {
            fence,
            id,
            active: AtomicBool::new(true),
            port: Owned(port),
            operation: Mutex::new(()),
        });
        let handle = allocate_handle().map_err(Status::from)?;
        let old = {
            let mut ports = PORTS.lock().map_err(|_| Status::Internal)?;
            validate(&r)?;
            if ports.len() >= 16 && !ports.values().any(|p| p.fence.owner == owner) {
                return Err(Status::ResourceLimit);
            }
            let ids: Vec<_> = ports
                .iter()
                .filter(|(_, p)| p.fence.owner == owner)
                .map(|(id, _)| *id)
                .collect();
            let old = ids
                .into_iter()
                .filter_map(|id| remove(&mut ports, id))
                .collect::<Vec<_>>();
            ports.insert(handle, r.clone());
            old
        };
        drop(old);
        if let Err(e) = validate(&r) {
            let removed = {
                let mut ports = PORTS.lock().map_err(|_| Status::Internal)?;
                remove(&mut ports, handle)
            };
            drop(removed);
            return Err(e);
        }
        unsafe { out.write(handle) };
        Ok(())
    })
}
#[unsafe(no_mangle)]
pub extern "C" fn kl_recovery_read_scope_unregister(owner: u64, id: u64) -> u32 {
    guard(|| {
        let r = {
            let mut ports = PORTS.lock().map_err(|_| Status::Internal)?;
            if ports.get(&id).is_none_or(|r| r.fence.owner != owner) {
                return Err(Status::InvalidHandle);
            }
            remove(&mut ports, id).ok_or(Status::InvalidHandle)?
        };
        drop(r);
        Ok(())
    })
}
struct Call<'a> {
    reg: &'a Registration,
    observed: &'a [u8],
    thread: std::thread::ThreadId,
    count: AtomicUsize,
    result: Mutex<Option<Result<BridgeRecoveryDisposition, Status>>>,
}
unsafe extern "C" fn action(raw: *mut c_void, recovery: KlLocalScope) -> u32 {
    let call = unsafe { &*raw.cast::<Call<'_>>() };
    guard(|| {
        if call.count.fetch_add(1, Ordering::SeqCst) != 0
            || call.thread != std::thread::current().id()
        {
            return Err(Status::InvalidArgument);
        }
        let result = (|| {
            validate(call.reg)?;
            let (fd, fence) = unsafe { scope(recovery)? };
            let state = RecoveryFileState::new(fd, call.reg.id, &fence).map_err(storage)?;
            let store = state.bind(fd, &fence).map_err(storage)?;
            let (disposition, _) = inspect_recovery_record(&store, call.reg.id, call.observed)?;
            fence.check().map_err(|_| Status::StaleEpoch)?;
            Ok(disposition)
        })();
        let status = result.as_ref().map(|_| ()).map_err(|e| *e);
        *call.result.lock().map_err(|_| Status::Internal)? = Some(result);
        status
    })
}
pub(crate) fn query_recovery_state_typed(
    owner: u64,
    source: u64,
    registration: u64,
) -> Result<BridgeRecoveryState, BridgeRecoveryStateError> {
    let reg = PORTS
        .lock()
        .map_err(|_| BridgeRecoveryStateError::Internal)?
        .get(&registration)
        .filter(|reg| reg.fence.owner == owner && reg.fence.source == source)
        .cloned()
        .ok_or(BridgeRecoveryStateError::InvalidHandle)?;
    let _operation = reg
        .operation
        .try_lock()
        .map_err(|_| BridgeRecoveryStateError::Conflict)?;
    let scope = ScopedSourceIdentity {
        owner,
        source,
        registration,
        epoch: reg.fence.epoch,
        generation: reg.fence.generation,
    };
    recovery_inspection::query(
        &reg.fence.host,
        scope,
        || validate(&reg),
        |observed| {
            let call = Call {
                reg: &reg,
                observed,
                thread: std::thread::current().id(),
                count: AtomicUsize::new(0),
                result: Mutex::new(None),
            };
            let outer = unsafe {
                reg.port.0.with_scope.expect("validated provider")(
                    reg.port.0.context,
                    action,
                    std::ptr::from_ref(&call).cast_mut().cast(),
                )
            };
            raw_status(outer)?;
            if call.count.load(Ordering::SeqCst) != 1 {
                return Err(Status::InvalidArgument);
            }
            call.result
                .into_inner()
                .map_err(|_| Status::Internal)?
                .ok_or(Status::InvalidArgument)?
        },
    )
}
