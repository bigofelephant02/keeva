//! Narrow synchronous C ABI for the Foundation native harness.
//! All non-null pointers must satisfy the contract in include/keeplune.h.
// FFI/bridge entry points mirror ABI parameter lists; arity is inherent.
#![allow(clippy::too_many_arguments)]
#[cfg(all(target_os = "macos", feature = "local-product"))]
use std::collections::BTreeMap;
#[cfg(any(test, all(target_os = "macos", feature = "local-product")))]
use std::sync::Mutex;
use std::{
    panic::{AssertUnwindSafe, catch_unwind},
    sync::{Arc, OnceLock},
};
#[cfg(all(target_os = "macos", feature = "local-product"))]
use vault_application::allocate_handle;
use vault_application::{CoreHost, SessionToken, UnlockCredentials};
use vault_domain::{CoreError, HostCursor};
use vault_kdbx::{KdbxCodec, MAX_DATABASE_BYTES, MAX_KEYFILE_BYTES, MAX_PASSWORD_BYTES};
#[cfg(all(target_os = "macos", feature = "acceptance-storage-probe"))]
mod acceptance_probe;
mod api;
mod app_preferences;
mod backup_location;
#[cfg(target_os = "macos")]
mod chrome_autofill;
mod clipboard_policy;
#[cfg(all(target_os = "macos", feature = "local-product"))]
mod creation_receipt;
mod document_entry;
pub mod effect;
mod frb_generated;
mod frb_handler;
mod interaction_policy;
mod pane_widths;
#[cfg(all(target_os = "macos", feature = "local-product"))]
mod recovery_cleanup_flow;
mod recovery_directory;
#[cfg(all(target_os = "macos", feature = "local-product"))]
mod recovery_inspection;
#[cfg(all(target_os = "macos", feature = "local-product"))]
mod recovery_receipt;

mod attachment_handoff;
#[cfg(all(target_os = "macos", feature = "local-product"))]
mod attachment_stage_store;
mod attachments;
pub mod clipboard_expiry;
mod document_source_handoff;
mod draft_submission;
#[cfg(all(target_os = "macos", feature = "local-product"))]
pub mod enrollment_namespace;
#[cfg(all(target_os = "macos", feature = "local-product"))]
mod entry_workspace_flow;
mod group_projection;
mod history;
#[cfg(all(target_os = "macos", feature = "local-product"))]
mod local;
#[cfg(all(target_os = "macos", feature = "local-product"))]
mod mutation_admission;
mod panic_boundary;
mod password;
pub mod protected_keychain;
mod recent_vaults;
mod reference_reopen;
#[cfg(all(target_os = "macos", feature = "local-product"))]
mod safe_save_flow;
#[cfg(all(target_os = "macos", feature = "local-product"))]
mod scoped_source_handoff;
#[cfg(all(target_os = "macos", feature = "local-product"))]
mod source_departure;
mod source_identity;
mod source_locations;
mod source_snapshot;
mod typed_generator;
mod typed_history_reads;
#[cfg(all(target_os = "macos", feature = "local-product"))]
mod typed_mutations;
#[cfg(all(target_os = "macos", feature = "local-product"))]
mod typed_quick;
mod typed_totp;
mod typed_unlock;
mod typed_website;
mod typed_write_state;
mod unlock_handoff;
mod unlock_retirement;
mod vault_settings;
mod window_work;
mod workspace_metadata;

#[unsafe(no_mangle)]
pub extern "C" fn kl_local_abi_version() -> u32 {
    2 * u32::from(cfg!(all(target_os = "macos", feature = "local-product")))
}

#[cfg(test)]
static ABI_TEST_GATE: Mutex<()> = Mutex::new(());
static HOSTS: OnceLock<vault_host::HostRegistry> = OnceLock::new();

fn hosts() -> &'static vault_host::HostRegistry {
    HOSTS.get_or_init(vault_host::HostRegistry::default)
}

#[repr(u32)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Status {
    Ok = 0,
    InvalidArgument = 1,
    InvalidHandle = 2,
    Locked = 3,
    StaleEpoch = 4,
    AuthenticationFailed = 5,
    InvalidDatabase = 6,
    UnsupportedFormat = 7,
    BufferTooSmall = 8,
    ResourceLimit = 9,
    Conflict = 10,
    NotFound = 11,
    InvalidKeyFile = 12,
    StorageUnavailable = 13,
    RecoveryRequired = 14,
    CommitUncertain = 15,
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    BackupFailed = 16,
    ExternalModification = 17,
    Internal = 255,
}

impl From<CoreError> for Status {
    fn from(error: CoreError) -> Self {
        match error {
            CoreError::InvalidArgument => Self::InvalidArgument,
            CoreError::InvalidHandle => Self::InvalidHandle,
            CoreError::Locked => Self::Locked,
            CoreError::StaleEpoch => Self::StaleEpoch,
            CoreError::AuthenticationFailed => Self::AuthenticationFailed,
            CoreError::InvalidDatabase => Self::InvalidDatabase,
            CoreError::InvalidKeyFile => Self::InvalidKeyFile,
            CoreError::UnsupportedFormat => Self::UnsupportedFormat,
            CoreError::ResourceLimit => Self::ResourceLimit,
            CoreError::Conflict => Self::Conflict,
            CoreError::NotFound => Self::NotFound,
            CoreError::Internal => Self::Internal,
        }
    }
}

fn guard(action: impl FnOnce() -> Result<(), Status>) -> u32 {
    let Some(_boundary) = panic_boundary::Boundary::enter() else {
        return Status::Internal as u32;
    };
    match catch_unwind(AssertUnwindSafe(action)) {
        Ok(Ok(())) => Status::Ok as u32,
        Ok(Err(status)) => status as u32,
        Err(_) => {
            // Do not continue using possibly inconsistent state after an unwind.
            panic_boundary::invalidate_hosts();
            Status::Internal as u32
        }
    }
}

fn host(handle: u64) -> Result<Arc<CoreHost>, Status> {
    hosts().get(handle).map_err(Status::from)
}

/// Consume a one-shot website capability. The callback receives borrowed UTF-8
/// bytes for this call only and must not unwind or retain the pointer.
/// # Safety
/// `consumer` must be a valid synchronous callback; `context` must satisfy its
/// own contract. No output pointer escapes the callback lifetime.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_website_consume(
    host_handle: u64,
    token: KlSessionToken,
    launch_token: u64,
    consumer: Option<typed_website::Consumer>,
    context: *mut std::ffi::c_void,
) -> u32 {
    guard(|| {
        let consumer = consumer.ok_or(Status::InvalidArgument)?;
        if launch_token == 0 {
            return Err(Status::InvalidArgument);
        }
        unsafe {
            typed_website::consume(
                host_handle,
                SessionToken {
                    handle: token.handle,
                    epoch: token.epoch,
                },
                launch_token,
                consumer,
                context,
            )
        }
    })
}

/// # Safety
/// A nonempty input must reference readable initialized memory for the duration of the call.
unsafe fn bytes<'a>(pointer: *const u8, length: usize, maximum: usize) -> Result<&'a [u8], Status> {
    if length > maximum {
        return Err(Status::ResourceLimit);
    }
    if length == 0 {
        return Ok(&[]);
    }
    if pointer.is_null() {
        return Err(Status::InvalidArgument);
    }
    // SAFETY: The caller supplies the readable range; size is bounded above.
    Ok(unsafe { std::slice::from_raw_parts(pointer, length) })
}

#[repr(C)]
#[derive(Default, Debug, Clone, Copy)]
pub struct KlSessionToken {
    pub handle: u64,
    pub epoch: u64,
}

#[repr(C)]
#[derive(Default, Debug, Clone, Copy)]
pub struct KlSessionStatus {
    pub epoch: u64,
    pub unlocked: u32,
    pub reserved: u32,
}

#[unsafe(no_mangle)]
pub extern "C" fn kl_abi_version() -> u32 {
    32
}

/// V32 effect instructions: submit a UI intent, get the next Step as JSON.
/// # Safety
/// input must be readable for input_len; buffer must be writable for
/// capacity >= KL_EFFECT_STEP_MAX (checked before any state change); out_len
/// must be writable.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_submit_intent(
    input: *const u8,
    input_len: usize,
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    guard(|| unsafe {
        effect_call(
            input,
            input_len,
            buffer,
            capacity,
            out_len,
            effect::submit_json,
        )
    })
}

/// V32: return one effect result with its original token; get the next Step.
/// # Safety
/// Same contract as kl_submit_intent.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_complete_effect(
    input: *const u8,
    input_len: usize,
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    guard(|| unsafe {
        effect_call(
            input,
            input_len,
            buffer,
            capacity,
            out_len,
            effect::complete_json,
        )
    })
}

