//! Shared new-vault workflow. Adapters lend file capabilities; they never choose
//! retry, reconciliation, candidate ownership, or publication semantics.
use crate::api::*;
use std::{
    collections::BTreeMap,
    future::Future,
    sync::{
        Arc, Mutex,
        atomic::{AtomicBool, Ordering},
    },
};
use zeroize::Zeroizing;
type Error = BridgeVaultCreationError;
type Outcome = BridgeCreationOutcome;
#[derive(Default)]
struct State {
    receipt: Option<BridgeVaultCreationReceipt>,
    renew: bool,
    select_another: bool,
}
struct Flow {
    host: Option<u64>,
    managed: bool,
    selection: Option<String>,
    ticket: String,
    state: Mutex<State>,
    closed: AtomicBool,
    busy: AtomicBool,
}
static FLOWS: Mutex<BTreeMap<u64, Arc<Flow>>> = Mutex::new(BTreeMap::new());
struct Busy(Arc<Flow>);
impl Drop for Busy {
    fn drop(&mut self) {
        self.0.busy.store(false, Ordering::SeqCst);
    }
}
fn get(id: u64) -> Result<Arc<Flow>, Error> {
    FLOWS
        .lock()
        .map_err(|_| Error::Internal)?
        .get(&id)
        .cloned()
        .ok_or(Error::InvalidHandle)
}
impl Flow {
    fn live(&self) -> bool {
        !self.closed.load(Ordering::SeqCst)
    }
    fn receipt(&self) -> Result<Option<BridgeVaultCreationReceipt>, Error> {
        Ok(self
            .state
            .lock()
            .map_err(|_| Error::Internal)?
            .receipt
            .clone())
    }
    fn accept(&self, value: BridgeVaultCreationReceipt) -> Result<(), Error> {
        self.state.lock().map_err(|_| Error::Internal)?.receipt = Some(value);
        Ok(())
    }
    fn revoke_owned_host(&self) -> Result<(), Error> {
        if let Some(host) = self.host.filter(|_| self.managed) {
            match crate::destroy_host(host) {
                Ok(()) | Err(vault_domain::CoreError::InvalidHandle) => {}
                Err(_) => return Err(Error::CommitUncertain),
            }
        }
        Ok(())
    }
    fn cancel_candidate(&self) -> bool {
        let Ok(Some(value)) = self.receipt() else {
            return true;
        };
        matches!(
            cancel_vault_creation(value.host, value.request),
            Ok(()) | Err(Error::InvalidHandle) | Err(Error::StaleEpoch)
        )
    }
}
#[cfg(all(test, unix, feature = "local-product"))]
pub(crate) fn start(host: Option<u64>, selection: Option<String>) -> Result<u64, Error> {
    start_with_host(host, selection, false)
}

