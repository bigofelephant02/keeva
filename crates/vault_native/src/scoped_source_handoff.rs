//! Selection ownership for hosts that supply an OS-scoped file capability.
use crate::{KlSessionToken, Status, adopt_vault_source, destroy_host, guard, hosts};
use std::{
    collections::BTreeMap,
    ffi::c_void,
    sync::{Arc, Mutex},
};
use vault_application::allocate_handle;

struct Candidate {
    host: u64,
    previous: Option<u64>,
}

#[derive(Default)]
struct Intent {
    revoked: bool,
    finished: bool,
    source_ready: bool,
    activation_started: bool,
    candidate: Option<Candidate>,
    committed: Option<(u64, u64)>,
}

static INTENTS: Mutex<BTreeMap<u64, Arc<Mutex<Intent>>>> = Mutex::new(BTreeMap::new());

fn intent_handle(ticket: u64) -> Result<Arc<Mutex<Intent>>, Status> {
    INTENTS
        .lock()
        .map_err(|_| Status::Internal)?
        .get(&ticket)
        .cloned()
        .ok_or(Status::StaleEpoch)
}

fn with_intent<T>(
    ticket: u64,
    action: impl FnOnce(&mut Intent) -> Result<T, Status>,
) -> Result<T, Status> {
    let intent = intent_handle(ticket)?;
    let mut state = intent.lock().map_err(|_| Status::Internal)?;
    if state.revoked {
        return Err(Status::StaleEpoch);
    }
    action(&mut state)
}

impl Intent {
    fn begin_activation(&mut self) -> Result<(), Status> {
        if self.activation_started || self.finished || self.candidate.is_some() {
            return Err(Status::Conflict);
        }
        self.activation_started = true;
        Ok(())
    }

    fn prepare(&mut self, previous: Option<u64>) -> Result<u64, Status> {
        if !self.source_ready || self.finished || self.candidate.is_some() {
            return Err(Status::Conflict);
        }
        if let Some(previous) = previous {
            hosts().get(previous).map_err(Status::from)?;
        }
        let host = hosts().create().map_err(Status::from)?;
        self.candidate = Some(Candidate { host, previous });
        Ok(host)
    }

    fn commit(&mut self, source: u64, current: Option<u64>) -> Result<(), Status> {
        let candidate = self.admission(current)?;
        adopt_vault_source(candidate.host, source, candidate.previous).map_err(Status::from)?;
        self.committed = Some((candidate.host, source));
        self.candidate = None;
        self.finished = true;
        Ok(())
    }

    fn admission(&self, current: Option<u64>) -> Result<&Candidate, Status> {
        let candidate = self.candidate.as_ref().ok_or(Status::StaleEpoch)?;
        if candidate.previous != current {
            return Err(Status::StaleEpoch);
        }
        Ok(candidate)
    }

    fn discard(&mut self) -> Result<(), Status> {
        self.finished = true;
        if let Some(candidate) = &self.candidate {
            match destroy_host(candidate.host) {
                Ok(()) | Err(vault_domain::CoreError::InvalidHandle) => self.candidate = None,
                Err(error) => return Err(error.into()),
            }
        }
        Ok(())
    }
}

/// # Safety
/// out_ticket must be writable and properly aligned for a u64.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_scoped_selection_begin(out_ticket: *mut u64) -> u32 {
    guard(|| {
        if out_ticket.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe { out_ticket.write(0) };
        let ticket = allocate_handle().map_err(Status::from)?;
        INTENTS
            .lock()
            .map_err(|_| Status::Internal)?
            .insert(ticket, Arc::new(Mutex::new(Intent::default())));
        unsafe { out_ticket.write(ticket) };
        Ok(())
    })
}