unsafe fn effect_call(
    input: *const u8,
    input_len: usize,
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
    run: fn(&[u8]) -> Result<Vec<u8>, CoreError>,
) -> Result<(), Status> {
    if out_len.is_null() || buffer.is_null() {
        return Err(Status::InvalidArgument);
    }
    unsafe { out_len.write(0) };
    if capacity < effect::STEP_MAX {
        return Err(Status::BufferTooSmall);
    }
    let input = unsafe { bytes(input, input_len, effect::INPUT_MAX)? };
    unsafe {
        json_output_limited(buffer, capacity, out_len, effect::STEP_MAX, || {
            run(input).map_err(Status::from)
        })
    }
}

/// Update the global navigation preference from the native settings host.
///
/// # Safety
/// Directory must reference readable UTF-8 bytes for the duration of the call.
/// out_clear_legacy must point to aligned writable storage, separate from directory.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_set_workspace_navigation_enabled(
    directory: *const u8,
    len: usize,
    previous: u32,
    enabled: u32,
    out_clear_legacy: *mut u32,
) -> u32 {
    guard(|| {
        if out_clear_legacy.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe { out_clear_legacy.write(0) };
        let path = std::str::from_utf8(unsafe { bytes(directory, len, 16 * 1024)? })
            .map_err(|_| Status::InvalidArgument)?;
        if previous > 1 || enabled > 1 {
            return Err(Status::InvalidArgument);
        }
        let clear =
            workspace_metadata::set_navigation_enabled(path.as_ref(), previous == 1, enabled == 1)
                .map_err(|_| Status::Internal)?;
        unsafe { out_clear_legacy.write(u32::from(clear)) };
        Ok(())
    })
}

type LegacyFavoritesSnapshot =
    unsafe extern "C" fn(*mut std::ffi::c_void, u32, *mut u8, usize, *mut usize) -> u32;
/// # Safety
/// Buffers are disjoint and the callback borrows its arguments synchronously.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_select_legacy_favorites(
    read: Option<LegacyFavoritesSnapshot>,
    context: *mut std::ffi::c_void,
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    const LIMIT: usize = 512 * 1024;
    guard(|| unsafe {
        json_output_limited(buffer, capacity, out_len, LIMIT, || {
            let read = read.ok_or(Status::InvalidArgument)?;
            let state = workspace_metadata::select_legacy_favorites(|format| {
                let mut data = vec![0; LIMIT];
                let mut len = 0;
                match read(context, format, data.as_mut_ptr(), data.len(), &mut len) {
                    0 if len <= LIMIT => {
                        data.truncate(len);
                        Ok(Some(data))
                    }
                    code if code == Status::NotFound as u32 => Ok(None),
                    code if code == Status::ResourceLimit as u32 || code == 0 => {
                        Err(Status::ResourceLimit)
                    }
                    _ => Err(Status::InvalidArgument),
                }
            })?;
            serde_json::to_vec(&state).map_err(|_| Status::Internal)
        })
    })
}

/// # Safety
/// Payload and 32-byte source are readable. Output buffers are disjoint.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_select_legacy_navigation(
    payload: *const u8,
    length: usize,
    source: *const [u8; 32],
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    guard(|| unsafe {
        json_output_limited(buffer, capacity, out_len, 8192, || {
            let payload = bytes(payload, length, 8192)?;
            let source = source.as_ref().ok_or(Status::InvalidArgument)?;
            let location = workspace_metadata::select_legacy_navigation(payload, source)
                .map_err(|_| Status::InvalidArgument)?;
            serde_json::to_vec(&location).map_err(|_| Status::Internal)
        })
    })
}

/// # Safety
/// The presentation bytes must be readable for the stated length.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_preferences_window_visibility(
    presentation: *const u8,
    length: usize,
    visible: u32,
) -> u32 {
    guard(|| {
        if visible > 1 {
            return Err(Status::InvalidArgument);
        }
        let id = std::str::from_utf8(unsafe { bytes(presentation, length, 128)? })
            .map_err(|_| Status::InvalidArgument)?;
        settings_flow::preference_window(id, visible == 1).map_err(|error| match error {
            api::BridgeReadError::InvalidArgument => Status::InvalidArgument,
            _ => Status::Internal,
        })
    })
}

/// # Safety
/// The presentation and output buffers must be valid and disjoint.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_preferences_window_receipt(
    presentation: *const u8,
    length: usize,
    out: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    guard(|| unsafe {
        json_output_limited(out, capacity, out_len, 128, || {
            let id = std::str::from_utf8(bytes(presentation, length, 128)?)
                .map_err(|_| Status::InvalidArgument)?;
            settings_flow::preference_receipt(id)
                .map(|receipt| receipt.unwrap_or_default().into_bytes())
                .map_err(|_| Status::Internal)
        })
    })
}

/// # Safety
/// Identity buffers must be readable. State, callback and output must follow
/// the synchronous lifetime contract of kl_backup_selection_reserve_change.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_backup_settings_begin(
    state: *mut std::ffi::c_void,
    presentation: *const u8,
    length: usize,
    operation: *const u8,
    operation_len: usize,
    readback: Option<unsafe extern "C" fn(*mut std::ffi::c_void, bool) -> u32>,
    context: *mut std::ffi::c_void,
    ticket: *mut u64,
) -> u32 {
    guard(|| {
        let state = state.cast::<backup_location::SelectionState>();
        if state.is_null() {
            return Err(Status::InvalidArgument);
        }
        let presentation = unsafe { settings_identity(presentation, length)? };
        let operation = unsafe { settings_identity(operation, operation_len)? };
        let readback = readback.ok_or(Status::InvalidArgument)?;
        if ticket.is_null() {
            return Err(Status::InvalidArgument);
        }
        // The C handle owns one strong reference for the duration of this call.
        let state = unsafe {
            Arc::increment_strong_count(state);
            Arc::from_raw(state)
        };
        let reserved = settings_flow::begin_backup_location_write(
            presentation,
            operation,
            Arc::downgrade(&state),
            || {
                state.reserve_change(|initial| match unsafe { readback(context, initial) } {
                    0 => Ok(()),
                    _ => Err(Status::CommitUncertain),
                })
            },
        )?;
        unsafe { ticket.write(reserved) };
        Ok(())
    })
}

/// Cancel the exact directory reservation and release settings admission.
/// # Safety
/// State must be live and the presentation buffer must be readable.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_backup_settings_cancel(
    state: *mut std::ffi::c_void,
    ticket: u64,
    presentation: *const u8,
    presentation_len: usize,
) -> u32 {
    guard(|| {
        let state = unsafe { state.cast::<backup_location::SelectionState>().as_ref() }
            .ok_or(Status::InvalidArgument)?;
        let presentation = unsafe { settings_identity(presentation, presentation_len)? };
        settings_flow::cancel_backup_location_write(
            presentation,
            ticket,
            std::ptr::from_ref(state) as usize,
            || state.transition(3, ticket, 0).map(|_| ()),
        )
    })
}

unsafe fn settings_identity<'a>(value: *const u8, len: usize) -> Result<&'a str, Status> {
    std::str::from_utf8(unsafe { bytes(value, len, 128)? }).map_err(|_| Status::InvalidArgument)
}

/// # Safety
/// The presentation and output buffers must be valid and disjoint.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_backup_settings_receipt(
    presentation: *const u8,
    length: usize,
    generation: u64,
    out: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    guard(|| unsafe {
        json_output_limited(out, capacity, out_len, 128, || {
            settings_flow::backup_location_receipt(
                settings_identity(presentation, length)?,
                generation,
            )
            .map(|receipt| receipt.unwrap_or_default().into_bytes())
            .map_err(|_| Status::Internal)
        })
    })
}

/// Read the committed directory reference. Zero bytes designate the default.
/// # Safety
/// The directory must be readable UTF-8 and output storage must not alias it.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_backup_location_read(
    directory: *const u8,
    directory_len: usize,
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    guard(|| unsafe {
        json_output_limited(
            buffer,
            capacity,
            out_len,
            backup_location::MAX_REFERENCE,
            || {
                let path = std::str::from_utf8(bytes(directory, directory_len, 16 * 1024)?)
                    .map_err(|_| Status::InvalidArgument)?;
                backup_location::load_committed(path.as_ref())
            },
        )
    })
}

type KlLegacyBackupLocation =
    unsafe extern "C" fn(*mut std::ffi::c_void, *mut u8, usize, *mut usize) -> u32;

