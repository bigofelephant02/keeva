//! Typed product coordination over Core-owned configuration and source attempts.
use crate::api::{
    BridgeQuickUnlockError as Error, BridgeQuickUnlockState as View, BridgeUnlockError,
    BridgeVaultUnlock,
};
use crate::protected_keychain::{
    ProtectedKeychainProvider,
    registration::{self, SourceKeychain},
    workspace::{self, QuickSourceWorkspace},
};
use std::{
    collections::BTreeMap,
    sync::{Arc, Mutex, OnceLock},
};
use vault_application::{CoreHost, SessionToken, VaultCodec, quick_unlock::*};
use vault_domain::CoreError;
fn error(value: CoreError) -> Error {
    match value {
        CoreError::InvalidArgument => Error::InvalidArgument,
        CoreError::InvalidHandle => Error::InvalidHandle,
        CoreError::Locked => Error::Locked,
        CoreError::StaleEpoch => Error::StaleEpoch,
        CoreError::AuthenticationFailed => Error::AuthenticationFailed,
        CoreError::InvalidDatabase => Error::InvalidDatabase,
        CoreError::InvalidKeyFile => Error::InvalidKeyFile,
        CoreError::UnsupportedFormat => Error::UnsupportedFormat,
        CoreError::Conflict => Error::Conflict,
        CoreError::NotFound => Error::NotFound,
        CoreError::ResourceLimit => Error::ResourceLimit,
        CoreError::Internal => Error::Internal,
    }
}
fn unlock_error(value: BridgeUnlockError) -> Error {
    match value {
        BridgeUnlockError::InvalidArgument => Error::InvalidArgument,
        BridgeUnlockError::InvalidHandle => Error::InvalidHandle,
        BridgeUnlockError::Locked => Error::Locked,
        BridgeUnlockError::StaleEpoch => Error::StaleEpoch,
        BridgeUnlockError::AuthenticationFailed => Error::AuthenticationFailed,
        BridgeUnlockError::InvalidDatabase => Error::InvalidDatabase,
        BridgeUnlockError::InvalidKeyFile => Error::InvalidKeyFile,
        BridgeUnlockError::UnsupportedFormat => Error::UnsupportedFormat,
        BridgeUnlockError::Conflict => Error::Conflict,
        BridgeUnlockError::NotFound => Error::NotFound,
        BridgeUnlockError::ResourceLimit => Error::ResourceLimit,
        BridgeUnlockError::Internal => Error::Internal,
    }
}
fn quick_error(value: QuickUnlockError) -> Error {
    match value {
        QuickUnlockError::Core(e) => error(e),
        QuickUnlockError::AuthenticationFailed(QuickUnlockRevocation::Disabled) => {
            Error::AuthenticationFailed
        }
        QuickUnlockError::AuthenticationFailed(QuickUnlockRevocation::PersistenceUncertain) => {
            Error::Uncertain
        }
        QuickUnlockError::Platform(QuickUnlockReadOutcome::Cancelled) => Error::Cancelled,
        QuickUnlockError::Platform(QuickUnlockReadOutcome::Unavailable) => Error::Unavailable,
        QuickUnlockError::Platform(QuickUnlockReadOutcome::Foreign) => Error::AuthenticationFailed,
        _ => Error::Uncertain,
    }
}
fn binding(
    host: &CoreHost,
    source: u64,
    token: SessionToken,
) -> Result<EnrollmentBinding, CoreError> {
    let revision = host.session_revision(token)?;
    let snapshot = host.host_snapshot()?;
    if !snapshot.sessions.iter().any(|s| {
        s.handle == token.handle && s.epoch == token.epoch && s.source == Some(source) && s.unlocked
    }) {
        return Err(CoreError::StaleEpoch);
    }
    Ok(EnrollmentBinding {
        source,
        token,
        revision,
    })
}
fn committed(
    workspace: &QuickSourceWorkspace,
    row: EnrollmentConfigurationRecord,
) -> Result<bool, CoreError> {
    let rows = workspace.journal().load()?;
    if rows.len() > 64 {
        return Err(CoreError::ResourceLimit);
    }
    let mut seen = std::collections::BTreeSet::new();
    let mut found = false;
    for record in rows {
        if !seen.insert(record.intent().record().identifier()) {
            return Err(CoreError::Conflict);
        }
        let i = record.intent();
        if Some(i.record()) == row.record() {
            if i.source() != row.source()
                || Some(i.ownership()) != row.ownership()
                || i.credential_version() != row.credential_version()
                || record.phase() != EnrollmentJournalPhase::Committed
            {
                return Err(CoreError::Conflict);
            }
            found = true;
        }
    }
    Ok(found)
}
pub(crate) fn query(
    owner: u64,
    source: u64,
    session: Option<u64>,
    epoch: Option<u64>,
) -> Result<View, Error> {
    let token = match (session, epoch) {
        (None, None) => None,
        (Some(handle), Some(epoch)) => Some(SessionToken { handle, epoch }),
        _ => return Err(Error::InvalidArgument),
    };
    let host = crate::hosts().get(owner).map_err(error)?;
    let active = token
        .map(|t| binding(&host, source, t))
        .transpose()
        .map_err(error)?;
    #[cfg(windows)]
    if matches!(workspace::get(owner, source), Err(CoreError::NotFound)) {
        if !host
            .host_snapshot()
            .map_err(error)?
            .sources
            .iter()
            .any(|entry| entry.handle == source)
        {
            return Err(Error::StaleEpoch);
        }
        return Ok(View {
            host: owner,
            source,
            enabled: false,
            can_enable: false,
            can_disable: false,
            can_authenticate: false,
        });
    }
    let workspace = workspace::ensure_cold_ready(owner, source).map_err(error)?;
    let config = workspace.configuration();
    config.refresh().map_err(error)?;
    let row = config.current(workspace.stable_identity()).map_err(error)?;
    let enabled = config
        .is_enabled(workspace.stable_identity())
        .map_err(error)?
        && match row {
            Some(row) => committed(&workspace, row).map_err(error)?,
            None => false,
        };
    let can_enable = match active {
        Some(binding) => host.enrollment_eligible(binding).map_err(error)?,
        None => false,
    };
    Ok(View {
        host: owner,
        source,
        enabled,
        can_enable: !enabled && can_enable,
        can_disable: active.is_some()
            && row.is_some_and(|r| r.phase() != EnrollmentConfigurationPhase::Disabled),
        can_authenticate: enabled,
    })
}
struct Entropy;
impl vault_application::password::PasswordEntropy for Entropy {
    fn fill(&self, bytes: &mut [u8]) -> Result<(), CoreError> {
        getrandom::fill(bytes).map_err(|_| CoreError::Internal)
    }
}
struct State {
    request: Option<EnrollmentRequest>,
    cancelled: bool,
    committing_disable: bool,
    done: bool,
    accepted: bool,
    retirement: Retirement,
}
#[derive(Clone, Copy, PartialEq, Eq)]
enum Retirement { Active, Pending, Running }
struct Operation {
    owner: u64,
    source: u64,
    ticket: u64,
    presentation: Option<String>,
    host: Arc<CoreHost>,
    workspace: Arc<QuickSourceWorkspace>,
    port: Arc<SourceKeychain>,
    state: Mutex<State>,
}
type OperationMap = BTreeMap<(u64, u64), Arc<Operation>>;
type CancelledThrough = BTreeMap<(u64, u64), u64>;
static OPERATIONS: OnceLock<Mutex<OperationMap>> = OnceLock::new();
static CANCELLED: OnceLock<Mutex<CancelledThrough>> = OnceLock::new();
fn cancelled() -> &'static Mutex<CancelledThrough> {
    CANCELLED.get_or_init(Mutex::default)
}
fn operations() -> &'static Mutex<OperationMap> {
    OPERATIONS.get_or_init(Mutex::default)
}
fn check_start(
    all: &OperationMap,
    key: (u64, u64),
    ticket: u64,
) -> Result<Option<Arc<Operation>>, Error> {
    if cancelled()
        .lock()
        .map_err(|_| Error::Internal)?
        .get(&key)
        .is_some_and(|through| ticket <= *through)
    {
        return Err(Error::Cancelled);
    }
    let previous = all.get(&key);
    if let Some(old) = previous {
        let state = old.state.lock().map_err(|_| Error::Internal)?;
        if !state.done || state.retirement != Retirement::Active || old.ticket >= ticket {
            return Err(Error::Conflict);
        }
    } else if all.len() >= 64 {
        return Err(Error::ResourceLimit);
    }
    Ok(previous.cloned())
}

