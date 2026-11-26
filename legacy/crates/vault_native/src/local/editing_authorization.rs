//! Fresh-grant binding/reauthorization; pending results owned by the scope.
use super::*;
use crate::api::editing_authorization_error as bridge;
use crate::api::{BridgeEditingAuthorization, BridgeEditingAuthorizationError};
use crate::recovery_receipt::{EditingStep, Identity};
use vault_application::editing_authorization::EditingAuthorizationWitness;
#[derive(Clone)]
pub(super) struct PendingAuthorization {
    context: Arc<Context>,
    writer: u64,
    authority: u64,
    reused: bool,
}
impl PendingAuthorization {
    fn identity(&self) -> Identity {
        Identity {
            token: self.context.token,
            writer: self.writer,
            authority: self.authority,
        }
    }
}
fn abandon_pending(p: PendingAuthorization) -> Result<(), Status> {
    let detached = match p.context.host.abandon_editing_authorization(
        p.context.binding,
        p.context.token,
        p.authority,
        p.reused,
    ) {
        Ok(detached) => detached,
        Err(vault_domain::CoreError::InvalidHandle)
            if !p.reused && p.context.host.host_snapshot().is_err() =>
        {
            true
        }
        Err(error) => return Err(Status::from(error)),
    };
    platform_save_port::remove_authority(p.writer, p.authority);
    if detached {
        let removed = {
            let mut contexts = CONTEXTS.lock().map_err(|_| Status::Internal)?;
            if contexts
                .get(&p.writer)
                .is_some_and(|c| Arc::ptr_eq(c, &p.context))
            {
                contexts.remove(&p.writer)
            } else {
                None
            }
        };
        drop(removed);
    }
    Ok(())
}
pub(super) fn withdraw(reg: &Registration) {
    if let Some(pending) = reg.editing.withdraw() {
        let _ = abandon_pending(pending);
    }
}
fn check(reg: &Registration, w: EditingAuthorizationWitness) -> Result<(), Status> {
    if !reg.active.load(Ordering::SeqCst) {
        return Err(Status::StaleEpoch);
    }
    if !Arc::ptr_eq(
        &hosts().get(reg.fence.owner).map_err(Status::from)?,
        &reg.fence.host,
    ) {
        return Err(Status::InvalidHandle);
    }
    reg.fence
        .host
        .check_editing_authorization(w)
        .map_err(Status::from)
}
struct Call<'a> {
    reg: &'a Registration,
    token: SessionToken,
    previous: Option<(u64, u64)>,
    witness: Mutex<EditingAuthorizationWitness>,
    published: AtomicBool,
    count: AtomicUsize,
    thread: std::thread::ThreadId,
    result: Mutex<Option<Result<BridgeEditingAuthorization, Status>>>,
}
struct Lease<'a> {
    original: KlLocalScope,
    call: &'a Call<'a>,
}
unsafe extern "C" fn lease_check(raw: *mut c_void) -> u32 {
    guard(|| {
        let p = unsafe { &*raw.cast::<Lease<'_>>() };
        let w = *p.call.witness.lock().map_err(|_| Status::Internal)?;
        check(p.call.reg, w)?;
        raw_status(unsafe {
            p.original.callbacks.check.ok_or(Status::InvalidArgument)?(p.original.callbacks.context)
        })
    })
}
unsafe extern "C" fn lease_publish(raw: *mut c_void, action: Action, context: *mut c_void) -> u32 {
    guard(|| {
        let p = unsafe { &*raw.cast::<Lease<'_>>() };
        let w = *p.call.witness.lock().map_err(|_| Status::Internal)?;
        if !p.call.reg.active.load(Ordering::SeqCst) {
            return Err(Status::StaleEpoch);
        }
        let code = p
            .call
            .reg
            .fence
            .host
            .publish_editing_authorization(w, || {
                if !p.call.reg.active.load(Ordering::SeqCst) {
                    return Status::StaleEpoch as u32;
                }
                p.call.published.store(true, Ordering::SeqCst);
                unsafe {
                    p.original.callbacks.publish.expect("validated scope")(
                        p.original.callbacks.context,
                        action,
                        context,
                    )
                }
            })
            .map_err(Status::from)?;
        raw_status(code)
    })
}
unsafe extern "C" fn lease_denied(raw: *mut c_void) {
    let p = unsafe { &*raw.cast::<Lease<'_>>() };
    if let Some(f) = p.original.callbacks.io_denied {
        unsafe { f(p.original.callbacks.context) }
    }
}
impl Lease<'_> {
    fn borrowed(&self) -> KlLocalScope {
        KlLocalScope {
            descriptor: self.original.descriptor,
            selected_file: self.original.selected_file,
            reserved: 0,
            callbacks: KlLocalCallbacks {
                context: std::ptr::from_ref(self).cast_mut().cast(),
                check: Some(lease_check),
                publish: Some(lease_publish),
                io_denied: Some(lease_denied),
            },
        }
    }
}
fn run(
    call: &Call<'_>,
    vault: KlLocalScope,
    recovery: KlLocalScope,
) -> Result<BridgeEditingAuthorization, Status> {
    let initial = *call.witness.lock().map_err(|_| Status::Internal)?;
    check(call.reg, initial)?;
    let _ = unsafe { OriginalScope::borrow(vault)? };
    let _ = unsafe { scope(recovery)? };
    let v = Lease {
        original: vault,
        call,
    };
    let r = Lease {
        original: recovery,
        call,
    };
    let (writer, authority, receipt, c, reused) =
        if let Some((writer, oldauthority)) = call.previous {
            let c = context(call.reg.fence.owner, writer)?;
            if c.token != call.token
                || c.id.bytes() != call.reg.id
                || c.name != call.reg.name
                || !Arc::ptr_eq(&c.host, &call.reg.fence.host)
            {
                return Err(Status::StaleEpoch);
            }
            c.host
                .revoke_editing_authorization(initial)
                .map_err(Status::from)?;
            platform_save_port::remove_authority(writer, oldauthority);
            let reconciled = unsafe { reconcile_context(&c, v.borrowed(), Some(initial)) }?
                .ok_or(Status::Internal)?;
            *call.witness.lock().map_err(|_| Status::Internal)? = reconciled.witness;
            let (authority, receipt) =
                unsafe { reauthorize_context(&c, writer, v.borrowed(), Some(reconciled.witness)) }?;
            (writer, authority, receipt.ok_or(Status::Internal)?, c, true)
        } else {
            let mut writer = 0;
            let mut authority = 0;
            raw_status(unsafe {
                kl_local_bind(
                    call.reg.fence.owner,
                    KlSessionToken {
                        handle: call.token.handle,
                        epoch: call.token.epoch,
                    },
                    v.borrowed(),
                    r.borrowed(),
                    call.reg.name.as_ptr(),
                    call.reg.name.len(),
                    call.reg.id.as_ptr(),
                    &mut writer,
                    &mut authority,
                )
            })?;
            let c = context(call.reg.fence.owner, writer)?;
            // Register cleanup BEFORE any subsequent check can fail or lose a receipt.
            let pending = PendingAuthorization {
                context: c.clone(),
                writer,
                authority,
                reused: false,
            };
            if let Err(error) = call.reg.editing.prepare(pending.clone(), || {
                check_receipt_context(call.reg, writer, &c)
            }) {
                let _ = abandon_pending(pending);
                return Err(error);
            }
            let receipt = c
                .host
                .accept_editing_binding(initial, c.binding, authority)
                .map_err(Status::from)?;
            (writer, authority, receipt, c, false)
        };
    *call.witness.lock().map_err(|_| Status::Internal)? = receipt.witness;
    let pending = PendingAuthorization {
        context: c,
        writer,
        authority,
        reused,
    };
    if let Err(error) = call.reg.editing.publish(
        &call.reg.fence.host,
        pending.identity(),
        receipt.witness,
        pending.clone(),
        |value| check_receipt_context(call.reg, writer, &value.context),
    ) {
        if reused {
            let _ = abandon_pending(pending);
        }
        return Err(error);
    }
    Ok(BridgeEditingAuthorization {
        host: call.reg.fence.owner,
        source: call.reg.fence.source,
        session_handle: call.token.handle,
        epoch: call.token.epoch,
        registration: 0,
        writer,
        authority,
        revision: receipt.status.revision,
        saved_revision: receipt.status.saved_revision,
        source_epoch: receipt.witness.source_epoch(),
        reused_writer: reused,
    })
}
unsafe extern "C" fn action(raw: *mut c_void, vault: KlLocalScope, recovery: KlLocalScope) -> u32 {
    let call = unsafe { &*raw.cast::<Call<'_>>() };
    guard(|| {
        if call.count.fetch_add(1, Ordering::SeqCst) != 0
            || call.thread != std::thread::current().id()
        {
            return Err(Status::InvalidArgument);
        }
        *call.result.lock().map_err(|_| Status::Internal)? = Some(Err(Status::CommitUncertain));
        let result = run(call, vault, recovery);
        let status = result.as_ref().map(|_| ()).map_err(|e| *e);
        *call.result.lock().map_err(|_| Status::Internal)? = Some(result);
        status
    })
}
#[allow(clippy::too_many_arguments)]
pub(crate) fn authorize(
    owner: u64,
    source: u64,
    registration: u64,
    session: u64,
    epoch: u64,
    revision: u64,
    previous_writer: Option<u64>,
    previous_authority: Option<u64>,
) -> Result<BridgeEditingAuthorization, BridgeEditingAuthorizationError> {
    let run = || {
        let previous = match (previous_writer, previous_authority) {
            (None, None) => None,
            (Some(w), Some(a)) if w != 0 && a != 0 => Some((w, a)),
            _ => return Err(Status::InvalidArgument),
        };
        let reg = get(owner, registration)?;
        if reg.fence.source != source {
            return Err(Status::InvalidHandle);
        }
        let _serial = reg.operation.try_lock().map_err(|_| Status::Conflict)?;
        if reg.editing.contains(|_| true)? {
            return Err(Status::Conflict);
        }
        let token = SessionToken {
            handle: session,
            epoch,
        };
        let binding = if let Some((writer, authority)) = previous {
            let c = context(owner, writer)?;
            if c.token != token || c.id.bytes() != reg.id || c.name != reg.name {
                return Err(Status::StaleEpoch);
            }
            Some((c.binding, authority))
        } else {
            None
        };
        let witness = reg
            .fence
            .host
            .prepare_editing_authorization(
                token,
                source,
                reg.fence.epoch,
                reg.fence.generation,
                revision,
                binding,
            )
            .map_err(Status::from)?;
        let call = Call {
            reg: &reg,
            token,
            previous,
            witness: Mutex::new(witness),
            published: AtomicBool::new(false),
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
        let result = call.result.lock().map_err(|_| Status::Internal)?.take();
        let current = *call.witness.lock().map_err(|_| Status::Internal)?;
        let tail = check(&reg, current)
            .and_then(|()| raw_status(outer))
            .and_then(|()| {
                if call.count.load(Ordering::SeqCst) == 1 {
                    Ok(())
                } else {
                    Err(Status::InvalidArgument)
                }
            });
        let result = match result {
            Some(Ok(mut value)) => match tail.and_then(|()| {
                reg.fence
                    .host
                    .check_editing_authorization_live(current)
                    .map_err(Status::from)
            }) {
                Ok(()) => {
                    value.registration = registration;
                    Ok(value)
                }
                Err(e) => Err(e),
            },
            Some(Err(e)) => Err(e),
            None => tail.and(Err(Status::InvalidArgument)),
        };
        if result.is_err() {
            withdraw(&reg)
        }
        result.map_err(|e| {
            if call.published.load(Ordering::SeqCst) {
                Status::CommitUncertain
            } else {
                e
            }
        })
    };
    run().map_err(bridge)
}
#[allow(clippy::too_many_arguments)]
pub(crate) fn confirm(
    owner: u64,
    source: u64,
    registration: u64,
    session: u64,
    epoch: u64,
    writer: u64,
    authority: u64,
) -> Result<(), BridgeEditingAuthorizationError> {
    (|| {
        let reg = PORTS
            .lock()
            .map_err(|_| Status::Internal)?
            .get(&registration)
            .cloned()
            .ok_or(Status::InvalidHandle)?;
        if reg.fence.owner != owner || reg.fence.source != source {
            return Err(Status::InvalidHandle);
        }
        let _serial = reg.operation.try_lock().map_err(|_| Status::Conflict)?;
        let identity = Identity {
            token: SessionToken {
                handle: session,
                epoch,
            },
            writer,
            authority,
        };
        reg.editing
            .advance(&reg.fence.host, identity, EditingStep::Confirm, |value| {
                check_receipt_context(&reg, writer, &value.context)
            })?;
        Ok(())
    })()
    .map_err(bridge)
}
pub(crate) fn abandon(
    owner: u64,
    session: u64,
    epoch: u64,
    writer: u64,
    authority: u64,
    reused: bool,
) -> Result<(), BridgeEditingAuthorizationError> {
    (|| {
        let c = context(owner, writer)?;
        if c.token
            != (SessionToken {
                handle: session,
                epoch,
            })
        {
            return Err(Status::StaleEpoch);
        }
        let pending = PendingAuthorization {
            context: c.clone(),
            writer,
            authority,
            reused,
        };
        abandon_pending(pending)
    })()
    .map_err(bridge)
}

fn platform_adoption(
    owner: u64,
    source: u64,
    registration: u64,
    token: KlSessionToken,
    writer: u64,
    authority: u64,
    claim: bool,
) -> Result<Option<EditingAuthorizationWitness>, Status> {
    let reg = PORTS
        .lock()
        .map_err(|_| Status::Internal)?
        .get(&registration)
        .cloned()
        .ok_or(Status::InvalidHandle)?;
    if reg.fence.owner != owner || reg.fence.source != source {
        return Err(Status::InvalidHandle);
    }
    let _serial = reg.operation.try_lock().map_err(|_| Status::Conflict)?;
    let identity = Identity {
        token: SessionToken {
            handle: token.handle,
            epoch: token.epoch,
        },
        writer,
        authority,
    };
    let step = if claim {
        EditingStep::Claim
    } else {
        EditingStep::Check
    };
    reg.editing
        .advance(&reg.fence.host, identity, step, |value| {
            check_receipt_context(&reg, writer, &value.context)
        })
        .map(|value| value.map(|receipt| receipt.witness()))
}

pub(crate) fn claim_typed(
    value: &crate::api::BridgeEditingAuthorization,
) -> Result<EditingAuthorizationWitness, Status> {
    platform_adoption(
        value.host,
        value.source,
        value.registration,
        KlSessionToken {
            handle: value.session_handle,
            epoch: value.epoch,
        },
        value.writer,
        value.authority,
        true,
    )?
    .ok_or(Status::StaleEpoch)
}

#[unsafe(no_mangle)]
pub extern "C" fn kl_restore_scope_editing_check(
    owner: u64,
    source: u64,
    registration: u64,
    token: KlSessionToken,
    writer: u64,
    authority: u64,
) -> u32 {
    guard(|| {
        platform_adoption(owner, source, registration, token, writer, authority, false).map(|_| ())
    })
}
#[unsafe(no_mangle)]
pub extern "C" fn kl_restore_scope_editing_claim(
    owner: u64,
    source: u64,
    registration: u64,
    token: KlSessionToken,
    writer: u64,
    authority: u64,
) -> u32 {
    guard(|| {
        platform_adoption(owner, source, registration, token, writer, authority, true).map(|_| ())
    })
}
