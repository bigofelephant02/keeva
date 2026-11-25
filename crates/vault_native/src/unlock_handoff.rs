//! UI-independent provisional-session handoff. Callbacks are capability adapters
//! and presentation liveness only; Rust owns ordering, acceptance and rollback.
use crate::{api::*, typed_unlock::SourceFence};
use vault_application::{CoreHost, SessionToken};
use std::future::Future;

pub(crate) async fn run_workflow<R, RF, P, PF, C, CF>(
    using_password: bool,
    has_recovery_authentication: bool,
    read_recovery: R,
    perform: P,
    current: C,
) -> BridgeUnlockWorkflowResult
where
    R: Fn() -> RF,
    RF: Future<Output = Option<BridgeRecoveryDisposition>>,
    P: Fn(BridgeUnlockStep) -> PF,
    PF: Future<Output = BridgeUnlockStepResult>,
    C: Fn() -> CF,
    CF: Future<Output = bool>,
{
    use BridgeUnlockRecoveryAction as Action;
    use BridgeUnlockStep as Step;
    use BridgeUnlockStepResult as Reply;
    use BridgeUnlockWorkflowResult as Result;

    let perform = &perform;
    let fail = |reply| async move {
        if using_password && reply != Reply::Interrupted
            && perform(Step::CloseFailedSource).await != Reply::Done
        {
            return Result::RetirementUnconfirmed;
        }
        Result::Failed
    };
    let reject_publication = |outcome| async move {
        if perform(Step::RejectReceipt).await == Reply::Done {
            outcome
        } else {
            Result::RetirementUnconfirmed
        }
    };

    if !current().await {
        return Result::Cancelled;
    }
    // Only the OS authentication route requires the quick-unlock provider.
    if !using_password {
        let metadata = perform(Step::PrepareQuickMetadata).await;
        if !current().await {
            return Result::Cancelled;
        }
        if metadata != Reply::Done {
            return fail(metadata).await;
        }
    }
    let mut rechecking_conflict = false;
    let recovery = loop {
        let disposition = read_recovery().await;
        if !current().await {
            return Result::Cancelled;
        }
        let Some(disposition) = disposition else {
            return fail(Reply::Failed).await;
        };
        let action = plan_unlock_recovery(
            disposition,
            using_password && has_recovery_authentication,
            rechecking_conflict,
        );
        let recovery = match action {
            Action::Authenticate => false,
            Action::RetireSavedRecord => {
                let reply = perform(Step::RetireSavedRecovery).await;
                if reply == Reply::Interrupted {
                    return Result::Failed;
                }
                if !current().await {
                    return Result::Cancelled;
                }
                if reply != Reply::Done {
                    return fail(reply).await;
                }
                false
            }
            Action::ReportExternalConflict => return Result::ExternalModification,
            Action::ReportAuthenticationConflict => return fail(Reply::Conflict).await,
            Action::RequirePassword if !using_password => return Result::RequirePassword,
            Action::RequirePassword => {
                return if perform(Step::CloseFailedSource).await == Reply::Done {
                    Result::RecoveryUnavailable
                } else {
                    Result::RetirementUnconfirmed
                };
            }
            Action::ResumeSubmittedSave => true,
        };
        if recovery {
            let reply = perform(Step::AuthorizeRecovery).await;
            if reply == Reply::Cancelled || !current().await {
                return Result::Cancelled;
            }
            if reply != Reply::Done {
                return fail(reply).await;
            }
        }
        let step = if recovery {
            Step::AuthenticateRecovery
        } else {
            Step::AuthenticateWithWriter
        };
        let reply = perform(step).await;
        if !current().await {
            if reply == Reply::Interrupted {
                return Result::Failed;
            }
            if reply == Reply::Done {
                return reject_publication(Result::Cancelled).await;
            }
            if perform(Step::CloseFailedSource).await != Reply::Done {
                return Result::RetirementUnconfirmed;
            }
            return Result::Cancelled;
        }
        match reply {
            Reply::Done => break recovery,
            Reply::Conflict if recovery => rechecking_conflict = true,
            reply => return fail(reply).await,
        }
    };

    let reply = perform(if recovery {
        Step::PublishRecovery
    } else {
        Step::PublishOrdinary
    })
    .await;
    let still_current = current().await;
    if reply != Reply::Done || !still_current {
        if perform(Step::RejectReceipt).await != Reply::Done {
            return Result::RetirementUnconfirmed;
        }
        if !still_current && reply != Reply::Interrupted {
            return Result::Cancelled;
        }
        return match reply {
            Reply::Cancelled | Reply::Done => Result::Cancelled,
            reply => fail(reply).await,
        };
    }

    if recovery {
        let reply = perform(Step::ResumeSave).await;
        if reply == Reply::Cancelled || !current().await {
            let outcome = if reply == Reply::Interrupted {
                Result::Failed
            } else {
                Result::Cancelled
            };
            return reject_publication(outcome).await;
        }
        match reply {
            Reply::Conflict => {
                let reply = perform(Step::ReportSaveConflict).await;
                if reply != Reply::Done || !current().await {
                    let outcome = match reply {
                        Reply::Cancelled | Reply::Done => Result::Cancelled,
                        _ => Result::Failed,
                    };
                    return reject_publication(outcome).await;
                }
            }
            Reply::Done | Reply::Failed => {}
            _ => return reject_publication(Result::Failed).await,
        }
    }

    let reply = perform(Step::FinishPresentation).await;
    if reply == Reply::Cancelled || !current().await {
        let outcome = if reply == Reply::Interrupted {
            Result::Failed
        } else {
            Result::Cancelled
        };
        return reject_publication(outcome).await;
    }
    if reply != Reply::Done && (reply != Reply::RecoveredPresentationFailed || !recovery) {
        return reject_publication(Result::Failed).await;
    }
    match reply {
        Reply::Done => Result::Published,
        _ => Result::Failed,
    }
}

