//! Session and fresh-authenticated encrypted recovery copies. No ciphertext output or source overwrite.
use super::*;
use vault_application::save_as::{SaveAsPhase, SaveAsPlan};
use vault_storage::save_as::{SaveAsDestination, SaveAsError};
struct FinishState {
    recovery: Option<vault_application::save_as::CopiedRecovery>,
    fingerprint: Option<[u8; 32]>,
}
struct SaveAsContext {
    owner: u64,
    host: Arc<CoreHost>,
    plan: SaveAsPlan,
    destination: std::sync::OnceLock<SaveAsDestination>,
    io: Mutex<()>,
    finished: Mutex<Option<FinishState>>,
    recovery_state: std::sync::OnceLock<RecoveryFileState>,
    recovery_confirmed: std::sync::atomic::AtomicBool,
}
static SAVES_AS: Mutex<BTreeMap<u64, Arc<SaveAsContext>>> = Mutex::new(BTreeMap::new());
pub(super) fn drain() {
    SAVES_AS.lock().unwrap_or_else(|e| e.into_inner()).clear();
}
pub(super) fn remove_host(owner: u64) {
    SAVES_AS
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .retain(|_, c| c.owner != owner);
}
fn get(owner: u64, handle: u64) -> Result<Arc<SaveAsContext>, Status> {
    SAVES_AS
        .lock()
        .map_err(|_| Status::Internal)?
        .get(&handle)
        .filter(|c| c.owner == owner)
        .cloned()
        .ok_or(Status::InvalidHandle)
}
fn failure(error: SaveAsError) -> Status {
    match error {
        SaveAsError::Core(e) => e.into(),
        SaveAsError::Storage(e) => storage(e),
    }
}
fn save_as_phase(phase: SaveAsPhase) -> u32 {
    match phase {
        SaveAsPhase::Prepared => 0,
        SaveAsPhase::Creating => 1,
        SaveAsPhase::Reconciling => 2,
        SaveAsPhase::NeedsReconciliation => 3,
        SaveAsPhase::Created => 4,
    }
}
/// # Safety
/// Borrowed destination scope and exact session/revision follow local contracts. Output is
/// nonaliasing writable u64 and is cleared on every failure after validation.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_save_as_prepare(
    owner: u64,
    token: KlSessionToken,
    revision: u64,
    destination: KlLocalScope,
    name: *const u8,
    name_len: usize,
    out: *mut u64,
) -> u32 {
    unsafe {
        prepare_session_copy(
            owner,
            token,
            revision,
            destination,
            name,
            name_len,
            out,
            false,
        )
    }
}
/// # Safety
/// Same borrowed destination and output contracts as kl_save_as_prepare. Core
/// requires clean at preparation and every later publication/finish check.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_manual_backup_prepare(
    owner: u64,
    token: KlSessionToken,
    revision: u64,
    destination: KlLocalScope,
    name: *const u8,
    name_len: usize,
    out: *mut u64,
) -> u32 {
    unsafe {
        prepare_session_copy(
            owner,
            token,
            revision,
            destination,
            name,
            name_len,
            out,
            true,
        )
    }
}
#[allow(clippy::too_many_arguments)]
unsafe fn prepare_session_copy(
    owner: u64,
    token: KlSessionToken,
    revision: u64,
    destination: KlLocalScope,
    name: *const u8,
    name_len: usize,
    out: *mut u64,
    manual: bool,
) -> u32 {
    guard(|| unsafe {
        if out.is_null() {
            return Err(Status::InvalidArgument);
        }
        out.write(0);
        let host = host(owner)?;
        let name = text(name, name_len, 255)?;
        let (fd, fence) = scope(destination)?;
        let destination =
            SaveAsDestination::new(fd, name, &fence).map_err(|e| fence.error(failure(e)))?;
        let token = SessionToken {
            handle: token.handle,
            epoch: token.epoch,
        };
        let plan = if manual {
            host.prepare_manual_backup(token, revision)
        } else {
            host.prepare_save_as(token, revision)
        }
        .map_err(Status::from)?;
        fence.check().map_err(|_| Status::StaleEpoch)?;
        let handle = register_request(owner, host, plan, Some(destination))?;
        if !manual && let Err(error) = session_copy_check(owner, handle, token, revision) {
            let _ = session_copy_cancel(owner, handle);
            return Err(error);
        }
        out.write(handle);
        Ok(())
    })
}