/// # Safety
/// The caller supplies disjoint valid buffers, and the optional legacy reader
/// borrows its callback arguments synchronously. See keeplune.h.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_backup_location_open(
    directory: *const u8,
    directory_len: usize,
    selection_state: *mut std::ffi::c_void,
    legacy: Option<KlLegacyBackupLocation>,
    context: *mut std::ffi::c_void,
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    guard(|| unsafe {
        json_output_limited(
            buffer,
            capacity,
            out_len,
            backup_location::MAX_REFERENCE,
            || {
                let path = std::str::from_utf8(bytes(directory, directory_len, 16 * 1024)?)
                    .map_err(|_| Status::InvalidArgument)?;
                let load = || {
                    backup_location::open(path.as_ref(), || {
                        let read = legacy.ok_or(Status::NotFound)?;
                        let mut data = vec![0; backup_location::MAX_REFERENCE];
                        let mut size = 0;
                        let status = read(context, data.as_mut_ptr(), data.len(), &mut size);
                        match status {
                            0 => {}
                            code if code == Status::ResourceLimit as u32 => {
                                return Err(Status::ResourceLimit);
                            }
                            _ => return Err(Status::StorageUnavailable),
                        }
                        if size > data.len() {
                            return Err(Status::ResourceLimit);
                        }
                        data.truncate(size);
                        Ok(data)
                    })
                };
                match selection_state
                    .cast::<backup_location::SelectionState>()
                    .as_ref()
                {
                    Some(state) => state.initialize(load),
                    None => load(),
                }
            },
        )
    })
}

/// Persist one opaque reference, or the default when the input is empty.
/// # Safety
/// Both inputs must reference readable storage for their stated lengths.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_backup_location_write(
    directory: *const u8,
    directory_len: usize,
    reference: *const u8,
    reference_len: usize,
    migrate_only: u32,
) -> u32 {
    guard(|| {
        if migrate_only > 1 {
            return Err(Status::InvalidArgument);
        }
        let path = std::str::from_utf8(unsafe { bytes(directory, directory_len, 16 * 1024)? })
            .map_err(|_| Status::InvalidArgument)?;
        let reference = unsafe { bytes(reference, reference_len, backup_location::MAX_REFERENCE)? };
        if migrate_only == 1 {
            backup_location::save(path.as_ref(), reference, true)
        } else {
            backup_location::select(path.as_ref(), reference, || Ok(()))
        }
    })
}

/// # Safety
/// The non-null output is writable and aligned for a pointer.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_backup_selection_create(out: *mut *mut std::ffi::c_void) -> u32 {
    guard(|| {
        if out.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe {
            out.write(
                Arc::into_raw(Arc::new(backup_location::SelectionState::new()))
                    .cast_mut()
                    .cast(),
            )
        };
        Ok(())
    })
}

/// # Safety
/// State must be live and exclusively owned. No transitions may still be running.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_backup_selection_dispose(state: *mut std::ffi::c_void) {
    if !state.is_null() {
        drop(unsafe { Arc::from_raw(state.cast::<backup_location::SelectionState>()) });
    }
}

/// # Safety
/// State must be a live backup selection. The snapshot is advisory.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_backup_selection_can_change(state: *const std::ffi::c_void) -> u8 {
    if state.is_null() {
        return 0;
    }
    u8::from(unsafe { &*state.cast::<backup_location::SelectionState>() }.can_change())
}

/// # Safety
/// State and callback context are borrowed until the synchronous call ends.
/// The platform prepares and then persists the exact same capability.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_backup_selection_finish_change(
    state: *mut std::ffi::c_void,
    ticket: u64,
    prepare: Option<unsafe extern "C" fn(*mut std::ffi::c_void) -> u32>,
    persist: Option<unsafe extern "C" fn(*mut std::ffi::c_void) -> u32>,
    context: *mut std::ffi::c_void,
) -> u32 {
    guard(|| {
        let state = unsafe { state.cast::<backup_location::SelectionState>().as_ref() }
            .ok_or(Status::InvalidArgument)?;
        let prepare = prepare.ok_or(Status::InvalidArgument)?;
        let persist = persist.ok_or(Status::InvalidArgument)?;
        let check = |status| match status {
            0 => Ok(()),
            code if code == Status::CommitUncertain as u32 => Err(Status::CommitUncertain),
            _ => Err(Status::StorageUnavailable),
        };
        state.finish_change(
            ticket,
            || check(unsafe { prepare(context) }),
            || check(unsafe { persist(context) }),
        )
    })
}

/// # Safety
/// Identity buffers must be readable. Selection state and callback context
/// follow the synchronous lifetime contract of kl_backup_selection_finish_change.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_backup_settings_finish_change(
    state: *mut std::ffi::c_void,
    ticket: u64,
    presentation: *const u8,
    presentation_len: usize,
    operation: *const u8,
    operation_len: usize,
    prepare: Option<unsafe extern "C" fn(*mut std::ffi::c_void) -> u32>,
    persist: Option<unsafe extern "C" fn(*mut std::ffi::c_void) -> u32>,
    context: *mut std::ffi::c_void,
) -> u32 {
    guard(|| {
        if state.is_null() {
            return Err(Status::InvalidArgument);
        }
        let presentation = unsafe { settings_identity(presentation, presentation_len)? };
        let operation = unsafe { settings_identity(operation, operation_len)? };
        if prepare.is_none() != persist.is_none() {
            return Err(Status::InvalidArgument);
        }
        settings_flow::finish_backup_location_write(
            presentation,
            operation,
            ticket,
            state as usize,
            prepare.is_some(),
            || {
                let selection = unsafe { &*state.cast::<backup_location::SelectionState>() };
                if prepare.is_none() {
                    return selection.transition(3, ticket, 0).map(|_| ());
                }
                let result = unsafe {
                    kl_backup_selection_finish_change(state, ticket, prepare, persist, context)
                };
                if result != Status::Ok as u32 {
                    // The settings identity has already been matched. Finish may
                    // have retired the ticket itself, so an absent ticket is safe.
                    match selection.transition(3, ticket, 0) {
                        Ok(_) | Err(Status::StaleEpoch) => {}
                        Err(_) => return Err(Status::CommitUncertain),
                    }
                }
                match result {
                    0 => Ok(()),
                    code if code == Status::CommitUncertain as u32 => Err(Status::CommitUncertain),
                    code if code == Status::StaleEpoch as u32 => Err(Status::StaleEpoch),
                    _ => Err(Status::StorageUnavailable),
                }
            },
        )
    })
}

/// Reserve and commit a setting that needs no asynchronous system selection.
/// # Safety
/// The state, identity buffers and both callback contexts must remain live
/// throughout the synchronous call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_backup_settings_apply(
    state: *mut std::ffi::c_void,
    presentation: *const u8,
    presentation_len: usize,
    operation: *const u8,
    operation_len: usize,
    readback: Option<unsafe extern "C" fn(*mut std::ffi::c_void, bool) -> u32>,
    readback_context: *mut std::ffi::c_void,
    prepare: Option<unsafe extern "C" fn(*mut std::ffi::c_void) -> u32>,
    persist: Option<unsafe extern "C" fn(*mut std::ffi::c_void) -> u32>,
    effect_context: *mut std::ffi::c_void,
) -> u32 {
    if prepare.is_none() || persist.is_none() {
        return Status::InvalidArgument as u32;
    }
    let mut ticket = 0;
    let admission = unsafe {
        kl_backup_settings_begin(
            state,
            presentation,
            presentation_len,
            operation,
            operation_len,
            readback,
            readback_context,
            &mut ticket,
        )
    };
    if admission != Status::Ok as u32 {
        return admission;
    }
    let outcome = unsafe {
        kl_backup_settings_finish_change(
            state,
            ticket,
            presentation,
            presentation_len,
            operation,
            operation_len,
            prepare,
            persist,
            effect_context,
        )
    };
    if outcome != Status::Ok as u32 {
        // A failed commit may already have retired its exact reservation.
        unsafe { kl_backup_settings_cancel(state, ticket, presentation, presentation_len) };
    }
    outcome
}

/// # Safety
/// The state and synchronous callback context must remain live for the call.
/// Readback must present the exact durable reference before returning success.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_backup_selection_recover(
    state: *mut std::ffi::c_void,
    readback: Option<unsafe extern "C" fn(*mut std::ffi::c_void, bool) -> u32>,
    context: *mut std::ffi::c_void,
) -> u32 {
    guard(|| {
        let state = unsafe { state.cast::<backup_location::SelectionState>().as_ref() }
            .ok_or(Status::InvalidArgument)?;
        let readback = readback.ok_or(Status::InvalidArgument)?;
        state.recover(|initial| match unsafe { readback(context, initial) } {
            0 => Ok(()),
            _ => Err(Status::CommitUncertain),
        })
    })
}

