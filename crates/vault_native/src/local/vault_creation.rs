//! Typed new-vault candidates and sealed create-only output capabilities.
use super::output_scope::KlOutputScopePort;
use super::*;
use crate::api::{
    BridgeVaultCreationError as Error, BridgeVaultCreationPhase as Phase,
    BridgeVaultCreationReceipt as Receipt,
};
use std::sync::atomic::AtomicUsize;
use vault_application::creation::{CreationError, NewVaultPhase, NewVaultTicket, PreparedNewVault};
struct Owned(KlOutputScopePort);
unsafe impl Send for Owned {}
unsafe impl Sync for Owned {}
impl Drop for Owned {
    fn drop(&mut self) {
        unsafe { self.0.release.expect("validated provider")(self.0.context) }
    }
}
struct Request {
    owner: u64,
    host: Arc<CoreHost>,
    ticket: Arc<NewVaultTicket>,
    name: String,
    plan: Mutex<Option<PreparedNewVault>>,
    target: Mutex<Option<AuthorizedFileState>>,
    operation: Mutex<()>,
}
struct Registration {
    owner: u64,
    request_id: u64,
    request: Arc<Request>,
    active: Mutex<bool>,
    verified: std::sync::atomic::AtomicBool,
    port: Owned,
}
static REQUESTS: Mutex<BTreeMap<u64, Arc<Request>>> = Mutex::new(BTreeMap::new());
static PORTS: Mutex<BTreeMap<u64, Arc<Registration>>> = Mutex::new(BTreeMap::new());
fn error(s: Status) -> Error {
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
fn creation_error(e: CreationError) -> Status {
    match e {
        CreationError::Core(e) => Status::from(e),
        CreationError::Storage(e) => storage(e),
    }
}
fn validate(r: &Registration) -> Result<(), Status> {
    if !*r.active.lock().map_err(|_| Status::Internal)? {
        return Err(Status::StaleEpoch);
    }
    if !Arc::ptr_eq(
        &hosts().get(r.owner).map_err(Status::from)?,
        &r.request.host,
    ) {
        return Err(Status::InvalidHandle);
    }
    r.request
        .host
        .check_new_vault_ticket(&r.request.ticket)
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
    validate(&r)?;
    Ok(r)
}
fn retire(r: &Registration) {
    *r.active.lock().unwrap_or_else(|p| p.into_inner()) = false;
}
pub(super) fn clear(owner: Option<u64>) {
    let removed = {
        let mut p = PORTS.lock().unwrap_or_else(|p| p.into_inner());
        let ids: Vec<_> = p
            .iter()
            .filter(|(_, r)| owner.is_none_or(|o| o == r.owner))
            .map(|(id, _)| *id)
            .collect();
        ids.into_iter()
            .filter_map(|id| p.remove(&id))
            .collect::<Vec<_>>()
    };
    for r in removed {
        retire(&r)
    }
    let removed = {
        let mut p = REQUESTS.lock().unwrap_or_else(|p| p.into_inner());
        let ids: Vec<_> = p
            .iter()
            .filter(|(_, r)| owner.is_none_or(|o| o == r.owner))
            .map(|(id, _)| *id)
            .collect();
        ids.into_iter()
            .filter_map(|id| p.remove(&id))
            .collect::<Vec<_>>()
    };
    for r in removed {
        let _ = r.host.cancel_new_vault(&r.ticket);
    }
}
/// # Safety
/// Complete synchronous ABI1 output provider and copied UTF8 basename<=255.
/// request=0 captures a new generation before asynchronous encoding; nonzero
/// rebinds the same candidate/name and retires the prior Rust registration.
/// Target identity is checked on every IO.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_creation_scope_register(
    owner: u64,
    request_id: u64,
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
        let name = unsafe { text(name, len, 255)? };
        if name.is_empty()
            || name == "."
            || name == ".."
            || name.contains(['/', '\\'])
            || name.bytes().any(|byte| byte < 0x20)
        {
            return Err(Status::InvalidArgument);
        }
        let (request_id, request) = if request_id == 0 {
            let host = host(owner)?;
            let ticket = Arc::new(host.new_vault_ticket().map_err(Status::from)?);
            let id = allocate_handle().map_err(Status::from)?;
            let request = Arc::new(Request {
                owner,
                host,
                ticket,
                name: name.to_owned(),
                plan: Mutex::new(None),
                target: Mutex::new(None),
                operation: Mutex::new(()),
            });
            let mut requests = REQUESTS.lock().map_err(|_| Status::Internal)?;
            if requests.len() >= 16 || requests.values().any(|r| r.owner == owner) {
                return Err(Status::ResourceLimit);
            }
            requests.insert(id, request.clone());
            (id, request)
        } else {
            let request = REQUESTS
                .lock()
                .map_err(|_| Status::Internal)?
                .get(&request_id)
                .cloned()
                .ok_or(Status::InvalidHandle)?;
            if request.owner != owner || request.name != name {
                return Err(Status::InvalidHandle);
            }
            request
                .host
                .check_new_vault_ticket(&request.ticket)
                .map_err(Status::from)?;
            (request_id, request)
        };
        unsafe { port.retain.expect("validated provider")(port.context) };
        let r = Arc::new(Registration {
            owner,
            request_id,
            request,
            active: Mutex::new(true),
            verified: std::sync::atomic::AtomicBool::new(false),
            port: Owned(port),
        });
        let id = allocate_handle().map_err(Status::from)?;
        let old = {
            let mut p = PORTS.lock().map_err(|_| Status::Internal)?;
            let old_ids: Vec<_> = p
                .iter()
                .filter(|(_, r)| r.owner == owner && r.request_id == request_id)
                .map(|(id, _)| *id)
                .collect();
            let old = old_ids
                .into_iter()
                .filter_map(|id| p.remove(&id))
                .collect::<Vec<_>>();
            p.insert(id, r.clone());
            old
        };
        for r in old {
            retire(&r)
        }
        if let Err(e) = validate(&r) {
            let _ = kl_creation_scope_unregister(owner, id);
            return Err(e);
        }
        unsafe { out.write(id) };
        Ok(())
    })
}
#[unsafe(no_mangle)]
pub extern "C" fn kl_creation_scope_unregister(owner: u64, registration: u64) -> u32 {
    guard(|| {
        let (r, still_owned) = {
            let mut p = PORTS.lock().map_err(|_| Status::Internal)?;
            if p.get(&registration).is_none_or(|r| r.owner != owner) {
                return Err(Status::InvalidHandle);
            }
            let r = p.remove(&registration).ok_or(Status::InvalidHandle)?;
            let still = p
                .values()
                .any(|other| other.request_id == r.request_id && other.owner == owner);
            (r, still)
        };
        retire(&r);
        if !still_owned {
            REQUESTS
                .lock()
                .map_err(|_| Status::Internal)?
                .remove(&r.request_id);
            r.request
                .host
                .cancel_new_vault(&r.request.ticket)
                .map_err(Status::from)?;
        }
        Ok(())
    })
}
fn receipt(r: &Registration, p: &PreparedNewVault) -> Receipt {
    Receipt {
        host: r.owner,
        request: r.request_id,
        registration: 0,
        phase: match p.phase() {
            NewVaultPhase::ReadyToCreate => Phase::ReadyToCreate,
            NewVaultPhase::NeedsReconciliation => Phase::NeedsReconciliation,
            NewVaultPhase::Created => Phase::Created,
        },
    }
}
pub(crate) fn query(owner: u64, registration: u64) -> Result<Receipt, Error> {
    (|| {
        let r = get(owner, registration)?;
        let p = r.request.plan.try_lock().map_err(|_| Status::Conflict)?;
        let p = p.as_ref().ok_or(Status::NotFound)?;
        p.check(&r.request.host).map_err(Status::from)?;
        validate(&r)?;
        let mut result = receipt(&r, p);
        result.registration = registration;
        Ok(result)
    })()
    .map_err(error)
}
pub(crate) fn prepare(
    owner: u64,
    registration: u64,
    title: &str,
    password: &str,
) -> Result<Receipt, Error> {
    prepare_with_codec(
        owner,
        registration,
        title,
        password,
        &vault_kdbx::NewKdbxVault,
    )
}
fn prepare_with_codec(
    owner: u64,
    registration: u64,
    title: &str,
    password: &str,
    codec: &dyn vault_application::creation::NewVaultCodec,
) -> Result<Receipt, Error> {
    (|| {
        let r = get(owner, registration)?;
        let _operation = r
            .request
            .operation
            .try_lock()
            .map_err(|_| Status::Conflict)?;
        if r.request
            .plan
            .lock()
            .map_err(|_| Status::Internal)?
            .is_some()
        {
            return Err(Status::Conflict);
        }
        let plan = r
            .request
            .host
            .prepare_new_vault(
                r.request.ticket.clone(),
                codec,
                title,
                UnlockCredentials {
                    password: Some(password),
                    keyfile: None,
                },
            )
            .map_err(creation_error)?;
        validate(&r)?;
        let mut result = receipt(&r, &plan);
        result.registration = registration;
        *r.request.plan.lock().map_err(|_| Status::Internal)? = Some(plan);
        validate(&r)?;
        Ok(result)
    })()
    .map_err(error)
}
struct Lease<'a> {
    reg: &'a Registration,
    original: KlLocalScope,
}
unsafe extern "C" fn check(raw: *mut c_void) -> u32 {
    guard(|| {
        let l = unsafe { &*raw.cast::<Lease<'_>>() };
        validate(l.reg)?;
        raw_status(unsafe {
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
        raw_status(unsafe {
            l.original.callbacks.publish.expect("validated scope")(
                l.original.callbacks.context,
                action,
                context,
            )
        })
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
    reconcile: bool,
    thread: std::thread::ThreadId,
    count: AtomicUsize,
    result: Mutex<Option<Result<(), Status>>>,
}
unsafe extern "C" fn action(raw: *mut c_void, value: KlLocalScope) -> u32 {
    guard(|| {
        let c = unsafe { &*raw.cast::<Call<'_>>() };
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
            let scoped = KlLocalScope {
                descriptor: value.descriptor,
                reserved: 0,
                callbacks: KlLocalCallbacks {
                    context: std::ptr::from_ref(&lease).cast_mut().cast(),
                    check: Some(check),
                    publish: Some(publish),
                    io_denied: Some(denied),
                },
            };
            let (fd, fence) = unsafe { scope(scoped)? };
            let mut target = c.reg.request.target.lock().map_err(|_| Status::Internal)?;
            if target.is_none() {
                *target = Some(
                    AuthorizedFileState::new(fd, &c.reg.request.name, &fence).map_err(storage)?,
                )
            }
            let state = target.as_ref().ok_or(Status::Internal)?;
            let _ = state.bind(fd, &fence).map_err(storage)?;
            let store = vault_storage::creation::NewVaultFile {
                state,
                descriptor: fd,
                name: &c.reg.request.name,
                fence: &fence,
            };
            let mut plan = c.reg.request.plan.lock().map_err(|_| Status::Internal)?;
            let plan = plan.as_mut().ok_or(Status::NotFound)?;
            plan.execute(&c.reg.request.host, &store, c.reconcile)
                .map_err(creation_error)?;
            fence.check().map_err(|_| Status::StaleEpoch)?;
            validate(c.reg)?;
            Ok(())
        })();
        let status = result.as_ref().map(|_| ()).map_err(|e| *e);
        *c.result.lock().map_err(|_| Status::Internal)? = Some(result);
        status
    })
}
pub(crate) fn run(
    owner: u64,
    request: u64,
    registration: u64,
    reconcile: bool,
) -> Result<Receipt, Error> {
    (|| {
        let r = get(owner, registration)?;
        if r.request_id != request {
            return Err(Status::InvalidHandle);
        }
        let _operation = r
            .request
            .operation
            .try_lock()
            .map_err(|_| Status::Conflict)?;
        r.verified.store(false, Ordering::SeqCst);
        let c = Call {
            reg: &r,
            reconcile,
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
        raw_status(outer)?;
        c.result
            .lock()
            .map_err(|_| Status::Internal)?
            .take()
            .ok_or(Status::InvalidArgument)??;
        validate(&r)?;
        let p = r.request.plan.lock().map_err(|_| Status::Internal)?;
        let p = p.as_ref().ok_or(Status::NotFound)?;
        let mut result = receipt(&r, p);
        result.registration = registration;
        r.verified
            .store(p.phase() == NewVaultPhase::Created, Ordering::SeqCst);
        Ok(result)
    })()
    .map_err(error)
}
pub(crate) fn cancel(owner: u64, request: u64) -> Result<(), Error> {
    (|| {
        let r = REQUESTS
            .lock()
            .map_err(|_| Status::Internal)?
            .get(&request)
            .cloned()
            .ok_or(Status::InvalidHandle)?;
        if r.owner != owner {
            return Err(Status::InvalidHandle);
        }
        r.host.cancel_new_vault(&r.ticket).map_err(Status::from)
    })()
    .map_err(error)
}
/// # Safety
/// Exact pending identity and writable byte. Success proves a fresh full-candidate
/// comparison, never merely file existence or an untrusted transport receipt.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_creation_scope_created(
    owner: u64,
    request: u64,
    registration: u64,
    out: *mut u8,
) -> u32 {
    guard(|| {
        if out.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe { out.write(0) };
        let r = get(owner, registration)?;
        if r.request_id != request {
            return Err(Status::InvalidHandle);
        }
        let _operation = r
            .request
            .operation
            .try_lock()
            .map_err(|_| Status::Conflict)?;
        if !r.verified.load(Ordering::SeqCst) {
            return Err(Status::Conflict);
        }
        let plan = r.request.plan.try_lock().map_err(|_| Status::Conflict)?;
        let plan = plan.as_ref().ok_or(Status::NotFound)?;
        plan.check(&r.request.host).map_err(Status::from)?;
        if plan.phase() != NewVaultPhase::Created {
            return Err(Status::Conflict);
        }
        validate(&r)?;
        unsafe { out.write(1) };
        Ok(())
    })
}
#[cfg(test)]
#[path = "vault_creation_tests.rs"]
mod tests;
