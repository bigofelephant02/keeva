//! Selection ownership for hosts that supply an OS-scoped file capability.
use crate::source_departure::{
    LockCallback, LockEffect, kl_scoped_release_status, kl_scoped_withdrawal_outcome,
    session_grants,
};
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
        let host = prepare_selection(
            ticket,
            previous,
            creation_host,
            creation_request,
            creation_registration,
            false,
        )?;
        unsafe { out_host.write(host) };
        Ok(())
    })
}

fn selection_current(ticket: u64) -> bool {
    with_intent(ticket, |intent| Ok(!intent.finished)).unwrap_or(false)
}

fn prepare_selection(
    ticket: u64,
    previous: u64,
    creation_host: u64,
    creation_request: u64,
    creation_registration: u64,
    activating: bool,
) -> Result<u64, Status> {
    with_intent(ticket, |intent| {
        if intent.activation_started != activating {
            return Err(Status::Conflict);
        }
        if (creation_host, creation_request, creation_registration) != (0, 0, 0) {
            if creation_host == 0
                || creation_host == previous
                || creation_request == 0
                || creation_registration == 0
            {
                return Err(Status::InvalidArgument);
            }
            crate::local::vault_creation::verify_created_receipt(
                creation_host,
                creation_request,
                creation_registration,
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
    // 1 is KL_SELECTION_CURRENT: reserved, decided by Rust (selection_current).
    ReleaseCreation = 2,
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

struct SessionWithdrawal {
    token: (u64, u64),
    remaining: Vec<LockEffect>,
    busy: bool,
}

static SESSION_WITHDRAWALS: Mutex<BTreeMap<u64, SessionWithdrawal>> = Mutex::new(BTreeMap::new());

pub(crate) fn confirm_session_withdrawal(host: u64) {
    SESSION_WITHDRAWALS
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .remove(&host);
}

/// Native handles belonging to a new session may be installed only after the
/// previous withdrawal completed or the source was replaced with confirmation.
#[unsafe(no_mangle)]
pub extern "C" fn kl_scoped_session_admission(host: u64) -> u32 {
    guard(|| {
        if SESSION_WITHDRAWALS
            .lock()
            .map_err(|_| Status::Internal)?
            .contains_key(&host)
        {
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
    host: u64,
    token: KlSessionToken,
    observed: bool,
    effect: Option<LockCallback>,
    context: *mut c_void,
    matched: *mut bool,
) -> u32 {
    std::panic::catch_unwind(|| {
        let Some(effect) = effect else {
            return Status::InvalidArgument as u32;
        };
        if matched.is_null() || host == 0 || token.handle == 0 || token.epoch == 0 {
            return Status::InvalidArgument as u32;
        }
        unsafe { matched.write(false) };
        let token = (token.handle, token.epoch);
        let mut remaining = {
            let Ok(mut pending) = SESSION_WITHDRAWALS.lock() else {
                return Status::Internal as u32;
            };
            let entry = match pending.entry(host) {
                std::collections::btree_map::Entry::Occupied(entry) => entry.into_mut(),
                std::collections::btree_map::Entry::Vacant(entry) if observed => {
                    let mut effects = Vec::new();
                    session_grants(&mut |step| effects.push(step));
                    effects.extend([LockEffect::HideSession, LockEffect::ClearClipboard]);
                    entry.insert(SessionWithdrawal {
                        token,
                        remaining: effects,
                        busy: false,
                    })
                }
                std::collections::btree_map::Entry::Vacant(_) => return 0,
            };
            if entry.token != token {
                return 0;
            }
            unsafe { matched.write(true) };
            if entry.busy {
                return Status::CommitUncertain as u32;
            }
            entry.busy = true;
            std::mem::take(&mut entry.remaining)
        };
        let mut failure = 0;
        remaining.retain(|step| {
            let status = unsafe { step.dispatch(effect, context) };
            if failure == 0 {
                failure = status;
            }
            status != 0
        });
        let Ok(mut pending) = SESSION_WITHDRAWALS.lock() else {
            return Status::Internal as u32;
        };
        if let Some(entry) = pending.get_mut(&host).filter(|entry| entry.token == token) {
            if failure == 0 {
                pending.remove(&host);
            } else {
                entry.remaining = remaining;
                entry.busy = false;
            }
        }
        failure
    })
    .unwrap_or(Status::Internal as u32)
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
        let status = unsafe { step.dispatch(effect, context) };
        if failure == 0 {
            failure = status;
        }
    });
    failure
}

fn close_previous_source_grants(effect: Option<LockCallback>, context: *mut c_void) -> u32 {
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
            hosts()
                .check_source_adoption(candidate.host, source, candidate.previous)
                .map_err(Status::from)
        })
    });
    if admission != 0 {
        return admission;
    }
    let withdrawal = close_previous_source_grants(effect, context);
    if withdrawal != 0 {
        return withdrawal;
    }
    let clipboard = collect_effects(effect, context, |run| run(LockEffect::ClearClipboard));
    if clipboard != 0 {
        return clipboard;
    }
    let status = kl_scoped_selection_commit(ticket, source, current);
    if status == 0 {
        confirm_session_withdrawal(current);
    }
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
                crate::window_work::invalidate(host);
                run(LockEffect::InvalidateWork);
                run(LockEffect::RestoreScope);
                run(LockEffect::CreationScope);
            }
            run(LockEffect::HideSession);
            run(LockEffect::ClearClipboard);
        });
        let status = kl_scoped_withdrawal_outcome(locked, withdrawal, 0);
        if full && status == 0 {
            confirm_session_withdrawal(host);
        }
        status
    })
    .unwrap_or(Status::Internal as u32)
}

