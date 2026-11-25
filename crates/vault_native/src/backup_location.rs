//! Shared, durable selection of the automatic backup directory. External
//! references stay opaque to shared policy; only the OS capability adapter
//! resolves their platform representation.
use crate::{
    Status,
    recent_vaults::{lock, private_options, require_private_file},
};
#[cfg(target_os = "macos")]
use std::fs::File;
use std::{
    io::{ErrorKind, Read, Write},
    path::Path,
};

const INDEX: &str = "backup-location-v1";
#[cfg(all(target_os = "macos", feature = "local-product"))]
pub(crate) fn save_backup_error(error: vault_application::storage::StorageError) -> Status {
    use vault_application::storage::StorageError;
    match error {
        StorageError::CommitUncertain => Status::CommitUncertain,
        StorageError::RecoveryRequired => Status::RecoveryRequired,
        _ => Status::BackupFailed,
    }
}

const LOCK: &str = "backup-location.lock";
pub(crate) const MAX_REFERENCE: usize = 1024 * 1024 + 65536;

const MAX_BOOKMARK: usize = 1024 * 1024;
const MAX_DISPLAY_PATH: usize = 32768;

fn valid_display_path(path: &str) -> bool {
    path.starts_with('/')
        && path.len() <= MAX_DISPLAY_PATH
        && path
            .chars()
            .all(|character| character >= ' ' && character != '\u{7f}')
}

/// # Safety
/// Input and output are disjoint buffers as specified in keeplune.h.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_backup_reference_encode(
    path: *const u8,
    path_len: usize,
    bookmark: *const u8,
    bookmark_len: usize,
    out: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    crate::guard(|| unsafe {
        crate::json_output_limited(out, capacity, out_len, MAX_REFERENCE, || {
            let path = std::str::from_utf8(crate::bytes(path, path_len, MAX_DISPLAY_PATH)?)
                .map_err(|_| Status::InvalidArgument)?;
            let bookmark = crate::bytes(bookmark, bookmark_len, MAX_BOOKMARK)?;
            if !valid_display_path(path) || bookmark.is_empty() {
                return Err(Status::InvalidArgument);
            }
            let mut record = plist::Dictionary::new();
            record.insert("version".into(), plist::Value::Integer(1_u64.into()));
            record.insert("bookmark".into(), plist::Value::Data(bookmark.to_vec()));
            record.insert("path".into(), plist::Value::String(path.to_owned()));
            let mut encoded = Vec::new();
            plist::Value::Dictionary(record)
                .to_writer_binary(&mut encoded)
                .map_err(|_| Status::Internal)?;
            Ok(encoded)
        })
    })
}

type BackupReferenceFields =
    unsafe extern "C" fn(*mut std::ffi::c_void, *const u8, usize, *const u8, usize);

/// # Safety
/// The input is readable and the callback uses its borrowed fields synchronously.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_backup_reference_decode(
    data: *const u8,
    len: usize,
    emit: Option<BackupReferenceFields>,
    context: *mut std::ffi::c_void,
) -> u32 {
    crate::guard(|| {
        let emit = emit.ok_or(Status::InvalidArgument)?;
        let input = unsafe { crate::bytes(data, len, MAX_REFERENCE)? };
        let record = plist::Value::from_reader(std::io::Cursor::new(input)).ok();
        let (path, bookmark) = reference_fields(record.as_ref());
        let (grant, count) =
            bookmark.map_or((std::ptr::null(), 0), |bytes| (bytes.as_ptr(), bytes.len()));
        unsafe { emit(context, path.as_ptr(), path.len(), grant, count) };
        Ok(())
    })
}

fn reference_fields(record: Option<&plist::Value>) -> (&str, Option<&[u8]>) {
    let dictionary = record.and_then(plist::Value::as_dictionary);
    let path = dictionary
        .and_then(|record| record.get("path"))
        .and_then(plist::Value::as_string)
        .filter(|path| valid_display_path(path))
        .unwrap_or_default();
    let bookmark = dictionary
        .filter(|record| {
            !path.is_empty()
                && record
                    .get("version")
                    .and_then(plist::Value::as_unsigned_integer)
                    == Some(1)
        })
        .and_then(|record| record.get("bookmark"))
        .and_then(plist::Value::as_data)
        .filter(|bookmark| (1..=MAX_BOOKMARK).contains(&bookmark.len()));
    (path, bookmark)
}

