//! Formal local-product transport. No fixture APIs, credentials, debug hooks or paths.
use super::*;
mod attachments;
mod output_scope;
mod recovery_copy_auth;
mod recovery_mutation;
pub(super) use recovery_copy_auth::{
    cancel as cancel_recovery_copy_typed, confirm as confirm_recovery_copy_typed,
    prepare as prepare_recovery_copy_typed,
};
mod recovery_catalog;
pub(super) mod recovery_discard;
mod recovery_read;
pub(super) use output_scope::export_entry_attachment_typed;
pub(super) use output_scope::manual_backup;
pub(super) use recovery_catalog::query as query_recovery_catalog_typed;
pub(super) use recovery_mutation::{
    finish as finish_session_copy_typed, finish_recovery as finish_recovery_copy_typed,
};
pub(super) use recovery_read::query_recovery_state_typed;
mod backup;
mod backup_read;
mod restore_unlock;
pub(super) use backup_read::{
    query_backup_list_typed, restore_verified_backup_typed, verify_backup_typed,
};
pub(super) use restore_unlock::{
    abandon_editing_authorization_typed, abandon_typed as abandon_recovery_unlock_typed,
    authorize_vault_editing_typed, cleanup_saved_recovery_typed,
    confirm_editing_authorization_typed, restore as restore_vault_typed,
};
pub(super) fn clear_backup_read_host(owner: Option<u64>) {
    backup_read::clear(owner);
    output_scope::clear(owner);
    recovery_read::clear(owner);
    recovery_catalog::clear(owner);
    recovery_discard::clear(owner);
    vault_creation::clear(owner);
    recovery_copy_auth::clear(owner);
    recovery_mutation::clear(owner);
    restore_unlock::clear(owner);
}
#[cfg(feature = "copy-product")]
mod copy;
mod creation;
mod credentials;
#[path = "platform_save_port.rs"]
mod platform_save_port;
pub(super) mod vault_creation;
pub(super) use platform_save_port::{
    add_entry_attachment_typed, attachment_lifecycle, change_master_password_typed,
    clear_staged_host, clear_staged_session, commit_entry_workspace_typed,
    discard_staged_attachments_typed, empty_recycle_bin_typed, execute_structural_history_typed,
    mutate_entries_typed, mutate_entry_content_typed, mutate_group_typed, mutate_metadata_typed,
    query_save_state_typed, query_structural_history_typed, safe_save_typed,
};
mod save_as;
mod saved_location;

use serde::Deserialize;
use std::{
    ffi::c_void,
    io,
    os::fd::BorrowedFd,
    sync::atomic::{AtomicU32, Ordering},
};
use vault_application::{
    save::{
        BackupRestoreTicket, CommitOutcome, RecoveryDisposition, RecoveryDraft, RecoveryId,
        RecoveryPublication, RecoveryStore, SavePhase, SaveStatus, SaveTicket,
    },
    storage::{StorageError, StorageProvider},
};
use vault_storage::{
    authorized::{AuthorizedFileState, NamespaceFence, NamespaceMutation},
    recovery::RecoveryFileState,
};
use zeroize::Zeroize;