/// Probe a selected capability before creating a host. Core decides whether a
/// durable identity may be created; a stored reference is strictly lookup-only.
/// Callbacks run outside the intent mutex so OS publication can use its fence.
///
/// # Safety
/// The header callback fills at most 12 bytes and sets their length. The
/// identity callback fills exactly 32 bytes. Both borrow context synchronously.
/// expected, when present, is readable for 32 bytes until this call returns.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_scoped_selection_inspect(
    ticket: u64,
    expected: *const [u8; 32],
    header: Option<unsafe extern "C" fn(*mut c_void, *mut u8, *mut usize) -> bool>,
    identify: Option<unsafe extern "C" fn(*mut c_void, bool, *mut u8) -> bool>,
    context: *mut c_void,
) -> u32 {
    guard(|| {
        let available = |state: &mut Intent| {
            if state.finished || state.source_ready {
                Err(Status::Conflict)
            } else {
                Ok(())
            }
        };
        let header = header.ok_or(Status::InvalidArgument)?;
        let identify = identify.ok_or(Status::InvalidArgument)?;
        with_intent(ticket, available)?;
        let mut bytes = [0; 12];
        let mut count = 0;
        if !unsafe { header(context, bytes.as_mut_ptr(), &mut count) } {
            return Err(Status::StorageUnavailable);
        }
        vault_kdbx::check_supported_version(bytes.get(..count).ok_or(Status::InvalidArgument)?)?;
        with_intent(ticket, available)?;
        let mut identity = [0; 32];
        if !unsafe { identify(context, expected.is_null(), identity.as_mut_ptr()) } {
            return Err(Status::StorageUnavailable);
        }
        with_intent(ticket, |state| {
            available(state)?;
            if unsafe { expected.as_ref() }.is_some_and(|id| *id != identity) {
                return Err(Status::Conflict);
            }
            state.source_ready = true;
            Ok(())
        })
    })
}

/// # Safety
/// source must name 32 readable bytes. If non-null, expected must also name 32.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_scoped_selection_ready(
    ticket: u64,
    source: *const u8,
    expected: *const u8,
) -> u32 {
    guard(|| {
        if source.is_null() {
            return Err(Status::InvalidArgument);
        }
        with_intent(ticket, |intent| {
            if intent.finished || intent.source_ready {
                return Err(Status::Conflict);
            }
            if !expected.is_null()
                && unsafe {
                    std::slice::from_raw_parts(source, 32)
                        != std::slice::from_raw_parts(expected, 32)
                }
            {
                return Err(Status::Conflict);
            }
            intent.source_ready = true;
            Ok(())
        })
    })
}

/// # Safety
/// out_host must be writable and properly aligned for a u64.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_scoped_selection_prepare(
    ticket: u64,
    previous: u64,
    creation_host: u64,
    creation_request: u64,
    creation_registration: u64,
    out_host: *mut u64,
) -> u32 {
    guard(|| {
        if out_host.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe { out_host.write(0) };
        let host = prepare_selection(ticket, previous, creation_host, creation_request,
            creation_registration, false)?;
        unsafe { out_host.write(host) };
        Ok(())
    })
}

fn prepare_selection(
    ticket: u64, previous: u64, creation_host: u64, creation_request: u64,
    creation_registration: u64, activating: bool,
) -> Result<u64, Status> {
    with_intent(ticket, |intent| {
        if intent.activation_started != activating {
            return Err(Status::Conflict);
        }
        if (creation_host, creation_request, creation_registration) != (0, 0, 0) {
            if creation_host == 0 || creation_host == previous
                || creation_request == 0 || creation_registration == 0
            {
                return Err(Status::InvalidArgument);
            }
            crate::local::vault_creation::verify_created_receipt(
                creation_host, creation_request, creation_registration,
            )?;
        }
        intent.prepare((previous != 0).then_some(previous))
    })
}

#[repr(C)]
#[derive(Default)]
pub struct AccessFacts {
    source: u64,
    available: bool,
    writable: bool,
}

// Mirrors the borrowed capability callbacks in keeplune.h.
#[repr(u32)]
enum AccessStep {
    Current = 1,
    ReleaseCreation,
    Source,
    ReadLocation,
    StoreLocation,
    AttachAuth,
    RestoreWriter,
    ProbeScoped,
    ProbeDirect,
    Publish,
    CloseCreation,
    DropGrants,
    Retired,
}

type AccessEffect = unsafe extern "C" fn(*mut c_void, u32, u64, *mut AccessFacts) -> u32;

#[repr(u32)]
enum CreatedEffect {
    Lookup = 1,
    Bookmark,
    Bind,
    Inspect,
    Publish,
    Withdraw,
}