/// # Safety
/// State and synchronous callback context must remain live, and ticket must
/// be writable. Readback must adopt the exact committed reference.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_backup_selection_reserve_change(
    state: *mut std::ffi::c_void,
    readback: Option<unsafe extern "C" fn(*mut std::ffi::c_void, bool) -> u32>,
    context: *mut std::ffi::c_void,
    ticket: *mut u64,
) -> u32 {
    guard(|| {
        let state = unsafe { state.cast::<backup_location::SelectionState>().as_ref() }
            .ok_or(Status::InvalidArgument)?;
        let readback = readback.ok_or(Status::InvalidArgument)?;
        if ticket.is_null() {
            return Err(Status::InvalidArgument);
        }
        let reserved =
            state.reserve_change(|initial| match unsafe { readback(context, initial) } {
                0 => Ok(()),
                _ => Err(Status::CommitUncertain),
            })?;
        unsafe { ticket.write(reserved) };
        Ok(())
    })
}

/// # Safety
/// State and both callback borrows must stay live throughout the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_backup_selection_with_lease(
    state: *mut std::ffi::c_void,
    expected: u64,
    only_when_idle: bool,
    read_committed: Option<unsafe extern "C" fn(*mut std::ffi::c_void) -> u32>,
    perform: Option<unsafe extern "C" fn(*mut std::ffi::c_void) -> u32>,
    context: *mut std::ffi::c_void,
) -> u32 {
    guard(|| {
        let state = unsafe { state.cast::<backup_location::SelectionState>().as_ref() }
            .ok_or(Status::InvalidArgument)?;
        let read_committed = read_committed.ok_or(Status::InvalidArgument)?;
        let perform = perform.ok_or(Status::InvalidArgument)?;
        state.with_lease(
            expected,
            only_when_idle,
            || {
                if unsafe { read_committed(context) } == Status::Ok as u32 {
                    Ok(())
                } else {
                    Err(Status::StorageUnavailable)
                }
            },
            || unsafe { perform(context) },
        )
    })
}

/// # Safety
/// State must be live. Both outputs are writable, aligned and disjoint.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_backup_selection_transition(
    state: *mut std::ffi::c_void,
    action: u32,
    expected: u64,
    observation: u32,
    generation: *mut u64,
    available: *mut u32,
) -> u32 {
    guard(|| {
        if state.is_null()
            || generation.is_null()
            || available.is_null()
            || !matches!(action, 0 | 1 | 3 | 4..=7)
        {
            return Err(Status::InvalidArgument);
        }
        let state = unsafe { &*state.cast::<backup_location::SelectionState>() };
        let (current, supported) = state.transition(action, expected, observation)?;
        unsafe {
            generation.write(current);
            available.write(u32::from(supported));
        }
        Ok(())
    })
}

/// Check the KDBX version header without creating a source or touching the host.
///
/// # Safety
/// A nonempty input must be readable for the duration of the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_vault_check_header(encrypted: *const u8, len: usize) -> u32 {
    guard(|| {
        let header = unsafe { bytes(encrypted, len, 12)? };
        vault_kdbx::check_supported_version(header).map_err(Status::from)
    })
}

/// # Safety
/// out_host must be null or point to writable, aligned, nonaliased u64 storage.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_host_create(out_host: *mut u64) -> u32 {
    guard(|| {
        if out_host.is_null() {
            return Err(Status::InvalidArgument);
        }
        // SAFETY: Validated non-null; remaining pointer guarantees are the caller's contract.
        unsafe {
            out_host.write(0);
        }
        let handle = hosts().create().map_err(Status::from)?;
        unsafe {
            out_host.write(handle);
        }
        Ok(())
    })
}

fn retire_host_capabilities(handle: u64) {
    recent_vaults::forget_title_source(handle);
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    source_departure::forget_host(handle);
    attachment_handoff::revoke(handle, None);
    protected_keychain::registration::clear(Some(handle), None, true);
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    typed_quick::clear(Some(handle), None);
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    protected_keychain::workspace::clear(Some(handle), None);
    typed_website::clear_host(Some(handle));
    typed_unlock::attempts::clear(Some(handle));
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    {
        local::attachment_lifecycle(|| local::clear_staged_host(Some(handle)));
        local::remove_host(handle);
    }
}

fn destroy_host(handle: u64) -> Result<(), CoreError> {
    let host = hosts().remove(handle)?;
    host.shutdown();
    retire_host_capabilities(handle);
    window_work::forget(handle);
    Ok(())
}

fn adopt_vault_source(candidate: u64, source: u64, previous: Option<u64>) -> Result<(), CoreError> {
    hosts().adopt_source(candidate, source, previous)?;
    if let Some(handle) = previous {
        retire_host_capabilities(handle);
    }
    Ok(())
}

