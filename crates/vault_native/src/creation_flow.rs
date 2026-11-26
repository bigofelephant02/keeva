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
    window: Option<Arc<CreationWindow>>,
    selection: Option<String>,
    ticket: String,
    state: Mutex<State>,
    closed: AtomicBool,
    retirement_unconfirmed: AtomicBool,
    busy: AtomicBool,
}
static FLOWS: Mutex<BTreeMap<u64, Arc<Flow>>> = Mutex::new(BTreeMap::new());
struct Busy(Arc<Flow>);
impl Drop for Busy {
    fn drop(&mut self) {
        self.0.busy.store(false, Ordering::SeqCst);
    }
}

struct SubmissionWithdrawal<'a> {
    flow: &'a Flow,
    confirmed: bool,
}

impl Drop for SubmissionWithdrawal<'_> {
    fn drop(&mut self) {
        if !self.confirmed {
            self.flow
                .retirement_unconfirmed
                .store(true, Ordering::SeqCst);
            self.flow.closed.store(true, Ordering::SeqCst);
        }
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
        let value = match self.receipt() {
            Ok(Some(value)) => value,
            Ok(None) => return true,
            Err(_) => return false,
        };
        matches!(
            cancel_vault_creation(value.host, value.request),
            Ok(()) | Err(Error::InvalidHandle) | Err(Error::StaleEpoch)
        )
    }
}
#[cfg(all(test, target_os = "macos", feature = "local-product"))]
pub(crate) fn start(host: Option<u64>, selection: Option<String>) -> Result<u64, Error> {
    start_with_host(host, selection, false, None)
}