type Action = unsafe extern "C" fn(*mut c_void) -> u32;
#[repr(C)]
#[derive(Clone, Copy)]
pub struct KlLocalCallbacks {
    context: *mut c_void,
    check: Option<unsafe extern "C" fn(*mut c_void) -> u32>,
    publish: Option<unsafe extern "C" fn(*mut c_void, Action, *mut c_void) -> u32>,
    io_denied: Option<unsafe extern "C" fn(*mut c_void)>,
}
#[repr(C)]
#[derive(Clone, Copy)]
pub struct KlLocalScope {
    descriptor: i32,
    reserved: u32,
    callbacks: KlLocalCallbacks,
}
#[repr(C)]
#[derive(Default, Clone, Copy)]
pub struct KlLocalState {
    pub phase: u32,
    pub reserved: u32,
    pub revision: u64,
    pub saved_revision: u64,
    pub authority: u64,
}
struct Context {
    host_handle: u64,
    host: Arc<CoreHost>,
    token: SessionToken,
    binding: u64,
    file: AuthorizedFileState,
    recovery: RecoveryFileState,
    id: RecoveryId,
    name: String,
}
static CONTEXTS: Mutex<BTreeMap<u64, Arc<Context>>> = Mutex::new(BTreeMap::new());
pub(super) fn drain() {
    backup_read::clear(None);
    output_scope::clear(None);
    recovery_read::clear(None);
    recovery_catalog::clear(None);
    recovery_discard::clear(None);
    vault_creation::clear(None);
    recovery_copy_auth::clear(None);
    recovery_mutation::clear(None);
    restore_unlock::clear(None);
    creation::drain();
    save_as::drain();
    #[cfg(feature = "copy-product")]
    copy::drain();
    CONTEXTS.lock().unwrap_or_else(|p| p.into_inner()).clear();
    platform_save_port::drain(None);
}
pub(super) fn remove_host(host: u64) {
    backup_read::clear(Some(host));
    output_scope::clear(Some(host));
    recovery_read::clear(Some(host));
    recovery_catalog::clear(Some(host));
    recovery_discard::clear(Some(host));
    vault_creation::clear(Some(host));
    recovery_copy_auth::clear(Some(host));
    recovery_mutation::clear(Some(host));
    restore_unlock::clear(Some(host));
    creation::remove_host(host);
    save_as::remove_host(host);
    #[cfg(feature = "copy-product")]
    copy::remove_host(host);
    CONTEXTS
        .lock()
        .unwrap_or_else(|p| p.into_inner())
        .retain(|_, c| c.host_handle != host);
    platform_save_port::drain(Some(host));
}
fn context(host: u64, id: u64) -> Result<Arc<Context>, Status> {
    CONTEXTS
        .lock()
        .map_err(|_| Status::Internal)?
        .get(&id)
        .filter(|c| c.host_handle == host)
        .cloned()
        .ok_or(Status::InvalidHandle)
}
fn storage(error: StorageError) -> Status {
    match error {
        StorageError::Conflict => Status::Conflict,
        StorageError::ResourceLimit => Status::ResourceLimit,
        StorageError::NotFound => Status::NotFound,
        StorageError::InvalidLocator => Status::InvalidArgument,
        StorageError::RecoveryRequired => Status::RecoveryRequired,
        StorageError::CommitUncertain => Status::CommitUncertain,
        _ => Status::StorageUnavailable,
    }
}
fn phase(phase: SavePhase) -> u32 {
    match phase {
        SavePhase::Clean => 0,
        SavePhase::Dirty => 1,
        SavePhase::Encoding => 2,
        SavePhase::Prepared => 3,
        SavePhase::Saving => 4,
        SavePhase::Conflict => 5,
        SavePhase::RecoveryRequired => 6,
        SavePhase::Uncertain => 7,
        SavePhase::ReopenRequired => 8,
    }
}
impl From<SaveStatus> for KlLocalState {
    fn from(s: SaveStatus) -> Self {
        Self {
            phase: phase(s.phase),
            reserved: 0,
            revision: s.revision,
            saved_revision: s.saved_revision,
            authority: s.authority,
        }
    }
}
struct Fence {
    callbacks: KlLocalCallbacks,
    thread: std::thread::ThreadId,
    refused: AtomicU32,
    core: Option<(Arc<CoreHost>, SaveTicket)>,
    restore: Option<(Arc<CoreHost>, BackupRestoreTicket)>,
    preliminary: Option<(Arc<CoreHost>, SessionToken, u64, u64, u64)>,
}
// Callbacks borrow a stack owner on the originating synchronous thread only;
// every invocation checks that thread. No context pointer is retained by Context.
unsafe impl Send for Fence {}
unsafe impl Sync for Fence {}
struct Pending<'a> {
    operation: Option<NamespaceMutation<'a>>,
    outcome: Option<io::Result<()>>,
    count: usize,
}
unsafe extern "C" fn execute(raw: *mut c_void) -> u32 {
    // SAFETY: only the synchronous caller gets this live stack object.
    let pending = unsafe { &mut *raw.cast::<Pending<'_>>() };
    pending.count += 1;
    let Some(operation) = pending.operation.take() else {
        return 1;
    };
    let result = operation.execute();
    let status = u32::from(result.is_err());
    pending.outcome = Some(result);
    status
}
impl Fence {
    fn same_thread(&self) -> io::Result<()> {
        if self.thread == std::thread::current().id() {
            Ok(())
        } else {
            Err(io::Error::other("wrong callback thread"))
        }
    }
    fn check_status(&self, status: u32) -> io::Result<()> {
        if status == 0 {
            Ok(())
        } else {
            self.refused.store(status, Ordering::Relaxed);
            Err(io::Error::other("authority refused"))
        }
    }
    fn publish_native(&self, operation: NamespaceMutation<'_>) -> io::Result<()> {
        self.same_thread()?;
        let mut pending = Pending {
            operation: Some(operation),
            outcome: None,
            count: 0,
        };
        // SAFETY: validated synchronous callback and caller-owned context.
        let status = unsafe {
            self.callbacks.publish.expect("validated callback")(
                self.callbacks.context,
                execute,
                (&mut pending as *mut Pending<'_>).cast(),
            )
        };
        if let Some(Err(error)) = pending.outcome {
            return Err(error);
        }
        self.check_status(status)?;
        if pending.count != 1 || !matches!(pending.outcome, Some(Ok(()))) {
            return Err(io::Error::other("invalid publication count"));
        }
        Ok(())
    }
    fn error(&self, status: Status) -> Status {
        if matches!(status, Status::CommitUncertain) {
            status
        } else if self.refused.load(Ordering::Relaxed) != 0 {
            Status::StaleEpoch
        } else {
            status
        }
    }
}
impl NamespaceFence for Fence {
    fn check(&self) -> io::Result<()> {
        self.same_thread()?;
        if let Some((host, ticket)) = &self.core {
            host.save_publication(*ticket, || ())
                .map_err(|_| io::Error::other("revoked"))?;
        }
        if let Some((host, ticket)) = &self.restore
            && let Err(error) = host.backup_restore_publication(*ticket, || ())
        {
            self.refused
                .store(Status::from(error) as u32, Ordering::Relaxed);
            return Err(io::Error::other("restore revoked"));
        }
        if let Some((host, token, binding, authority, revision)) = &self.preliminary {
            host.save_scope_publication(*token, *binding, *authority, *revision, || ())
                .map_err(|_| io::Error::other("save scope revoked"))?;
        }
        self.check_status(unsafe {
            self.callbacks.check.expect("validated callback")(self.callbacks.context)
        })
    }
    fn publish(&self, operation: NamespaceMutation<'_>) -> io::Result<()> {
        if let Some((host, ticket)) = &self.core {
            host.save_publication(*ticket, || self.publish_native(operation))
                .map_err(|_| io::Error::other("revoked"))?
        } else if let Some((host, ticket)) = &self.restore {
            host.backup_restore_publication(*ticket, || self.publish_native(operation))
                .map_err(|error| {
                    self.refused
                        .store(Status::from(error) as u32, Ordering::Relaxed);
                    io::Error::other("restore revoked")
                })?
        } else if let Some((host, token, binding, authority, revision)) = &self.preliminary {
            host.save_scope_publication(*token, *binding, *authority, *revision, || {
                self.publish_native(operation)
            })
            .map_err(|_| io::Error::other("save scope revoked"))?
        } else {
            self.publish_native(operation)
        }
    }
    fn observe_io_error(&self, error: &io::Error) {
        if self.same_thread().is_ok()
            && (error.kind() == io::ErrorKind::PermissionDenied
                || error.raw_os_error() == Some(libc::EROFS))
            && let Some(notify) = self.callbacks.io_denied
        {
            // Latch only. Actual revoke must run after the complete accessor.
            unsafe { notify(self.callbacks.context) };
        }
    }
}
unsafe fn scope<'a>(scope: KlLocalScope) -> Result<(BorrowedFd<'a>, Fence), Status> {
    if scope.descriptor < 0
        || scope.reserved != 0
        || scope.callbacks.check.is_none()
        || scope.callbacks.publish.is_none()
    {
        return Err(Status::InvalidArgument);
    }
    // SAFETY: caller borrows a live directory descriptor for this call only.
    let fd = unsafe { BorrowedFd::borrow_raw(scope.descriptor) };
    let fence = Fence {
        callbacks: scope.callbacks,
        thread: std::thread::current().id(),
        refused: AtomicU32::new(0),
        core: None,
        restore: None,
        preliminary: None,
    };
    fence.check().map_err(|_| Status::StaleEpoch)?;
    Ok((fd, fence))
}
unsafe fn identity(pointer: *const u8) -> Result<RecoveryId, Status> {
    let raw = unsafe { bytes(pointer, 32, 32)? };
    RecoveryId::new(raw.try_into().map_err(|_| Status::InvalidArgument)?).map_err(Status::from)
}
unsafe fn text<'a>(pointer: *const u8, length: usize, maximum: usize) -> Result<&'a str, Status> {
    std::str::from_utf8(unsafe { bytes(pointer, length, maximum)? })
        .map_err(|_| Status::InvalidArgument)
}
unsafe fn credentials<'a>(
    p: *const u8,
    pl: usize,
    k: *const u8,
    kl: usize,
    flags: u32,
) -> Result<UnlockCredentials<'a>, Status> {
    if flags == 0
        || flags & !3 != 0
        || (flags & 1 == 0 && (!p.is_null() || pl != 0))
        || (flags & 2 == 0 && (!k.is_null() || kl != 0))
    {
        return Err(Status::InvalidArgument);
    }
    Ok(UnlockCredentials {
        password: if flags & 1 != 0 {
            Some(unsafe { text(p, pl, MAX_PASSWORD_BYTES)? })
        } else {
            None
        },
        keyfile: if flags & 2 != 0 {
            Some(unsafe { bytes(k, kl, MAX_KEYFILE_BYTES)? })
        } else {
            None
        },
    })
}
fn register(c: Context) -> Result<(u64, u64), Status> {
    let authority = c
        .host
        .save_status(c.binding)
        .map_err(Status::from)?
        .authority;
    let host = hosts().get(c.host_handle).map_err(Status::from)?;
    if !Arc::ptr_eq(&host, &c.host) {
        return Err(Status::InvalidHandle);
    }
    let mut states = CONTEXTS.lock().map_err(|_| Status::Internal)?;
    if states.len() >= 64 {
        return Err(Status::ResourceLimit);
    }
    let handle = allocate_handle().map_err(Status::from)?;
    states.insert(handle, Arc::new(c));
    Ok((handle, authority))
}