#[unsafe(no_mangle)]
pub extern "C" fn kl_adopt_vault_source(candidate: u64, source: u64, previous: u64) -> u32 {
    guard(|| {
        adopt_vault_source(candidate, source, (previous != 0).then_some(previous))
            .map_err(Status::from)
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn kl_host_destroy(handle: u64) -> u32 {
    guard(|| destroy_host(handle).map_err(Status::from))
}

#[unsafe(no_mangle)]
pub extern "C" fn kl_host_lock_all(handle: u64) -> u32 {
    guard(|| {
        #[cfg(all(target_os = "macos", feature = "local-product"))]
        let result = local::attachment_lifecycle(|| {
            let result = host(handle)?.lock_all().map_err(Status::from);
            attachment_handoff::revoke(handle, None);
            local::clear_staged_host(Some(handle));
            local::clear_source_registrations(Some(handle));
            result
        });
        #[cfg(not(all(target_os = "macos", feature = "local-product")))]
        let result = {
            let result = host(handle).and_then(|host| host.lock_all().map_err(Status::from));
            attachment_handoff::revoke(handle, None);
            result
        };
        protected_keychain::registration::clear(Some(handle), None, true);
        #[cfg(all(target_os = "macos", feature = "local-product"))]
        typed_quick::clear(Some(handle), None);
        #[cfg(all(target_os = "macos", feature = "local-product"))]
        protected_keychain::workspace::clear(Some(handle), None);
        typed_website::clear_host(Some(handle));
        typed_unlock::attempts::clear(Some(handle));
        result
    })
}

/// Revoke session capabilities while retaining the selected ciphertext source.
fn lock_host_sessions(handle: u64) -> Result<(), CoreError> {
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    let result = local::attachment_lifecycle(|| {
        let result = hosts().get(handle)?.lock_sessions();
        attachment_handoff::revoke(handle, None);
        local::clear_staged_host(Some(handle));
        local::clear_source_registrations(Some(handle));
        result
    });
    #[cfg(not(all(target_os = "macos", feature = "local-product")))]
    let result = {
        let result = hosts().get(handle).and_then(|host| host.lock_sessions());
        attachment_handoff::revoke(handle, None);
        result
    };
    protected_keychain::registration::clear(Some(handle), None, false);
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    typed_quick::clear(Some(handle), None);
    typed_website::clear_host(Some(handle));
    typed_unlock::attempts::clear(Some(handle));
    result
}

/// Lock sessions while retaining source handles for a same-file unlock.
#[unsafe(no_mangle)]
pub extern "C" fn kl_host_lock_sessions(handle: u64) -> u32 {
    guard(|| lock_host_sessions(handle).map_err(Status::from))
}

/// Apply an OS session-lock event to all currently registered vault hosts.
#[unsafe(no_mangle)]
pub extern "C" fn kl_system_lock_sessions() -> u32 {
    guard(retire_system_sessions)
}

fn retire_system_sessions() -> Result<(), Status> {
    let mut result = Ok(());
    for handle in hosts().handles().map_err(Status::from)? {
        match lock_host_sessions(handle) {
            Ok(()) | Err(CoreError::InvalidHandle) => {}
            Err(error) => result = Err(Status::from(error)),
        }
    }
    result
}

/// Fence all live sessions before requesting the platform's clipboard cleanup.
/// # Safety
/// The callback and context are borrowed synchronously; the callback must not
/// unwind into Rust. No host mutex is held when calling it.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_system_lock_sessions_with_clipboard(
    clear: Option<unsafe extern "C" fn(*mut std::ffi::c_void) -> bool>,
    context: *mut std::ffi::c_void,
) -> u32 {
    guard(|| {
        let clear = clear.ok_or(Status::InvalidArgument)?;
        let retired = retire_system_sessions();
        if unsafe { clear(context) } {
            retired
        } else {
            Err(Status::StorageUnavailable)
        }
    })
}

#[repr(C)]
#[derive(Default, Debug, Clone, Copy)]
pub struct KlSourceReadTicket {
    pub source: u64,
    pub request: u64,
}
impl From<KlSourceReadTicket> for vault_application::source::SourceReadTicket {
    fn from(value: KlSourceReadTicket) -> Self {
        Self {
            source: value.source,
            request: value.request,
        }
    }
}

/// # Safety
/// out_source must be null or writable, aligned, nonaliased u64 storage.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_source_create(host_handle: u64, out_source: *mut u64) -> u32 {
    guard(|| {
        if out_source.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe {
            out_source.write(0);
        }
        let source = host(host_handle)?.source_create().map_err(Status::from)?;
        unsafe {
            out_source.write(source);
        }
        Ok(())
    })
}

/// # Safety
/// out_ticket must be null or writable, aligned, nonaliased ticket storage.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_source_read_begin(
    host_handle: u64,
    source: u64,
    out_ticket: *mut KlSourceReadTicket,
) -> u32 {
    guard(|| {
        if out_ticket.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe {
            out_ticket.write(KlSourceReadTicket::default());
        }
        let ticket = host(host_handle)?
            .source_read_begin(source)
            .map_err(Status::from)?;
        protected_keychain::registration::clear(Some(host_handle), Some(source), false);
        #[cfg(all(target_os = "macos", feature = "local-product"))]
        typed_quick::clear(Some(host_handle), Some(source));
        typed_unlock::attempts::clear_source(host_handle, source);
        unsafe {
            out_ticket.write(KlSourceReadTicket {
                source: ticket.source,
                request: ticket.request,
            });
        }
        Ok(())
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn kl_source_read_cancel(host_handle: u64, ticket: KlSourceReadTicket) -> u32 {
    guard(|| {
        host(host_handle)?
            .source_read_cancel(ticket.into())
            .map_err(Status::from)
    })
}

fn publish_kdbx_source(
    host: &CoreHost,
    ticket: vault_application::source::SourceReadTicket,
    encrypted: &[u8],
) -> Result<vault_application::storage::StorageVersion, CoreError> {
    host.source_read_publish_checked(ticket, encrypted, vault_kdbx::check_supported_version)
}

/// # Safety
/// encrypted must satisfy the input borrow contract; out_version must be null or
/// writable, aligned, nonoverlapping u64 storage.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_source_read_publish(
    host_handle: u64,
    ticket: KlSourceReadTicket,
    encrypted: *const u8,
    encrypted_len: usize,
    out_version: *mut u64,
) -> u32 {
    guard(|| {
        if out_version.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe {
            out_version.write(0);
        }
        let encrypted = unsafe { bytes(encrypted, encrypted_len, MAX_DATABASE_BYTES)? };
        let host = host(host_handle)?;
        let version = publish_kdbx_source(&host, ticket.into(), encrypted).map_err(Status::from)?;
        unsafe {
            out_version.write(version.0);
        }
        Ok(())
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn kl_source_revoke(host_handle: u64, source: u64) -> u32 {
    guard(|| {
        protected_keychain::registration::clear(Some(host_handle), Some(source), true);
        #[cfg(all(target_os = "macos", feature = "local-product"))]
        typed_quick::clear(Some(host_handle), Some(source));
        #[cfg(all(target_os = "macos", feature = "local-product"))]
        protected_keychain::workspace::clear(Some(host_handle), Some(source));
        typed_website::clear_host(Some(host_handle));
        typed_unlock::attempts::clear_source(host_handle, source);
        #[cfg(all(target_os = "macos", feature = "local-product"))]
        {
            local::attachment_lifecycle(|| {
                let result = host(host_handle)?
                    .source_revoke(source)
                    .map_err(Status::from);
                local::clear_staged_host(Some(host_handle));
                local::clear_source_registrations(Some(host_handle));
                typed_website::clear_host(Some(host_handle));
                typed_unlock::attempts::clear_source(host_handle, source);
                result
            })
        }
        #[cfg(not(all(target_os = "macos", feature = "local-product")))]
        {
            let result = host(host_handle)?
                .source_revoke(source)
                .map_err(Status::from);
            typed_website::clear_host(Some(host_handle));
            typed_unlock::attempts::clear_source(host_handle, source);
            result
        }
    })
}

/// # Safety
/// Inputs must be readable for their lengths and not overlap writable out_token.
/// out_token must be null or writable/aligned. Password is UTF-8, not NUL terminated.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_vault_unlock(
    host_handle: u64,
    encrypted: *const u8,
    encrypted_len: usize,
    password: *const u8,
    password_len: usize,
    out_token: *mut KlSessionToken,
) -> u32 {
    unsafe {
        kl_vault_unlock_with_keyfile(
            host_handle,
            encrypted,
            encrypted_len,
            password,
            password_len,
            std::ptr::null(),
            0,
            1,
            out_token,
        )
    }
}

fn validate_unlock_credential_flags(
    flags: u32,
    password: *const u8,
    password_len: usize,
    keyfile: *const u8,
    keyfile_len: usize,
) -> Result<(), Status> {
    if flags == 0
        || flags & !3 != 0
        || (flags & 1 == 0 && (!password.is_null() || password_len != 0))
        || (flags & 2 == 0 && (!keyfile.is_null() || keyfile_len != 0))
    {
        return Err(Status::InvalidArgument);
    }
    Ok(())
}

/// The caller validates flags and upholds the borrowed C input contract.
unsafe fn read_unlock_credentials<'a>(
    flags: u32,
    password: *const u8,
    password_len: usize,
    keyfile: *const u8,
    keyfile_len: usize,
) -> Result<UnlockCredentials<'a>, Status> {
    let password = if flags & 1 != 0 {
        Some(
            std::str::from_utf8(unsafe { bytes(password, password_len, MAX_PASSWORD_BYTES)? })
                .map_err(|_| Status::InvalidArgument)?,
        )
    } else {
        None
    };
    let keyfile = if flags & 2 != 0 {
        Some(unsafe { bytes(keyfile, keyfile_len, MAX_KEYFILE_BYTES)? })
    } else {
        None
    };
    Ok(UnlockCredentials { password, keyfile })
}

/// # Safety
/// Same borrowed-memory/output rules as kl_vault_unlock. Flags: password=1, keyfile=2.
/// An absent component must have a NULL pointer and zero length. See C header.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_vault_unlock_with_keyfile(
    host_handle: u64,
    encrypted: *const u8,
    encrypted_len: usize,
    password: *const u8,
    password_len: usize,
    keyfile: *const u8,
    keyfile_len: usize,
    credential_flags: u32,
    out_token: *mut KlSessionToken,
) -> u32 {
    guard(|| {
        if out_token.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe {
            out_token.write(KlSessionToken::default());
        }
        validate_unlock_credential_flags(
            credential_flags,
            password,
            password_len,
            keyfile,
            keyfile_len,
        )?;
        let host = host(host_handle)?;
        let encrypted = unsafe { bytes(encrypted, encrypted_len, MAX_DATABASE_BYTES)? };
        let credentials = unsafe {
            read_unlock_credentials(
                credential_flags,
                password,
                password_len,
                keyfile,
                keyfile_len,
            )?
        };
        let token = host
            .unlock_with_credentials(&KdbxCodec, encrypted, credentials)
            .map_err(Status::from)?;
        unsafe {
            out_token.write(KlSessionToken {
                handle: token.handle,
                epoch: token.epoch,
            });
        }
        Ok(())
    })
}

/// # Safety
/// Same borrowed-memory/output rules as kl_vault_unlock. Flags: password=1, keyfile=2.
/// An absent component must have a NULL pointer and zero length. See C header.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_source_unlock(
    host_handle: u64,
    source: u64,
    password: *const u8,
    password_len: usize,
    keyfile: *const u8,
    keyfile_len: usize,
    credential_flags: u32,
    out_token: *mut KlSessionToken,
) -> u32 {
    guard(|| {
        if out_token.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe {
            out_token.write(KlSessionToken::default());
        }
        validate_unlock_credential_flags(
            credential_flags,
            password,
            password_len,
            keyfile,
            keyfile_len,
        )?;
        let host = host(host_handle)?;
        let credentials = unsafe {
            read_unlock_credentials(
                credential_flags,
                password,
                password_len,
                keyfile,
                keyfile_len,
            )?
        };
        let token = host
            .unlock_source(&KdbxCodec, source, credentials)
            .map_err(Status::from)?;
        unsafe {
            out_token.write(KlSessionToken {
                handle: token.handle,
                epoch: token.epoch,
            });
        }
        Ok(())
    })
}

