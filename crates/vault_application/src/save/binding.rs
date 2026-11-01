use super::*;

fn saved_location_check(
    state: &HostState,
    token: SessionToken,
    id: u64,
    authority: u64,
    revision: u64,
) -> Result<(), CoreError> {
    let current = binding(state, id, token)?;
    if authority == 0 || current.authority != authority {
        return Err(CoreError::StaleEpoch);
    }
    if current.phase != SavePhase::Clean
        || current.attempt.is_some()
        || current.revision != revision
        || current.saved_revision != revision
    {
        return Err(CoreError::Conflict);
    }
    Ok(())
}

impl CoreHost {
    /// Exact authority for optional post-save platform location metadata.
    /// This is a pure state check: no new writer, attempt or grant is created.
    pub fn check_saved_location(
        &self,
        token: SessionToken,
        id: u64,
        authority: u64,
        revision: u64,
    ) -> Result<(), CoreError> {
        let state = self.state()?;
        saved_location_check(&state, token, id, authority, revision)
    }
    /// Hold the same lifecycle mutex from validation through one sealed namespace
    /// action. No IO/hash/KDF, callback registration, waiting or Core reentry may
    /// run inside action. Lock order remains Core -> platform grant -> namespace.
    pub fn publish_saved_location<T>(
        &self,
        token: SessionToken,
        id: u64,
        authority: u64,
        revision: u64,
        action: impl FnOnce() -> T,
    ) -> Result<T, CoreError> {
        let state = self.state()?;
        saved_location_check(&state, token, id, authority, revision)?;
        let result = action();
        drop(state);
        Ok(result)
    }

    /// Publication fence for a normal save's preliminary encrypted backup.
    /// Only a sealed namespace syscall may run here: no IO/hash/KDF, platform
    /// scope acquisition, or Core reentry. Lock order: Core -> port -> Native.
    /// This reserves no attempt and grants no new write qualification.
    pub fn save_scope_publication<T>(
        &self,
        token: SessionToken,
        id: u64,
        authority: u64,
        revision: u64,
        action: impl FnOnce() -> T,
    ) -> Result<T, CoreError> {
        let state = self.state()?;
        let current = binding(&state, id, token)?;
        if current.authority != authority || current.revision != revision {
            return Err(CoreError::StaleEpoch);
        }
        if !matches!(current.phase, SavePhase::Clean | SavePhase::Dirty)
            || current.attempt.is_some()
        {
            return Err(CoreError::Conflict);
        }
        let result = action();
        drop(state);
        Ok(result)
    }

    #[cfg(feature = "local-write")]
    pub fn save_attach_formal(
        &self,
        token: SessionToken,
        observed: &EncryptedSnapshot,
    ) -> Result<u64, CoreError> {
        if !self.query_document(token, |model, _| Ok(model.supports_recovery_save()))? {
            return Err(CoreError::UnsupportedFormat);
        }
        self.save_attach(token, observed)
    }