fn register_request(
    owner: u64,
    host: Arc<CoreHost>,
    plan: SaveAsPlan,
    destination: Option<SaveAsDestination>,
) -> Result<u64, Status> {
    let owner_host = hosts().get(owner).map_err(Status::from)?;
    if !Arc::ptr_eq(&owner_host, &host) {
        return Err(Status::InvalidHandle);
    }
    let mut requests = SAVES_AS.lock().map_err(|_| Status::Internal)?;
    if requests.len() >= 16 {
        return Err(Status::ResourceLimit);
    }
    host.save_as_candidate(&plan).map_err(Status::from)?;
    let handle = allocate_handle().map_err(Status::from)?;
    let target = std::sync::OnceLock::new();
    if let Some(destination) = destination {
        let _ = target.set(destination);
    }
    requests.insert(
        handle,
        Arc::new(SaveAsContext {
            owner,
            host,
            plan,
            destination: target,
            io: Mutex::new(()),
            finished: Mutex::new(None),
            recovery_state: std::sync::OnceLock::new(),
            recovery_confirmed: std::sync::atomic::AtomicBool::new(false),
        }),
    );
    Ok(handle)
}

/// # Safety
/// Borrowed private scope, ID32/fingerprint32 and fresh credential slices follow
/// local contracts. Output is cleared first. No original write scope/session or
/// ciphertext output; only an opaque create-only candidate request is returned.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_save_as_prepare_recovery(
    owner: u64,
    source: u64,
    recovery: KlLocalScope,
    id: *const u8,
    expected: *const u8,
    p: *const u8,
    pl: usize,
    k: *const u8,
    kl: usize,
    flags: u32,
    out: *mut u64,
) -> u32 {
    unsafe {
        prepare_recovery_request(
            owner,
            Some(source),
            recovery,
            id,
            expected,
            BorrowedRecoveryCredentials {
                p,
                pl,
                k,
                kl,
                flags,
            },
            out,
        )
    }
}

/// # Safety
/// Same private-scope, exact observation and fresh-credential contract as the
/// source-bound recovery entry. Requires an empty host, reads no original file,
/// and creates only an opaque candidate for a new destination. Lock/shutdown,
/// cancellation or host reuse invalidates pending work before publication.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_save_as_prepare_detached_recovery(
    owner: u64,
    recovery: KlLocalScope,
    id: *const u8,
    expected: *const u8,
    p: *const u8,
    pl: usize,
    k: *const u8,
    kl: usize,
    flags: u32,
    out: *mut u64,
) -> u32 {
    unsafe {
        prepare_recovery_request(
            owner,
            None,
            recovery,
            id,
            expected,
            BorrowedRecoveryCredentials {
                p,
                pl,
                k,
                kl,
                flags,
            },
            out,
        )
    }
}