fn start(owner: u64, source: u64, ticket: u64, presentation: Option<&str>) -> Result<Arc<Operation>, Error> {
    if ticket == 0 {
        return Err(Error::InvalidArgument);
    }
    crate::settings_flow::with_live_window(presentation, || Ok(()))?;
    let key = (owner, source);
    let previous = {
        let all = operations().lock().map_err(|_| Error::Internal)?;
        check_start(&all, key, ticket)?
    };
    let workspace = workspace::ensure_cold_ready(owner, source).map_err(error)?;
    let host = crate::hosts().get(owner).map_err(error)?;
    if let Some(previous) = previous {
        let state = previous.state.lock().map_err(|_| Error::Internal)?;
        let retry = state.done && !state.accepted;
        drop(state);
        if retry {
            abort(&previous).map_err(|_| Error::Uncertain)?;
        }
    }
    let port = registration::operation(owner, source).map_err(error)?;
    let op = Arc::new(Operation {
        owner,
        source,
        ticket,
        presentation: presentation.map(str::to_owned),
        host,
        workspace,
        port,
        state: Mutex::new(State {
            request: None,
            cancelled: false,
            committing_disable: false,
            done: false,
            accepted: false,
            retirement: Retirement::Active,
        }),
    });
    let mut all = operations().lock().map_err(|_| Error::Internal)?;
    check_start(&all, key, ticket)?;
    all.insert(key, op.clone());
    Ok(op)
}
fn current(op: &Operation) -> Result<(), Error> {
    crate::settings_flow::with_live_window(op.presentation.as_deref(), || Ok(()))?;
    let state = op.state.lock().map_err(|_| Error::Internal)?;
    if state.cancelled {
        return Err(Error::Cancelled);
    }
    drop(state);
    let ws = workspace::ensure_cold_ready(op.owner, op.source).map_err(error)?;
    if !Arc::ptr_eq(&ws, &op.workspace) {
        return Err(Error::StaleEpoch);
    }
    Ok(())
}
fn abort(op: &Operation) -> Result<(), Error> {
    op.port.cancel();
    let request = op.state.lock().map_err(|_| Error::Internal)?.request;
    if let Some(request) = request {
        op.host
            .enrollment_abort_owned(request, op.workspace.configuration())
            .map_err(error)?;
    }
    Ok(())
}
pub(crate) fn cancel(owner: u64, source: u64, ticket: u64) -> Result<(), Error> {
    if ticket == 0 {
        return Err(Error::InvalidArgument);
    }
    let active = crate::hosts()
        .get(owner)
        .ok()
        .and_then(|host| host.host_snapshot().ok())
        .is_some_and(|snapshot| snapshot.sources.iter().any(|s| s.handle == source));
    if !active {
        return Ok(());
    }
    let op = {
        let all = operations().lock().map_err(|_| Error::Internal)?;
        let key = (owner, source);
        let existing = all.get(&key);
        if existing.is_some_and(|op| op.ticket > ticket) {
            return Ok(());
        }
        let op = existing.filter(|op| op.ticket == ticket).cloned();
        let mut state = op
            .as_ref()
            .map(|op| op.state.lock().map_err(|_| Error::Internal))
            .transpose()?;
        if let Some(state) = &state {
            if state.done && state.accepted {
                return Ok(());
            }
            if state.committing_disable && !state.done {
                return Err(Error::Uncertain);
            }
        }
        let mut cancelled = cancelled().lock().map_err(|_| Error::Internal)?;
        if cancelled.len() >= 128 && !cancelled.contains_key(&key) {
            return Err(Error::ResourceLimit);
        }
        // Tickets increase within a source. Older queued starts cannot overtake
        // this cancellation, but an already running operation is matched exactly.
        let through = cancelled.entry(key).or_default();
        *through = (*through).max(ticket);
        if let Some(state) = state.as_mut() {
            state.cancelled = true;
        }
        drop(state);
        op
    };
    let Some(op) = op else {
        return Ok(());
    };
    abort(&op).map_err(|_| Error::Uncertain)
}
pub(crate) fn cancel_window_prompt(presentation: &str) {
    let ports = operations()
        .lock()
        .map(|all| {
            all.values()
                .filter(|op| op.presentation.as_deref() == Some(presentation))
                .filter_map(|op| {
                    let mut state = op.state.lock().ok()?;
                    if state.done || state.committing_disable {
                        return None;
                    }
                    state.cancelled = true;
                    Some(op.port.clone())
                })
                .collect::<Vec<_>>()
        })
        .unwrap_or_default();
    // Window visibility is already revoked. Keep system calls outside both
    // registries; the worker withdraws its own enrollment and journals cleanup.
    for port in ports {
        port.cancel();
    }
}