/// Returns a prepared read reference for this exact creation or borrows the
/// native capabilities to prepare one. Lost replies reuse the same reference.
/// No Core or window mutex is held across a platform callback.
///
/// # Safety
/// Each effect borrows context synchronously. It may hop onto the owning
/// window thread to exchange native handles, but cannot unwind or retain it.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_scoped_created_location(
    host: u64,
    request: u64,
    registration: u64,
    effect: Option<unsafe extern "C" fn(*mut c_void, u32) -> u32>,
    context: *mut c_void,
) -> u32 {
    std::panic::catch_unwind(|| {
        let Some(effect) = effect else {
            return Status::InvalidArgument as u32;
        };
        let call = |step: CreatedEffect| unsafe { effect(context, step as u32) };
        let verify =
            || crate::local::vault_creation::verify_created_receipt(host, request, registration);
        if let Err(error) = verify() {
            return error as u32;
        }
        match call(CreatedEffect::Lookup) {
            0 => return 0,
            missing if missing == Status::NotFound as u32 => (),
            error => return error,
        }
        let result = (|| {
            let perform = |step| match call(step) {
                0 => Ok(()),
                status => Err(status),
            };
            perform(CreatedEffect::Bookmark)?;
            verify().map_err(|status| status as u32)?;
            perform(CreatedEffect::Bind)?;
            perform(CreatedEffect::Inspect)?;
            verify().map_err(|status| status as u32)?;
            perform(CreatedEffect::Publish)
        })();
        match result {
            Ok(()) => 0,
            Err(primary) => {
                let cleanup = call(CreatedEffect::Withdraw);
                if cleanup == 0 || cleanup == Status::InvalidHandle as u32 {
                    primary
                } else {
                    Status::CommitUncertain as u32
                }
            }
        }
    })
    .unwrap_or(Status::Internal as u32)
}

// These steps correspond to the borrowed native handles in keeplune.h.
#[derive(Clone, Copy)]
#[repr(u32)]
enum LockEffect {
    Selection = 1,
    RecoveryCleanup,
    InvalidateWork,
    RestoreScope,
    CreationScope,
    HideSession,
    ClearClipboard,
    OrdinaryUnlock,
    RecoveryRead,
    EditingAuthorization,
    AttachmentRead,
    AttachmentOutput,
    DropSource,
}

type LockCallback = unsafe extern "C" fn(*mut c_void, u32) -> u32;

struct SessionWithdrawal {
    token: (u64, u64),
    remaining: Vec<LockEffect>,
    busy: bool,
}

static SESSION_WITHDRAWALS: Mutex<BTreeMap<u64, SessionWithdrawal>> = Mutex::new(BTreeMap::new());

fn confirm_session_withdrawal(host: u64) {
    SESSION_WITHDRAWALS.lock().unwrap_or_else(|e| e.into_inner()).remove(&host);
}

/// Native handles belonging to a new session may be installed only after the
/// previous withdrawal completed or the source was replaced with confirmation.
#[unsafe(no_mangle)]
pub extern "C" fn kl_scoped_session_admission(host: u64) -> u32 {
    guard(|| {
        if SESSION_WITHDRAWALS.lock().map_err(|_| Status::Internal)?.contains_key(&host) {
            return Err(Status::CommitUncertain);
        }
        Ok(())
    })
}

/// Release an already revoked Rust session's native effects. A retry uses the
/// exact receipt even after the native view has been hidden.
/// # Safety
/// `matched` is writable. The effect uses the owner-thread contract of window lock.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_scoped_session_withdraw(
    host: u64, token: KlSessionToken, observed: bool, effect: Option<LockCallback>,
    context: *mut c_void, matched: *mut bool,
) -> u32 {
    std::panic::catch_unwind(|| {
        let Some(effect) = effect else { return Status::InvalidArgument as u32; };
        if matched.is_null() || host == 0 || token.handle == 0 || token.epoch == 0 {
            return Status::InvalidArgument as u32;
        }
        unsafe { matched.write(false) };
        let token = (token.handle, token.epoch);
        let mut remaining = {
            let Ok(mut pending) = SESSION_WITHDRAWALS.lock() else { return Status::Internal as u32; };
            let entry = match pending.entry(host) {
                std::collections::btree_map::Entry::Occupied(entry) => entry.into_mut(),
                std::collections::btree_map::Entry::Vacant(entry) if observed => {
                    let mut effects = Vec::new();
                    session_grants(&mut |step| effects.push(step));
                    effects.extend([LockEffect::HideSession, LockEffect::ClearClipboard]);
                    entry.insert(SessionWithdrawal { token, remaining: effects, busy: false })
                }
                std::collections::btree_map::Entry::Vacant(_) => return 0,
            };
            if entry.token != token { return 0; }
            unsafe { matched.write(true) };
            if entry.busy { return Status::CommitUncertain as u32; }
            entry.busy = true;
            std::mem::take(&mut entry.remaining)
        };
        let mut failure = 0;
        remaining.retain(|step| {
            let status = unsafe { effect(context, *step as u32) };
            if failure == 0 { failure = status; }
            status != 0
        });
        let Ok(mut pending) = SESSION_WITHDRAWALS.lock() else { return Status::Internal as u32; };
        if let Some(entry) = pending.get_mut(&host).filter(|entry| entry.token == token) {
            if failure == 0 {
                pending.remove(&host);
            } else {
                entry.remaining = remaining;
                entry.busy = false;
            }
        }
        failure
    }).unwrap_or(Status::Internal as u32)
}