/// Pick an original-file scope from the facts supplied by the host. An
/// authorized directory is preferred. A selected file may serve read-only
/// recovery cleanup even if the OS did not grant write access to it.
#[unsafe(no_mangle)]
pub extern "C" fn kl_scoped_choose_original_file(
    directory_available: bool,
    file_available: bool,
    file_writable: bool,
    require_write: bool,
) -> u32 {
    if directory_available {
        return 1;
    }
    if file_available && (!require_write || file_writable) {
        return 2;
    }
    0
}

/// Reconcile the session rendered by a window with the authoritative session.
///
/// # Safety
/// The callback follows the owner-thread contract of kl_scoped_window_lock.
/// attempted points to writable, nonaliasing Boolean storage.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_scoped_reconcile_window_session(
    host: u64,
    rendered: KlSessionToken,
    effect: Option<LockCallback>,
    context: *mut c_void,
    attempted: *mut bool,
) -> u32 {
    std::panic::catch_unwind(|| {
        if attempted.is_null() || effect.is_none() {
            return Status::InvalidArgument as u32;
        }
        unsafe { attempted.write(false) };
        let live = hosts()
            .get(host)
            .and_then(|owner| owner.status(rendered.handle));
        if live.is_ok_and(|session| session.unlocked && session.epoch == rendered.epoch) {
            return Status::Ok as u32;
        }
        unsafe {
            attempted.write(true);
            kl_scoped_window_lock(host, true, effect, context)
        }
    })
    .unwrap_or(Status::Internal as u32)
}

/// Combine a primary outcome with two already attempted resource withdrawals.
/// An unconfirmed cleanup takes precedence even if the primary operation failed.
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
    previous: u64,
    candidate: u64,
    release: Option<CandidateRelease>,
    context: *mut c_void,
    out_ticket: *mut u64,
) -> u32 {
    if out_ticket.is_null() || candidate != 0 && release.is_none() {
        return Status::InvalidArgument as u32;
    }
    unsafe { out_ticket.write(0) };
    let revoked = kl_scoped_selection_revoke(previous);
    let cleanup = if candidate == 0 {
        0
    } else {
        unsafe { kl_scoped_selection_finish(candidate, 0, release, context) }
    };
    let status = kl_scoped_withdrawal_outcome(revoked, cleanup, 0);
    if status != 0 {
        return status;
    }
    unsafe { kl_scoped_selection_begin(out_ticket) }
}

