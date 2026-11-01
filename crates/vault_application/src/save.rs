//! Internal development save lifecycle. No product writer or transport entry point.
//! Platform authority stays in Native; this ledger owns business revisions,
//! attempted ciphertext identity, uncertainty and result revocation.
use crate::storage::{EncryptedSnapshot, MAX_SNAPSHOT_BYTES, StorageError, StorageVersion};
use crate::{CoreHost, HostState, SessionToken, UnlockCredentials, allocate_handle};
use sha2::{Digest, Sha256};
use std::collections::BTreeMap;
use vault_domain::CoreError;

#[derive(Clone, Copy, PartialEq, Eq)]
pub struct EncryptedIdentity([u8; 32]);
impl EncryptedIdentity {
    pub fn of(encrypted: &[u8]) -> Self {
        Self(Sha256::digest(encrypted).into())
    }
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SavePhase {
    Clean,
    Dirty,
    Encoding,
    Prepared,
    Saving,
    Conflict,
    RecoveryRequired,
    Uncertain,
    ReopenRequired,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SaveStatus {
    pub binding: u64,
    pub authority: u64,
    pub phase: SavePhase,
    pub revision: u64,
    pub saved_revision: u64,
    pub attempt: Option<u64>,
}
#[derive(Clone, Copy)]
pub struct SaveTicket {
    binding: u64,
    attempt: u64,
    token: SessionToken,
    generation: u64,
    authority: u64,
    source_epoch: Option<(u64, u64)>,
    revision: u64,
}
/// Process-local business fence for explicit backup replacement. It is neither
/// filesystem authority nor an instruction to persist an unverified candidate.
#[derive(Clone, Copy)]
pub struct BackupRestoreTicket {
    binding: u64,
    token: SessionToken,
    generation: u64,
    authority: u64,
    source_epoch: Option<(u64, u64)>,
    revision: u64,
    attempt: u64,
}
pub struct SavePlan {
    pub ticket: SaveTicket,
    pub expected: StorageVersion,
    encrypted: Vec<u8>,
    // Last field: release actual ciphertext before returning bytes/metadata
    // capacity, even after the Core ticket has been canceled or revoked.
    _plan_bytes: crate::byte_budget::ByteReservation,
}
impl SavePlan {
    pub fn encrypted(&self) -> &[u8] {
        &self.encrypted
    }
}
pub enum CommitOutcome {
    Committed(EncryptedSnapshot),
    Failed(StorageError),
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SaveResolution {
    CandidatePresent,
    OriginalPresent,
}
struct Binding {
    token: SessionToken,
    authority: u64,
    live: bool,
    source_epoch: Option<(u64, u64)>,
    base: EncryptedIdentity,
    version: StorageVersion,
    revision: u64,
    saved_revision: u64,
    phase: SavePhase,
    recovery: Option<(RecoveryId, EncryptedIdentity)>,
    attempt: Option<u64>,
    #[cfg(feature = "local-write")]
    history: structural_history::HistoryLedger,
}
#[derive(Clone, Copy)]
struct Attempt {
    ticket: SaveTicket,
    base: EncryptedIdentity,
    candidate: Option<EncryptedIdentity>,
}
#[derive(Default)]
pub(crate) struct Ledger {
    bindings: BTreeMap<u64, Binding>,
    attempts: BTreeMap<u64, Attempt>,
}
impl Ledger {
    #[cfg(feature = "local-write")]
    pub(crate) fn copied_recovery(
        &self,
        token: SessionToken,
        revision: u64,
    ) -> Result<Option<(RecoveryId, EncryptedIdentity)>, CoreError> {
        let mut accepted = None;
        for b in self
            .bindings
            .values()
            .filter(|b| b.token == token && b.revision == revision)
        {
            if let Some(proof) = b.recovery {
                if accepted.is_some_and(|old| old != proof) {
                    return Err(CoreError::Conflict);
                }
                accepted = Some(proof);
            }
        }
        Ok(accepted)
    }
    #[cfg(feature = "local-write")]
    pub(crate) fn has_write_authority(&self, state: &HostState, token: SessionToken) -> bool {
        self.bindings
            .keys()
            .any(|&id| binding(state, id, token).is_ok())
    }
    pub(crate) fn invalidate_session(&mut self, handle: u64) {
        for binding in self
            .bindings
            .values_mut()
            .filter(|binding| binding.token.handle == handle)
        {
            binding.live = false;
            #[cfg(feature = "local-write")]
            binding.history.clear();
            if let Some(id) = binding.attempt {
                if self
                    .attempts
                    .get(&id)
                    .is_some_and(|attempt| attempt.candidate.is_some())
                {
                    binding.phase = SavePhase::Uncertain;
                } else {
                    self.attempts.remove(&id);
                    binding.attempt = None;
                    binding.phase = SavePhase::ReopenRequired;
                }
            } else {
                binding.phase = SavePhase::ReopenRequired;
            }
        }
    }
    pub(crate) fn invalidate_all(&mut self) {
        let handles: Vec<_> = self
            .bindings
            .values()
            .map(|binding| binding.token.handle)
            .collect();
        for handle in handles {
            self.invalidate_session(handle);
        }
    }
    #[cfg(feature = "local-write")]
    pub(crate) fn session_is_clean(&self, token: SessionToken) -> bool {
        self.bindings
            .values()
            .filter(|binding| binding.token == token)
            .all(|binding| {
                binding.phase == SavePhase::Clean && binding.revision == binding.saved_revision
            })
    }
    /// Session-level UI flags do not require a platform writer handle. A
    /// retained uncertain/reopen binding remains visible after authority loss.
    pub(crate) fn session_write_flags(&self, token: SessionToken) -> (bool, bool) {
        let mut uncertain = false;
        let mut needs_recovery = false;
        for binding in self
            .bindings
            .values()
            .filter(|binding| binding.token == token)
        {
            uncertain |= binding.phase == SavePhase::Uncertain;
            needs_recovery |= matches!(
                binding.phase,
                SavePhase::Conflict
                    | SavePhase::RecoveryRequired
                    | SavePhase::Uncertain
                    | SavePhase::ReopenRequired
            );
        }
        (uncertain, needs_recovery)
    }
    fn status(&self, id: u64) -> Result<SaveStatus, CoreError> {
        let binding = self.bindings.get(&id).ok_or(CoreError::InvalidHandle)?;
        Ok(SaveStatus {
            binding: id,
            authority: binding.authority,
            phase: binding.phase,
            revision: binding.revision,
            saved_revision: binding.saved_revision,
            attempt: binding.attempt,
        })
    }
}
fn session(state: &HostState, token: SessionToken) -> Result<&crate::Session, CoreError> {
    let session = state
        .sessions
        .get(&token.handle)
        .ok_or(CoreError::InvalidHandle)?;
    if session.epoch != token.epoch {
        return Err(CoreError::StaleEpoch);
    }
    if session.document.is_none() {
        return Err(CoreError::Locked);
    }
    Ok(session)
}
pub(crate) fn source_epoch(
    state: &HostState,
    token: SessionToken,
) -> Result<Option<(u64, u64)>, CoreError> {
    let current = session(state, token)?;
    current
        .source
        .map(|id| {
            let source = state.sources.get(&id).ok_or(CoreError::StaleEpoch)?;
            if source.pending.is_some() {
                return Err(CoreError::Conflict);
            }
            Ok((id, source.epoch))
        })
        .transpose()
}
fn other_dirty_source_model(state: &HostState, token: SessionToken) -> Result<bool, CoreError> {
    let source = session(state, token)?.source;
    Ok(source.is_some_and(|id| {
        state.sessions.iter().any(|(&handle, session)| {
            handle != token.handle
                && session.source == Some(id)
                && session.document.is_some()
                && session.revision != session.saved_revision
        })
    }))
}
fn binding(state: &HostState, id: u64, token: SessionToken) -> Result<&Binding, CoreError> {
    let current = session(state, token)?;
    let binding = state
        .saves
        .bindings
        .get(&id)
        .ok_or(CoreError::InvalidHandle)?;
    if !binding.live
        || binding.token != token
        || binding.revision != current.revision
        || binding.source_epoch != source_epoch(state, token)?
    {
        return Err(CoreError::StaleEpoch);
    }
    Ok(binding)
}
#[cfg(feature = "local-write")]
pub(crate) fn credential_configuration_attempt(
    state: &HostState,
    ticket: SaveTicket,
) -> Result<(), CoreError> {
    attempt(state, ticket)?;
    if binding(state, ticket.binding, ticket.token)?.phase != SavePhase::Encoding {
        return Err(CoreError::Conflict);
    }
    Ok(())
}
fn attempt(state: &HostState, ticket: SaveTicket) -> Result<Attempt, CoreError> {
    let binding = binding(state, ticket.binding, ticket.token)?;
    if ticket.generation != state.generation
        || ticket.authority != binding.authority
        || ticket.source_epoch != binding.source_epoch
        || ticket.revision != binding.revision
        || binding.attempt != Some(ticket.attempt)
    {
        return Err(CoreError::StaleEpoch);
    }
    state
        .saves
        .attempts
        .get(&ticket.attempt)
        .copied()
        .ok_or(CoreError::StaleEpoch)
}
fn publish_source_snapshot(
    state: &mut HostState,
    source_id: Option<u64>,
    keep: Option<SessionToken>,
    snapshot: EncryptedSnapshot,
) -> Result<Option<(u64, u64)>, CoreError> {
    let Some(id) = source_id else {
        return Ok(None);
    };
    if !state.sources.contains_key(&id) {
        return Ok(None);
    }
    let source = state.sources.get(&id).ok_or(CoreError::StaleEpoch)?;
    let total = state.source_bytes - source.bytes + snapshot.bytes.len();
    if total > crate::MAX_SOURCE_SNAPSHOT_BYTES {
        return Err(CoreError::ResourceLimit);
    }
    let epoch = source
        .epoch
        .checked_add(1)
        .ok_or(CoreError::ResourceLimit)?;
    let bytes = snapshot.bytes.len();
    source
        .provider
        .replace(snapshot)
        .map_err(|error| match error {
            StorageError::ResourceLimit => CoreError::ResourceLimit,
            _ => CoreError::Internal,
        })?;
    let source = state.sources.get_mut(&id).ok_or(CoreError::StaleEpoch)?;
    source.bytes = bytes;
    source.has_snapshot = true;
    source.pending = None;
    source.epoch = epoch;
    state.source_bytes = total;
    let others: Vec<_> = state
        .sessions
        .iter()
        .filter(|(handle, session)| {
            keep.is_none_or(|token| **handle != token.handle) && session.source == Some(id)
        })
        .map(|(&handle, _)| handle)
        .collect();
    for handle in others {
        state.saves.invalidate_session(handle);
        state.sessions.remove(&handle);
    }
    Ok(Some((id, epoch)))
}
fn invalidate_source_cache(state: &mut HostState, source_id: Option<u64>) {
    let Some(id) = source_id else {
        return;
    };
    if let Some(source) = state.sources.get_mut(&id) {
        if source.provider.clear().is_err() {
            state.closed = true;
        }
        source.has_snapshot = false;
        source.pending = None;
        if let Some(epoch) = source.epoch.checked_add(1) {
            source.epoch = epoch;
        } else {
            state.closed = true;
        }
        state.source_bytes -= source.bytes;
        source.bytes = 0;
    }
    let handles: Vec<_> = state
        .sessions
        .iter()
        .filter(|(_, session)| session.source == Some(id))
        .map(|(&handle, _)| handle)
        .collect();
    for handle in handles {
        state.saves.invalidate_session(handle);
        state.sessions.remove(&handle);
    }
}
struct EncoderPermit<'a>(&'a CoreHost);
impl Drop for EncoderPermit<'_> {
    fn drop(&mut self) {
        let mut state = self
            .0
            .state
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner());
        state.encoders_in_flight -= 1;
    }
}
mod binding;
pub mod editing_authorization;
pub(crate) mod plan_budget;
mod recovery;
mod workflow;
use recovery::RecoveryTarget;
pub use recovery::{
    MAX_RECOVERY_CIPHERTEXT, RecoveryBlob, RecoveryDisposition, RecoveryDraft, RecoveryId,
    RecoveryPublication, RecoveryRead, RecoveryStore,
};

#[cfg(test)]
mod tests;

#[cfg(feature = "local-write")]
mod structural_history;
#[cfg(feature = "local-write")]
use structural_history::{HistoryAdmission, HistoryCandidate};
#[cfg(feature = "local-write")]
pub use structural_history::{StructuralDirection, StructuralHistoryState};