fn start_with_host(
    host: Option<u64>,
    selection: Option<String>,
    managed: bool,
) -> Result<u64, Error> {
    if host == Some(0)
        || selection
            .as_ref()
            .is_some_and(|s| s.is_empty() || s.len() > 4096)
    {
        return Err(Error::InvalidArgument);
    }
    let id = vault_application::allocate_handle().map_err(|_| Error::ResourceLimit)?;
    let mut flows = FLOWS.lock().map_err(|_| Error::Internal)?;
    if flows.len() >= 16 {
        return Err(Error::ResourceLimit);
    }
    flows.insert(
        id,
        Arc::new(Flow {
            host,
            managed,
            selection,
            ticket: format!("vault-creation-{id}"),
            state: Mutex::new(State::default()),
            closed: AtomicBool::new(false),
            busy: AtomicBool::new(false),
        }),
    );
    Ok(id)
}
fn status(flow: Option<&Flow>, failure: Option<&str>) -> Outcome {
    if matches!(
        failure,
        Some("created_not_opened" | "creation_retirement_unconfirmed" | "core_15")
    ) {
        return Outcome::CheckDestination;
    }
    if let Some(flow) = flow
        && let Ok(state) = flow.state.lock()
    {
        if let Some(receipt) = &state.receipt {
            return if receipt.phase == BridgeVaultCreationPhase::Created {
                Outcome::OpenCreated
            } else {
                Outcome::RetrySameDestination
            };
        }
        if state.select_another {
            return Outcome::SelectAnother;
        }
    }
    Outcome::Retry
}
pub(crate) fn outcome(id: Option<u64>, failure: Option<String>) -> Outcome {
    status(
        id.and_then(|id| get(id).ok()).as_deref(),
        failure.as_deref(),
    )
}
pub(crate) fn keeps_destination(outcome: Outcome) -> bool {
    matches!(
        outcome,
        Outcome::RetrySameDestination | Outcome::OpenCreated
    )
}
fn code(error: Error) -> &'static str {
    match error {
        Error::InvalidArgument => "core_1",
        Error::InvalidHandle | Error::StaleEpoch => "core_4",
        Error::Conflict => "core_10",
        Error::ResourceLimit => "core_9",
        Error::StorageUnavailable => "core_13",
        Error::NotFound => "core_11",
        _ => "core_15",
    }
}
fn scope_matches(flow: &Flow, scope: &BridgeCreationScope, host: Option<u64>) -> bool {
    scope.host != 0
        && scope.registration != 0
        && host.is_none_or(|host| host == scope.host)
        && scope.selection == flow.selection
        && scope.ticket == flow.ticket
}
pub(crate) fn filename(title: &str) -> String {
    let mut value = String::new();
    for ch in title.trim().chars() {
        let ch = if ch.is_control() || matches!(ch, '/' | '\\') {
            '-'
        } else {
            ch
        };
        if value.len() + ch.len_utf8() > 240 {
            break;
        }
        value.push(ch);
    }
    if value.is_empty() {
        value.push_str("我的密码库");
    }
    value.push_str(".kdbx");
    value
}
#[allow(clippy::too_many_arguments)]
pub(crate) async fn submit<O, OF, R, RF, A, AF, C, CF, L, LF>(
    id: u64,
    title: String,
    password: String,
    open: O,
    renew: R,
    activate: A,
    close: C,
    current: L,
) -> Result<BridgeCreationSubmission, Error>
where
    O: Fn(String, String) -> OF,
    OF: Future<Output = BridgeCreationScopeReply>,
    R: Fn(u64, u64, String) -> RF,
    RF: Future<Output = BridgeCreationScopeReply>,
    A: Fn(BridgeVaultCreationReceipt, String) -> AF,
    AF: Future<Output = BridgeCreatedLocationReply>,
    C: Fn(String) -> CF,
    CF: Future<Output = bool>,
    L: Fn() -> LF,
    LF: Future<Output = bool>,
{
    let password = Zeroizing::new(password);
    let flow = get(id)?;
    if flow.busy.swap(true, Ordering::SeqCst) {
        return Err(Error::Conflict);
    }
    let _busy = Busy(flow.clone());
    let result: Result<Option<BridgeCreatedLocation>, String> = async {
        if !flow.live() || !current().await {
            return Err("core_4".into());
        }
        if flow.receipt().map_err(code)?.is_none() {
            let reply = open(flow.ticket.clone(), filename(&title)).await;
            if let Some(error) = reply.error {
                return Err(error);
            }
            let Some(scope) = reply.scope else {
                return Ok(None);
            };
            if !scope_matches(&flow, &scope, flow.host) {
                return Err("core_15".into());
            }
            if !flow.live() || !current().await {
                return Err("core_4".into());
            }
            let value = match prepare_vault_creation(
                scope.host,
                scope.registration,
                title.trim().into(),
                password.to_string(),
            ) {
                Ok(value) => value,
                Err(error @ (Error::InvalidHandle | Error::StaleEpoch)) => {
                    return Err(code(error).into());
                }
                Err(error) => {
                    query_vault_creation(scope.host, scope.registration).map_err(|_| code(error))?
                }
            };
            flow.accept(value).map_err(code)?;
        }
        if !flow.live() || !current().await {
            return Err("core_4".into());
        }
        let mut receipt = flow.receipt().map_err(code)?.ok_or("core_15")?;
        let renew_needed = flow.state.lock().map_err(|_| "core_15")?.renew;
        if renew_needed {
            let reply = renew(receipt.host, receipt.request, flow.ticket.clone()).await;
            if let Some(error) = reply.error {
                return Err(error);
            }
            let scope = reply.scope.ok_or("cancelled")?;
            if !scope_matches(&flow, &scope, Some(receipt.host)) {
                return Err("core_15".into());
            }
            receipt.registration = scope.registration;
            receipt.phase = BridgeVaultCreationPhase::NeedsReconciliation;
            flow.accept(receipt.clone()).map_err(code)?;
            flow.state.lock().map_err(|_| "core_15")?.renew = false;
        }
        if !flow.live() || !current().await {
            return Err("core_4".into());
        }
        if receipt.phase != BridgeVaultCreationPhase::Created {
            let reconcile = receipt.phase == BridgeVaultCreationPhase::NeedsReconciliation;
            let value = match run_vault_creation(
                receipt.host,
                receipt.request,
                receipt.registration,
                reconcile,
            ) {
                Ok(value) => Ok(value),
                Err(error @ (Error::InvalidHandle | Error::StaleEpoch)) => Err(error),
                Err(error) if reconcile => Err(error),
                Err(_) => {
                    run_vault_creation(receipt.host, receipt.request, receipt.registration, true)
                }
            };
            match value {
                Ok(value) => {
                    receipt = value;
                    flow.accept(receipt.clone()).map_err(code)?;
                }
                Err(error) => {
                    receipt.phase = BridgeVaultCreationPhase::NeedsReconciliation;
                    flow.accept(receipt).map_err(code)?;
                    return Err(code(error).into());
                }
            }
        }
        if !flow.live() || !current().await {
            return Err("core_4".into());
        }
        if receipt.phase != BridgeVaultCreationPhase::Created {
            return Err("creation_not_written".into());
        }
        let reply = activate(receipt, flow.ticket.clone()).await;
        if let Some(error) = reply.error {
            return Err(error);
        }
        let location = reply.location.ok_or("created_not_opened")?;
        if location.selection.is_empty() || Some(&location.selection) == flow.selection.as_ref() {
            return Err("created_not_opened".into());
        }
        if !flow.live() || !current().await {
            return Err("created_not_opened".into());
        }
        Ok(Some(location))
    }
    .await;
    let mut error = result.as_ref().err().cloned();
    if let Some(reason) = &error {
        let mut state = flow.state.lock().map_err(|_| Error::Internal)?;
        if matches!(reason.as_str(), "core_13" | "file_access") {
            state.renew = true;
        }
        if reason == "core_10"
            && state
                .receipt
                .as_ref()
                .is_none_or(|r| r.phase != BridgeVaultCreationPhase::Created)
        {
            state.select_another = true;
        }
    }
    let conflict = flow
        .state
        .lock()
        .map_err(|_| Error::Internal)?
        .select_another;
    // Cancellation, failed preparation and conflict all withdraw the exact lease,
    // including an open callback whose acknowledgement was lost.
    let retire = !flow.live() || !current().await || flow.receipt()?.is_none() || conflict;
    if retire {
        let cancelled = flow.cancel_candidate();
        let released = close(flow.ticket.clone()).await;
        if !cancelled || !released {
            error = Some("creation_retirement_unconfirmed".into());
        }
        flow.state.lock().map_err(|_| Error::Internal)?.receipt = None;
    }
    let location = if error.is_none() && !retire {
        result.ok().flatten()
    } else {
        None
    };
    let outcome = if location.is_some() {
        Outcome::Opened
    } else {
        status(Some(&flow), error.as_deref())
    };
    Ok(BridgeCreationSubmission {
        location,
        outcome,
        error,
    })
}
static RETIRING: flutter_rust_bridge::for_generated::futures::lock::Mutex<()> =
    flutter_rust_bridge::for_generated::futures::lock::Mutex::new(());

