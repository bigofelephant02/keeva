//! Protected factor read, real codec authentication, and exact source publication.
//! Material is borrowed only inside Rust and never returned in an error/DTO.
use super::*;
use zeroize::Zeroizing;
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum QuickUnlockReadOutcome {
    Delivered,
    Cancelled,
    Unavailable,
    Uncertain,
    Foreign,
}
pub trait QuickUnlockReadProvider: Send + Sync {
    /// Verify the complete protected source/record/ownership/version frame before
    /// delivering its exact 32-byte factor synchronously, exactly once.
    fn read_protected(
        &self,
        intent: EnrollmentIntent,
        receive: &mut dyn FnMut(&[u8]) -> Result<(), CoreError>,
    ) -> QuickUnlockReadOutcome;
    /// Core calls this only after acquiring host and configuration publication
    /// fences. Execute the bounded in-memory insertion synchronously exactly
    /// once if this operation is still current; no OS work, waits or Core reentry.
    /// Cancellation and this gate must share the provider's delivery mutex.
    fn publish_if_current(
        &self,
        publish: &mut dyn FnMut() -> Result<SessionToken, CoreError>,
    ) -> Result<SessionToken, CoreError> {
        publish()
    }
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum QuickUnlockRevocation {
    /// Configuration is durably disabled. Exact OS cleanup may still be tracked
    /// by the retained committed journal/ownership record; this is not deletion.
    Disabled,
    PersistenceUncertain,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum QuickUnlockError {
    Core(CoreError),
    Platform(QuickUnlockReadOutcome),
    AuthenticationFailed(QuickUnlockRevocation),
}
impl From<CoreError> for QuickUnlockError {
    fn from(value: CoreError) -> Self {
        Self::Core(value)
    }
}
type ConfigurationAction<'a> = Box<dyn FnOnce() -> Result<SessionToken, CoreError> + Send + 'a>;
struct ConfigurationDelivery<'a> {
    action: Option<ConfigurationAction<'a>>,
    token: Option<SessionToken>,
}
/// Only Core constructs this one-shot publication. A trusted store must acquire
/// its filesystem lease and verify exact-current metadata before calling publish.
/// The filesystem lease is held only across bounded host/config/delivery insertion,
/// never across protected reads or KDF work. No fallible IO belongs in this gate.
pub struct QuickUnlockConfigurationPublication<'a> {
    host: &'a CoreHost,
    thread: std::thread::ThreadId,
    calls: std::sync::atomic::AtomicUsize,
    invalid: std::sync::atomic::AtomicBool,
    transferred: std::sync::atomic::AtomicBool,
    delivery: Mutex<ConfigurationDelivery<'a>>,
}
impl<'a> QuickUnlockConfigurationPublication<'a> {
    pub(crate) fn new(
        host: &'a CoreHost,
        action: impl FnOnce() -> Result<SessionToken, CoreError> + Send + 'a,
    ) -> Self {
        Self {
            host,
            thread: std::thread::current().id(),
            calls: std::sync::atomic::AtomicUsize::new(0),
            invalid: std::sync::atomic::AtomicBool::new(false),
            transferred: std::sync::atomic::AtomicBool::new(false),
            delivery: Mutex::new(ConfigurationDelivery {
                action: Some(Box::new(action)),
                token: None,
            }),
        }
    }
    pub fn publish(&self) -> Result<SessionToken, CoreError> {
        use std::sync::atomic::Ordering;
        if self.calls.fetch_add(1, Ordering::SeqCst) != 0
            || self.thread != std::thread::current().id()
        {
            self.invalid.store(true, Ordering::SeqCst);
            return Err(CoreError::Conflict);
        }
        let action = self
            .delivery
            .lock()
            .map_err(|_| CoreError::Internal)?
            .action
            .take()
            .ok_or(CoreError::Conflict)?;
        let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(action))
            .unwrap_or(Err(CoreError::Internal));
        if let Ok(token) = result {
            self.delivery.lock().map_err(|_| CoreError::Internal)?.token = Some(token);
        }
        result
    }
    pub(crate) fn complete(
        &self,
        result: Result<SessionToken, CoreError>,
    ) -> Result<SessionToken, CoreError> {
        use std::sync::atomic::Ordering;
        let token = self.delivery.lock().map_err(|_| CoreError::Internal)?.token;
        if self.calls.load(Ordering::SeqCst) != 1
            || self.invalid.load(Ordering::SeqCst)
            || result
                .as_ref()
                .is_ok_and(|returned| Some(*returned) != token)
            || result.is_err()
        {
            return Err(result.err().unwrap_or(CoreError::Conflict));
        }
        self.transferred.store(true, Ordering::SeqCst);
        result
    }
}
impl Drop for QuickUnlockConfigurationPublication<'_> {
    fn drop(&mut self) {
        use std::sync::atomic::Ordering;
        if !self.transferred.load(Ordering::SeqCst) {
            let token = self
                .delivery
                .lock()
                .unwrap_or_else(|p| p.into_inner())
                .token;
            if let Some(token) = token {
                let _ = self.host.close_token(token);
            }
        }
    }
}
impl CoreHost {
    /// The journal and provider are trusted scoped adapters, not UI supplied
    /// metadata. Failure never disables ordinary primary-password authentication.
    pub fn unlock_source_quick(
        &self,
        codec: &dyn VaultCodec,
        source: u64,
        journal: &dyn EnrollmentJournal,
        provider: &dyn QuickUnlockReadProvider,
    ) -> Result<SessionToken, QuickUnlockError> {
        let context = {
            let state = self.state()?;
            configuration::quick_context(&state, source)?
        };
        let rows = journal.load()?;
        if rows.len() > MAX_RECORDS {
            return Err(CoreError::ResourceLimit.into());
        }
        let mut seen = std::collections::BTreeSet::new();
        let mut committed = false;
        for row in rows {
            let row = EnrollmentJournalRecord::decode(&row.encode())?;
            if !seen.insert(row.intent().record().identifier()) {
                return Err(CoreError::Conflict.into());
            }
            if row.intent().record() == context.intent.record() {
                if row.intent() != context.intent
                    || row.phase() != EnrollmentJournalPhase::Committed
                {
                    return Err(CoreError::Conflict.into());
                }
                committed = true;
            }
        }
        if !committed {
            return Err(CoreError::NotFound.into());
        }
        let mut failure = None;
        let result = self.unlock_source_using(
            source,
            Some(context.row),
            |encrypted| {
                {
                    let state = self.state()?;
                    context.check(&state)?;
                }
                let thread = std::thread::current().id();
                let mut calls = 0usize;
                let mut invalid = false;
                let mut factor: Option<Zeroizing<[u8; 32]>> = None;
                let outcome = provider.read_protected(context.intent, &mut |bytes| {
                    calls += 1;
                    if calls != 1 || bytes.len() != 32 || std::thread::current().id() != thread {
                        invalid = true;
                        return Err(CoreError::InvalidArgument);
                    }
                    let mut owned = Zeroizing::new([0; 32]);
                    owned.copy_from_slice(bytes);
                    factor = Some(owned);
                    Ok(())
                });
                if outcome != QuickUnlockReadOutcome::Delivered {
                    failure = Some(QuickUnlockError::Platform(outcome));
                    return Err(CoreError::AuthenticationFailed);
                }
                if invalid || calls != 1 {
                    return Err(CoreError::InvalidArgument);
                }
                {
                    let state = self.state()?;
                    context.check(&state)?;
                }
                let factor = factor.ok_or(CoreError::InvalidArgument)?;
                match codec.unlock_with_password_digest(encrypted, factor.as_ref()) {
                    Ok(document) => {
                        if document.authentication_origin() != AuthenticationOrigin::QuickUnlock {
                            return Err(CoreError::Internal);
                        }
                        Ok(document)
                    }
                    Err(CoreError::AuthenticationFailed) => {
                        // Wrong factor and authenticated-header tampering cannot be
                        // distinguished; never claim a proven external password edit.
                        {
                            let state = self.state()?;
                            context.check(&state)?;
                        }
                        let revocation = if self.configuration_reject_quick(&context).is_ok() {
                            QuickUnlockRevocation::Disabled
                        } else {
                            QuickUnlockRevocation::PersistenceUncertain
                        };
                        failure = Some(QuickUnlockError::AuthenticationFailed(revocation));
                        Err(CoreError::AuthenticationFailed)
                    }
                    Err(error) => Err(error),
                }
            },
            Some(provider),
            Some(context.configuration_store()),
        );
        result.map_err(|error| failure.unwrap_or(QuickUnlockError::Core(error)))
    }
}
