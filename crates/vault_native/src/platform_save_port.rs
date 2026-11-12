//! Owned synchronous platform capability, not a save command or business policy.
use super::*;
use std::sync::atomic::AtomicUsize;
#[path = "local/structural_history.rs"]
mod structural_history;
#[path = "local/typed_mutations.rs"]
mod typed_mutations;
pub(crate) use structural_history::{
    execute_structural_history_typed, query_structural_history_typed,
};
pub(crate) use typed_mutations::{
    empty_recycle_bin_typed, mutate_entries_typed, mutate_entry_content_typed, mutate_group_typed,
    mutate_metadata_typed,
};

#[path = "local/master_password.rs"]
mod master_password;
pub(crate) use master_password::{change_master_password_typed, query_save_state_typed};

#[path = "local/attachment_staging.rs"]
mod attachment_staging;
#[path = "local/entry_workspace.rs"]
mod entry_workspace;
pub(crate) use attachment_staging::discard as discard_staged_attachments_typed;
pub(crate) use entry_workspace::commit_entry_workspace_typed;
pub(crate) fn attachment_lifecycle<T>(action: impl FnOnce() -> T) -> T {
    attachment_staging::lifecycle(action)
}
pub(crate) fn clear_staged_host(host: Option<u64>) {
    attachment_staging::clear_host(host);
}
pub(crate) fn clear_staged_session(host: u64, session: u64) {
    attachment_staging::clear_session(host, session);
}
type ScopeAction =
    unsafe extern "C" fn(*mut c_void, KlLocalScope, KlLocalScope, KlLocalScope) -> u32;
#[repr(C)]
#[derive(Clone, Copy)]
pub struct KlSaveScopePort {
    pub(super) abi_version: u32,
    pub(super) reserved: u32,
    pub(super) context: *mut c_void,
    pub(super) retain: Option<unsafe extern "C" fn(*mut c_void)>,
    pub(super) release: Option<unsafe extern "C" fn(*mut c_void)>,
    pub(super) with_scopes:
        Option<unsafe extern "C" fn(*mut c_void, u32, ScopeAction, *mut c_void) -> u32>,
}
struct OwnedPort(KlSaveScopePort);
// The platform contract requires a thread-safe owned provider; individual leases
// are borrowed only on the thread executing with_scopes.
unsafe impl Send for OwnedPort {}
unsafe impl Sync for OwnedPort {}
impl Drop for OwnedPort {
    fn drop(&mut self) {
        unsafe { self.0.release.expect("validated release")(self.0.context) }
    }
}
struct Registration {
    host: u64,
    writer: u64,
    token: KlSessionToken,
    authority: u64,
    id: u64,
    active: Mutex<bool>,
    port: OwnedPort,
}
static PORTS: Mutex<BTreeMap<u64, Arc<Registration>>> = Mutex::new(BTreeMap::new());
#[cfg(test)]
thread_local! {
    // Deterministic transaction-gap injection, absent from every product build.
    static BEFORE_PREPARE: std::cell::RefCell<Option<Box<dyn FnOnce()>>> = const { std::cell::RefCell::new(None) };
}