#[unsafe(no_mangle)]
pub extern "C" fn kl_scoped_release_status(status: u32) -> u32 {
    if status == Status::InvalidHandle as u32 {
        0
    } else {
        status
    }
}

/// A stale exact write authority was superseded; it cannot authorize its writer.
#[unsafe(no_mangle)]
pub extern "C" fn kl_scoped_authority_release_status(status: u32) -> u32 {
    if status == Status::StaleEpoch as u32 {
        0
    } else {
        kl_scoped_release_status(status)
    }
}

fn session_grants(run: &mut impl FnMut(LockEffect)) {
    for effect in [
        LockEffect::RecoveryCleanup,
        LockEffect::OrdinaryUnlock,
        LockEffect::RecoveryRead,
        LockEffect::EditingAuthorization,
        LockEffect::AttachmentRead,
        LockEffect::AttachmentOutput,
    ] {
        run(effect);
    }
}

fn collect_effects(
    effect: Option<LockCallback>,
    context: *mut c_void,
    perform: impl FnOnce(&mut dyn FnMut(LockEffect)),
) -> u32 {
    let Some(effect) = effect else {
        return Status::InvalidArgument as u32;
    };
    let mut failure = 0;
    perform(&mut |step| {
        let status = unsafe { effect(context, step as u32) };
        if failure == 0 {
            failure = status;
        }
    });
    failure
}

/// # Safety
/// Same synchronous owner-thread callback contract as kl_scoped_window_lock.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_scoped_close_source_grants(
    effect: Option<LockCallback>,
    context: *mut c_void,
) -> u32 {
    std::panic::catch_unwind(|| {
        collect_effects(effect, context, |mut run| {
            session_grants(&mut run);
            run(LockEffect::RestoreScope);
        })
    })
    .unwrap_or(Status::Internal as u32)
}

/// Retire only the previous source attached to the current candidate, then
/// commit the new one on its native window thread. Exact grants that failed
/// withdrawal remain available, and the source is not replaced.
///
/// # Safety
/// Same synchronous owner-thread callback contract as kl_scoped_window_lock.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_scoped_selection_publish(
    ticket: u64,
    source: u64,
    current: u64,
    effect: Option<LockCallback>,
    context: *mut c_void,
) -> u32 {
    let admission = guard(|| {
        with_intent(ticket, |intent| {
            let candidate = intent.admission((current != 0).then_some(current))?;
            hosts().check_source_adoption(candidate.host, source, candidate.previous).map_err(Status::from)
        })
    });
    if admission != 0 {
        return admission;
    }
    let withdrawal = unsafe { kl_scoped_close_source_grants(effect, context) };
    if withdrawal != 0 {
        return withdrawal;
    }
    let clipboard = collect_effects(effect, context, |run| run(LockEffect::ClearClipboard));
    if clipboard != 0 {
        return clipboard;
    }
    let status = kl_scoped_selection_commit(ticket, source, current);
    if status == 0 { confirm_session_withdrawal(current); }
    status
}