/// # Safety
/// Same borrowed inputs and zeroed output contract as kl_source_unlock.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_source_unlock(
    host_handle: u64,
    source: u64,
    p: *const u8,
    pl: usize,
    k: *const u8,
    kl: usize,
    flags: u32,
    out: *mut KlSessionToken,
) -> u32 {
    guard(|| {
        if out.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe {
            out.write(KlSessionToken::default());
        }
        let creds = unsafe { credentials(p, pl, k, kl, flags)? };
        let token = host(host_handle)?
            .unlock_source(&vault_kdbx::EditableKdbxCodec, source, creds)
            .map_err(Status::from)?;
        unsafe {
            out.write(KlSessionToken {
                handle: token.handle,
                epoch: token.epoch,
            });
        }
        Ok(())
    })
}
/// # Safety
/// Scopes, UTF8 basename and source-ID32 are borrowed. Outputs must not alias.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_bind(
    host_handle: u64,
    token: KlSessionToken,
    vault: KlLocalScope,
    recovery: KlLocalScope,
    name: *const u8,
    len: usize,
    id: *const u8,
    out: *mut u64,
    authority: *mut u64,
) -> u32 {
    guard(|| {
        unsafe {
            if !out.is_null() {
                out.write(0);
            }
            if !authority.is_null() {
                authority.write(0);
            }
        }
        if out.is_null() || authority.is_null() {
            return Err(Status::InvalidArgument);
        }
        let host = host(host_handle)?;
        let token = SessionToken {
            handle: token.handle,
            epoch: token.epoch,
        };
        let name = unsafe { text(name, len, 255)? }.to_owned();
        let id = unsafe { identity(id)? };
        let (fd, fence) = unsafe { scope(vault)? };
        let (rfd, rfence) = unsafe { scope(recovery)? };
        let file = AuthorizedFileState::new(fd, &name, &fence).map_err(storage)?;
        let observed = file
            .bind(fd, &fence)
            .map_err(storage)?
            .read_snapshot(&name)
            .map_err(storage)?;
        let recovery = RecoveryFileState::new(rfd, id, &rfence).map_err(storage)?;
        let binding = host
            .save_attach_formal(token, &observed)
            .map_err(Status::from)?;
        let result = register(Context {
            host_handle,
            host: host.clone(),
            token,
            binding,
            file,
            recovery,
            id,
            name,
        });
        match result {
            Ok((handle, cookie)) => unsafe {
                out.write(handle);
                authority.write(cookie);
            },
            Err(e) => {
                let _ = host.save_detach(binding);
                return Err(e);
            }
        }
        Ok(())
    })
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct FieldInput {
    name: String,
    value: String,
    protected: Option<bool>,
    #[serde(default)]
    remove: bool,
}
impl Drop for FieldInput {
    fn drop(&mut self) {
        self.value.zeroize();
    }
}
struct FieldList(Vec<FieldInput>);
impl<'de> Deserialize<'de> for FieldList {
    fn deserialize<D: serde::Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        struct Bounded;
        impl<'de> serde::de::Visitor<'de> for Bounded {
            type Value = FieldList;
            fn expecting(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
                f.write_str("bounded fields")
            }
            fn visit_seq<A: serde::de::SeqAccess<'de>>(
                self,
                mut seq: A,
            ) -> Result<Self::Value, A::Error> {
                let mut fields = Vec::new();
                while let Some(field) = seq.next_element::<FieldInput>()? {
                    if fields.len() == 256 {
                        return Err(serde::de::Error::custom("field limit"));
                    }
                    fields.push(field);
                }
                Ok(FieldList(fields))
            }
        }
        deserializer.deserialize_seq(Bounded)
    }
}
#[derive(Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case", deny_unknown_fields)]
enum MutationInput {
    EditMetadata {
        name: Option<String>,
        history_max_items: Option<i64>,
        history_max_size: Option<i64>,
        recycle_bin_enabled: Option<bool>,
        #[serde(default)]
        confirm_history_pruning: bool,
        revision: u64,
    },
    RemoveField {
        id: String,
        name: String,
        revision: u64,
    },
    RemoveAttachment {
        id: String,
        name: String,
        revision: u64,
    },
    RestoreHistory {
        id: String,
        index: u64,
        revision: u64,
    },
    TrashEntry {
        id: String,
    },
    TrashGroup {
        id: String,
    },
    RestoreEntry {
        id: String,
    },
    RestoreGroup {
        id: String,
    },
    DeleteEntry {
        id: String,
    },
    DeleteGroup {
        id: String,
    },
    EmptyRecycleBin,
    MoveEntry {
        id: String,
        group: String,
    },
    CopyEntry {
        id: String,
    },
    MoveGroup {
        id: String,
        parent: String,
    },
    CreateGroup {
        parent: Option<String>,
        name: String,
    },
    RenameGroup {
        id: String,
        name: String,
        #[serde(default)]
        tags: Option<Vec<String>>,
    },
    CreateEntry {
        group: Option<String>,
        fields: FieldList,
        #[serde(default)]
        tags: Vec<String>,
    },
    AddTags {
        id: String,
        tags: Vec<String>,
    },
    RemoveTags {
        id: String,
        tags: Vec<String>,
    },
    Batch {
        operations: Vec<MutationInput>,
    },
}
/// # Safety
/// Bounded JSON<=5MiB; no values/IDs are returned. Every accepted mutation has
/// already been durably encrypted and checked through the recovery port.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_mutate(
    host_handle: u64,
    handle: u64,
    recovery: KlLocalScope,
    input: *const u8,
    len: usize,
) -> u32 {
    guard(|| {
        let c = context(host_handle, handle)?;
        let input = unsafe { bytes(input, len, 5 * 1024 * 1024)? };
        let mut input: MutationInput =
            serde_json::from_slice(input).map_err(|_| Status::InvalidArgument)?;
        let edits: Vec<_> = match &mut input {
            MutationInput::CreateEntry {
                fields: FieldList(fields),
                ..
            } => fields
                .iter_mut()
                .map(|f| vault_domain::FieldEdit {
                    name: std::mem::take(&mut f.name),
                    value: std::mem::take(&mut f.value),
                    protected: f.protected,
                    remove: f.remove,
                })
                .collect(),
            _ => Vec::new(),
        };
        if edits.iter().any(|edit| edit.remove) {
            return Err(Status::InvalidArgument);
        }
        let mut batch = Vec::new();
        if let MutationInput::Batch { operations } = &input {
            if operations.is_empty() || operations.len() > 100 {
                return Err(Status::InvalidArgument);
            }
            let mut seen = std::collections::BTreeSet::new();
            for operation in operations {
                let mutation = match operation {
                    MutationInput::TrashEntry { id } => {
                        if !seen.insert(id) {
                            return Err(Status::InvalidArgument);
                        }
                        vault_domain::VaultMutation::TrashEntry { id }
                    }
                    MutationInput::RestoreEntry { id } => {
                        if !seen.insert(id) {
                            return Err(Status::InvalidArgument);
                        }
                        vault_domain::VaultMutation::RestoreEntry { id }
                    }
                    MutationInput::DeleteEntry { id } => {
                        if !seen.insert(id) {
                            return Err(Status::InvalidArgument);
                        }
                        vault_domain::VaultMutation::DeleteEntry { id }
                    }
                    MutationInput::TrashGroup { id } => {
                        if !seen.insert(id) {
                            return Err(Status::InvalidArgument);
                        }
                        vault_domain::VaultMutation::TrashGroup { id }
                    }
                    MutationInput::RestoreGroup { id } => {
                        if !seen.insert(id) {
                            return Err(Status::InvalidArgument);
                        }
                        vault_domain::VaultMutation::RestoreGroup { id }
                    }
                    MutationInput::DeleteGroup { id } => {
                        if !seen.insert(id) {
                            return Err(Status::InvalidArgument);
                        }
                        vault_domain::VaultMutation::DeleteGroup { id }
                    }
                    MutationInput::MoveEntry { id, group } => {
                        if !seen.insert(id) {
                            return Err(Status::InvalidArgument);
                        }
                        vault_domain::VaultMutation::MoveEntry { id, group }
                    }
                    MutationInput::CopyEntry { id } => {
                        if !seen.insert(id) {
                            return Err(Status::InvalidArgument);
                        }
                        vault_domain::VaultMutation::CopyEntry { id }
                    }
                    MutationInput::MoveGroup { id, parent } => {
                        if !seen.insert(id) {
                            return Err(Status::InvalidArgument);
                        }
                        vault_domain::VaultMutation::MoveGroup { id, parent }
                    }
                    MutationInput::AddTags { id, tags } => {
                        if !seen.insert(id) {
                            return Err(Status::InvalidArgument);
                        }
                        vault_domain::VaultMutation::AddTags { id, tags }
                    }
                    MutationInput::RemoveTags { id, tags } => {
                        if !seen.insert(id) {
                            return Err(Status::InvalidArgument);
                        }
                        vault_domain::VaultMutation::RemoveTags { id, tags }
                    }
                    _ => return Err(Status::InvalidArgument),
                };
                batch.push(mutation);
            }
        }
        let mutation = match &input {
            MutationInput::EditMetadata {
                name,
                history_max_items,
                history_max_size,
                recycle_bin_enabled,
                confirm_history_pruning,
                revision,
            } => vault_domain::VaultMutation::EditMetadata {
                edit: vault_domain::VaultMetadataEdit {
                    name: name.as_deref(),
                    history_max_items: *history_max_items,
                    history_max_size: *history_max_size,
                    recycle_bin_enabled: *recycle_bin_enabled,
                    confirm_history_pruning: *confirm_history_pruning,
                },
                revision: *revision,
            },
            MutationInput::AddTags { id, tags } => {
                vault_domain::VaultMutation::AddTags { id, tags }
            }
            MutationInput::RemoveTags { id, tags } => {
                vault_domain::VaultMutation::RemoveTags { id, tags }
            }
            MutationInput::Batch { .. } => {
                vault_domain::VaultMutation::Batch { operations: &batch }
            }
            MutationInput::RemoveField { id, name, revision } => {
                vault_domain::VaultMutation::RemoveField {
                    id,
                    name,
                    revision: *revision,
                }
            }
            MutationInput::RemoveAttachment { id, name, revision } => {
                vault_domain::VaultMutation::RemoveAttachment {
                    id,
                    name,
                    revision: *revision,
                }
            }
            MutationInput::RestoreHistory {
                id,
                index,
                revision,
            } => vault_domain::VaultMutation::RestoreHistory {
                id,
                index: *index,
                revision: *revision,
            },
            MutationInput::TrashEntry { id } => vault_domain::VaultMutation::TrashEntry { id },
            MutationInput::TrashGroup { id } => vault_domain::VaultMutation::TrashGroup { id },
            MutationInput::RestoreEntry { id } => vault_domain::VaultMutation::RestoreEntry { id },
            MutationInput::RestoreGroup { id } => vault_domain::VaultMutation::RestoreGroup { id },
            MutationInput::DeleteEntry { id } => vault_domain::VaultMutation::DeleteEntry { id },
            MutationInput::DeleteGroup { id } => vault_domain::VaultMutation::DeleteGroup { id },
            MutationInput::EmptyRecycleBin => vault_domain::VaultMutation::EmptyRecycleBin,
            MutationInput::MoveEntry { id, group } => {
                vault_domain::VaultMutation::MoveEntry { id, group }
            }
            MutationInput::CopyEntry { .. } => return Err(Status::InvalidArgument),
            MutationInput::MoveGroup { id, parent } => {
                vault_domain::VaultMutation::MoveGroup { id, parent }
            }
            MutationInput::CreateGroup { parent, name } => {
                vault_domain::VaultMutation::CreateGroup {
                    parent: parent.as_deref(),
                    name,
                }
            }
            MutationInput::RenameGroup { id, name, tags } => {
                vault_domain::VaultMutation::RenameGroup {
                    id,
                    name,
                    tags: tags.as_deref(),
                }
            }
            MutationInput::CreateEntry { group, tags, .. } => {
                vault_domain::VaultMutation::CreateEntry {
                    group: group.as_deref(),
                    fields: &edits,
                    tags,
                    attachments: &[],
                }
            }
        };
        unsafe { mutate_command(&c, recovery, mutation) }
    })
}
unsafe fn mutate_command(
    c: &Context,
    recovery: KlLocalScope,
    mutation: vault_domain::VaultMutation<'_>,
) -> Result<(), Status> {
    unsafe { mutate_scoped(c, recovery, mutation, None) }.map(|_| ())
}
unsafe fn mutate_scoped(
    c: &Context,
    recovery: KlLocalScope,
    mutation: vault_domain::VaultMutation<'_>,
    expected_revision: Option<u64>,
) -> Result<SaveStatus, Status> {
    let (fd, fence) = unsafe { scope(recovery)? };
    let store = c.recovery.bind(fd, &fence).map_err(storage)?;
    let tracked = Tracked {
        inner: &store,
        error: AtomicU32::new(0),
    };
    let plan = match expected_revision {
        Some(revision) => c
            .host
            .mutate_recoverable_revision(c.token, c.binding, mutation, c.id, &tracked, revision),
        None => c
            .host
            .mutate_recoverable(c.token, c.binding, mutation, c.id, &tracked),
    }
    .map_err(|error| {
        let io = tracked.error.load(Ordering::Relaxed);
        if io == 0 {
            fence.error(error.into())
        } else if io == 9 {
            Status::ResourceLimit
        } else if io == 10 {
            Status::Conflict
        } else {
            fence.error(Status::RecoveryRequired)
        }
    })?;
    c.host
        .save_cancel_prepared_status(plan.ticket)
        .map_err(Status::from)
}