enum ReferencePresentation {
    Default,
    External(String),
    Invalid(String),
}

/// # Safety
/// State must remain live. The input reference is borrowed for the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_backup_selection_observe_reference(
    state: *mut std::ffi::c_void,
    input: *const u8,
    len: usize,
) -> u32 {
    crate::guard(|| {
        let state =
            unsafe { state.cast::<SelectionState>().as_ref() }.ok_or(Status::InvalidArgument)?;
        let input = unsafe { crate::bytes(input, len, MAX_REFERENCE)? };
        let reference = if input.is_empty() {
            ReferencePresentation::Default
        } else {
            let parsed = plist::Value::from_reader(std::io::Cursor::new(input)).ok();
            let (path, bookmark) = reference_fields(parsed.as_ref());
            if bookmark.is_some() {
                ReferencePresentation::External(path.to_owned())
            } else {
                ReferencePresentation::Invalid(path.to_owned())
            }
        };
        let mut state = state.0.lock().map_err(|_| Status::Internal)?;
        if state.finalizing {
            if matches!(reference, ReferencePresentation::Invalid(_)) {
                return Err(Status::InvalidArgument);
            }
            state.pending_reference = Some(reference);
        } else if state.active != 0 || state.presentation.is_none() && state.generation == 1 {
            state.presentation = Some(reference);
        } else {
            return Err(Status::StaleEpoch);
        }
        Ok(())
    })
}

type BackupSelectionPresentation =
    unsafe extern "C" fn(*mut std::ffi::c_void, bool, *const u8, usize, bool, u64);

/// # Safety
/// State must remain live. The callback borrows the path synchronously.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_backup_selection_presentation(
    state: *mut std::ffi::c_void,
    emit: Option<BackupSelectionPresentation>,
    context: *mut std::ffi::c_void,
) -> u32 {
    crate::guard(|| {
        let state =
            unsafe { state.cast::<SelectionState>().as_ref() }.ok_or(Status::InvalidArgument)?;
        let emit = emit.ok_or(Status::InvalidArgument)?;
        let (is_default, path, available, generation) = {
            let state = state.0.lock().map_err(|_| Status::Internal)?;
            let (is_default, path, valid) = match &state.presentation {
                Some(ReferencePresentation::Default) => (true, String::new(), true),
                Some(ReferencePresentation::External(path)) => (false, path.clone(), true),
                Some(ReferencePresentation::Invalid(path)) => (false, path.clone(), false),
                None => (false, String::new(), false),
            };
            (is_default, path, valid && state.available, state.generation)
        };
        unsafe {
            emit(
                context,
                is_default,
                path.as_ptr(),
                path.len(),
                available,
                generation,
            )
        };
        Ok(())
    })
}

#[cfg(test)]
pub(crate) fn load(directory: &Path) -> Result<Vec<u8>, Status> {
    let _lock = lock(directory, LOCK).map_err(|_| Status::StorageUnavailable)?;
    load_locked(directory)
}

/// Preserve the distinction between a new store and loss of an observed
/// selection. Order the observation with other readers of this store.
#[cfg(test)]
pub(crate) fn load_for_selection(
    directory: &Path,
    selection: &SelectionState,
) -> Result<Vec<u8>, Status> {
    let _lock = lock(directory, LOCK).map_err(|_| Status::StorageUnavailable)?;
    let result = load_locked(directory);
    let mut state = selection.0.lock().map_err(|_| Status::Internal)?;
    match result {
        Ok(_) => state.reference_observed = true,
        Err(Status::NotFound) if state.reference_observed => {
            return Err(Status::StorageUnavailable);
        }
        Err(_) => {}
    }
    result
}

pub(crate) fn load_committed(directory: &Path) -> Result<Vec<u8>, Status> {
    let _lock = lock(directory, LOCK).map_err(|_| Status::StorageUnavailable)?;
    load_committed_locked(directory)
}

fn load_committed_locked(directory: &Path) -> Result<Vec<u8>, Status> {
    let reference = load_locked(directory)?;
    sync_directory(directory)?;
    Ok(reference)
}