/// A full lock fences every in-flight selection and clears all sessions. An
/// exact unlock withdrawal has already retired its Rust receipt and must leave
/// unrelated newer selections and creations alone. Fence Core access before
/// native cleanup can block. Always attempt every required withdrawal.
///
/// # Safety
/// effect runs synchronously on the owner thread. It cannot unwind or retain
/// context beyond this call. Native effects may enter their individual Core
/// registration leases. The coordinator holds no Core mutex across a callback.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_scoped_window_lock(
    host: u64,
    full: bool,
    effect: Option<unsafe extern "C" fn(*mut c_void, u32) -> u32>,
    context: *mut c_void,
) -> u32 {
    std::panic::catch_unwind(|| {
        if effect.is_none() {
            return Status::InvalidArgument as u32;
        }
        let locked = if full && host != 0 {
            crate::kl_host_lock_sessions(host)
        } else {
            0
        };
        let withdrawal = collect_effects(effect, context, |mut run| {
            if full {
                run(LockEffect::Selection);
            }
            session_grants(&mut run);
            if full {
                run(LockEffect::InvalidateWork);
                run(LockEffect::RestoreScope);
                run(LockEffect::CreationScope);
            }
            run(LockEffect::HideSession);
            run(LockEffect::ClearClipboard);
        });
        let status = kl_scoped_withdrawal_outcome(locked, withdrawal, 0);
        if full && status == 0 { confirm_session_withdrawal(host); }
        status
    })
    .unwrap_or(Status::Internal as u32)
}

/// Combine a primary outcome with two already attempted resource withdrawals.
/// An unconfirmed cleanup takes precedence even if the primary operation failed.
#[unsafe(no_mangle)]
pub extern "C" fn kl_scoped_withdrawal_outcome(primary: u32, first: u32, second: u32) -> u32 {
    [first, second]
        .into_iter()
        .find(|s| *s != 0)
        .unwrap_or(primary)
}

fn finish_selection(ticket: u64, result: u32, mut release: impl FnMut(AccessStep) -> u32) -> u32 {
    let creation = release(AccessStep::CloseCreation);
    let grants = release(AccessStep::DropGrants);
    let candidate = kl_scoped_selection_discard(ticket);
    if let Some(error) = [creation, grants, candidate]
        .into_iter()
        .find(|s| *s != 0 && *s != Status::StaleEpoch as u32)
    {
        return error;
    }
    let acknowledged = release(AccessStep::Retired);
    if acknowledged == 0 {
        result
    } else {
        acknowledged
    }
}

type CandidateRelease = unsafe extern "C" fn(*mut c_void, u32) -> u32;

/// # Safety
/// The out-ticket is writable. When a candidate is supplied, release and
/// context borrow that exact candidate synchronously for this call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_scoped_replace_selection(
    previous: u64, candidate: u64, release: Option<CandidateRelease>,
    context: *mut c_void, out_ticket: *mut u64,
) -> u32 {
    if out_ticket.is_null() || candidate != 0 && release.is_none() {
        return Status::InvalidArgument as u32;
    }
    unsafe { out_ticket.write(0) };
    let revoked = kl_scoped_selection_revoke(previous);
    let cleanup = if candidate == 0 { 0 } else {
        unsafe { kl_scoped_selection_finish(candidate, 0, release, context) }
    };
    let status = kl_scoped_withdrawal_outcome(revoked, cleanup, 0);
    if status != 0 { return status; }
    unsafe { kl_scoped_selection_begin(out_ticket) }
}

/// # Safety
/// The callback borrows only the indicated candidate. On a failed native
/// observation OK confirms withdrawal and permits forwarding its original error.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_scoped_prepared_selection(
    ticket: u64, prepared: bool, release: Option<CandidateRelease>, context: *mut c_void,
) -> u32 {
    let result = if prepared {
        guard(|| with_intent(ticket, |state| {
            if state.source_ready && !state.finished { Ok(()) } else { Err(Status::StaleEpoch) }
        }))
    } else { 0 };
    if prepared && result == 0 { return 0; }
    unsafe { kl_scoped_selection_finish(ticket, result, release, context) }
}

/// # Safety
/// Release synchronously closes the exact borrowed candidate's resources;
/// it cannot unwind or retain context beyond this call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_scoped_selection_finish(
    ticket: u64,
    result: u32,
    release: Option<unsafe extern "C" fn(*mut c_void, u32) -> u32>,
    context: *mut c_void,
) -> u32 {
    let Some(release) = release else {
        return Status::InvalidArgument as u32;
    };
    std::panic::catch_unwind(|| {
        finish_selection(ticket, result, |step| unsafe {
            release(context, step as u32)
        })
    })
    .unwrap_or(Status::Internal as u32)
}

