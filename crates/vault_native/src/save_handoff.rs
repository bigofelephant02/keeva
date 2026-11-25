//! Save orchestration shared by every UI and platform adapter.
use crate::api::*;
use std::future::Future;
#[allow(clippy::too_many_arguments)]
pub(crate) async fn run<S, SF, P, PF, R, RF, F, FF, C, CF, L, LF>(
    host: u64,
    session: u64,
    epoch: u64,
    revision: u64,
    scope: S,
    policy: P,
    renew: R,
    refresh: F,
    close: C,
    current: L,
) -> BridgeSaveHandoffResult
where
    S: Fn() -> SF,
    SF: Future<Output = BridgeSaveScopeReply>,
    P: Fn() -> PF,
    PF: Future<Output = Option<BridgeSafeSavePolicy>>,
    R: Fn(u64) -> RF,
    RF: Future<Output = Option<String>>,
    F: Fn(u64, u64) -> FF,
    FF: Future<Output = bool>,
    C: Fn() -> CF,
    CF: Future<Output = Result<bool, BridgeReadError>>,
    L: Fn() -> LF,
    LF: Future<Output = bool>,
{
    if !current().await {
        return BridgeSaveHandoffResult {
            saved: None,
            error: None,
            failure: Some("core_4".into()),
        };
    }
    let mut attempted_scope = false;
    let result: Result<BridgeSaveState, Failure> = async {
        let state = verify_revision(host, session, epoch, revision)?;
        // A save retry can arrive after the accepted edit lost its writer.
        // Check the original revision on both sides of the OS prompt.
        let needs_grant = state.dirty
            && !state.can_save
            && state
                .read_only_reasons
                .contains(&BridgeReadOnlyReason::WritePermissionRequired);
        let renew_once = || async {
            if !current().await {
                return Err(Failure::Code("core_4"));
            }
            verify_revision(host, session, epoch, revision)?;
            let issue = renew(revision).await;
            let renewal = renewal_outcome(issue.as_deref(), true);
            if matches!(renewal, Err(Failure::Code("save_grant_unconfirmed"))) {
                return renewal;
            }
            if !current().await {
                return Err(Failure::Code("core_4"));
            }
            let after = verify_revision(host, session, epoch, revision)?;
            renewal?;
            renewal_outcome(None, after.can_save)
        };
        if needs_grant {
            renew_once().await?;
        }
        attempted_scope = true;
        let mut reply = scope().await;
        if !current().await {
            return Err(Failure::Code("core_4"));
        }
        if let Some(error) = reply.failure.as_deref()
            && !needs_grant
            && renewable(error)
            && current().await
        {
            renew_once().await?;
            reply = scope().await;
        }
        if !current().await {
            return Err(Failure::Code("core_4"));
        }
        // A failed system reply still belongs to the revision that requested it.
        // Report a newer Core state before interpreting that reply.
        verify_revision(host, session, epoch, revision)?;
        if let Some(error) = reply.failure.as_deref() {
            return Err(scope_failure(error));
        }
        let request = reply.request.ok_or(Failure::Code("save_scope_invalid"))?;
        if request.host_handle != host
            || request.session_handle != session
            || request.epoch != epoch
            || request.writer == 0
            || request.registration == 0
        {
            return Err(Failure::Code("save_scope_invalid"));
        }
        if !current().await {
            return Err(Failure::Code("core_4"));
        }
        let policy = policy().await;
        if !current().await {
            return Err(Failure::Code("core_4"));
        }
        verify_revision(host, session, epoch, revision)?;
        let policy = policy.ok_or(Failure::Code("preferences"))?;
        let writer = request.writer;
        let saved = safe_save(request, policy, revision).map_err(Failure::Save)?;
        if saved.epoch != epoch
            || saved.revision != revision
            || saved.saved_revision != revision
            || saved.phase != BridgeSavePhase::Clean
        {
            return Err(Failure::Code("save_unconfirmed"));
        }
        // Recent names are optional metadata and cannot turn a saved vault into a retry.
        let _ = crate::recent_vaults::refresh_bound_title(
            host,
            vault_application::SessionToken {
                handle: session,
                epoch,
            },
        );
        if !current().await {
            return Err(Failure::Code("core_4"));
        }
        // Locator refresh failure cannot turn a confirmed file write into a retry.
        let _ = refresh(writer, revision).await;
        if !current().await {
            return Err(Failure::Code("core_4"));
        }
        Ok(saved)
    }
    .await;
    let closed = if attempted_scope {
        close().await
    } else {
        Ok(true)
    };
    let current = current().await;
    let token = vault_application::SessionToken {
        handle: session,
        epoch,
    };
    let owner = crate::hosts().get(host);
    if closed.is_err()
        && let Ok(owner) = &owner
    {
        let _ = owner.observe_mutation(token, None, true);
    }
    // Keep a real conflict on the live session even if the UI dismissed its command.
    if matches!(
        &result,
        Err(Failure::Save(BridgeSaveError::ExternalModification))
    ) && let Ok(owner) = &owner
    {
        let _ = owner.record_save_conflict(token);
    }
    let revoked = || BridgeSaveHandoffResult {
        saved: None,
        error: None,
        failure: Some("core_4".into()),
    };
    if !current {
        return revoked();
    }
    let publish = || {
        Ok(match result {
            _ if closed.is_err() => BridgeSaveHandoffResult {
                saved: None,
                error: None,
                failure: Some("save_grant_unconfirmed".into()),
            },
            Ok(_) if closed == Ok(false) => BridgeSaveHandoffResult {
                saved: None,
                error: None,
                failure: Some("save_unconfirmed".into()),
            },
            Ok(saved) => BridgeSaveHandoffResult {
                saved: Some(saved),
                error: None,
                failure: None,
            },
            Err(Failure::Save(error)) => BridgeSaveHandoffResult {
                saved: None,
                error: Some(error),
                failure: None,
            },
            Err(Failure::Code(code)) => BridgeSaveHandoffResult {
                saved: None,
                error: None,
                failure: Some(code.into()),
            },
        })
    };
    owner
        .and_then(|owner| owner.publish_session_metadata(token, None, publish))
        .unwrap_or_else(|_| revoked())
}
enum Failure {
    Save(BridgeSaveError),
    Code(&'static str),
}
fn verify_revision(
    host: u64,
    session: u64,
    epoch: u64,
    revision: u64,
) -> Result<BridgeSessionWriteState, Failure> {
    let read_error = |error| {
        Failure::Code(match error {
            BridgeReadError::InvalidHandle
            | BridgeReadError::Locked
            | BridgeReadError::StaleEpoch => "core_4",
            _ => "save_unconfirmed",
        })
    };
    let state = query_session_write_state(host, session, epoch).map_err(read_error)?;
    if state.needs_recovery {
        return Err(Failure::Code("core_14"));
    }
    if state.revision != revision {
        return Err(Failure::Code("core_10"));
    }
    if session_save_conflicted(host, session, epoch).map_err(read_error)? {
        return Err(Failure::Save(BridgeSaveError::ExternalModification));
    }
    Ok(state)
}
pub(crate) async fn renew_writer<S, SF, A, AF, C, CF, L, LF>(
    selection: Option<String>,
    session: BridgeEditingSessionIdentity,
    revision: u64,
    select: S,
    adopt: A,
    close: C,
    current: L,
) -> Option<String>
where
    S: Fn(String) -> SF,
    SF: Future<Output = BridgeSaveGrantReply>,
    A: Fn(String, BridgeEditingAuthorization) -> AF,
    AF: Future<Output = Option<String>>,
    C: Fn(u64, bool) -> CF,
    CF: Future<Output = Option<String>>,
    L: Fn() -> LF,
    LF: Future<Output = bool>,
{
    use BridgeEditingAuthorizationError as Error;
    if selection.is_none() {
        return Some("unavailable".into());
    }
    let observed = std::sync::Mutex::new(None);
    let remember = |failure: Option<String>| {
        let success = failure.is_none();
        if let Some(issue) = failure {
            observed
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .get_or_insert(issue);
        }
        success
    };
    let token = (session.host, session.session, session.epoch);
    let result = crate::unlock_handoff::selected_editing(
        selection,
        Some(session),
        Some(revision),
        |id| {
            let reply = select(id);
            async {
                let reply = reply.await;
                remember(reply.failure);
                reply.scope
            }
        },
        |ticket, receipt| {
            let effect = adopt(ticket, receipt);
            async { remember(effect.await) }
        },
        |registration, complete| {
            let effect = close(registration, complete);
            async { remember(effect.await) }
        },
        &current,
    )
    .await;
    let issue = observed.into_inner().unwrap_or_else(|e| e.into_inner());
    let failure = match result {
        Err(Error::CommitUncertain | Error::Internal) => Some("core_15".into()),
        _ if !current().await => Some("core_4".into()),
        Err(Error::Conflict) => Some("core_10".into()),
        Err(Error::ExternalModification) => Some("external_modification".into()),
        _ if issue.is_some() => issue,
        Ok(true) => None,
        Ok(false) => Some("denied".into()),
        Err(Error::StaleEpoch | Error::Locked | Error::InvalidHandle) => Some("core_4".into()),
        Err(Error::StorageUnavailable) => Some("file_access".into()),
        Err(Error::RecoveryRequired) => Some("core_14".into()),
        Err(_) => Some("core_15".into()),
    };
    match failure.as_deref().map(grant_error) {
        Some(BridgeWorkspaceGrantError::Uncertain) => {
            // Even a dismissed command can leave the live session's writer uncertain.
            let _ = observe_session_mutation(token.0, token.1, token.2, None, true);
        }
        Some(BridgeWorkspaceGrantError::ExternalModification) => {
            if let Ok(host) = crate::hosts().get(token.0) {
                let _ = host.record_save_conflict(vault_application::SessionToken {
                    handle: token.1,
                    epoch: token.2,
                });
            }
        }
        _ => {}
    }
    failure
}

pub(crate) fn grant_error(code: &str) -> BridgeWorkspaceGrantError {
    use BridgeWorkspaceGrantError as Error;
    match code {
        "denied" | "cancelled" => Error::Denied,
        code if revoked(code) => Error::Revoked,
        "external_modification" => Error::ExternalModification,
        "core_10" => Error::Conflict,
        "core_14" => Error::Recovery,
        "busy" | "unavailable" | "file_access" | "core_13" => Error::Unavailable,
        _ => Error::Uncertain,
    }
}

fn renewal_outcome(issue: Option<&str>, writable: bool) -> Result<(), Failure> {
    use BridgeWorkspaceGrantError as Error;
    let issue = match issue {
        None if writable => return Ok(()),
        None => Error::Denied,
        Some(code) => grant_error(code),
    };
    Err(match issue {
        Error::Denied => Failure::Code("save_authorization"),
        Error::Revoked => Failure::Code("core_4"),
        Error::ExternalModification => Failure::Save(BridgeSaveError::ExternalModification),
        Error::Conflict => Failure::Code("core_10"),
        Error::Recovery => Failure::Code("core_14"),
        Error::Unavailable => Failure::Code("save_scope_unavailable"),
        Error::Uncertain => Failure::Code("save_grant_unconfirmed"),
    })
}

pub(crate) fn revoked(code: &str) -> bool {
    matches!(code, "stale" | "closed" | "core_2" | "core_3" | "core_4")
}
fn renewable(code: &str) -> bool {
    matches!(code, "grant_missing" | "file_access")
}

fn scope_failure(code: &str) -> Failure {
    if code == "external_modification" {
        return Failure::Save(BridgeSaveError::ExternalModification);
    }
    Failure::Code(match code {
        code if revoked(code) => "core_4",
        "core_10" => "core_10",
        "core_14" => "core_14",
        "core_15" | "save_unconfirmed" => "save_unconfirmed",
        "save_scope_invalid" => "save_scope_invalid",
        _ => "save_scope_unavailable",
    })
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn renewal_distinguishes_an_uncertain_grant_from_a_cancelled_prompt() {
        assert!(matches!(
            renewal_outcome(Some("core_15"), true),
            Err(Failure::Code("save_grant_unconfirmed"))
        ));
        assert!(matches!(
            renewal_outcome(Some("cancelled"), true),
            Err(Failure::Code("save_authorization"))
        ));
        assert!(renewal_outcome(None, true).is_ok());
        assert!(renewal_outcome(None, false).is_err());
    }

    #[test]
    fn only_access_failures_qualify_for_scope_renewal() {
        for code in [
            "stale",
            "closed",
            "core_2",
            "core_3",
            "core_4",
            "core_10",
            "core_14",
            "core_15",
            "busy",
            "cancelled",
            "save_scope_invalid",
            "unavailable",
            "write_unavailable",
        ] {
            assert!(!renewable(code));
        }
        assert!(renewable("file_access"));
        assert!(renewable("grant_missing"));
        assert!(matches!(scope_failure("core_10"), Failure::Code("core_10")));
        assert!(matches!(scope_failure("core_14"), Failure::Code("core_14")));
        assert!(matches!(
            scope_failure("core_15"),
            Failure::Code("save_unconfirmed")
        ));
    }
}

#[allow(clippy::too_many_arguments)]
pub(crate) async fn finish_submitted<O, OF, S, SF, C, CF>(
    host: u64,
    session: u64,
    epoch: u64,
    expected: Option<u64>,
    recovery_can_renew: Option<bool>,
    observe: O,
    save: S,
    current: C,
) -> Result<BridgeSubmittedSaveResult, BridgeReadError>
where
    O: Fn(BridgeSessionWriteState) -> OF,
    OF: Future<Output = bool>,
    S: Fn(u64) -> SF,
    SF: Future<Output = BridgeSubmittedSaveResult>,
    C: Fn() -> CF,
    CF: Future<Output = bool>,
{
    use BridgeSubmittedSaveResult as Outcome;
    if !current().await {
        return Ok(Outcome::Cancelled);
    }
    let state = query_session_write_state(host, session, epoch)?;
    let revision = state.revision;
    if !observe(state).await || !current().await {
        return Ok(Outcome::Cancelled);
    }
    let live_revision = || {
        crate::hosts()
            .get(host)?
            .session_revision(vault_application::SessionToken {
                handle: session,
                epoch,
            })
    };
    let state = match query_session_write_state(host, session, epoch) {
        Ok(state) if state.revision == revision => state,
        Ok(_) => return Err(BridgeReadError::Conflict),
        Err(
            BridgeReadError::InvalidHandle | BridgeReadError::Locked | BridgeReadError::StaleEpoch,
        ) => return Ok(Outcome::Cancelled),
        Err(error) => return Err(error),
    };
    if expected.is_some_and(|expected| expected != revision) {
        return Err(BridgeReadError::Conflict);
    }
    if state.needs_recovery
        || recovery_can_renew
            .is_some_and(|can_renew| !state.dirty || !(state.can_save || can_renew))
    {
        return Err(BridgeReadError::RecoveryRequired);
    }
    if !state.dirty {
        return Ok(Outcome::Complete);
    }
    if session_save_conflicted(host, session, epoch)? {
        return Ok(Outcome::Conflict);
    }
    let outcome = save(revision).await;
    if !current().await {
        return Ok(Outcome::Cancelled);
    }
    match live_revision() {
        Ok(_) => (),
        Err(
            vault_domain::CoreError::InvalidHandle
            | vault_domain::CoreError::Locked
            | vault_domain::CoreError::StaleEpoch,
        ) => return Ok(Outcome::Cancelled),
        Err(error) => return Err(error.into()),
    }
    if outcome == Outcome::Failed && session_save_conflicted(host, session, epoch)? {
        return Ok(Outcome::Conflict);
    }
    if outcome == Outcome::Complete {
        confirm_submitted_save(host, session, epoch, revision)?;
    }
    Ok(outcome)
}

pub(crate) fn confirm_submitted_save(
    host: u64,
    session: u64,
    epoch: u64,
    revision: u64,
) -> Result<(), BridgeReadError> {
    let state = query_session_write_state(host, session, epoch)?;
    if state.dirty || state.needs_recovery || state.revision != revision {
        return Err(BridgeReadError::CommitUncertain);
    }
    Ok(())
}

#[allow(clippy::too_many_arguments)]
pub(crate) async fn conflict_exit<C, CF, R, RF, E, EF, L, LF>(
    host_id: u64,
    token: vault_application::SessionToken,
    host_confirms_exit: bool,
    supports_exit: bool,
    confirm: C,
    retire: R,
    exit: E,
    current: L,
) -> Result<bool, BridgeReadError>
where
    C: Fn() -> CF,
    CF: Future<Output = bool>,
    R: Fn() -> RF,
    RF: Future<Output = bool>,
    E: Fn() -> EF,
    EF: Future<Output = bool>,
    L: Fn() -> LF,
    LF: Future<Output = bool>,
{
    let host = crate::hosts().get(host_id)?;
    if !current().await {
        return Ok(false);
    }
    let Some(request) = host.begin_save_conflict_exit(token)? else {
        return Ok(false);
    };
    struct ExitRequest<'a>(
        &'a vault_application::CoreHost,
        vault_application::SessionToken,
        u64,
    );
    impl Drop for ExitRequest<'_> {
        fn drop(&mut self) {
            self.0.close_save_conflict_exit(self.1, self.2);
        }
    }
    let _exit_request = ExitRequest(&host, token, request);
    if !confirm().await || !current().await {
        return Ok(false);
    }
    if !supports_exit {
        return Err(BridgeReadError::StorageUnavailable);
    }
    if host_confirms_exit {
        host.approve_save_conflict_exit(token, request)?;
    } else {
        host.session_revision(token)?;
        if !retire().await {
            return Err(BridgeReadError::RetirementUnconfirmed);
        }
    }
    Ok(exit().await)
}

