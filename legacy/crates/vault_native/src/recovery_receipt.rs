//! Shared provisional restore ownership. Platform adapters retain only the
//! resources they must adopt or release with the exact receipt.
use crate::Status;
use std::sync::Mutex;
use vault_application::{
    CoreHost, SessionToken, editing_authorization::EditingAuthorizationWitness,
};

#[derive(Clone, Copy, PartialEq, Eq)]
pub(crate) struct Identity {
    pub token: SessionToken,
    pub writer: u64,
    pub authority: u64,
}

/// Execute only the in-memory handoff of the exact receipt under Core's
/// session, source, revision and writer-authority fence.
fn with_live_receipt<T>(
    host: &CoreHost,
    expected: Identity,
    received: Identity,
    witness: EditingAuthorizationWitness,
    transfer: impl FnOnce() -> Result<T, Status>,
) -> Result<T, Status> {
    if expected != received {
        return Err(Status::StaleEpoch);
    }
    host.publish_live_editing_authorization(witness, transfer)?
}

pub(crate) struct Receipt<P> {
    pub identity: Identity,
    pub binding: u64,
    pub platform: P,
    witness: EditingAuthorizationWitness,
}

impl<P> Receipt<P> {
    pub(crate) fn witness(&self) -> EditingAuthorizationWitness {
        self.witness
    }
}

pub(crate) struct Pending<P>(Mutex<Option<Receipt<P>>>);

impl<P> Default for Pending<P> {
    fn default() -> Self {
        Self(Mutex::new(None))
    }
}

impl<P> Pending<P> {
    pub(crate) fn contains(&self, matches: impl FnOnce(Identity) -> bool) -> Result<bool, Status> {
        let pending = self.0.lock().map_err(|_| Status::Internal)?;
        Ok(pending
            .as_ref()
            .is_some_and(|receipt| matches(receipt.identity)))
    }

    pub(crate) fn publish(
        &self,
        host: &CoreHost,
        identity: Identity,
        binding: u64,
        witness: EditingAuthorizationWitness,
        platform: P,
        check: impl FnOnce(&P) -> Result<(), Status>,
    ) -> Result<(), Status> {
        host.publish_live_editing_authorization(witness, || {
            let mut pending = self.0.lock().map_err(|_| Status::Internal)?;
            check(&platform)?;
            if pending.is_some() {
                return Err(Status::Conflict);
            }
            *pending = Some(Receipt {
                identity,
                binding,
                platform,
                witness,
            });
            Ok(())
        })?
    }

    pub(crate) fn claim(
        &self,
        host: &CoreHost,
        identity: Identity,
        check: impl FnOnce(&P) -> Result<(), Status>,
    ) -> Result<Receipt<P>, Status> {
        self.with_checked(host, identity, check, |pending| {
            pending.take().ok_or(Status::StaleEpoch)
        })
    }

    #[cfg(all(target_os = "macos", feature = "local-product"))]
    pub(crate) fn check(
        &self,
        host: &CoreHost,
        identity: Identity,
        check: impl FnOnce(&P) -> Result<(), Status>,
    ) -> Result<(), Status> {
        self.with_checked(host, identity, check, |_| Ok(()))
    }

    fn with_checked<T>(
        &self,
        host: &CoreHost,
        identity: Identity,
        check: impl FnOnce(&P) -> Result<(), Status>,
        finish: impl FnOnce(&mut Option<Receipt<P>>) -> Result<T, Status>,
    ) -> Result<T, Status> {
        let witness = self
            .0
            .lock()
            .map_err(|_| Status::Internal)?
            .as_ref()
            .filter(|receipt| receipt.identity == identity)
            .ok_or(Status::StaleEpoch)?
            .witness;
        with_live_receipt(host, identity, identity, witness, || {
            let mut pending = self.0.lock().map_err(|_| Status::Internal)?;
            let receipt = pending
                .as_ref()
                .filter(|receipt| receipt.identity == identity)
                .ok_or(Status::StaleEpoch)?;
            check(&receipt.platform)?;
            finish(&mut pending)
        })
    }

    pub(crate) fn withdraw(&self) -> Option<Receipt<P>> {
        self.0
            .lock()
            .unwrap_or_else(|error| error.into_inner())
            .take()
    }
}

pub(crate) fn discard(host: &CoreHost, token: SessionToken, binding: u64) -> Result<(), Status> {
    host.discard_recovery_source(token, binding)
        .map_err(Status::from)
}