/// # Safety
/// out_status must be null or aligned, writable, nonaliased storage.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_session_status(
    host_handle: u64,
    session: u64,
    out_status: *mut KlSessionStatus,
) -> u32 {
    guard(|| {
        if out_status.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe {
            out_status.write(KlSessionStatus::default());
        }
        let status = host(host_handle)?.status(session).map_err(Status::from)?;
        unsafe {
            out_status.write(KlSessionStatus {
                epoch: status.epoch,
                unlocked: u32::from(status.unlocked),
                reserved: 0,
            });
        }
        Ok(())
    })
}

/// # Safety
/// Writable nonaliasing u64, zero on error. Metadata only; no model mutex or IO.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_session_revision(
    owner: u64,
    token: KlSessionToken,
    out: *mut u64,
) -> u32 {
    guard(|| unsafe {
        if out.is_null() {
            return Err(Status::InvalidArgument);
        }
        out.write(0);
        let revision = host(owner)?
            .session_revision(SessionToken {
                handle: token.handle,
                epoch: token.epoch,
            })
            .map_err(Status::from)?;
        out.write(revision);
        Ok(())
    })
}

/// # Safety
/// Caller-owned UTF-8 JSON output follows kl_entries_page. The name comes
/// from authenticated metadata; lock/shutdown revoke the query by epoch.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_session_vault_name(
    owner: u64,
    token: KlSessionToken,
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    guard(|| unsafe {
        json_output(buffer, capacity, out_len, || {
            let name = host(owner)?
                .vault_name(SessionToken {
                    handle: token.handle,
                    epoch: token.epoch,
                })
                .map_err(Status::from)?;
            serde_json::to_vec(&name).map_err(|_| Status::Internal)
        })
    })
}

/// # Safety
/// out_status must satisfy kl_session_status's output storage requirements.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_session_lock(
    host_handle: u64,
    session: u64,
    out_status: *mut KlSessionStatus,
) -> u32 {
    guard(|| {
        if out_status.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe {
            out_status.write(KlSessionStatus::default());
        }
        typed_website::clear_session(host_handle, session);
        #[cfg(all(target_os = "macos", feature = "local-product"))]
        let status = local::attachment_lifecycle(|| {
            let result = host(host_handle)?.lock(session).map_err(Status::from);
            local::clear_staged_session(host_handle, session);
            local::clear_source_registrations(Some(host_handle));
            result
        })?;
        #[cfg(not(all(target_os = "macos", feature = "local-product")))]
        let status = host(host_handle)?.lock(session).map_err(Status::from)?;
        attachment_handoff::revoke(host_handle, Some((session, None)));
        typed_website::clear_session(host_handle, session);
        unsafe {
            out_status.write(KlSessionStatus {
                epoch: status.epoch,
                unlocked: 0,
                reserved: 0,
            });
        }
        Ok(())
    })
}

#[unsafe(no_mangle)]
pub extern "C" fn kl_session_close(host_handle: u64, session: u64) -> u32 {
    guard(|| {
        typed_website::clear_session(host_handle, session);
        #[cfg(all(target_os = "macos", feature = "local-product"))]
        {
            local::attachment_lifecycle(|| {
                let result = host(host_handle)?.close(session).map_err(Status::from);
                attachment_handoff::revoke(host_handle, Some((session, None)));
                local::clear_staged_session(host_handle, session);
                local::clear_source_registrations(Some(host_handle));
                typed_website::clear_session(host_handle, session);
                result
            })
        }
        #[cfg(not(all(target_os = "macos", feature = "local-product")))]
        {
            let result = host(host_handle)?.close(session).map_err(Status::from);
            attachment_handoff::revoke(host_handle, Some((session, None)));
            typed_website::clear_session(host_handle, session);
            result
        }
    })
}

/// Close only the exact accepted epoch after a platform adoption failure. A
/// stale cleanup never closes a later session epoch or clears its capabilities.
fn close_session_token(host_handle: u64, token: SessionToken) -> Result<(), CoreError> {
    let host = hosts().get(host_handle)?;
    close_session_token_in(host_handle, &host, token)
}

fn close_session_token_in(
    host_handle: u64,
    host: &CoreHost,
    token: SessionToken,
) -> Result<(), CoreError> {
    let close = || {
        host.close_token(token)?;
        attachment_handoff::revoke(host_handle, Some((token.handle, Some(token.epoch))));
        typed_website::clear_session(host_handle, token.handle);
        #[cfg(all(target_os = "macos", feature = "local-product"))]
        local::clear_staged_session(host_handle, token.handle);
        Ok(())
    };
    #[cfg(all(target_os = "macos", feature = "local-product"))]
    {
        local::attachment_lifecycle(close)
    }
    #[cfg(not(all(target_os = "macos", feature = "local-product")))]
    {
        close()
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn kl_session_close_token(host_handle: u64, token: KlSessionToken) -> u32 {
    guard(|| {
        close_session_token(
            host_handle,
            SessionToken {
                handle: token.handle,
                epoch: token.epoch,
            },
        )
        .map_err(Status::from)
    })
}

/// # Safety
/// out_len must be aligned and writable, separate from the buffer.
/// A non-null buffer must be writable for capacity bytes. Both outputs must not overlap.
/// With a null buffer capacity must be zero; out_len reports required bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_entries_page(
    host_handle: u64,
    token: KlSessionToken,
    offset: u64,
    limit: u32,
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    guard(|| {
        if out_len.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe {
            out_len.write(0);
        }
        if buffer.is_null() && capacity != 0 {
            return Err(Status::InvalidArgument);
        }
        let page = host(host_handle)?
            .page(
                SessionToken {
                    handle: token.handle,
                    epoch: token.epoch,
                },
                offset,
                limit,
            )
            .map_err(Status::from)?;
        let json = serde_json::to_vec(&page).map_err(|_| Status::Internal)?;
        unsafe {
            out_len.write(json.len());
        }
        if capacity < json.len() {
            return Err(Status::BufferTooSmall);
        }
        if !json.is_empty() {
            // A nonempty result cannot reach here with a null, zero-capacity buffer.
            unsafe {
                std::ptr::copy_nonoverlapping(json.as_ptr(), buffer, json.len());
            }
        }
        Ok(())
    })
}

/// # Safety
/// Same output contract as kl_entries_page; tag is bounded UTF-8 metadata.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_entries_by_tag(
    host_handle: u64,
    token: KlSessionToken,
    tag: *const u8,
    tag_len: usize,
    offset: u64,
    limit: u32,
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    guard(|| unsafe {
        if out_len.is_null() {
            return Err(Status::InvalidArgument);
        }
        out_len.write(0);
        if buffer.is_null() && capacity != 0 {
            return Err(Status::InvalidArgument);
        }
        let tag =
            std::str::from_utf8(bytes(tag, tag_len, 128)?).map_err(|_| Status::InvalidArgument)?;
        let page = host(host_handle)?
            .entries_by_tag(
                SessionToken {
                    handle: token.handle,
                    epoch: token.epoch,
                },
                tag,
                offset,
                limit,
            )
            .map_err(Status::from)?;
        let json = serde_json::to_vec(&page).map_err(|_| Status::Internal)?;
        out_len.write(json.len());
        if capacity < json.len() {
            return Err(Status::BufferTooSmall);
        }
        if !json.is_empty() {
            std::ptr::copy_nonoverlapping(json.as_ptr(), buffer, json.len());
        }
        Ok(())
    })
}

#[repr(C)]
#[derive(Default, Debug, Clone, Copy)]
pub struct KlHostCursor {
    pub stream: u64,
    pub sequence: u64,
}

// Same ownership/zero-output contract as entries_page; queries never drain or
// acknowledge the journal, including size probes and BUFFER_TOO_SMALL retries.
unsafe fn json_output(
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
    query: impl FnOnce() -> Result<Vec<u8>, Status>,
) -> Result<(), Status> {
    unsafe { json_output_limited(buffer, capacity, out_len, 64 * 1024, query) }
}

unsafe fn json_output_limited(
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
    maximum: usize,
    query: impl FnOnce() -> Result<Vec<u8>, Status>,
) -> Result<(), Status> {
    if out_len.is_null() {
        return Err(Status::InvalidArgument);
    }
    unsafe {
        out_len.write(0);
    }
    if buffer.is_null() && capacity != 0 {
        return Err(Status::InvalidArgument);
    }
    let json = zeroize::Zeroizing::new(query()?);
    if json.len() > maximum {
        return Err(Status::ResourceLimit);
    }
    unsafe {
        out_len.write(json.len());
    }
    if capacity < json.len() {
        return Err(Status::BufferTooSmall);
    }
    if !json.is_empty() {
        unsafe {
            std::ptr::copy_nonoverlapping(json.as_ptr(), buffer, json.len());
        }
    }
    Ok(())
}