#[cfg(any(all(unix, feature = "local-product"), all(windows, any(test, feature = "windows-local-write"))))]
type WriterWitness = vault_application::editing_authorization::EditingAuthorizationWitness;
#[cfg(not(any(all(unix, feature = "local-product"), all(windows, any(test, feature = "windows-local-write")))))]
type WriterWitness = ();

enum UnlockProof {
    Ordinary(SourceFence, Option<WriterWitness>),
    Recovery(WriterWitness),
}

impl UnlockProof {
    fn check(self, host: u64, token: SessionToken) -> Result<(), BridgeReadError> {
        let witness = match self {
            Self::Ordinary(fence, witness) => {
                fence.check(Some(token))?;
                witness
            }
            Self::Recovery(witness) => Some(witness),
        };
        if let Some(witness) = witness {
            let live = crate::hosts().get(host)?;
            check_writer_witness(&live, witness)?;
        }
        Ok(())
    }
}

#[cfg(any(all(unix, feature = "local-product"), all(windows, any(test, feature = "windows-local-write"))))]
fn check_writer_witness(host: &CoreHost, witness: WriterWitness) -> Result<(), BridgeReadError> {
    host.check_editing_authorization_live(witness).map_err(|_| BridgeReadError::StaleEpoch)
}
#[cfg(not(any(all(unix, feature = "local-product"), all(windows, any(test, feature = "windows-local-write")))))]
fn check_writer_witness(_: &CoreHost, _: WriterWitness) -> Result<(), BridgeReadError> {
    Err(BridgeReadError::UnsupportedFormat)
}

fn ordinary_writer_witness(
    fence: &SourceFence, token: SessionToken, value: &BridgeEditingAuthorization,
) -> Result<WriterWitness, BridgeReadError> {
    #[cfg(all(unix, feature = "local-product"))]
    let binding = crate::local::binding_for_writer(fence.owner, value.writer)
        .map_err(|_| BridgeReadError::StaleEpoch)?;
    #[cfg(all(windows, any(test, feature = "windows-local-write")))]
    let binding = value.writer;
    #[cfg(any(all(unix, feature = "local-product"), all(windows, any(test, feature = "windows-local-write"))))]
    {
        if value.source_epoch != fence.epoch {
            return Err(BridgeReadError::StaleEpoch);
        }
        let witness = fence.host.prepare_editing_authorization(
            token, fence.source, fence.epoch, fence.generation, value.revision,
            Some((binding, value.authority)),
        )?;
        check_writer_witness(&fence.host, witness)?;
        Ok(witness)
    }
    #[cfg(not(any(all(unix, feature = "local-product"), all(windows, any(test, feature = "windows-local-write")))))]
    {
        let _ = (fence, token, value);
        Err(BridgeReadError::UnsupportedFormat)
    }
}

struct Provisional {
    unlock: BridgeVaultUnlock,
    writer: Option<u64>,
    authority: Option<u64>,
    committed: bool,
}
impl Provisional {
    fn result(&self) -> BridgeUnlockHandoff {
        BridgeUnlockHandoff {
            unlock: self.unlock.clone(),
            writer: self.writer,
            authority: self.authority,
        }
    }
    fn retire(&mut self) -> Result<(), BridgeReadError> {
        let result = crate::unlock_retirement::retire(
            self.unlock.host,
            self.unlock.session_handle,
            self.unlock.epoch,
            self.writer,
            self.authority,
        );
        if result.is_ok() {
            self.committed = true;
        }
        result
    }
}
impl Drop for Provisional {
    fn drop(&mut self) {
        if !self.committed {
            let _ = self.retire();
        }
    }
}

struct OwnedUnlockAttempt {
    host: u64,
    source: u64,
    id: u64,
}

impl OwnedUnlockAttempt {
    fn close(&self) -> bool {
        matches!(
            crate::typed_unlock::attempts::close(self.host, self.source, self.id),
            Ok(()) | Err(vault_domain::CoreError::InvalidHandle)
        )
    }
}