struct Tracked<'a> {
    inner: &'a dyn RecoveryStore,
    error: AtomicU32,
}
impl RecoveryStore for Tracked<'_> {
    fn persist(
        &self,
        draft: RecoveryDraft<'_>,
        publication: &RecoveryPublication<'_>,
    ) -> Result<(), StorageError> {
        self.inner.persist(draft, publication).inspect_err(|e| {
            self.error.store(storage(*e) as u32, Ordering::Relaxed);
        })
    }
}
/// # Safety
/// JSON is a bounded array of {name,value,protected:null|bool}; no output values.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_edit(
    host_handle: u64,
    handle: u64,
    recovery: KlLocalScope,
    entry: *const u8,
    entry_len: usize,
    json: *const u8,
    json_len: usize,
) -> u32 {
    guard(|| unsafe {
        edit_staged(
            host_handle,
            handle,
            recovery,
            entry,
            entry_len,
            None,
            None,
            json,
            json_len,
            &[],
        )
    })
}

/// Field edits plus an optional destination group staged as one revision.
/// A NULL or zero-length group keeps the current parent.
///
/// # Safety
/// Same bounded input/output contract as kl_local_edit; group<=256 bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_edit_in_group(
    host_handle: u64,
    handle: u64,
    recovery: KlLocalScope,
    entry: *const u8,
    entry_len: usize,
    group: *const u8,
    group_len: usize,
    json: *const u8,
    json_len: usize,
) -> u32 {
    guard(|| unsafe {
        edit_staged(
            host_handle,
            handle,
            recovery,
            entry,
            entry_len,
            (group_len > 0).then_some((group, group_len)),
            None,
            json,
            json_len,
            &[],
        )
    })
}

#[allow(clippy::too_many_arguments)]
/// Field edits, optional destination group and replacement tags staged as one
/// revision. A NULL/0 group keeps the current parent.
///
/// # Safety
/// Same bounded input/output contract as kl_local_edit; tags JSON is an array of
/// unique strings, each <=128 bytes and total <=2048 bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_edit_with_tags(
    host_handle: u64,
    handle: u64,
    recovery: KlLocalScope,
    entry: *const u8,
    entry_len: usize,
    group: *const u8,
    group_len: usize,
    tags_json: *const u8,
    tags_json_len: usize,
    fields_json: *const u8,
    fields_json_len: usize,
) -> u32 {
    guard(|| unsafe {
        let tags: Vec<String> = if tags_json_len == 0 {
            return Err(Status::InvalidArgument);
        } else {
            serde_json::from_slice(bytes(tags_json, tags_json_len, 4096)?)
                .map_err(|_| Status::InvalidArgument)?
        };
        if tags.len() > 64 {
            return Err(Status::ResourceLimit);
        }
        edit_staged(
            host_handle,
            handle,
            recovery,
            entry,
            entry_len,
            (group_len > 0).then_some((group, group_len)),
            Some(&tags),
            fields_json,
            fields_json_len,
            &[],
        )
    })
}