/// Read a legacy platform reference only when the Rust record is missing.
pub(crate) fn open(
    directory: &Path,
    read_legacy: impl FnOnce() -> Result<Vec<u8>, Status>,
) -> Result<Vec<u8>, Status> {
    match load_committed(directory) {
        Err(Status::NotFound) => {}
        result => return result,
    }
    // Do not hold a filesystem lock across a callback into the OS adapter.
    let legacy = read_legacy();
    let _lock = lock(directory, LOCK).map_err(|_| Status::StorageUnavailable)?;
    match load_committed_locked(directory) {
        Err(Status::NotFound) => {}
        result => return result,
    }
    let legacy = legacy?;
    if legacy.len() > MAX_REFERENCE {
        return Err(Status::ResourceLimit);
    }
    select_locked(directory, &legacy)?;
    Ok(legacy)
}

fn load_locked(directory: &Path) -> Result<Vec<u8>, Status> {
    let file = match private_options().open(directory.join(INDEX)) {
        Ok(file) => file,
        Err(error) if error.kind() == ErrorKind::NotFound => return Err(Status::NotFound),
        Err(_) => return Err(Status::StorageUnavailable),
    };
    require_private_file(&file).map_err(|_| Status::StorageUnavailable)?;
    let mut data = Vec::new();
    file.take(MAX_REFERENCE as u64 + 2)
        .read_to_end(&mut data)
        .map_err(|_| Status::StorageUnavailable)?;
    match data.split_first() {
        Some((0, [])) => Ok(Vec::new()),
        Some((1, reference)) if !reference.is_empty() && reference.len() <= MAX_REFERENCE => {
            Ok(reference.to_vec())
        }
        _ => Err(Status::InvalidArgument),
    }
}

pub(crate) fn save(directory: &Path, reference: &[u8], migrate_only: bool) -> Result<(), Status> {
    let _lock = lock(directory, LOCK).map_err(|_| Status::StorageUnavailable)?;
    save_locked(directory, reference, migrate_only)
}

fn save_locked(directory: &Path, reference: &[u8], migrate_only: bool) -> Result<(), Status> {
    let path = directory.join(INDEX);
    if migrate_only && path.symlink_metadata().is_ok() {
        return Ok(());
    }
    #[cfg(all(test, target_os = "macos"))]
    if FAIL_BACKUP_LOCATION_WRITE.with(|fail| fail.replace(false)) {
        return Err(Status::StorageUnavailable);
    }
    let mut staged =
        tempfile::NamedTempFile::new_in(directory).map_err(|_| Status::StorageUnavailable)?;
    staged
        .write_all(&[u8::from(!reference.is_empty())])
        .map_err(|_| Status::StorageUnavailable)?;
    staged
        .write_all(reference)
        .map_err(|_| Status::StorageUnavailable)?;
    staged
        .as_file()
        .sync_all()
        .map_err(|_| Status::StorageUnavailable)?;
    staged
        .persist(path)
        .map_err(|_| Status::StorageUnavailable)?;
    sync_directory(directory)?;
    Ok(())
}

fn sync_directory(directory: &Path) -> Result<(), Status> {
    #[cfg(all(test, target_os = "macos"))]
    if FAIL_DIRECTORY_SYNC.with(|fail| fail.replace(false)) {
        return Err(Status::CommitUncertain);
    }
    #[cfg(target_os = "macos")]
    File::open(directory)
        .and_then(|file| file.sync_all())
        .map_err(|_| Status::CommitUncertain)?;
    #[cfg(target_os = "macos")]
    return Ok(());
    #[cfg(not(target_os = "macos"))]
    {
        // TODO: Supply a durable directory flush on this platform.
        let _ = directory;
        Err(Status::CommitUncertain)
    }
}

#[cfg(all(test, target_os = "macos"))]
thread_local! {
    static FAIL_DIRECTORY_SYNC: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
    static FAIL_BACKUP_LOCATION_WRITE: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
}

/// The selected directory cannot change while a save holds a lease. Hosts
/// carry their own OS references and report availability for that generation.
pub(crate) struct SelectionState(std::sync::Mutex<Selection>);

#[derive(Clone, Copy, PartialEq, Eq)]
enum PendingReadback {
    InitialImport,
    ChangedReference,
}