struct BorrowedRecoveryCredentials {
    p: *const u8,
    pl: usize,
    k: *const u8,
    kl: usize,
    flags: u32,
}
unsafe fn prepare_recovery_request(
    owner: u64,
    source: Option<u64>,
    recovery: KlLocalScope,
    id: *const u8,
    expected: *const u8,
    input: BorrowedRecoveryCredentials,
    out: *mut u64,
) -> u32 {
    let BorrowedRecoveryCredentials {
        p,
        pl,
        k,
        kl,
        flags,
    } = input;
    guard(|| unsafe {
        if out.is_null() {
            return Err(Status::InvalidArgument);
        }
        out.write(0);
        let host = host(owner)?;
        let id = identity(id)?;
        let expected = bytes(expected, 32, 32)?
            .try_into()
            .map_err(|_| Status::InvalidArgument)?;
        let credentials = credentials(p, pl, k, kl, flags)?;
        let (fd, fence) = scope(recovery)?;
        let state = RecoveryFileState::new(fd, id, &fence).map_err(storage)?;
        let store = state.bind(fd, &fence).map_err(storage)?;
        store
            .recover_transaction()
            .map_err(|e| fence.error(storage(e)))?;
        let blob = store.read().map_err(|e| fence.error(storage(e)))?;
        let codec = &vault_kdbx::EditableKdbxCodec;
        let plan = if let Some(source) = source {
            host.prepare_recovery_save_as(codec, source, id, &blob, expected, credentials)
        } else {
            host.prepare_detached_recovery_save_as(codec, id, &blob, expected, credentials)
        }
        .map_err(Status::from)?;
        fence.check().map_err(|_| Status::StaleEpoch)?;
        out.write(register_request(owner, host, plan, None)?);
        Ok(())
    })
}

/// # Safety
/// Live borrowed destination scope/name, set once before any creation. No file
/// namespace mutation occurs. Failed outer accessor must cancel this request.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_save_as_set_destination(
    owner: u64,
    handle: u64,
    destination: KlLocalScope,
    name: *const u8,
    len: usize,
) -> u32 {
    guard(|| unsafe {
        let c = get(owner, handle)?;
        let _io = c.io.try_lock().map_err(|_| Status::Conflict)?;
        if c.destination.get().is_some() {
            return Err(Status::Conflict);
        }
        c.host.save_as_candidate(&c.plan).map_err(Status::from)?;
        let name = text(name, len, 255)?;
        let (fd, fence) = scope(destination)?;
        let destination = SaveAsDestination::new(fd, name, &fence).map_err(failure)?;
        fence.check().map_err(|_| Status::StaleEpoch)?;
        c.destination
            .set(destination)
            .map_err(|_| Status::Conflict)?;
        Ok(())
    })
}

/// # Safety
/// Complete borrowed private recovery scope. After verified creation, close the
/// old session and archive only its exact accepted draft. Retry is idempotent;
/// a different/newer draft is retained. No original vault IO or plaintext output.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_save_as_finish(owner: u64, handle: u64, recovery: KlLocalScope) -> u32 {
    guard(|| {
        let c = get(owner, handle)?;
        let _io = c.io.try_lock().map_err(|_| Status::Conflict)?;
        let (fd, fence) = unsafe { scope(recovery)? };
        fence.check().map_err(|_| Status::StaleEpoch)?;
        let mut finished = c.finished.lock().map_err(|_| Status::Internal)?;
        if finished.is_none() || c.plan.is_manual_backup() {
            let proof = c.host.finish_save_as(&c.plan).map_err(Status::from)?;
            *finished = Some(FinishState {
                recovery: proof,
                fingerprint: None,
            });
        }
        let finished = finished.as_mut().ok_or(Status::Internal)?;
        let Some(proof) = &finished.recovery else {
            return Ok(());
        };
        if c.recovery_state.get().is_none() {
            let state = RecoveryFileState::new(fd, proof.source(), &fence).map_err(storage)?;
            c.recovery_state.set(state).map_err(|_| Status::Conflict)?;
        }
        let state = c.recovery_state.get().ok_or(Status::Internal)?;
        let store = state.bind(fd, &fence).map_err(storage)?;
        if finished.fingerprint.is_none() {
            let blob = store.read().map_err(|e| fence.error(storage(e)))?;
            if !proof.matches(&blob) {
                return Err(Status::Conflict);
            }
            finished.fingerprint = Some(blob.fingerprint());
        }
        store
            .retire(finished.fingerprint.ok_or(Status::Internal)?)
            .map_err(|e| fence.error(storage(e)))
    })
}

