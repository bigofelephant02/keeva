//! Selection ownership for hosts that supply an OS-scoped file capability.
use crate::{Status, adopt_vault_source, destroy_host, guard, hosts};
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
    candidate: Option<Candidate>,
}

static INTENTS: Mutex<BTreeMap<u64, Arc<Mutex<Intent>>>> = Mutex::new(BTreeMap::new());

fn with_intent<T>(
    ticket: u64,
    action: impl FnOnce(&mut Intent) -> Result<T, Status>,
) -> Result<T, Status> {
    let intent = INTENTS
        .lock()
        .map_err(|_| Status::Internal)?
        .get(&ticket)
        .cloned()
        .ok_or(Status::StaleEpoch)?;
    let mut state = intent.lock().map_err(|_| Status::Internal)?;
    if state.revoked {
        return Err(Status::StaleEpoch);
    }
    action(&mut state)
}

impl Intent {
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
        let candidate = self.candidate.as_ref().ok_or(Status::StaleEpoch)?;
        if candidate.previous != current {
            return Err(Status::StaleEpoch);
        }
        adopt_vault_source(candidate.host, source, candidate.previous).map_err(Status::from)?;
        self.candidate = None;
        self.finished = true;
        Ok(())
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
        with_intent(ticket, |intent| {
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
            let host = intent.prepare((previous != 0).then_some(previous))?;
            unsafe { out_host.write(host) };
            Ok(())
        })
    })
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
                    || !intent
                        .candidate
                        .as_ref()
                        .is_some_and(|candidate| candidate.host == candidate_host))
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

// A failed full revocation stays associated with the exact host and selection.
// A delayed close for another selection must never revoke a more recent host.
static PENDING_RETIREMENTS: Mutex<BTreeMap<u64, Option<String>>> = Mutex::new(BTreeMap::new());

pub(crate) fn forget_host(host: u64) {
    PENDING_RETIREMENTS
        .lock()
        .unwrap_or_else(|error| error.into_inner())
        .remove(&host);
}

fn revoke_source(pending: &mut BTreeMap<u64, Option<String>>, host: u64) -> Result<(), Status> {
    if crate::kl_host_lock_all(host) == Status::Ok as u32 {
        pending.remove(&host);
        Ok(())
    } else {
        Err(Status::CommitUncertain)
    }
}

/// # Safety
/// A non-null selection must be readable for `len` bytes for the call.
unsafe fn selection_id(selection: *const u8, len: usize) -> Result<Option<String>, Status> {
    if len == 0 {
        return Ok(None);
    }
    if selection.is_null() || len > 4096 {
        return Err(Status::InvalidArgument);
    }
    std::str::from_utf8(unsafe { std::slice::from_raw_parts(selection, len) })
        .map(|selection| Some(selection.to_owned()))
        .map_err(|_| Status::InvalidArgument)
}

/// # Safety
/// A non-null selection must be readable for `len` bytes for the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_scoped_source_retire(
    host: u64,
    selection: *const u8,
    len: usize,
) -> u32 {
    guard(|| {
        if host == 0 {
            return Ok(());
        }
        let selection = unsafe { selection_id(selection, len)? };
        let mut pending = PENDING_RETIREMENTS.lock().map_err(|_| Status::Internal)?;
        pending.entry(host).or_insert(selection);
        revoke_source(&mut pending, host)
    })
}

/// # Safety
/// A non-null selection must be readable for `len` bytes for the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_scoped_source_retry_retirement(
    host: u64,
    selection: *const u8,
    len: usize,
    platform_idle: u8,
) -> u32 {
    guard(|| {
        let selection = unsafe { selection_id(selection, len)? };
        let mut pending = PENDING_RETIREMENTS.lock().map_err(|_| Status::Internal)?;
        let existing = pending.get(&host);
        if selection
            .as_ref()
            .is_some_and(|expected| existing.and_then(Option::as_ref) != Some(expected))
        {
            return Err(Status::NotFound);
        }
        if existing.is_none() {
            return Ok(());
        }
        if platform_idle != 1 {
            return Err(Status::CommitUncertain);
        }
        revoke_source(&mut pending, host)
    })
}