struct Selection {
    generation: u64,
    next_generation: u64,
    active: u64,
    changing: Option<u64>,
    finalizing: bool,
    uncertain: Option<PendingReadback>,
    available: bool,
    reference_observed: bool,
    presentation: Option<ReferencePresentation>,
    pending_reference: Option<ReferencePresentation>,
}

impl SelectionState {
    pub(crate) fn admit_lease<T>(
        &self,
        expected: u64,
        only_when_idle: bool,
        read_committed: impl FnOnce() -> Result<T, Status>,
    ) -> Result<(u64, T), Status> {
        let (generation, _) = self.transition(if only_when_idle { 5 } else { 4 }, expected, 0)?;
        let selected = read_committed().and_then(|value| {
            self.transition(6, generation, 0)?;
            Ok((generation, value))
        });
        if selected.is_err() {
            self.transition(7, generation, 1)?;
        }
        selected
    }

    pub(crate) fn with_lease(
        &self,
        expected: u64,
        only_when_idle: bool,
        read_committed: impl FnOnce() -> Result<(), Status>,
        perform: impl FnOnce() -> u32,
    ) -> Result<(), Status> {
        let (generation, ()) = self.admit_lease(expected, only_when_idle, read_committed)?;
        let outcome = perform();
        let live = self.transition(6, generation, 0);
        let observation = match outcome {
            1 if live.is_ok() => 2,                    // Scope remained available.
            3 if live.is_ok() && !only_when_idle => 2, // An action failed without losing the scope.
            _ => 1,
        };
        self.transition(7, generation, observation)?;
        live?;
        match outcome {
            1..=3 => Ok(()),
            _ => Err(Status::InvalidArgument),
        }
    }

    pub(crate) fn new() -> Self {
        Self(std::sync::Mutex::new(Selection {
            generation: 1,
            next_generation: 1,
            active: 0,
            changing: None,
            finalizing: false,
            uncertain: None,
            available: false,
            reference_observed: false,
            presentation: None,
            pending_reference: None,
        }))
    }

    pub(crate) fn can_change(&self) -> bool {
        self.0.lock().is_ok_and(|state| {
            state.active == 0 && state.changing.is_none() && state.uncertain.is_none()
        })
    }

    #[cfg(test)]
    pub(crate) fn change(
        &self,
        prepare: impl FnOnce() -> Result<(), Status>,
    ) -> Result<(), Status> {
        let (ticket, _) = self.transition(1, 0, 0)?;
        self.finish_change(ticket, prepare, || Ok(()))
    }

    pub(crate) fn finish_change(
        &self,
        ticket: u64,
        prepare: impl FnOnce() -> Result<(), Status>,
        persist: impl FnOnce() -> Result<(), Status>,
    ) -> Result<(), Status> {
        self.transition(8, ticket, 0)?;
        let result = prepare().and_then(|()| persist());
        let action = match result {
            Ok(()) => 2,
            Err(Status::CommitUncertain) => 10,
            Err(_) => 9,
        };
        self.transition(action, ticket, 0)?;
        result
    }

    pub(crate) fn initialize(
        &self,
        load: impl FnOnce() -> Result<Vec<u8>, Status>,
    ) -> Result<Vec<u8>, Status> {
        let result = load();
        match result {
            Ok(_) => {
                self.0
                    .lock()
                    .map_err(|_| Status::Internal)?
                    .reference_observed = true
            }
            Err(Status::CommitUncertain) => {
                let mut state = self.0.lock().map_err(|_| Status::Internal)?;
                let recovery = if state.reference_observed {
                    PendingReadback::ChangedReference
                } else {
                    PendingReadback::InitialImport
                };
                state.uncertain.get_or_insert(recovery);
                state.available = false;
            }
            Err(_) => {}
        }
        result
    }

    pub(crate) fn reserve_change(
        &self,
        readback: impl FnOnce(bool) -> Result<(), Status>,
    ) -> Result<u64, Status> {
        self.recover(readback)?;
        self.transition(1, 0, 0).map(|(ticket, _)| ticket)
    }

