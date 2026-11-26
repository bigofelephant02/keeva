//! Native-known cancellation owns even an unlock result whose FRB reply is lost.
use super::*;
use std::{collections::BTreeMap, sync::Mutex};
enum State {
    Ready,
    Running,
    Receipt(SessionToken),
    Claimed,
    Failed,
    Closed,
}
struct Attempt {
    fence: SourceFence,
    state: Mutex<State>,
    cancel: Mutex<Option<Box<dyn FnOnce() + Send>>>,
}
static ATTEMPTS: Mutex<BTreeMap<u64, Arc<Attempt>>> = Mutex::new(BTreeMap::new());
fn get(owner: u64, source: u64, attempt: u64) -> Result<Arc<Attempt>, CoreError> {
    let a = ATTEMPTS
        .lock()
        .map_err(|_| CoreError::Internal)?
        .get(&attempt)
        .cloned()
        .ok_or(CoreError::InvalidHandle)?;
    if a.fence.owner != owner || a.fence.source != source {
        return Err(CoreError::InvalidHandle);
    }
    Ok(a)
}
fn retire(a: &Attempt) {
    let token = {
        let mut state = a.state.lock().unwrap_or_else(|p| p.into_inner());
        match std::mem::replace(&mut *state, State::Closed) {
            State::Receipt(token) => Some(token),
            _ => None,
        }
    };
    let cancel = a.cancel.lock().unwrap_or_else(|p| p.into_inner()).take();
    if let Some(cancel) = cancel {
        cancel();
    }
    if let Some(token) = token {
        let _ = a.fence.host.close_token(token);
    }
}
fn clear_matching(owner: Option<u64>, source: Option<u64>) {
    let removed = {
        let mut attempts = ATTEMPTS.lock().unwrap_or_else(|p| p.into_inner());
        let ids: Vec<_> = attempts
            .iter()
            .filter(|(_, a)| {
                owner.is_none_or(|o| a.fence.owner == o)
                    && source.is_none_or(|source| a.fence.source == source)
            })
            .map(|(id, _)| *id)
            .collect();
        ids.into_iter()
            .filter_map(|id| attempts.remove(&id))
            .collect::<Vec<_>>()
    };
    for a in removed {
        retire(&a)
    }
}
pub(crate) fn clear(owner: Option<u64>) {
    clear_matching(owner, None)
}
pub(crate) fn clear_source(owner: u64, source: u64) {
    clear_matching(Some(owner), Some(source))
}
/// # Safety
/// Writable nonaliasing output; initialized to zero before validation. Captures
/// the exact host/source generation before KDF dispatch and needs no file grant.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn kl_unlock_attempt_register(owner: u64, source: u64, out: *mut u64) -> u32 {
    crate::guard(|| {
        if out.is_null() {
            return Err(crate::Status::InvalidArgument);
        }
        unsafe { out.write(0) };
        let id = register(owner, source).map_err(crate::Status::from)?;
        unsafe { out.write(id) };
        Ok(())
    })
}
pub(crate) fn register(owner: u64, source: u64) -> Result<u64, CoreError> {
    let fence = SourceFence::capture(owner, source)?;
    let a = Arc::new(Attempt {
        fence,
        state: Mutex::new(State::Ready),
        cancel: Mutex::new(None),
    });
    let id = vault_application::allocate_handle()?;
    let old = {
        let mut attempts = ATTEMPTS.lock().map_err(|_| CoreError::Internal)?;
        if attempts.len() >= 64
            && !attempts
                .values()
                .any(|a| a.fence.owner == owner && a.fence.source == source)
        {
            return Err(CoreError::ResourceLimit);
        }
        let old_ids: Vec<_> = attempts
            .iter()
            .filter(|(_, a)| a.fence.owner == owner && a.fence.source == source)
            .map(|(id, _)| *id)
            .collect();
        let old = old_ids
            .into_iter()
            .filter_map(|id| attempts.remove(&id))
            .collect::<Vec<_>>();
        attempts.insert(id, a.clone());
        old
    };
    for old in old {
        retire(&old)
    }
    if let Err(error) = a.fence.check(None) {
        let _ = close(owner, source, id);
        return Err(error);
    }
    Ok(id)
}
#[unsafe(no_mangle)]
pub extern "C" fn kl_unlock_attempt_claim(
    owner: u64,
    source: u64,
    attempt: u64,
    token: crate::KlSessionToken,
) -> u32 {
    crate::guard(|| {
        claim(
            owner,
            source,
            attempt,
            SessionToken {
                handle: token.handle,
                epoch: token.epoch,
            },
        )
        .map(|_| ())
        .map_err(crate::Status::from)
    })
}
pub(crate) fn claim(
    owner: u64,
    source: u64,
    attempt: u64,
    expected: SessionToken,
) -> Result<SourceFence, CoreError> {
    let a = get(owner, source, attempt)?;
    let mut state = a.state.lock().map_err(|_| CoreError::Internal)?;
    if !matches!(&*state,State::Receipt(owned) if *owned==expected) {
        return Err(CoreError::StaleEpoch);
    }
    a.fence.check(Some(expected))?;
    *state = State::Claimed;
    Ok(a.fence.clone())
}
#[unsafe(no_mangle)]
pub extern "C" fn kl_unlock_attempt_close(owner: u64, source: u64, attempt: u64) -> u32 {
    crate::guard(|| close(owner, source, attempt).map_err(crate::Status::from))
}
pub(crate) fn close(owner: u64, source: u64, attempt: u64) -> Result<(), CoreError> {
    let a = {
        let mut attempts = ATTEMPTS.lock().map_err(|_| CoreError::Internal)?;
        let a = attempts
            .get(&attempt)
            .filter(|a| a.fence.owner == owner && a.fence.source == source)
            .cloned()
            .ok_or(CoreError::InvalidHandle)?;
        attempts.remove(&attempt);
        a
    };
    retire(&a);
    Ok(())
}
fn running(a: &Attempt) -> Result<(), CoreError> {
    if matches!(
        *a.state.lock().map_err(|_| CoreError::Internal)?,
        State::Running
    ) {
        Ok(())
    } else {
        Err(CoreError::StaleEpoch)
    }
}
fn execute_attempt(
    a: Arc<Attempt>,
    run: impl FnOnce(
        &SourceFence,
        &dyn Fn() -> Result<(), CoreError>,
    ) -> Result<BridgeVaultUnlock, BridgeUnlockError>,
) -> Result<BridgeVaultUnlock, BridgeUnlockError> {
    {
        let mut state = a.state.lock().map_err(|_| BridgeUnlockError::Internal)?;
        if !matches!(*state, State::Ready) {
            return Err(BridgeUnlockError::StaleEpoch);
        }
        a.fence.check(None).map_err(error)?;
        *state = State::Running;
    }
    let result = run(&a.fence, &|| running(&a));
    match result {
        Ok(value) => {
            let token = SessionToken {
                handle: value.session_handle,
                epoch: value.epoch,
            };
            let accepted = (|| {
                let mut state = a.state.lock().map_err(|_| CoreError::Internal)?;
                if !matches!(*state, State::Running) {
                    return Err(CoreError::StaleEpoch);
                }
                a.fence.check(Some(token))?;
                *state = State::Receipt(token);
                Ok(())
            })();
            if let Err(error_value) = accepted {
                let _ = a.fence.host.close_token(token);
                return Err(error(error_value));
            }
            Ok(value)
        }
        Err(error_value) => {
            let mut state = a.state.lock().map_err(|_| BridgeUnlockError::Internal)?;
            if matches!(*state, State::Running) {
                *state = State::Failed;
            }
            Err(error_value)
        }
    }
}
pub(crate) fn unlock(
    owner: u64,
    source: u64,
    attempt: u64,
    password: &str,
    request_editable: bool,
) -> Result<BridgeVaultUnlock, BridgeUnlockError> {
    let a = get(owner, source, attempt).map_err(error)?;
    execute_attempt(a, |fence, current| {
        unlock_codecs(fence, current, password, request_editable)
    })
}