/// # Safety
/// Synchronous complete destination lease, no callback retention/reentry.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_save_as_create(
    owner: u64,
    handle: u64,
    destination: KlLocalScope,
) -> u32 {
    operate(owner, handle, destination, false)
}
/// # Safety
/// Explicit user-directed same-destination reconciliation under a fresh scope.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_save_as_reconcile(
    owner: u64,
    handle: u64,
    destination: KlLocalScope,
) -> u32 {
    operate(owner, handle, destination, true)
}
fn operate(owner: u64, handle: u64, scope_value: KlLocalScope, reconcile: bool) -> u32 {
    guard(|| {
        let c = get(owner, handle)?;
        let _io = c.io.try_lock().map_err(|_| Status::Conflict)?;
        let (fd, fence) = unsafe { scope(scope_value)? };
        let destination = c.destination.get().ok_or(Status::InvalidArgument)?;
        let result = if reconcile {
            destination.reconcile(&c.host, &c.plan, fd, &fence)
        } else {
            destination.create(&c.host, &c.plan, fd, &fence)
        };
        result.map(|_| ()).map_err(|e| fence.error(failure(e)))
    })
}
/// # Safety
/// Output is writable, nonaliasing u32; zeroed even when context is invalid.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_save_as_state(owner: u64, handle: u64, out: *mut u32) -> u32 {
    guard(|| {
        if out.is_null() {
            return Err(Status::InvalidArgument);
        }
        unsafe {
            out.write(0);
        }
        let c = get(owner, handle)?;
        let phase = c.host.save_as_phase(&c.plan).map_err(Status::from)?;
        unsafe {
            out.write(save_as_phase(phase));
        }
        Ok(())
    })
}
/// Called after an accessor failure or capability revocation, including after
/// inner success. No IO gate/Core session is needed to preserve uncertainty.
#[unsafe(no_mangle)]
pub extern "C" fn kl_save_as_scope_failed(owner: u64, handle: u64) -> u32 {
    guard(|| {
        let c = get(owner, handle)?;
        c.destination
            .get()
            .ok_or(Status::InvalidArgument)?
            .accessor_failed(&c.plan)
            .map_err(failure)
    })
}
#[unsafe(no_mangle)]
pub extern "C" fn kl_save_as_close(owner: u64, handle: u64) -> u32 {
    guard(|| {
        let c = get(owner, handle)?;
        if c.plan.session_copy_identity().is_some() {
            return session_copy_cancel(owner, handle);
        }
        if c.plan.recovery_copy_identity().is_some() {
            return recovery_copy_cancel(owner, handle);
        }
        c.host.cancel_save_as(&c.plan).map_err(Status::from)?;
        SAVES_AS
            .lock()
            .map_err(|_| Status::Internal)?
            .remove(&handle);
        Ok(())
    })
}

// Recovery authentication transports exact existing plans, never an alternate
// copy state. Both source-bound and detached origins exclude ordinary sessions.
pub(super) fn recovery_copy_check(
    owner: u64,
    request: u64,
    source: Option<(u64, u64)>,
    generation: u64,
) -> Result<u64, Status> {
    let c = get(owner, request)?;
    let Some(identity) = c.plan.recovery_copy_identity() else {
        return Err(Status::InvalidArgument);
    };
    if identity.source != source || identity.generation != generation {
        return Err(Status::StaleEpoch);
    }
    if !Arc::ptr_eq(&hosts().get(owner).map_err(Status::from)?, &c.host) {
        return Err(Status::InvalidHandle);
    }
    c.host.save_as_candidate(&c.plan).map_err(Status::from)?;
    Ok(identity.revision)
}
pub(super) fn recovery_copy_cancel(owner: u64, request: u64) -> Result<(), Status> {
    let c = {
        let mut requests = SAVES_AS.lock().map_err(|_| Status::Internal)?;
        let Some(c) = requests.get(&request) else {
            return Ok(());
        };
        if c.owner != owner || c.plan.recovery_copy_identity().is_none() {
            return Err(Status::InvalidHandle);
        }
        requests.remove(&request).ok_or(Status::Internal)?
    };
    super::recovery_mutation::remove_request(owner, request);
    super::output_scope::remove_recovery_request(owner, request);
    let _ = c.host.cancel_save_as(&c.plan);
    Ok(())
}