    /// Reconcile the authoritative reference before leasing or replacing it.
    /// While the readback is unconfirmed, an old platform grant stays unusable.
    pub(crate) fn recover(
        &self,
        readback: impl FnOnce(bool) -> Result<(), Status>,
    ) -> Result<(), Status> {
        let (ticket, initial) = {
            let mut state = self.0.lock().map_err(|_| Status::Internal)?;
            let Some(initial) = state.uncertain else {
                return Ok(());
            };
            if state.changing.is_some() || state.active != 0 {
                return Err(Status::CommitUncertain);
            }
            let ticket = state
                .next_generation
                .checked_add(1)
                .ok_or(Status::ResourceLimit)?;
            state.next_generation = ticket;
            state.changing = Some(ticket);
            state.finalizing = true;
            (ticket, initial)
        };
        let result = readback(initial == PendingReadback::InitialImport);
        self.transition(if result.is_ok() { 11 } else { 10 }, ticket, 0)?;
        result.map_err(|_| Status::CommitUncertain)
    }

    pub(crate) fn transition(
        &self,
        action: u32,
        expected: u64,
        observation: u32,
    ) -> Result<(u64, bool), Status> {
        let mut state = self.0.lock().map_err(|_| Status::Internal)?;
        match action {
            0 => {} // Snapshot
            1 => {
                // Begin change
                if state.uncertain.is_some() {
                    return Err(Status::CommitUncertain);
                }
                if state.changing.is_some() || state.active != 0 {
                    return Err(Status::Conflict);
                }
                let next = state
                    .next_generation
                    .checked_add(1)
                    .ok_or(Status::ResourceLimit)?;
                state.next_generation = next;
                state.changing = Some(next);
                return Ok((next, state.available));
            }
            2 | 3 | 9 | 10 | 11 => {
                // Only the claimed command may publish or mark its own failure.
                if state.changing != Some(expected) || state.finalizing != (action != 3) {
                    return Err(Status::StaleEpoch);
                }
                let reference = state.pending_reference.take();
                if action == 2 || action == 11 {
                    if let Some(reference) = reference {
                        state.presentation = Some(reference);
                    }
                    state.generation = expected;
                    state.available = action == 2;
                    state.uncertain = None;
                    state.reference_observed = true;
                } else if action == 10 {
                    state.available = false;
                    state
                        .uncertain
                        .get_or_insert(PendingReadback::ChangedReference);
                }
                state.changing = None;
                state.finalizing = false;
            }
            8 => {
                if state.changing != Some(expected) || state.finalizing {
                    return Err(Status::StaleEpoch);
                }
                state.finalizing = true;
            }
            4 | 5 => {
                // Acquire lease, optionally only when idle
                if state.uncertain.is_some() {
                    return Err(Status::CommitUncertain);
                }
                if expected != 0 && expected != state.generation {
                    return Err(Status::StaleEpoch);
                }
                if state.changing.is_some() || action == 5 && state.active != 0 {
                    return Err(Status::Conflict);
                }
                state.active = state.active.checked_add(1).ok_or(Status::ResourceLimit)?;
            }
            6 => {
                // Check live generation
                if state.changing.is_some() || expected != state.generation {
                    return Err(Status::StaleEpoch);
                }
            }
            7 => {
                // Release lease and apply its platform observation
                if observation > 2 || state.active == 0 || expected != state.generation {
                    return Err(Status::InvalidArgument);
                }
                state.active -= 1;
                if observation != 0 {
                    state.available = observation == 2;
                }
            }
            _ => return Err(Status::InvalidArgument),
        }
        Ok((state.generation, state.available))
    }
}

/// Verify the exact committed reference, including a lost persistence reply.
pub(crate) fn select(
    directory: &Path,
    reference: &[u8],
    validate: impl FnOnce() -> Result<(), Status>,
) -> Result<(), Status> {
    validate()?;
    let _lock = lock(directory, LOCK).map_err(|_| Status::StorageUnavailable)?;
    select_locked(directory, reference)
}