/// # Safety
/// effect borrows context only during this synchronous call. Run it off the
/// platform owner thread. PUBLISH synchronously re-enters commit on that
/// thread with the exact active host, then transfers the live OS handles.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_scoped_selection_activate(
    ticket: u64,
    previous: u64,
    capacity: bool,
    creation_host: u64,
    request: u64,
    registration: u64,
    effect: Option<AccessEffect>,
    context: *mut c_void,
) -> u32 {
    std::panic::catch_unwind(|| {
        let Some(effect) = effect else {
            return Status::InvalidArgument as u32;
        };
        let call = |step, host, writable| {
            let mut facts = AccessFacts {
                writable,
                ..Default::default()
            };
            match unsafe { effect(context, step as u32, host, &mut facts) } {
                0 => Ok(facts),
                status => Err(status),
            }
        };
        match with_intent(ticket, Intent::begin_activation) {
            Ok(()) => (),
            Err(Status::StaleEpoch) => return finish_selection(ticket, Status::StaleEpoch as u32, |step| {
                call(step, 0, false).err().unwrap_or(0)
            }),
            // A duplicate cannot run cleanup callbacks for the admitted activation.
            Err(status) => return status as u32,
        }
        let writable = std::cell::Cell::new(false);
        let flow = crate::document_source_handoff::replace_source(
            || {
                std::future::ready(
                    call(AccessStep::Current, 0, false).is_ok_and(|fact| fact.available),
                )
            },
            || {
                if !capacity {
                    return Err(Status::ResourceLimit as u32);
                }
                prepare_selection(ticket, previous, creation_host, request, registration, true)
                    .map_err(|status| status as u32)
            },
            |host| {
                call(AccessStep::ReleaseCreation, host, false)?;
                let source = call(AccessStep::Source, host, false)?.source;
                let saved_writer = call(AccessStep::ReadLocation, host, false)?.available;
                call(AccessStep::StoreLocation, host, false)?;
                call(AccessStep::AttachAuth, host, false)?;
                let has_writer = creation_host != 0
                    || (saved_writer && call(AccessStep::RestoreWriter, host, false)?.available);
                let scoped = if has_writer {
                    Some(call(AccessStep::ProbeScoped, host, false)?)
                } else {
                    None
                };
                let can_write = match scoped {
                    Some(result) if result.available => result.writable,
                    _ => call(AccessStep::ProbeDirect, host, false)?.writable,
                };
                writable.set(can_write);
                Ok(source)
            },
            |host, source| std::future::ready((|| {
                // Keep this exact intent alive across the owner-thread callback.
                // A successful native reply alone cannot establish Core adoption.
                let intent = intent_handle(ticket).map_err(|error| error as u32)?;
                call(AccessStep::Publish, host, writable.get())?;
                let state = intent.lock().map_err(|_| Status::Internal as u32)?;
                if state.committed != Some((host, source)) {
                    return Err(Status::StaleEpoch as u32);
                }
                Ok(Some(()))
            })()),
            // The same finalizer also runs after publication or failed admission.
            |_| Ok(()),
        );
        let result = match futures::executor::block_on(flow) {
            Ok(Some(())) => 0,
            Ok(None) => Status::StaleEpoch as u32,
            Err(s) => s,
        };
        finish_selection(ticket, result, |step| {
            call(step, 0, false).err().unwrap_or(0)
        })
    })
    .unwrap_or(Status::Internal as u32)
}