impl Drop for OwnedUnlockAttempt {
    fn drop(&mut self) {
        self.close();
    }
}

#[allow(clippy::too_many_arguments)]
pub(crate) async fn prepare_and_run<P, PF, X, XF, A, AF, W, WF, H, HF, V, VF, C, CF, L, LF>(
    selection: String,
    prepare: P,
    cancel: X,
    authenticate: A,
    authorize: W,
    handoff: H,
    withdraw_handoff: V,
    close: C,
    current: L,
) -> Result<BridgeUnlockHandoff, BridgeReadError>
where
    P: Fn(String) -> PF,
    PF: Future<Output = Option<BridgeUnlockPreparation>>,
    X: Fn(String) -> XF,
    XF: Future<Output = bool>,
    A: Fn(BridgeUnlockPreparation) -> AF,
    AF: Future<Output = BridgeUnlockAuthentication>,
    W: Fn(BridgeVaultUnlock) -> WF,
    WF: Future<Output = Option<BridgeEditingAuthorization>>,
    H: Fn(BridgeUnlockHandoff, Option<BridgeRecoveryUnlock>) -> HF,
    HF: Future<Output = bool>,
    V: Fn(BridgeVaultUnlock) -> VF,
    VF: Future<Output = bool>,
    C: Fn() -> CF,
    CF: Future<Output = bool>,
    L: Fn() -> LF,
    LF: Future<Output = bool>,
{
    if selection.is_empty() || !current().await {
        return Err(BridgeReadError::StaleEpoch);
    }
    let ticket = format!("unlock-{}", vault_application::allocate_handle()?);
    let scope = prepare(ticket.clone()).await;
    let mut scope = match scope {
        Some(scope)
            if scope.selection == selection
                && scope.ticket == ticket
                && scope.host != 0
                && scope.source != 0 =>
        {
            scope
        }
        _ => {
            if !cancel(ticket).await {
                return Err(BridgeReadError::RetirementUnconfirmed);
            }
            return Err(BridgeReadError::StaleEpoch);
        }
    };
    if !current().await {
        if !close().await {
            return Err(BridgeReadError::RetirementUnconfirmed);
        }
        return Err(BridgeReadError::StaleEpoch);
    }
    let owned_attempt = if scope.unlock_attempt.is_none() && scope.recovery_registration.is_none() {
        let id = match crate::typed_unlock::attempts::register(scope.host, scope.source) {
            Ok(id) => id,
            Err(error) => {
                if !close().await {
                    return Err(BridgeReadError::RetirementUnconfirmed);
                }
                return Err(error.into());
            }
        };
        scope.unlock_attempt = Some(id);
        Some(OwnedUnlockAttempt { host: scope.host, source: scope.source, id })
    } else {
        None
    };
    let close = &close;
    let owned_attempt = &owned_attempt;
    run(
        scope.host,
        scope.source,
        scope.request_editable,
        scope.can_authorize,
        scope.unlock_attempt,
        scope.recovery_registration,
        || authenticate(scope.clone()),
        authorize,
        handoff,
        withdraw_handoff,
        || async move {
            let platform_closed = close().await;
            let attempt_closed = owned_attempt.as_ref().is_none_or(OwnedUnlockAttempt::close);
            platform_closed && attempt_closed
        },
        current,
    )
    .await
}