/// Edit fields/group/tags and remove named attachments in one cloned staged
/// edit. `removals` is a bounded JSON array of existing attachment names.
///
/// # Safety
/// Same bounded inputs as kl_local_edit_with_tags; removals ≤1024 names.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_edit_with_removals(
    host_handle: u64,
    handle: u64,
    recovery: KlLocalScope,
    entry: *const u8,
    entry_len: usize,
    group: *const u8,
    group_len: usize,
    tags_json: *const u8,
    tags_json_len: usize,
    removals_json: *const u8,
    removals_json_len: usize,
    fields_json: *const u8,
    fields_json_len: usize,
) -> u32 {
    guard(|| unsafe {
        let tags: Vec<String> = if tags_json_len == 0 {
            Vec::new()
        } else {
            serde_json::from_slice(bytes(tags_json, tags_json_len, 4096)?)
                .map_err(|_| Status::InvalidArgument)?
        };
        if tags.len() > 64 {
            return Err(Status::ResourceLimit);
        }
        let removals: Vec<String> = if removals_json_len == 0 {
            return Err(Status::InvalidArgument);
        } else {
            serde_json::from_slice(bytes(removals_json, removals_json_len, 64 * 1024)?)
                .map_err(|_| Status::InvalidArgument)?
        };
        if removals.is_empty() || removals.len() > 1024 {
            return Err(Status::ResourceLimit);
        }
        let removals: Vec<&str> = removals.iter().map(String::as_str).collect();
        edit_staged(
            host_handle,
            handle,
            recovery,
            entry,
            entry_len,
            (group_len > 0).then_some((group, group_len)),
            (!tags.is_empty()).then_some(tags.as_slice()),
            fields_json,
            fields_json_len,
            &removals,
        )
    })
}

#[allow(clippy::too_many_arguments)]
unsafe fn edit_staged(
    host_handle: u64,
    handle: u64,
    recovery: KlLocalScope,
    entry: *const u8,
    entry_len: usize,
    group: Option<(*const u8, usize)>,
    tags: Option<&[String]>,
    json: *const u8,
    json_len: usize,
    removals: &[&str],
) -> Result<(), Status> {
    let c = context(host_handle, handle)?;
    let entry = unsafe { text(entry, entry_len, 256)? };
    let group = match group {
        Some((group, len)) => Some(unsafe { text(group, len, 256)? }),
        None => None,
    };
    let input = unsafe { bytes(json, json_len, 5 * 1024 * 1024)? };
    let FieldList(mut fields) =
        serde_json::from_slice(input).map_err(|_| Status::InvalidArgument)?;
    if (fields.is_empty() && tags.is_none()) || fields.len() > 256 {
        return Err(Status::ResourceLimit);
    }
    let edits: Vec<_> = fields
        .iter_mut()
        .map(|f| vault_domain::FieldEdit {
            name: std::mem::take(&mut f.name),
            value: std::mem::take(&mut f.value),
            protected: f.protected,
            remove: f.remove,
        })
        .collect();
    let (fd, fence) = unsafe { scope(recovery)? };
    let store = c.recovery.bind(fd, &fence).map_err(storage)?;
    let tracked = Tracked {
        inner: &store,
        error: AtomicU32::new(0),
    };
    let plan = c
        .host
        .edit_prepare_recoverable_with_removals(
            c.token, c.binding, entry, &edits, group, tags, removals, c.id, &tracked,
        )
        .map_err(|e| {
            if tracked.error.load(Ordering::Relaxed) != 0 {
                match tracked.error.load(Ordering::Relaxed) {
                    9 => Status::ResourceLimit,
                    10 => Status::Conflict,
                    _ => fence.error(Status::RecoveryRequired),
                }
            } else {
                fence.error(Status::from(e))
            }
        })?;
    c.host
        .save_cancel_prepared(plan.ticket)
        .map_err(Status::from)
}
/// # Safety
/// Both scoped leases stay live for the call; callbacks never reenter registries.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_save(
    host_handle: u64,
    handle: u64,
    vault: KlLocalScope,
    recovery: KlLocalScope,
) -> u32 {
    guard(|| {
        let c = context(host_handle, handle)?;
        save_scoped(&c, vault, recovery, None)
    })
}
// Shared transaction body. Scope ownership remains entirely with the synchronous caller.
fn save_scoped(
    c: &Context,
    vault: KlLocalScope,
    recovery: KlLocalScope,
    expected_revision: Option<u64>,
) -> Result<(), Status> {
    let (fd, mut fence) = unsafe { scope(vault)? };
    let (rfd, rfence) = unsafe { scope(recovery)? };
    let provider = c.file.bind(fd, &fence).map_err(storage)?;
    let observed = provider.read_snapshot(&c.name).map_err(storage)?;
    c.host
        .save_check_base(c.binding, &observed)
        .map_err(Status::from)?;
    let blob = c
        .recovery
        .bind(rfd, &rfence)
        .map_err(storage)?
        .read()
        .map_err(storage)?;
    let plan = match expected_revision {
        Some(revision) => c
            .host
            .save_prepare_recovery_revision(c.token, c.binding, &blob, revision),
        None => c.host.save_prepare_recovery(c.token, c.binding, &blob),
    }
    .map_err(|error| {
        eprintln!("[save-conflict] stage=recovery-plan");
        Status::from(error)
    })?;
    c.host.save_begin(plan.ticket).map_err(Status::from)?;
    drop(provider);
    fence.core = Some((c.host.clone(), plan.ticket));
    let outcome = (|| {
        let p = c.file.bind(fd, &fence)?;
        // Storage versions belong to this provider's exact observation, not
        // to the KDBX bytes. Metadata-only changes can refresh that version
        // while save_check_base above still proves identical encrypted bytes.
        // Fence the commit against that verified observation; the provider
        // still rejects any content/identity/stamp change after the read.
        p.commit(&c.name, plan.encrypted(), Some(observed.version))?;
        p.read_snapshot(&c.name)
    })();
    let result = match outcome {
        Ok(snapshot) => CommitOutcome::Committed(snapshot),
        Err(error) => CommitOutcome::Failed(error),
    };
    let phase = c
        .host
        .save_complete(plan.ticket, result)
        .map_err(|_| Status::CommitUncertain)?
        .phase;
    match phase {
        SavePhase::Clean => Ok(()),
        SavePhase::Uncertain => Err(Status::CommitUncertain),
        SavePhase::Conflict => Err(Status::Conflict),
        _ => Err(fence.error(Status::RecoveryRequired)),
    }
}

struct RestoreOperation {
    host: Arc<CoreHost>,
    ticket: BackupRestoreTicket,
    finished: bool,
}
impl RestoreOperation {
    fn new(c: &Context) -> Result<Self, Status> {
        Ok(Self {
            host: c.host.clone(),
            ticket: c
                .host
                .backup_restore_ticket(c.token, c.binding)
                .map_err(Status::from)?,
            finished: false,
        })
    }
    fn new_expected(c: &Context, revision: u64) -> Result<Self, Status> {
        Ok(Self {
            host: c.host.clone(),
            ticket: c
                .host
                .backup_restore_ticket_at_revision(c.token, c.binding, revision)
                .map_err(Status::from)?,
            finished: false,
        })
    }
    fn complete(mut self, result: Result<(), Status>) -> Result<(), Status> {
        let close = result.is_ok() || matches!(result, Err(Status::CommitUncertain));
        let finished = self.host.backup_restore_finish(self.ticket, close);
        self.finished = true;
        match result {
            Ok(()) => finished.map_err(|_| Status::CommitUncertain),
            Err(error) => Err(error),
        }
    }
}
impl Drop for RestoreOperation {
    fn drop(&mut self) {
        if !self.finished {
            let _ = self.host.backup_restore_finish(self.ticket, false);
        }
    }
}