#[unsafe(no_mangle)]
pub extern "C" fn kl_scoped_selection_commit(ticket: u64, source: u64, current: u64) -> u32 {
    guard(|| {
        with_intent(ticket, |intent| {
            intent.commit(source, (current != 0).then_some(current))
        })
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn kl_scoped_selection_discard(ticket: u64) -> u32 {
    guard(|| with_intent(ticket, Intent::discard))
}

#[unsafe(no_mangle)]
pub extern "C" fn kl_scoped_selection_revoke(ticket: u64) -> u32 {
    guard(|| {
        let intent = INTENTS
            .lock()
            .map_err(|_| Status::Internal)?
            .get(&ticket)
            .cloned();
        let Some(intent) = intent else { return Ok(()) };
        let mut intent = intent.lock().map_err(|_| Status::Internal)?;
        intent.revoked = true;
        intent.discard()?;
        INTENTS
            .lock()
            .map_err(|_| Status::Internal)?
            .remove(&ticket);
        Ok(())
    })
}

/// # Safety
/// The callback is synchronous, must not unwind or re-enter this selection
/// API, and must not retain context beyond the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_scoped_selection_effect(
    ticket: u64,
    candidate_host: u64,
    action: Option<unsafe extern "C" fn(*mut c_void) -> u32>,
    context: *mut c_void,
) -> u32 {
    guard(|| {
        let effect = action.ok_or(Status::InvalidArgument)?;
        with_intent(ticket, |intent| {
            if candidate_host != 0
                && (intent.finished
                    || intent
                        .candidate
                        .as_ref()
                        .is_none_or(|candidate| candidate.host != candidate_host))
            {
                return Err(Status::StaleEpoch);
            }
            if unsafe { effect(context) } == Status::Ok as u32 {
                Ok(())
            } else {
                Err(Status::StorageUnavailable)
            }
        })
    })
}

// Each failed native withdrawal remains tied to its original source, even
// after the presentation and the Core host have both been cleared.
#[derive(Clone)]
struct Departure {
    selection: Option<String>,
    effects: Vec<LockEffect>,
    core: bool,
    busy: bool,
}
static PENDING_RETIREMENTS: Mutex<BTreeMap<u64, Departure>> = Mutex::new(BTreeMap::new());

pub(crate) fn forget_host(host: u64) {
    confirm_session_withdrawal(host);
    PENDING_RETIREMENTS
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .remove(&host);
}

unsafe fn selection_id(selection: *const u8, len: usize) -> Result<Option<String>, Status> {
    if len == 0 {
        return Ok(None);
    }
    if selection.is_null() || len > 4096 {
        return Err(Status::InvalidArgument);
    }
    std::str::from_utf8(unsafe { std::slice::from_raw_parts(selection, len) })
        .map(|s| Some(s.to_owned()))
        .map_err(|_| Status::InvalidArgument)
}

fn departure_effects(run: &mut impl FnMut(LockEffect)) {
    run(LockEffect::Selection);
    run(LockEffect::CreationScope);
    session_grants(run);
    for step in [LockEffect::RestoreScope, LockEffect::InvalidateWork,
                 LockEffect::HideSession, LockEffect::ClearClipboard, LockEffect::DropSource] {
        run(step);
    }
}

fn retire_source(
    host: u64,
    selected: Option<String>,
    retry: bool,
    native: bool,
    mut effect: impl FnMut(LockEffect) -> u32,
) -> Result<u32, Status> {
    // A window without a Core host has no identity for a shared retry record.
    // Its effects are local to the caller and can be attempted again in full.
    if host == 0 {
        if selected.is_some() {
            return Err(if retry { Status::NotFound } else { Status::InvalidArgument });
        }
        let mut failure = 0;
        if native && !retry {
            departure_effects(&mut |step| {
                let status = effect(step);
                if failure == 0 { failure = status; }
            });
        }
        return Ok(failure);
    }
    let mut attempt = {
        let mut pending = PENDING_RETIREMENTS.lock().map_err(|_| Status::Internal)?;
        if let Some(entry) = pending.get_mut(&host) {
            if selected.is_some() && entry.selection != selected {
                return Err(Status::NotFound);
            }
            if entry.busy || (!native && !entry.effects.is_empty()) {
                return Err(Status::CommitUncertain);
            }
            entry.busy = true;
            entry.clone()
        } else {
            if retry {
                return if selected.is_some() {
                    Err(Status::NotFound)
                } else {
                    Ok(0)
                };
            }
            let mut effects = Vec::new();
            if native {
                departure_effects(&mut |step| effects.push(step));
            }
            let entry = Departure {
                selection: selected,
                effects,
                core: true,
                busy: true,
            };
            pending.insert(host, entry.clone());
            entry
        }
    };
    if attempt.core {
        attempt.core = crate::kl_host_lock_all(host) != 0;
    }
    let mut failure = 0;
    attempt.effects.retain(|step| {
        let status = effect(*step);
        if failure == 0 {
            failure = status;
        }
        status != 0
    });
    if failure == 0 && attempt.core {
        failure = Status::CommitUncertain as u32;
    }
    let mut pending = PENDING_RETIREMENTS.lock().map_err(|_| Status::Internal)?;
    if failure == 0 {
        pending.remove(&host);
    } else if let Some(entry) = pending.get_mut(&host) {
        attempt.busy = false;
        *entry = attempt;
    }
    if failure == 0 && native { confirm_session_withdrawal(host); }
    Ok(failure)
}

/// Retire the window's source and native grants before finally destroying its
/// host. A failed native effect cannot keep a dead window's Core host alive.
/// # Safety
/// The effect follows the synchronous owner-thread contract of window lock.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_scoped_window_destroy(
    host: u64,
    effect: Option<LockCallback>,
    context: *mut c_void,
) -> u32 {
    std::panic::catch_unwind(|| {
        let Some(effect) = effect else {
            return Status::InvalidArgument as u32;
        };
        let withdrawal = retire_source(host, None, false, true, |step| unsafe {
            effect(context, step as u32)
        }).unwrap_or_else(|error| error as u32);
        let destroyed = if host == 0 { 0 } else {
            kl_scoped_release_status(crate::kl_host_destroy(host))
        };
        kl_scoped_withdrawal_outcome(destroyed, withdrawal, 0)
    })
    .unwrap_or(Status::Internal as u32)
}

/// Run native and Core withdrawal as one operation. Retry only failed effects
/// for the exact old host. Notification describes loss of the previous source.
/// # Safety
/// selection is a borrowed UTF-8 reference. notify is writable, and the effect
/// follows the synchronous owner-thread contract of kl_scoped_window_lock.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_scoped_source_departure(
    host: u64,
    selection: *const u8,
    len: usize,
    mode: u32,
    effect: Option<LockCallback>,
    context: *mut c_void,
    notify: *mut bool,
) -> u32 {
    std::panic::catch_unwind(|| {
        let Some(effect) = effect else {
            return Status::InvalidArgument as u32;
        };
        if notify.is_null() || mode > 3 {
            return Status::InvalidArgument as u32;
        }
        unsafe { notify.write(false) };
        let selection = match unsafe { selection_id(selection, len) } {
            Ok(id) => id,
            Err(e) => return e as u32,
        };
        let has_selection = selection.is_some();
        if has_selection && host == 0 && mode != 3 {
            return Status::InvalidArgument as u32;
        }
        let result = retire_source(host, selection, mode == 3, true, |step| unsafe {
            effect(context, step as u32)
        })
        .unwrap_or_else(|e| e as u32);
        unsafe { notify.write(has_selection && (mode == 1 || (mode == 2 && result != 0))) };
        result
    })
    .unwrap_or(Status::Internal as u32)
}

