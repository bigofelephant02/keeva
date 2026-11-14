//! Save orchestration shared by every UI and platform adapter.
use crate::api::*;
use std::future::Future;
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
    RF: Future<Output = bool>,
    F: Fn(u64, u64) -> FF,
    FF: Future<Output = bool>,
    C: Fn() -> CF,
    CF: Future<Output = bool>,
    L: Fn() -> LF,
    LF: Future<Output = bool>,
{
    let result: Result<BridgeSaveState, Failure> = async {
        if !current().await {
            return Err(Failure::Code("core_4"));
        }
        let mut reply = scope().await;
        if let Some(error) = reply.failure.as_deref() {
            if renewable(error) && current().await {
                verify_revision(host, session, epoch, revision)?;
                if renew(revision).await && current().await {
                    verify_revision(host, session, epoch, revision)?;
                    reply = scope().await;
                }
            }
        }
        if let Some(error) = reply.failure.as_deref() {
            return Err(Failure::Code(if revoked(error) {
                "core_4"
            } else if error == "save_scope_invalid" {
                "save_scope_invalid"
            } else {
                "save_scope_unavailable"
            }));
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
        let policy = policy().await.ok_or(Failure::Code("preferences"))?;
        if !current().await {
            return Err(Failure::Code("core_4"));
        }
        let writer = request.writer;
        let saved = safe_save(request, policy, revision).map_err(Failure::Save)?;
        if saved.epoch != epoch
            || saved.revision != revision
            || saved.saved_revision != revision
            || saved.phase != BridgeSavePhase::Clean
        {
            return Err(Failure::Code("save_unconfirmed"));
        }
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
    let closed = close().await;
    let current = current().await;
    match result {
        Ok(_) if !closed => BridgeSaveHandoffResult {
            saved: None,
            error: None,
            failure: Some("save_unconfirmed".into()),
        },
        Ok(_) if !current => BridgeSaveHandoffResult {
            saved: None,
            error: None,
            failure: Some("core_4".into()),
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
    }
}
enum Failure {
    Save(BridgeSaveError),
    Code(&'static str),
}
fn verify_revision(host: u64, session: u64, epoch: u64, revision: u64) -> Result<(), Failure> {
    let state = query_session_write_state(host, session, epoch).map_err(|error| {
        Failure::Code(match error {
            BridgeReadError::InvalidHandle
            | BridgeReadError::Locked
            | BridgeReadError::StaleEpoch => "core_4",
            _ => "save_unconfirmed",
        })
    })?;
    if state.needs_recovery {
        return Err(Failure::Code("core_14"));
    }
    if state.revision != revision {
        return Err(Failure::Code("core_10"));
    }
    Ok(())
}
fn revoked(code: &str) -> bool {
    matches!(code, "stale" | "closed" | "core_2" | "core_3" | "core_4")
}
fn renewable(code: &str) -> bool {
    !revoked(code) && !matches!(code, "save_scope_invalid" | "unavailable")
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn invalid_or_revoked_scopes_never_qualify_for_renewal() {
        for code in [
            "stale",
            "closed",
            "core_2",
            "core_3",
            "core_4",
            "save_scope_invalid",
            "unavailable",
        ] {
            assert!(!renewable(code));
        }
        assert!(renewable("file_access"));
    }
}
