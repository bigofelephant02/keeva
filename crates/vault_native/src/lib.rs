//! Narrow synchronous C ABI for the Foundation native harness.
//! All non-null pointers must satisfy the contract in include/keeplune.h.
#[cfg(all(unix, feature = "local-product"))]
use std::collections::BTreeMap;
#[cfg(any(test, all(unix, feature = "local-product")))]
use std::sync::Mutex;
use std::{
    panic::{AssertUnwindSafe, catch_unwind},
    sync::{Arc, OnceLock},
};
#[cfg(all(unix, feature = "local-product"))]
use vault_application::allocate_handle;
use vault_application::{CoreHost, SessionToken, UnlockCredentials};
use vault_domain::{CoreError, HostCursor};
use vault_kdbx::{KdbxCodec, MAX_DATABASE_BYTES, MAX_KEYFILE_BYTES, MAX_PASSWORD_BYTES};
#[cfg(all(unix, feature = "acceptance-storage-probe"))]
mod acceptance_probe;
mod api;
mod frb_generated;

mod attachments;
#[cfg(all(unix, feature = "local-product"))]
pub mod enrollment_namespace;
mod history;
#[cfg(all(unix, feature = "local-product"))]
mod local;
mod panic_boundary;
mod password;
pub mod protected_keychain;
mod typed_generator;
mod typed_history_reads;
#[cfg(all(unix, feature = "local-product"))]
mod typed_quick;
mod typed_totp;
mod typed_unlock;
mod typed_website;
mod typed_write_state;

