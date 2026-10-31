//! Source-exclusive encrypted recovery retirement. No filesystem/codec types.
use super::*;
#[derive(Clone, Copy)]
pub struct RecoveryRetirementTicket {
    source: u64,
    epoch: u64,
    generation: u64,
    nonce: u64,
}
fn check(state: &HostState, ticket: RecoveryRetirementTicket) -> Result<(), CoreError> {
    let source = state
        .sources
        .get(&ticket.source)
        .ok_or(CoreError::StaleEpoch)?;
    if state.generation != ticket.generation
        || source.epoch != ticket.epoch
        || source.pending.is_some()
        || !source.has_snapshot
        || state.recovery_retirements.get(&ticket.source) != Some(&ticket.nonce)
    {
        return Err(CoreError::StaleEpoch);
    }
    if state
        .sessions
        .values()
        .any(|s| s.source == Some(ticket.source) && s.document.is_some())
    {
        return Err(CoreError::Conflict);
    }
    Ok(())
}
impl CoreHost {
    pub fn prepare_recovery_retirement(
        &self,
        source: u64,
        epoch: u64,
        generation: u64,
    ) -> Result<RecoveryRetirementTicket, CoreError> {
        let mut state = self.state()?;
        if state.recovery_retirements.contains_key(&source) {
            return Err(CoreError::Conflict);
        }
        let ticket = RecoveryRetirementTicket {
            source,
            epoch,
            generation,
            nonce: allocate_handle()?,
        };
        let registered = state.sources.get(&source).ok_or(CoreError::InvalidHandle)?;
        if registered.epoch != epoch
            || state.generation != generation
            || registered.pending.is_some()
            || !registered.has_snapshot
        {
            return Err(CoreError::StaleEpoch);
        }
        if state
            .sessions
            .values()
            .any(|s| s.source == Some(source) && s.document.is_some())
        {
            return Err(CoreError::Conflict);
        }
        state.recovery_retirements.insert(source, ticket.nonce);
        state.changed()?;
        Ok(ticket)
    }
    pub fn check_recovery_retirement(
        &self,
        ticket: RecoveryRetirementTicket,
    ) -> Result<(), CoreError> {
        let state = self.state()?;
        check(&state, ticket)
    }
    /// Compare the fresh authorized original to this exact source cache outside
    /// the lifecycle mutex; source replacement is checked again afterwards.
    pub fn check_recovery_retirement_original(
        &self,
        ticket: RecoveryRetirementTicket,
        observed: &[u8],
    ) -> Result<(), CoreError> {
        if observed.len() > MAX_SNAPSHOT_BYTES {
            return Err(CoreError::ResourceLimit);
        }
        let provider = {
            let state = self.state()?;
            check(&state, ticket)?;
            state
                .sources
                .get(&ticket.source)
                .ok_or(CoreError::StaleEpoch)?
                .provider
                .clone()
        };
        let snapshot = provider
            .borrow_snapshot(&ticket.source.to_string())
            .map_err(|_| CoreError::Conflict)?;
        if snapshot.bytes() != observed {
            return Err(CoreError::Conflict);
        }
        drop(snapshot);
        self.check_recovery_retirement(ticket)
    }
    /// Only a sealed namespace syscall; no IO/hash/Core reentry in action.
    pub fn publish_recovery_retirement<T>(
        &self,
        ticket: RecoveryRetirementTicket,
        action: impl FnOnce() -> T,
    ) -> Result<T, CoreError> {
        let state = self.state()?;
        check(&state, ticket)?;
        Ok(action())
    }
    /// Even cancellation advances this exact source epoch, so a KDF begun before
    /// the reservation cannot publish after its exclusivity is released.
    pub fn finish_recovery_retirement(
        &self,
        ticket: RecoveryRetirementTicket,
    ) -> Result<u64, CoreError> {
        let mut state = self.state()?;
        if state.recovery_retirements.get(&ticket.source) != Some(&ticket.nonce) {
            return Err(CoreError::StaleEpoch);
        }
        let valid = check(&state, ticket);
        // Exhaustion must retain the exclusive gate: clearing it with an
        // unchanged epoch would admit a KDF captured before cancellation.
        let Some(source) = state.sources.get(&ticket.source) else {
            state.recovery_retirements.remove(&ticket.source);
            return Err(CoreError::StaleEpoch);
        };
        let epoch = source
            .epoch
            .checked_add(1)
            .ok_or(CoreError::ResourceLimit)?;
        state.recovery_retirements.remove(&ticket.source);
        state
            .sources
            .get_mut(&ticket.source)
            .ok_or(CoreError::StaleEpoch)?
            .epoch = epoch;
        state.changed()?;
        valid?;
        Ok(epoch)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicUsize, Ordering};
    struct NeverDecode(AtomicUsize);
    impl VaultCodec for NeverDecode {
        fn unlock(&self, _: &[u8], _: &str) -> Result<Box<dyn VaultDocument>, CoreError> {
            self.0.fetch_add(1, Ordering::SeqCst);
            Err(CoreError::Internal)
        }
    }
    #[test]
    fn retirement_epoch_exhaustion_keeps_gate_until_host_lock_revokes_old_kdf() {
        let host = CoreHost::default();
        let source = host.source_create().unwrap();
        let read = host.source_read_begin(source).unwrap();
        host.source_read_publish(read, b"synthetic ciphertext")
            .unwrap();
        host.state()
            .unwrap()
            .sources
            .get_mut(&source)
            .unwrap()
            .epoch = u64::MAX;
        let generation = host.host_snapshot().unwrap().generation;
        let ticket = host
            .prepare_recovery_retirement(source, u64::MAX, generation)
            .unwrap();
        assert_eq!(
            host.finish_recovery_retirement(ticket),
            Err(CoreError::ResourceLimit)
        );
        assert_eq!(
            host.finish_recovery_retirement(ticket),
            Err(CoreError::ResourceLimit)
        );
        assert!(
            host.state()
                .unwrap()
                .recovery_retirements
                .contains_key(&source)
        );
        let codec = NeverDecode(AtomicUsize::new(0));
        assert!(matches!(
            host.unlock_source(
                &codec,
                source,
                UnlockCredentials {
                    password: Some("synthetic"),
                    keyfile: None
                }
            ),
            Err(CoreError::Conflict)
        ));
        assert_eq!(codec.0.load(Ordering::SeqCst), 0);
        host.lock_sessions().unwrap();
        assert!(host.state().unwrap().recovery_retirements.is_empty());
        assert!(host.check_recovery_retirement(ticket).is_err());
    }
}