pub(crate) fn clear(owner: Option<u64>, source: Option<u64>) {
    clear_with(owner, source, |op| {
        let _ = std::thread::Builder::new().spawn(move || retire_pending(&op));
    });
}

fn clear_with(owner: Option<u64>, source: Option<u64>, mut schedule: impl FnMut(Arc<Operation>)) {
    let removed = if let Ok(mut all) = operations().lock() {
        if let Ok(mut cancelled) = cancelled().lock() {
            cancelled.retain(|(h, s), _| {
                !(owner.is_none_or(|v| v == *h) && source.is_none_or(|v| v == *s))
            });
        }
        let keys: Vec<_> = all
            .keys()
            .filter(|(h, s)| owner.is_none_or(|v| v == *h) && source.is_none_or(|v| v == *s))
            .copied()
            .collect();
        keys.into_iter().filter_map(|key| {
            let op = all.get(&key)?.clone();
            let mut state = op.state.lock().ok()?;
            if state.done && state.accepted {
                all.remove(&key);
                return None;
            }
            if state.retirement != Retirement::Active {
                return None;
            }
            state.cancelled = true;
            state.retirement = Retirement::Pending;
            drop(state);
            Some(op)
        }).collect::<Vec<_>>()
    } else {
        vec![]
    };
    for op in removed {
        // Revoke interactive delivery now; durable compensation stays off the
        // native UI thread. An unscheduled operation remains in the registry.
        op.port.cancel();
        schedule(op);
    }
}

fn retire_pending(op: &Arc<Operation>) {
    let Ok(mut state) = op.state.lock() else { return; };
    if state.retirement != Retirement::Pending { return; }
    state.retirement = Retirement::Running;
    drop(state);
    if matches!(abort(op), Ok(()) | Err(Error::InvalidHandle)) {
        if let Ok(mut all) = operations().lock() {
            let key = (op.owner, op.source);
            if all.get(&key).is_some_and(|current| Arc::ptr_eq(current, op)) {
                all.remove(&key);
            }
        }
    } else if let Ok(mut state) = op.state.lock() {
        state.retirement = Retirement::Pending;
    }
}

