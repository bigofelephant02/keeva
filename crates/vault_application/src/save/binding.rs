use super::*;

impl CoreHost {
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
            },
        );
        state.changed()?;
        Ok(id)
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
        state.changed()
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
