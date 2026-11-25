//! Owned platform leases for password-only encrypted draft recovery.
use super::*;
use crate::api::{
    BridgeRecoveryUnlock, BridgeRecoveryUnlockError, recovery_unlock_error as bridge,
};
use crate::{
    recovery_receipt::{self, Editing, Identity, Pending, Receipt},
    typed_unlock::SourceFence,
};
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
struct Registration {
    pending_restore: Pending<Arc<Context>>,
    editing: Editing<editing_authorization::PendingAuthorization>,
    fence: SourceFence,
    id: [u8; 32],
    name: String,
    port: OwnedPort,
    active: AtomicBool,
    operation: Mutex<()>,
}
static PORTS: Mutex<BTreeMap<u64, Arc<Registration>>> = Mutex::new(BTreeMap::new());
fn remove(ports: &mut BTreeMap<u64, Arc<Registration>>, id: u64) -> Option<Arc<Registration>> {
    ports.get(&id)?.active.store(false, Ordering::SeqCst);
    ports.remove(&id)
}
pub(super) fn clear(owner: Option<u64>) {
    let removed = {
        let mut ports = PORTS.lock().unwrap_or_else(|p| p.into_inner());
        let ids: Vec<_> = ports
            .iter()
            .filter(|(_, r)| owner.is_none_or(|o| r.fence.owner == o))
            .map(|(id, _)| *id)
            .collect();
        ids.into_iter()
            .filter_map(|id| remove(&mut ports, id))
            .collect::<Vec<_>>()
    };
    for r in removed {
        withdraw(&r);
    }
}
fn cleanup_owned(p: Receipt<Arc<Context>>) {
    // The retained native context identifies resources even when the bridge
    // lost the reply or another lifecycle path removed its writer.
    let _ = recovery_receipt::discard(&p.platform.host, p.identity.token, p.binding);
    let removed = {
        let mut contexts = CONTEXTS.lock().unwrap_or_else(|p| p.into_inner());
        if contexts
            .get(&p.identity.writer)
            .is_some_and(|c| Arc::ptr_eq(c, &p.platform))
        {
            contexts.remove(&p.identity.writer)
        } else {
            None
        }
    };
    platform_save_port::remove_writer(p.identity.writer);
    drop(removed);
}
fn withdraw(r: &Registration) {
    if let Some(pending) = r.pending_restore.withdraw() {
        cleanup_owned(pending);
    }
    editing_authorization::withdraw(r);
}
fn check_receipt_context(r: &Registration, writer: u64, c: &Arc<Context>) -> Result<(), Status> {
    if !r.active.load(Ordering::SeqCst)
        || !Arc::ptr_eq(&hosts().get(r.fence.owner)?, &r.fence.host)
        || !Arc::ptr_eq(&context(r.fence.owner, writer)?, c)
    {
        return Err(Status::StaleEpoch);
    }
    Ok(())
}
fn own_restored(r: &Registration, value: &BridgeRecoveryUnlock) -> Result<(), Status> {
    let c = context(r.fence.owner, value.writer)?;
    if c.token
        != (SessionToken {
            handle: value.session_handle,
            epoch: value.epoch,
        })
        || !Arc::ptr_eq(&c.host, &r.fence.host)
    {
        return Err(Status::StaleEpoch);
    }
    let state = r.fence.host.save_status(c.binding).map_err(Status::from)?;
    let witness = r
        .fence
        .host
        .prepare_editing_authorization(
            c.token,
            r.fence.source,
            r.fence.epoch,
            r.fence.generation,
            state.revision,
            Some((c.binding, value.authority)),
        )
        .map_err(Status::from)?;
    r.pending_restore.publish(
        &r.fence.host,
        Identity {
            token: c.token,
            writer: value.writer,
            authority: value.authority,
        },
        c.binding,
        witness,
        c,
        |context| check_receipt_context(r, value.writer, context),
    )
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
fn get(owner: u64, id: u64) -> Result<Arc<Registration>, Status> {
    let r = PORTS
        .lock()
        .map_err(|_| Status::Internal)?
        .get(&id)
        .cloned()
        .ok_or(Status::InvalidHandle)?;
    if r.fence.owner != owner {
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
        let fence =
            SourceFence::capture(owner, source).map_err(|error| match Status::from(error) {
                Status::NotFound => Status::Conflict,
                status => status,
            })?;
        unsafe { port.retain.expect("validated provider")(port.context) };
        let r = Arc::new(Registration {
            pending_restore: Pending::default(),
            editing: Editing::default(),
            fence,
            id,
            name,
            port: OwnedPort(port),
            active: AtomicBool::new(true),
            operation: Mutex::new(()),
        });
        let handle = allocate_handle().map_err(Status::from)?;
        {
            let mut ports = PORTS.lock().map_err(|_| Status::Internal)?;
            validate(&r)?;
            if ports.values().filter(|p| p.fence.owner == owner).count() >= 8 {
                return Err(Status::ResourceLimit);
            }
            ports.insert(handle, r.clone());
        }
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
pub extern "C" fn kl_restore_scope_unregister(owner: u64, id: u64) -> u32 {
    guard(|| {
        let r = {
            let mut ports = PORTS.lock().map_err(|_| Status::Internal)?;
            if ports.get(&id).is_none_or(|r| r.fence.owner != owner) {
                return Err(Status::InvalidHandle);
            }
            remove(&mut ports, id).ok_or(Status::InvalidHandle)?
        };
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
    if abandon(
        r.fence.owner,
        value.session_handle,
        value.epoch,
        value.writer,
    )
    .is_err()
    {
        // The scope still knows the exact owner even after registry removal.
        let _ = crate::close_session_token_in(
            r.fence.owner,
            &r.fence.host,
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
            let (token, writer, authority) = unsafe {
                restore_scoped(
                    call.reg.fence.owner,
                    call.reg.fence.source,
                    vault,
                    recovery,
                    call.reg.name.clone(),
                    id,
                    vault_application::UnlockCredentials {
                        password: Some(call.password),
                        keyfile: None,
                    },
                    Some((&call.reg.fence, &call.reg.active)),
                )
            }?;
            let mut value = BridgeRecoveryUnlock {
                host: call.reg.fence.owner,
                source: call.reg.fence.source,
                session_handle: token.handle,
                epoch: token.epoch,
                vault_name: None,
                writer,
                authority,
                registration: 0,
            };
            let checked = (|| {
                validate(call.reg)?;
                let status = call
                    .reg
                    .fence
                    .host
                    .status(token.handle)
                    .map_err(Status::from)?;
                if status.epoch != token.epoch {
                    return Err(Status::StaleEpoch);
                }
                if !status.unlocked {
                    return Err(Status::Locked);
                }
                value.vault_name = call
                    .reg
                    .fence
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
        if reg.fence.source != source {
            return Err(Status::InvalidHandle);
        }
        let _operation = reg.operation.try_lock().map_err(|_| Status::Conflict)?;
        if reg.pending_restore.contains(|_| true)? {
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
            .fence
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
fn claim_restore(
    owner: u64,
    source: u64,
    registration: u64,
    identity: Identity,
) -> Result<vault_application::editing_authorization::EditingAuthorizationWitness, Status> {
    let reg = get(owner, registration)?;
    if reg.fence.source != source {
        return Err(Status::InvalidHandle);
    }
    let _operation = reg.operation.try_lock().map_err(|_| Status::Conflict)?;
    reg.pending_restore
        .claim(&reg.fence.host, identity, |context| {
            check_receipt_context(&reg, identity.writer, context)
        })
        .map(|receipt| receipt.witness())
}

/// Validate the pending receipt before invoking the platform. Ownership stays
/// with the restore registration until the platform confirms resource setup.
pub(crate) fn check_recovery_typed(value: &BridgeRecoveryUnlock) -> Result<(), Status> {
    check_pending_restore(
        value.host,
        value.source,
        value.registration,
        Identity {
            token: SessionToken {
                handle: value.session_handle,
                epoch: value.epoch,
            },
            writer: value.writer,
            authority: value.authority,
        },
    )
}

fn check_pending_restore(
    owner: u64,
    source: u64,
    registration: u64,
    identity: Identity,
) -> Result<(), Status> {
    let reg = get(owner, registration)?;
    if reg.fence.source != source {
        return Err(Status::InvalidHandle);
    }
    let _operation = reg.operation.try_lock().map_err(|_| Status::Conflict)?;
    reg.pending_restore
        .check(&reg.fence.host, identity, |context| {
            check_receipt_context(&reg, identity.writer, context)
        })
}

#[unsafe(no_mangle)]
pub extern "C" fn kl_restore_scope_unlock_check(
    owner: u64,
    source: u64,
    registration: u64,
    token: KlSessionToken,
    writer: u64,
    authority: u64,
) -> u32 {
    guard(|| {
        check_pending_restore(
            owner,
            source,
            registration,
            Identity {
                token: SessionToken {
                    handle: token.handle,
                    epoch: token.epoch,
                },
                writer,
                authority,
            },
        )
    })
}

pub(crate) fn claim_recovery_typed(
    value: &BridgeRecoveryUnlock,
) -> Result<vault_application::editing_authorization::EditingAuthorizationWitness, Status> {
    claim_restore(
        value.host,
        value.source,
        value.registration,
        Identity {
            token: SessionToken {
                handle: value.session_handle,
                epoch: value.epoch,
            },
            writer: value.writer,
            authority: value.authority,
        },
    )
}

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
        claim_restore(
            owner,
            source,
            registration,
            Identity {
                token: SessionToken {
                    handle: token.handle,
                    epoch: token.epoch,
                },
                writer,
                authority,
            },
        )
        .map(|_| ())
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
    claim_typed as claim_editing_authorization_typed,
    confirm as confirm_editing_authorization_typed,
};
impl Drop for Registration {
    fn drop(&mut self) {
        withdraw(self);
    }
}

#[cfg(test)]
pub(super) use editing_authorization::kl_restore_scope_editing_check;
#[cfg(test)]
pub(super) use editing_authorization::kl_restore_scope_editing_claim;
