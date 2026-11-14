//! Owned platform leases for password-only encrypted draft recovery.
use super::*;
use crate::api::{BridgeRecoveryUnlock, BridgeRecoveryUnlockError};
use std::sync::atomic::{AtomicBool, AtomicUsize};
type RestoreAction = unsafe extern "C" fn(*mut c_void, KlLocalScope, KlLocalScope) -> u32;
#[repr(C)]
#[derive(Clone, Copy)]
pub struct KlRestoreScopePort {
    pub(super) abi_version: u32,
    pub(super) reserved: u32,
    pub(super) context: *mut c_void,
    pub(super) retain: Option<unsafe extern "C" fn(*mut c_void)>,
    pub(super) release: Option<unsafe extern "C" fn(*mut c_void)>,
    pub(super) with_scopes:
        Option<unsafe extern "C" fn(*mut c_void, RestoreAction, *mut c_void) -> u32>,
}
struct OwnedPort(KlRestoreScopePort);
unsafe impl Send for OwnedPort {}
unsafe impl Sync for OwnedPort {}
impl Drop for OwnedPort {
    fn drop(&mut self) {
        unsafe { self.0.release.expect("validated provider")(self.0.context) }
    }
}
struct PendingRestore {
    context: Arc<Context>,
    writer: u64,
    authority: u64,
    witness: vault_application::editing_authorization::EditingAuthorizationWitness,
}
struct Registration {
    pending_restore: Mutex<Option<PendingRestore>>,
    pending_authorization: Mutex<Option<editing_authorization::PendingAuthorization>>,
    confirmed_authorization: Mutex<Option<editing_authorization::PendingAuthorization>>,
    owner: u64,
    source: u64,
    host: Arc<CoreHost>,
    source_epoch: u64,
    generation: u64,
    id: [u8; 32],
    name: String,
    port: OwnedPort,
    active: AtomicBool,
    operation: Mutex<()>,
}
static PORTS: Mutex<BTreeMap<u64, Arc<Registration>>> = Mutex::new(BTreeMap::new());
pub(super) fn clear(owner: Option<u64>) {
    let removed = {
        let mut ports = PORTS.lock().unwrap_or_else(|p| p.into_inner());
        let ids: Vec<_> = ports
            .iter()
            .filter(|(_, r)| owner.is_none_or(|o| r.owner == o))
            .map(|(id, _)| *id)
            .collect();
        ids.into_iter()
            .filter_map(|id| ports.remove(&id))
            .collect::<Vec<_>>()
    };
    for r in removed {
        r.active.store(false, Ordering::SeqCst);
        withdraw(&r);
    }
}
fn cleanup_owned(p: PendingRestore) {
    // Token and writer handles are globally unique; a later epoch cannot be
    // closed by this exact receipt. Retained Context supports lost-reply cleanup
    // even after a transport context was independently removed.
    let _ = p.context.host.close_token(p.context.token);
    let removed = {
        let mut contexts = CONTEXTS.lock().unwrap_or_else(|p| p.into_inner());
        if contexts
            .get(&p.writer)
            .is_some_and(|c| Arc::ptr_eq(c, &p.context))
        {
            contexts.remove(&p.writer)
        } else {
            None
        }
    };
    platform_save_port::remove_writer(p.writer);
    let _ = p
        .context
        .host
        .save_revoke_authority(p.context.binding, p.authority);
    let _ = p.context.host.save_abandon(p.context.binding);
    drop(removed);
}
fn withdraw(r: &Registration) {
    let pending = r
        .pending_restore
        .lock()
        .unwrap_or_else(|p| p.into_inner())
        .take();
    if let Some(pending) = pending {
        cleanup_owned(pending);
    }
    editing_authorization::withdraw(r);
}
fn own_restored(r: &Registration, value: &BridgeRecoveryUnlock) -> Result<(), Status> {
    let c = context(r.owner, value.writer)?;
    if c.token
        != (SessionToken {
            handle: value.session_handle,
            epoch: value.epoch,
        })
        || !Arc::ptr_eq(&c.host, &r.host)
    {
        return Err(Status::StaleEpoch);
    }
    let state = r.host.save_status(c.binding).map_err(Status::from)?;
    let witness = r
        .host
        .prepare_editing_authorization(
            c.token,
            r.source,
            r.source_epoch,
            r.generation,
            state.revision,
            Some((c.binding, value.authority)),
        )
        .map_err(Status::from)?;
    let mut pending = r.pending_restore.lock().map_err(|_| Status::Internal)?;
    if pending.is_some() {
        return Err(Status::Conflict);
    }
    r.host
        .publish_live_editing_authorization(witness, || {
            if !r.active.load(Ordering::SeqCst)
                || !Arc::ptr_eq(&hosts().get(r.owner).map_err(Status::from)?, &r.host)
                || !Arc::ptr_eq(&context(r.owner, value.writer)?, &c)
            {
                return Err(Status::StaleEpoch);
            }
            *pending = Some(PendingRestore {
                context: c.clone(),
                writer: value.writer,
                authority: value.authority,
                witness,
            });
            Ok(())
        })
        .map_err(Status::from)?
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
        || source.epoch != r.source_epoch
        || !source.has_snapshot
        || source.read_pending
    {
        return Err(Status::StaleEpoch);
    }
    Ok(())
}
fn get(owner: u64, id: u64) -> Result<Arc<Registration>, Status> {
    let r = PORTS
        .lock()
        .map_err(|_| Status::Internal)?
        .get(&id)
        .cloned()
        .ok_or(Status::InvalidHandle)?;
    if r.owner != owner {
        return Err(Status::InvalidHandle);
    }
    validate(&r)?;
    Ok(r)
}
/// # Safety
/// ID is 32 borrowed bytes, basename <=255 UTF8 bytes. Provider synchronously
/// calls action exactly once on its calling thread while BOTH scopes are live,
/// propagates action failure, never stores action/context, and is thread-safe.
/// retain/release balance the owned registration; out is aligned writable u64.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_restore_scope_register(
    owner: u64,
    source: u64,
    id: *const u8,
    name: *const u8,
    len: usize,
    port: KlRestoreScopePort,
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
            || port.with_scopes.is_none()
        {
            return Err(Status::InvalidArgument);
        }
        let id = unsafe { identity(id)? }.bytes();
        let name = unsafe { text(name, len, 255)? }.to_owned();
        if name.is_empty() || name == "." || name == ".." || name.contains(['/', '\0']) {
            return Err(Status::InvalidArgument);
        }
        let host = host(owner)?;
        let state = host.host_snapshot().map_err(Status::from)?;
        let selected = state
            .sources
            .iter()
            .find(|s| s.handle == source)
            .ok_or(Status::InvalidHandle)?;
        if !selected.has_snapshot || selected.read_pending {
            return Err(Status::Conflict);
        }
        let source_epoch = selected.epoch;
        let generation = state.generation;
        unsafe { port.retain.expect("validated provider")(port.context) };
        let r = Arc::new(Registration {
            pending_restore: Mutex::new(None),
            pending_authorization: Mutex::new(None),
            confirmed_authorization: Mutex::new(None),
            owner,
            source,
            host,
            source_epoch,
            generation,
            id,
            name,
            port: OwnedPort(port),
            active: AtomicBool::new(true),
            operation: Mutex::new(()),
        });
        validate(&r)?;
        let handle = allocate_handle().map_err(Status::from)?;
        {
            let mut ports = PORTS.lock().map_err(|_| Status::Internal)?;
            if ports.values().filter(|p| p.owner == owner).count() >= 8 {
                return Err(Status::ResourceLimit);
            }
            ports.insert(handle, r.clone());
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
pub extern "C" fn kl_restore_scope_unregister(owner: u64, id: u64) -> u32 {
    guard(|| {
        let r = {
            let mut ports = PORTS.lock().map_err(|_| Status::Internal)?;
            if ports.get(&id).is_none_or(|r| r.owner != owner) {
                return Err(Status::InvalidHandle);
            }
            ports.remove(&id).ok_or(Status::InvalidHandle)?
        };
        r.active.store(false, Ordering::SeqCst);
        withdraw(&r);
        Ok(())
    })
}
struct Invocation<'a> {
    reg: &'a Registration,
    password: &'a str,
    count: AtomicUsize,
    thread: std::thread::ThreadId,
    result: Mutex<Option<Result<BridgeRecoveryUnlock, Status>>>,
}
fn cleanup(r: &Registration, value: &BridgeRecoveryUnlock) {
    if abandon(r.owner, value.session_handle, value.epoch, value.writer).is_err() {
        // The scope still knows the exact owner even after registry removal.
        let _ = crate::close_session_token_in(
            r.owner,
            &r.host,
            SessionToken {
                handle: value.session_handle,
                epoch: value.epoch,
            },
        );
    }
}
unsafe extern "C" fn action(raw: *mut c_void, vault: KlLocalScope, recovery: KlLocalScope) -> u32 {
    let call = unsafe { &*raw.cast::<Invocation<'_>>() };
    guard(|| {
        if call.count.fetch_add(1, Ordering::SeqCst) != 0
            || call.thread != std::thread::current().id()
        {
            return Err(Status::InvalidArgument);
        }
        let result = (|| {
            validate(call.reg)?;
            let id = RecoveryId::new(call.reg.id).map_err(Status::from)?;
            let original = unsafe { OriginalScope::borrow(vault)? };
            let file = original.bind_new(id, &call.reg.name)?;
            original.recover(&file, &call.reg.name).map_err(storage)?;
            validate(call.reg)?;
            let mut token = KlSessionToken::default();
            let mut writer = 0;
            let mut authority = 0;
            raw_status(unsafe {
                kl_local_restore(
                    call.reg.owner,
                    call.reg.source,
                    vault,
                    recovery,
                    call.reg.name.as_ptr(),
                    call.reg.name.len(),
                    call.reg.id.as_ptr(),
                    call.password.as_ptr(),
                    call.password.len(),
                    std::ptr::null(),
                    0,
                    1,
                    &mut token,
                    &mut writer,
                    &mut authority,
                )
            })?;
            let mut value = BridgeRecoveryUnlock {
                host: call.reg.owner,
                source: call.reg.source,
                session_handle: token.handle,
                epoch: token.epoch,
                vault_name: None,
                writer,
                authority,
                registration: 0,
            };
            let checked = (|| {
                validate(call.reg)?;
                let status = call.reg.host.status(token.handle).map_err(Status::from)?;
                if status.epoch != token.epoch {
                    return Err(Status::StaleEpoch);
                }
                if !status.unlocked {
                    return Err(Status::Locked);
                }
                value.vault_name = call
                    .reg
                    .host
                    .vault_name(SessionToken {
                        handle: token.handle,
                        epoch: token.epoch,
                    })
                    .map_err(Status::from)?;
                validate(call.reg)
            })();
            if let Err(e) = checked {
                cleanup(call.reg, &value);
                return Err(e);
            }
            Ok(value)
        })();
        let status = result.as_ref().map(|_| ()).map_err(|e| *e);
        *call.result.lock().map_err(|_| Status::Internal)? = Some(result);
        status
    })
}
pub(crate) fn restore(
    owner: u64,
    source: u64,
    registration: u64,
    password: &str,
) -> Result<BridgeRecoveryUnlock, BridgeRecoveryUnlockError> {
    let run = || {
        if password.len() > MAX_PASSWORD_BYTES {
            return Err(Status::ResourceLimit);
        }
        let reg = get(owner, registration)?;
        if reg.source != source {
            return Err(Status::InvalidHandle);
        }
        let _operation = reg.operation.try_lock().map_err(|_| Status::Conflict)?;
        if reg
            .pending_restore
            .lock()
            .map_err(|_| Status::Internal)?
            .is_some()
        {
            return Err(Status::Conflict);
        }
        let call = Invocation {
            reg: &reg,
            password,
            count: AtomicUsize::new(0),
            thread: std::thread::current().id(),
            result: Mutex::new(None),
        };
        let outer = unsafe {
            reg.port.0.with_scopes.expect("validated provider")(
                reg.port.0.context,
                action,
                std::ptr::from_ref(&call).cast_mut().cast(),
            )
        };
        let returned = call.result.into_inner().map_err(|_| Status::Internal)?;
        let status = validate(&reg)
            .and_then(|()| raw_status(outer))
            .and_then(|()| {
                if call.count.load(Ordering::SeqCst) == 1 {
                    Ok(())
                } else {
                    Err(Status::InvalidArgument)
                }
            });
        if let Err(e) = status {
            if let Some(Ok(value)) = &returned {
                cleanup(&reg, value)
            }
            return Err(e);
        }
        let mut value = returned.ok_or(Status::InvalidArgument)??;
        let live = reg
            .host
            .status(value.session_handle)
            .map_err(Status::from)
            .and_then(|state| {
                if state.epoch != value.epoch {
                    Err(Status::StaleEpoch)
                } else if !state.unlocked {
                    Err(Status::Locked)
                } else {
                    validate(&reg)
                }
            });
        if let Err(error) = live {
            cleanup(&reg, &value);
            return Err(error);
        }
        if let Err(error) = own_restored(&reg, &value) {
            cleanup(&reg, &value);
            return Err(error);
        }
        value.registration = registration;
        Ok(value)
    };
    run().map_err(bridge)
}
/// Transfer only the exact restore receipt after native observer installation.
/// The operation lock is never waited on: close may cancel a KDF immediately.
#[unsafe(no_mangle)]
pub extern "C" fn kl_restore_scope_unlock_claim(
    owner: u64,
    source: u64,
    registration: u64,
    token: KlSessionToken,
    writer: u64,
    authority: u64,
) -> u32 {
    guard(|| {
        let reg = get(owner, registration)?;
        if reg.source != source {
            return Err(Status::InvalidHandle);
        }
        let _operation = reg.operation.try_lock().map_err(|_| Status::Conflict)?;
        let mut pending = reg.pending_restore.lock().map_err(|_| Status::Internal)?;
        let p = pending.as_ref().ok_or(Status::NotFound)?;
        if p.writer != writer
            || p.authority != authority
            || p.context.token
                != (SessionToken {
                    handle: token.handle,
                    epoch: token.epoch,
                })
        {
            return Err(Status::StaleEpoch);
        }
        let witness = p.witness;
        let c = p.context.clone();
        reg.host
            .publish_live_editing_authorization(witness, || {
                if !reg.active.load(Ordering::SeqCst)
                    || !Arc::ptr_eq(&hosts().get(owner).map_err(Status::from)?, &reg.host)
                    || !Arc::ptr_eq(&context(owner, writer)?, &c)
                {
                    return Err(Status::StaleEpoch);
                }
                pending.take();
                Ok(())
            })
            .map_err(Status::from)?
    })
}
pub(super) fn abandon(owner: u64, session: u64, epoch: u64, writer: u64) -> Result<(), Status> {
    let c = context(owner, writer)?;
    if c.token
        != (SessionToken {
            handle: session,
            epoch,
        })
    {
        return Err(Status::StaleEpoch);
    }
    // The writer is globally unique; removal cannot touch a newer context.
    let removed = CONTEXTS
        .lock()
        .map_err(|_| Status::Internal)?
        .remove(&writer);
    platform_save_port::remove_writer(writer);
    let _ = c.host.save_revoke(c.binding);
    let _ = c.host.save_abandon(c.binding);
    drop(removed);
    crate::close_session_token_in(owner, &c.host, c.token).map_err(Status::from)
}
fn bridge(s: Status) -> BridgeRecoveryUnlockError {
    match s {
        Status::InvalidArgument => BridgeRecoveryUnlockError::InvalidArgument,
        Status::InvalidHandle => BridgeRecoveryUnlockError::InvalidHandle,
        Status::Locked => BridgeRecoveryUnlockError::Locked,
        Status::StaleEpoch => BridgeRecoveryUnlockError::StaleEpoch,
        Status::AuthenticationFailed => BridgeRecoveryUnlockError::AuthenticationFailed,
        Status::InvalidDatabase => BridgeRecoveryUnlockError::InvalidDatabase,
        Status::InvalidKeyFile => BridgeRecoveryUnlockError::InvalidKeyFile,
        Status::UnsupportedFormat => BridgeRecoveryUnlockError::UnsupportedFormat,
        Status::ResourceLimit | Status::BufferTooSmall => BridgeRecoveryUnlockError::ResourceLimit,
        Status::Conflict => BridgeRecoveryUnlockError::Conflict,
        Status::NotFound => BridgeRecoveryUnlockError::NotFound,
        Status::StorageUnavailable => BridgeRecoveryUnlockError::StorageUnavailable,
        Status::RecoveryRequired => BridgeRecoveryUnlockError::RecoveryRequired,
        Status::CommitUncertain => BridgeRecoveryUnlockError::CommitUncertain,
        _ => BridgeRecoveryUnlockError::Internal,
    }
}
pub(crate) fn abandon_typed(
    owner: u64,
    session: u64,
    epoch: u64,
    writer: u64,
) -> Result<(), BridgeRecoveryUnlockError> {
    abandon(owner, session, epoch, writer).map_err(bridge)
}

#[path = "recovery_cleanup.rs"]
mod recovery_cleanup;
pub(crate) use recovery_cleanup::cleanup as cleanup_saved_recovery_typed;

#[path = "editing_authorization.rs"]
mod editing_authorization;
pub(crate) use editing_authorization::{
    abandon as abandon_editing_authorization_typed, authorize as authorize_vault_editing_typed,
    confirm as confirm_editing_authorization_typed,
};
impl Drop for Registration {
    fn drop(&mut self) {
        withdraw(self);
    }
}

#[cfg(test)]
pub(super) use editing_authorization::kl_restore_scope_editing_check;
pub(crate) use editing_authorization::kl_restore_scope_editing_claim;