/// Legacy ABI without a recovery-directory grant. It cannot prove that an
/// existing persisted draft is safe to retire, so refuses without filesystem IO.
/// Native must use kl_local_restore_backup_recovery with all three grants.
///
/// # Safety
/// Existing bounded-input contract is retained; no pointer is dereferenced.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_restore_backup(
    host_handle: u64,
    handle: u64,
    vault: KlLocalScope,
    root: *const u8,
    root_len: usize,
    vault_id: *const u8,
    vault_id_len: usize,
    limit: u32,
    name: *const u8,
    name_len: usize,
    password: *const u8,
    password_len: usize,
) -> u32 {
    // This legacy ABI cannot prove that no persisted recovery draft exists:
    // it has no borrowed recovery directory. Keep the symbol, fail closed.
    let _ = (
        vault,
        root,
        root_len,
        vault_id,
        vault_id_len,
        name,
        name_len,
        password,
        password_len,
    );
    guard(|| {
        if limit == 0 || limit > 100 {
            return Err(Status::InvalidArgument);
        }
        let c = context(host_handle, handle)?;
        RestoreOperation::new(&c)?.complete(Err(Status::RecoveryRequired))
    })
}

struct RestoreBackupSelection<'a> {
    name: &'a str,
    password: &'a str,
    expected: Option<[u8; 32]>,
}
unsafe fn restore_backup(
    c: &Context,
    ticket: BackupRestoreTicket,
    vault: KlLocalScope,
    recovery: KlLocalScope,
    workspace: &vault_storage::backup::BackupWorkspace<'_>,
    selected: RestoreBackupSelection<'_>,
) -> Result<(), Status> {
    let RestoreBackupSelection {
        name,
        password,
        expected,
    } = selected;
    let backup = workspace.read_snapshot(name).map_err(backup_status)?;
    if expected.is_some_and(|hash| vault_storage::backup::ciphertext_fingerprint(&backup) != hash) {
        return Err(Status::Conflict);
    }
    let verification = c.host.verify_backup_snapshot(
        &KdbxCodec,
        &backup,
        UnlockCredentials {
            password: Some(password),
            keyfile: None,
        },
    );
    // A KDF result (including an authentication error) must not outlive the
    // source/session/authority snapshot that requested it.
    c.host
        .backup_restore_publication(ticket, || ())
        .map_err(Status::from)?;
    verification.map_err(Status::from)?;
    let (fd, mut fence) = unsafe { scope(vault)? };
    fence.restore = Some((c.host.clone(), ticket));
    let provider = c
        .file
        .bind(fd, &fence)
        .map_err(|error| fence.error(storage(error)))?;
    let observed = provider
        .read_snapshot(&c.name)
        .map_err(|error| fence.error(storage(error)))?;
    c.host
        .save_check_base(c.binding, &observed)
        .map_err(Status::from)?;
    let (recovery_fd, mut recovery_fence) = unsafe { scope(recovery)? };
    recovery_fence.restore = Some((c.host.clone(), ticket));
    let store = c
        .recovery
        .bind(recovery_fd, &recovery_fence)
        .map_err(|error| recovery_fence.error(storage(error)))?;
    store
        .recover_transaction()
        .map_err(|error| recovery_fence.error(storage(error)))?;
    let saved_recovery = match store.read() {
        Ok(blob) => {
            if blob.disposition(c.id, &observed.bytes).map_err(storage)?
                != RecoveryDisposition::AlreadySaved
            {
                return Err(Status::RecoveryRequired);
            }
            Some((blob.fingerprint(), blob.candidate()))
        }
        Err(StorageError::NotFound) => None,
        Err(error) => return Err(recovery_fence.error(storage(error))),
    };
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_err(|_| Status::Internal)?
        .as_secs();
    workspace
        .create_restore_snapshot(now, &observed.bytes, name)
        .map_err(|error| match error {
            vault_storage::backup::BackupError::Uncertain => Status::CommitUncertain,
            _ => Status::RecoveryRequired,
        })?;
    if let Some((fingerprint, candidate)) = saved_recovery {
        store
            .retire(fingerprint)
            .map_err(|error| recovery_fence.error(storage(error)))?;
        c.host
            .backup_restore_recovery_retired(ticket, c.id, candidate)
            .map_err(Status::from)?;
    }
    provider
        .commit(&c.name, &backup, Some(observed.version))
        .map_err(|error| fence.error(storage(error)))?;
    workspace
        .complete_restore_rotation(now)
        .map_err(|_| Status::CommitUncertain)?;
    Ok(())
}
/// # Safety
/// out is nonaliasing writable state storage, cleared even on failure.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_state(
    host_handle: u64,
    handle: u64,
    out: *mut KlLocalState,
) -> u32 {
    guard(|| {
        if out.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe {
            out.write(KlLocalState::default());
        }
        let c = context(host_handle, handle)?;
        let state = c.host.save_status(c.binding).map_err(Status::from)?;
        unsafe {
            out.write(state.into());
        }
        Ok(())
    })
}
#[unsafe(no_mangle)]
pub extern "C" fn kl_local_revoke(host: u64, handle: u64, authority: u64) -> u32 {
    guard(|| {
        let c = context(host, handle)?;
        c.host
            .save_revoke_authority(c.binding, authority)
            .map_err(Status::from)?;
        platform_save_port::remove_authority(handle, authority);
        Ok(())
    })
}
#[unsafe(no_mangle)]
pub extern "C" fn kl_local_close(host: u64, handle: u64) -> u32 {
    guard(|| {
        let c = context(host, handle)?;
        CONTEXTS
            .lock()
            .map_err(|_| Status::Internal)?
            .remove(&handle);
        platform_save_port::remove_writer(handle);
        c.host.save_revoke(c.binding).map_err(Status::from)?;
        c.host.save_abandon(c.binding).map_err(Status::from)
    })
}
/// # Safety
/// Live recovery lease and ID32; observed is borrowed encrypted bytes <=32MiB.
/// out: 0 absent,1 unsaved,2 already saved,3 conflicting original. Zero on errors.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_recovery_probe(
    recovery: KlLocalScope,
    id: *const u8,
    observed: *const u8,
    len: usize,
    out: *mut u32,
) -> u32 {
    guard(|| {
        if out.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe {
            out.write(0);
        }
        let info = unsafe { recovery_inspection(recovery, id, observed, len)? };
        unsafe {
            out.write(info.disposition);
        }
        Ok(())
    })
}

#[repr(C)]
#[derive(Default)]
pub struct KlLocalRecoveryInfo {
    pub disposition: u32,
    pub reserved: u32,
    pub fingerprint: [u8; 32],
}
unsafe fn recovery_inspection(
    recovery: KlLocalScope,
    id: *const u8,
    observed: *const u8,
    len: usize,
) -> Result<KlLocalRecoveryInfo, Status> {
    let id = unsafe { identity(id)? };
    let bytes = unsafe { bytes(observed, len, MAX_DATABASE_BYTES)? };
    let (fd, fence) = unsafe { scope(recovery)? };
    let state = RecoveryFileState::new(fd, id, &fence).map_err(storage)?;
    let blob = match state.bind(fd, &fence).map_err(storage)?.read() {
        Ok(blob) => blob,
        Err(StorageError::NotFound) => return Ok(KlLocalRecoveryInfo::default()),
        Err(error) => return Err(storage(error)),
    };
    let disposition = match blob.disposition(id, bytes) {
        Ok(RecoveryDisposition::Unsaved) => 1,
        Ok(RecoveryDisposition::AlreadySaved) => 2,
        Err(StorageError::Conflict) => 3,
        Err(error) => return Err(storage(error)),
    };
    Ok(KlLocalRecoveryInfo {
        disposition,
        reserved: 0,
        fingerprint: blob.fingerprint(),
    })
}

