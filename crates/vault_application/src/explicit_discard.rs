//! Exact user-confirmation lifecycle fences; no filesystem or platform types.
use super::*;
use vault_domain::HostCursor;
impl CoreHost {
    /// Hold the lifecycle mutex only around a sealed namespace action.
    pub fn explicit_discard_fence<T>(
        &self,
        cursor: HostCursor,
        generation: u64,
        action: impl FnOnce() -> T,
    ) -> Result<T, CoreError> {
        let state = self.state()?;
        if state.generation != generation || state.journal.cursor() != cursor {
            return Err(CoreError::StaleEpoch);
        }
        Ok(action())
    }
    /// Compare the confirmed revision and revoke its complete host atomically.
    /// A new lock/source/edit after confirmation cannot be silently accepted.
    pub fn begin_explicit_discard(
        &self,
        cursor: HostCursor,
        generation: u64,
    ) -> Result<(HostCursor, u64), CoreError> {
        let mut state = self.state()?;
        if state.generation != generation || state.journal.cursor() != cursor {
            return Err(CoreError::StaleEpoch);
        }
        state.generation = state
            .generation
            .checked_add(1)
            .ok_or(CoreError::ResourceLimit)?;
        #[cfg(any(test, feature = "dev-fixtures", feature = "local-write"))]
        state.saves.invalidate_all();
        state.sessions.clear();
        state.recovery_retirements.clear();
        state.sources.clear();
        state.source_bytes = 0;
        state.changed()?;
        Ok((state.journal.cursor(), state.generation))
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn confirmation_fences_changes_and_post_revoke_work() {
        let host = CoreHost::default();
        let old = host.host_snapshot().unwrap();
        let source = host.source_create().unwrap();
        assert_eq!(
            host.begin_explicit_discard(old.cursor, old.generation),
            Err(CoreError::StaleEpoch)
        );
        let confirmed = host.host_snapshot().unwrap();
        let (cursor, generation) = host
            .begin_explicit_discard(confirmed.cursor, confirmed.generation)
            .unwrap();
        assert!(host.host_snapshot().unwrap().sources.is_empty());
        assert!(host.source_read_begin(source).is_err());
        assert_eq!(
            host.explicit_discard_fence(cursor, generation, || 42),
            Ok(42)
        );
        host.lock_all().unwrap();
        assert_eq!(
            host.explicit_discard_fence(cursor, generation, || 42),
            Err(CoreError::StaleEpoch)
        );
    }
}