pub(crate) async fn close<C, CF>(id: u64, close: C) -> Result<(), Error>
where
    C: Fn(String) -> CF,
    CF: Future<Output = bool>,
{
    let _serial = RETIRING.lock().await;
    let flow = FLOWS.lock().map_err(|_| Error::Internal)?.get(&id).cloned();
    let Some(flow) = flow else { return Ok(()) };
    flow.closed.store(true, Ordering::SeqCst);
    let cancelled = flow.cancel_candidate();
    let revoked = flow.revoke_owned_host().is_ok();
    let released = close(flow.ticket.clone()).await;
    if !cancelled || !revoked || !released {
        return Err(Error::CommitUncertain);
    }
    // A picker can still return after cancellation. Keep its receipt until
    // submission returns and has itself withdrawn any late grant.
    if !flow.busy.load(Ordering::SeqCst) {
        FLOWS.lock().map_err(|_| Error::Internal)?.remove(&id);
    }
    Ok(())
}

async fn drain_retired<C, CF>(release: &C) -> Result<(), Error>
where
    C: Fn(String) -> CF,
    CF: Future<Output = bool>,
{
    let pending: Vec<_> = FLOWS
        .lock()
        .map_err(|_| Error::Internal)?
        .iter()
        .filter(|(_, flow)| flow.managed && !flow.live())
        .map(|(id, _)| *id)
        .collect();
    for id in pending {
        close(id, release).await?;
    }
    Ok(())
}