fn withdraw(registration: &Registration) {
    *registration
        .active
        .lock()
        .unwrap_or_else(|p| p.into_inner()) = false;
    attachment_staging::lifecycle(|| {
        attachment_staging::clear_registration(registration.writer, registration.id)
    });
}
pub(super) fn remove_writer(writer: u64) {
    let removed = PORTS
        .lock()
        .unwrap_or_else(|p| p.into_inner())
        .remove(&writer);
    if let Some(port) = removed {
        withdraw(&port);
    }
}
pub(super) fn remove_authority(writer: u64, authority: u64) {
    let removed = {
        let mut ports = PORTS.lock().unwrap_or_else(|p| p.into_inner());
        if ports.get(&writer).is_some_and(|r| r.authority == authority) {
            ports.remove(&writer)
        } else {
            None
        }
    };
    if let Some(port) = removed {
        withdraw(&port);
    }
}
pub(super) fn drain(host: Option<u64>) {
    let removed = {
        let mut ports = PORTS.lock().unwrap_or_else(|p| p.into_inner());
        let keys: Vec<_> = ports
            .iter()
            .filter(|(_, p)| host.is_none_or(|h| h == p.host))
            .map(|(k, _)| *k)
            .collect();
        keys.into_iter()
            .filter_map(|k| ports.remove(&k))
            .collect::<Vec<_>>()
    };
    for registration in removed {
        withdraw(&registration);
    }
}
fn validate(r: &Registration) -> Result<Arc<Context>, Status> {
    if !*r.active.lock().map_err(|_| Status::Internal)? {
        return Err(Status::StaleEpoch);
    }
    let c = context(r.host, r.writer)?;
    if c.token.handle != r.token.handle || c.token.epoch != r.token.epoch {
        return Err(Status::StaleEpoch);
    }
    let current_host = host(r.host)?;
    if !Arc::ptr_eq(&current_host, &c.host) {
        return Err(Status::InvalidHandle);
    }
    c.host.session_revision(c.token).map_err(Status::from)?;
    let status = c.host.save_status(c.binding).map_err(Status::from)?;
    if status.authority != r.authority || status.phase == SavePhase::ReopenRequired {
        return Err(Status::StaleEpoch);
    }
    Ok(c)
}
fn status(raw: u32) -> Result<(), Status> {
    match raw {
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
struct ScopedGuard<'a> {
    original: KlLocalScope,
    registration: &'a Registration,
}
unsafe extern "C" fn lease_check(raw: *mut c_void) -> u32 {
    guard(|| {
        let lease = unsafe { &*(raw.cast::<ScopedGuard<'_>>()) };
        let active = lease
            .registration
            .active
            .lock()
            .map_err(|_| Status::Internal)?;
        if !*active {
            return Err(Status::StaleEpoch);
        }
        status(unsafe {
            lease
                .original
                .callbacks
                .check
                .ok_or(Status::InvalidArgument)?(lease.original.callbacks.context)
        })
    })
}
unsafe extern "C" fn lease_publish(raw: *mut c_void, action: Action, context: *mut c_void) -> u32 {
    guard(|| {
        let lease = unsafe { &*(raw.cast::<ScopedGuard<'_>>()) };
        // Independent lifecycle gate, never the registry lock. Core publication
        // already holds the save ticket gate before entering this narrow gate.
        let active = lease
            .registration
            .active
            .lock()
            .map_err(|_| Status::Internal)?;
        if !*active {
            return Err(Status::StaleEpoch);
        }
        status(unsafe {
            lease
                .original
                .callbacks
                .publish
                .ok_or(Status::InvalidArgument)?(
                lease.original.callbacks.context, action, context
            )
        })
    })
}
unsafe extern "C" fn lease_denied(raw: *mut c_void) {
    let lease = unsafe { &*(raw.cast::<ScopedGuard<'_>>()) };
    if let Some(callback) = lease.original.callbacks.io_denied {
        unsafe { callback(lease.original.callbacks.context) }
    }
}
impl ScopedGuard<'_> {
    fn scope(&mut self) -> KlLocalScope {
        KlLocalScope {
            descriptor: self.original.descriptor,
            selected_file: self.original.selected_file,
            reserved: self.original.reserved,
            callbacks: KlLocalCallbacks {
                context: (self as *mut Self).cast(),
                check: Some(lease_check),
                publish: Some(lease_publish),
                io_denied: Some(lease_denied),
            },
        }
    }
}
struct Invocation<'a, F> {
    registration: &'a Registration,
    thread: std::thread::ThreadId,
    may_commit: bool,
    count: AtomicUsize,
    action: Mutex<Option<F>>,
    result: Mutex<Option<Result<(), Status>>>,
}
unsafe extern "C" fn invoke_action<F>(
    raw: *mut c_void,
    vault: KlLocalScope,
    recovery: KlLocalScope,
    backup: KlLocalScope,
) -> u32
where
    F: FnOnce(KlLocalScope, KlLocalScope, KlLocalScope) -> Result<(), Status> + Send,
{
    let pending = unsafe { &*(raw.cast::<Invocation<'_, F>>()) };
    guard(|| {
        if pending.count.fetch_add(1, Ordering::SeqCst) != 0 {
            return Err(Status::InvalidArgument);
        }
        if pending.thread != std::thread::current().id() {
            return Err(Status::InvalidArgument);
        }
        validate(pending.registration)?;
        let action = pending
            .action
            .lock()
            .map_err(|_| Status::Internal)?
            .take()
            .ok_or(Status::InvalidArgument)?;
        let mut v = ScopedGuard {
            original: vault,
            registration: pending.registration,
        };
        let mut r = ScopedGuard {
            original: recovery,
            registration: pending.registration,
        };
        // Conservatively retain a witness before an action can publish. A panic
        // must not erase a possibly committed transaction into a retryable error.
        *pending.result.lock().map_err(|_| Status::Internal)? = Some(Err(if pending.may_commit {
            Status::CommitUncertain
        } else {
            Status::Internal
        }));
        let mut b = ScopedGuard {
            original: backup,
            registration: pending.registration,
        };
        let result = action(v.scope(), r.scope(), b.scope());
        *pending.result.lock().map_err(|_| Status::Internal)? = Some(result);
        result
    })
}
// `may_commit` must be false for capability-only preflight and true for any
// transaction action. The platform's outer error never decides commit outcome.
fn invoke<F>(
    registration: &Registration,
    requested_scopes: u32,
    may_commit: bool,
    action: F,
) -> Result<(), Status>
where
    F: FnOnce(KlLocalScope, KlLocalScope, KlLocalScope) -> Result<(), Status> + Send,
{
    validate(registration)?;
    let pending = Invocation {
        registration,
        thread: std::thread::current().id(),
        may_commit,
        count: AtomicUsize::new(0),
        action: Mutex::new(Some(action)),
        result: Mutex::new(None),
    };
    let outer = unsafe {
        registration.port.0.with_scopes.expect("validated provider")(
            registration.port.0.context,
            requested_scopes,
            invoke_action::<F>,
            (&pending as *const Invocation<'_, F>).cast_mut().cast(),
        )
    };
    let result = pending.result.lock().map_err(|_| Status::Internal)?.take();
    finish(
        result,
        status(outer),
        pending.count.load(Ordering::SeqCst),
        validate(registration).map(|_| ()),
        may_commit,
    )
}
fn finish(
    body: Option<Result<(), Status>>,
    outer: Result<(), Status>,
    count: usize,
    live: Result<(), Status>,
    may_commit: bool,
) -> Result<(), Status> {
    if body == Some(Err(Status::CommitUncertain)) {
        return Err(Status::CommitUncertain);
    }
    if may_commit && body == Some(Ok(())) && (outer.is_err() || count != 1 || live.is_err()) {
        return Err(Status::CommitUncertain);
    }
    match body {
        Some(Err(error)) => Err(error),
        Some(Ok(())) => {
            outer?;
            live?;
            if count == 1 {
                Ok(())
            } else {
                Err(Status::InvalidArgument)
            }
        }
        None => {
            outer?;
            Err(Status::InvalidArgument)
        }
    }
}

fn requested_scopes(policy: &crate::api::BridgeSafeSavePolicy) -> Result<u32, Status> {
    if !(1..=100).contains(&policy.retention_limit) {
        return Err(Status::InvalidArgument);
    }
    Ok(if policy.automatic_enabled { 7 } else { 3 })
}
fn exact_registration(
    request: &crate::api::BridgeSafeSaveRequest,
) -> Result<Arc<Registration>, Status> {
    let ports = PORTS.lock().map_err(|_| Status::Internal)?;
    let r = ports.get(&request.writer).ok_or(Status::InvalidHandle)?;
    if r.host != request.host_handle
        || r.token.handle != request.session_handle
        || r.token.epoch != request.epoch
        || r.id != request.registration
    {
        return Err(Status::StaleEpoch);
    }
    Ok(r.clone())
}
fn read_checked_original(
    context: &Context,
    original: &mut OriginalScope<'_>,
    authority: u64,
    revision: u64,
) -> Result<vault_application::storage::EncryptedSnapshot, Status> {
    original.fence.preliminary = Some((
        context.host.clone(),
        context.token,
        context.binding,
        authority,
        revision,
    ));
    let original = original.read(&context.file, &context.name).map_err(storage)?;
    context
        .host
        .save_check_base(context.binding, &original)
        .map_err(|error| {
            eprintln!("[save-conflict] stage=base-check");
            Status::from(error)
        })?;
    Ok(original)
}

fn backup_vault_id(id: RecoveryId) -> String {
    // Preserve the existing source identity namespace used by stored backups.
    id.bytes()[..8]
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect()
}

/// The backup scope must be borrowed from the active platform invocation.
unsafe fn ensure_scoped_backup(
    backup: KlLocalScope,
    original_fence: &Fence,
    id: RecoveryId,
    retention_limit: usize,
    now: u64,
    kind: vault_application::backup::BackupKind,
    encrypted: &[u8],
) -> Result<(), Status> {
    let (fd, mut fence) = unsafe { scope(backup) }.map_err(|_| Status::BackupFailed)?;
    fence.preliminary = original_fence.preliminary.clone();
    let vault_id = backup_vault_id(id);
    let workspace = vault_storage::backup::BackupWorkspace::bind(
        fd, &fence, &vault_id, retention_limit,
    )
    .map_err(|_| Status::BackupFailed)?;
    workspace
        .ensure_snapshot(now, kind, encrypted)
        .map_err(|_| Status::BackupFailed)?;
    fence.check().map_err(|_| Status::StaleEpoch)
}
pub(crate) fn safe_save_typed(
    request: &crate::api::BridgeSafeSaveRequest,
    policy: &crate::api::BridgeSafeSavePolicy,
    expected_revision: u64,
) -> Result<SaveStatus, Status> {
    let requested_mask = requested_scopes(policy)?;
    let r = exact_registration(request)?;
    let c = validate(&r)?;
    let initial = c.host.save_status(c.binding).map_err(Status::from)?;
    if initial.revision != expected_revision {
        eprintln!("[save-conflict] stage=save-entry reason=revision-mismatch");
        return Err(Status::Conflict);
    }
    let initially_clean = initial.is_clean_at(expected_revision);
    // A retry after a verified commit needs only original/recovery capabilities;
    // unavailable automatic-backup storage must not turn confirmation into a write.
    let mask = if initially_clean { 3 } else { requested_mask };
    let mut confirmed = None;
    let now = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_err(|_| Status::Internal)?
        .as_secs();
    invoke(&r, mask, !initially_clean, |vault, recovery, backup| {
        // Refuse an externally replaced original before writing any backup.
        let mut original_scope = unsafe { OriginalScope::borrow(vault)? };
        let state = c.host.save_status(c.binding).map_err(Status::from)?;
        if state.revision != expected_revision
            || (initially_clean && !state.is_clean_at(expected_revision))
        {
            eprintln!("[save-conflict] stage=save-scope reason=state-changed");
            return Err(Status::Conflict);
        }
        let original = read_checked_original(&c, &mut original_scope, r.authority, state.revision)?;
        if state.is_clean_at(expected_revision) {
            original_scope.fence.check().map_err(|_| Status::StaleEpoch)?;
            confirmed = Some(
                c.host
                    .save_confirm_clean(
                        c.token,
                        c.binding,
                        r.authority,
                        expected_revision,
                        &original,
                    )
                    .map_err(Status::from)?,
            );
            return Ok(());
        }
        if policy.automatic_enabled {
            unsafe {
                ensure_scoped_backup(
                    backup,
                    &original_scope.fence,
                    c.id,
                    policy.retention_limit as usize,
                    now,
                    vault_application::backup::BackupKind::Automatic,
                    &original.bytes,
                )
            }?;
        }
        drop(original);
        #[cfg(test)]
        if let Some(inject) = BEFORE_PREPARE.with(|hook| hook.borrow_mut().take()) {
            inject();
        }
        // Recheck base and prepare the existing recovery/ticket transaction;
        // a backup failure never reaches this original-file save.
        save_scoped(&c, vault, recovery, Some(expected_revision))
    })?;
    // A transport error after save_complete(Clean) never rolls back that
    // verified commit or its history transition. Same-revision retry confirms
    // it without replay; actual SavePhase::Uncertain is never treated as Clean.
    validate(&r).map_err(|_| {
        if initially_clean {
            Status::StaleEpoch
        } else {
            Status::CommitUncertain
        }
    })?;
    if let Some(state) = confirmed {
        return Ok(state);
    }
    c.host
        .save_status(c.binding)
        .map_err(|_| Status::CommitUncertain)
}

/// # Safety
/// Provider callbacks and context obey the owned synchronous port contract in the C header.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_local_save_port_register(
    host: u64,
    writer: u64,
    token: KlSessionToken,
    port: KlSaveScopePort,
    out: *mut u64,
) -> u32 {
    guard(|| {
        if out.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe { out.write(0) };
        if port.abi_version != 2
            || port.reserved != 0
            || port.context.is_null()
            || port.retain.is_none()
            || port.release.is_none()
            || port.with_scopes.is_none()
        {
            return Err(Status::InvalidArgument);
        }
        let c = context(host, writer)?;
        if token.handle != c.token.handle || token.epoch != c.token.epoch {
            return Err(Status::StaleEpoch);
        }
        let authority = c
            .host
            .save_status(c.binding)
            .map_err(Status::from)?
            .authority;
        let id = allocate_handle().map_err(Status::from)?;
        unsafe { port.retain.expect("validated retain")(port.context) };
        let r = Arc::new(Registration {
            host,
            writer,
            token,
            authority,
            id,
            active: Mutex::new(true),
            port: OwnedPort(port),
        });
        validate(&r)?;
        {
            // Same CONTEXTS -> PORTS ordering as close/drain: a captured Arc
            // cannot publish a provider after its writer has been removed.
            let contexts = CONTEXTS.lock().map_err(|_| Status::Internal)?;
            if !contexts
                .get(&writer)
                .is_some_and(|current| Arc::ptr_eq(current, &c))
            {
                return Err(Status::InvalidHandle);
            }
            let mut ports = PORTS.lock().map_err(|_| Status::Internal)?;
            if ports.contains_key(&writer) {
                return Err(Status::Conflict);
            }
            ports.insert(writer, r.clone());
        }
        let result = invoke(&r, 3, false, |vault, recovery, _backup| {
            let original_scope = unsafe { OriginalScope::borrow(vault)? };
            let (rfd, rfence) = unsafe { scope(recovery)? };
            original_scope.verify(&c.file).map_err(storage)?;
            let _recovery = c.recovery.bind(rfd, &rfence).map_err(storage)?;
            original_scope.fence.check().map_err(|_| Status::StaleEpoch)?;
            rfence.check().map_err(|_| Status::StaleEpoch)?;
            Ok(())
        });
        if let Err(error) = result {
            let _ = remove_exact(host, writer, token, r.id);
            return Err(error);
        }
        unsafe { out.write(r.id) };
        Ok(())
    })
}
fn remove_exact(host: u64, writer: u64, token: KlSessionToken, id: u64) -> Result<(), Status> {
    let removed = {
        let mut ports = PORTS.lock().map_err(|_| Status::Internal)?;
        let r = ports.get(&writer).ok_or(Status::InvalidHandle)?;
        if r.host != host
            || r.token.handle != token.handle
            || r.token.epoch != token.epoch
            || r.id != id
        {
            return Err(Status::StaleEpoch);
        }
        ports.remove(&writer).expect("existing registration")
    };
    withdraw(&removed);
    Ok(())
}
#[unsafe(no_mangle)]
pub extern "C" fn kl_local_save_port_unregister(
    host: u64,
    writer: u64,
    token: KlSessionToken,
    registration: u64,
) -> u32 {
    guard(|| remove_exact(host, writer, token, registration))
}

#[cfg(test)]
#[path = "local/structural_history_export_tests.rs"]
mod structural_history_export_tests;

#[cfg(test)]
#[path = "local/master_password_tests.rs"]
mod master_password_tests;

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn platform_failure_after_commit_is_not_retryable() {
        assert_eq!(
            finish(
                Some(Ok(())),
                Err(Status::StorageUnavailable),
                1,
                Ok(()),
                true
            ),
            Err(Status::CommitUncertain)
        );
        assert_eq!(
            finish(Some(Ok(())), Ok(()), 2, Ok(()), true),
            Err(Status::CommitUncertain)
        );
        assert_eq!(
            finish(Some(Ok(())), Ok(()), 1, Err(Status::StaleEpoch), true),
            Err(Status::CommitUncertain)
        );
    }
    #[test]
    fn preflight_does_not_claim_a_commit() {
        assert_eq!(
            finish(
                Some(Ok(())),
                Err(Status::StorageUnavailable),
                1,
                Ok(()),
                false
            ),
            Err(Status::StorageUnavailable)
        );
        assert_eq!(
            finish(Some(Ok(())), Ok(()), 2, Ok(()), false),
            Err(Status::InvalidArgument)
        );
    }
    #[test]
    fn no_action_and_body_errors_cannot_become_success() {
        assert_eq!(
            finish(None, Ok(()), 0, Ok(()), true),
            Err(Status::InvalidArgument)
        );
        assert_eq!(
            finish(
                Some(Err(Status::CommitUncertain)),
                Err(Status::Internal),
                2,
                Ok(()),
                true
            ),
            Err(Status::CommitUncertain)
        );
        assert_eq!(
            finish(Some(Err(Status::Conflict)), Ok(()), 1, Ok(()), true),
            Err(Status::Conflict)
        );
    }
    fn fake_port(context: *mut c_void) -> KlSaveScopePort {
        unsafe extern "C" fn retain(_: *mut c_void) {}
        unsafe extern "C" fn release(raw: *mut c_void) {
            // Release must be outside the registry lock, even on failed publish.
            drop(PORTS.lock().expect("release may reenter the registry"));
            unsafe { &*raw.cast::<AtomicUsize>() }.fetch_add(1, Ordering::SeqCst);
        }
        unsafe extern "C" fn scopes(_: *mut c_void, _: u32, _: ScopeAction, _: *mut c_void) -> u32 {
            0
        }
        KlSaveScopePort {
            abi_version: 2,
            reserved: 0,
            context,
            retain: Some(retain),
            release: Some(release),
            with_scopes: Some(scopes),
        }
    }
    fn registration(counter: &AtomicUsize) -> Registration {
        Registration {
            host: u64::MAX,
            writer: u64::MAX,
            token: KlSessionToken {
                handle: 1,
                epoch: 1,
            },
            authority: 1,
            id: 1,
            active: Mutex::new(true),
            port: OwnedPort(fake_port((counter as *const AtomicUsize).cast_mut().cast())),
        }
    }
    #[test]
    fn owned_provider_survives_withdrawal_until_last_inflight_reference() {
        let releases = AtomicUsize::new(0);
        let owner = Arc::new(registration(&releases));
        let inflight = owner.clone();
        withdraw(&owner);
        drop(owner);
        assert_eq!(releases.load(Ordering::SeqCst), 0);
        assert!(!*inflight.active.lock().unwrap());
        drop(inflight);
        assert_eq!(releases.load(Ordering::SeqCst), 1);
    }
    #[test]
    fn withdrawn_publication_never_calls_platform_or_action() {
        let releases = AtomicUsize::new(0);
        let owner = registration(&releases);
        withdraw(&owner);
        unsafe extern "C" fn forbidden(_: *mut c_void) -> u32 {
            panic!("must not execute")
        }
        let scope = KlLocalScope {
            descriptor: -1,
            selected_file: std::ptr::null(),
            reserved: 0,
            callbacks: KlLocalCallbacks {
                context: std::ptr::null_mut(),
                check: None,
                publish: None,
                io_denied: None,
            },
        };
        let mut lease = ScopedGuard {
            original: scope,
            registration: &owner,
        };
        assert_eq!(
            unsafe {
                lease_publish(
                    (&mut lease as *mut ScopedGuard<'_>).cast(),
                    forbidden,
                    std::ptr::null_mut(),
                )
            },
            Status::StaleEpoch as u32
        );
    }
    #[test]
    fn wrong_thread_and_repeated_action_never_execute_user_operation() {
        let releases = AtomicUsize::new(0);
        let owner = registration(&releases);
        let calls = AtomicUsize::new(0);
        let other_thread = std::thread::spawn(|| std::thread::current().id())
            .join()
            .unwrap();
        let pending = Invocation {
            registration: &owner,
            thread: other_thread,
            may_commit: true,
            count: AtomicUsize::new(0),
            action: Mutex::new(Some(|_, _, _| {
                calls.fetch_add(1, Ordering::SeqCst);
                Ok(())
            })),
            result: Mutex::new(None),
        };
        fn call<F>(pending: &Invocation<'_, F>) -> u32
        where
            F: FnOnce(KlLocalScope, KlLocalScope, KlLocalScope) -> Result<(), Status> + Send,
        {
            let scope = KlLocalScope {
                descriptor: -1,
                selected_file: std::ptr::null(),
                reserved: 0,
                callbacks: KlLocalCallbacks {
                    context: std::ptr::null_mut(),
                    check: None,
                    publish: None,
                    io_denied: None,
                },
            };
            unsafe {
                invoke_action::<F>(
                    (pending as *const Invocation<'_, F>).cast_mut().cast(),
                    scope,
                    scope,
                    scope,
                )
            }
        }
        assert_eq!(call(&pending), Status::InvalidArgument as u32);
        assert_eq!(call(&pending), Status::InvalidArgument as u32);
        assert_eq!(calls.load(Ordering::SeqCst), 0);
        assert_eq!(pending.count.load(Ordering::SeqCst), 2);
    }
    #[test]
    fn exact_identity_cannot_withdraw_a_replacement_grant() {
        let releases = AtomicUsize::new(0);
        let owner = Arc::new(registration(&releases));
        let writer = owner.writer;
        let token = owner.token;
        PORTS.lock().unwrap().insert(writer, owner.clone());
        assert_eq!(
            remove_exact(owner.host, writer, token, owner.id + 1),
            Err(Status::StaleEpoch)
        );
        assert_eq!(
            remove_exact(
                owner.host,
                writer,
                KlSessionToken {
                    handle: token.handle,
                    epoch: token.epoch + 1
                },
                owner.id
            ),
            Err(Status::StaleEpoch)
        );
        remove_authority(writer, owner.authority + 1);
        assert!(PORTS.lock().unwrap().contains_key(&writer));
        assert!(*owner.active.lock().unwrap());
        remove_exact(owner.host, writer, token, owner.id).unwrap();
        assert!(!*owner.active.lock().unwrap());
        assert_eq!(releases.load(Ordering::SeqCst), 0);
        drop(owner);
        assert_eq!(releases.load(Ordering::SeqCst), 1);
    }
    mod typed_save {
        use super::*;
        use crate::api::{
            BridgeSafeSavePolicy, BridgeSafeSaveRequest, BridgeSaveError, BridgeSavePhase,
        };
        use std::{fs::File, os::fd::AsRawFd, sync::atomic::AtomicBool};
        use vault_application::{StagedEdit, VaultCodec, VaultDocument};
        thread_local! {
            static AFTER_ACTION: std::cell::RefCell<Option<Box<dyn FnOnce()>>> = const { std::cell::RefCell::new(None) };
        }
        struct Codec;
        struct Model {
            version: u32,
        }
        impl VaultCodec for Codec {
            fn unlock(&self, _: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
                Ok(Box::new(Model { version: 0 }))
            }
        }
        impl VaultDocument for Model {
            fn page(
                &self,
                _: u64,
                _: u32,
            ) -> Result<(u64, Vec<vault_domain::EntrySummary>), CoreError> {
                Ok((0, vec![]))
            }
            fn edit_title(&mut self, _: &str, _: &str) -> Result<(), CoreError> {
                Ok(())
            }
            fn encode(&self, _: UnlockCredentials<'_>) -> Result<Vec<u8>, CoreError> {
                Ok(b"new encrypted synthetic".to_vec())
            }
            fn supports_recovery_save(&self) -> bool {
                true
            }
            fn stage_mutation(
                &self,
                _: vault_domain::VaultMutation<'_>,
            ) -> Result<StagedEdit, CoreError> {
                Ok(StagedEdit {
                    document: Box::new(Model {
                        version: self.version + 1,
                    }),
                    encrypted: if self.version == 0 {
                        b"new encrypted synthetic".to_vec()
                    } else {
                        b"second encrypted synthetic".to_vec()
                    },
                })
            }
        }
        struct Provider {
            vault: File,
            recovery: File,
            backup: File,
            mask: AtomicU32,
            backup_fail: AtomicBool,
            outer_fail: AtomicBool,
            duplicate: AtomicBool,
        }
        unsafe extern "C" fn check(_: *mut c_void) -> u32 {
            0
        }
        unsafe extern "C" fn publish(_: *mut c_void, action: Action, context: *mut c_void) -> u32 {
            unsafe { action(context) }
        }
        fn lease(file: &File) -> KlLocalScope {
            KlLocalScope {
                descriptor: file.as_raw_fd(),
                selected_file: std::ptr::null(),
                reserved: 0,
                callbacks: KlLocalCallbacks {
                    context: std::ptr::null_mut(),
                    check: Some(check),
                    publish: Some(publish),
                    io_denied: None,
                },
            }
        }
        unsafe extern "C" fn retain(raw: *mut c_void) {
            unsafe { Arc::increment_strong_count(raw.cast::<Provider>()) }
        }
        unsafe extern "C" fn release(raw: *mut c_void) {
            unsafe { Arc::decrement_strong_count(raw.cast::<Provider>()) }
        }
        unsafe extern "C" fn with_scopes(
            raw: *mut c_void,
            mask: u32,
            action: ScopeAction,
            context: *mut c_void,
        ) -> u32 {
            let p = unsafe { &*raw.cast::<Provider>() };
            p.mask.store(mask, Ordering::SeqCst);
            if !matches!(mask, 3 | 7) {
                return Status::InvalidArgument as u32;
            }
            if mask == 7 && p.backup_fail.load(Ordering::SeqCst) {
                return Status::BackupFailed as u32;
            }
            let backup = if mask == 7 {
                lease(&p.backup)
            } else {
                KlLocalScope {
                    descriptor: -1,
                    selected_file: std::ptr::null(),
                    reserved: 0,
                    callbacks: KlLocalCallbacks {
                        context: std::ptr::null_mut(),
                        check: None,
                        publish: None,
                        io_denied: None,
                    },
                }
            };
            let code = unsafe { action(context, lease(&p.vault), lease(&p.recovery), backup) };
            if code == 0
                && let Some(inject) = AFTER_ACTION.with(|hook| hook.borrow_mut().take())
            {
                inject();
            }
            if p.duplicate.load(Ordering::SeqCst) {
                let _ = unsafe { action(context, lease(&p.vault), lease(&p.recovery), backup) };
            }
            if p.outer_fail.load(Ordering::SeqCst) {
                Status::StorageUnavailable as u32
            } else {
                code
            }
        }
        struct Fixture {
            root: tempfile::TempDir,
            provider: Arc<Provider>,
            request: BridgeSafeSaveRequest,
        }
        impl Fixture {
            fn new() -> Self {
                let root = tempfile::tempdir().unwrap();
                for name in ["vault", "recovery", "backup"] {
                    std::fs::create_dir(root.path().join(name)).unwrap();
                    use std::os::unix::fs::PermissionsExt;
                    std::fs::set_permissions(
                        root.path().join(name),
                        std::fs::Permissions::from_mode(0o700),
                    )
                    .unwrap();
                }
                std::fs::write(
                    root.path().join("vault/synthetic.kdbx"),
                    b"old encrypted synthetic",
                )
                .unwrap();
                let provider = Arc::new(Provider {
                    vault: File::open(root.path().join("vault")).unwrap(),
                    recovery: File::open(root.path().join("recovery")).unwrap(),
                    backup: File::open(root.path().join("backup")).unwrap(),
                    mask: AtomicU32::new(0),
                    backup_fail: AtomicBool::new(false),
                    outer_fail: AtomicBool::new(false),
                    duplicate: AtomicBool::new(false),
                });
                let host_handle = hosts().create().unwrap();
                let host = host(host_handle).unwrap();
                let token = host
                    .unlock(&Codec, b"old encrypted synthetic", "synthetic only")
                    .unwrap();
                let (fd, fence) = unsafe { scope(lease(&provider.vault)) }.unwrap();
                let file = AuthorizedFileState::new(fd, "synthetic.kdbx", &fence).unwrap();
                let observed = file
                    .bind(fd, &fence)
                    .unwrap()
                    .read_snapshot("synthetic.kdbx")
                    .unwrap();
                let binding = host.save_attach_formal(token, &observed).unwrap();
                let id = RecoveryId::new([42; 32]).unwrap();
                let (rfd, rfence) = unsafe { scope(lease(&provider.recovery)) }.unwrap();
                let recovery = RecoveryFileState::new(rfd, id, &rfence).unwrap();
                let c = Context {
                    host_handle,
                    host,
                    token,
                    binding,
                    file: file.into(),
                    recovery,
                    id,
                    name: "synthetic.kdbx".into(),
                };
                unsafe {
                    mutate_command(
                        &c,
                        lease(&provider.recovery),
                        vault_domain::VaultMutation::EmptyRecycleBin,
                    )
                }
                .unwrap();
                let (writer, _) = register(c).unwrap();
                let mut registration = 0;
                let port = KlSaveScopePort {
                    abi_version: 2,
                    reserved: 0,
                    context: Arc::as_ptr(&provider).cast_mut().cast(),
                    retain: Some(retain),
                    release: Some(release),
                    with_scopes: Some(with_scopes),
                };
                let native_token = KlSessionToken {
                    handle: token.handle,
                    epoch: token.epoch,
                };
                assert_eq!(
                    unsafe {
                        kl_local_save_port_register(
                            host_handle,
                            writer,
                            native_token,
                            port,
                            &mut registration,
                        )
                    },
                    0
                );
                assert_eq!(provider.mask.load(Ordering::SeqCst), 3);
                Self {
                    root,
                    provider,
                    request: BridgeSafeSaveRequest {
                        host_handle,
                        writer,
                        session_handle: token.handle,
                        epoch: token.epoch,
                        registration,
                    },
                }
            }
            fn save(
                &self,
                automatic_enabled: bool,
            ) -> Result<crate::api::BridgeSaveState, BridgeSaveError> {
                crate::api::safe_save(
                    BridgeSafeSaveRequest {
                        host_handle: self.request.host_handle,
                        writer: self.request.writer,
                        session_handle: self.request.session_handle,
                        epoch: self.request.epoch,
                        registration: self.request.registration,
                    },
                    BridgeSafeSavePolicy {
                        automatic_enabled,
                        retention_limit: 5,
                    },
                    host(self.request.host_handle)
                        .ok()
                        .and_then(|h| {
                            h.session_revision(SessionToken {
                                handle: self.request.session_handle,
                                epoch: self.request.epoch,
                            })
                            .ok()
                        })
                        .unwrap_or(0),
                )
            }
            fn original(&self) -> Vec<u8> {
                std::fs::read(self.root.path().join("vault/synthetic.kdbx")).unwrap()
            }
            fn backups(&self) -> Vec<std::path::PathBuf> {
                std::fs::read_dir(self.root.path().join("backup"))
                    .unwrap()
                    .map(|entry| entry.unwrap().path())
                    .filter(|path| path.extension().is_some_and(|ext| ext == "kdbx"))
                    .collect()
            }
        }
        impl Drop for Fixture {
            fn drop(&mut self) {
                let _ = kl_local_close(self.request.host_handle, self.request.writer);
                if let Ok(host) = hosts().remove(self.request.host_handle) {
                    host.shutdown();
                }
            }
        }

        fn request(f: &Fixture) -> BridgeSafeSaveRequest {
            BridgeSafeSaveRequest {
                host_handle: f.request.host_handle,
                writer: f.request.writer,
                session_handle: f.request.session_handle,
                epoch: f.request.epoch,
                registration: f.request.registration,
            }
        }
        fn policy() -> BridgeSafeSavePolicy {
            BridgeSafeSavePolicy {
                automatic_enabled: false,
                retention_limit: 5,
            }
        }
        fn entry(
            kind: crate::api::BridgeEntryMutationKind,
            id: &str,
        ) -> crate::api::BridgeEntryMutation {
            crate::api::BridgeEntryMutation {
                kind,
                id: id.into(),
                target_group: None,
                tags: vec![],
            }
        }
        #[test]
        fn destructive_typed_mutation_requires_clean_state_and_preserves_dirty_candidate() {
            let _gate = crate::ABI_TEST_GATE
                .lock()
                .unwrap_or_else(|p| p.into_inner());
            let f = Fixture::new();
            let c = context(f.request.host_handle, f.request.writer).unwrap();
            let before = c.host.save_status(c.binding).unwrap();
            f.provider.mask.store(0, Ordering::SeqCst);
            assert!(matches!(
                crate::api::mutate_entries(
                    request(&f),
                    before.revision,
                    vec![entry(crate::api::BridgeEntryMutationKind::Delete, "one")],
                    policy()
                ),
                Err(BridgeSaveError::Conflict)
            ));
            assert_eq!(f.provider.mask.load(Ordering::SeqCst), 0);
            assert_eq!(c.host.save_status(c.binding).unwrap(), before);
            assert_eq!(f.original(), b"old encrypted synthetic");
            assert!(f.backups().is_empty());
            assert_eq!(f.save(false).unwrap().phase, BridgeSavePhase::Clean);
        }
        #[test]
        fn typed_permanent_delete_forces_snapshot_with_daily_off_before_durable_acceptance() {
            let _gate = crate::ABI_TEST_GATE
                .lock()
                .unwrap_or_else(|p| p.into_inner());
            let f = Fixture::new();
            let before = f.save(false).unwrap();
            let accepted = crate::api::mutate_entries(
                request(&f),
                before.revision,
                vec![entry(crate::api::BridgeEntryMutationKind::Delete, "one")],
                policy(),
            )
            .unwrap();
            assert_eq!(accepted.phase, BridgeSavePhase::Dirty);
            assert_eq!(accepted.revision, before.revision + 1);
            assert_eq!(accepted.saved_revision, before.saved_revision);
            assert_eq!(f.provider.mask.load(Ordering::SeqCst), 7);
            let backups = f.backups();
            assert_eq!(backups.len(), 1);
            assert_eq!(
                std::fs::read(&backups[0]).unwrap(),
                b"new encrypted synthetic"
            );
            assert_eq!(f.original(), b"new encrypted synthetic");
            f.save(false).unwrap();
            assert_eq!(f.original(), b"second encrypted synthetic");
        }
        #[test]
        fn mandatory_backup_failure_never_accepts_mutation() {
            let _gate = crate::ABI_TEST_GATE
                .lock()
                .unwrap_or_else(|p| p.into_inner());
            let f = Fixture::new();
            let clean = f.save(false).unwrap();
            f.provider.backup_fail.store(true, Ordering::SeqCst);
            assert!(matches!(
                crate::api::empty_recycle_bin(request(&f), clean.revision, policy()),
                Err(BridgeSaveError::BackupFailed)
            ));
            let c = context(f.request.host_handle, f.request.writer).unwrap();
            let after = c.host.save_status(c.binding).unwrap();
            assert_eq!(after.phase, SavePhase::Clean);
            assert_eq!(after.revision, clean.revision);
            assert_eq!(f.original(), b"new encrypted synthetic");
            assert!(f.backups().is_empty());
        }
        #[test]
        fn ordinary_typed_batch_does_not_acquire_backup_and_advances_once() {
            let _gate = crate::ABI_TEST_GATE
                .lock()
                .unwrap_or_else(|p| p.into_inner());
            let f = Fixture::new();
            let c = context(f.request.host_handle, f.request.writer).unwrap();
            let before = c.host.save_status(c.binding).unwrap();
            f.provider.backup_fail.store(true, Ordering::SeqCst);
            let accepted = crate::api::mutate_entries(
                request(&f),
                before.revision,
                vec![
                    entry(crate::api::BridgeEntryMutationKind::Copy, "one"),
                    entry(crate::api::BridgeEntryMutationKind::Copy, "two"),
                ],
                policy(),
            )
            .unwrap();
            assert_eq!(accepted.revision, before.revision + 1);
            assert_eq!(accepted.phase, BridgeSavePhase::Dirty);
            assert_eq!(f.provider.mask.load(Ordering::SeqCst), 3);
            assert_eq!(f.original(), b"old encrypted synthetic");
            assert!(f.backups().is_empty());
        }
        #[test]
        fn batch_trash_and_history_limits_force_snapshots_even_with_daily_off() {
            let _gate = crate::ABI_TEST_GATE
                .lock()
                .unwrap_or_else(|p| p.into_inner());
            for metadata in [false, true] {
                let f = Fixture::new();
                let clean = f.save(false).unwrap();
                let accepted = if metadata {
                    crate::api::mutate_metadata(
                        request(&f),
                        clean.revision,
                        crate::api::BridgeVaultMetadataMutation {
                            name: None,
                            history_max_items: Some(10),
                            history_max_size: None,
                            recycle_bin_enabled: None,
                            confirm_history_pruning: true,
                        },
                        policy(),
                    )
                } else {
                    crate::api::mutate_entries(
                        request(&f),
                        clean.revision,
                        vec![
                            entry(crate::api::BridgeEntryMutationKind::Trash, "one"),
                            entry(crate::api::BridgeEntryMutationKind::Trash, "two"),
                        ],
                        policy(),
                    )
                }
                .unwrap();
                assert_eq!(accepted.phase, BridgeSavePhase::Dirty);
                assert_eq!(f.provider.mask.load(Ordering::SeqCst), 7);
                assert_eq!(f.backups().len(), 1);
            }
        }
        #[test]
        fn accepted_reply_cannot_be_substituted_by_a_later_mutation() {
            let _gate = crate::ABI_TEST_GATE
                .lock()
                .unwrap_or_else(|p| p.into_inner());
            let f = Fixture::new();
            let c = context(f.request.host_handle, f.request.writer).unwrap();
            let expected = c.host.save_status(c.binding).unwrap().revision;
            let current = c.clone();
            let provider = f.provider.clone();
            AFTER_ACTION.with(|hook| {
                *hook.borrow_mut() = Some(Box::new(move || {
                    unsafe {
                        mutate_command(
                            &current,
                            lease(&provider.recovery),
                            vault_domain::VaultMutation::EmptyRecycleBin,
                        )
                    }
                    .unwrap();
                }))
            });
            let accepted = crate::api::mutate_entries(
                request(&f),
                expected,
                vec![entry(crate::api::BridgeEntryMutationKind::Copy, "one")],
                policy(),
            )
            .unwrap();
            assert_eq!(accepted.revision, expected + 1);
            assert_eq!(accepted.phase, BridgeSavePhase::Dirty);
            assert_eq!(
                c.host.save_status(c.binding).unwrap().revision,
                expected + 2
            );
            assert_eq!(f.original(), b"old encrypted synthetic");
        }
        #[test]
        fn deleting_history_requires_mandatory_snapshot_even_with_daily_off() {
            let _gate = crate::ABI_TEST_GATE
                .lock()
                .unwrap_or_else(|p| p.into_inner());
            for backup_fails in [false, true] {
                let f = Fixture::new();
                let clean = f.save(false).unwrap();
                let c = context(f.request.host_handle, f.request.writer).unwrap();
                f.provider.backup_fail.store(backup_fails, Ordering::SeqCst);
                let result = crate::api::mutate_entry_content(
                    request(&f),
                    clean.revision,
                    crate::api::BridgeEntryContentMutation {
                        kind: crate::api::BridgeEntryContentMutationKind::DeleteHistory,
                        id: "one".into(),
                        index: Some(0),
                        name: None,
                    },
                    policy(),
                );
                assert_eq!(f.provider.mask.load(Ordering::SeqCst), 7);
                if backup_fails {
                    assert!(matches!(result, Err(BridgeSaveError::BackupFailed)));
                    assert_eq!(
                        c.host.save_status(c.binding).unwrap().revision,
                        clean.revision
                    );
                    assert_eq!(
                        c.host.save_status(c.binding).unwrap().phase,
                        SavePhase::Clean
                    );
                    assert!(f.backups().is_empty());
                } else {
                    assert_eq!(result.unwrap().phase, BridgeSavePhase::Dirty);
                    assert_eq!(f.backups().len(), 1);
                    assert_eq!(
                        std::fs::read(&f.backups()[0]).unwrap(),
                        b"new encrypted synthetic"
                    );
                }
                assert_eq!(f.original(), b"new encrypted synthetic");
            }
        }
        #[test]
        fn outdated_history_index_revision_preserves_original_and_exact_new_candidate() {
            let _gate = crate::ABI_TEST_GATE
                .lock()
                .unwrap_or_else(|p| p.into_inner());
            let f = Fixture::new();
            let clean = f.save(false).unwrap();
            let c = context(f.request.host_handle, f.request.writer).unwrap();
            unsafe {
                mutate_command(
                    &c,
                    lease(&f.provider.recovery),
                    vault_domain::VaultMutation::EmptyRecycleBin,
                )
            }
            .unwrap();
            let (fd, fence) = unsafe { scope(lease(&f.provider.recovery)) }.unwrap();
            let before = c
                .recovery
                .bind(fd, &fence)
                .unwrap()
                .read()
                .unwrap()
                .fingerprint();
            let state = c.host.save_status(c.binding).unwrap();
            f.provider.mask.store(0, Ordering::SeqCst);
            assert!(matches!(
                crate::api::mutate_entry_content(
                    request(&f),
                    clean.revision,
                    crate::api::BridgeEntryContentMutation {
                        kind: crate::api::BridgeEntryContentMutationKind::DeleteHistory,
                        id: "one".into(),
                        index: Some(0),
                        name: None
                    },
                    policy()
                ),
                Err(BridgeSaveError::Conflict)
            ));
            assert_eq!(f.provider.mask.load(Ordering::SeqCst), 0);
            assert_eq!(c.host.save_status(c.binding).unwrap(), state);
            assert_eq!(
                c.recovery
                    .bind(fd, &fence)
                    .unwrap()
                    .read()
                    .unwrap()
                    .fingerprint(),
                before
            );
            assert_eq!(f.original(), b"new encrypted synthetic");
            assert!(f.backups().is_empty());
        }
        #[test]
        fn snapshot_to_mutation_admission_cannot_consume_newer_candidate() {
            let _gate = crate::ABI_TEST_GATE
                .lock()
                .unwrap_or_else(|p| p.into_inner());
            let f = Fixture::new();
            let clean = f.save(false).unwrap();
            let c = context(f.request.host_handle, f.request.writer).unwrap();
            let current = c.clone();
            let provider = f.provider.clone();
            BEFORE_PREPARE.with(|hook| {
                *hook.borrow_mut() = Some(Box::new(move || {
                    unsafe {
                        mutate_command(
                            &current,
                            lease(&provider.recovery),
                            vault_domain::VaultMutation::EmptyRecycleBin,
                        )
                    }
                    .unwrap();
                }))
            });
            assert!(matches!(
                crate::api::empty_recycle_bin(request(&f), clean.revision, policy()),
                Err(BridgeSaveError::Conflict)
            ));
            let after = c.host.save_status(c.binding).unwrap();
            assert_eq!(after.phase, SavePhase::Dirty);
            assert_eq!(after.revision, clean.revision + 1);
            assert_eq!(f.backups().len(), 1);
            assert_eq!(f.original(), b"new encrypted synthetic");
            let (fd, fence) = unsafe { scope(lease(&f.provider.recovery)) }.unwrap();
            let blob = c.recovery.bind(fd, &fence).unwrap().read().unwrap();
            assert_eq!(blob.revision(), after.revision);
            assert_eq!(blob.encrypted(), b"second encrypted synthetic");
        }
        #[test]
        fn stale_epoch_closed_writer_and_wrong_revision_never_accept_typed_mutation() {
            let _gate = crate::ABI_TEST_GATE
                .lock()
                .unwrap_or_else(|p| p.into_inner());
            for action in ["epoch", "close", "revision", "grant", "lock", "shutdown"] {
                let f = Fixture::new();
                let c = context(f.request.host_handle, f.request.writer).unwrap();
                let before = c.host.save_status(c.binding).unwrap();
                let mut identity = request(&f);
                let revision = if action == "revision" {
                    before.revision + 1
                } else {
                    before.revision
                };
                match action {
                    "epoch" => identity.epoch += 1,
                    "lock" => {
                        c.host.lock(c.token.handle).unwrap();
                    }
                    "shutdown" => c.host.shutdown(),
                    "close" => {
                        assert_eq!(kl_local_close(identity.host_handle, identity.writer), 0);
                    }
                    "grant" => {
                        assert_eq!(
                            kl_local_revoke(
                                identity.host_handle,
                                identity.writer,
                                before.authority
                            ),
                            0
                        );
                    }
                    _ => (),
                }
                f.provider.mask.store(0, Ordering::SeqCst);
                assert!(
                    crate::api::mutate_entries(
                        identity,
                        revision,
                        vec![entry(crate::api::BridgeEntryMutationKind::Copy, "one")],
                        policy()
                    )
                    .is_err()
                );
                assert_eq!(f.provider.mask.load(Ordering::SeqCst), 0);
                assert_eq!(f.original(), b"old encrypted synthetic");
            }
        }
        #[test]
        fn backup_disabled_never_requests_unavailable_backup_and_commits_exact_draft() {
            let _gate = crate::ABI_TEST_GATE
                .lock()
                .unwrap_or_else(|p| p.into_inner());
            let f = Fixture::new();
            f.provider.backup_fail.store(true, Ordering::SeqCst);
            let state = f.save(false).unwrap();
            assert_eq!(state.phase, BridgeSavePhase::Clean);
            assert_eq!(state.revision, state.saved_revision);
            assert_eq!(f.provider.mask.load(Ordering::SeqCst), 3);
            assert_eq!(f.original(), b"new encrypted synthetic");
            assert!(f.backups().is_empty());
        }
        #[test]
        fn daily_backup_preserves_original_before_save() {
            let _gate = crate::ABI_TEST_GATE
                .lock()
                .unwrap_or_else(|p| p.into_inner());
            let f = Fixture::new();
            f.save(true).unwrap();
            assert_eq!(f.provider.mask.load(Ordering::SeqCst), 7);
            let backups = f.backups();
            assert_eq!(backups.len(), 1);
            assert_eq!(
                std::fs::read(&backups[0]).unwrap(),
                b"old encrypted synthetic"
            );
            assert_eq!(f.original(), b"new encrypted synthetic");
        }
        #[test]
        fn backup_failure_and_external_conflict_never_replace_original() {
            let _gate = crate::ABI_TEST_GATE
                .lock()
                .unwrap_or_else(|p| p.into_inner());
            let f = Fixture::new();
            f.provider.backup_fail.store(true, Ordering::SeqCst);
            assert!(matches!(f.save(true), Err(BridgeSaveError::BackupFailed)));
            assert_eq!(f.original(), b"old encrypted synthetic");
            f.provider.backup_fail.store(false, Ordering::SeqCst);
            std::fs::write(
                f.root.path().join("vault/synthetic.kdbx"),
                b"external encrypted synthetic",
            )
            .unwrap();
            assert!(matches!(f.save(true), Err(BridgeSaveError::Conflict)));
            assert_eq!(f.original(), b"external encrypted synthetic");
            assert!(f.backups().is_empty());
        }
        #[test]
        fn mutation_after_backup_cannot_be_saved_by_earlier_action() {
            let _gate = crate::ABI_TEST_GATE
                .lock()
                .unwrap_or_else(|p| p.into_inner());
            let f = Fixture::new();
            let c = context(f.request.host_handle, f.request.writer).unwrap();
            let revision = c.host.save_status(c.binding).unwrap().revision;
            let observed_backup = Arc::new(AtomicBool::new(false));
            let witnessed = observed_backup.clone();
            let provider = f.provider.clone();
            let current = c.clone();
            BEFORE_PREPARE.with(|hook| {
                *hook.borrow_mut() = Some(Box::new(move || {
                    witnessed.store(true, Ordering::SeqCst);
                    unsafe {
                        mutate_command(
                            &current,
                            lease(&provider.recovery),
                            vault_domain::VaultMutation::EmptyRecycleBin,
                        )
                    }
                    .unwrap();
                }))
            });
            assert!(matches!(f.save(true), Err(BridgeSaveError::Conflict)));
            assert!(observed_backup.load(Ordering::SeqCst));
            assert_eq!(f.backups().len(), 1);
            assert_eq!(f.original(), b"old encrypted synthetic");
            let state = c.host.save_status(c.binding).unwrap();
            assert_eq!(state.phase, SavePhase::Dirty);
            assert_eq!(state.revision, revision + 1);
            let (fd, fence) = unsafe { scope(lease(&f.provider.recovery)) }.unwrap();
            let blob = c.recovery.bind(fd, &fence).unwrap().read().unwrap();
            assert_eq!(blob.revision(), revision + 1);
            assert_eq!(blob.encrypted(), b"second encrypted synthetic");
            // The newer accepted candidate remains explicitly saveable.
            assert_eq!(f.save(false).unwrap().phase, BridgeSavePhase::Clean);
            assert_eq!(f.original(), b"second encrypted synthetic");
        }
        #[test]
        fn corrupt_backup_index_fails_before_original_transaction() {
            let _gate = crate::ABI_TEST_GATE
                .lock()
                .unwrap_or_else(|p| p.into_inner());
            let f = Fixture::new();
            std::fs::write(
                f.root.path().join("backup/index-2a2a2a2a2a2a2a2a.json"),
                b"invalid synthetic index",
            )
            .unwrap();
            assert!(matches!(f.save(true), Err(BridgeSaveError::BackupFailed)));
            assert_eq!(f.original(), b"old encrypted synthetic");
            let c = context(f.request.host_handle, f.request.writer).unwrap();
            assert_eq!(
                c.host.save_status(c.binding).unwrap().phase,
                SavePhase::Dirty
            );
            assert!(f.backups().is_empty());
        }
        #[test]
        fn committed_save_then_outer_failure_or_duplicate_is_uncertain() {
            let _gate = crate::ABI_TEST_GATE
                .lock()
                .unwrap_or_else(|p| p.into_inner());
            for duplicate in [false, true] {
                let f = Fixture::new();
                f.provider.duplicate.store(duplicate, Ordering::SeqCst);
                f.provider.outer_fail.store(!duplicate, Ordering::SeqCst);
                assert!(matches!(
                    f.save(false),
                    Err(BridgeSaveError::CommitUncertain)
                ));
                assert_eq!(f.original(), b"new encrypted synthetic");
            }
        }
        #[test]
        fn locked_and_closed_writers_cannot_acquire_scopes_or_save() {
            let _gate = crate::ABI_TEST_GATE
                .lock()
                .unwrap_or_else(|p| p.into_inner());
            for close in [false, true] {
                let f = Fixture::new();
                f.provider.mask.store(0, Ordering::SeqCst);
                if close {
                    assert_eq!(kl_local_close(f.request.host_handle, f.request.writer), 0);
                } else {
                    host(f.request.host_handle)
                        .unwrap()
                        .lock(f.request.session_handle)
                        .unwrap();
                }
                assert!(f.save(true).is_err());
                assert_eq!(f.provider.mask.load(Ordering::SeqCst), 0);
                assert_eq!(f.original(), b"old encrypted synthetic");
            }
        }
        #[test]
        fn invalid_policy_and_wrong_cookie_fail_before_platform_io() {
            let _gate = crate::ABI_TEST_GATE
                .lock()
                .unwrap_or_else(|p| p.into_inner());
            let mut f = Fixture::new();
            f.provider.mask.store(0, Ordering::SeqCst);
            assert_eq!(
                requested_scopes(&BridgeSafeSavePolicy {
                    automatic_enabled: false,
                    retention_limit: 0
                }),
                Err(Status::InvalidArgument)
            );
            f.request.registration += 1;
            assert!(matches!(f.save(true), Err(BridgeSaveError::StaleEpoch)));
            assert_eq!(f.provider.mask.load(Ordering::SeqCst), 0);
        }
    }
}

#[cfg(test)]
#[path = "local/entry_workspace_tests.rs"]
mod entry_workspace_tests;

#[cfg(test)]
#[path = "local/entry_workspace_export_tests.rs"]
mod entry_workspace_export_tests;