#[allow(clippy::too_many_arguments)]
pub(crate) async fn run<A, AF, W, WF, H, HF, V, VF, C, CF, L, LF>(
    host: u64,
    source: u64,
    editable: bool,
    can_authorize: bool,
    unlock_attempt: Option<u64>,
    recovery_registration: Option<u64>,
    authenticate: A,
    authorize: W,
    handoff: H,
    withdraw_handoff: V,
    close: C,
    current: L,
) -> Result<BridgeUnlockHandoff, BridgeReadError>
where
    A: Fn() -> AF,
    AF: Future<Output = BridgeUnlockAuthentication>,
    W: Fn(BridgeVaultUnlock) -> WF,
    WF: Future<Output = Option<BridgeEditingAuthorization>>,
    H: Fn(BridgeUnlockHandoff, Option<BridgeRecoveryUnlock>) -> HF,
    HF: Future<Output = bool>,
    V: Fn(BridgeVaultUnlock) -> VF,
    VF: Future<Output = bool>,
    C: Fn() -> CF,
    CF: Future<Output = bool>,
    L: Fn() -> LF,
    LF: Future<Output = bool>,
{
    let mut owned: Option<Provisional> = None;
    let mut handoff_attempted = false;
    let result = async {
        if !current().await {
            return Err(BridgeReadError::StaleEpoch);
        }
        let authentication = authenticate().await;
        let value = authentication.unlock.ok_or(BridgeReadError::Internal)?;
        if value.host != host
            || value.source != source
            || value.session_handle == 0
            || value.epoch == 0
        {
            return Err(BridgeReadError::InvalidArgument);
        }
        owned = Some(Provisional {
            unlock: value,
            writer: None,
            authority: None,
            committed: false,
        });
        let state = owned.as_mut().unwrap();
        if state.unlock.editable && !editable {
            return Err(BridgeReadError::InvalidArgument);
        }
        if authentication.recovery.is_some() != recovery_registration.is_some() {
            return Err(BridgeReadError::InvalidArgument);
        }
        if let Some(recovery) = authentication.recovery.as_ref() {
            if Some(recovery.registration) != recovery_registration
                || recovery.host != host
                || recovery.source != source
                || recovery.registration == 0
                || recovery.writer == 0
                || recovery.authority == 0
                || recovery.session_handle != state.unlock.session_handle
                || recovery.epoch != state.unlock.epoch
            {
                return Err(BridgeReadError::InvalidArgument);
            }
            state.writer = Some(recovery.writer);
        }
        if !current().await {
            return Err(BridgeReadError::StaleEpoch);
        }
        let writer = if state.unlock.editable && can_authorize && authentication.recovery.is_none() {
            let writer = authorize(state.unlock.clone())
                .await
                .ok_or(BridgeReadError::Internal)?;
            if writer.host != host
                || writer.source != source
                || writer.session_handle != state.unlock.session_handle
                || writer.epoch != state.unlock.epoch
                || writer.writer == 0
                || writer.authority == 0
                || writer.reused_writer
            {
                return Err(BridgeReadError::InvalidArgument);
            }
            state.writer = Some(writer.writer);
            state.authority = Some(writer.authority);
            Some(writer)
        } else {
            None
        };
        // A platform handoff installs resources from receipts. It must never
        // have to decide whether a session without a writer can be edited.
        if state.unlock.editable != state.writer.is_some() {
            return Err(BridgeReadError::InvalidArgument);
        }
        if !current().await {
            return Err(BridgeReadError::StaleEpoch);
        }
        let ordinary_proof = if authentication.recovery.is_none() {
            let attempt = unlock_attempt.ok_or(BridgeReadError::InvalidArgument)?;
            let token = SessionToken {
                handle: state.unlock.session_handle,
                epoch: state.unlock.epoch,
            };
            let fence = crate::typed_unlock::attempts::claim(host, source, attempt, token)?;
            let writer = writer
                .as_ref()
                .map(|value| ordinary_writer_witness(&fence, token, value))
                .transpose()?;
            Some(UnlockProof::Ordinary(fence, writer))
        } else {
            None
        };
        #[cfg(all(unix, feature = "local-product"))]
        if let Some(recovery) = authentication.recovery.as_ref() {
            crate::local::check_recovery_typed(recovery).map_err(|_| BridgeReadError::StaleEpoch)?;
        }
        // Even a failed channel reply may follow a native activation.
        handoff_attempted = true;
        if !handoff(state.result(), authentication.recovery.clone()).await || !current().await {
            return Err(BridgeReadError::StaleEpoch);
        }
        if let Some(recovery) = authentication.recovery {
            return claim_recovery(&recovery).map(UnlockProof::Recovery);
        }
        ordinary_proof.ok_or(BridgeReadError::Internal)
    }
    .await;
    // Always close the exact platform lease. A failed close cannot publish a session.
    let result = if !close().await {
        Err(BridgeReadError::RetirementUnconfirmed)
    } else {
        match result {
            Err(error) => Err(error),
            Ok(_) if !current().await => Err(BridgeReadError::StaleEpoch),
            Ok(proof) => {
                let Some(state) = owned.as_ref() else {
                    return Err(BridgeReadError::Internal);
                };
                let token = SessionToken {
                    handle: state.unlock.session_handle,
                    epoch: state.unlock.epoch,
                };
                // Optional metadata may wait on storage. The provisional
                // receipt must stay retractable until after this observation.
                let _ = crate::recent_vaults::refresh_bound_title(host, token);
                if !current().await {
                    Err(BridgeReadError::StaleEpoch)
                } else {
                    proof.check(host, token)
                }
            }
        }
    };
    if let Err(error) = result {
        if let Some(state) = owned.as_mut() {
            let retired = state.retire();
            crate::unlock_retirement::confirm_withdrawal(retired, async {
                !handoff_attempted || withdraw_handoff(state.unlock.clone()).await
            }).await?;
        }
        return Err(error);
    }
    let state = owned.as_mut().ok_or(BridgeReadError::Internal)?;
    state.committed = true;
    Ok(state.result())
}