pub(crate) async fn credential_save_state<O, OF, L, LF, C, CF>(
    scope: BridgeAttachmentRetirementScope,
    expected_revision: u64,
    ticket: u32,
    open: O,
    close: std::sync::Arc<L>,
    current: C,
) -> Result<BridgeSaveState, BridgeCredentialPreparationError>
where
    O: Fn(u32) -> OF,
    OF: Future<Output = BridgeSaveScopeReply>,
    L: Fn(u32) -> LF + Send + Sync + 'static,
    LF: Future<Output = bool> + Send + 'static,
    C: Fn() -> CF,
    CF: Future<Output = bool>,
{
    use BridgeCredentialPreparationError as Error;
    use std::sync::atomic::{AtomicBool, Ordering};
    let attempted = AtomicBool::new(false);
    let open_current = || async {
        match query_session_write_state(scope.host, scope.session, scope.epoch) {
            Ok(state) if state.needs_recovery => BridgeSaveScopeReply {
                request: None,
                failure: Some("core_14".into()),
            },
            Ok(state) if state.revision == expected_revision && state.can_save => {
                attempted.store(true, Ordering::Relaxed);
                open(ticket).await
            }
            _ => BridgeSaveScopeReply {
                request: None,
                failure: Some("core_4".into()),
            },
        }
    };
    let opened = crate::attachment_handoff::prepare_write_scope(scope, open_current, current).await;
    let state = match (opened.request, opened.failure) {
        (Some(request), None) => query_save_state(request).map_err(|error| match error {
            BridgeSaveError::CommitUncertain | BridgeSaveError::RecoveryRequired => {
                Error::Uncertain
            }
            BridgeSaveError::ExternalModification => Error::ExternalModification,
            _ => Error::StateUnavailable,
        }),
        (_, Some(code)) if code == "core_14" => Err(Error::Uncertain),
        (_, Some(code)) if !revoked(&code) => Err(Error::ScopeUnavailable),
        _ => Err(Error::StateUnavailable),
    };
    if attempted.load(Ordering::Relaxed) && !close(ticket).await {
        if crate::attachment_handoff::defer_close(scope, Box::new(move || Box::pin(close(ticket))))
            .is_err()
        {
            let _ = observe_session_mutation(scope.host, scope.session, scope.epoch, None, true);
            return Err(Error::AuthorizationUnconfirmed);
        }
        return state.and(Err(Error::ScopeUnavailable));
    }
    state
}

