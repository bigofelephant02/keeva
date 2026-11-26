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
enum Retirement {
    Active,
    Pending,
    Running,
}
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

fn start(
    owner: u64,
    source: u64,
    ticket: u64,
    presentation: Option<&str>,
) -> Result<Arc<Operation>, Error> {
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
        keys.into_iter()
            .filter_map(|key| {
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
            })
            .collect::<Vec<_>>()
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
    let Ok(mut state) = op.state.lock() else {
        return;
    };
    if state.retirement != Retirement::Pending {
        return;
    }
    state.retirement = Retirement::Running;
    drop(state);
    if matches!(abort(op), Ok(()) | Err(Error::InvalidHandle)) {
        if let Ok(mut all) = operations().lock() {
            let key = (op.owner, op.source);
            if all
                .get(&key)
                .is_some_and(|current| Arc::ptr_eq(current, op))
            {
                all.remove(&key);
            }
        }
    } else if let Ok(mut state) = op.state.lock() {
        state.retirement = Retirement::Pending;
    }
}

pub(crate) fn retry_pending_retirements() {
    let Ok(all) = operations().lock() else {
        return;
    };
    let pending = all.values().cloned().collect::<Vec<_>>();
    drop(all);
    for op in pending {
        retire_pending(&op);
    }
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
        let token = SessionToken {
            handle: session,
            epoch,
        };
        op.host
            .configuration_disable(source, token)
            .map_err(error)?;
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
    let op = operations()
        .lock()
        .map_err(|_| Error::Internal)?
        .get(&(owner, source))
        .filter(|op| op.ticket == ticket)
        .cloned()
        .ok_or(Error::StaleEpoch)?;
    let committed_disable = op
        .state
        .lock()
        .map_err(|_| Error::Internal)?
        .committing_disable;
    let presentation = if committed_disable {
        None
    } else {
        op.presentation.as_deref()
    };
    crate::settings_flow::with_live_window(presentation, || {
        crate::hosts()
            .get(owner)
            .map_err(error)?
            .publish_session_metadata(token, None, || {
                let all = operations().lock().map_err(|_| CoreError::Internal)?;
                let op = all
                    .get(&(owner, source))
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
type BeforeConfigurationHook = Option<Box<dyn FnOnce() -> Result<(), Error>>>;
#[cfg(test)]
thread_local! {
    static BEFORE_CONFIGURATION_RESULT: std::cell::RefCell<BeforeConfigurationHook> =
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
