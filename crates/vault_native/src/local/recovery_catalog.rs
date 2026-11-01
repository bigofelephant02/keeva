//! Bounded platform locator pages; Rust validates encrypted drafts without repair.
use super::recovery_read::KlRecoveryReadScopePort;
use super::*;
use crate::api::{
    BridgeRecoveryCatalogError as Error, BridgeRecoveryCatalogItem as Item,
    BridgeRecoveryCatalogPage as Page,
};
use std::sync::atomic::{AtomicUsize, Ordering};
#[repr(C)]
#[derive(Clone, Copy)]
pub struct KlRecoveryCatalogCandidate {
    pub source_id: [u8; 32],
    pub name: *const u8,
    pub name_len: usize,
}
struct Candidate {
    id: RecoveryId,
    name: String,
}
struct Owned(KlRecoveryReadScopePort);
unsafe impl Send for Owned {}
unsafe impl Sync for Owned {}
impl Drop for Owned {
    fn drop(&mut self) {
        unsafe { self.0.release.expect("validated provider")(self.0.context) }
    }
}
type SourceStamp = Vec<(u64, u64, bool, bool)>;
struct Registration {
    owner: u64,
    host: Arc<CoreHost>,
    generation: u64,
    sources: SourceStamp,
    candidates: Vec<Candidate>,
    offset: u64,
    next: Option<u64>,
    port: Owned,
    active: Mutex<bool>,
    operation: Mutex<()>,
    successful: Mutex<Option<Vec<[u8; 32]>>>,
}
static PORTS: Mutex<BTreeMap<u64, Arc<Registration>>> = Mutex::new(BTreeMap::new());
fn stamp(host: &CoreHost) -> Result<(u64, SourceStamp), Status> {
    let s = host.host_snapshot().map_err(Status::from)?;
    Ok((
        s.generation,
        s.sources
            .into_iter()
            .map(|s| (s.handle, s.epoch, s.has_snapshot, s.read_pending))
            .collect(),
    ))
}
fn validate(r: &Registration) -> Result<(), Status> {
    if !*r.active.lock().map_err(|_| Status::Internal)? {
        return Err(Status::StaleEpoch);
    }
    if !Arc::ptr_eq(&hosts().get(r.owner).map_err(Status::from)?, &r.host) {
        return Err(Status::InvalidHandle);
    }
    let (generation, sources) = stamp(&r.host)?;
    if generation != r.generation || sources != r.sources {
        return Err(Status::StaleEpoch);
    }
    Ok(())
}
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
/// # Safety
/// Borrowed candidates/count<=20 and UTF8 names are valid through registration;
/// copied before return. Provider ABI1 owned synchronous exact-once/thread scope.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_recovery_catalog_scope_register(
    owner: u64,
    candidates: *const KlRecoveryCatalogCandidate,
    count: usize,
    offset: u64,
    next: u64,
    port: KlRecoveryReadScopePort,
    out: *mut u64,
) -> u32 {
    guard(|| {
        if out.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe { out.write(0) };
        if count > 20 || offset > 8192 {
            return Err(Status::ResourceLimit);
        }
        if offset
            .checked_add(count as u64)
            .is_none_or(|end| end > 8192)
        {
            return Err(Status::ResourceLimit);
        }
        if count != 0 && candidates.is_null() {
            return Err(Status::InvalidArgument);
        }
        let next = if next == u64::MAX {
            None
        } else {
            if count == 0
                || next
                    != offset
                        .checked_add(count as u64)
                        .ok_or(Status::ResourceLimit)?
                || next > 8192
            {
                return Err(Status::InvalidArgument);
            }
            Some(next)
        };
        if port.abi_version != 1
            || port.reserved != 0
            || port.retain.is_none()
            || port.release.is_none()
            || port.with_scope.is_none()
        {
            return Err(Status::InvalidArgument);
        }
        let raw = if count == 0 {
            &[][..]
        } else {
            unsafe { std::slice::from_raw_parts(candidates, count) }
        };
        let mut owned = Vec::with_capacity(count);
        let mut ids = std::collections::BTreeSet::new();
        for c in raw {
            let id = RecoveryId::new(c.source_id).map_err(Status::from)?;
            if !ids.insert(c.source_id) {
                return Err(Status::InvalidArgument);
            }
            let name = unsafe { text(c.name, c.name_len, 255)? };
            if name.is_empty()
                || name == "."
                || name == ".."
                || name
                    .chars()
                    .any(|c| c.is_control() || c == '/' || c == '\\')
            {
                return Err(Status::InvalidArgument);
            }
            owned.push(Candidate {
                id,
                name: name.to_owned(),
            });
        }
        let host = host(owner)?;
        let (generation, sources) = stamp(&host)?;
        unsafe { port.retain.expect("validated provider")(port.context) };
        let r = Arc::new(Registration {
            owner,
            host,
            generation,
            sources,
            candidates: owned,
            offset,
            next,
            port: Owned(port),
            active: Mutex::new(true),
            operation: Mutex::new(()),
            successful: Mutex::new(None),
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
            *old.active.lock().map_err(|_| Status::Internal)? = false;
        }
        if let Err(e) = validate(&r) {
            let _ = kl_recovery_catalog_scope_unregister(owner, registration);
            return Err(e);
        }
        unsafe { out.write(registration) };
        Ok(())
    })
}
#[unsafe(no_mangle)]
pub extern "C" fn kl_recovery_catalog_scope_unregister(owner: u64, id: u64) -> u32 {
    guard(|| {
        let r = {
            let mut ports = PORTS.lock().map_err(|_| Status::Internal)?;
            if ports.get(&id).is_none_or(|r| r.owner != owner) {
                return Err(Status::InvalidHandle);
            }
            ports.remove(&id).ok_or(Status::InvalidHandle)?
        };
        *r.active.lock().map_err(|_| Status::Internal)? = false;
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
unsafe extern "C" fn refuse_write(_: *mut c_void, _: Action, _: *mut c_void) -> u32 {
    Status::InvalidArgument as u32
}
type CatalogItems = (Vec<Item>, Option<u64>);
struct Call<'a> {
    reg: &'a Registration,
    thread: std::thread::ThreadId,
    count: AtomicUsize,
    result: Mutex<Option<Result<CatalogItems, Status>>>,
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
            let lease = Lease {
                reg: c.reg,
                original: value,
            };
            let guarded = KlLocalScope {
                descriptor: value.descriptor,
                reserved: 0,
                callbacks: KlLocalCallbacks {
                    context: std::ptr::from_ref(&lease).cast_mut().cast(),
                    check: Some(check),
                    publish: Some(refuse_write),
                    io_denied: value
                        .callbacks
                        .io_denied
                        .map(|_| denied as unsafe extern "C" fn(*mut c_void)),
                },
            };
            let (fd, fence) = unsafe { scope(guarded)? };
            let known = c.reg.candidates.iter().map(|c| c.id).collect::<Vec<_>>();
            let inspection =
                vault_storage::recovery::RecoveryCatalogInspection::open(fd, &fence, &known)
                    .map_err(storage)?;
            let pending = inspection.pending_source();
            let supplemental = c.reg.offset == 0
                && pending.is_some_and(|id| !c.reg.candidates.iter().any(|c| c.id == id));
            let take = if supplemental && c.reg.candidates.len() == 20 {
                19
            } else {
                c.reg.candidates.len()
            };
            let next = if take < c.reg.candidates.len() {
                Some(c.reg.offset + take as u64)
            } else {
                c.reg.next
            };
            let mut items = Vec::with_capacity(20);
            if supplemental {
                items.push(Item {
                    source_id: pending.ok_or(Status::Internal)?.bytes().to_vec(),
                    name: "未命名密码库".into(),
                    unavailable: true,
                });
            }
            for candidate in c.reg.candidates.iter().take(take) {
                validate(c.reg)?;
                if pending == Some(candidate.id) {
                    if c.reg.offset == 0 {
                        items.push(Item {
                            source_id: candidate.id.bytes().to_vec(),
                            name: candidate.name.clone(),
                            unavailable: true,
                        });
                    }
                    continue;
                }
                let observed = inspection.read(candidate.id);
                fence.check().map_err(|_| Status::StaleEpoch)?;
                match observed {
                    Ok(_) => items.push(Item {
                        source_id: candidate.id.bytes().to_vec(),
                        name: candidate.name.clone(),
                        unavailable: false,
                    }),
                    Err(StorageError::NotFound) => {}
                    Err(StorageError::Conflict) => return Err(Status::Conflict),
                    Err(_) => items.push(Item {
                        source_id: candidate.id.bytes().to_vec(),
                        name: candidate.name.clone(),
                        unavailable: true,
                    }),
                }
            }
            inspection.check().map_err(storage)?;
            fence.check().map_err(|_| Status::StaleEpoch)?;
            validate(c.reg)?;
            Ok((items, next))
        })();
        let status = result.as_ref().map(|_| ()).map_err(|e| *e);
        *c.result.lock().map_err(|_| Status::Internal)? = Some(result);
        status
    })
}
unsafe extern "C" fn denied(raw: *mut c_void) {
    let l = unsafe { &*raw.cast::<Lease<'_>>() };
    if let Some(f) = l.original.callbacks.io_denied {
        unsafe { f(l.original.callbacks.context) }
    }
}
fn error(e: Status) -> Error {
    match e {
        Status::InvalidArgument => Error::InvalidArgument,
        Status::InvalidHandle => Error::InvalidHandle,
        Status::Locked | Status::StaleEpoch => Error::StaleEpoch,
        Status::ResourceLimit | Status::BufferTooSmall => Error::ResourceLimit,
        Status::StorageUnavailable => Error::StorageUnavailable,
        Status::RecoveryRequired | Status::NotFound => Error::RecoveryRequired,
        Status::Conflict => Error::StaleEpoch,
        _ => Error::Internal,
    }
}
pub(crate) fn query(owner: u64, registration: u64) -> Result<Page, Error> {
    (|| {
        let r = PORTS
            .lock()
            .map_err(|_| Status::Internal)?
            .get(&registration)
            .cloned()
            .ok_or(Status::InvalidHandle)?;
        if r.owner != owner {
            return Err(Status::InvalidHandle);
        }
        let _operation = r.operation.try_lock().map_err(|_| Status::StaleEpoch)?;
        r.successful.lock().map_err(|_| Status::Internal)?.take();
        validate(&r)?;
        let c = Call {
            reg: &r,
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
        backup_read::raw_status(outer)?;
        if c.count.load(Ordering::SeqCst) != 1 {
            return Err(Status::InvalidArgument);
        }
        let (items, next) = c
            .result
            .lock()
            .map_err(|_| Status::Internal)?
            .take()
            .ok_or(Status::InvalidArgument)??;
        validate(&r)?;
        let ids = items
            .iter()
            .map(|item| {
                item.source_id
                    .as_slice()
                    .try_into()
                    .map_err(|_| Status::Internal)
            })
            .collect::<Result<Vec<[u8; 32]>, _>>()?;
        *r.successful.lock().map_err(|_| Status::Internal)? = Some(ids);
        Ok(Page {
            host: owner,
            registration,
            generation: r.generation,
            offset: r.offset,
            next_offset: next,
            items,
        })
    })()
    .map_err(error)
}

/// # Safety
/// Output has capacity*32 writable bytes (capacity<=20), count is writable.
/// Only a fully successful query's opaque IDs are exported, never classification.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_recovery_catalog_selection_ids(
    owner: u64,
    registration: u64,
    out: *mut u8,
    capacity: usize,
    count: *mut u32,
) -> u32 {
    guard(|| {
        if count.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe { count.write(0) };
        if capacity > 20 {
            return Err(Status::ResourceLimit);
        }
        if capacity > 0 && out.is_null() {
            return Err(Status::InvalidArgument);
        }
        if capacity > 0 {
            unsafe { std::ptr::write_bytes(out, 0, capacity * 32) }
        };
        let r = PORTS
            .lock()
            .map_err(|_| Status::Internal)?
            .get(&registration)
            .cloned()
            .ok_or(Status::InvalidHandle)?;
        if r.owner != owner {
            return Err(Status::InvalidHandle);
        }
        let _operation = r.operation.try_lock().map_err(|_| Status::Conflict)?;
        validate(&r)?;
        let ids = r
            .successful
            .lock()
            .map_err(|_| Status::Internal)?
            .clone()
            .ok_or(Status::Conflict)?;
        if capacity < ids.len() {
            return Err(Status::BufferTooSmall);
        }
        validate(&r)?;
        for (i, id) in ids.iter().enumerate() {
            unsafe { std::ptr::copy_nonoverlapping(id.as_ptr(), out.add(i * 32), 32) }
        }
        if let Err(error) = validate(&r) {
            if capacity > 0 {
                unsafe { std::ptr::write_bytes(out, 0, capacity * 32) }
            };
            return Err(error);
        }
        unsafe { count.write(ids.len() as u32) };
        Ok(())
    })
}

#[cfg(test)]
#[path = "recovery_catalog_tests.rs"]
mod tests;