/// # Safety
/// buffer/out_len must satisfy the kl_entries_page caller-owned output contract.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_host_snapshot(
    host_handle: u64,
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    guard(|| unsafe {
        json_output(buffer, capacity, out_len, || {
            let snapshot = host(host_handle)?.host_snapshot().map_err(Status::from)?;
            serde_json::to_vec(&snapshot).map_err(|_| Status::Internal)
        })
    })
}

/// # Safety
/// buffer/out_len must satisfy the kl_entries_page caller-owned output contract.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_host_events(
    host_handle: u64,
    after: KlHostCursor,
    limit: u32,
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    guard(|| unsafe {
        json_output(buffer, capacity, out_len, || {
            let batch = host(host_handle)?
                .host_events(
                    HostCursor {
                        stream: after.stream,
                        sequence: after.sequence,
                    },
                    limit as usize,
                )
                .map_err(Status::from)?;
            serde_json::to_vec(&batch).map_err(|_| Status::Internal)
        })
    })
}

/// # Safety
/// Same caller-owned output contract as kl_entries_page; token is passed by value.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_session_write_status(
    host_handle: u64,
    token: KlSessionToken,
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    guard(|| unsafe {
        json_output(buffer, capacity, out_len, || {
            let status = host(host_handle)?
                .write_status(SessionToken {
                    handle: token.handle,
                    epoch: token.epoch,
                })
                .map_err(Status::from)?;
            serde_json::to_vec(&status).map_err(|_| Status::Internal)
        })
    })
}

/// # Safety
/// Borrowed UTF-8 inputs and caller-owned JSON outputs obey keeplune.h.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_entry_detail(
    host_handle: u64,
    token: KlSessionToken,
    id: *const u8,
    id_len: usize,
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    guard(|| unsafe {
        json_output_limited(buffer, capacity, out_len, 256 * 1024, || {
            let id = std::str::from_utf8(bytes(id, id_len, 256)?)
                .map_err(|_| Status::InvalidArgument)?;
            let value = host(host_handle)?
                .entry_detail(
                    SessionToken {
                        handle: token.handle,
                        epoch: token.epoch,
                    },
                    id,
                )
                .map_err(Status::from)?;
            serde_json::to_vec(&value).map_err(|_| Status::Internal)
        })
    })
}
/// # Safety
/// Same contract as kl_entry_detail. The output contains a secret; caller clears
/// it after use and rejects late results on lock/selection change.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_entry_field(
    host_handle: u64,
    token: KlSessionToken,
    id: *const u8,
    id_len: usize,
    field: *const u8,
    field_len: usize,
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    guard(|| unsafe {
        json_output(buffer, capacity, out_len, || {
            let id = std::str::from_utf8(bytes(id, id_len, 256)?)
                .map_err(|_| Status::InvalidArgument)?;
            let field = std::str::from_utf8(bytes(field, field_len, 4096)?)
                .map_err(|_| Status::InvalidArgument)?;
            let value = host(host_handle)?
                .field_value(
                    SessionToken {
                        handle: token.handle,
                        epoch: token.epoch,
                    },
                    id,
                    field,
                )
                .map_err(Status::from)?;
            serde_json::to_vec(&value).map_err(|_| Status::Internal)
        })
    })
}
/// # Safety
/// Same borrowed inputs/output contract as kl_entry_detail. The stored `otp`
/// URI and secret never leave Core; output contains only the generated code and
/// timing metadata. `unix_seconds == 0` uses the current system clock.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_entry_totp(
    host_handle: u64,
    token: KlSessionToken,
    id: *const u8,
    id_len: usize,
    unix_seconds: u64,
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    guard(|| unsafe {
        json_output_limited(buffer, capacity, out_len, 1024, || {
            let id = std::str::from_utf8(bytes(id, id_len, 256)?)
                .map_err(|_| Status::InvalidArgument)?;
            let timestamp = if unix_seconds == 0 {
                std::time::SystemTime::now()
                    .duration_since(std::time::UNIX_EPOCH)
                    .map_err(|_| Status::Internal)?
                    .as_secs()
            } else {
                unix_seconds
            };
            let value = host(host_handle)?
                .entry_totp(
                    SessionToken {
                        handle: token.handle,
                        epoch: token.epoch,
                    },
                    id,
                    timestamp,
                )
                .map_err(Status::from)?;
            serde_json::to_vec(&value).map_err(|_| Status::Internal)
        })
    })
}
/// Select one unambiguous decoded QR payload without copying it to the caller.
///
/// # Safety
/// Input is a bounded JSON string array and must be readable. index must be
/// writable and disjoint from the input. No index is written on failure.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_totp_image_payload_index(
    candidates: *const u8,
    len: usize,
    index: *mut usize,
) -> u32 {
    guard(|| {
        if index.is_null() {
            return Err(Status::InvalidArgument);
        }
        let raw = unsafe { bytes(candidates, len, 1024 * 1024)? };
        let decoded = serde_json::from_slice::<Vec<String>>(raw)
            .map(zeroize::Zeroizing::new)
            .map_err(|_| Status::InvalidArgument)?;
        typed_totp::unique_image_payload(decoded.iter().map(String::as_bytes))?;
        unsafe { index.write(0) };
        Ok(())
    })
}

/// Validate an `otpauth://totp/` URI without exposing the secret or generating
/// a code. Returns `{"valid":false}` for a malformed/unrecognized URI and
/// `{"valid":true,algorithm,digits,period}` otherwise. No session is required.
///
/// # Safety
/// `uri` is borrowed for the call; output follows the bounded JSON contract.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_totp_validate(
    uri: *const u8,
    uri_len: usize,
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    guard(|| unsafe {
        json_output_limited(buffer, capacity, out_len, 1024, || {
            let uri = std::str::from_utf8(bytes(uri, uri_len, 4096)?)
                .map_err(|_| Status::InvalidArgument)?;
            let value = match vault_domain::totp::TotpConfig::parse(uri) {
                Ok(config) => serde_json::json!({
                    "valid": true,
                    "algorithm": config.algorithm().as_str(),
                    "digits": config.digits(),
                    "period": config.period(),
                }),
                Err(_) => serde_json::json!({ "valid": false }),
            };
            serde_json::to_vec(&value).map_err(|_| Status::Internal)
        })
    })
}
/// # Safety
/// Same borrowed inputs/output contract as kl_entry_detail; query <=4096 bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_entries_search(
    host_handle: u64,
    token: KlSessionToken,
    query: *const u8,
    query_len: usize,
    offset: u64,
    limit: u32,
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    guard(|| unsafe {
        json_output_limited(buffer, capacity, out_len, 2 * 1024 * 1024, || {
            let query = std::str::from_utf8(bytes(query, query_len, 4096)?)
                .map_err(|_| Status::InvalidArgument)?;
            let value = host(host_handle)?
                .search(
                    SessionToken {
                        handle: token.handle,
                        epoch: token.epoch,
                    },
                    query,
                    offset,
                    limit,
                )
                .map_err(Status::from)?;
            serde_json::to_vec(&value).map_err(|_| Status::Internal)
        })
    })
}