struct AuthorizationGuard(Option<BridgeEditingAuthorization>);
impl AuthorizationGuard {
    fn retire(&mut self) -> Result<(), BridgeEditingAuthorizationError> {
        let Some(value) = self.0.take() else {
            return Ok(());
        };
        match abandon_editing_authorization(
            value.host,
            value.session_handle,
            value.epoch,
            value.writer,
            value.authority,
            value.reused_writer,
        ) {
            Ok(())
            | Err(
                BridgeEditingAuthorizationError::InvalidHandle
                | BridgeEditingAuthorizationError::StaleEpoch
                | BridgeEditingAuthorizationError::Locked,
            ) => Ok(()),
            Err(_) => Err(BridgeEditingAuthorizationError::CommitUncertain),
        }
    }
}
impl Drop for AuthorizationGuard {
    fn drop(&mut self) {
        if let Some(value) = self.0.take() {
            let _ = abandon_editing_authorization(
                value.host,
                value.session_handle,
                value.epoch,
                value.writer,
                value.authority,
                value.reused_writer,
            );
        }
    }
}

fn editable_revision(
    host: &vault_application::CoreHost,
    token: vault_application::SessionToken,
) -> Result<u64, BridgeEditingAuthorizationError> {
    use BridgeEditingAuthorizationError as Error;
    if host.session_save_conflicted(token).map_err(|_| Error::StaleEpoch)? {
        return Err(Error::ExternalModification);
    }
    host.session_revision(token).map_err(|_| Error::StaleEpoch)
}

fn editing_revision(
    session: &BridgeEditingSessionIdentity,
) -> Result<u64, BridgeEditingAuthorizationError> {
    let host = crate::hosts()
        .get(session.host)
        .map_err(|_| BridgeEditingAuthorizationError::InvalidHandle)?;
    editable_revision(&host, vault_application::SessionToken {
        handle: session.session,
        epoch: session.epoch,
    })
}

async fn editing_revision_after_cleanup<F: std::future::Future<Output = bool>>(
    session: &BridgeEditingSessionIdentity,
    current: impl Fn() -> F,
) -> Result<u64, BridgeEditingAuthorizationError> {
    use BridgeEditingAuthorizationError as Error;
    let scope = BridgeAttachmentRetirementScope {
        host: session.host,
        session: session.session,
        epoch: session.epoch,
    };
    crate::attachment_handoff::retry_current(scope, current)
        .await
        .map_err(|error| match error {
            BridgeReadError::StaleEpoch => Error::StaleEpoch,
            _ => Error::StorageUnavailable,
        })?;
    editing_revision(session)
}

pub(crate) async fn selected_editing<S, SF, A, AF, C, CF, L, LF>(
    selection: Option<String>, session: Option<BridgeEditingSessionIdentity>, expected_revision: Option<u64>,
    select: S, adopt: A, close: C, current: L,
) -> Result<bool, BridgeEditingAuthorizationError>
where
    S: Fn(String) -> SF, SF: std::future::Future<Output = Option<BridgeSelectedEditingScope>>,
    A: Fn(String, BridgeEditingAuthorization) -> AF, AF: std::future::Future<Output = bool>,
    C: Fn(u64, bool) -> CF, CF: std::future::Future<Output = bool>,
    L: Fn() -> LF, LF: std::future::Future<Output = bool>,
{
    use BridgeEditingAuthorizationError as Error;

    let selection = selection
        .filter(|selection| !selection.is_empty())
        .ok_or(Error::StaleEpoch)?;
    if !current().await {
        return Err(Error::StaleEpoch);
    }
    let revision = match session.as_ref() {
        Some(session) => Some(editing_revision_after_cleanup(session, &current).await?),
        None => None,
    };
    if expected_revision.is_some() && expected_revision != revision {
        return Err(Error::Conflict);
    }
    if !current().await {
        return Err(Error::StaleEpoch);
    }
    let Some(scope) = select(selection).await else {
        if !current().await {
            return Err(Error::StaleEpoch);
        }
        if let Some(session) = session.as_ref()
            && Some(editing_revision(session)?) != revision
        {
            return Err(Error::Conflict);
        }
        return Ok(false);
    };
    let Some(scope) = scope.session else {
        return if session.is_none() && current().await {
            Ok(true)
        } else {
            Err(Error::StaleEpoch)
        };
    };
    let registration = scope.registration;
    let result = match session {
        Some(session) if scope.source != 0
            && !scope.ticket.is_empty()
            && matches!(
                (scope.previous_writer, scope.previous_authority),
                (None, None) | (Some(1..), Some(1..))
            ) => editing(
            session.host,
            scope.source,
            registration,
            session.session,
            session.epoch,
            revision,
            scope.previous_writer,
            scope.previous_authority,
            |value| adopt(scope.ticket.clone(), value),
            |_| close(registration, true),
            &current,
        )
        .await
        .map(|_| true),
        _ => Err(Error::StaleEpoch),
    };
    if result.is_err() && !close(registration, false).await {
        return Err(Error::CommitUncertain);
    }
    result
}