/// # Safety
/// The callback borrows only the indicated candidate. On a failed native
/// observation OK confirms withdrawal and permits forwarding its original error.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_scoped_prepared_selection(
    ticket: u64,
    prepared: bool,
    release: Option<CandidateRelease>,
    context: *mut c_void,
) -> u32 {
    let result = if prepared {
        guard(|| {
            with_intent(ticket, |state| {
                if state.source_ready && !state.finished {
                    Ok(())
                } else {
                    Err(Status::StaleEpoch)
                }
            })
        })
    } else {
        0
    };
    if prepared && result == 0 {
        return 0;
    }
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
            Err(Status::StaleEpoch) => {
                return finish_selection(ticket, Status::StaleEpoch as u32, |step| {
                    call(step, 0, false).err().unwrap_or(0)
                });
            }
            // A duplicate cannot run cleanup callbacks for the admitted activation.
            Err(status) => return status as u32,
        }
        let writable = std::cell::Cell::new(false);
        let flow = crate::document_source_handoff::replace_source(
            // Rust owns currency: a replaced intent is revoked, a cleared
            // candidate is finished and a destroyed window rejects adoption.
            || std::future::ready(selection_current(ticket)),
            || {
                if !capacity {
                    return Err(Status::ResourceLimit as u32);
                }
                prepare_selection(ticket, previous, creation_host, request, registration, true)
                    .map_err(|status| status as u32)
            },
            |host| {
                if !selection_current(ticket) {
                    return Err(Status::StaleEpoch as u32);
                }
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
            |host, source| {
                std::future::ready((|| {
                    // Keep this exact intent alive across the owner-thread callback.
                    // A successful native reply alone cannot establish Core adoption.
                    let intent = intent_handle(ticket).map_err(|error| error as u32)?;
                    if !selection_current(ticket) {
                        return Err(Status::StaleEpoch as u32);
                    }
                    call(AccessStep::Publish, host, writable.get())?;
                    let state = intent.lock().map_err(|_| Status::Internal as u32)?;
                    if state.committed != Some((host, source)) {
                        return Err(Status::StaleEpoch as u32);
                    }
                    Ok(Some(()))
                })())
            },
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

/// Characterization of the current selection state machine (design.md 4.1):
/// pins the cleanup and revocation contract before steps move to effects.
#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::RefCell;

    thread_local! {
        static STEPS: RefCell<Vec<u32>> = const { RefCell::new(Vec::new()) };
    }

    unsafe extern "C" fn record(_: *mut c_void, step: u32, _: u64, _: *mut AccessFacts) -> u32 {
        STEPS.with(|s| s.borrow_mut().push(step));
        // Current reports unavailable: the window moved on.
        0
    }

    unsafe extern "C" fn record_release(_: *mut c_void, step: u32) -> u32 {
        STEPS.with(|s| s.borrow_mut().push(step));
        0
    }

    fn steps() -> Vec<u32> {
        STEPS.with(|s| std::mem::take(&mut *s.borrow_mut()))
    }

    fn begin() -> u64 {
        let mut ticket = 0;
        assert_eq!(unsafe { kl_scoped_selection_begin(&mut ticket) }, 0);
        ticket
    }

    fn activate(ticket: u64) -> u32 {
        unsafe {
            kl_scoped_selection_activate(
                ticket,
                0,
                true,
                0,
                0,
                0,
                Some(record),
                std::ptr::null_mut(),
            )
        }
    }

    const CLEANUP: [u32; 3] = [
        AccessStep::CloseCreation as u32,
        AccessStep::DropGrants as u32,
        AccessStep::Retired as u32,
    ];

    #[test]
    fn finish_releases_creation_then_grants_then_retires() {
        let ticket = begin();
        steps();
        let status = unsafe {
            kl_scoped_selection_finish(ticket, 0, Some(record_release), std::ptr::null_mut())
        };
        assert_eq!(status, 0);
        assert_eq!(steps(), CLEANUP);
    }

    #[test]
    fn revoked_selection_only_runs_cleanup_and_never_publishes() {
        let ticket = begin();
        assert_eq!(kl_scoped_selection_revoke(ticket), 0);
        steps();
        assert_eq!(activate(ticket), Status::StaleEpoch as u32);
        assert_eq!(
            steps(),
            CLEANUP,
            "revoked activation must not reach Current or Publish"
        );
    }

    /// A selection replaced after inspection stops before any platform side
    /// effect, decided by Rust without asking the platform.
    #[test]
    fn replaced_selection_stops_before_any_platform_side_effect() {
        let ticket = begin();
        let status = unsafe {
            kl_scoped_selection_inspect(
                ticket,
                std::ptr::null(),
                Some(header),
                Some(identify),
                std::ptr::null_mut(),
            )
        };
        assert_eq!(status, 0);
        let mut next = 0;
        let status = unsafe {
            kl_scoped_replace_selection(ticket, 0, None, std::ptr::null_mut(), &mut next)
        };
        assert_eq!(status, 0);
        steps();
        assert_ne!(activate(ticket), 0);
        let observed = steps();
        assert!(!observed.contains(&(AccessStep::Source as u32)));
        assert!(!observed.contains(&(AccessStep::Publish as u32)));
        assert!(!observed.contains(&1), "KL_SELECTION_CURRENT is never sent");
        assert!(
            observed.ends_with(&CLEANUP),
            "cleanup always runs: {observed:?}"
        );
        kl_scoped_selection_revoke(next);
    }

    #[test]
    fn duplicate_activation_is_rejected_without_second_cleanup() {
        let ticket = begin();
        activate(ticket);
        steps();
        assert_ne!(activate(ticket), 0);
        assert!(
            steps().is_empty(),
            "a duplicate must not run cleanup for the first activation"
        );
    }

    // KDBX4.1 magic: signature 1, signature 2, minor 1, major 4.
    const KDBX4_HEADER: [u8; 12] = [
        0x03, 0xd9, 0xa2, 0x9a, 0x67, 0xfb, 0x4b, 0xb5, 0x01, 0x00, 0x04, 0x00,
    ];

    unsafe extern "C" fn header(_: *mut c_void, out: *mut u8, len: *mut usize) -> bool {
        unsafe {
            std::ptr::copy_nonoverlapping(KDBX4_HEADER.as_ptr(), out, 12);
            len.write(12);
        }
        true
    }

    unsafe extern "C" fn identify(_: *mut c_void, _: bool, out: *mut u8) -> bool {
        unsafe { std::ptr::write_bytes(out, 7, 32) };
        true
    }

    struct Window {
        ticket: u64,
        steps: Vec<u32>,
        source: u64,
        replace_at_probe: bool,
    }

    /// Mirrors what the macOS adapter does per step, with no real file access.
    unsafe extern "C" fn platform(
        context: *mut c_void,
        step: u32,
        host: u64,
        facts: *mut AccessFacts,
    ) -> u32 {
        let window = unsafe { &mut *context.cast::<Window>() };
        let facts = unsafe { &mut *facts };
        window.steps.push(step);
        match step {
            s if s == AccessStep::Source as u32 => {
                let mut source = 0;
                let status = unsafe { crate::kl_source_create(host, &mut source) };
                if status != 0 {
                    return status;
                }
                // Same as the adapter's initial snapshot: header bytes only,
                // no decryption happens before unlock.
                let mut read = crate::KlSourceReadTicket::default();
                let status = unsafe { crate::kl_source_read_begin(host, source, &mut read) };
                if status != 0 {
                    return status;
                }
                let mut version = 0;
                let status = unsafe {
                    crate::kl_source_read_publish(
                        host,
                        read,
                        KDBX4_HEADER.as_ptr(),
                        12,
                        &mut version,
                    )
                };
                if status != 0 {
                    return status;
                }
                window.source = source;
                facts.source = source;
            }
            s if s == AccessStep::ProbeDirect as u32 && window.replace_at_probe => {
                // The user picks another file while this one is being prepared.
                let mut next = 0;
                unsafe {
                    kl_scoped_replace_selection(
                        window.ticket,
                        0,
                        None,
                        std::ptr::null_mut(),
                        &mut next,
                    )
                };
                kl_scoped_selection_revoke(next);
            }
            s if s == AccessStep::Publish as u32 => {
                return kl_scoped_selection_commit(window.ticket, window.source, 0);
            }
            _ => {}
        }
        0
    }

    #[test]
    fn first_open_runs_capability_steps_in_order_and_adopts_source() {
        let ticket = begin();
        let status = unsafe {
            kl_scoped_selection_inspect(
                ticket,
                std::ptr::null(),
                Some(header),
                Some(identify),
                std::ptr::null_mut(),
            )
        };
        assert_eq!(status, 0, "a KDBX4 header must be accepted");
        let mut window = Window {
            ticket,
            steps: Vec::new(),
            source: 0,
            replace_at_probe: false,
        };
        let status = unsafe {
            kl_scoped_selection_activate(
                ticket,
                0,
                true,
                0,
                0,
                0,
                Some(platform),
                (&raw mut window).cast(),
            )
        };
        assert_eq!(status, 0, "steps before failure: {:?}", window.steps);
        use AccessStep as S;
        // Rust decides currency itself; the platform is never asked.
        let expected: Vec<u32> = [
            S::ReleaseCreation,
            S::Source,
            S::ReadLocation,
            S::StoreLocation,
            S::AttachAuth,
            S::ProbeDirect,
            S::Publish,
            S::CloseCreation,
            S::DropGrants,
            S::Retired,
        ]
        .into_iter()
        .map(|s| s as u32)
        .collect();
        assert_eq!(window.steps, expected);
        assert_ne!(window.source, 0);
    }

    /// Destroying the previous window host blocks publication in Rust, so the
    /// platform does not need its own `host == previousHost` check.
    #[test]
    fn destroyed_previous_window_cannot_receive_publication() {
        let mut previous = 0;
        assert_eq!(unsafe { crate::kl_host_create(&mut previous) }, 0);
        let ticket = begin();
        let status = unsafe {
            kl_scoped_selection_inspect(
                ticket,
                std::ptr::null(),
                Some(header),
                Some(identify),
                std::ptr::null_mut(),
            )
        };
        assert_eq!(status, 0);
        let mut candidate = 0;
        assert_eq!(
            unsafe { kl_scoped_selection_prepare(ticket, previous, 0, 0, 0, &mut candidate) },
            0
        );
        let mut source = 0;
        assert_eq!(
            unsafe { crate::kl_source_create(candidate, &mut source) },
            0
        );
        let mut read = crate::KlSourceReadTicket::default();
        assert_eq!(
            unsafe { crate::kl_source_read_begin(candidate, source, &mut read) },
            0
        );
        let mut version = 0;
        assert_eq!(
            unsafe {
                crate::kl_source_read_publish(
                    candidate,
                    read,
                    KDBX4_HEADER.as_ptr(),
                    12,
                    &mut version,
                )
            },
            0
        );
        assert_eq!(
            crate::kl_host_destroy(previous),
            0,
            "window closed mid-selection"
        );
        assert_ne!(
            kl_scoped_selection_commit(ticket, source, previous),
            0,
            "publication into a destroyed window must fail in Rust"
        );
    }

    /// Replaced mid-activation: Rust stops before the platform publishes.
    #[test]
    fn selection_replaced_during_activation_never_publishes() {
        let ticket = begin();
        let status = unsafe {
            kl_scoped_selection_inspect(
                ticket,
                std::ptr::null(),
                Some(header),
                Some(identify),
                std::ptr::null_mut(),
            )
        };
        assert_eq!(status, 0);
        let mut window = Window {
            ticket,
            steps: Vec::new(),
            source: 0,
            replace_at_probe: true,
        };
        let status = unsafe {
            kl_scoped_selection_activate(
                ticket,
                0,
                true,
                0,
                0,
                0,
                Some(platform),
                (&raw mut window).cast(),
            )
        };
        assert_ne!(status, 0);
        assert!(
            !window.steps.contains(&(AccessStep::Publish as u32)),
            "{:?}",
            window.steps
        );
    }
}
