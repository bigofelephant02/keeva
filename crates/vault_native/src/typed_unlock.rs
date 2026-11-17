//! Typed product password-only unlock over the shared C/FRB host registry.
use crate::api::{BridgeUnlockError, BridgeVaultUnlock};
use std::sync::Arc;
use vault_application::{CoreHost, SessionToken, UnlockCredentials, VaultCodec};
use vault_domain::CoreError;
#[cfg(test)]
type Hook = Box<dyn FnOnce(&Arc<CoreHost>, SessionToken)>;
#[cfg(test)]
thread_local! {static AFTER_UNLOCK:std::cell::RefCell<Option<Hook>>=const{std::cell::RefCell::new(None)};static AFTER_NAME:std::cell::RefCell<Option<Hook>>=const{std::cell::RefCell::new(None)};}
pub(crate) fn error(error: CoreError) -> BridgeUnlockError {
    match error {
        CoreError::InvalidArgument => BridgeUnlockError::InvalidArgument,
        CoreError::InvalidHandle => BridgeUnlockError::InvalidHandle,
        CoreError::Locked => BridgeUnlockError::Locked,
        CoreError::StaleEpoch => BridgeUnlockError::StaleEpoch,
        CoreError::AuthenticationFailed => BridgeUnlockError::AuthenticationFailed,
        CoreError::InvalidDatabase => BridgeUnlockError::InvalidDatabase,
        CoreError::InvalidKeyFile => BridgeUnlockError::InvalidKeyFile,
        CoreError::UnsupportedFormat => BridgeUnlockError::UnsupportedFormat,
        CoreError::Conflict => BridgeUnlockError::Conflict,
        CoreError::NotFound => BridgeUnlockError::NotFound,
        CoreError::ResourceLimit => BridgeUnlockError::ResourceLimit,
        CoreError::Internal => BridgeUnlockError::Internal,
    }
}
#[derive(Clone)]
pub(crate) struct SourceFence {
    pub(crate) owner: u64,
    pub(crate) host: Arc<CoreHost>,
    pub(crate) source: u64,
    pub(crate) epoch: u64,
    pub(crate) generation: u64,
}
impl SourceFence {
    pub(crate) fn capture(owner: u64, source: u64) -> Result<Self, CoreError> {
        let host = crate::hosts().get(owner)?;
        let state = host.host_snapshot()?;
        let selected = state
            .sources
            .iter()
            .find(|s| s.handle == source)
            .ok_or(CoreError::InvalidHandle)?;
        if selected.read_pending {
            return Err(CoreError::Conflict);
        }
        if !selected.has_snapshot {
            return Err(CoreError::NotFound);
        }
        Ok(Self {
            owner,
            host,
            source,
            epoch: selected.epoch,
            generation: state.generation,
        })
    }
    pub(crate) fn check(&self, token: Option<SessionToken>) -> Result<(), CoreError> {
        let state = self.host.host_snapshot()?;
        let source = state
            .sources
            .iter()
            .find(|s| s.handle == self.source)
            .ok_or(CoreError::StaleEpoch)?;
        if state.generation != self.generation
            || source.epoch != self.epoch
            || !source.has_snapshot
            || source.read_pending
        {
            return Err(CoreError::StaleEpoch);
        }
        if let Some(token) = token {
            let session = state
                .sessions
                .iter()
                .find(|s| s.handle == token.handle)
                .ok_or(CoreError::InvalidHandle)?;
            if session.epoch != token.epoch {
                return Err(CoreError::StaleEpoch);
            }
            if !session.unlocked {
                return Err(CoreError::Locked);
            }
            if session.source != Some(self.source) {
                return Err(CoreError::InvalidHandle);
            }
        }
        let current = crate::hosts().get(self.owner)?;
        if !Arc::ptr_eq(&current, &self.host) {
            return Err(CoreError::InvalidHandle);
        }
        Ok(())
    }
}
#[cfg(test)]
pub(crate) fn unlock(
    owner: u64,
    source: u64,
    password: &str,
    request_editable: bool,
) -> Result<BridgeVaultUnlock, BridgeUnlockError> {
    let fence = SourceFence::capture(owner, source).map_err(error)?;
    unlock_codecs(&fence, &|| Ok(()), password, request_editable)
}
fn unlock_codecs(
    fence: &SourceFence,
    current: &dyn Fn() -> Result<(), CoreError>,
    password: &str,
    request_editable: bool,
) -> Result<BridgeVaultUnlock, BridgeUnlockError> {
    #[cfg(any(
        all(unix, feature = "local-product"),
        all(windows, feature = "windows-local-write")
    ))]
    if crate::protected_keychain::workspace::get(fence.owner, fence.source).is_ok() {
        // Optional quick capability admission precedes password authentication,
        // so its own cold generation fence cannot stale this primary attempt.
        // Failure of optional platform metadata must not block primary fallback.
        let _ = crate::protected_keychain::workspace::ensure_cold_ready(fence.owner, fence.source);
    }
    #[cfg(any(
        all(unix, feature = "local-product"),
        all(windows, feature = "windows-local-write")
    ))]
    let editable: Option<&dyn VaultCodec> = if request_editable {
        Some(&vault_kdbx::EditableKdbxCodec)
    } else {
        None
    };
    #[cfg(not(any(
        all(unix, feature = "local-product"),
        all(windows, feature = "windows-local-write")
    )))]
    let editable: Option<&dyn VaultCodec> = {
        let _ = request_editable;
        None
    };
    execute_fenced(fence, password, editable, &vault_kdbx::KdbxCodec, current)
}
#[cfg(test)]
fn execute(
    owner: u64,
    source: u64,
    password: &str,
    editable: Option<&dyn VaultCodec>,
    readonly: &dyn VaultCodec,
) -> Result<BridgeVaultUnlock, BridgeUnlockError> {
    let fence = SourceFence::capture(owner, source).map_err(error)?;
    execute_fenced(&fence, password, editable, readonly, &|| Ok(()))
}
struct PendingUnlock<'a> {
    host: &'a CoreHost,
    token: SessionToken,
    accepted: bool,
}
impl Drop for PendingUnlock<'_> {
    fn drop(&mut self) {
        if !self.accepted {
            let _ = self.host.close_token(self.token);
        }
    }
}
fn execute_fenced(
    fence: &SourceFence,
    password: &str,
    editable: Option<&dyn VaultCodec>,
    readonly: &dyn VaultCodec,
    current: &dyn Fn() -> Result<(), CoreError>,
) -> Result<BridgeVaultUnlock, BridgeUnlockError> {
    if password.len() > vault_kdbx::MAX_PASSWORD_BYTES {
        return Err(BridgeUnlockError::ResourceLimit);
    }
    current().map_err(error)?;
    fence.check(None).map_err(error)?;
    let source = fence.source;
    let credentials = || UnlockCredentials {
        password: Some(password),
        keyfile: None,
    };
    let outcome = if let Some(codec) = editable {
        match fence.host.unlock_source(codec, source, credentials()) {
            Ok(token) => Ok((token, true)),
            Err(CoreError::UnsupportedFormat) => {
                fence.check(None).map_err(error)?;
                current().map_err(error)?;
                fence
                    .host
                    .unlock_source(readonly, source, credentials())
                    .map(|token| (token, false))
            }
            Err(failure) => Err(failure),
        }
    } else {
        fence
            .host
            .unlock_source(readonly, source, credentials())
            .map(|token| (token, false))
    };
    let (token, editable) = match outcome {
        Ok(value) => value,
        Err(failure) => {
            fence.check(None).map_err(error)?;
            current().map_err(error)?;
            return Err(error(failure));
        }
    };
    finish_token(fence, current, token, editable)
}
pub(crate) fn finish_token(
    fence: &SourceFence,
    current: &dyn Fn() -> Result<(), CoreError>,
    token: SessionToken,
    editable: bool,
) -> Result<BridgeVaultUnlock, BridgeUnlockError> {
    let source = fence.source;
    let mut pending = PendingUnlock {
        host: &fence.host,
        token,
        accepted: false,
    };
    let publication = (|| {
        #[cfg(test)]
        if let Some(inject) = AFTER_UNLOCK.with(|hook| hook.borrow_mut().take()) {
            inject(&fence.host, token);
        }
        current()?;
        fence.check(Some(token))?;
        let vault_name = fence.host.vault_name(token)?;
        #[cfg(test)]
        if let Some(inject) = AFTER_NAME.with(|hook| hook.borrow_mut().take()) {
            inject(&fence.host, token);
        }
        current()?;
        fence.check(Some(token))?;
        Ok(BridgeVaultUnlock {
            host: fence.owner,
            source,
            session_handle: token.handle,
            epoch: token.epoch,
            editable,
            vault_name,
        })
    })();
    pending.accepted = publication.is_ok();
    publication.map_err(error)
}

pub(crate) fn abandon(owner: u64, session: u64, epoch: u64) -> Result<(), BridgeUnlockError> {
    crate::close_session_token(
        owner,
        SessionToken {
            handle: session,
            epoch,
        },
    )
    .map_err(error)
}
#[cfg(test)]
#[path = "typed_unlock_tests.rs"]
mod tests;

#[path = "unlock_attempts.rs"]
pub(crate) mod attempts;