pub(crate) async fn document_editing(
    session: BridgeEditingSessionIdentity,
    source: u64,
    editable: bool,
    open: impl Fn() -> futures::future::BoxFuture<'static, Option<u64>>,
    close: impl Fn(u64) -> futures::future::BoxFuture<'static, bool>,
    current: impl Fn() -> futures::future::BoxFuture<'static, bool>,
) -> Result<BridgeEditingAuthorization, BridgeEditingAuthorizationError> {
    use BridgeEditingAuthorizationError as Error;
    use std::sync::atomic::{AtomicBool, Ordering};

    if !editable || source == 0 || !current().await {
        return Err(Error::StaleEpoch);
    }
    let revision = editing_revision_after_cleanup(&session, &current).await?;
    let Some(registration) = open().await.filter(|value| *value != 0) else {
        if !current().await {
            return Err(Error::StaleEpoch);
        }
        if editing_revision(&session)? != revision {
            return Err(Error::Conflict);
        }
        return Err(Error::StorageUnavailable);
    };
    let closing = AtomicBool::new(false);
    let result = editing(
        session.host,
        source,
        registration,
        session.session,
        session.epoch,
        Some(revision),
        None,
        None,
        |_| std::future::ready(true),
        |_| {
            closing.store(true, Ordering::Relaxed);
            close(registration)
        },
        current,
    )
    .await;
    if !closing.load(Ordering::Relaxed) && !close(registration).await {
        return Err(Error::CommitUncertain);
    }
    result
}

#[allow(clippy::too_many_arguments)]
pub(crate) async fn editing<A, AF, C, CF, L, LF>(
    host: u64,
    source: u64,
    registration: u64,
    session: u64,
    epoch: u64,
    revision: Option<u64>,
    previous_writer: Option<u64>,
    previous_authority: Option<u64>,
    adopt: A,
    claim: C,
    current: L,
) -> Result<BridgeEditingAuthorization, BridgeEditingAuthorizationError>
where
    A: Fn(BridgeEditingAuthorization) -> AF,
    AF: Future<Output = bool>,
    C: Fn(BridgeEditingAuthorization) -> CF,
    CF: Future<Output = bool>,
    L: Fn() -> LF,
    LF: Future<Output = bool>,
{
    use BridgeEditingAuthorizationError as Error;
    if !current().await {
        return Err(Error::StaleEpoch);
    }
    let live = crate::hosts().get(host).map_err(|_| Error::InvalidHandle)?;
    let token = vault_application::SessionToken { handle: session, epoch };
    let read_revision = || editable_revision(&live, token);
    let current_revision = read_revision()?;
    if revision.is_some_and(|revision| revision != current_revision) {
        return Err(Error::Conflict);
    }
    let value = authorize_vault_editing(
        host,
        source,
        registration,
        session,
        epoch,
        current_revision,
        previous_writer,
        previous_authority,
    )?;
    let mut guard = AuthorizationGuard(Some(value.clone()));
    let result: Result<(), Error> = async {
        if !current().await || !adopt(value.clone()).await || !current().await {
            return Err(Error::StaleEpoch);
        }
        if read_revision()? != current_revision { return Err(Error::Conflict); }
        confirm_editing_authorization(
            host,
            source,
            registration,
            session,
            epoch,
            value.writer,
            value.authority,
        )?;
        let check_claim = claim_editing(&value)?;
        if !current().await {
            return Err(Error::StaleEpoch);
        }
        if !claim(value.clone()).await {
            return Err(Error::CommitUncertain);
        }
        if !current().await {
            return Err(Error::StaleEpoch);
        }
        if read_revision()? != current_revision {
            return Err(Error::Conflict);
        }
        if !std::sync::Arc::ptr_eq(&live, &crate::hosts().get(host).map_err(|_| Error::StaleEpoch)?) {
            return Err(Error::StaleEpoch);
        }
        check_claim(&live)
    }
    .await;
    if let Err(error) = result {
        guard.retire()?;
        return Err(error);
    }
    guard.0 = None;
    Ok(value)
}

pub(crate) fn claim_recovery(value: &BridgeRecoveryUnlock) -> Result<WriterWitness, BridgeReadError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        crate::local::claim_recovery_typed(value).map_err(|_| BridgeReadError::StaleEpoch)
    }
    #[cfg(all(windows, any(test, feature = "windows-local-write")))]
    {
        crate::document_entry::windows_save_scope::claim_restore(value)
            .map_err(|_| BridgeReadError::StaleEpoch)
    }
    #[cfg(not(any(all(unix, feature = "local-product"), all(windows, any(test, feature = "windows-local-write")))))]
    {
        let _ = value;
        Err(BridgeReadError::UnsupportedFormat)
    }
}

fn claim_editing(
    value: &BridgeEditingAuthorization,
) -> Result<
    impl FnOnce(&vault_application::CoreHost) -> Result<(), BridgeEditingAuthorizationError>,
    BridgeEditingAuthorizationError,