/// # Safety
/// Live private recovery scope, borrowed ID32 and nonaliasing writable output32.
/// Metadata-only exact retirement observation; no original-file IO or disposition
/// inference. Output is zeroed before validation. NotFound means no active draft.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_recovery_observe(
    recovery: KlLocalScope,
    id: *const u8,
    out_fingerprint: *mut u8,
) -> u32 {
    guard(|| {
        if out_fingerprint.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe {
            std::ptr::write_bytes(out_fingerprint, 0, 32);
        }
        let id = unsafe { identity(id)? };
        let (fd, fence) = unsafe { scope(recovery)? };
        let state = RecoveryFileState::new(fd, id, &fence).map_err(storage)?;
        let store = state.bind(fd, &fence).map_err(storage)?;
        store
            .recover_transaction()
            .map_err(|e| fence.error(storage(e)))?;
        let blob = store.read().map_err(|e| fence.error(storage(e)))?;
        fence.check().map_err(|_| Status::StaleEpoch)?;
        unsafe {
            std::ptr::copy_nonoverlapping(blob.fingerprint().as_ptr(), out_fingerprint, 32);
        }
        Ok(())
    })
}

/// # Safety
/// Same scope/ID/observed contract as probe; out is writable, nonaliasing metadata.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_recovery_inspect(
    recovery: KlLocalScope,
    id: *const u8,
    observed: *const u8,
    len: usize,
    out: *mut KlLocalRecoveryInfo,
) -> u32 {
    guard(|| {
        if out.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe {
            out.write(KlLocalRecoveryInfo::default());
        }
        let info = unsafe { recovery_inspection(recovery, id, observed, len)? };
        unsafe {
            out.write(info);
        }
        Ok(())
    })
}

/// # Safety
/// Live private scope and borrowed ID32/fingerprint32. Explicit discard only;
/// caller must revoke its editing session first. Does not touch original vault.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_recovery_retire(
    recovery: KlLocalScope,
    id: *const u8,
    expected: *const u8,
) -> u32 {
    guard(|| {
        let id = unsafe { identity(id)? };
        let expected: [u8; 32] = unsafe { bytes(expected, 32, 32)? }
            .try_into()
            .map_err(|_| Status::InvalidArgument)?;
        let (fd, fence) = unsafe { scope(recovery)? };
        let state = RecoveryFileState::new(fd, id, &fence).map_err(storage)?;
        state
            .bind(fd, &fence)
            .map_err(storage)?
            .retire(expected)
            .map_err(|error| fence.error(storage(error)))
    })
}

/// # Safety
/// Same credential/borrowed scope contract as bind/unlock. All outputs cleared.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_restore(
    host_handle: u64,
    source: u64,
    vault: KlLocalScope,
    recovery: KlLocalScope,
    name: *const u8,
    len: usize,
    id: *const u8,
    p: *const u8,
    pl: usize,
    k: *const u8,
    kl: usize,
    flags: u32,
    token_out: *mut KlSessionToken,
    out: *mut u64,
    authority: *mut u64,
) -> u32 {
    guard(|| {
        unsafe {
            if !token_out.is_null() {
                token_out.write(KlSessionToken::default());
            }
            if !out.is_null() {
                out.write(0);
            }
            if !authority.is_null() {
                authority.write(0);
            }
        }
        if token_out.is_null() || out.is_null() || authority.is_null() {
            return Err(Status::InvalidArgument);
        }
        let creds = unsafe { credentials(p, pl, k, kl, flags)? };
        let name = unsafe { text(name, len, 255)? }.to_owned();
        let id = unsafe { identity(id)? };
        let host = host(host_handle)?;
        let (fd, fence) = unsafe { scope(vault)? };
        let (rfd, rfence) = unsafe { scope(recovery)? };
        let file = AuthorizedFileState::new(fd, &name, &fence).map_err(storage)?;
        let observed = file
            .bind(fd, &fence)
            .map_err(storage)?
            .read_snapshot(&name)
            .map_err(storage)?;
        let recovery = RecoveryFileState::new(rfd, id, &rfence).map_err(storage)?;
        let blob = recovery
            .bind(rfd, &rfence)
            .map_err(storage)?
            .read()
            .map_err(storage)?;
        let (token, binding) = host
            .unlock_recovery_source(
                &vault_kdbx::EditableKdbxCodec,
                source,
                id,
                &blob,
                &observed,
                creds,
            )
            .map_err(Status::from)?;
        match register(Context {
            host_handle,
            host: host.clone(),
            token,
            binding,
            file,
            recovery,
            id,
            name,
        }) {
            Ok((handle, cookie)) => unsafe {
                token_out.write(KlSessionToken {
                    handle: token.handle,
                    epoch: token.epoch,
                });
                out.write(handle);
                authority.write(cookie);
            },
            Err(error) => {
                let _ = host.close_token(token);
                let _ = host.save_revoke(binding);
                let _ = host.save_abandon(binding);
                return Err(error);
            }
        }
        Ok(())
    })
}
/// # Safety
/// Explicit IO recovery under a fresh scoped grant. Never uses an old save fence.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_reconcile(
    host_handle: u64,
    handle: u64,
    vault: KlLocalScope,
) -> u32 {
    guard(|| {
        let c = context(host_handle, handle)?;
        unsafe { reconcile_context(&c, vault, None) }?;
        Ok(())
    })
}
unsafe fn reconcile_context(
    c: &Context,
    vault: KlLocalScope,
    witness: Option<vault_application::editing_authorization::EditingAuthorizationWitness>,
) -> Result<Option<vault_application::editing_authorization::EditingReconciliation>, Status> {
    let (fd, fence) = unsafe { scope(vault)? };
    let provider = c.file.bind(fd, &fence).map_err(storage)?;
    provider.recover(&c.name).map_err(storage)?;
    let observed = provider.read_snapshot(&c.name).map_err(storage)?;
    let status = c.host.save_status(c.binding).map_err(Status::from)?;
    if let Some(attempt) = status.attempt {
        if let Some(w) = witness {
            return c
                .host
                .reconcile_editing_authorization(w, c.binding, attempt, &observed)
                .map(Some)
                .map_err(Status::from);
        }
        c.host
            .save_reconcile(c.binding, attempt, &observed)
            .map_err(Status::from)?;
    } else {
        c.host
            .save_check_base(c.binding, &observed)
            .map_err(Status::from)?;
    }
    if let Some(w) = witness {
        c.host
            .check_editing_authorization(w)
            .map_err(Status::from)?;
        return Ok(Some(
            vault_application::editing_authorization::EditingReconciliation {
                witness: w,
                status: c.host.save_status(c.binding).map_err(Status::from)?,
            },
        ));
    }
    Ok(None)
}
/// # Safety
/// Fresh Native grant must cover the same directory; preserves all dirty state.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_reauthorize(
    host_handle: u64,
    handle: u64,
    vault: KlLocalScope,
    authority: *mut u64,
) -> u32 {
    guard(|| {
        if authority.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe {
            authority.write(0);
        }
        let c = context(host_handle, handle)?;
        let (cookie, _) = unsafe { reauthorize_context(&c, handle, vault, None) }?;
        unsafe {
            authority.write(cookie);
        }
        Ok(())
    })
}
unsafe fn reauthorize_context(
    c: &Context,
    writer: u64,
    vault: KlLocalScope,
    witness: Option<vault_application::editing_authorization::EditingAuthorizationWitness>,
) -> Result<
    (
        u64,
        Option<vault_application::editing_authorization::EditingReconciliation>,
    ),
    Status,