#[derive(Default)]
struct FormState {
    attempt: Option<BridgeCreationFormAttempt>,
    closed: bool,
    adopting: bool,
}

#[derive(Default)]
pub(crate) struct FormOwner {
    state: Mutex<FormState>,
    serial: flutter_rust_bridge::for_generated::futures::lock::Mutex<()>,
}

impl Drop for FormOwner {
    fn drop(&mut self) {
        let _ = self.withdraw(true);
    }
}

impl FormOwner {
    fn state(&self) -> Result<std::sync::MutexGuard<'_, FormState>, Error> {
        self.state.lock().map_err(|_| Error::Internal)
    }

    pub(crate) fn withdraw(&self, shutting_down: bool) -> Result<(), Error> {
        let attempt = {
            let mut state = self.state()?;
            state.closed |= shutting_down;
            state.adopting = false;
            state.attempt.take()
        };
        if let Some(attempt) = attempt {
            let flow = get(attempt.flow)?;
            flow.closed.store(true, Ordering::SeqCst);
            flow.revoke_owned_host()?;
        }
        Ok(())
    }

    pub(crate) async fn finish<C, CF>(&self, release: C) -> Result<(), Error>
    where
        C: Fn(String) -> CF,
        CF: Future<Output = bool>,
    {
        self.withdraw(false)?;
        drain_retired(&release).await
    }

    pub(crate) async fn run<P, PF, S, SF, C, CF, L, LF>(
        &self,
        can_resume: bool,
        prepare: P,
        submit: S,
        release: C,
        current: L,
    ) -> Result<Option<Outcome>, Error>
    where
        P: Fn(bool) -> PF,
        PF: Future<Output = Option<BridgeCreationFormSelection>>,
        S: Fn(BridgeCreationFormAttempt) -> SF,
        SF: Future<Output = Outcome>,
        C: Fn(String) -> CF,
        CF: Future<Output = bool>,
        L: Fn() -> LF,
        LF: Future<Output = bool>,
    {
        let _operation = self.serial.lock().await;
        if !current().await {
            return Ok(None);
        }
        {
            let state = self.state()?;
            if state.closed || state.adopting {
                return Ok(None);
            }
        }
        let resume = can_resume && self.state()?.attempt.is_some();
        if !resume {
            self.withdraw(false)?;
        }
        drain_retired(&release).await?;
        let Some(prepared) = prepare(resume).await else {
            if !current().await {
                self.finish(release).await?;
            }
            return Ok(None);
        };
        if !current().await {
            self.finish(release).await?;
            return Ok(None);
        }
        let attempt = {
            let mut state = self.state()?;
            if state.closed {
                return Ok(None);
            }
            if let Some(attempt) = state.attempt.as_ref() {
                if attempt.selection != prepared.selection {
                    return Err(Error::StaleEpoch);
                }
                attempt.clone()
            } else {
                let host = crate::hosts().create().map_err(|_| Error::ResourceLimit)?;
                let flow = start_with_host(Some(host), prepared.selection.clone(), true);
                let flow = match flow {
                    Ok(flow) => flow,
                    Err(error) => {
                        let _ = crate::destroy_host(host);
                        return Err(error);
                    }
                };
                let attempt = BridgeCreationFormAttempt {
                    flow,
                    host,
                    selection: prepared.selection,
                };
                state.attempt = Some(attempt.clone());
                attempt
            }
        };
        let outcome = submit(attempt).await;
        let live = {
            let current = current().await;
            let mut state = self.state()?;
            let live = current && !state.closed && state.attempt.is_some();
            state.adopting = live && outcome == Outcome::Opened;
            live
        };
        if !live || (!keeps_destination(outcome) && outcome != Outcome::Opened) {
            self.finish(release).await?;
        }
        Ok(live.then_some(outcome))
    }
}