#[unsafe(no_mangle)]
pub extern "C" fn kl_local_abi_version() -> u32 {
    u32::from(cfg!(all(unix, feature = "local-product")))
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
    #[cfg(all(unix, feature = "local-product"))]
    StorageUnavailable = 13,
    #[cfg(all(unix, feature = "local-product"))]
    RecoveryRequired = 14,
    #[cfg(all(unix, feature = "local-product"))]
    CommitUncertain = 15,
    #[cfg(all(unix, feature = "local-product"))]
    BackupFailed = 16,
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
            let drained = hosts().drain();
            protected_keychain::registration::clear(None, None, true);
            #[cfg(all(unix, feature = "local-product"))]
            typed_quick::clear(None, None);
            #[cfg(all(unix, feature = "local-product"))]
            protected_keychain::workspace::clear(None, None);
            typed_unlock::attempts::clear(None);
            typed_website::clear_host(None);
            #[cfg(all(unix, feature = "local-product"))]
            local::drain();
            for host in drained {
                host.shutdown();
            }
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
    27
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

#[unsafe(no_mangle)]
pub extern "C" fn kl_host_destroy(handle: u64) -> u32 {
    guard(|| {
        let host = hosts().remove(handle).map_err(Status::from)?;
        protected_keychain::registration::clear(Some(handle), None, true);
        #[cfg(all(unix, feature = "local-product"))]
        typed_quick::clear(Some(handle), None);
        #[cfg(all(unix, feature = "local-product"))]
        protected_keychain::workspace::clear(Some(handle), None);
        typed_website::clear_host(Some(handle));
        typed_unlock::attempts::clear(Some(handle));
        #[cfg(all(unix, feature = "local-product"))]
        local::remove_host(handle);
        host.shutdown();
        Ok(())
    })
}

/// Return 1 in `out_due` when the current UTC day has no automatic/high-risk
/// backup. The private root is created/validated by the storage layer.
///
/// # Safety
/// Bounded UTF-8 path/vault id; `out_due` must be writable.
#[cfg(all(unix, feature = "local-product"))]
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_backup_due(
    root: *const u8,
    root_len: usize,
    vault_id: *const u8,
    vault_id_len: usize,
    limit: u32,
    now: u64,
    out_due: *mut u32,
) -> u32 {
    guard(|| unsafe {
        if out_due.is_null() || limit > 100 {
            return Err(Status::InvalidArgument);
        }
        out_due.write(0);
        let root = std::str::from_utf8(bytes(root, root_len, 4096)?)
            .map_err(|_| Status::InvalidArgument)?;
        let vault = std::str::from_utf8(bytes(vault_id, vault_id_len, 32)?)
            .map_err(|_| Status::InvalidArgument)?;
        let workspace = vault_storage::backup::BackupWorkspace::open(
            std::path::Path::new(root),
            vault,
            limit as usize,
        )
        .map_err(backup_status)?;
        out_due.write(u32::from(
            workspace.automatic_due(now).map_err(backup_status)?,
        ));
        Ok(())
    })
}

/// List automatic/high-risk backups as a bounded JSON array
/// [{name,unixSeconds,kind}]. Manual backups are never included.
///
/// # Safety
/// Same bounded root/vault contract; output follows json_output_limited.
#[cfg(all(unix, feature = "local-product"))]
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_backup_list(
    root: *const u8,
    root_len: usize,
    vault_id: *const u8,
    vault_id_len: usize,
    limit: u32,
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    guard(|| unsafe {
        if limit > 100 {
            return Err(Status::InvalidArgument);
        }
        json_output_limited(buffer, capacity, out_len, 64 * 1024, || {
            let root = std::str::from_utf8(bytes(root, root_len, 4096)?)
                .map_err(|_| Status::InvalidArgument)?;
            let vault = std::str::from_utf8(bytes(vault_id, vault_id_len, 32)?)
                .map_err(|_| Status::InvalidArgument)?;
            let workspace = vault_storage::backup::BackupWorkspace::open(
                std::path::Path::new(root),
                vault,
                limit as usize,
            )
            .map_err(backup_status)?;
            let index = workspace.load_index().map_err(backup_status)?;
            let values: Vec<_> = index
                .entries()
                .iter()
                .filter_map(|entry| {
                    Some(serde_json::json!({
                        "name": entry.file_name().ok()?,
                        "bytes": entry.file_name().ok().and_then(|name| workspace.snapshot_size(&name).ok()).unwrap_or(0),
                        "unixSeconds": entry.unix_seconds,
                        "kind": match entry.kind {
                            vault_application::backup::BackupKind::Automatic => "automatic",
                            vault_application::backup::BackupKind::HighRisk => "highRisk",
                            vault_application::backup::BackupKind::Manual => return None,
                        },
                    }))
                })
                .collect();
            serde_json::to_vec(&values).map_err(|_| Status::Internal)
        })
    })
}

/// Verify a backup file with a password and return only database name and entry
/// count. The current session/source is not changed.
///
/// # Safety
/// Bounded root/vault/name/password inputs; output follows json_output_limited.
#[cfg(all(unix, feature = "local-product"))]
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_backup_verify(
    root: *const u8,
    root_len: usize,
    vault_id: *const u8,
    vault_id_len: usize,
    limit: u32,
    name: *const u8,
    name_len: usize,
    password: *const u8,
    password_len: usize,
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    guard(|| unsafe {
        if limit > 100 {
            return Err(Status::InvalidArgument);
        }
        json_output_limited(buffer, capacity, out_len, 2048, || {
            let root = std::str::from_utf8(bytes(root, root_len, 4096)?)
                .map_err(|_| Status::InvalidArgument)?;
            let vault = std::str::from_utf8(bytes(vault_id, vault_id_len, 32)?)
                .map_err(|_| Status::InvalidArgument)?;
            let name = std::str::from_utf8(bytes(name, name_len, 256)?)
                .map_err(|_| Status::InvalidArgument)?;
            let password = std::str::from_utf8(bytes(password, password_len, 1024)?)
                .map_err(|_| Status::InvalidArgument)?;
            let workspace = vault_storage::backup::BackupWorkspace::open(
                std::path::Path::new(root),
                vault,
                limit as usize,
            )
            .map_err(backup_status)?;
            let encrypted = workspace.read_snapshot(name).map_err(backup_status)?;
            let host = CoreHost::default();
            let token = host
                .unlock(&KdbxCodec, &encrypted, password)
                .map_err(Status::from)?;
            let database_name = host.vault_name(token).map_err(Status::from)?;
            let total = host.page(token, 0, 1).map_err(Status::from)?.total;
            let _ = host.lock(token.handle);
            serde_json::to_vec(&serde_json::json!({
                "name": database_name,
                "total": total,
            }))
            .map_err(|_| Status::Internal)
        })
    })
}

/// Ensure the current UTC day's backup, or create a fresh high-risk point, and
/// return its bounded filename. Rust decides whether daily creation is due.
///
/// # Safety
/// Same bounded path/vault contract; payload <=32 MiB, output <=256 bytes.
#[cfg(all(unix, feature = "local-product"))]
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_backup_create(
    root: *const u8,
    root_len: usize,
    vault_id: *const u8,
    vault_id_len: usize,
    limit: u32,
    now: u64,
    high_risk: u32,
    payload: *const u8,
    payload_len: usize,
    buffer: *mut u8,
    capacity: usize,
    out_len: *mut usize,
) -> u32 {
    guard(|| unsafe {
        if out_len.is_null() {
            return Err(Status::InvalidArgument);
        }
        out_len.write(0);
        if buffer.is_null() || capacity < 256 {
            return Err(Status::BufferTooSmall);
        }
        if high_risk > 1 || limit == 0 || limit > 100 {
            return Err(Status::InvalidArgument);
        }
        let root = std::str::from_utf8(bytes(root, root_len, 4096)?)
            .map_err(|_| Status::InvalidArgument)?;
        let vault = std::str::from_utf8(bytes(vault_id, vault_id_len, 32)?)
            .map_err(|_| Status::InvalidArgument)?;
        let payload = bytes(payload, payload_len, 32 * 1024 * 1024)?;
        let workspace = vault_storage::backup::BackupWorkspace::open(
            std::path::Path::new(root),
            vault,
            limit as usize,
        )
        .map_err(backup_status)?;
        let descriptor = workspace
            .ensure_snapshot(
                now,
                if high_risk == 1 {
                    vault_application::backup::BackupKind::HighRisk
                } else {
                    vault_application::backup::BackupKind::Automatic
                },
                payload,
            )
            .map_err(backup_status)?;
        let name = descriptor
            .file_name()
            .map_err(|_| Status::InvalidArgument)?;
        let bytes = name.as_bytes();
        if bytes.len() > 256 {
            return Err(Status::ResourceLimit);
        }
        if capacity < bytes.len() {
            return Err(Status::BufferTooSmall);
        }
        std::ptr::copy_nonoverlapping(bytes.as_ptr(), buffer, bytes.len());
        out_len.write(bytes.len());
        Ok(())
    })
}

#[cfg(all(unix, feature = "local-product"))]
fn backup_status(error: vault_storage::backup::BackupError) -> Status {
    use vault_storage::backup::BackupError;
    match error {
        BackupError::Io => Status::Internal,
        BackupError::Invalid => Status::InvalidArgument,
        BackupError::ResourceLimit => Status::ResourceLimit,
        BackupError::Corrupt => Status::InvalidDatabase,
        BackupError::Uncertain => Status::CommitUncertain,
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn kl_host_lock_all(handle: u64) -> u32 {
    guard(|| {
        protected_keychain::registration::clear(Some(handle), None, true);
        #[cfg(all(unix, feature = "local-product"))]
        typed_quick::clear(Some(handle), None);
        #[cfg(all(unix, feature = "local-product"))]
        protected_keychain::workspace::clear(Some(handle), None);
        typed_website::clear_host(Some(handle));
        typed_unlock::attempts::clear(Some(handle));
        #[cfg(all(unix, feature = "local-product"))]
        {
            local::attachment_lifecycle(|| {
                let result = host(handle)?.lock_all().map_err(Status::from);
                local::clear_staged_host(Some(handle));
                local::clear_backup_read_host(Some(handle));
                typed_website::clear_host(Some(handle));
                typed_unlock::attempts::clear(Some(handle));
                result
            })
        }
        #[cfg(not(all(unix, feature = "local-product")))]
        {
            let result = host(handle)?.lock_all().map_err(Status::from);
            typed_website::clear_host(Some(handle));
            typed_unlock::attempts::clear(Some(handle));
            result
        }
    })
}

/// Lock sessions while retaining source handles for a same-file unlock.
#[unsafe(no_mangle)]
pub extern "C" fn kl_host_lock_sessions(handle: u64) -> u32 {
    guard(|| {
        protected_keychain::registration::clear(Some(handle), None, false);
        #[cfg(all(unix, feature = "local-product"))]
        typed_quick::clear(Some(handle), None);
        typed_website::clear_host(Some(handle));
        typed_unlock::attempts::clear(Some(handle));
        #[cfg(all(unix, feature = "local-product"))]
        {
            local::attachment_lifecycle(|| {
                let result = host(handle)?.lock_sessions().map_err(Status::from);
                local::clear_staged_host(Some(handle));
                local::clear_backup_read_host(Some(handle));
                typed_website::clear_host(Some(handle));
                typed_unlock::attempts::clear(Some(handle));
                result
            })
        }
        #[cfg(not(all(unix, feature = "local-product")))]
        {
            let result = host(handle)?.lock_sessions().map_err(Status::from);
            typed_website::clear_host(Some(handle));
            typed_unlock::attempts::clear(Some(handle));
            result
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
        #[cfg(all(unix, feature = "local-product"))]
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
        let version = host(host_handle)?
            .source_read_publish(ticket.into(), encrypted)
            .map_err(Status::from)?;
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
        #[cfg(all(unix, feature = "local-product"))]
        typed_quick::clear(Some(host_handle), Some(source));
        #[cfg(all(unix, feature = "local-product"))]
        protected_keychain::workspace::clear(Some(host_handle), Some(source));
        typed_website::clear_host(Some(host_handle));
        typed_unlock::attempts::clear_source(host_handle, source);
        #[cfg(all(unix, feature = "local-product"))]
        {
            local::attachment_lifecycle(|| {
                let result = host(host_handle)?
                    .source_revoke(source)
                    .map_err(Status::from);
                local::clear_staged_host(Some(host_handle));
                local::clear_backup_read_host(Some(host_handle));
                typed_website::clear_host(Some(host_handle));
                typed_unlock::attempts::clear_source(host_handle, source);
                result
            })
        }
        #[cfg(not(all(unix, feature = "local-product")))]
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
    guard(|| {
        if out_token.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe {
            out_token.write(KlSessionToken::default());
        }
        let host = host(host_handle)?;
        let encrypted = unsafe { bytes(encrypted, encrypted_len, MAX_DATABASE_BYTES)? };
        let password = unsafe { bytes(password, password_len, MAX_PASSWORD_BYTES)? };
        let password = std::str::from_utf8(password).map_err(|_| Status::InvalidArgument)?;
        let token = host
            .unlock(&KdbxCodec, encrypted, password)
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
        if credential_flags == 0
            || credential_flags & !3 != 0
            || (credential_flags & 1 == 0 && (!password.is_null() || password_len != 0))
            || (credential_flags & 2 == 0 && (!keyfile.is_null() || keyfile_len != 0))
        {
            return Err(Status::InvalidArgument);
        }
        let host = host(host_handle)?;
        let encrypted = unsafe { bytes(encrypted, encrypted_len, MAX_DATABASE_BYTES)? };
        let password = if credential_flags & 1 != 0 {
            Some(
                std::str::from_utf8(unsafe { bytes(password, password_len, MAX_PASSWORD_BYTES)? })
                    .map_err(|_| Status::InvalidArgument)?,
            )
        } else {
            None
        };
        let keyfile = if credential_flags & 2 != 0 {
            Some(unsafe { bytes(keyfile, keyfile_len, MAX_KEYFILE_BYTES)? })
        } else {
            None
        };
        let token = host
            .unlock_with_credentials(
                &KdbxCodec,
                encrypted,
                UnlockCredentials { password, keyfile },
            )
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
        if credential_flags == 0
            || credential_flags & !3 != 0
            || (credential_flags & 1 == 0 && (!password.is_null() || password_len != 0))
            || (credential_flags & 2 == 0 && (!keyfile.is_null() || keyfile_len != 0))
        {
            return Err(Status::InvalidArgument);
        }
        let host = host(host_handle)?;
        let password = if credential_flags & 1 != 0 {
            Some(
                std::str::from_utf8(unsafe { bytes(password, password_len, MAX_PASSWORD_BYTES)? })
                    .map_err(|_| Status::InvalidArgument)?,
            )
        } else {
            None
        };
        let keyfile = if credential_flags & 2 != 0 {
            Some(unsafe { bytes(keyfile, keyfile_len, MAX_KEYFILE_BYTES)? })
        } else {
            None
        };
        let token = host
            .unlock_source(&KdbxCodec, source, UnlockCredentials { password, keyfile })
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
        #[cfg(all(unix, feature = "local-product"))]
        let status = local::attachment_lifecycle(|| {
            let result = host(host_handle)?.lock(session).map_err(Status::from);
            local::clear_staged_session(host_handle, session);
            local::clear_backup_read_host(Some(host_handle));
            result
        })?;
        #[cfg(not(all(unix, feature = "local-product")))]
        let status = host(host_handle)?.lock(session).map_err(Status::from)?;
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
        #[cfg(all(unix, feature = "local-product"))]
        {
            local::attachment_lifecycle(|| {
                let result = host(host_handle)?.close(session).map_err(Status::from);
                local::clear_staged_session(host_handle, session);
                local::clear_backup_read_host(Some(host_handle));
                typed_website::clear_session(host_handle, session);
                result
            })
        }
        #[cfg(not(all(unix, feature = "local-product")))]
        {
            let result = host(host_handle)?.close(session).map_err(Status::from);
            typed_website::clear_session(host_handle, session);
            result
        }
    })
}

/// Close only the exact accepted epoch after a platform adoption failure. A
/// stale cleanup never closes a later session epoch or clears its capabilities.
#[unsafe(no_mangle)]
pub extern "C" fn kl_session_close_token(host_handle: u64, token: KlSessionToken) -> u32 {
    guard(|| {
        let close = || {
            host(host_handle)?
                .close_token(SessionToken {
                    handle: token.handle,
                    epoch: token.epoch,
                })
                .map_err(Status::from)?;
            typed_website::clear_session(host_handle, token.handle);
            #[cfg(all(unix, feature = "local-product"))]
            local::clear_staged_session(host_handle, token.handle);
            Ok(())
        };
        #[cfg(all(unix, feature = "local-product"))]
        {
            local::attachment_lifecycle(close)
        }
        #[cfg(not(all(unix, feature = "local-product")))]
        {
            close()
        }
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

/// Optional explicitly qualified copy extension. Zero in reader/local-only images.
#[unsafe(no_mangle)]
pub extern "C" fn kl_copy_abi_version() -> u32 {
    u32::from(cfg!(all(unix, feature = "copy-product")))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[cfg(all(unix, feature = "local-product"))]
    #[test]
    fn backup_private_create_preflights_output_before_creating_a_directory() {
        let parent = tempfile::tempdir().unwrap();
        let root = parent.path().join("must-not-be-created");
        let root_bytes = root.to_str().unwrap().as_bytes();
        let vault = b"0123456789abcdef";
        let payload = b"synthetic encrypted backup";
        let mut short = [0u8; 1];
        let mut length = 999usize;
        let result = unsafe {
            kl_backup_create(
                root_bytes.as_ptr(),
                root_bytes.len(),
                vault.as_ptr(),
                vault.len(),
                3,
                1,
                0,
                payload.as_ptr(),
                payload.len(),
                short.as_mut_ptr(),
                short.len(),
                &mut length,
            )
        };
        assert_eq!(result, Status::BufferTooSmall as u32);
        assert_eq!(length, 0);
        assert!(!root.exists());
        let result = unsafe {
            kl_backup_create(
                root_bytes.as_ptr(),
                root_bytes.len(),
                vault.as_ptr(),
                vault.len(),
                3,
                1,
                0,
                payload.as_ptr(),
                payload.len(),
                short.as_mut_ptr(),
                short.len(),
                std::ptr::null_mut(),
            )
        };
        assert_eq!(result, Status::InvalidArgument as u32);
        assert!(!root.exists());
    }

    #[cfg(all(unix, feature = "local-product"))]
    #[test]
    fn backup_abi_creates_a_daily_snapshot_and_reports_due() {
        use std::os::unix::fs::PermissionsExt;
        let root = std::env::temp_dir().join(format!("keeplune-backup-abi-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&root);
        std::fs::create_dir(&root).unwrap();
        std::fs::set_permissions(&root, std::fs::Permissions::from_mode(0o700)).unwrap();
        let root_bytes = root.to_str().unwrap().as_bytes();
        let vault = b"0123456789abcdef";
        let now = 1_700_000_000u64;
        let mut due = 9u32;
        let status = unsafe {
            kl_backup_due(
                root_bytes.as_ptr(),
                root_bytes.len(),
                vault.as_ptr(),
                vault.len(),
                12,
                now,
                &mut due,
            )
        };
        assert_eq!(status, 0);
        assert_eq!(due, 1);
        let mut name = [0u8; 256];
        let mut length = 0usize;
        let payload = b"synthetic encrypted backup";
        let status = unsafe {
            kl_backup_create(
                root_bytes.as_ptr(),
                root_bytes.len(),
                vault.as_ptr(),
                vault.len(),
                12,
                now,
                1,
                payload.as_ptr(),
                payload.len(),
                name.as_mut_ptr(),
                name.len(),
                &mut length,
            )
        };
        assert_eq!(status, 0);
        let name = std::str::from_utf8(&name[..length]).unwrap();
        assert!(name.starts_with("keeplune-backup-0123456789abcdef-"));
        assert!(name.contains("-h-"));
        assert_eq!(std::fs::read(root.join(name)).unwrap(), payload);
        let index_before = std::fs::read(root.join("index-0123456789abcdef.json")).unwrap();
        let mut repeated = [0u8; 256];
        let mut repeated_length = 999usize;
        let later_payload = b"different current ciphertext";
        assert_eq!(
            unsafe {
                kl_backup_create(
                    root_bytes.as_ptr(),
                    root_bytes.len(),
                    vault.as_ptr(),
                    vault.len(),
                    12,
                    now + 1,
                    0,
                    later_payload.as_ptr(),
                    later_payload.len(),
                    repeated.as_mut_ptr(),
                    repeated.len(),
                    &mut repeated_length,
                )
            },
            0
        );
        assert_eq!(&repeated[..repeated_length], name.as_bytes());
        assert_eq!(std::fs::read(root.join(name)).unwrap(), payload);
        assert_eq!(
            std::fs::read(root.join("index-0123456789abcdef.json")).unwrap(),
            index_before
        );
        let mut list = [0u8; 4096];
        let mut list_len = 0usize;
        let status = unsafe {
            kl_backup_list(
                root_bytes.as_ptr(),
                root_bytes.len(),
                vault.as_ptr(),
                vault.len(),
                12,
                list.as_mut_ptr(),
                list.len(),
                &mut list_len,
            )
        };
        assert_eq!(status, 0);
        let entries: serde_json::Value = serde_json::from_slice(&list[..list_len]).unwrap();
        assert_eq!(entries.as_array().unwrap().len(), 1);
        assert_eq!(entries[0]["name"], name);
        assert_eq!(entries[0]["kind"], "highRisk");
        assert_eq!(entries[0]["bytes"], payload.len() as u64);
        let status = unsafe {
            kl_backup_due(
                root_bytes.as_ptr(),
                root_bytes.len(),
                vault.as_ptr(),
                vault.len(),
                12,
                now,
                &mut due,
            )
        };
        assert_eq!(status, 0);
        assert_eq!(due, 0);
        // One private directory may hold several vaults. Their due/list/name
        // contracts must remain isolated through the public C entry points.
        let other = b"fedcba9876543210";
        assert_eq!(
            unsafe {
                kl_backup_due(
                    root_bytes.as_ptr(),
                    root_bytes.len(),
                    other.as_ptr(),
                    other.len(),
                    1,
                    now,
                    &mut due,
                )
            },
            0
        );
        assert_eq!(due, 1);
        assert_eq!(
            unsafe {
                kl_backup_list(
                    root_bytes.as_ptr(),
                    root_bytes.len(),
                    other.as_ptr(),
                    other.len(),
                    1,
                    list.as_mut_ptr(),
                    list.len(),
                    &mut list_len,
                )
            },
            0
        );
        let other_entries: serde_json::Value = serde_json::from_slice(&list[..list_len]).unwrap();
        assert!(other_entries.as_array().unwrap().is_empty());
        let password = b"synthetic-only";
        assert_eq!(
            unsafe {
                kl_backup_verify(
                    root_bytes.as_ptr(),
                    root_bytes.len(),
                    other.as_ptr(),
                    other.len(),
                    1,
                    name.as_ptr(),
                    name.len(),
                    password.as_ptr(),
                    password.len(),
                    list.as_mut_ptr(),
                    list.len(),
                    &mut list_len,
                )
            },
            Status::InvalidArgument as u32
        );
        let mut other_name = [0u8; 256];
        let mut other_length = 0;
        assert_eq!(
            unsafe {
                kl_backup_create(
                    root_bytes.as_ptr(),
                    root_bytes.len(),
                    other.as_ptr(),
                    other.len(),
                    1,
                    now,
                    0,
                    payload.as_ptr(),
                    payload.len(),
                    other_name.as_mut_ptr(),
                    other_name.len(),
                    &mut other_length,
                )
            },
            0
        );
        assert_eq!(
            unsafe {
                kl_backup_list(
                    root_bytes.as_ptr(),
                    root_bytes.len(),
                    vault.as_ptr(),
                    vault.len(),
                    12,
                    list.as_mut_ptr(),
                    list.len(),
                    &mut list_len,
                )
            },
            0
        );
        let original_entries: serde_json::Value =
            serde_json::from_slice(&list[..list_len]).unwrap();
        assert_eq!(original_entries.as_array().unwrap().len(), 1);
        assert_eq!(original_entries[0]["name"], name);
        assert_eq!(std::fs::read(root.join(name)).unwrap(), payload);
        let _ = std::fs::remove_dir_all(root);
    }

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
            u32::from(cfg!(all(unix, feature = "local-product")))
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
            assert_eq!(kl_abi_version(), 27);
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
