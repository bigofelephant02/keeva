//! Exact fresh-grant authorization fences; no OS capability or filesystem types.
use super::*;
use crate::save::SaveStatus;
#[derive(Clone, Copy)]
pub struct EditingAuthorizationWitness {
    pub(crate) token: SessionToken,
    pub(crate) source: u64,
    pub(crate) source_epoch: u64,
    pub(crate) generation: u64,
    pub(crate) revision: u64,
    pub(crate) binding: Option<(u64, u64)>,
}
pub struct EditingReconciliation {
    pub witness: EditingAuthorizationWitness,
    pub status: SaveStatus,
}
pub(super) fn check(state: &HostState, w: &EditingAuthorizationWitness) -> Result<(), CoreError> {
    let s = state.sources.get(&w.source).ok_or(CoreError::StaleEpoch)?;
    if state.generation != w.generation
        || s.epoch != w.source_epoch
        || s.pending.is_some()
        || !s.has_snapshot
    {
        return Err(CoreError::StaleEpoch);
    }
    let session = state
        .sessions
        .get(&w.token.handle)
        .ok_or(CoreError::InvalidHandle)?;
    if session.epoch != w.token.epoch {
        return Err(CoreError::StaleEpoch);
    }
    if session.document.is_none() {
        return Err(CoreError::Locked);
    }
    if session.save_conflict.is_some()
        || session.source != Some(w.source)
        || session.revision != w.revision
    {
        return Err(CoreError::Conflict);
    }
    if let Some((id, authority)) = w.binding {
        let b = state
            .saves
            .bindings
            .get(&id)
            .ok_or(CoreError::InvalidHandle)?;
        if b.token != w.token
            || b.authority != authority
            || b.source_epoch != Some((w.source, w.source_epoch))
        {
            return Err(CoreError::StaleEpoch);
        }
    }
    Ok(())
}
fn check_live(state: &HostState, w: EditingAuthorizationWitness) -> Result<(), CoreError> {
    check(state, &w)?;
    let (id, _) = w.binding.ok_or(CoreError::InvalidArgument)?;
    let binding = state
        .saves
        .bindings
        .get(&id)
        .ok_or(CoreError::InvalidHandle)?;
    if !binding.live
        || binding.attempt.is_some()
        || !matches!(
            binding.phase,
            crate::save::SavePhase::Clean | crate::save::SavePhase::Dirty
        )
    {
        return Err(CoreError::StaleEpoch);
    }
    Ok(())
}
impl EditingAuthorizationWitness {
    pub fn source_epoch(self) -> u64 {
        self.source_epoch
    }
}
impl CoreHost {
    #[allow(clippy::too_many_arguments)]
    pub fn prepare_editing_authorization(
        &self,
        token: SessionToken,
        source: u64,
        source_epoch: u64,
        generation: u64,
        revision: u64,
        binding: Option<(u64, u64)>,
    ) -> Result<EditingAuthorizationWitness, CoreError> {
        let w = EditingAuthorizationWitness {
            token,
            source,
            source_epoch,
            generation,
            revision,
            binding,
        };
        let state = self.state()?;
        check(&state, &w)?;
        Ok(w)
    }
    pub fn check_editing_authorization(
        &self,
        w: EditingAuthorizationWitness,
    ) -> Result<(), CoreError> {
        let state = self.state()?;
        check(&state, &w)
    }
    /// Final transfer needs a live qualified binding. Intermediate revoked
    /// witnesses remain usable only for the explicit reconciliation pipeline.
    pub fn check_editing_authorization_live(
        &self,
        w: EditingAuthorizationWitness,
    ) -> Result<(), CoreError> {
        let state = self.state()?;
        check_live(&state, w)
    }
    /// Atomically validate live authority while transferring only a provisional
    /// ownership receipt. Action must do bounded in-memory transfer only: no IO,
    /// provider callbacks, waiting, or recursive Core access.
    pub fn publish_live_editing_authorization<T>(
        &self,
        w: EditingAuthorizationWitness,
        action: impl FnOnce() -> T,
    ) -> Result<T, CoreError> {
        let state = self.state()?;
        check_live(&state, w)?;
        let result = action();
        drop(state);
        Ok(result)
    }

    /// Only the sealed namespace syscall, no IO/hash or Core reentry in action.
    pub fn publish_editing_authorization<T>(
        &self,
        w: EditingAuthorizationWitness,
        action: impl FnOnce() -> T,
    ) -> Result<T, CoreError> {
        let state = self.state()?;
        check(&state, &w)?;
        Ok(action())
    }
    pub fn revoke_editing_authorization(
        &self,
        w: EditingAuthorizationWitness,
    ) -> Result<(), CoreError> {
        let mut state = self.state()?;
        check(&state, &w)?;
        let (id, _) = w.binding.ok_or(CoreError::InvalidArgument)?;
        let token = state
            .saves
            .bindings
            .get(&id)
            .ok_or(CoreError::InvalidHandle)?
            .token;
        state.saves.invalidate_session(token.handle);
        state.changed()
    }
    pub fn accept_editing_binding(
        &self,
        w: EditingAuthorizationWitness,
        id: u64,
        authority: u64,
    ) -> Result<EditingReconciliation, CoreError> {
        let state = self.state()?;
        check(&state, &w)?;
        let mut next = w;
        next.binding = Some((id, authority));
        check(&state, &next)?;
        let b = state
            .saves
            .bindings
            .get(&id)
            .ok_or(CoreError::InvalidHandle)?;
        if !b.live || b.attempt.is_some() {
            return Err(CoreError::Conflict);
        };
        Ok(EditingReconciliation {
            witness: next,
            status: state.saves.status(id)?,
        })
    }
    /// One atomic authority comparison and cleanup. Existing candidates/attempts
    /// survive failed platform adoption; never detach an advanced fresh writer.
    pub fn abandon_editing_authorization(
        &self,
        id: u64,
        token: SessionToken,
        authority: u64,
        reused: bool,
    ) -> Result<bool, CoreError> {
        let mut state = self.state()?;
        let b = state
            .saves
            .bindings
            .get(&id)
            .ok_or(CoreError::InvalidHandle)?;
        if b.token != token || b.authority != authority {
            return Err(CoreError::StaleEpoch);
        }
        let detach = !reused && b.revision == b.saved_revision && b.attempt.is_none();
        state.saves.invalidate_session(token.handle);
        if detach {
            state.saves.bindings.remove(&id);
        }
        state.changed()?;
        Ok(detach)
    }
}