#[cfg(all(test, unix, feature = "local-product"))]
pub(crate) fn seed_fixture(id: u64, receipt: BridgeVaultCreationReceipt) {
    get(id).unwrap().accept(receipt).unwrap();
}

pub(crate) fn clear(owner: Option<u64>) {
    let flows = FLOWS.lock().unwrap_or_else(|e| e.into_inner());
    for flow in flows.values() {
        if owner.is_none() || flow.host == owner {
            flow.closed.store(true, Ordering::SeqCst);
        }
    }
}

pub(crate) async fn complete_handoff<A, AF, C, CF, U, UF, L, LF, S, SF>(
    adopt: A,
    close: C,
    unlock: U,
    retained: L,
    selected: S,
) -> bool
where
    A: Fn() -> AF,
    AF: Future<Output = bool>,
    C: Fn() -> CF,
    CF: Future<Output = bool>,
    U: Fn() -> UF,
    UF: Future<Output = bool>,
    L: Fn() -> LF,
    LF: Future<Output = bool>,
    S: Fn() -> SF,
    SF: Future<Output = bool>,
{
    let adopted = adopt().await && retained().await;
    let retired = close().await;
    if !adopted || !retired || !retained().await || !unlock().await {
        return false;
    }
    selected().await
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn created_scope_is_withdrawn_when_adoption_fails() {
        use std::future::ready;
        use std::sync::atomic::AtomicUsize;
        let closes = AtomicUsize::new(0);
        let adopted =
            flutter_rust_bridge::for_generated::futures::executor::block_on(complete_handoff(
                || ready(false),
                || {
                    closes.fetch_add(1, Ordering::SeqCst);
                    ready(true)
                },
                || -> std::future::Ready<bool> { panic!("failed adoption must not unlock") },
                || ready(true),
                || ready(false),
            ));
        assert!(!adopted);
        assert_eq!(closes.load(Ordering::SeqCst), 1);
    }

    #[test]
    fn creation_outcomes_never_offer_blind_retry_for_uncertain_publication() {
        for failure in [
            "core_15",
            "created_not_opened",
            "creation_retirement_unconfirmed",
        ] {
            assert_eq!(
                outcome(None, Some(failure.into())),
                Outcome::CheckDestination
            );
        }
        assert!(keeps_destination(Outcome::OpenCreated));
        assert!(!keeps_destination(Outcome::CheckDestination));
        assert_eq!(filename("  a/b\\c  "), "a-b-c.kdbx");
        assert!(filename(&"密".repeat(200)).len() <= 245);
    }

    #[test]
    fn failed_destination_withdrawal_retries_the_same_ticket() {
        use flutter_rust_bridge::for_generated::futures::executor::block_on;
        use std::{cell::RefCell, future::ready};

        let _gate = crate::ABI_TEST_GATE.lock().unwrap();
        let id = start_with_host(None, None, true).unwrap();
        let flow = get(id).unwrap();
        let calls = RefCell::new(Vec::new());
        let release = |ticket| {
            let mut calls = calls.borrow_mut();
            calls.push(ticket);
            ready(calls.len() > 1)
        };
        assert!(matches!(
            block_on(close(id, &release)),
            Err(Error::CommitUncertain)
        ));
        assert!(!flow.live());
        assert!(get(id).is_ok());
        block_on(drain_retired(&release)).unwrap();
        assert!(matches!(get(id), Err(Error::InvalidHandle)));
        assert_eq!(
            calls.into_inner(),
            [flow.ticket.clone(), flow.ticket.clone()]
        );
    }
}