pub(crate) fn retry_pending_retirements() {
    let Ok(all) = operations().lock() else { return; };
    let pending = all.values().cloned().collect::<Vec<_>>();
    drop(all);
    for op in pending { retire_pending(&op); }
}
#[cfg(test)]
thread_local! {static ENABLE_STAGE:std::cell::Cell<&'static str>=const{std::cell::Cell::new("not-started")};}
pub(crate) fn enable(
    owner: u64,
    source: u64,
    session: u64,
    epoch: u64,
    ticket: u64,
    presentation: Option<&str>,
) -> Result<View, Error> {
    #[cfg(test)]
    ENABLE_STAGE.with(|stage| stage.set("start"));
    let op = start(owner, source, ticket, presentation)?;
    let result = (|| {
        current(&op)?;
        let token = SessionToken {
            handle: session,
            epoch,
        };
        #[cfg(test)]
        ENABLE_STAGE.with(|stage| stage.set("eligibility"));
        let bound = binding(&op.host, source, token).map_err(error)?;
        let config = op.workspace.configuration();
        config.refresh().map_err(error)?;
        if !op.host.enrollment_eligible(bound).map_err(error)? {
            return Err(Error::Conflict);
        }
        let version = config
            .current(op.workspace.stable_identity())
            .map_err(error)?
            .map_or(1, |r| r.credential_version());
        #[cfg(test)]
        ENABLE_STAGE.with(|stage| stage.set("prepare"));
        let request = op
            .host
            .enrollment_prepare_persistent(
                bound,
                op.workspace.stable_identity(),
                version,
                &Entropy,
                op.workspace.journal(),
            )
            .map_err(error)?;
        op.state.lock().map_err(|_| Error::Internal)?.request = Some(request);
        current(&op)?;
        let provider = Arc::new(ProtectedKeychainProvider::new(op.port.clone()));
        #[cfg(test)]
        ENABLE_STAGE.with(|stage| stage.set("readback"));
        match op
            .host
            .enrollment_dispatch(request, provider)
            .map_err(error)?
        {
            EnrollmentStoreOutcome::Verified => {}
            EnrollmentStoreOutcome::Cancelled => return Err(Error::Cancelled),
            EnrollmentStoreOutcome::Foreign => return Err(Error::Conflict),
            _ => return Err(Error::Uncertain),
        }
        current(&op)?;
        #[cfg(test)]
        ENABLE_STAGE.with(|stage| stage.set("finish"));
        op.host.enrollment_finish(request).map_err(error)?;
        current(&op)?;
        #[cfg(test)]
        ENABLE_STAGE.with(|stage| stage.set("configure"));
        crate::settings_flow::with_live_window(op.presentation.as_deref(), || {
            op.host.configuration_enable(request).map_err(error)
        })?;
        #[cfg(test)]
        ENABLE_STAGE.with(|stage| stage.set("query"));
        let view = query(owner, source, Some(session), Some(epoch))?;
        if !view.enabled {
            return Err(Error::Uncertain);
        }
        publish_configuration_result(owner, source, token, ticket, view)
    })();
    if result.is_err() {
        let cleanup = abort(&op);
        op.state.lock().map_err(|_| Error::Internal)?.done = true;
        if cleanup.is_err() {
            return Err(Error::Uncertain);
        }
    }
    result
}
pub(crate) fn disable(
    owner: u64,
    source: u64,
    session: u64,
    epoch: u64,
    ticket: u64,
    presentation: Option<&str>,
) -> Result<View, Error> {
    let op = start(owner, source, ticket, presentation)?;
    let result = (|| {
        current(&op)?;
        crate::settings_flow::with_live_window(op.presentation.as_deref(), || {
            let mut state = op.state.lock().map_err(|_| Error::Internal)?;
            if state.cancelled {
                return Err(Error::Cancelled);
            }
            // Once admitted, only the durable result can settle the transaction.
            state.committing_disable = true;
            Ok(())
        })?;
        let token = SessionToken { handle: session, epoch };
        op.host.configuration_disable(source, token).map_err(error)?;
        let view = query(owner, source, Some(session), Some(epoch))?;
        if view.enabled {
            return Err(Error::Uncertain);
        }
        publish_configuration_result(owner, source, token, ticket, view)
    })();
    if result.is_err() {
        op.state.lock().map_err(|_| Error::Internal)?.done = true;
    }
    result
}

pub(crate) fn publish_configuration_result(
    owner: u64,
    source: u64,
    token: SessionToken,
    ticket: u64,
    view: View,
) -> Result<View, Error> {
    #[cfg(test)]
    if let Some(hook) = BEFORE_CONFIGURATION_RESULT.with(|hook| hook.borrow_mut().take()) {
        hook()?;
    }
    let op = operations().lock().map_err(|_| Error::Internal)?
        .get(&(owner, source))
        .filter(|op| op.ticket == ticket)
        .cloned()
        .ok_or(Error::StaleEpoch)?;
    let committed_disable = op.state.lock().map_err(|_| Error::Internal)?.committing_disable;
    let presentation = if committed_disable { None } else { op.presentation.as_deref() };
    crate::settings_flow::with_live_window(presentation, || {
        crate::hosts().get(owner).map_err(error)?
            .publish_session_metadata(token, None, || {
                let all = operations().lock().map_err(|_| CoreError::Internal)?;
                let op = all.get(&(owner, source))
                    .filter(|op| op.ticket == ticket)
                    .ok_or(CoreError::StaleEpoch)?;
                let mut state = op.state.lock().map_err(|_| CoreError::Internal)?;
                if state.cancelled {
                    return Err(CoreError::StaleEpoch);
                }
                state.done = true;
                state.accepted = true;
                Ok(view)
            })
            .map_err(error)
    })
}

#[cfg(test)]
thread_local! {
    static BEFORE_CONFIGURATION_RESULT: std::cell::RefCell<Option<Box<dyn FnOnce() -> Result<(), Error>>>> =
        const { std::cell::RefCell::new(None) };
}
struct FallbackCodec {
    editable: bool,
}
impl VaultCodec for FallbackCodec {
    fn unlock(
        &self,
        _: &[u8],
        _: &str,
    ) -> Result<Box<dyn vault_application::VaultDocument>, CoreError> {
        Err(CoreError::UnsupportedFormat)
    }
    fn unlock_with_password_digest(
        &self,
        bytes: &[u8],
        factor: &[u8],
    ) -> Result<Box<dyn vault_application::VaultDocument>, CoreError> {
        if self.editable {
            match vault_kdbx::EditableKdbxCodec.unlock_with_password_digest(bytes, factor) {
                Err(CoreError::UnsupportedFormat) => {}
                value => return value,
            }
        }
        vault_kdbx::KdbxCodec.unlock_with_password_digest(bytes, factor)
    }
}
pub(crate) fn authenticate(
    owner: u64,
    source: u64,
    editable: bool,
    attempt: u64,
) -> Result<BridgeVaultUnlock, Error> {
    #[cfg(all(windows, feature = "windows-local-write"))]
    let editable = editable && crate::document_entry::windows_source_can_write(owner, source);
    let workspace = workspace::ensure_cold_ready(owner, source).map_err(error)?;
    let port = registration::operation(owner, source).map_err(error)?;
    let cancel = port.clone();
    let provider = ProtectedKeychainProvider::new(port);
    let mut failure = None;
    let result = crate::typed_unlock::attempts::execute_cancellable(
        owner,
        source,
        attempt,
        Box::new(move || cancel.cancel()),
        |fence, current| {
            current().map_err(crate::typed_unlock::error)?;
            let token = match fence.host.unlock_source_quick(
                &FallbackCodec { editable },
                source,
                workspace.journal().as_ref(),
                &provider,
            ) {
                Ok(t) => t,
                Err(e) => {
                    failure = Some(quick_error(e));
                    return Err(BridgeUnlockError::Internal);
                }
            };
            let qualified = editable
                && fence
                    .host
                    .document_qualified_for_editing(token)
                    .unwrap_or(false);
            crate::typed_unlock::finish_token(fence, current, token, qualified)
        },
    );
    result.map_err(|e| failure.unwrap_or_else(|| unlock_error(e)))
}

#[cfg(all(
    test,
    any(target_os = "macos", all(windows, feature = "windows-local-write"))
))]
mod tests {
    use super::*;
    use crate::protected_keychain::callbacks::{KlProtectedKeychainCallbacks, Visitor};
    use std::{
        ffi::c_void,
        sync::atomic::{AtomicBool, Ordering},
    };
    #[cfg(target_os = "macos")]
    use std::{
        fs::File,
        os::{fd::AsRawFd, unix::fs::PermissionsExt},
    };
    type Item = ([u8; 32], zeroize::Zeroizing<Vec<u8>>);
    #[derive(Default)]
    struct Fake(Mutex<BTreeMap<[u8; 64], Item>>);
    unsafe fn fake<'a>(p: *mut c_void) -> &'a Fake {
        unsafe { &*p.cast::<Fake>() }
    }
    unsafe extern "C" fn retain(p: *mut c_void) {
        unsafe { Arc::increment_strong_count(p.cast::<Fake>()) };
    }
    unsafe extern "C" fn release(p: *mut c_void) {
        unsafe { Arc::decrement_strong_count(p.cast::<Fake>()) };
    }
    unsafe extern "C" fn create(_: *mut c_void) -> *mut c_void {
        Box::into_raw(Box::new(AtomicBool::new(false))).cast()
    }
    unsafe extern "C" fn cancel_op(_: *mut c_void, p: *mut c_void) {
        unsafe { &*p.cast::<AtomicBool>() }.store(true, Ordering::SeqCst);
    }
    unsafe extern "C" fn release_op(_: *mut c_void, p: *mut c_void) {
        drop(unsafe { Box::from_raw(p.cast::<AtomicBool>()) });
    }
    unsafe extern "C" fn add(
        p: *mut c_void,
        op: *mut c_void,
        l: *const u8,
        ll: u64,
        o: *const u8,
        ol: u64,
        v: *const u8,
        vl: u64,
    ) -> i32 {
        if unsafe { &*op.cast::<AtomicBool>() }.load(Ordering::SeqCst) {
            return -128;
        }
        if ll != 64 || ol != 32 || vl != 144 {
            return -50;
        }
        let l: [u8; 64] = unsafe { std::slice::from_raw_parts(l, 64) }
            .try_into()
            .unwrap();
        let o: [u8; 32] = unsafe { std::slice::from_raw_parts(o, 32) }
            .try_into()
            .unwrap();
        let mut items = unsafe { fake(p) }.0.lock().unwrap();
        if items.contains_key(&l) {
            return -25299;
        }
        items.insert(
            l,
            (
                o,
                zeroize::Zeroizing::new(unsafe { std::slice::from_raw_parts(v, 144) }.to_vec()),
            ),
        );
        0
    }
    thread_local! {
        static AFTER_KEYCHAIN_READ: std::cell::RefCell<Option<Box<dyn FnOnce()>>> =
            const { std::cell::RefCell::new(None) };
    }

