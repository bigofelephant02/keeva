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

pub(crate) struct Receipt<P> {
    pub identity: Identity,
    pub binding: u64,
    pub platform: P,
    witness: EditingAuthorizationWitness,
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
        Ok(pending.as_ref().is_some_and(|receipt| matches(receipt.identity)))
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
            *pending = Some(Receipt { identity, binding, platform, witness });
            Ok(())
        })?
    }

    pub(crate) fn claim(
        &self,
        host: &CoreHost,
        identity: Identity,
        check: impl FnOnce(&P) -> Result<(), Status>,
    ) -> Result<Receipt<P>, Status> {
        let witness = self.0.lock().map_err(|_| Status::Internal)?
            .as_ref().filter(|receipt| receipt.identity == identity)
            .ok_or(Status::StaleEpoch)?.witness;
        host.publish_live_editing_authorization(witness, || {
            let mut pending = self.0.lock().map_err(|_| Status::Internal)?;
            let receipt = pending.as_ref().filter(|receipt| receipt.identity == identity)
                .ok_or(Status::StaleEpoch)?;
            check(&receipt.platform)?;
            pending.take().ok_or(Status::StaleEpoch)
        })?
    }

    pub(crate) fn withdraw(&self) -> Option<Receipt<P>> {
        self.0.lock().unwrap_or_else(|error| error.into_inner()).take()
    }
}

pub(crate) fn discard(host: &CoreHost, token: SessionToken, binding: u64) -> Result<(), Status> {
    host.discard_recovery_source(token, binding).map_err(Status::from)
}