pub(crate) async fn prepare_credentials<R, RF, S, SF, C, CF>(
    observed_epoch: u64,
    observed_revision: u64,
    read: R,
    save: S,
    current: C,
) -> Result<Option<crate::api::BridgeSaveState>, crate::api::BridgeCredentialPreparationError>
where
    R: Fn() -> RF,
    RF: std::future::Future<Output = Result<BridgeSaveState, BridgeCredentialPreparationError>>,
    S: Fn(u64) -> SF,
    SF: std::future::Future<Output = bool>,
    C: Fn() -> CF,
    CF: std::future::Future<Output = bool>,
{
    use crate::api::{BridgeCredentialPreparationError as Error, BridgeSavePhase};

    if !current().await {
        return Ok(None);
    }
    let first = read().await;
    if !current().await {
        return Ok(None);
    }
    let mut state = first?;
    if state.epoch != observed_epoch || state.revision != observed_revision {
        return Err(Error::StateUnavailable);
    }
    if state.phase == BridgeSavePhase::Uncertain {
        return Err(Error::Uncertain);
    }
    let clean = |state: &crate::api::BridgeSaveState| {
        state.phase == BridgeSavePhase::Clean && state.revision == state.saved_revision
    };
    if state.phase == BridgeSavePhase::Dirty && state.revision > state.saved_revision {
        let (revision, epoch) = (state.revision, state.epoch);
        let saved = save(revision).await;
        if !current().await {
            return Ok(None);
        }
        if !saved {
            return Err(Error::StateUnavailable);
        }
        let reread = read().await;
        if !current().await {
            return Ok(None);
        }
        state = reread?;
        if state.epoch != epoch || state.revision != revision || !clean(&state) {
            return Err(Error::StateUnavailable);
        }
    }
    if !clean(&state) {
        return Err(Error::Dirty);
    }
    Ok(Some(state))
}