/// # Safety
/// Caller-owned output follows entries_page. Bounded metadata, max100 groups.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_groups_page(
    host_handle: u64,
    token: KlSessionToken,
    offset: u64,
    limit: u32,
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    guard(|| unsafe {
        json_output_limited(buffer, capacity, out_len, 2 * 1024 * 1024, || {
            let page = host(host_handle)?
                .groups(
                    SessionToken {
                        handle: token.handle,
                        epoch: token.epoch,
                    },
                    offset,
                    limit,
                )
                .map_err(Status::from)?;
            serde_json::to_vec(&page).map_err(|_| Status::Internal)
        })
    })
}
/// # Safety
/// Group UTF8<=256 bytes and caller-owned output follow entry query contracts.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_group_entries_page(
    host_handle: u64,
    token: KlSessionToken,
    group: *const u8,
    group_len: usize,
    offset: u64,
    limit: u32,
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    guard(|| unsafe {
        json_output_limited(buffer, capacity, out_len, 2 * 1024 * 1024, || {
            let group = std::str::from_utf8(bytes(group, group_len, 256)?)
                .map_err(|_| Status::InvalidArgument)?;
            let page = host(host_handle)?
                .page_in_group(
                    SessionToken {
                        handle: token.handle,
                        epoch: token.epoch,
                    },
                    group,
                    offset,
                    limit,
                )
                .map_err(Status::from)?;
            serde_json::to_vec(&page).map_err(|_| Status::Internal)
        })
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn totp_validation_returns_metadata_without_the_secret_or_a_session() {
        let uri =
            b"otpauth://totp/Synthetic?secret=JBSWY3DPEHPK3PXP&algorithm=SHA256&digits=8&period=60";
        let mut buffer = [0u8; 1024];
        let mut length = 0usize;
        let status = unsafe {
            kl_totp_validate(
                uri.as_ptr(),
                uri.len(),
                buffer.as_mut_ptr(),
                buffer.len(),
                &mut length,
            )
        };
        assert_eq!(status, 0);
        let value: serde_json::Value =
            serde_json::from_slice(&buffer[..length]).expect("bounded JSON");
        assert_eq!(value["valid"], true);
        assert_eq!(value["algorithm"], "SHA256");
        assert_eq!(value["digits"], 8);
        assert_eq!(value["period"], 60);
        assert!(!String::from_utf8_lossy(&buffer[..length]).contains("JBSW"));
        let invalid = b"https://example.invalid/not-totp";
        let status = unsafe {
            kl_totp_validate(
                invalid.as_ptr(),
                invalid.len(),
                buffer.as_mut_ptr(),
                buffer.len(),
                &mut length,
            )
        };
        assert_eq!(status, 0);
        let value: serde_json::Value = serde_json::from_slice(&buffer[..length]).unwrap();
        assert_eq!(value["valid"], false);
    }

    #[test]
    fn abi_panic_hook_redacts_payload_and_preserves_embedding_hook_outside() {
        let _gate = ABI_TEST_GATE.lock().unwrap_or_else(|p| p.into_inner());
        if std::env::var_os("KEEPLUNE_INTERNAL_PANIC_CHILD").is_some() {
            assert_eq!(
                guard(|| panic!("SYNTHETIC_INSIDE_ABI_SENTINEL")),
                Status::Internal as u32
            );
            let outside = catch_unwind(|| panic!("SYNTHETIC_OUTSIDE_ABI_SENTINEL"));
            assert!(outside.is_err());
            return;
        }
        let result = std::process::Command::new(std::env::current_exe().unwrap())
            .args([
                "--exact",
                "tests::abi_panic_hook_redacts_payload_and_preserves_embedding_hook_outside",
                "--nocapture",
            ])
            .env("KEEPLUNE_INTERNAL_PANIC_CHILD", "1")
            .output()
            .unwrap();
        assert!(result.status.success());
        let mut output = result.stdout;
        output.extend(result.stderr);
        assert!(
            !output
                .windows(b"SYNTHETIC_INSIDE_ABI_SENTINEL".len())
                .any(|s| s == b"SYNTHETIC_INSIDE_ABI_SENTINEL")
        );
        assert!(
            output
                .windows(b"SYNTHETIC_OUTSIDE_ABI_SENTINEL".len())
                .any(|s| s == b"SYNTHETIC_OUTSIDE_ABI_SENTINEL")
        );
    }
    #[test]
    fn null_outputs_invalid_handles_and_double_destroy_are_safe() {
        let _gate = ABI_TEST_GATE.lock().unwrap_or_else(|p| p.into_inner());
        assert_eq!(
            kl_local_abi_version(),
            2 * u32::from(cfg!(all(target_os = "macos", feature = "local-product")))
        );
        unsafe {
            assert_eq!(
                kl_host_create(std::ptr::null_mut()),
                Status::InvalidArgument as u32
            );
            let mut handle = 0;
            assert_eq!(kl_host_create(&mut handle), 0);
            assert_ne!(handle, 0);
            let mut status = KlSessionStatus::default();
            assert_eq!(
                kl_session_status(handle, 0, &mut status),
                Status::InvalidHandle as u32
            );
            let mut token = KlSessionToken {
                handle: 9,
                epoch: 9,
            };
            assert_eq!(
                kl_vault_unlock(handle, std::ptr::null(), 1, std::ptr::null(), 0, &mut token),
                Status::InvalidArgument as u32
            );
            assert_eq!(token.handle, 0);
            assert_eq!(kl_abi_version(), 32);
            let mut lifecycle_len = 99;
            assert_eq!(
                kl_session_write_status(handle, token, std::ptr::null_mut(), 1, &mut lifecycle_len),
                Status::InvalidArgument as u32
            );
            assert_eq!(lifecycle_len, 0);
            assert_eq!(
                kl_session_write_status(
                    handle,
                    token,
                    std::ptr::null_mut(),
                    0,
                    std::ptr::null_mut()
                ),
                Status::InvalidArgument as u32
            );
            lifecycle_len = 99;
            assert_eq!(
                kl_session_write_status(handle, token, std::ptr::null_mut(), 0, &mut lifecycle_len),
                Status::InvalidHandle as u32
            );
            assert_eq!(lifecycle_len, 0);

            assert_eq!(
                kl_host_snapshot(handle, std::ptr::null_mut(), 0, std::ptr::null_mut()),
                Status::InvalidArgument as u32
            );
            assert_eq!(
                kl_host_snapshot(handle, std::ptr::null_mut(), 1, &mut lifecycle_len),
                Status::InvalidArgument as u32
            );
            assert_eq!(lifecycle_len, 0);
            for limit in [0, 65, u32::MAX] {
                lifecycle_len = 99;
                assert_eq!(
                    kl_host_events(
                        handle,
                        KlHostCursor::default(),
                        limit,
                        std::ptr::null_mut(),
                        0,
                        &mut lifecycle_len
                    ),
                    Status::InvalidArgument as u32
                );
                assert_eq!(lifecycle_len, 0);
            }
            let mut source = 99;
            assert_eq!(
                kl_source_create(handle, std::ptr::null_mut()),
                Status::InvalidArgument as u32
            );
            assert_eq!(kl_source_create(handle, &mut source), 0);
            assert_eq!(
                kl_source_read_begin(handle, source, std::ptr::null_mut()),
                Status::InvalidArgument as u32
            );
            let mut ticket = KlSourceReadTicket::default();
            assert_eq!(kl_source_read_begin(handle, source, &mut ticket), 0);
            let mut version = 99;
            assert_eq!(
                kl_source_read_publish(handle, ticket, std::ptr::null(), 1, &mut version),
                Status::InvalidArgument as u32
            );
            assert_eq!(version, 0);
            assert_eq!(
                kl_source_read_publish(handle, ticket, std::ptr::null(), 0, std::ptr::null_mut()),
                Status::InvalidArgument as u32
            );
            assert_eq!(kl_source_read_cancel(handle, ticket), 0);
            assert_eq!(
                kl_source_read_publish(handle, ticket, std::ptr::null(), 0, &mut version),
                Status::StaleEpoch as u32
            );
            assert_eq!(version, 0);
            assert_eq!(kl_source_revoke(handle, source), 0);
            assert_eq!(
                kl_source_revoke(handle, source),
                Status::InvalidHandle as u32
            );

            for flags in [0, 4, u32::MAX] {
                token = KlSessionToken {
                    handle: 9,
                    epoch: 9,
                };
                assert_eq!(
                    kl_vault_unlock_with_keyfile(
                        handle,
                        std::ptr::null(),
                        0,
                        std::ptr::null(),
                        0,
                        std::ptr::null(),
                        0,
                        flags,
                        &mut token
                    ),
                    Status::InvalidArgument as u32
                );
                assert_eq!((token.handle, token.epoch), (0, 0));
            }
            assert_eq!(
                kl_vault_unlock_with_keyfile(
                    handle,
                    std::ptr::null(),
                    0,
                    std::ptr::null(),
                    0,
                    std::ptr::null(),
                    MAX_KEYFILE_BYTES + 1,
                    2,
                    &mut token
                ),
                Status::ResourceLimit as u32
            );
            assert_eq!((token.handle, token.epoch), (0, 0));
            assert_eq!(
                Status::from(CoreError::InvalidKeyFile),
                Status::InvalidKeyFile
            );
            assert_eq!(kl_host_destroy(handle), 0);
            lifecycle_len = 99;
            assert_eq!(
                kl_host_snapshot(handle, std::ptr::null_mut(), 0, &mut lifecycle_len),
                Status::InvalidHandle as u32
            );
            assert_eq!(lifecycle_len, 0);

            assert_eq!(kl_host_destroy(handle), Status::InvalidHandle as u32);
            assert_eq!(kl_host_lock_all(handle), Status::InvalidHandle as u32);
            // A contained unwind must fail closed rather than leave published hosts usable.
            let mut panic_host = 0;
            assert_eq!(kl_host_create(&mut panic_host), 0);
            assert_eq!(
                guard(|| panic!("synthetic ABI unwind")),
                Status::Internal as u32
            );
            assert_eq!(kl_host_destroy(panic_host), Status::InvalidHandle as u32);
        }
    }
}

mod creation_flow;

mod save_handoff;

mod mutation_flow;

mod settings_flow;
