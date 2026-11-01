//! Private recovery metadata reads bound to Core's encrypted source snapshot.
use super::*;
use crate::api::{BridgeRecoveryDisposition, BridgeRecoveryState, BridgeRecoveryStateError};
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
    owner: u64,
    source: u64,
    host: Arc<CoreHost>,
    epoch: u64,
    generation: u64,
    id: RecoveryId,
    active: AtomicBool,
    port: Owned,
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
        r.active.store(false, Ordering::SeqCst);
    }
}
fn validate(r: &Registration) -> Result<(), Status> {
    if !r.active.load(Ordering::SeqCst) {
        return Err(Status::StaleEpoch);
    }
    if !Arc::ptr_eq(&hosts().get(r.owner).map_err(Status::from)?, &r.host) {
        return Err(Status::InvalidHandle);
    }
    let state = r.host.host_snapshot().map_err(Status::from)?;
    let source = state
        .sources
        .iter()
        .find(|s| s.handle == r.source)
        .ok_or(Status::StaleEpoch)?;
    if state.generation != r.generation
        || source.epoch != r.epoch
        || source.read_pending
        || !source.has_snapshot
    {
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
        let host = host(owner)?;
        let state = host.host_snapshot().map_err(Status::from)?;
        let selected = state
            .sources
            .iter()
            .find(|s| s.handle == source)
            .ok_or(Status::InvalidHandle)?;
        if selected.read_pending {
            return Err(Status::Conflict);
        }
        if !selected.has_snapshot {
            return Err(Status::NotFound);
        }
        let epoch = selected.epoch;
        let generation = state.generation;
        unsafe { port.retain.expect("validated provider")(port.context) };
        let r = Arc::new(Registration {
            owner,
            source,
            host,
            epoch,
            generation,
            id,
            active: AtomicBool::new(true),
            port: Owned(port),
            operation: Mutex::new(()),
        });
        validate(&r)?;
        let handle = allocate_handle().map_err(Status::from)?;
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
            ports.insert(handle, r.clone());
            old
        };
        for old in old {
            old.active.store(false, Ordering::SeqCst);
        }
        if let Err(e) = validate(&r) {
            let removed = PORTS.lock().map_err(|_| Status::Internal)?.remove(&handle);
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
            if ports.get(&id).is_none_or(|r| r.owner != owner) {
                return Err(Status::InvalidHandle);
            }
            ports.remove(&id).ok_or(Status::InvalidHandle)?
        };
        r.active.store(false, Ordering::SeqCst);
        Ok(())
    })
}
struct Call<'a> {
    reg: &'a Registration,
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
            call.reg
                .host
                .with_source_snapshot(
                    call.reg.source,
                    call.reg.epoch,
                    call.reg.generation,
                    |cipher| {
                        let (fd, fence) = unsafe { scope(recovery)? };
                        let state =
                            RecoveryFileState::new(fd, call.reg.id, &fence).map_err(storage)?;
                        let store = state.bind(fd, &fence).map_err(storage)?;
                        let disposition = match store.read() {
                            Ok(blob) => match blob.disposition(call.reg.id, cipher) {
                                Ok(RecoveryDisposition::Unsaved) => {
                                    BridgeRecoveryDisposition::Unsaved
                                }
                                Ok(RecoveryDisposition::AlreadySaved) => {
                                    BridgeRecoveryDisposition::AlreadySaved
                                }
                                Err(StorageError::Conflict) => BridgeRecoveryDisposition::Conflict,
                                Err(e) => return Err(storage(e)),
                            },
                            Err(StorageError::NotFound) => BridgeRecoveryDisposition::None,
                            Err(e) => return Err(storage(e)),
                        };
                        fence.check().map_err(|_| Status::StaleEpoch)?;
                        validate(call.reg)?;
                        Ok(disposition)
                    },
                )
                .map_err(Status::from)?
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
    let run = || {
        let reg = PORTS
            .lock()
            .map_err(|_| Status::Internal)?
            .get(&registration)
            .cloned()
            .ok_or(Status::InvalidHandle)?;
        if reg.owner != owner || reg.source != source {
            return Err(Status::InvalidHandle);
        }
        validate(&reg)?;
        let _operation = reg.operation.try_lock().map_err(|_| Status::Conflict)?;
        let call = Call {
            reg: &reg,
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
        validate(&reg)?;
        backup_read::raw_status(outer)?;
        if call.count.load(Ordering::SeqCst) != 1 {
            return Err(Status::InvalidArgument);
        }
        let disposition = call
            .result
            .into_inner()
            .map_err(|_| Status::Internal)?
            .ok_or(Status::InvalidArgument)??;
        validate(&reg)?;
        Ok(BridgeRecoveryState {
            host: owner,
            source,
            source_epoch: reg.epoch,
            registration,
            disposition,
        })
    };
    run().map_err(|e| match e {
        Status::InvalidArgument => BridgeRecoveryStateError::InvalidArgument,
        Status::InvalidHandle => BridgeRecoveryStateError::InvalidHandle,
        Status::Locked => BridgeRecoveryStateError::Locked,
        Status::StaleEpoch => BridgeRecoveryStateError::StaleEpoch,
        Status::Conflict => BridgeRecoveryStateError::Conflict,
        Status::NotFound => BridgeRecoveryStateError::NotFound,
        Status::ResourceLimit | Status::BufferTooSmall => BridgeRecoveryStateError::ResourceLimit,
        Status::StorageUnavailable => BridgeRecoveryStateError::StorageUnavailable,
        Status::RecoveryRequired => BridgeRecoveryStateError::RecoveryRequired,
        _ => BridgeRecoveryStateError::Internal,
    })
}