    /// Native must have separately obtained the write grant and observed this
    /// ciphertext/version via its scoped provider. The ID is not OS authority.
    pub fn save_attach(
        &self,
        token: SessionToken,
        observed: &EncryptedSnapshot,
    ) -> Result<u64, CoreError> {
        if observed.bytes.len() > MAX_SNAPSHOT_BYTES {
            return Err(CoreError::ResourceLimit);
        }
        let identity = EncryptedIdentity::of(&observed.bytes);
        let mut state = self.state()?;
        if other_dirty_source_model(&state, token)? {
            return Err(CoreError::Conflict);
        }
        let current = session(&state, token)?;
        if current.encrypted_identity != identity {
            return Err(CoreError::Conflict);
        }
        if state.saves.bindings.values().any(|binding| {
            binding.token.handle == token.handle
                || current
                    .source
                    .is_some_and(|source| binding.source_epoch.is_some_and(|(id, _)| id == source))
        }) {
            return Err(CoreError::Conflict);
        }
        if state.saves.bindings.len() >= 64 {
            return Err(CoreError::ResourceLimit);
        }
        let revision = current.revision;
        let saved_revision = current.saved_revision;
        let source_epoch = source_epoch(&state, token)?;
        let phase = if revision == saved_revision {
            SavePhase::Clean
        } else {
            SavePhase::Dirty
        };
        let id = allocate_handle()?;
        let authority = allocate_handle()?;
        state.saves.bindings.insert(
            id,
            Binding {
                token,
                authority,
                live: true,
                source_epoch,
                base: identity,
                version: observed.version,
                revision,
                saved_revision,
                phase,
                recovery: None,
                attempt: None,
                #[cfg(feature = "local-write")]
                history: Default::default(),
            },
        );
        state.changed()?;
        Ok(id)
    }
    /// Reserve a clean binding exclusively while authentication and IO execute
    /// outside Core's mutex. Encoding is the existing exclusive preparation
    /// phase; no normal save attempt/candidate or model edit is accepted here.
    pub fn backup_restore_ticket(
        &self,
        token: SessionToken,
        id: u64,
    ) -> Result<BackupRestoreTicket, CoreError> {
        self.backup_restore_ticket_observed(token, id, None)
    }
    pub fn backup_restore_ticket_at_revision(
        &self,
        token: SessionToken,
        id: u64,
        revision: u64,
    ) -> Result<BackupRestoreTicket, CoreError> {
        self.backup_restore_ticket_observed(token, id, Some(revision))
    }
    fn backup_restore_ticket_observed(
        &self,
        token: SessionToken,
        id: u64,
        expected: Option<u64>,
    ) -> Result<BackupRestoreTicket, CoreError> {
        let mut state = self.state()?;
        let b = binding(&state, id, token)?;
        if expected.is_some_and(|revision| revision != b.revision)
            || b.phase != SavePhase::Clean
            || b.revision != b.saved_revision
            || b.attempt.is_some()
            || other_dirty_source_model(&state, token)?
        {
            return Err(CoreError::Conflict);
        }
        let ticket = BackupRestoreTicket {
            binding: id,
            token,
            generation: state.generation,
            authority: b.authority,
            source_epoch: b.source_epoch,
            revision: b.revision,
            attempt: allocate_handle()?,
        };
        let b = state
            .saves
            .bindings
            .get_mut(&id)
            .ok_or(CoreError::InvalidHandle)?;
        b.phase = SavePhase::Encoding;
        b.attempt = Some(ticket.attempt);
        state.changed()?;
        Ok(ticket)
    }
    /// Only one synchronous sealed namespace syscall; no IO/hash/fsync/Core or
    /// registry reentry. Lock order is Core state, then Native publication fence.
    pub fn backup_restore_publication<T>(
        &self,
        ticket: BackupRestoreTicket,
        action: impl FnOnce() -> T,
    ) -> Result<T, CoreError> {
        let state = self.state()?;
        restore_binding(&state, ticket)?;
        let result = action();
        drop(state);
        Ok(result)
    }
    /// Native has durably archived the exact envelope whose encrypted candidate
    /// equals the current saved base. Keep the reservation while clearing only
    /// that matching recovery marker; a failed original replacement can then be
    /// retried or edited without expecting an active envelope that was retired.
    pub fn backup_restore_recovery_retired(
        &self,
        ticket: BackupRestoreTicket,
        source: RecoveryId,
        candidate: EncryptedIdentity,
    ) -> Result<(), CoreError> {
        let mut state = self.state()?;
        let b = restore_binding(&state, ticket)?;
        if candidate != b.base
            || b.recovery
                .is_some_and(|record| record != (source, candidate))
        {
            return Err(CoreError::Conflict);
        }
        state
            .saves
            .bindings
            .get_mut(&ticket.binding)
            .ok_or(CoreError::InvalidHandle)?
            .recovery = None;
        state.changed()
    }
    /// Release an unpublished operation, or atomically close the old host view
    /// after successful/uncertain replacement. A retired ticket NEVER closes a
    /// later session, even when that older worker has already published bytes.
    pub fn backup_restore_finish(
        &self,
        ticket: BackupRestoreTicket,
        close: bool,
    ) -> Result<(), CoreError> {
        let mut state = self.state()?;
        restore_binding(&state, ticket)?;
        if close {
            state.generation = state
                .generation
                .checked_add(1)
                .ok_or(CoreError::ResourceLimit)?;
            state.saves.invalidate_all();
            state.sessions.clear();
            state.sources.clear();
            state.source_bytes = 0;
        } else {
            let b = state
                .saves
                .bindings
                .get_mut(&ticket.binding)
                .ok_or(CoreError::InvalidHandle)?;
            b.attempt = None;
            b.phase = SavePhase::Clean;
        }
        state.changed()
    }

