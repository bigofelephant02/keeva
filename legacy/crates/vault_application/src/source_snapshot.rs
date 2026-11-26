//! Bounded immutable source ciphertext borrows with lifecycle checks. No OS IO.
use super::*;
impl CoreHost {
    fn check_source_snapshot(
        &self,
        source: u64,
        epoch: u64,
        generation: u64,
    ) -> Result<(), CoreError> {
        let state = self.state()?;
        let selected = state.sources.get(&source).ok_or(CoreError::InvalidHandle)?;
        if state.generation != generation || selected.epoch != epoch {
            return Err(CoreError::StaleEpoch);
        }
        if selected.pending.is_some() {
            return Err(CoreError::Conflict);
        }
        if !selected.has_snapshot {
            return Err(CoreError::NotFound);
        }
        Ok(())
    }
    /// Action executes outside the lifecycle mutex with a bounded immutable
    /// ciphertext view. Its error type remains owned by its caller/adapter.
    /// A late lifecycle failure supersedes either successful or failed action.
    pub fn with_source_snapshot<T, E>(
        &self,
        source: u64,
        epoch: u64,
        generation: u64,
        action: impl FnOnce(&[u8]) -> Result<T, E>,
    ) -> Result<Result<T, E>, CoreError> {
        let provider = {
            let state = self.state()?;
            let selected = state.sources.get(&source).ok_or(CoreError::InvalidHandle)?;
            if state.generation != generation || selected.epoch != epoch {
                return Err(CoreError::StaleEpoch);
            }
            if selected.pending.is_some() {
                return Err(CoreError::Conflict);
            }
            if !selected.has_snapshot {
                return Err(CoreError::NotFound);
            }
            selected.provider.clone()
        };
        let snapshot =
            provider
                .borrow_snapshot(&source.to_string())
                .map_err(|error| match error {
                    storage::StorageError::NotFound => CoreError::NotFound,
                    storage::StorageError::ResourceLimit => CoreError::ResourceLimit,
                    _ => CoreError::Internal,
                })?;
        drop(provider);
        self.check_source_snapshot(source, epoch, generation)?;
        let result = action(snapshot.bytes());
        drop(snapshot);
        self.check_source_snapshot(source, epoch, generation)?;
        Ok(result)
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn immutable_source_read_is_gated_before_after_and_does_not_hold_core_lock() {
        let host = CoreHost::default();
        let source = host.source_create().unwrap();
        let read = host.source_read_begin(source).unwrap();
        host.source_read_publish(read, b"synthetic ciphertext")
            .unwrap();
        let state = host.host_snapshot().unwrap();
        let epoch = state.sources[0].epoch;
        assert_eq!(
            host.with_source_snapshot(source, epoch, state.generation, |bytes| Ok::<_, CoreError>(
                bytes.len()
            ))
            .unwrap()
            .unwrap(),
            20
        );
        assert!(matches!(
            host.with_source_snapshot(source, epoch, state.generation, |_| {
                host.lock_sessions().unwrap();
                Ok::<_, CoreError>(())
            }),
            Err(CoreError::StaleEpoch)
        ));
        let state = host.host_snapshot().unwrap();
        let epoch = state.sources[0].epoch;
        assert!(matches!(
            host.with_source_snapshot(source, epoch, state.generation, |_| {
                let read = host.source_read_begin(source).unwrap();
                host.source_read_publish(read, b"replacement").unwrap();
                Err::<(), _>(CoreError::Internal)
            }),
            Err(CoreError::StaleEpoch)
        ));
    }
}