fn select_locked(directory: &Path, reference: &[u8]) -> Result<(), Status> {
    let read = || match load_locked(directory) {
        Ok(value) => Ok(Some(value)),
        Err(Status::NotFound) => Ok(None),
        Err(error) => Err(error),
    };
    let previous = read();
    let write = save_locked(directory, reference, false);
    match read() {
        Ok(Some(actual)) if actual == reference => {
            match write {
                Ok(()) | Err(Status::CommitUncertain) => write,
                // Bytes already visible after an earlier attempt do not prove
                // that the directory entry reached durable storage.
                Err(_) => sync_directory(directory),
            }
        }
        Ok(actual) if previous.as_ref().is_ok_and(|before| before == &actual) => {
            write.and(Err(Status::CommitUncertain))
        }
        _ => Err(Status::CommitUncertain),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[cfg(target_os = "macos")]
    #[test]
    fn a_visible_backup_location_stays_unconfirmed_until_directory_sync_succeeds() {
        let root = tempfile::tempdir().unwrap();
        let directory = root.path();
        let state = SelectionState::new();
        select(directory, b"previous-reference", || Ok(())).unwrap();

        FAIL_DIRECTORY_SYNC.with(|fail| fail.set(true));
        assert_eq!(
            state.change(|| select(directory, b"next-reference", || Ok(()))),
            Err(Status::CommitUncertain)
        );
        assert_eq!(load(directory).unwrap(), b"next-reference");
        assert_eq!(state.transition(4, 0, 0), Err(Status::CommitUncertain));

        FAIL_DIRECTORY_SYNC.with(|fail| fail.set(true));
        assert_eq!(
            state.recover(|_| load_committed(directory).map(|_| ())),
            Err(Status::CommitUncertain)
        );
        assert!(!state.can_change());
        state
            .recover(|_| load_committed(directory).map(|_| ()))
            .unwrap();
        assert!(state.can_change());
        assert_eq!(load_committed(directory).unwrap(), b"next-reference");
    }

    #[cfg(target_os = "macos")]
    #[test]
    fn a_failed_reselection_cannot_confirm_preexisting_bytes_without_sync() {
        let root = tempfile::tempdir().unwrap();
        let directory = root.path();
        let reference = b"synthetic-opaque-reference";
        FAIL_DIRECTORY_SYNC.with(|fail| fail.set(true));
        assert_eq!(
            select(directory, reference, || Ok(())),
            Err(Status::CommitUncertain)
        );
        assert_eq!(load(directory).unwrap(), reference);

        FAIL_BACKUP_LOCATION_WRITE.with(|fail| fail.set(true));
        FAIL_DIRECTORY_SYNC.with(|fail| fail.set(true));
        assert_eq!(
            select(directory, reference, || Ok(())),
            Err(Status::CommitUncertain)
        );
        FAIL_BACKUP_LOCATION_WRITE.with(|fail| fail.set(true));
        assert_eq!(select(directory, reference, || Ok(())), Ok(()));
        assert_eq!(load_committed(directory).unwrap(), reference);
    }

    #[test]
    fn uncertain_initial_import_reconciles_under_the_same_reservation() {
        let state = SelectionState::new();
        assert_eq!(
            state.initialize(|| Err(Status::CommitUncertain)),
            Err(Status::CommitUncertain)
        );
        assert!(!state.can_change());
        assert_eq!(
            state.recover(|initial| {
                assert!(initial);
                Err(Status::StorageUnavailable)
            }),
            Err(Status::CommitUncertain)
        );
        state
            .recover(|initial| {
                assert!(initial);
                Ok(())
            })
            .unwrap();
        assert!(state.can_change());
    }

    #[test]
    fn uncertain_reference_blocks_leases_and_changes_until_readback_succeeds() {
        let state = SelectionState::new();
        let (ticket, _) = state.transition(1, 0, 0).unwrap();
        assert_eq!(
            state.finish_change(ticket, || Ok(()), || Err(Status::CommitUncertain)),
            Err(Status::CommitUncertain)
        );
        assert!(!state.can_change());
        assert_eq!(state.transition(4, 0, 0), Err(Status::CommitUncertain));
        assert_eq!(state.transition(1, 0, 0), Err(Status::CommitUncertain));
        assert_eq!(
            state.recover(|_| Err(Status::StorageUnavailable)),
            Err(Status::CommitUncertain)
        );
        assert!(!state.can_change());
        state.recover(|_| Ok(())).unwrap();
        assert!(state.can_change());
        let (current, available) = state.transition(0, 0, 0).unwrap();
        assert!(current > ticket && !available);
    }

    #[cfg(target_os = "macos")]
    #[test]
    fn uncertain_default_initialization_recovers_before_any_change() {
        let root = tempfile::tempdir().unwrap();
        let directory = root.path();
        let state = SelectionState::new();
        assert_eq!(load_committed(directory), Err(Status::NotFound));

        FAIL_DIRECTORY_SYNC.with(|fail| fail.set(true));
        let initialize = || open(directory, || Ok(Vec::new()));
        assert_eq!(state.initialize(initialize), Err(Status::CommitUncertain));
        assert_eq!(state.transition(4, 0, 0), Err(Status::CommitUncertain));

        // Simulate an unsynchronized initial publication disappearing. Only
        // initial recovery may create the default after observing absence.
        std::fs::remove_file(directory.join(INDEX)).unwrap();
        state
            .recover(|initial| {
                assert!(initial);
                initialize().map(drop)
            })
            .unwrap();
        assert!(state.can_change());
        assert_eq!(load_committed(directory), Ok(Vec::new()));
    }

    #[test]
    fn cancelled_picker_cannot_prepare_or_persist_through_a_new_ticket() {
        let state = SelectionState::new();
        let (old, _) = state.transition(1, 0, 0).unwrap();
        state.transition(3, old, 0).unwrap();
        let (current, _) = state.transition(1, 0, 0).unwrap();
        assert_eq!(
            state.finish_change(
                old,
                || panic!("retired prepare"),
                || panic!("retired persist")
            ),
            Err(Status::StaleEpoch)
        );
        assert_eq!(state.transition(3, old, 0), Err(Status::StaleEpoch));
        assert!(!state.can_change());
        assert_eq!(
            state.finish_change(
                current,
                || Err(Status::StorageUnavailable),
                || panic!("failed prepare")
            ),
            Err(Status::StorageUnavailable)
        );
        assert!(state.can_change());
    }

    #[test]
    fn a_concurrent_selection_wins_over_the_old_backup_location() {
        let root = tempfile::tempdir().unwrap();
        let directory = root.path();
        let value = open(directory, || {
            select(directory, b"new-choice", || Ok(()))?;
            Ok(b"legacy-choice".to_vec())
        })
        .unwrap();
        assert_eq!(value, b"new-choice");
        assert_eq!(
            open(directory, || panic!(
                "a committed choice skips legacy reads"
            ))
            .unwrap(),
            b"new-choice"
        );
    }

    #[test]
    fn backup_change_waits_for_leases_and_commits_only_after_preparation() {
        let state = SelectionState::new();
        assert!(state.can_change());
        let (original, _) = state.transition(4, 0, 0).unwrap();
        assert!(!state.can_change());
        assert_eq!(
            state.change(|| panic!("a leased selection cannot change")),
            Err(Status::Conflict)
        );
        state.transition(7, original, 2).unwrap();

        assert!(state.can_change());
        assert_eq!(
            state.change(|| {
                assert!(!state.can_change());
                Err(Status::StorageUnavailable)
            }),
            Err(Status::StorageUnavailable)
        );
        assert!(state.can_change());
        assert_eq!(state.transition(0, 0, 0), Ok((original, true)));
        state.change(|| Ok(())).unwrap();
        assert_eq!(state.transition(4, original, 0), Err(Status::StaleEpoch));
    }

    #[test]
    fn explicit_default_cannot_be_replaced_by_a_late_legacy_reference() {
        let root = tempfile::tempdir().unwrap();
        let directory = root.path();
        assert!(matches!(load(directory), Err(Status::NotFound)));
        save(directory, b"synthetic-platform-reference", true).unwrap();
        assert_eq!(load(directory).unwrap(), b"synthetic-platform-reference");
        save(directory, b"", false).unwrap();
        save(directory, b"late-legacy", true).unwrap();
        assert!(load(directory).unwrap().is_empty());
    }

    #[test]
    fn an_observed_location_record_cannot_turn_back_into_an_implicit_default() {
        let root = tempfile::tempdir().unwrap();
        let directory = root.path();
        let selection = SelectionState::new();
        assert_eq!(
            load_for_selection(directory, &selection),
            Err(Status::NotFound)
        );
        select(directory, b"synthetic-reference", || Ok(())).unwrap();
        assert_eq!(
            load_for_selection(directory, &selection).unwrap(),
            b"synthetic-reference"
        );
        std::fs::remove_file(directory.join(INDEX)).unwrap();
        assert_eq!(
            load_for_selection(directory, &selection),
            Err(Status::StorageUnavailable)
        );
    }
}

/// Shared change and lease guards. Dropping an unfinished request retires only
/// its own generation, including cancellation after a platform picker returns.
#[cfg(test)]
pub(crate) struct SelectionChange {
    state: std::sync::Arc<SelectionState>,
    generation: u64,
    finished: bool,
}
#[cfg(test)]
impl SelectionState {
    #[cfg(test)]
    pub(crate) fn begin_change(self: &std::sync::Arc<Self>) -> Result<SelectionChange, Status> {
        self.begin_change_with_readback(|_| Err(Status::CommitUncertain))
    }
    pub(crate) fn begin_change_with_readback(
        self: &std::sync::Arc<Self>,
        readback: impl FnOnce(bool) -> Result<(), Status>,
    ) -> Result<SelectionChange, Status> {
        let generation = self.reserve_change(readback)?;
        Ok(SelectionChange {
            state: self.clone(),
            generation,
            finished: false,
        })
    }
    pub(crate) fn lease(self: &std::sync::Arc<Self>) -> Result<SelectionLease, Status> {
        self.lease_with_reference(|| Ok(()))
            .map(|(lease, ())| lease)
    }
    pub(crate) fn lease_with_reference<T>(
        self: &std::sync::Arc<Self>,
        read: impl FnOnce() -> Result<T, Status>,
    ) -> Result<(SelectionLease, T), Status> {
        let (generation, reference) = self.admit_lease(0, false, read)?;
        Ok((
            SelectionLease {
                state: self.clone(),
                generation,
                observation: std::cell::Cell::new(0),
            },
            reference,
        ))
    }
}
#[cfg(test)]
impl SelectionChange {
    pub(crate) fn commit(
        mut self,
        prepare: impl FnOnce() -> Result<(), Status>,
    ) -> Result<(), Status> {
        self.state
            .finish_change(self.generation, prepare, || Ok(()))?;
        self.finished = true;
        Ok(())
    }
}
#[cfg(test)]
impl Drop for SelectionChange {
    fn drop(&mut self) {
        if !self.finished {
            let _ = self.state.transition(3, self.generation, 0);
        }
    }
}
#[cfg(test)]
pub(crate) struct SelectionLease {
    state: std::sync::Arc<SelectionState>,
    generation: u64,
    observation: std::cell::Cell<u32>,
}
#[cfg(test)]
impl SelectionLease {
    pub(crate) fn check(&self) -> Result<(), Status> {
        self.state.transition(6, self.generation, 0).map(|_| ())
    }
    pub(crate) fn observe(&self, available: bool) {
        self.observation.set(if available { 2 } else { 1 });
    }
}
#[cfg(test)]
impl Drop for SelectionLease {
    fn drop(&mut self) {
        let _ = self
            .state
            .transition(7, self.generation, self.observation.get());
    }
}
#[cfg(all(target_os = "macos", feature = "local-product"))]
pub(crate) fn vault_id(id: vault_application::save::RecoveryId) -> String {
    id.bytes()[..8]
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect()
}

#[cfg(test)]
mod lease_tests {
    use super::*;
    use std::sync::Arc;
    #[test]
    fn cancelled_location_change_retires_only_its_reservation() {
        let state = Arc::new(SelectionState::new());
        let before = state.transition(0, 0, 0).unwrap();
        let change = state.begin_change().unwrap();
        assert!(matches!(state.lease(), Err(Status::Conflict)));
        drop(change);
        assert_eq!(state.transition(0, 0, 0).unwrap(), before);
        let change = state.begin_change().unwrap();
        change.commit(|| Ok(())).unwrap();
        assert_ne!(state.transition(0, 0, 0).unwrap().0, before.0);
    }
    #[test]
    fn active_backup_lease_blocks_destination_change_until_exact_release() {
        let state = Arc::new(SelectionState::new());
        let lease = state.lease().unwrap();
        assert!(matches!(state.begin_change(), Err(Status::Conflict)));
        lease.check().unwrap();
        lease.observe(false);
        drop(lease);
        assert!(state.can_change());
        state.begin_change().unwrap().commit(|| Ok(())).unwrap();
        assert!(state.transition(0, 0, 0).unwrap().1);
    }
}