fn start_with_host(
    host: Option<u64>,
    selection: Option<String>,
    managed: bool,
    window: Option<Arc<CreationWindow>>,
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
            window,
            selection,
            ticket: format!("vault-creation-{id}"),
            state: Mutex::new(State::default()),
            closed: AtomicBool::new(false),
            retirement_unconfirmed: AtomicBool::new(false),
            busy: AtomicBool::new(false),
        }),
    );
    Ok(id)
}
fn status(flow: Option<&Flow>, failure: Option<&str>) -> Outcome {
    if flow.is_some_and(|flow| flow.retirement_unconfirmed.load(Ordering::SeqCst))
        || matches!(
            failure,
            Some(
                "created_not_opened"
                    | "creation_retirement_unconfirmed"
                    | "retirementUnconfirmed"
                    | "core_15"
            )
        )
    {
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
    R: Fn(u64, u64, String, BridgeCreationGrantSource) -> RF,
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
            vault_domain::input_policy::validate_vault_creation_input(title.trim(), password.len())
                .map_err(|error| match error {
                    vault_domain::CoreError::ResourceLimit => "core_9",
                    _ => "core_1",
                })?;
            let reply = open(flow.ticket.clone(), filename(&title)).await;
            if !flow.live() || !current().await {
                return Err("core_4".into());
            }
            if let Some(error) = reply.error {
                return Err(error);
            }
            let Some(scope) = reply.scope else {
                return Ok(None);
            };
            if !scope_matches(&flow, &scope, flow.host) {
                return Err("core_15".into());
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
            let mut replacement = None;
            for source in [
                BridgeCreationGrantSource::Current,
                BridgeCreationGrantSource::Saved,
                BridgeCreationGrantSource::SelectedDirectory,
            ] {
                if !flow.live() || !current().await {
                    return Err("core_4".into());
                }
                let reply = renew(receipt.host, receipt.request, flow.ticket.clone(), source).await;
                if !flow.live() || !current().await {
                    return Err("core_4".into());
                }
                if let Some(error) = reply.error {
                    if source == BridgeCreationGrantSource::Saved
                        && matches!(
                            error.as_str(),
                            "bookmark_invalid"
                                | "bookmark_stale"
                                | "bookmark_denied"
                                | "bookmark_missing"
                        )
                    {
                        continue;
                    }
                    return Err(error);
                }
                if reply.scope.is_some() {
                    replacement = reply.scope;
                    break;
                }
            }
            let scope = replacement.ok_or("cancelled")?;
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
        let reply = activate(receipt.clone(), flow.ticket.clone()).await;
        if (!flow.live() || !current().await)
            && !matches!(
                reply.error.as_deref(),
                Some("core_15" | "creation_retirement_unconfirmed")
            )
        {
            return Err("created_not_opened".into());
        }
        if let Some(error) = reply.error {
            // An OS error does not prove that the grant for this created file
            // survived. Offer in-place open only for the same live receipt.
            if !matches!(
                error.as_str(),
                "core_15" | "creation_retirement_unconfirmed"
            ) && !query_vault_creation(receipt.host, receipt.registration).is_ok_and(|current| {
                current.request == receipt.request
                    && current.host == receipt.host
                    && current.registration == receipt.registration
                    && current.phase == BridgeVaultCreationPhase::Created
            }) {
                return Err("created_not_opened".into());
            }
            return Err(error);
        }
        let location = reply.location.ok_or("created_not_opened")?;
        if location.selection.is_empty() || Some(&location.selection) == flow.selection.as_ref() {
            return Err("created_not_opened".into());
        }
        Ok(Some(location))
    }
    .await;
    let mut error = result.as_ref().err().cloned();
    if let Some(reason) = &error {
        let mut state = flow.state.lock().map_err(|_| Error::Internal)?;
        if matches!(reason.as_str(), "core_13" | "file_access")
            && state
                .receipt
                .as_ref()
                .is_some_and(|r| r.phase != BridgeVaultCreationPhase::Created)
        {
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
        let mut withdrawal = SubmissionWithdrawal {
            flow: &flow,
            confirmed: false,
        };
        let cancelled = flow.cancel_candidate();
        let released = close(flow.ticket.clone()).await;
        if cancelled && released {
            flow.state.lock().map_err(|_| Error::Internal)?.receipt = None;
            withdrawal.confirmed = true;
        } else {
            error = Some("creation_retirement_unconfirmed".into());
        }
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
static RETIRING: futures::lock::Mutex<()> = futures::lock::Mutex::new(());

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

/// Identity of the platform capability provider that lent the file grant.
#[derive(Default)]
pub(crate) struct CreationWindow;

pub(crate) async fn drain_retired<C, CF>(
    window: Option<&Arc<CreationWindow>>,
    release: &C,
) -> Result<(), Error>
where
    C: Fn(String) -> CF,
    CF: Future<Output = bool>,
{
    let pending: Vec<_> = FLOWS
        .lock()
        .map_err(|_| Error::Internal)?
        .iter()
        .filter(|(_, flow)| {
            flow.managed
                && !flow.live()
                && match (&flow.window, window) {
                    (Some(owner), Some(window)) => Arc::ptr_eq(owner, window),
                    (None, None) => true,
                    _ => false,
                }
        })
        .map(|(id, _)| *id)
        .collect();
    let mut result = Ok(());
    for id in pending {
        let closed = close(id, release).await;
        if closed.is_err() || FLOWS.lock().map_err(|_| Error::Internal)?.contains_key(&id) {
            result = Err(Error::CommitUncertain);
        }
    }
    result
}

#[derive(Default)]
struct FormState {
    attempt: Option<BridgeCreationFormAttempt>,
    closed: bool,
    terminal: Option<Outcome>,
}

#[derive(Default)]
pub(crate) struct FormOwner {
    window: Option<Arc<CreationWindow>>,
    state: Mutex<FormState>,
    serial: futures::lock::Mutex<()>,
}

impl Drop for FormOwner {
    fn drop(&mut self) {
        let _ = self.withdraw(true);
    }
}

impl FormOwner {
    pub(crate) fn for_window(window: Arc<CreationWindow>) -> Self {
        Self {
            window: Some(window),
            state: Default::default(),
            serial: Default::default(),
        }
    }

    fn state(&self) -> Result<std::sync::MutexGuard<'_, FormState>, Error> {
        self.state.lock().map_err(|_| Error::Internal)
    }

    pub(crate) fn withdraw(&self, shutting_down: bool) -> Result<(), Error> {
        let mut state = self.state()?;
        state.closed |= shutting_down;
        if let Some(attempt) = state.attempt.take() {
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
        drain_retired(self.window.as_ref(), &release).await
    }

    pub(crate) async fn run<P, PF, S, SF, C, CF, L, LF, T, TF>(
        &self,
        can_resume: bool,
        prepare: P,
        submit: S,
        release: C,
        current: L,
        transfer: T,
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
        T: Fn() -> TF,
        TF: Future<Output = Option<String>>,
    {
        let _operation = self.serial.lock().await;
        if !current().await {
            return Ok(None);
        }
        let terminal = {
            let mut state = self.state()?;
            if state.closed {
                return Ok(None);
            }
            if state.terminal.is_none()
                && state.attempt.as_ref().is_some_and(|attempt| {
                    get(attempt.flow)
                        .is_ok_and(|flow| flow.retirement_unconfirmed.load(Ordering::SeqCst))
                })
            {
                state.terminal = Some(Outcome::CheckDestination);
            }
            state.terminal
        };
        if let Some(terminal) = terminal {
            self.finish(release).await?;
            return Ok((current().await && !self.state()?.closed).then_some(terminal));
        }
        // A previously confirmed creation can resume only its exact receipt.
        // Losing its selection fence must never allocate a new creation host.
        if !can_resume {
            let previous = self.state()?.attempt.clone();
            if let Some(attempt) = previous
                && outcome(Some(attempt.flow), None) == Outcome::OpenCreated
            {
                self.state()?.terminal = Some(Outcome::CreatedNeedsOpen);
                self.finish(release).await?;
                return Ok(
                    (current().await && !self.state()?.closed).then_some(Outcome::CreatedNeedsOpen)
                );
            }
        }
        let resume = can_resume && self.state()?.attempt.is_some();
        if !resume {
            self.withdraw(false)?;
        }
        drain_retired(self.window.as_ref(), &release).await?;
        if !current().await || self.state()?.closed {
            return Ok(None);
        }
        let prepared = prepare(resume).await;
        if !current().await || self.state()?.closed {
            self.finish(release).await?;
            return Ok(None);
        }
        let Some(prepared) = prepared else {
            return Ok(None);
        };
        if let Some(error) = prepared.failure {
            let flow = self.state()?.attempt.as_ref().map(|attempt| attempt.flow);
            let decision = outcome(flow, Some(error));
            if !keeps_destination(decision) {
                if decision == Outcome::CheckDestination {
                    self.state()?.terminal = Some(decision);
                }
                self.finish(release).await?;
            }
            return Ok((current().await && !self.state()?.closed).then_some(decision));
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
                let flow = start_with_host(
                    Some(host),
                    prepared.selection.clone(),
                    true,
                    self.window.clone(),
                );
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
        if !current().await || self.state()?.closed {
            self.finish(release).await?;
            return Ok(None);
        }
        if outcome == Outcome::Opened {
            // Publication was confirmed. Even a failed or lost handoff reply
            // cannot make this form eligible to create another database.
            self.state()?.terminal = Some(Outcome::CreatedNeedsOpen);
            let issue = transfer().await;
            self.finish(release).await?;
            let outcome = match issue.as_deref() {
                None => Outcome::Opened,
                Some("retirementUnconfirmed" | "creation_retirement_unconfirmed" | "core_15") => {
                    Outcome::CheckDestination
                }
                Some(_) => Outcome::CreatedNeedsOpen,
            };
            self.state()?.terminal = Some(outcome);
            // Authentication advances the window operation even when cancelled.
            // The committed file and its terminal outcome still belong to this
            // form. A closed form receives no result.
            return Ok((!self.state()?.closed).then_some(outcome));
        }
        if !keeps_destination(outcome) {
            if outcome == Outcome::CheckDestination {
                self.state()?.terminal = Some(outcome);
            }
            self.finish(release).await?;
        }
        Ok((current().await && !self.state()?.closed).then_some(outcome))
    }
}

#[cfg(all(test, target_os = "macos", feature = "local-product"))]
pub(crate) fn seed_fixture(id: u64, receipt: BridgeVaultCreationReceipt) {
    get(id).unwrap().accept(receipt).unwrap();
}

#[cfg(all(target_os = "macos", feature = "local-product"))]
pub(crate) fn clear(owner: Option<u64>) {
    let flows = FLOWS.lock().unwrap_or_else(|e| e.into_inner());
    for flow in flows.values() {
        if owner.is_none() || flow.host == owner {
            flow.closed.store(true, Ordering::SeqCst);
        }
    }
}

pub(crate) async fn complete_handoff<A, AF, C, CF, U, UF, L, LF, S, SF>(
    selection: &str,
    adopt: A,
    close: C,
    unlock: U,
    retained: L,
    selected: S,
) -> Result<bool, crate::api::BridgeReadError>
where
    A: Fn() -> AF,
    AF: Future<Output = bool>,
    C: Fn() -> CF,
    CF: Future<Output = bool>,
    U: Fn() -> UF,
    UF: Future<Output = Option<BridgeCreatedAuthentication>>,
    L: Fn() -> LF,
    LF: Future<Output = bool>,
    S: Fn() -> SF,
    SF: Future<Output = bool>,
{
    let adopted = adopt().await && retained().await;
    if !close().await {
        return Err(crate::api::BridgeReadError::RetirementUnconfirmed);
    }
    if !adopted || !retained().await {
        return Ok(false);
    }
    let Some(proof) = unlock().await else {
        return Ok(false);
    };
    if proof.selection != selection || !selected().await {
        return Ok(false);
    }
    let receipt = proof.unlock;
    let Ok(host) = crate::hosts().get(receipt.host) else {
        return Ok(false);
    };
    Ok(host.host_snapshot()?.sessions.iter().any(|session| {
        session.unlocked
            && session.handle == receipt.session_handle
            && session.epoch == receipt.epoch
            && session.source == Some(receipt.source)
    }))
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn created_scope_is_withdrawn_when_adoption_fails() {
        use std::future::ready;
        use std::sync::atomic::AtomicUsize;
        let closes = AtomicUsize::new(0);
        let adopted = futures::executor::block_on(complete_handoff(
            "synthetic",
            || ready(false),
            || {
                closes.fetch_add(1, Ordering::SeqCst);
                ready(true)
            },
            || -> std::future::Ready<Option<BridgeCreatedAuthentication>> {
                panic!("failed adoption must not unlock")
            },
            || ready(true),
            || ready(false),
        ));
        assert!(!adopted.unwrap());
        assert_eq!(closes.load(Ordering::SeqCst), 1);
    }

    #[test]
    fn a_selected_created_file_requires_a_live_matching_unlock_receipt() {
        use futures::executor::block_on;
        use std::future::ready;
        for selection in [None, Some("another-file"), Some("created-file")] {
            let result = block_on(complete_handoff(
                "created-file",
                || ready(true),
                || ready(true),
                || {
                    ready(selection.map(|id| BridgeCreatedAuthentication {
                        selection: id.into(),
                        unlock: BridgeVaultUnlock {
                            host: 0,
                            source: 1,
                            session_handle: 1,
                            epoch: 1,
                            editable: false,
                            vault_name: None,
                        },
                    }))
                },
                || ready(true),
                || ready(true),
            ));
            assert!(matches!(result, Ok(false)));
        }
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
    fn lost_created_handoff_cannot_restart_creation_on_the_same_form() {
        use futures::executor::block_on;
        use std::{cell::Cell, future::ready};
        let _gate = crate::ABI_TEST_GATE.lock().unwrap();
        let owner = FormOwner::default();
        let submitted = Cell::new(0);
        let releases = Cell::new(0);
        for (index, resume) in [false, true, false].into_iter().enumerate() {
            let result = block_on(owner.run(
                resume,
                |_| {
                    ready(Some(BridgeCreationFormSelection {
                        selection: None,
                        failure: None,
                    }))
                },
                |_| {
                    submitted.set(submitted.get() + 1);
                    ready(Outcome::Opened)
                },
                |_| {
                    releases.set(releases.get() + 1);
                    ready(releases.get() > 1)
                },
                || ready(true),
                || ready(Some("not_adopted".into())),
            ));
            if index == 0 {
                assert!(matches!(result, Err(Error::CommitUncertain)));
            } else {
                assert_eq!(result.unwrap(), Some(Outcome::CreatedNeedsOpen));
            }
        }
        assert_eq!(submitted.get(), 1);
        assert_eq!(releases.get(), 2);
    }

    #[test]
    fn unconfirmed_submission_withdrawal_keeps_the_exact_creation_request() {
        use futures::executor::block_on;
        use std::{
            future::{pending, ready},
            task::{Context, Poll, Waker},
        };

        let _gate = crate::ABI_TEST_GATE.lock().unwrap();
        for drop_before_reply in [false, true] {
            let id = start_with_host(None, None, true, None).unwrap();
            let flow = get(id).unwrap();
            flow.accept(BridgeVaultCreationReceipt {
                host: 0,
                request: 1,
                registration: 2,
                phase: BridgeVaultCreationPhase::ReadyToCreate,
            })
            .unwrap();
            let mut attempt = Box::pin(submit(
                id,
                "Synthetic".into(),
                "fixture-only".into(),
                |_, _| -> std::future::Ready<_> {
                    panic!("cancelled creation must not open a destination")
                },
                |_, _, _, _| -> std::future::Ready<_> {
                    panic!("cancelled creation must not renew")
                },
                |_, _| -> std::future::Ready<_> { panic!("cancelled creation must not activate") },
                |ticket| {
                    assert_eq!(ticket, flow.ticket);
                    async {
                        if drop_before_reply {
                            pending::<()>().await;
                        }
                        false
                    }
                },
                || ready(false),
            ));
            let reply = attempt
                .as_mut()
                .poll(&mut Context::from_waker(Waker::noop()));
            if drop_before_reply {
                assert!(reply.is_pending());
            } else {
                assert!(
                    matches!(reply, Poll::Ready(Ok(submission)) if submission.outcome == Outcome::CheckDestination)
                );
            }
            drop(attempt);
            assert!(!flow.live());
            assert_eq!(outcome(Some(id), None), Outcome::CheckDestination);
            let receipt = flow.receipt().unwrap().unwrap();
            assert_eq!(
                (receipt.host, receipt.request, receipt.registration),
                (0, 1, 2)
            );
            block_on(close(id, |ticket| {
                assert_eq!(ticket, flow.ticket);
                ready(true)
            }))
            .unwrap();
            assert!(matches!(get(id), Err(Error::InvalidHandle)));
        }
    }

    #[test]
    fn document_lock_retires_only_its_own_creation_and_retries_a_failed_release() {
        use crate::document_source_handoff::Owner;
        use futures::executor::block_on;
        use std::{cell::RefCell, future::ready};

        let _gate = crate::ABI_TEST_GATE.lock().unwrap();
        let first = Owner::default();
        let other = Owner::default();
        let prepare_form = |owner: &Owner| {
            let form = owner.creation_form().unwrap();
            let host = crate::hosts().create().unwrap();
            let flow = start_with_host(Some(host), None, true, form.window.clone()).unwrap();
            form.state().unwrap().attempt = Some(BridgeCreationFormAttempt {
                flow,
                host,
                selection: None,
            });
            flow
        };
        let first_flow = prepare_form(&first);
        let other_flow = prepare_form(&other);
        first.retire(true, None).unwrap();
        other.retire(false, None).unwrap();
        assert!(!get(first_flow).unwrap().live());
        let seen = RefCell::new(Vec::new());
        let release = |ticket: String| {
            let mut calls = seen.borrow_mut();
            calls.push(ticket);
            ready(calls.len() > 1)
        };
        let finish = |owner: &Owner| {
            block_on(owner.finish_withdrawal(
                false,
                None,
                true,
                || ready(true),
                |_| ready(true),
                &release,
            ))
        };
        assert!(matches!(
            finish(&first),
            Err(BridgeReadError::RetirementUnconfirmed)
        ));
        assert!(finish(&first).is_ok());
        assert!(get(other_flow).is_ok());
        assert!(finish(&other).is_ok());
        assert_eq!(
            *seen.borrow(),
            [
                format!("vault-creation-{first_flow}"),
                format!("vault-creation-{first_flow}"),
                format!("vault-creation-{other_flow}"),
            ]
        );
    }

    #[test]
    fn creation_form_closed_during_retirement_never_requests_a_new_destination() {
        use futures::executor::block_on;
        use std::future::{Ready, ready};

        let _gate = crate::ABI_TEST_GATE.lock().unwrap();
        let window = Arc::new(CreationWindow);
        let owner = FormOwner::for_window(window.clone());
        let previous = start_with_host(None, None, true, Some(window)).unwrap();
        let flow = get(previous).unwrap();
        flow.closed.store(true, Ordering::SeqCst);
        let result = block_on(owner.run(
            false,
            |_| -> Ready<Option<BridgeCreationFormSelection>> {
                panic!("the closed form cannot open a destination chooser")
            },
            |_| -> Ready<Outcome> { panic!("the closed form cannot submit") },
            |ticket| {
                assert_eq!(ticket, flow.ticket);
                owner.withdraw(true).unwrap();
                ready(true)
            },
            || ready(true),
            || -> Ready<Option<String>> { panic!("nothing was created to transfer") },
        ));
        assert_eq!(result.unwrap(), None);
        assert!(matches!(get(previous), Err(Error::InvalidHandle)));
    }

    #[test]
    fn closed_creation_form_discards_late_prepare_and_failure_results() {
        use futures::executor::block_on;
        use std::future::{Ready, ready};

        let _gate = crate::ABI_TEST_GATE.lock().unwrap();
        for close_during_prepare in [true, false] {
            let owner = FormOwner::for_window(Arc::new(CreationWindow));
            let result = block_on(owner.run(
                false,
                |_| {
                    if close_during_prepare {
                        owner.withdraw(true).unwrap();
                    }
                    ready(Some(BridgeCreationFormSelection {
                        selection: None,
                        failure: close_during_prepare.then(|| "core_15".into()),
                    }))
                },
                |_| {
                    assert!(!close_during_prepare);
                    ready(Outcome::Retry)
                },
                |_| {
                    assert!(!close_during_prepare);
                    owner.withdraw(true).unwrap();
                    ready(true)
                },
                || ready(true),
                || -> Ready<Option<String>> { panic!("nothing was created to transfer") },
            ));
            assert_eq!(result.unwrap(), None);
        }
    }

    #[test]
    fn invalid_new_vault_input_never_requests_a_destination() {
        use futures::executor::block_on;
        use std::future::{Ready, ready};

        let _gate = crate::ABI_TEST_GATE.lock().unwrap();
        for (name, password, error) in [
            ("Synthetic", String::new(), "core_1"),
            (
                "Synthetic",
                "x".repeat(vault_domain::input_policy::MAX_PASSWORD_BYTES + 1),
                "core_9",
            ),
            ("   ", "synthetic".into(), "core_1"),
        ] {
            let id = start_with_host(None, None, true, None).unwrap();
            let result = block_on(submit(
                id,
                name.into(),
                password,
                |_, _| -> Ready<BridgeCreationScopeReply> {
                    panic!("invalid input requested a destination")
                },
                |_, _, _, _| -> Ready<BridgeCreationScopeReply> {
                    panic!("invalid input requested renewal")
                },
                |_, _| -> Ready<BridgeCreatedLocationReply> {
                    panic!("invalid input requested activation")
                },
                |_| ready(true),
                || ready(true),
            ))
            .unwrap();
            assert_eq!(result.error.as_deref(), Some(error));
            assert!(result.location.is_none());
            block_on(close(id, |_| ready(true))).unwrap();
        }
    }

    #[test]
    fn revoked_destination_failure_uses_the_shared_withdrawal_result() {
        use futures::executor::block_on;
        use std::{
            cell::Cell,
            future::{Ready, ready},
        };

        let _gate = crate::ABI_TEST_GATE.lock().unwrap();
        for (released, expected) in [(true, "core_4"), (false, "creation_retirement_unconfirmed")] {
            let id = start_with_host(None, None, true, None).unwrap();
            let flow = get(id).unwrap();
            let current = Cell::new(true);
            let result = block_on(submit(
                id,
                "Synthetic".into(),
                "fixture-only".into(),
                |_, _| {
                    current.set(false);
                    ready(BridgeCreationScopeReply {
                        scope: None,
                        error: Some("unavailable".into()),
                    })
                },
                |_, _, _, _| -> Ready<BridgeCreationScopeReply> { panic!("unexpected renewal") },
                |_, _| -> Ready<BridgeCreatedLocationReply> { panic!("unexpected activation") },
                |ticket| {
                    assert_eq!(ticket, flow.ticket);
                    ready(released)
                },
                || ready(current.get()),
            ))
            .unwrap();
            assert_eq!(result.error.as_deref(), Some(expected));
            assert!(result.location.is_none());
            block_on(close(id, |_| ready(true))).unwrap();
        }
    }

    #[test]
    fn failed_destination_withdrawal_retries_the_same_ticket() {
        use futures::executor::block_on;
        use std::{cell::RefCell, future::ready};

        let _gate = crate::ABI_TEST_GATE.lock().unwrap();
        let id = start_with_host(None, None, true, None).unwrap();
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
        block_on(drain_retired(None, &release)).unwrap();
        assert!(matches!(get(id), Err(Error::InvalidHandle)));
        assert_eq!(
            calls.into_inner(),
            [flow.ticket.clone(), flow.ticket.clone()]
        );
    }
}