> {
    use BridgeEditingAuthorizationError as Error;
    #[cfg(all(unix, feature = "local-product"))]
    let witness = crate::local::claim_editing_authorization_typed(value)
        .map_err(editing_authorization_error)?;
    #[cfg(all(windows, feature = "windows-local-write"))]
    let witness = crate::document_entry::windows_save_scope::confirm_editing(
        value.host,
        value.source,
        value.registration,
        vault_application::SessionToken {
            handle: value.session_handle,
            epoch: value.epoch,
        },
        value.writer,
        value.authority,
        true,
    )
    .map_err(editing_authorization_error)?
    .ok_or(Error::StaleEpoch)?;
    #[cfg(any(all(unix, feature = "local-product"), all(windows, feature = "windows-local-write")))]
    {
        Ok(move |host: &vault_application::CoreHost| {
            host.check_editing_authorization_live(witness)
                .map_err(crate::Status::from)
                .map_err(editing_authorization_error)
        })
    }
    #[cfg(not(any(all(unix, feature = "local-product"), all(windows, feature = "windows-local-write"))))]
    {
        let _ = value;
        type Check = fn(&vault_application::CoreHost) -> Result<(), Error>;
        Err::<Check, _>(Error::UnsupportedFormat)
    }
}

#[cfg(test)]
mod workflow_tests {
    use super::*;
    use std::{
        cell::RefCell,
        future::ready,
        pin::pin,
        task::{Context, Poll, Waker},
    };

    fn advance(
        using_password: bool,
        dispositions: &[BridgeRecoveryDisposition],
        reply: impl Fn(&BridgeUnlockStep) -> BridgeUnlockStepResult,
    ) -> (BridgeUnlockWorkflowResult, Vec<BridgeUnlockStep>) {
        let steps = RefCell::new(Vec::new());
        let dispositions = RefCell::new(dispositions.iter().copied());
        let result = pin!(run_workflow(
            using_password,
            true,
            || ready(dispositions.borrow_mut().next()),
            |step| {
                let result = reply(&step);
                steps.borrow_mut().push(step);
                ready(result)
            },
            || ready(true),
        ))
        .poll(&mut Context::from_waker(Waker::noop()));
        let Poll::Ready(result) = result else {
            panic!("synthetic callbacks resolve immediately");
        };
        (result, steps.into_inner())
    }

    #[test]
    fn password_routes_are_independent_of_quick_unlock_metadata() {
        use BridgeRecoveryDisposition as Disposition;
        use BridgeUnlockStep as Step;
        use BridgeUnlockStepResult as Reply;
        use BridgeUnlockWorkflowResult as Result;

        let reply = |step: &Step| match step {
            Step::PrepareQuickMetadata => Reply::MetadataUnavailable,
            _ => Reply::Done,
        };
        let (result, steps) = advance(true, &[Disposition::None], reply);
        assert!(matches!(result, Result::Published));
        assert!(matches!(
            steps.as_slice(),
            [
                Step::AuthenticateWithWriter,
                Step::PublishOrdinary,
                Step::FinishPresentation
            ]
        ));
        let (result, steps) = advance(true, &[Disposition::Unsaved], reply);
        assert!(matches!(result, Result::Published));
        assert!(matches!(
            steps.as_slice(),
            [
                Step::AuthorizeRecovery,
                Step::AuthenticateRecovery,
                Step::PublishRecovery,
                Step::ResumeSave,
                Step::FinishPresentation
            ]
        ));
        let (result, steps) = advance(false, &[], reply);
        assert!(matches!(result, Result::Failed));
        assert!(matches!(steps.as_slice(), [Step::PrepareQuickMetadata]));
    }

    #[test]
    fn external_conflict_leaves_the_locked_source_and_recovery_untouched() {
        let (result, steps) = advance(true, &[BridgeRecoveryDisposition::Conflict], |_| {
            panic!("no authentication or platform cleanup may run")
        });
        assert!(matches!(
            result,
            BridgeUnlockWorkflowResult::ExternalModification
        ));
        assert!(steps.is_empty());
    }

    #[test]
    fn failed_authentication_reports_unconfirmed_source_retirement() {
        use BridgeUnlockStep as Step;
        use BridgeUnlockStepResult as Reply;
        let (result, steps) = advance(true, &[BridgeRecoveryDisposition::None], |step| match step {
            Step::AuthenticateWithWriter => Reply::Failed,
            Step::CloseFailedSource => Reply::Interrupted,
            _ => panic!("unexpected unlock effect"),
        });
        assert!(matches!(result, BridgeUnlockWorkflowResult::RetirementUnconfirmed));
        assert!(matches!(steps.as_slice(), [Step::AuthenticateWithWriter, Step::CloseFailedSource]));
    }