> {
    let (fd, fence) = unsafe { scope(vault)? };
    let observed = c
        .file
        .bind(fd, &fence)
        .map_err(storage)?
        .read_snapshot(&c.name)
        .map_err(storage)?;
    let previous_authority = c
        .host
        .save_status(c.binding)
        .map_err(Status::from)?
        .authority;
    let receipt = if let Some(w) = witness {
        Some(
            c.host
                .reauthorize_editing_authorization(w, c.binding, c.token, &observed)
                .map_err(Status::from)?,
        )
    } else {
        c.host
            .save_reauthorize(c.binding, c.token, &observed)
            .map_err(Status::from)?;
        None
    };
    platform_save_port::remove_authority(writer, previous_authority);
    let cookie = if let Some(receipt) = &receipt {
        receipt.status.authority
    } else {
        c.host
            .save_status(c.binding)
            .map_err(Status::from)?
            .authority
    };
    Ok((cookie, receipt))
}
/// # Safety
/// Recover original sidecars before a new context/source is opened. Explicit user
/// recovery only; fresh scope, exact basename, and no inference of save success.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_file_recover(
    vault: KlLocalScope,
    name: *const u8,
    len: usize,
) -> u32 {
    guard(|| {
        let name = unsafe { text(name, len, 255)? };
        let (fd, fence) = unsafe { scope(vault)? };
        let file = AuthorizedFileState::new(fd, name, &fence).map_err(storage)?;
        file.bind(fd, &fence)
            .map_err(storage)?
            .recover(name)
            .map_err(storage)?;
        Ok(())
    })
}
/// # Safety
/// Explicit recovery of the encrypted draft's IO journal, never the original.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_draft_recover(recovery: KlLocalScope, id: *const u8) -> u32 {
    guard(|| {
        let id = unsafe { identity(id)? };
        let (fd, fence) = unsafe { scope(recovery)? };
        let state = RecoveryFileState::new(fd, id, &fence).map_err(storage)?;
        state
            .bind(fd, &fence)
            .map_err(storage)?
            .recover_transaction()
            .map_err(storage)?;
        Ok(())
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    fn invalid() -> KlLocalScope {
        KlLocalScope {
            descriptor: -1,
            reserved: 0,
            callbacks: KlLocalCallbacks {
                context: std::ptr::null_mut(),
                check: None,
                publish: None,
                io_denied: None,
            },
        }
    }
    #[test]
    fn local_abi_zeroes_individual_outputs_and_refuses_invalid_scopes_credentials() {
        let _gate = ABI_TEST_GATE.lock().unwrap_or_else(|p| p.into_inner());
        unsafe {
            let mut output = 99;
            assert_eq!(
                kl_local_bind(
                    0,
                    KlSessionToken::default(),
                    invalid(),
                    invalid(),
                    std::ptr::null(),
                    0,
                    std::ptr::null(),
                    &mut output,
                    std::ptr::null_mut()
                ),
                1
            );
            assert_eq!(output, 0);
            let mut token = KlSessionToken {
                handle: 99,
                epoch: 99,
            };
            output = 99;
            assert_eq!(
                kl_local_restore(
                    0,
                    0,
                    invalid(),
                    invalid(),
                    std::ptr::null(),
                    0,
                    std::ptr::null(),
                    std::ptr::null(),
                    0,
                    std::ptr::null(),
                    0,
                    0,
                    &mut token,
                    &mut output,
                    std::ptr::null_mut()
                ),
                1
            );
            assert_eq!((token.handle, token.epoch, output), (0, 0, 0));
            let mut disposition = 99;
            assert_eq!(
                kl_local_recovery_probe(
                    invalid(),
                    std::ptr::null(),
                    std::ptr::null(),
                    0,
                    &mut disposition
                ),
                1
            );
            assert_eq!(disposition, 0);
            let mut info = KlLocalRecoveryInfo {
                disposition: 99,
                reserved: 99,
                fingerprint: [99; 32],
            };
            assert_eq!(
                kl_local_recovery_inspect(
                    invalid(),
                    std::ptr::null(),
                    std::ptr::null(),
                    0,
                    &mut info
                ),
                1
            );
            assert_eq!(
                (info.disposition, info.reserved, info.fingerprint),
                (0, 0, [0; 32])
            );
            let mut fingerprint = [99; 32];
            assert_eq!(
                kl_local_recovery_observe(invalid(), std::ptr::null(), fingerprint.as_mut_ptr()),
                1
            );
            assert_eq!(fingerprint, [0; 32]);
            assert_eq!(
                kl_local_recovery_observe(invalid(), std::ptr::null(), std::ptr::null_mut()),
                1
            );
            assert_eq!(
                kl_local_recovery_retire(invalid(), std::ptr::null(), std::ptr::null()),
                1
            );
            let mut host = 0;
            assert_eq!(kl_host_create(&mut host), 0);
            let mut state = KlLocalState {
                phase: 99,
                reserved: 99,
                revision: 99,
                saved_revision: 99,
                authority: 99,
            };
            assert_eq!(kl_local_state(host, 999, &mut state), 2);
            assert_eq!((state.phase, state.revision, state.authority), (0, 0, 0));
            token = KlSessionToken {
                handle: 99,
                epoch: 99,
            };
            assert_eq!(
                kl_local_source_unlock(
                    host,
                    0,
                    std::ptr::null(),
                    0,
                    std::ptr::null(),
                    0,
                    0,
                    &mut token
                ),
                1
            );
            assert_eq!((token.handle, token.epoch), (0, 0));
            assert!(scope(invalid()).is_err());
            assert_eq!(kl_host_destroy(host), 0);
        }
        assert_eq!(storage(StorageError::CommitUncertain) as u32, 15);
        assert_eq!(storage(StorageError::RecoveryRequired) as u32, 14);
        assert_eq!(storage(StorageError::Unavailable) as u32, 13);
    }
    #[test]
    fn metadata_json_requires_revision_and_preserves_signed_limits() {
        let input = r#"{"kind":"edit_metadata","revision":7,"history_max_size":9007199254740993,"history_max_items":-1,"confirm_history_pruning":true}"#;
        let MutationInput::EditMetadata {
            revision,
            history_max_items,
            history_max_size,
            recycle_bin_enabled,
            confirm_history_pruning,
            name,
        } = serde_json::from_str(input).unwrap()
        else {
            panic!("metadata input expected")
        };
        assert_eq!(revision, 7);
        assert_eq!(history_max_items, Some(-1));
        assert_eq!(history_max_size, Some(9_007_199_254_740_993));
        assert!(confirm_history_pruning);
        assert!(name.is_none());
        assert!(recycle_bin_enabled.is_none());
        for enabled in [true, false] {
            let input = format!(
                r#"{{"kind":"edit_metadata","revision":7,"recycle_bin_enabled":{enabled}}}"#
            );
            let MutationInput::EditMetadata {
                recycle_bin_enabled,
                ..
            } = serde_json::from_str(&input).unwrap()
            else {
                panic!("metadata expected")
            };
            assert_eq!(recycle_bin_enabled, Some(enabled));
        }
        for invalid in [
            r#"{"kind":"edit_metadata","name":"synthetic"}"#,
            r#"{"kind":"edit_metadata","revision":0,"history_max_size":1.5}"#,
            r#"{"kind":"edit_metadata","revision":0,"history_max_size":9223372036854775808}"#,
            r#"{"kind":"edit_metadata","revision":0,"future":true}"#,
            r#"{"kind":"edit_metadata","revision":0,"recycle_bin_enabled":1}"#,
            r#"{"kind":"edit_metadata","revision":0,"recycle_bin_enabled":"false"}"#,
        ] {
            assert!(serde_json::from_str::<MutationInput>(invalid).is_err());
        }
    }

    #[test]
    fn field_decoder_bounds_count_and_rejects_unknown_properties() {
        let field = r#"{"name":"Title","value":"synthetic","protected":null}"#;
        let input = format!("[{}]", vec![field; 256].join(","));
        let FieldList(fields) = serde_json::from_str(&input).unwrap();
        assert_eq!(fields.len(), 256);
        let input = format!("[{}]", vec![field; 257].join(","));
        assert!(serde_json::from_str::<FieldList>(&input).is_err());
        assert!(
            serde_json::from_str::<FieldList>(
                r#"[{"name":"Title","value":"synthetic","future":true}]"#
            )
            .is_err()
        );
        assert!(serde_json::from_str::<FieldList>(r#"[{"name":"Title"}]"#).is_err());
    }
}
