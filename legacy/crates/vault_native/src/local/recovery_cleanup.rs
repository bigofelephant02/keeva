//! Already-saved draft retirement through the existing owned two-scope port.
use super::*;
use crate::api::{BridgeRecoveryCleanupError, BridgeRecoveryCleanupResult};
use crate::recovery_cleanup_flow::{self, Effects, Scope};
use vault_application::recovery_retirement::RecoveryRetirementTicket;
struct Call<'a> {
    reg: &'a Registration,
    ticket: RecoveryRetirementTicket,
    thread: std::thread::ThreadId,
    count: AtomicUsize,
    effects: &'a Effects,
    result: Mutex<Option<Result<(), Status>>>,
}
fn check(call: &Call<'_>) -> Result<(), Status> {
    if !call.reg.active.load(Ordering::SeqCst) {
        return Err(Status::StaleEpoch);
    }
    if !Arc::ptr_eq(
        &hosts().get(call.reg.fence.owner).map_err(Status::from)?,
        &call.reg.fence.host,
    ) {
        return Err(Status::InvalidHandle);
    }
    call.reg
        .fence
        .host
        .check_recovery_retirement(call.ticket)
        .map_err(Status::from)
}
struct Scoped<'a> {
    original: KlLocalScope,
    call: &'a Call<'a>,
}
unsafe extern "C" fn check_scope(raw: *mut c_void) -> u32 {
    guard(|| {
        let p = unsafe { &*raw.cast::<Scoped<'_>>() };
        check(p.call)?;
        raw_status(unsafe {
            p.original.callbacks.check.ok_or(Status::InvalidArgument)?(p.original.callbacks.context)
        })
    })
}
unsafe extern "C" fn publish_scope(raw: *mut c_void, action: Action, context: *mut c_void) -> u32 {
    guard(|| {
        let p = unsafe { &*raw.cast::<Scoped<'_>>() };
        if !p.call.reg.active.load(Ordering::SeqCst) {
            return Err(Status::StaleEpoch);
        }
        let code = p
            .call
            .reg
            .fence
            .host
            .publish_recovery_retirement(p.call.ticket, || {
                if !p.call.reg.active.load(Ordering::SeqCst) {
                    return Status::StaleEpoch as u32;
                }
                p.call.effects.record();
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
unsafe extern "C" fn denied_scope(raw: *mut c_void) {
    let p = unsafe { &*raw.cast::<Scoped<'_>>() };
    if let Some(callback) = p.original.callbacks.io_denied {
        unsafe { callback(p.original.callbacks.context) }
    }
}
impl Scoped<'_> {
    fn borrowed(&self) -> KlLocalScope {
        KlLocalScope {
            descriptor: self.original.descriptor,
            selected_file: self.original.selected_file,
            reserved: 0,
            callbacks: KlLocalCallbacks {
                context: std::ptr::from_ref(self).cast_mut().cast(),
                check: Some(check_scope),
                publish: Some(publish_scope),
                io_denied: Some(denied_scope),
            },
        }
    }
}
fn run(call: &Call<'_>, vault: KlLocalScope, recovery: KlLocalScope) -> Result<(), Status> {
    check(call)?;
    let _ = unsafe { OriginalScope::borrow(vault)? };
    let _ = unsafe { scope(recovery)? };
    let v = Scoped {
        original: vault,
        call,
    };
    let r = Scoped {
        original: recovery,
        call,
    };
    let original = unsafe { OriginalScope::borrow(v.borrowed())? };
    let id = RecoveryId::new(call.reg.id).map_err(Status::from)?;
    let file = original.bind_new(id, &call.reg.name)?;
    let before = original
        .read_with_pending_transaction(&file, &call.reg.name)
        .map_err(storage)?;
    call.reg
        .fence
        .host
        .check_recovery_retirement_original(call.ticket, &before.bytes)
        .map_err(Status::from)?;
    let (rfd, rfence) = unsafe { scope(r.borrowed())? };
    let recovery = RecoveryFileState::new(rfd, id, &rfence).map_err(storage)?;
    let store = recovery.bind(rfd, &rfence).map_err(storage)?;
    vault_application::recovery_retirement::retire_saved_record(
        id,
        &before.bytes,
        || store.read(),
        || original.settle_published(&file, &call.reg.name, &before.bytes),
        || {
            if original.read(&file, &call.reg.name)?.bytes != before.bytes {
                return Err(StorageError::Conflict);
            }
            Ok(())
        },
        |_, fingerprint| store.retire(fingerprint),
        || Ok(()),
    )
    .map_err(|error| rfence.error(storage(error)))?;
    check(call)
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
        *call.result.lock().map_err(|_| Status::Internal)? = Some(result);
        result
    })
}
pub(crate) fn cleanup(
    owner: u64,
    source: u64,
    registration: u64,
) -> Result<BridgeRecoveryCleanupResult, BridgeRecoveryCleanupError> {
    let operation = || {
        let reg = get(owner, registration)?;
        if reg.fence.source != source {
            return Err(Status::InvalidHandle);
        }
        let _serial = reg.operation.try_lock().map_err(|_| Status::Conflict)?;
        let scope = Scope {
            owner,
            source,
            registration,
            epoch: reg.fence.epoch,
            generation: reg.fence.generation,
        };
        recovery_cleanup_flow::run(&reg.fence.host, scope, |ticket, effects| {
            let call = Call {
                reg: &reg,
                ticket,
                thread: std::thread::current().id(),
                count: AtomicUsize::new(0),
                effects,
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
            let tail = check(&call)
                .and_then(|()| raw_status(outer))
                .and_then(|()| {
                    if call.count.load(Ordering::SeqCst) == 1 {
                        Ok(())
                    } else {
                        Err(Status::InvalidArgument)
                    }
                });
            match result {
                Some(Ok(())) => {
                    effects.record();
                    tail
                }
                Some(Err(error)) => Err(error),
                None => tail.and(Err(Status::InvalidArgument)),
            }
        })
    };
    operation().map_err(recovery_cleanup_flow::cleanup_error)
}