    /// Idempotent acknowledgement of an already read-back verified commit.
    /// No write/backup/attempt/history transition. True Uncertain/Dirty states
    /// require their existing recovery/save lifecycle and cannot use this path.
    #[cfg(feature = "local-write")]
    pub fn save_confirm_clean(
        &self,
        token: SessionToken,
        id: u64,
        authority: u64,
        expected_revision: u64,
        observed: &EncryptedSnapshot,
    ) -> Result<SaveStatus, CoreError> {
        if observed.bytes.len() > MAX_SNAPSHOT_BYTES {
            return Err(CoreError::ResourceLimit);
        }
        let actual = EncryptedIdentity::of(&observed.bytes);
        let state = self.state()?;
        let b = binding(&state, id, token)?;
        if b.authority != authority {
            return Err(CoreError::StaleEpoch);
        }
        if b.phase != SavePhase::Clean
            || b.revision != expected_revision
            || b.saved_revision != expected_revision
            || b.base != actual
            || b.attempt.is_some()
        {
            return Err(CoreError::Conflict);
        }
        let status = state.saves.status(id)?;
        if b.history.state(status).pending {
            return Err(CoreError::Conflict);
        }
        Ok(status)
    }

    pub fn save_check_base(&self, id: u64, observed: &EncryptedSnapshot) -> Result<(), CoreError> {
        if observed.bytes.len() > MAX_SNAPSHOT_BYTES {
            return Err(CoreError::ResourceLimit);
        }
        let identity = EncryptedIdentity::of(&observed.bytes);
        let state = self.state()?;
        if state
            .saves
            .bindings
            .get(&id)
            .ok_or(CoreError::InvalidHandle)?
            .base
            != identity
        {
            return Err(CoreError::Conflict);
        }
        Ok(())
    }
    pub fn save_status(&self, id: u64) -> Result<SaveStatus, CoreError> {
        self.state()?.saves.status(id)
    }
    pub fn save_revoke(&self, id: u64) -> Result<(), CoreError> {
        let mut state = self.state()?;
        let handle = state
            .saves
            .bindings
            .get(&id)
            .ok_or(CoreError::InvalidHandle)?
            .token
            .handle;
        state.saves.invalidate_session(handle);
        state.changed()
    }
    /// A delayed observer for an old grant must not revoke a newer authority.
    pub fn save_revoke_authority(&self, id: u64, authority: u64) -> Result<(), CoreError> {
        let mut state = self.state()?;
        let binding = state
            .saves
            .bindings
            .get(&id)
            .ok_or(CoreError::InvalidHandle)?;
        if binding.authority != authority {
            return Err(CoreError::StaleEpoch);
        }
        let handle = binding.token.handle;
        state.saves.invalidate_session(handle);
        state.changed()
    }

    /// Explicit fresh Native grant for the same still-unlocked dirty model.
    /// Reauthorization must never promote unsaved revisions to saved.
    pub fn save_reauthorize(
        &self,
        id: u64,
        token: SessionToken,
        observed: &EncryptedSnapshot,
    ) -> Result<(), CoreError> {
        self.reauthorize_inner(id, token, observed, None)
            .map(|_| ())
    }
    pub fn reauthorize_editing_authorization(
        &self,
        w: crate::editing_authorization::EditingAuthorizationWitness,
        id: u64,
        token: SessionToken,
        observed: &EncryptedSnapshot,
    ) -> Result<crate::editing_authorization::EditingReconciliation, CoreError> {
        let (w, status) = self.reauthorize_inner(id, token, observed, Some(w))?;
        Ok(crate::editing_authorization::EditingReconciliation {
            witness: w.ok_or(CoreError::Internal)?,
            status,
        })
    }
    fn reauthorize_inner(
        &self,
        id: u64,
        token: SessionToken,
        observed: &EncryptedSnapshot,
        witness: Option<crate::editing_authorization::EditingAuthorizationWitness>,
    ) -> Result<
        (
            Option<crate::editing_authorization::EditingAuthorizationWitness>,
            SaveStatus,
        ),
        CoreError,
    > {
        if observed.bytes.len() > MAX_SNAPSHOT_BYTES {
            return Err(CoreError::ResourceLimit);
        }
        let identity = EncryptedIdentity::of(&observed.bytes);
        let mut state = self.state()?;
        if let Some(w) = witness {
            crate::editing_authorization::check(&state, &w)?;
            if w.token != token || w.binding.is_none_or(|(binding, _)| binding != id) {
                return Err(CoreError::InvalidHandle);
            }
        }
        if other_dirty_source_model(&state, token)? {
            return Err(CoreError::Conflict);
        }
        let current = session(&state, token)?;
        let revision = current.revision;
        let saved_revision = current.saved_revision;
        let source_epoch = source_epoch(&state, token)?;
        if current.encrypted_identity != identity {
            return Err(CoreError::Conflict);
        }
        let binding = state
            .saves
            .bindings
            .get_mut(&id)
            .ok_or(CoreError::InvalidHandle)?;
        if binding.live
            || binding.token != token
            || binding.attempt.is_some()
            || binding.base != identity
        {
            return Err(CoreError::Conflict);
        }
        binding.authority = allocate_handle()?;
        #[cfg(feature = "local-write")]
        binding.history.clear();
        binding.source_epoch = source_epoch;
        binding.live = true;
        binding.version = observed.version;
        binding.revision = revision;
        binding.saved_revision = saved_revision;
        binding.phase = if revision == saved_revision {
            SavePhase::Clean
        } else {
            SavePhase::Dirty
        };
        state.changed()?;
        let status = state.saves.status(id)?;
        let witness = match witness {
            Some(mut w) => {
                w.binding = Some((id, status.authority));
                crate::editing_authorization::check(&state, &w)?;
                Some(w)
            }
            None => None,
        };
        Ok((witness, status))
    }