pub(super) fn recovery_copy_confirm(
    owner: u64,
    request: u64,
    source: Option<(u64, u64)>,
    generation: u64,
) -> Result<(), Status> {
    recovery_copy_check(owner, request, source, generation)?;
    get(owner, request)?
        .recovery_confirmed
        .store(true, std::sync::atomic::Ordering::SeqCst);
    Ok(())
}
pub(super) fn recovery_copy_execution_check(
    owner: u64,
    request: u64,
    source: u64,
) -> Result<u64, Status> {
    let c = get(owner, request)?;
    if !c
        .recovery_confirmed
        .load(std::sync::atomic::Ordering::SeqCst)
    {
        return Err(Status::Conflict);
    }
    let identity = c
        .plan
        .recovery_copy_identity()
        .ok_or(Status::InvalidArgument)?;
    if identity.source.map_or(0, |(id, _)| id) != source {
        return Err(Status::StaleEpoch);
    }
    recovery_copy_check(owner, request, identity.source, identity.generation)
}
pub(super) fn recovery_copy_destination(
    owner: u64,
    request: u64,
    source: u64,
    revision: u64,
    scope: KlLocalScope,
    name: &str,
) -> Result<(), Status> {
    if recovery_copy_execution_check(owner, request, source)? != revision {
        return Err(Status::Conflict);
    }
    let c = get(owner, request)?;
    if let Some(destination) = c.destination.get() {
        if destination.basename() != name {
            return Err(Status::InvalidArgument);
        }
        return Ok(());
    }
    backup_read::raw_status(unsafe {
        kl_save_as_set_destination(owner, request, scope, name.as_ptr(), name.len())
    })
}
pub(super) fn recovery_copy_finalization<T>(
    owner: u64,
    request: u64,
    action: impl FnOnce() -> T,
) -> Result<T, Status> {
    let c = get(owner, request)?;
    if !c
        .recovery_confirmed
        .load(std::sync::atomic::Ordering::SeqCst)
    {
        return Err(Status::Conflict);
    }
    if !Arc::ptr_eq(&hosts().get(owner).map_err(Status::from)?, &c.host) {
        return Err(Status::InvalidHandle);
    }
    c.host
        .recovery_copy_finalization(&c.plan, action)
        .map_err(Status::from)
}
pub(super) fn recovery_copy_completion_identity(
    owner: u64,
    request: u64,
    source: u64,
    revision: u64,
) -> Result<(), Status> {
    let c = get(owner, request)?;
    let identity = c
        .plan
        .recovery_copy_identity()
        .ok_or(Status::InvalidArgument)?;
    if identity.source.map_or(0, |(id, _)| id) != source || identity.revision != revision {
        return Err(Status::StaleEpoch);
    }
    recovery_copy_finalization(owner, request, || ())
}
/// A lost typed success DTO leaves Created. Reconciliation must still verify
/// the destination, never return success merely from a cached phase.
pub(super) fn copy_reconcile_after_lost_receipt(owner: u64, request: u64) -> Result<(), Status> {
    let c = get(owner, request)?;
    let _io = c.io.try_lock().map_err(|_| Status::Conflict)?;
    c.host.save_as_candidate(&c.plan).map_err(Status::from)?;
    if c.host.save_as_phase(&c.plan).map_err(Status::from)? == SaveAsPhase::Created {
        c.destination
            .get()
            .ok_or(Status::InvalidArgument)?
            .accessor_failed(&c.plan)
            .map_err(failure)?;
    }
    Ok(())
}