// Host-only callers retain their ABI. They cannot acknowledge pending native grants.
/// # Safety
/// selection must be readable for len bytes unless len is zero.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_scoped_source_retire(
    host: u64,
    selection: *const u8,
    len: usize,
) -> u32 {
    std::panic::catch_unwind(|| {
        unsafe { selection_id(selection, len) }
            .and_then(|id| retire_source(host, id, false, false, |_| 0))
            .unwrap_or_else(|e| e as u32)
    })
    .unwrap_or(Status::Internal as u32)
}

/// # Safety
/// selection must be readable for len bytes unless len is zero.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_scoped_source_retry_retirement(
    host: u64,
    selection: *const u8,
    len: usize,
    platform_idle: u8,
) -> u32 {
    std::panic::catch_unwind(|| {
        let id = match unsafe { selection_id(selection, len) } {
            Ok(id) => id,
            Err(e) => return e as u32,
        };
        if platform_idle != 1 {
            let Ok(pending) = PENDING_RETIREMENTS.lock() else {
                return Status::Internal as u32;
            };
            if let Some(entry) = pending.get(&host) {
                if id.is_some() && entry.selection != id {
                    return Status::NotFound as u32;
                }
                return Status::CommitUncertain as u32;
            }
        }
        retire_source(host, id, true, false, |_| 0).unwrap_or_else(|e| e as u32)
    })
    .unwrap_or(Status::Internal as u32)
}
