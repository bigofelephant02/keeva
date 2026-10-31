//! Source-bound read capabilities, independent of original-file writer grants.
use super::*;
use crate::api::*;
use std::sync::atomic::{AtomicBool, AtomicUsize};
use vault_application::backup::{BackupKind, BackupReadWitness};
use vault_storage::backup::{BackupError, BackupWorkspace, ciphertext_fingerprint};
type ReadAction = unsafe extern "C" fn(*mut c_void, KlLocalScope) -> u32;
#[repr(C)]
#[derive(Clone, Copy)]
pub struct KlBackupReadScopePort {
    abi_version: u32,
    reserved: u32,
    context: *mut c_void,
    retain: Option<unsafe extern "C" fn(*mut c_void)>,
    release: Option<unsafe extern "C" fn(*mut c_void)>,
    with_scope: Option<unsafe extern "C" fn(*mut c_void, ReadAction, *mut c_void) -> u32>,
}
#[repr(C)]
#[derive(Default)]
pub struct KlBackupReadIdentity {
    registration: u64,
    source_epoch: u64,
}
struct OwnedPort(KlBackupReadScopePort);
unsafe impl Send for OwnedPort {}
unsafe impl Sync for OwnedPort {}
impl Drop for OwnedPort {
    fn drop(&mut self) {
        unsafe { self.0.release.expect("validated callback")(self.0.context) }
    }
}
#[derive(Clone)]
struct Entry {
    name: String,
    hash: [u8; 32],
    bytes: u64,
    verified: Option<u64>,
}
#[derive(Default)]
struct Listing {
    index: Option<[u8; 32]>,
    entries: BTreeMap<u64, Entry>,
}
struct Registration {
    owner: u64,
    host: Arc<CoreHost>,
    source: u64,
    session: Option<SessionToken>,
    witness: BackupReadWitness,
    id: u64,
    vault: String,
    active: AtomicBool,
    port: OwnedPort,
    directory: Mutex<Option<(u64, u64)>>,
    listing: Mutex<Listing>,
    operation: Mutex<()>,
}
static PORTS: Mutex<BTreeMap<u64, Arc<Registration>>> = Mutex::new(BTreeMap::new());
pub(super) fn clear(owner: Option<u64>) {
    let removed = {
        let mut ports = PORTS.lock().unwrap_or_else(|p| p.into_inner());
        let ids: Vec<_> = ports
            .iter()
            .filter(|(_, r)| owner.is_none_or(|host| host == r.owner))
            .map(|(id, _)| *id)
            .collect();
        ids.into_iter()
            .filter_map(|id| ports.remove(&id))
            .collect::<Vec<_>>()
    };
    for registration in removed {
        registration.active.store(false, Ordering::SeqCst);
    }
}
fn validate(reg: &Registration) -> Result<(), Status> {
    if !reg.active.load(Ordering::SeqCst) {
        return Err(Status::StaleEpoch);
    }
    let current = hosts().get(reg.owner).map_err(Status::from)?;
    if !Arc::ptr_eq(&current, &reg.host) {
        return Err(Status::InvalidHandle);
    }
    if reg
        .host
        .backup_read_witness(reg.source, reg.session)
        .map_err(Status::from)?
        != reg.witness
    {
        return Err(Status::StaleEpoch);
    }
    Ok(())
}
fn get(owner: u64, id: u64) -> Result<Arc<Registration>, Status> {
    let reg = PORTS
        .lock()
        .map_err(|_| Status::Internal)?
        .get(&id)
        .cloned()
        .ok_or(Status::InvalidHandle)?;
    if reg.owner != owner {
        return Err(Status::InvalidHandle);
    }
    validate(&reg)?;
    Ok(reg)
}
fn requested(request: &BridgeBackupReadRequest) -> Result<Arc<Registration>, Status> {
    let reg = get(request.host_handle, request.registration)?;
    let session = match (request.session_handle, request.epoch) {
        (None, None) => None,
        (Some(handle), Some(epoch)) if handle != 0 && epoch != 0 => {
            Some(SessionToken { handle, epoch })
        }
        _ => return Err(Status::InvalidArgument),
    };
    if reg.source != request.source_handle
        || reg.witness.source_epoch != request.source_epoch
        || reg.session != session
    {
        return Err(Status::StaleEpoch);
    }
    Ok(reg)
}
pub(super) fn raw_status(value: u32) -> Result<(), Status> {
    match value {
        0 => Ok(()),
        1 => Err(Status::InvalidArgument),
        2 => Err(Status::InvalidHandle),
        3 => Err(Status::Locked),
        4 => Err(Status::StaleEpoch),
        5 => Err(Status::AuthenticationFailed),
        6 => Err(Status::InvalidDatabase),
        7 => Err(Status::UnsupportedFormat),
        8 => Err(Status::BufferTooSmall),
        9 => Err(Status::ResourceLimit),
        10 => Err(Status::Conflict),
        11 => Err(Status::NotFound),
        12 => Err(Status::InvalidKeyFile),
        13 => Err(Status::StorageUnavailable),
        14 => Err(Status::RecoveryRequired),
        15 => Err(Status::CommitUncertain),
        16 => Err(Status::BackupFailed),
        _ => Err(Status::Internal),
    }
}
fn bridge(error: Status) -> BridgeBackupReadError {
    match error {
        Status::InvalidArgument => BridgeBackupReadError::InvalidArgument,
        Status::InvalidHandle => BridgeBackupReadError::InvalidHandle,
        Status::Locked => BridgeBackupReadError::Locked,
        Status::StaleEpoch => BridgeBackupReadError::StaleEpoch,
        Status::AuthenticationFailed => BridgeBackupReadError::AuthenticationFailed,
        Status::InvalidDatabase => BridgeBackupReadError::InvalidDatabase,
        Status::InvalidKeyFile => BridgeBackupReadError::InvalidKeyFile,
        Status::UnsupportedFormat => BridgeBackupReadError::UnsupportedFormat,
        Status::ResourceLimit | Status::BufferTooSmall => BridgeBackupReadError::ResourceLimit,
        Status::Conflict => BridgeBackupReadError::Conflict,
        Status::NotFound => BridgeBackupReadError::NotFound,
        Status::StorageUnavailable => BridgeBackupReadError::StorageUnavailable,
        _ => BridgeBackupReadError::Internal,
    }
}
fn storage_error(error: BackupError) -> Status {
    match error {
        BackupError::Io => Status::StorageUnavailable,
        BackupError::Invalid => Status::InvalidArgument,
        BackupError::ResourceLimit => Status::ResourceLimit,
        BackupError::Corrupt => Status::InvalidDatabase,
        BackupError::Uncertain => Status::CommitUncertain,
    }
}
#[allow(clippy::unnecessary_cast)] // Unix stat field widths differ by target.
fn directory(reg: &Registration, scope: KlLocalScope) -> Result<(), Status> {
    let mut stat = std::mem::MaybeUninit::<libc::stat>::uninit();
    if unsafe { libc::fstat(scope.descriptor, stat.as_mut_ptr()) } != 0 {
        return Err(Status::StorageUnavailable);
    }
    let stat = unsafe { stat.assume_init() };
    if stat.st_mode & libc::S_IFMT != libc::S_IFDIR {
        return Err(Status::InvalidArgument);
    }
    let observed = (stat.st_dev as u64, stat.st_ino as u64);
    let mut identity = reg.directory.lock().map_err(|_| Status::Internal)?;
    if identity.is_some_and(|previous| previous != observed) {
        return Err(Status::StaleEpoch);
    }
    *identity = Some(observed);
    Ok(())
}
struct Invocation<'a, F, T> {
    reg: &'a Registration,
    thread: std::thread::ThreadId,
    count: AtomicUsize,
    action: Mutex<Option<F>>,
    result: Mutex<Option<Result<T, Status>>>,
}
unsafe extern "C" fn invoke_action<F, T>(raw: *mut c_void, scope_value: KlLocalScope) -> u32
where
    F: FnOnce(KlLocalScope) -> Result<T, Status> + Send,
    T: Send,
{
    let call = unsafe { &*raw.cast::<Invocation<'_, F, T>>() };
    guard(|| {
        let result = (|| {
            if call.count.fetch_add(1, Ordering::SeqCst) != 0
                || call.thread != std::thread::current().id()
            {
                return Err(Status::InvalidArgument);
            }
            validate(call.reg)?;
            directory(call.reg, scope_value)?;
            let action = call
                .action
                .lock()
                .map_err(|_| Status::Internal)?
                .take()
                .ok_or(Status::InvalidArgument)?;
            action(scope_value)
        })();
        let code = result.as_ref().map(|_| ()).map_err(|error| *error);
        *call.result.lock().map_err(|_| Status::Internal)? = Some(result);
        code
    })
}
fn invoke<F, T>(reg: &Registration, action: F) -> Result<T, Status>
where
    F: FnOnce(KlLocalScope) -> Result<T, Status> + Send,
    T: Send,
{
    validate(reg)?;
    let call = Invocation {
        reg,
        thread: std::thread::current().id(),
        count: AtomicUsize::new(0),
        action: Mutex::new(Some(action)),
        result: Mutex::new(None),
    };
    let outer = unsafe {
        reg.port.0.with_scope.expect("validated provider")(
            reg.port.0.context,
            invoke_action::<F, T>,
            std::ptr::from_ref(&call).cast_mut().cast(),
        )
    };
    validate(reg)?;
    raw_status(outer)?;
    if call.count.load(Ordering::SeqCst) != 1 {
        return Err(Status::InvalidArgument);
    }
    call.result
        .into_inner()
        .map_err(|_| Status::Internal)?
        .ok_or(Status::InvalidArgument)?
}
/// # Safety
/// Source identity is exactly32 borrowed bytes; port is synchronously callable
/// and thread-safe/retained. Output is aligned/writable and zeroed on failure.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_backup_read_scope_register(
    owner: u64,
    source: u64,
    session: KlSessionToken,
    source_id32: *const u8,
    port: KlBackupReadScopePort,
    out: *mut KlBackupReadIdentity,
) -> u32 {
    guard(|| {
        if out.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe {
            out.write(KlBackupReadIdentity::default());
        }
        if port.abi_version != 1
            || port.reserved != 0
            || port.retain.is_none()
            || port.release.is_none()
            || port.with_scope.is_none()
        {
            return Err(Status::InvalidArgument);
        }
        let identity = unsafe { bytes(source_id32, 32, 32)? };
        let session = match (session.handle, session.epoch) {
            (0, 0) => None,
            (handle, epoch) if handle != 0 && epoch != 0 => Some(SessionToken { handle, epoch }),
            _ => return Err(Status::InvalidArgument),
        };
        let host = hosts().get(owner).map_err(Status::from)?;
        let witness = host
            .backup_read_witness(source, session)
            .map_err(Status::from)?;
        let id = allocate_handle().map_err(Status::from)?;
        let vault = identity[..8]
            .iter()
            .map(|byte| format!("{byte:02x}"))
            .collect::<String>();
        unsafe {
            port.retain.expect("validated retain")(port.context);
        }
        let reg = Arc::new(Registration {
            owner,
            host,
            source,
            session,
            witness,
            id,
            vault,
            active: AtomicBool::new(true),
            port: OwnedPort(port),
            directory: Mutex::new(None),
            listing: Mutex::new(Listing::default()),
            operation: Mutex::new(()),
        });
        let old = {
            let mut ports = PORTS.lock().map_err(|_| Status::Internal)?;
            if ports.len() >= 16 && !ports.values().any(|r| r.owner == owner) {
                return Err(Status::ResourceLimit);
            }
            let previous = ports
                .iter()
                .find(|(_, r)| r.owner == owner)
                .map(|(id, _)| *id)
                .and_then(|old| ports.remove(&old));
            ports.insert(id, reg.clone());
            previous
        };
        if let Some(old) = old {
            old.active.store(false, Ordering::SeqCst);
        }
        if let Err(error) = validate(&reg) {
            let _ = kl_backup_read_scope_unregister(owner, id);
            return Err(error);
        }
        unsafe {
            out.write(KlBackupReadIdentity {
                registration: id,
                source_epoch: witness.source_epoch,
            });
        }
        Ok(())
    })
}
#[unsafe(no_mangle)]
pub extern "C" fn kl_backup_read_scope_unregister(owner: u64, id: u64) -> u32 {
    guard(|| {
        let reg = {
            let mut ports = PORTS.lock().map_err(|_| Status::Internal)?;
            if ports.get(&id).is_none_or(|r| r.owner != owner) {
                return Err(Status::InvalidHandle);
            }
            ports.remove(&id).ok_or(Status::InvalidHandle)?
        };
        reg.active.store(false, Ordering::SeqCst);
        Ok(())
    })
}
fn list(reg: &Registration, offset: u64, limit: u32) -> Result<BridgeBackupList, Status> {
    if limit == 0 || limit > 100 {
        return Err(Status::InvalidArgument);
    }
    let _operation = reg.operation.try_lock().map_err(|_| Status::Conflict)?;
    let items = invoke(reg, |scope_value| {
        let (fd, fence) = unsafe { scope(scope_value)? };
        let workspace =
            BackupWorkspace::bind_read_only(fd, &fence, &reg.vault).map_err(storage_error)?;
        let index = workspace.load_index().map_err(storage_error)?;
        let encoded = index.encode().map_err(Status::from)?;
        let index_hash = ciphertext_fingerprint(&encoded);
        {
            let mut listing = reg.listing.lock().map_err(|_| Status::Internal)?;
            if offset == 0 {
                listing.entries.clear();
                listing.index = Some(index_hash);
            } else if listing.index != Some(index_hash) {
                return Err(Status::Conflict);
            }
        }
        let total = index.entries().len() as u64;
        let start = usize::try_from(offset).map_err(|_| Status::InvalidArgument)?;
        if offset > total {
            return Err(Status::InvalidArgument);
        }
        let mut items = Vec::new();
        for descriptor in index
            .entries()
            .iter()
            .rev()
            .skip(start)
            .take(limit as usize)
        {
            let name = descriptor.file_name().map_err(Status::from)?;
            let encrypted = workspace.read_snapshot(&name).map_err(storage_error)?;
            let hash = ciphertext_fingerprint(&encrypted);
            let bytes = encrypted.len() as u64;
            drop(encrypted);
            let token = allocate_handle().map_err(Status::from)?;
            {
                let mut listing = reg.listing.lock().map_err(|_| Status::Internal)?;
                if listing.entries.len() >= 1024 {
                    return Err(Status::ResourceLimit);
                }
                listing.entries.insert(
                    token,
                    Entry {
                        name: name.clone(),
                        hash,
                        bytes,
                        verified: None,
                    },
                );
            }
            let kind = match descriptor.kind {
                BackupKind::Automatic => BridgeBackupKind::Automatic,
                BackupKind::HighRisk => BridgeBackupKind::HighRisk,
                BackupKind::Manual => return Err(Status::InvalidArgument),
            };
            items.push(BridgeBackupItem {
                name,
                bytes,
                unix_seconds: descriptor.unix_seconds,
                kind,
                entry_token: token,
            });
        }
        fence.check().map_err(|_| Status::StaleEpoch)?;
        Ok((total, items))
    })?;
    Ok(BridgeBackupList {
        registration: reg.id,
        source_epoch: reg.witness.source_epoch,
        total: items.0,
        offset,
        items: items.1,
    })
}
pub(crate) fn query_backup_list_typed(
    request: &BridgeBackupReadRequest,
    offset: u64,
    limit: u32,
) -> Result<BridgeBackupList, BridgeBackupReadError> {
    let reg = requested(request).map_err(bridge)?;
    list(&reg, offset, limit).map_err(|error| {
        if matches!(error, Status::InvalidDatabase) {
            BridgeBackupReadError::CorruptBackup
        } else {
            bridge(error)
        }
    })
}
pub(crate) fn verify_backup_typed(
    request: &BridgeBackupReadRequest,
    token: u64,
    password: &str,
) -> Result<BridgeBackupVerification, BridgeBackupReadError> {
    (|| {
        if password.len() > MAX_PASSWORD_BYTES {
            return Err(Status::ResourceLimit);
        }
        let reg = requested(request)?;
        let _operation = reg.operation.try_lock().map_err(|_| Status::Conflict)?;
        let entry = reg
            .listing
            .lock()
            .map_err(|_| Status::Internal)?
            .entries
            .get(&token)
            .cloned()
            .ok_or(Status::NotFound)?;
        let summary = invoke(&reg, |scope_value| {
            let (fd, fence) = unsafe { scope(scope_value)? };
            let workspace =
                BackupWorkspace::bind_read_only(fd, &fence, &reg.vault).map_err(storage_error)?;
            let encrypted = workspace
                .read_snapshot(&entry.name)
                .map_err(storage_error)?;
            if encrypted.len() as u64 != entry.bytes
                || ciphertext_fingerprint(&encrypted) != entry.hash
            {
                return Err(Status::Conflict);
            }
            let outcome = reg.host.verify_backup_snapshot(
                &KdbxCodec,
                &encrypted,
                UnlockCredentials {
                    password: Some(password),
                    keyfile: None,
                },
            );
            drop(encrypted);
            validate(&reg)?;
            fence.check().map_err(|_| Status::StaleEpoch)?;
            let current = workspace
                .read_snapshot(&entry.name)
                .map_err(storage_error)?;
            if ciphertext_fingerprint(&current) != entry.hash {
                return Err(Status::Conflict);
            }
            outcome.map_err(Status::from)
        })?;
        let verified = allocate_handle().map_err(Status::from)?;
        {
            let mut listing = reg.listing.lock().map_err(|_| Status::Internal)?;
            let current = listing.entries.get_mut(&token).ok_or(Status::NotFound)?;
            if current.hash != entry.hash {
                return Err(Status::Conflict);
            }
            current.verified = Some(verified);
        }
        validate(&reg)?;
        Ok(BridgeBackupVerification {
            registration: reg.id,
            source_epoch: reg.witness.source_epoch,
            name: summary.name,
            total: summary.total,
            verified_token: verified,
        })
    })()
    .map_err(bridge)
}