    unsafe extern "C" fn read(
        p: *mut c_void,
        op: *mut c_void,
        l: *const u8,
        ll: u64,
        o: *const u8,
        ol: u64,
        ctx: *mut c_void,
        visit: Option<Visitor>,
    ) -> i32 {
        if unsafe { &*op.cast::<AtomicBool>() }.load(Ordering::SeqCst) {
            return -128;
        }
        if ll != 64 || ol != 32 {
            return -50;
        }
        let l: [u8; 64] = unsafe { std::slice::from_raw_parts(l, 64) }
            .try_into()
            .unwrap();
        let o = unsafe { std::slice::from_raw_parts(o, 32) };
        let items = unsafe { fake(p) }.0.lock().unwrap();
        let Some((owner, payload)) = items.get(&l) else {
            return -25300;
        };
        if owner != o {
            return -25300;
        }
        if let Some(visit) = visit {
            unsafe { visit(ctx, payload.as_ptr(), payload.len() as u64) };
        }
        drop(items);
        if let Some(hook) = AFTER_KEYCHAIN_READ.with(|hook| hook.borrow_mut().take()) {
            hook();
        }
        0
    }
    unsafe extern "C" fn delete(
        p: *mut c_void,
        l: *const u8,
        ll: u64,
        o: *const u8,
        ol: u64,
    ) -> i32 {
        if ll != 64 || ol != 32 {
            return -50;
        }
        let l: [u8; 64] = unsafe { std::slice::from_raw_parts(l, 64) }
            .try_into()
            .unwrap();
        let o = unsafe { std::slice::from_raw_parts(o, 32) };
        let mut items = unsafe { fake(p) }.0.lock().unwrap();
        if items.get(&l).is_some_and(|(owner, _)| owner == o) {
            items.remove(&l);
            0
        } else {
            -25300
        }
    }
    #[cfg(target_os = "macos")]
    fn unix_metadata(
        owner: u64,
        source: u64,
        stable: &[u8; 32],
    ) -> (tempfile::TempDir, tempfile::TempDir) {
        let journal = tempfile::tempdir().unwrap();
        let config = tempfile::tempdir().unwrap();
        for path in [journal.path(), config.path()] {
            std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o700)).unwrap();
        }
        let journal_fd = File::open(journal.path()).unwrap();
        let config_fd = File::open(config.path()).unwrap();
        assert_eq!(
            unsafe {
                workspace::kl_quick_source_attach(
                    owner,
                    source,
                    stable.as_ptr(),
                    journal_fd.as_raw_fd(),
                    config_fd.as_raw_fd(),
                )
            },
            0
        );
        (journal, config)
    }

    struct Fixture {
        owner: u64,
        source: u64,
        host: Arc<CoreHost>,
        token: SessionToken,
        _journal: tempfile::TempDir,
        _config: tempfile::TempDir,
        _fake: Arc<Fake>,
    }
    impl Fixture {
        fn new() -> Self {
            let owner = crate::hosts().create().unwrap();
            let host = crate::hosts().get(owner).unwrap();
            let source = host.source_create().unwrap();
            let mut db = keepass::Database::new();
            db.config.version = keepass::config::DatabaseVersion::KDB4(1);
            db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
            let mut bytes = vec![];
            db.save(
                &mut bytes,
                keepass::DatabaseKey::new().with_password("typed-synthetic-only"),
            )
            .unwrap();
            let source_read = host.source_read_begin(source).unwrap();
            host.source_read_publish(source_read, &bytes).unwrap();
            let mut stable = [1; 32];
            stable[..8]
                .copy_from_slice(&vault_application::allocate_handle().unwrap().to_le_bytes());
            #[cfg(target_os = "macos")]
            let (journal, config) = unix_metadata(owner, source, &stable);
            #[cfg(windows)]
            let (journal, config) = {
                let journal = tempfile::tempdir().unwrap();
                let config = tempfile::tempdir().unwrap();
                workspace::windows::attach(
                    owner,
                    source,
                    host.clone(),
                    EnrollmentSourceIdentity::new(stable).unwrap(),
                    journal.path(),
                    config.path(),
                )
                .unwrap();
                (journal, config)
            };
            let fake = Arc::new(Fake::default());
            let callbacks = KlProtectedKeychainCallbacks {
                version: 1,
                reserved: 0,
                context: Arc::as_ptr(&fake).cast_mut().cast(),
                retain: Some(retain),
                release: Some(release),
                operation_create: Some(create),
                operation_cancel: Some(cancel_op),
                operation_release: Some(release_op),
                add: Some(add),
                read: Some(read),
                delete_owned: Some(delete),
            };
            assert_eq!(
                unsafe { registration::kl_quick_platform_register(owner, source, &callbacks) },
                0
            );
            workspace::ensure_cold_ready(owner, source).unwrap();
            let token = host
                .unlock_source(
                    &vault_kdbx::KdbxCodec,
                    source,
                    vault_application::UnlockCredentials {
                        password: Some("typed-synthetic-only"),
                        keyfile: None,
                    },
                )
                .unwrap();
            Self {
                owner,
                source,
                host,
                token,
                _journal: journal,
                _config: config,
                _fake: fake,
            }
        }
    }
    impl Drop for Fixture {
        fn drop(&mut self) {
            clear(Some(self.owner), None);
            if let Ok(workspace) = workspace::get(self.owner, self.source) {
                let deadline = std::time::Instant::now() + std::time::Duration::from_secs(3);
                while std::time::Instant::now() < deadline {
                    if workspace.journal().load().is_ok_and(|rows| rows.is_empty())
                        && self._fake.0.lock().is_ok_and(|items| items.is_empty())
                    {
                        break;
                    }
                    std::thread::yield_now();
                }
            }
            let _ = crate::kl_host_destroy(self.owner);
        }
    }
    #[test]
    fn unscheduled_configuration_retirement_is_retried_by_rust() {
        let _gate = crate::ABI_TEST_GATE.lock().unwrap();
        let f = Fixture::new();
        let key = (f.owner, f.source);
        let op = start(f.owner, f.source, 1, None).unwrap();
        let mut scheduled = false;
        clear_with(Some(f.owner), Some(f.source), |pending| {
            assert!(Arc::ptr_eq(&pending, &op));
            scheduled = true;
        });
        assert!(scheduled);
        retry_pending_retirements();
        let deadline = std::time::Instant::now() + std::time::Duration::from_secs(3);
        while operations().lock().unwrap().contains_key(&key) {
            assert!(std::time::Instant::now() < deadline);
            std::thread::yield_now();
        }
        assert!(op.state.lock().unwrap().cancelled);
    }

    #[test]
    fn typed_query_enable_quick_attempt_lost_reply_disable_and_old_cancel_are_real_backend() {
        let _gate = crate::ABI_TEST_GATE.lock().unwrap();
        let mut f = Fixture::new();
        assert!(matches!(
            query(f.owner, 0, Some(f.token.handle), None),
            Err(Error::InvalidArgument)
        ));
        assert!(matches!(
            query(f.owner, 0, Some(f.token.handle), Some(f.token.epoch)),
            Err(Error::StaleEpoch)
        ));
        let view = query(f.owner, f.source, Some(f.token.handle), Some(f.token.epoch))
            .unwrap_or_else(|_| panic!("synthetic query"));
        assert!(!view.enabled && view.can_enable);
        let view = enable(f.owner, f.source, f.token.handle, f.token.epoch, 11, None)
            .unwrap_or_else(|_| panic!("synthetic enable"));
        assert!(view.enabled && !view.can_enable);
        f.host.lock_sessions().unwrap();
        let mut attempt = 0;
        assert_eq!(
            unsafe {
                crate::typed_unlock::attempts::kl_unlock_attempt_register(
                    f.owner,
                    f.source,
                    &mut attempt,
                )
            },
            0
        );
        let unlocked = authenticate(f.owner, f.source, false, attempt)
            .unwrap_or_else(|_| panic!("synthetic quick"));
        assert!(!unlocked.editable);
        assert_eq!(
            crate::typed_unlock::attempts::kl_unlock_attempt_close(f.owner, f.source, attempt),
            0
        );
        assert!(
            f.host
                .session_revision(SessionToken {
                    handle: unlocked.session_handle,
                    epoch: unlocked.epoch
                })
                .is_err()
        );
        f.token = f
            .host
            .unlock_source(
                &vault_kdbx::KdbxCodec,
                f.source,
                vault_application::UnlockCredentials {
                    password: Some("typed-synthetic-only"),
                    keyfile: None,
                },
            )
            .unwrap();
        let view = disable(f.owner, f.source, f.token.handle, f.token.epoch, 12, None)
            .unwrap_or_else(|_| panic!("synthetic disable"));
        assert!(!view.enabled);
        f.token = f
            .host
            .unlock_source(
                &vault_kdbx::KdbxCodec,
                f.source,
                vault_application::UnlockCredentials {
                    password: Some("typed-synthetic-only"),
                    keyfile: None,
                },
            )
            .unwrap();
        assert!(
            enable(f.owner, f.source, f.token.handle, f.token.epoch, 13, None)
                .unwrap_or_else(|error| panic!(
                    "synthetic reenable failed: {error:?}; phase={}",
                    ENABLE_STAGE.with(|stage| stage.get())
                ))
                .enabled
        );
        cancel(f.owner, f.source, 11).unwrap_or_else(|_| panic!("old cancel"));
        assert!(
            query(f.owner, f.source, Some(f.token.handle), Some(f.token.epoch))
                .unwrap_or_else(|_| panic!("query after old cancel"))
                .enabled
        );
        disable(f.owner, f.source, f.token.handle, f.token.epoch, 14, None)
            .unwrap_or_else(|_| panic!("synthetic final disable"));
    }
    #[test]
    fn late_cancellation_does_not_change_committed_quick_unlock_disable() {
        let _gate = crate::ABI_TEST_GATE.lock().unwrap();
        let f = Fixture::new();
        let (owner, source, token) = (f.owner, f.source, f.token);
        assert!(enable(owner, source, token.handle, token.epoch, 31, None)
            .unwrap()
            .enabled);

        cancel(owner, source, 32).unwrap();
        assert!(matches!(
            disable(owner, source, token.handle, token.epoch, 32, None),
            Err(Error::Cancelled)
        ));
        assert!(query(owner, source, Some(token.handle), Some(token.epoch))
            .unwrap()
            .enabled);

        BEFORE_CONFIGURATION_RESULT.with(|hook| {
            hook.replace(Some(Box::new(move || {
                assert!(matches!(cancel(owner, source, 33), Err(Error::Uncertain)));
                Ok(())
            })));
        });
        let disabled = disable(owner, source, token.handle, token.epoch, 33, None).unwrap();
        assert!(!disabled.enabled);
        assert!(!query(owner, source, Some(token.handle), Some(token.epoch))
            .unwrap()
            .enabled);
    }

    #[test]
    fn lock_rejects_recovered_disable_receipt_without_reverting_configuration() {
        let _gate = crate::ABI_TEST_GATE.lock().unwrap();
        let f = Fixture::new();
        let (owner, source, token) = (f.owner, f.source, f.token);
        enable(owner, source, token.handle, token.epoch, 41, None).unwrap();
        let workspace = workspace::get(owner, source).unwrap();

        BEFORE_CONFIGURATION_RESULT.with(|hook| {
            hook.replace(Some(Box::new(move || {
                BEFORE_CONFIGURATION_RESULT.with(|hook| {
                    hook.replace(Some(Box::new(move || {
                        assert_eq!(crate::kl_host_lock_sessions(owner), 0);
                        Ok(())
                    })));
                });
                Err(Error::Uncertain)
            })));
        });
        assert!(matches!(
            crate::api::configure_vault_quick_unlock(
                owner, source, token.handle, token.epoch, 42, false, true, None
            ),
            Err(Error::StaleEpoch | Error::InvalidHandle | Error::Locked)
        ));
        assert!(!workspace.configuration().is_enabled(workspace.stable_identity()).unwrap());
    }

    #[test]
    fn a_closed_settings_window_cannot_start_quick_unlock_configuration() {
        let _gate = crate::ABI_TEST_GATE.lock().unwrap();
        let f = Fixture::new();
        let old = "synthetic-quick-settings-old";
        let new = "synthetic-quick-settings-new";
        crate::settings_flow::preference_window(old, true).unwrap();
        crate::settings_flow::preference_window(old, false).unwrap();
        crate::settings_flow::preference_window(new, true).unwrap();
        let stale = enable(f.owner, f.source, f.token.handle, f.token.epoch, 21, Some(old));
        let current = enable(f.owner, f.source, f.token.handle, f.token.epoch, 22, Some(new));
        crate::settings_flow::preference_window(new, false).unwrap();
        assert!(matches!(stale, Err(Error::Cancelled)));
        assert!(current.is_ok_and(|state| state.enabled));
    }

    #[test]
    fn closing_settings_during_keychain_readback_does_not_enable_quick_unlock() {
        let _gate = crate::ABI_TEST_GATE.lock().unwrap();
        let f = Fixture::new();
        let window = "synthetic-quick-settings-readback";
        crate::settings_flow::preference_window(window, true).unwrap();
        AFTER_KEYCHAIN_READ.with(|hook| {
            hook.replace(Some(Box::new(move || {
                crate::settings_flow::preference_window(window, false).unwrap();
            })));
        });
        let result = enable(f.owner, f.source, f.token.handle, f.token.epoch, 23, Some(window));
        assert!(matches!(result, Err(Error::Cancelled)));
        let view = query(f.owner, f.source, Some(f.token.handle), Some(f.token.epoch)).unwrap();
        assert!(!view.enabled);
    }

    #[test]
    fn closing_settings_before_enable_reply_withdraws_configuration() {
        let _gate = crate::ABI_TEST_GATE.lock().unwrap();
        let f = Fixture::new();
        let window = "synthetic-quick-settings-before-reply";
        crate::settings_flow::preference_window(window, true).unwrap();
        BEFORE_CONFIGURATION_RESULT.with(|hook| {
            hook.replace(Some(Box::new(move || {
                crate::settings_flow::preference_window(window, false).unwrap();
                Ok(())
            })));
        });
        let result = enable(f.owner, f.source, f.token.handle, f.token.epoch, 24, Some(window));
        assert!(matches!(result, Err(Error::Cancelled)));
        let view = query(f.owner, f.source, Some(f.token.handle), Some(f.token.epoch)).unwrap();
        assert!(!view.enabled);
    }

    #[test]
    fn cancelled_before_worker_start_ticket_cannot_enable_or_consume_primary() {
        let _gate = crate::ABI_TEST_GATE.lock().unwrap();
        let f = Fixture::new();
        cancel(f.owner, f.source, 21).unwrap_or_else(|_| panic!("cancel queued"));
        assert!(matches!(
            enable(f.owner, f.source, f.token.handle, f.token.epoch, 21, None),
            Err(Error::Cancelled)
        ));
        assert!(
            query(f.owner, f.source, Some(f.token.handle), Some(f.token.epoch))
                .unwrap_or_else(|_| panic!("queued query"))
                .can_enable
        );
    }

    #[test]
    fn repeated_quick_cancellations_leave_one_fence_and_allow_newer_configuration() {
        let _gate = crate::ABI_TEST_GATE.lock().unwrap();
        let f = Fixture::new();
        let (owner, source, token) = (f.owner, f.source, f.token);
        for ticket in 2..=256 {
            cancel(owner, source, ticket).unwrap();
        }
        assert_eq!(cancelled().lock().unwrap().get(&(owner, source)), Some(&256));
        for ticket in [1, 127, 256] {
            assert!(matches!(
                enable(owner, source, token.handle, token.epoch, ticket, None),
                Err(Error::Cancelled)
            ));
        }
        let enabled = enable(owner, source, token.handle, token.epoch, 257, None).unwrap();
        assert!(enabled.enabled);
        cancel(owner, source, 127).unwrap();
        assert!(query(owner, source, Some(token.handle), Some(token.epoch))
            .unwrap()
            .enabled);
    }
}