pub(super) fn any_copy_finalization<T>(
    owner: u64,
    request: u64,
    action: impl FnOnce() -> T,
) -> Result<T, Status> {
    let c = get(owner, request)?;
    if c.plan.session_copy_identity().is_some() {
        session_copy_finalization(owner, request, action)
    } else {
        recovery_copy_finalization(owner, request, action)
    }
}

// Ordinary session-copy admission is deliberately distinct from every backup
// and recovery plan. The existing plan remains the only lifecycle authority.
pub(super) fn session_copy_check(
    owner: u64,
    request: u64,
    token: SessionToken,
    revision: u64,
) -> Result<(), Status> {
    let c = get(owner, request)?;
    if c.plan.session_copy_identity() != Some((token, revision)) {
        return Err(Status::StaleEpoch);
    }
    if !Arc::ptr_eq(&hosts().get(owner).map_err(Status::from)?, &c.host) {
        return Err(Status::InvalidHandle);
    }
    c.host.save_as_candidate(&c.plan).map_err(Status::from)?;
    Ok(())
}
pub(super) fn session_copy_name_matches(
    owner: u64,
    request: u64,
    name: &str,
) -> Result<(), Status> {
    let c = get(owner, request)?;
    if c.plan.session_copy_identity().is_none()
        || c.destination.get().is_none_or(|d| d.basename() != name)
    {
        return Err(Status::InvalidArgument);
    }
    Ok(())
}

pub(super) fn session_copy_finalization_check(owner: u64, request: u64) -> Result<(), Status> {
    session_copy_finalization(owner, request, || ())
}
pub(super) fn session_copy_finalization<T>(
    owner: u64,
    request: u64,
    action: impl FnOnce() -> T,
) -> Result<T, Status> {
    let c = get(owner, request)?;
    if !Arc::ptr_eq(&hosts().get(owner).map_err(Status::from)?, &c.host) {
        return Err(Status::InvalidHandle);
    }
    c.host
        .session_copy_finalization(&c.plan, action)
        .map_err(Status::from)
}
pub(super) fn session_copy_completion_identity(
    owner: u64,
    request: u64,
    token: SessionToken,
    revision: u64,
) -> Result<(), Status> {
    let c = get(owner, request)?;
    if c.plan.session_copy_identity() != Some((token, revision)) {
        return Err(Status::StaleEpoch);
    }
    session_copy_finalization_check(owner, request)
}

pub(super) fn session_copy_cancel(owner: u64, request: u64) -> Result<(), Status> {
    let c = {
        let mut requests = SAVES_AS.lock().map_err(|_| Status::Internal)?;
        let Some(c) = requests.get(&request) else {
            return Ok(());
        };
        if c.owner != owner || c.plan.session_copy_identity().is_none() {
            return Err(Status::InvalidHandle);
        }
        requests.remove(&request).ok_or(Status::Internal)?
    };
    super::recovery_mutation::remove_request(owner, request);
    // Exact removal precedes best-effort cancellation, so lock/shutdown cannot
    // strand ciphertext quota or make cancellation touch a newer request.
    let _ = c.host.cancel_save_as(&c.plan);
    Ok(())
}

// Narrow typed manual-backup access: the existing SaveAsPlan remains the only
// candidate/publication state. No second encrypted candidate or phase cache.
pub(super) fn manual_check(
    owner: u64,
    request: u64,
    token: SessionToken,
    revision: u64,
) -> Result<(), Status> {
    let c = get(owner, request)?;
    if c.plan.manual_backup_identity() != Some((token, revision)) {
        return Err(Status::StaleEpoch);
    }
    if !Arc::ptr_eq(&hosts().get(owner).map_err(Status::from)?, &c.host) {
        return Err(Status::InvalidHandle);
    }
    c.host.save_as_candidate(&c.plan).map_err(Status::from)?;
    Ok(())
}
pub(super) fn manual_finish(owner: u64, request: u64) -> Result<(), Status> {
    let c = get(owner, request)?;
    let _io = c.io.try_lock().map_err(|_| Status::Conflict)?;
    if !c.plan.is_manual_backup() {
        return Err(Status::InvalidArgument);
    }
    c.host.finish_save_as(&c.plan).map_err(Status::from)?;
    Ok(())
}
pub(super) fn manual_cancel(owner: u64, request: u64) -> Result<(), Status> {
    let c = {
        let mut requests = SAVES_AS.lock().map_err(|_| Status::Internal)?;
        let Some(c) = requests.get(&request) else {
            return Ok(());
        };
        if c.owner != owner || !c.plan.is_manual_backup() {
            return Err(Status::InvalidHandle);
        }
        requests.remove(&request).ok_or(Status::Internal)?
    };
    // Removal releases quota even if lifecycle already revoked the Core plan.
    let _ = c.host.cancel_save_as(&c.plan);
    Ok(())
}