#[cfg(test)]
mod credential_tests {
    use super::prepare_credentials;
    use crate::api::{BridgeCredentialPreparationError as Error, BridgeSavePhase, BridgeSaveState};
    use futures::executor::block_on;
    use std::{cell::Cell, future::ready};

    #[test]
    fn credential_preparation_does_not_reread_after_revoked_prerequisite_save() {
        let current = Cell::new(true);
        let outcome = block_on(prepare_credentials(
            7,
            4,
            || {
                assert!(current.get(), "a revoked change must not reread the scope");
                ready(Ok(BridgeSaveState {
                    epoch: 7,
                    revision: 4,
                    saved_revision: 3,
                    phase: BridgeSavePhase::Dirty,
                }))
            },
            |revision| {
                assert_eq!(revision, 4);
                current.set(false);
                ready(true)
            },
            || ready(current.get()),
        ));
        assert!(matches!(outcome, Ok(None)));
    }

    #[test]
    fn credential_change_rejects_a_different_revision_after_prerequisite_save() {
        let read_count = Cell::new(0);
        let saves = Cell::new(0);
        let outcome = block_on(prepare_credentials(
            7,
            4,
            || {
                let first = read_count.replace(read_count.get() + 1) == 0;
                ready(Ok(BridgeSaveState {
                    epoch: 7,
                    revision: if first { 4 } else { 5 },
                    saved_revision: if first { 3 } else { 5 },
                    phase: if first {
                        BridgeSavePhase::Dirty
                    } else {
                        BridgeSavePhase::Clean
                    },
                }))
            },
            |revision| {
                assert_eq!(revision, 4);
                saves.set(saves.get() + 1);
                ready(true)
            },
            || ready(true),
        ));
        assert!(matches!(outcome, Err(Error::StateUnavailable)));
        assert_eq!(read_count.get(), 2);
        assert_eq!(saves.get(), 1);
    }
}