    #[test]
    fn recovery_conflict_is_rechecked_before_ordinary_authentication() {
        use BridgeRecoveryDisposition as Disposition;
        use BridgeUnlockStep as Step;
        use BridgeUnlockStepResult as Reply;
        use BridgeUnlockWorkflowResult as Result;

        let (result, steps) = advance(
            true,
            &[Disposition::Unsaved, Disposition::AlreadySaved],
            |step| match step {
                Step::AuthenticateRecovery => Reply::Conflict,
                _ => Reply::Done,
            },
        );
        assert!(matches!(result, Result::Published));
        assert!(matches!(
            steps.as_slice(),
            [
                Step::AuthorizeRecovery,
                Step::AuthenticateRecovery,
                Step::RetireSavedRecovery,
                Step::AuthenticateWithWriter,
                Step::PublishOrdinary,
                Step::FinishPresentation
            ]
        ));
    }

    #[test]
    fn unconfirmed_authentication_retirement_preserves_the_interruption() {
        use BridgeUnlockStep as Step;
        use BridgeUnlockStepResult as Reply;

        for disposition in [
            BridgeRecoveryDisposition::None,
            BridgeRecoveryDisposition::Unsaved,
        ] {
            let (result, _) = advance(true, &[disposition], |step| {
                let authentication = match step {
                    Step::AuthorizeRecovery => return Reply::Done,
                    Step::AuthenticateWithWriter => Step::AuthenticateWithWriter,
                    Step::AuthenticateRecovery => Step::AuthenticateRecovery,
                    _ => panic!("an unconfirmed retirement cannot publish or close the source"),
                };
                classify_unlock_step_failure(
                    authentication,
                    Some("unlock_retirement_unconfirmed".into()),
                )
            });
            assert!(matches!(result, BridgeUnlockWorkflowResult::Failed));
        }
    }

    #[test]
    fn uncertain_recovery_retirement_survives_unlock_invalidation() {
        use BridgeUnlockStep as Step;
        use BridgeUnlockStepResult as Reply;
        use std::cell::Cell;
        let live = Cell::new(true);
        let result = pin!(run_workflow(
            true,
            true,
            || ready(Some(BridgeRecoveryDisposition::AlreadySaved)),
            |step| {
                assert!(matches!(step, Step::RetireSavedRecovery));
                live.set(false);
                ready(Reply::Interrupted)
            },
            || ready(live.get()),
        ))
        .poll(&mut Context::from_waker(Waker::noop()));
        assert!(matches!(result, Poll::Ready(BridgeUnlockWorkflowResult::Failed)));
    }

    #[test]
    fn cancelling_recovery_conflict_withdraws_the_published_receipt() {
        use BridgeUnlockStep as Step;
        use BridgeUnlockStepResult as Reply;
        let (result, steps) = advance(
            true,
            &[BridgeRecoveryDisposition::Unsaved],
            |step| match step {
                Step::ResumeSave => Reply::Conflict,
                Step::ReportSaveConflict => Reply::Cancelled,
                _ => Reply::Done,
            },
        );
        assert!(matches!(result, BridgeUnlockWorkflowResult::Cancelled));
        assert!(matches!(
            steps.as_slice(),
            [
                Step::AuthorizeRecovery,
                Step::AuthenticateRecovery,
                Step::PublishRecovery,
                Step::ResumeSave,
                Step::ReportSaveConflict,
                Step::RejectReceipt
            ]
        ));
    }

    #[test]
    fn recovery_retains_workspace_only_for_a_confirmed_presentation_failure() {
        use BridgeUnlockStep as Step;
        use BridgeUnlockStepResult as Reply;
        for failure in [Reply::Failed, Reply::Interrupted, Reply::RecoveredPresentationFailed] {
            let (result, steps) = advance(
                true,
                &[BridgeRecoveryDisposition::Unsaved],
                |step| match step {
                    Step::FinishPresentation => failure,
                    _ => Reply::Done,
                },
            );
            assert!(matches!(result, BridgeUnlockWorkflowResult::Failed));
            assert_eq!(
                steps.iter().any(|step| matches!(step, Step::RejectReceipt)),
                failure != Reply::RecoveredPresentationFailed,
            );
        }
    }

    #[test]
    fn presentation_completion_cannot_publish_after_its_operation_is_revoked() {
        use BridgeUnlockStep as Step;
        use BridgeUnlockStepResult as Reply;
        use std::cell::Cell;
        let live = Cell::new(true);
        let rejected = Cell::new(false);
        let result = pin!(run_workflow(
            true,
            true,
            || ready(Some(BridgeRecoveryDisposition::None)),
            |step| {
                match step {
                    Step::FinishPresentation => live.set(false),
                    Step::RejectReceipt => rejected.set(true),
                    _ => {}
                }
                ready(Reply::Done)
            },
            || ready(live.get()),
        ))
        .poll(&mut Context::from_waker(Waker::noop()));
        assert!(matches!(
            result,
            Poll::Ready(BridgeUnlockWorkflowResult::Cancelled)
        ));
        assert!(rejected.get());
    }
}