// A restore keeps this exact registration and observed ciphertext identity. The
// OS directory generation remains enforced by the original borrowed callbacks.
struct GuardedScope<'a> {
    original: KlLocalScope,
    reg: &'a Registration,
    backup: bool,
}
impl GuardedScope<'_> {
    fn borrowed(&self) -> KlLocalScope {
        KlLocalScope {
            descriptor: self.original.descriptor,
            reserved: 0,
            callbacks: KlLocalCallbacks {
                context: std::ptr::from_ref(self).cast_mut().cast(),
                check: Some(scope_check),
                publish: Some(scope_publish),
                io_denied: Some(scope_io_denied),
            },
        }
    }
}
unsafe extern "C" fn scope_check(raw: *mut c_void) -> u32 {
    let guarded = unsafe { &*raw.cast::<GuardedScope<'_>>() };
    guard(|| {
        validate(guarded.reg)?;
        if guarded.backup {
            directory(guarded.reg, guarded.original)?;
        }
        raw_status(unsafe {
            guarded
                .original
                .callbacks
                .check
                .ok_or(Status::InvalidArgument)?(guarded.original.callbacks.context)
        })
    })
}
unsafe extern "C" fn scope_publish(raw: *mut c_void, action: Action, pending: *mut c_void) -> u32 {
    let guarded = unsafe { &*raw.cast::<GuardedScope<'_>>() };
    guard(|| {
        // Core already holds its publication lock here. Never re-enter Core
        // from this callback; RestoreTicket checks exact source/revision there.
        if !guarded.reg.active.load(Ordering::SeqCst) {
            return Err(Status::StaleEpoch);
        }
        raw_status(unsafe {
            guarded
                .original
                .callbacks
                .publish
                .ok_or(Status::InvalidArgument)?(
                guarded.original.callbacks.context,
                action,
                pending,
            )
        })?;
        if !guarded.reg.active.load(Ordering::SeqCst) {
            return Err(Status::StaleEpoch);
        }
        Ok(())
    })
}
unsafe extern "C" fn scope_io_denied(raw: *mut c_void) {
    let guarded = unsafe { &*raw.cast::<GuardedScope<'_>>() };
    if let Some(denied) = guarded.original.callbacks.io_denied {
        unsafe {
            denied(guarded.original.callbacks.context);
        }
    }
}
#[allow(clippy::too_many_arguments)]
fn restore_verified_scoped(
    reg: &Registration,
    c: &Context,
    entry: &Entry,
    operation: &RestoreOperation,
    vault: KlLocalScope,
    backups: KlLocalScope,
    recovery: KlLocalScope,
    limit: u32,
    password: &str,
) -> Result<(), Status> {
    // Validate all original descriptors before wrapping callbacks.
    let _ = unsafe { scope(vault)? };
    let _ = unsafe { scope(backups)? };
    let _ = unsafe { scope(recovery)? };
    directory(reg, backups)?;
    let v = GuardedScope {
        original: vault,
        reg,
        backup: false,
    };
    let b = GuardedScope {
        original: backups,
        reg,
        backup: true,
    };
    let r = GuardedScope {
        original: recovery,
        reg,
        backup: false,
    };
    let (fd, mut fence) = unsafe { scope(b.borrowed())? };
    fence.restore = Some((c.host.clone(), operation.ticket));
    let workspace =
        BackupWorkspace::bind(fd, &fence, &reg.vault, limit as usize).map_err(storage_error)?;
    unsafe {
        restore_backup(
            c,
            operation.ticket,
            v.borrowed(),
            r.borrowed(),
            &workspace,
            RestoreBackupSelection {
                name: &entry.name,
                password,
                expected: Some(entry.hash),
            },
        )
    }
    .map_err(|error| fence.error(error))
}
/// # Safety
/// Complete same-thread borrowed scopes and bounded password. No source name,
/// filesystem path or expected hash is accepted from the UI caller.
#[unsafe(no_mangle)]
#[allow(clippy::too_many_arguments)]
pub unsafe extern "C" fn kl_local_restore_backup_verified(
    owner: u64,
    writer: u64,
    vault: KlLocalScope,
    backups: KlLocalScope,
    recovery: KlLocalScope,
    registration: u64,
    verified_token: u64,
    observed_revision: u64,
    limit: u32,
    password: *const u8,
    password_len: usize,
) -> u32 {
    guard(|| {
        if limit == 0 || limit > 100 {
            return Err(Status::InvalidArgument);
        }
        let password = zeroize::Zeroizing::new(
            unsafe { text(password, password_len, MAX_PASSWORD_BYTES)? }.to_owned(),
        );
        let reg = get(owner, registration)?;
        let _operation = reg.operation.try_lock().map_err(|_| Status::Conflict)?;
        let entry = reg
            .listing
            .lock()
            .map_err(|_| Status::Internal)?
            .entries
            .values()
            .find(|entry| entry.verified == Some(verified_token))
            .cloned()
            .ok_or(Status::NotFound)?;
        let c = context(owner, writer)?;
        if reg.session != Some(c.token)
            || reg.vault != platform_save_port::backup_vault_id(c.id)
            || !Arc::ptr_eq(&c.host, &reg.host)
            || c.host
                .backup_read_witness(reg.source, Some(c.token))
                .map_err(Status::from)?
                != reg.witness
        {
            return Err(Status::StaleEpoch);
        }
        let operation = RestoreOperation::new_expected(&c, observed_revision)?;
        let result = restore_verified_scoped(
            &reg, &c, &entry, &operation, vault, backups, recovery, limit, &password,
        );
        operation.complete(result)
    })
}
#[cfg(test)]
#[path = "backup_read_tests.rs"]
mod tests;

pub(crate) fn restore_verified_backup_typed(
    request: &BridgeSafeSaveRequest,
    read: &BridgeBackupReadRequest,
    verified_token: u64,
    expected_revision: u64,
    limit: u32,
    password: &str,
) -> Result<BridgeBackupRestoreResult, BridgeBackupRestoreError> {
    let run = || {
        if !(1..=100).contains(&limit) || password.len() > MAX_PASSWORD_BYTES {
            return Err(if password.len() > MAX_PASSWORD_BYTES {
                Status::ResourceLimit
            } else {
                Status::InvalidArgument
            });
        }
        if request.host_handle != read.host_handle
            || read.session_handle != Some(request.session_handle)
            || read.epoch != Some(request.epoch)
        {
            return Err(Status::StaleEpoch);
        }
        let reg = requested(read)?;
        let _read_operation = reg.operation.try_lock().map_err(|_| Status::Conflict)?;
        let entry = reg
            .listing
            .lock()
            .map_err(|_| Status::Internal)?
            .entries
            .values()
            .find(|entry| entry.verified == Some(verified_token))
            .cloned()
            .ok_or(Status::NotFound)?;
        let c = platform_save_port::backup_restore_context(request)?;
        if reg.session != Some(c.token)
            || reg.vault != platform_save_port::backup_vault_id(c.id)
            || !Arc::ptr_eq(&reg.host, &c.host)
        {
            return Err(Status::StaleEpoch);
        }
        let operation = RestoreOperation::new_expected(&c, expected_revision)?;
        let result =
            platform_save_port::invoke_backup_restore(request, |vault, recovery, backup| {
                validate(&reg)?;
                restore_verified_scoped(
                    &reg, &c, &entry, &operation, vault, backup, recovery, limit, password,
                )
            });
        // Keep the restore ticket and its source/session alive until both scoped
        // providers and the ordinary writer's final capability check have returned.
        let result = match result {
            Ok(()) => validate(&reg)
                .and_then(|()| {
                    c.host
                        .backup_restore_publication(operation.ticket, || ())
                        .map_err(Status::from)
                })
                .map_err(|_| Status::CommitUncertain),
            Err(e) => Err(e),
        };
        operation.complete(result)?;
        Ok(BridgeBackupRestoreResult {
            host: request.host_handle,
            writer: request.writer,
            session_handle: request.session_handle,
            epoch: request.epoch,
            read_registration: read.registration,
            verified_token,
        })
    };
    run().map_err(restore_bridge)
}
fn restore_bridge(error: Status) -> BridgeBackupRestoreError {
    match error {
        Status::InvalidArgument => BridgeBackupRestoreError::InvalidArgument,
        Status::InvalidHandle => BridgeBackupRestoreError::InvalidHandle,
        Status::Locked => BridgeBackupRestoreError::Locked,
        Status::StaleEpoch => BridgeBackupRestoreError::StaleEpoch,
        Status::AuthenticationFailed => BridgeBackupRestoreError::AuthenticationFailed,
        Status::InvalidDatabase => BridgeBackupRestoreError::InvalidDatabase,
        Status::InvalidKeyFile => BridgeBackupRestoreError::InvalidKeyFile,
        Status::UnsupportedFormat => BridgeBackupRestoreError::UnsupportedFormat,
        Status::Conflict => BridgeBackupRestoreError::Conflict,
        Status::NotFound => BridgeBackupRestoreError::NotFound,
        Status::ResourceLimit | Status::BufferTooSmall => BridgeBackupRestoreError::ResourceLimit,
        Status::StorageUnavailable => BridgeBackupRestoreError::StorageUnavailable,
        Status::RecoveryRequired => BridgeBackupRestoreError::RecoveryRequired,
        Status::BackupFailed => BridgeBackupRestoreError::BackupFailed,
        Status::CommitUncertain => BridgeBackupRestoreError::CommitUncertain,
        _ => BridgeBackupRestoreError::Internal,
    }
}