/// Authenticate and claim without an application transport in fixtures.
#[cfg(all(test, target_os = "macos", feature = "local-product"))]
pub(crate) fn unlock_and_claim(
    owner: u64,
    source: u64,
    password: &str,
    request_editable: bool,
) -> Result<BridgeVaultUnlock, BridgeUnlockError> {
    struct Registration {
        owner: u64,
        source: u64,
        attempt: u64,
    }
    impl Drop for Registration {
        fn drop(&mut self) {
            let _ = close(self.owner, self.source, self.attempt);
        }
    }

    let registration = Registration {
        owner,
        source,
        attempt: register(owner, source).map_err(error)?,
    };
    let unlocked = unlock(
        owner,
        source,
        registration.attempt,
        password,
        request_editable,
    )?;
    claim(
        owner,
        source,
        registration.attempt,
        SessionToken {
            handle: unlocked.session_handle,
            epoch: unlocked.epoch,
        },
    )
    .map_err(error)?;
    Ok(unlocked)
}

#[cfg(all(target_os = "macos", feature = "local-product"))]
pub(crate) fn execute_cancellable(
    owner: u64,
    source: u64,
    attempt: u64,
    cancel: Box<dyn FnOnce() + Send>,
    run: impl FnOnce(
        &SourceFence,
        &dyn Fn() -> Result<(), CoreError>,
    ) -> Result<BridgeVaultUnlock, BridgeUnlockError>,
) -> Result<BridgeVaultUnlock, BridgeUnlockError> {
    let a = get(owner, source, attempt).map_err(error)?;
    {
        let state = a.state.lock().map_err(|_| BridgeUnlockError::Internal)?;
        if !matches!(*state, State::Ready) {
            return Err(BridgeUnlockError::StaleEpoch);
        }
        *a.cancel.lock().map_err(|_| BridgeUnlockError::Internal)? = Some(cancel);
    }
    execute_attempt(a, run)
}

#[cfg(test)]
pub(super) fn execute_for_test(
    owner: u64,
    source: u64,
    attempt: u64,
    password: &str,
    editable: Option<&dyn VaultCodec>,
    readonly: &dyn VaultCodec,
) -> Result<BridgeVaultUnlock, BridgeUnlockError> {
    let a = get(owner, source, attempt).map_err(error)?;
    execute_attempt(a, |fence, current| {
        execute_fenced(fence, password, editable, readonly, current)
    })
}
