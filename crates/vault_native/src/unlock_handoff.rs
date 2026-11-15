//! UI-independent provisional-session handoff. Callbacks are capability adapters
//! and presentation liveness only; Rust owns ordering, acceptance and rollback.
use crate::api::*;
use std::future::Future;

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

pub(crate) async fn prepare_and_run<P, PF, X, XF, A, AF, W, WF, H, HF, C, CF, L, LF>(
    selection: String,
    prepare: P,
    cancel: X,
    authenticate: A,
    authorize: W,
    handoff: H,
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
    let scope = match scope {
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
        close,
        current,
    )
    .await
}

pub(crate) async fn run<A, AF, W, WF, H, HF, C, CF, L, LF>(
    host: u64,
    source: u64,
    editable: bool,
    can_authorize: bool,
    unlock_attempt: Option<u64>,
    recovery_registration: Option<u64>,
    authenticate: A,
    authorize: W,
    handoff: H,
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
    C: Fn() -> CF,
    CF: Future<Output = bool>,
    L: Fn() -> LF,
    LF: Future<Output = bool>,
{
    let mut owned: Option<Provisional> = None;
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
        if state.unlock.editable && can_authorize && authentication.recovery.is_none() {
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
        }
        if !current().await {
            return Err(BridgeReadError::StaleEpoch);
        }
        if !handoff(state.result(), authentication.recovery.clone()).await || !current().await {
            return Err(BridgeReadError::StaleEpoch);
        }
        if let Some(recovery) = authentication.recovery {
            claim_recovery(&recovery)?;
        } else {
            let attempt = unlock_attempt.ok_or(BridgeReadError::InvalidArgument)?;
            crate::typed_unlock::attempts::claim(
                host,
                source,
                attempt,
                vault_application::SessionToken {
                    handle: state.unlock.session_handle,
                    epoch: state.unlock.epoch,
                },
            )?;
        }
        Ok(())
    }
    .await;
    // Always close the exact platform lease. A failed close cannot publish a session.
    let closed = close().await;
    if !closed || result.is_err() || !current().await {
        if let Some(state) = owned.as_mut() {
            state
                .retire()
                .map_err(|_| BridgeReadError::RetirementUnconfirmed)?;
        }
        return Err(if !closed {
            BridgeReadError::RetirementUnconfirmed
        } else {
            result.err().unwrap_or(BridgeReadError::StaleEpoch)
        });
    }
    let state = owned.as_mut().ok_or(BridgeReadError::Internal)?;
    // Host revocation is authoritative even if the UI's liveness signal is stale.
    crate::hosts()
        .get(host)?
        .session_revision(vault_application::SessionToken {
            handle: state.unlock.session_handle,
            epoch: state.unlock.epoch,
        })?;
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
    let current_revision = live
        .session_revision(vault_application::SessionToken {
            handle: session,
            epoch,
        })
        .map_err(|_| Error::StaleEpoch)?;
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
        confirm_editing_authorization(
            host,
            source,
            registration,
            session,
            epoch,
            value.writer,
            value.authority,
        )?;
        claim_editing(&value)?;
        if !current().await {
            return Err(Error::StaleEpoch);
        }
        if !claim(value.clone()).await { return Err(Error::CommitUncertain); }
        if !current().await { return Err(Error::StaleEpoch); }
        // Recheck after asynchronous platform work; never return a revoked authority.
        live.session_revision(vault_application::SessionToken {
            handle: session,
            epoch,
        })
        .map_err(|_| Error::StaleEpoch)?;
        Ok(())
    }
    .await;
    if let Err(error) = result {
        guard.retire()?;
        return Err(error);
    }
    guard.0 = None;
    Ok(value)
}

pub(crate) fn claim_recovery(value: &BridgeRecoveryUnlock) -> Result<(), BridgeReadError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        let status = crate::local::kl_restore_scope_unlock_claim(
            value.host,
            value.source,
            value.registration,
            crate::KlSessionToken {
                handle: value.session_handle,
                epoch: value.epoch,
            },
            value.writer,
            value.authority,
        );
        if status == 0 {
            Ok(())
        } else {
            Err(BridgeReadError::StaleEpoch)
        }
    }
    #[cfg(all(windows, any(test, feature = "windows-write-acceptance")))]
    {
        crate::document_entry::windows_save_scope::claim_restore(value)
            .map_err(|_| BridgeReadError::StaleEpoch)
    }
    #[cfg(not(any(all(unix, feature = "local-product"), all(windows, any(test, feature = "windows-write-acceptance")))))]
    {
        let _ = value;
        Err(BridgeReadError::UnsupportedFormat)
    }
}
fn claim_editing(
    value: &BridgeEditingAuthorization,
) -> Result<(), BridgeEditingAuthorizationError> {
    #[cfg(all(unix, feature = "local-product"))]
    {
        let status = crate::local::kl_restore_scope_editing_claim(
            value.host,
            value.source,
            value.registration,
            crate::KlSessionToken {
                handle: value.session_handle,
                epoch: value.epoch,
            },
            value.writer,
            value.authority,
        );
        if status == 0 {
            Ok(())
        } else {
            Err(BridgeEditingAuthorizationError::StaleEpoch)
        }
    }
    #[cfg(all(windows, feature = "windows-write-acceptance"))]
    {
        crate::document_entry::windows_save_scope::confirm_editing(
            value.host, value.source, value.registration,
            vault_application::SessionToken { handle: value.session_handle, epoch: value.epoch },
            value.writer, value.authority, true,
        ).map_err(editing_authorization_error)
    }
    #[cfg(not(any(all(unix, feature = "local-product"), all(windows, feature = "windows-write-acceptance"))))]
    {
        let _ = value;
        Err(BridgeEditingAuthorizationError::UnsupportedFormat)
    }
}