pub(super) fn manual_name_matches(owner: u64, request: u64, name: &str) -> Result<(), Status> {
    let c = get(owner, request)?;
    if !c.plan.is_manual_backup() || c.destination.get().is_none_or(|d| d.basename() != name) {
        return Err(Status::InvalidArgument);
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    fn session_copy_fixture() -> (u64, Arc<CoreHost>, SessionToken) {
        let mut db = keepass::db::Database::new();
        db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        let mut bytes = Vec::new();
        db.save(
            &mut bytes,
            keepass::DatabaseKey::new().with_password("fixture-only"),
        )
        .unwrap();
        let owner = hosts().create().unwrap();
        let host = hosts().get(owner).unwrap();
        let source = host.source_create().unwrap();
        let read = host.source_read_begin(source).unwrap();
        host.source_read_publish(read, &bytes).unwrap();
        let token = host
            .unlock_source(
                &vault_kdbx::EditableKdbxCodec,
                source,
                UnlockCredentials {
                    password: Some("fixture-only"),
                    keyfile: None,
                },
            )
            .unwrap();
        (owner, host, token)
    }
    #[test]
    fn ordinary_session_copy_exact_identity_and_idempotent_late_cancel() {
        let _gate = ABI_TEST_GATE.lock().unwrap_or_else(|e| e.into_inner());
        let (owner, host, token) = session_copy_fixture();
        let request = register_request(
            owner,
            host.clone(),
            host.prepare_save_as(token, 0).unwrap(),
            None,
        )
        .unwrap();
        session_copy_check(owner, request, token, 0).unwrap();
        assert!(session_copy_check(owner + 1, request, token, 0).is_err());
        assert!(
            session_copy_check(
                owner,
                request,
                SessionToken {
                    epoch: token.epoch + 1,
                    ..token
                },
                0
            )
            .is_err()
        );
        assert!(
            session_copy_check(
                owner,
                request,
                SessionToken {
                    handle: token.handle + 1,
                    ..token
                },
                0
            )
            .is_err()
        );
        assert!(session_copy_check(owner, request, token, 1).is_err());
        assert!(session_copy_cancel(owner + 1, request).is_err());
        session_copy_check(owner, request, token, 0).unwrap();
        let backup = register_request(
            owner,
            host.clone(),
            host.prepare_manual_backup(token, 0).unwrap(),
            None,
        )
        .unwrap();
        assert!(session_copy_check(owner, backup, token, 0).is_err());
        assert!(session_copy_cancel(owner, backup).is_err());
        manual_check(owner, backup, token, 0).unwrap();
        // Core lock invalidates the plan but does not remove the native request;
        // exact cancellation must still release it and leave another plan alone.
        host.lock_all().unwrap();
        assert!(session_copy_check(owner, request, token, 0).is_err());
        let mut phase = u32::MAX;
        assert_eq!(unsafe { kl_save_as_state(owner, request, &mut phase) }, 0);
        assert_eq!(phase, 0); // Progress only; the revoked candidate remains inaccessible.
        assert!(
            host.save_as_candidate(&get(owner, request).unwrap().plan)
                .is_err()
        );
        assert_eq!(kl_save_as_close(owner, request), 0);
        session_copy_cancel(owner, request).unwrap();
        assert!(get(owner, request).is_err());
        assert_ne!(unsafe { kl_save_as_state(owner, request, &mut phase) }, 0);
        assert_eq!(phase, 0);
        assert!(get(owner, backup).is_ok());
        manual_cancel(owner, backup).unwrap();
        crate::kl_host_destroy(owner);
    }
    #[test]
    fn failed_requests_clear_outputs_and_cannot_use_foreign_or_closed_handles() {
        let _gate = ABI_TEST_GATE.lock().unwrap_or_else(|e| e.into_inner());
        let scope = KlLocalScope {
            descriptor: -1,
            reserved: 0,
            callbacks: KlLocalCallbacks {
                context: std::ptr::null_mut(),
                check: None,
                publish: None,
                io_denied: None,
            },
        };
        let mut out = 91;
        let mut state = 91;
        unsafe {
            assert_ne!(
                kl_save_as_prepare(
                    0,
                    KlSessionToken {
                        handle: 1,
                        epoch: 1
                    },
                    0,
                    scope,
                    b"synthetic.kdbx".as_ptr(),
                    14,
                    &mut out
                ),
                0
            );
            assert_eq!(out, 0);
            out = 91;
            assert_ne!(
                kl_manual_backup_prepare(
                    0,
                    KlSessionToken {
                        handle: 1,
                        epoch: 1
                    },
                    0,
                    scope,
                    b"synthetic.kdbx".as_ptr(),
                    14,
                    &mut out
                ),
                0
            );
            assert_eq!(out, 0);

            assert_ne!(kl_save_as_state(0, 1, &mut state), 0);
            assert_eq!(state, 0);
            assert_ne!(
                kl_save_as_prepare(
                    0,
                    KlSessionToken {
                        handle: 1,
                        epoch: 1
                    },
                    0,
                    scope,
                    std::ptr::null(),
                    0,
                    std::ptr::null_mut()
                ),
                0
            );
            assert_ne!(kl_save_as_create(0, 1, scope), 0);
            let mut recovery_request = 99;
            assert_ne!(
                kl_save_as_prepare_recovery(
                    0,
                    1,
                    scope,
                    std::ptr::null(),
                    std::ptr::null(),
                    std::ptr::null(),
                    0,
                    std::ptr::null(),
                    0,
                    0,
                    &mut recovery_request
                ),
                0
            );
            assert_eq!(recovery_request, 0);
            recovery_request = 99;
            assert_ne!(
                kl_save_as_prepare_detached_recovery(
                    0,
                    scope,
                    std::ptr::null(),
                    std::ptr::null(),
                    std::ptr::null(),
                    0,
                    std::ptr::null(),
                    0,
                    0,
                    &mut recovery_request
                ),
                0
            );
            assert_eq!(recovery_request, 0);
            assert_ne!(
                kl_save_as_prepare_detached_recovery(
                    0,
                    scope,
                    std::ptr::null(),
                    std::ptr::null(),
                    std::ptr::null(),
                    0,
                    std::ptr::null(),
                    0,
                    0,
                    std::ptr::null_mut()
                ),
                0
            );
            assert_ne!(
                kl_save_as_prepare_recovery(
                    0,
                    1,
                    scope,
                    std::ptr::null(),
                    std::ptr::null(),
                    std::ptr::null(),
                    0,
                    std::ptr::null(),
                    0,
                    0,
                    std::ptr::null_mut()
                ),
                0
            );
            assert_ne!(
                kl_save_as_set_destination(0, 1, scope, b"synthetic.kdbx".as_ptr(), 14),
                0
            );
            assert_ne!(kl_save_as_reconcile(0, 1, scope), 0);
            assert_ne!(kl_save_as_finish(0, 1, scope), 0);
        }
        assert_ne!(kl_save_as_close(0, 1), 0);
        assert_ne!(kl_save_as_scope_failed(0, 1), 0);
    }
}