enum EditingState<P> {
    Preparing(P),
    Pending(Receipt<P>),
    Confirmed(Receipt<P>),
}

pub(crate) enum EditingStep {
    Check,
    Confirm,
    Claim,
}

pub(crate) struct Editing<P>(Mutex<Option<EditingState<P>>>);

impl<P> Default for Editing<P> {
    fn default() -> Self {
        Self(Mutex::new(None))
    }
}

impl<P> Editing<P> {
    pub(crate) fn contains(&self, matches: impl FnOnce(&P) -> bool) -> Result<bool, Status> {
        let slot = self.0.lock().map_err(|_| Status::Internal)?;
        Ok(slot.as_ref().is_some_and(|state| {
            matches(match state {
                EditingState::Preparing(platform) => platform,
                EditingState::Pending(receipt) | EditingState::Confirmed(receipt) => {
                    &receipt.platform
                }
            })
        }))
    }

    #[cfg(all(target_os = "macos", feature = "local-product"))]
    pub(crate) fn prepare(
        &self,
        platform: P,
        check: impl FnOnce() -> Result<(), Status>,
    ) -> Result<(), Status> {
        let mut slot = self.0.lock().map_err(|_| Status::Internal)?;
        check()?;
        if slot.is_some() {
            return Err(Status::Conflict);
        }
        *slot = Some(EditingState::Preparing(platform));
        Ok(())
    }

    pub(crate) fn publish(
        &self,
        host: &CoreHost,
        identity: Identity,
        witness: EditingAuthorizationWitness,
        platform: P,
        check: impl FnOnce(&P) -> Result<(), Status>,
    ) -> Result<(), Status> {
        host.publish_live_editing_authorization(witness, || {
            let mut slot = self.0.lock().map_err(|_| Status::Internal)?;
            check(&platform)?;
            if !matches!(slot.as_ref(), None | Some(EditingState::Preparing(_))) {
                return Err(Status::Conflict);
            }
            *slot = Some(EditingState::Pending(Receipt {
                identity,
                witness,
                platform,
                binding: identity.writer,
            }));
            Ok(())
        })?
    }

    pub(crate) fn advance(
        &self,
        host: &CoreHost,
        identity: Identity,
        step: EditingStep,
        check: impl FnOnce(&P) -> Result<(), Status>,
    ) -> Result<Option<Receipt<P>>, Status> {
        let (expected, witness) = {
            let slot = self.0.lock().map_err(|_| Status::Internal)?;
            let receipt = match slot.as_ref() {
                Some(EditingState::Pending(receipt) | EditingState::Confirmed(receipt)) => receipt,
                _ => return Err(Status::NotFound),
            };
            (receipt.identity, receipt.witness)
        };
        with_live_receipt(host, expected, identity, witness, || {
            let mut slot = self.0.lock().map_err(|_| Status::Internal)?;
            match (&step, slot.as_ref()) {
                (
                    EditingStep::Check | EditingStep::Confirm,
                    Some(EditingState::Pending(receipt)),
                )
                | (EditingStep::Claim, Some(EditingState::Confirmed(receipt))) => {
                    if receipt.identity != identity {
                        return Err(Status::StaleEpoch);
                    }
                    check(&receipt.platform)?;
                }
                (EditingStep::Confirm, Some(EditingState::Confirmed(_))) => {
                    return Err(Status::Conflict);
                }
                _ => return Err(Status::StaleEpoch),
            }
            match (step, slot.take()) {
                (EditingStep::Check, state) => {
                    *slot = state;
                    Ok(None)
                }
                (EditingStep::Confirm, Some(EditingState::Pending(receipt))) => {
                    *slot = Some(EditingState::Confirmed(receipt));
                    Ok(None)
                }
                (EditingStep::Claim, Some(EditingState::Confirmed(receipt))) => Ok(Some(receipt)),
                (_, state) => {
                    *slot = state;
                    Err(Status::StaleEpoch)
                }
            }
        })
    }

    pub(crate) fn withdraw(&self) -> Option<P> {
        self.0
            .lock()
            .unwrap_or_else(|error| error.into_inner())
            .take()
            .map(|state| match state {
                EditingState::Preparing(platform) => platform,
                EditingState::Pending(receipt) | EditingState::Confirmed(receipt) => {
                    receipt.platform
                }
            })
    }
}
