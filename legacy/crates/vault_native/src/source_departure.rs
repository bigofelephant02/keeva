//! Shared source withdrawal and retry for native window hosts.
use crate::Status;
use std::{collections::BTreeMap, ffi::c_void, sync::Mutex};

// These steps correspond to the borrowed native handles in keeplune.h.
#[derive(Clone, Copy)]
#[repr(u32)]
pub(crate) enum LockEffect {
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

pub(crate) type LockCallback = unsafe extern "C" fn(*mut c_void, u32) -> u32;

impl LockEffect {
    /// The only place a lock effect reaches the platform. Clearing the
    /// clipboard also ends Rust's deadline record so nothing stays due.
    ///
    /// # Safety
    /// Same synchronous owner-thread contract as kl_scoped_window_lock.
    pub(crate) unsafe fn dispatch(self, effect: LockCallback, context: *mut c_void) -> u32 {
        if matches!(self, LockEffect::ClearClipboard) {
            crate::clipboard_expiry::forget();
        }
        unsafe { effect(context, self as u32) }
    }
}

pub(crate) fn session_grants(run: &mut impl FnMut(LockEffect)) {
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

#[unsafe(no_mangle)]
pub extern "C" fn kl_scoped_release_status(status: u32) -> u32 {
    if status == Status::InvalidHandle as u32 {
        0
    } else {
        status
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn kl_scoped_withdrawal_outcome(primary: u32, first: u32, second: u32) -> u32 {
    [first, second]
        .into_iter()
        .find(|s| *s != 0)
        .unwrap_or(primary)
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
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    crate::scoped_source_handoff::confirm_session_withdrawal(host);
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
    for step in [
        LockEffect::RestoreScope,
        LockEffect::InvalidateWork,
        LockEffect::HideSession,
        LockEffect::ClearClipboard,
        LockEffect::DropSource,
    ] {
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
    // Departure retires all in-flight window work, decided here in Rust.
    crate::window_work::invalidate(host);
    // A window without a Core host has no identity for a shared retry record.
    // Its effects are local to the caller and can be attempted again in full.
    if host == 0 {
        if selected.is_some() {
            return Err(if retry {
                Status::NotFound
            } else {
                Status::InvalidArgument
            });
        }
        let mut failure = 0;
        if native && !retry {
            departure_effects(&mut |step| {
                let status = effect(step);
                if failure == 0 {
                    failure = status;
                }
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
    drop(pending);
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    if failure == 0 && native {
        crate::scoped_source_handoff::confirm_session_withdrawal(host);
    }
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
            step.dispatch(effect, context)
        })
        .unwrap_or_else(|error| error as u32);
        let destroyed = if host == 0 {
            0
        } else {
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
            step.dispatch(effect, context)
        })
        .unwrap_or_else(|e| e as u32);
        unsafe { notify.write(has_selection && (mode == 1 || (mode == 2 && result != 0))) };
        result
    })
    .unwrap_or(Status::Internal as u32)
}

/// Close an unmounted startup shell through the shared withdrawal workflow.
///
/// # Safety
/// The callback and context follow the synchronous source departure contract.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_close_startup_window(
    host: u64,
    conflict_exit: bool,
    workspace_presented: bool,
    has_source_or_candidate: bool,
    effect: Option<LockCallback>,
    context: *mut c_void,
) -> u32 {
    if conflict_exit || workspace_presented || has_source_or_candidate {
        return Status::InvalidArgument as u32;
    }
    let mut notify = false;
    unsafe {
        kl_scoped_source_departure(host, std::ptr::null(), 0, 2, effect, context, &mut notify)
    }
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