    pub fn save_reattach(
        &self,
        id: u64,
        token: SessionToken,
        observed: &EncryptedSnapshot,
    ) -> Result<(), CoreError> {
        if observed.bytes.len() > MAX_SNAPSHOT_BYTES {
            return Err(CoreError::ResourceLimit);
        }
        let identity = EncryptedIdentity::of(&observed.bytes);
        let mut state = self.state()?;
        if other_dirty_source_model(&state, token)? {
            return Err(CoreError::Conflict);
        }
        let current = session(&state, token)?;
        let revision = current.revision;
        let source_epoch = source_epoch(&state, token)?;
        if current.encrypted_identity != identity {
            return Err(CoreError::Conflict);
        }
        if state.saves.bindings.iter().any(|(&other, binding)| {
            other != id
                && (binding.token.handle == token.handle
                    || source_epoch.is_some_and(|(source, _)| {
                        binding.source_epoch.is_some_and(|(id, _)| id == source)
                    }))
        }) {
            return Err(CoreError::Conflict);
        }
        let binding = state
            .saves
            .bindings
            .get_mut(&id)
            .ok_or(CoreError::InvalidHandle)?;
        if binding.live
            || binding.token == token
            || revision != 0
            || binding.attempt.is_some()
            || binding.base != identity
        {
            return Err(CoreError::Conflict);
        }
        binding.token = token;
        binding.authority = allocate_handle()?;
        binding.source_epoch = source_epoch;
        binding.live = true;
        binding.version = observed.version;
        binding.revision = revision;
        binding.saved_revision = revision;
        binding.phase = SavePhase::Clean;
        state.changed()
    }
    /// Forget a revoked transport context. Disk journal/draft recovery remains
    /// mandatory; this does not assert that an in-flight disk commit rolled back.
    #[cfg(feature = "local-write")]
    pub fn save_abandon(&self, id: u64) -> Result<(), CoreError> {
        let mut state = self.state()?;
        let binding = state
            .saves
            .bindings
            .get(&id)
            .ok_or(CoreError::InvalidHandle)?;
        if binding.live {
            return Err(CoreError::Conflict);
        }
        if let Some(attempt) = binding.attempt {
            state.saves.attempts.remove(&attempt);
        }
        state.saves.bindings.remove(&id);
        state.changed()
    }
    pub fn save_detach(&self, id: u64) -> Result<(), CoreError> {
        let mut state = self.state()?;
        if state
            .saves
            .bindings
            .get(&id)
            .ok_or(CoreError::InvalidHandle)?
            .attempt
            .is_some()
        {
            return Err(CoreError::Conflict);
        }
        state.saves.bindings.remove(&id);
        state.changed()
    }
}

fn restore_binding(state: &HostState, ticket: BackupRestoreTicket) -> Result<&Binding, CoreError> {
    let b = binding(state, ticket.binding, ticket.token)?;
    if ticket.generation != state.generation
        || ticket.authority != b.authority
        || ticket.source_epoch != b.source_epoch
        || ticket.revision != b.revision
        || b.phase != SavePhase::Encoding
        || b.revision != b.saved_revision
        || b.attempt != Some(ticket.attempt)
        || other_dirty_source_model(state, ticket.token)?
    {
        return Err(CoreError::StaleEpoch);
    }
    Ok(b)
}
