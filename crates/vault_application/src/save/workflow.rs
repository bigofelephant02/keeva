use super::*;
pub(super) struct EncodedCandidate {
    pub(super) encrypted: Vec<u8>,
    pub(super) replacement: Option<Box<dyn crate::VaultDocument>>,
    #[cfg(feature = "local-write")]
    pub(super) history: HistoryCandidate,
}
struct PreparedCandidate {
    plan: SavePlan,
    identity: EncryptedIdentity,
    replacement: Option<Box<dyn crate::VaultDocument>>,
    #[cfg(feature = "local-write")]
    history: HistoryCandidate,
}
impl EncodedCandidate {
    pub(super) fn plain(encrypted: Vec<u8>) -> Self {
        Self {
            encrypted,
            replacement: None,
            #[cfg(feature = "local-write")]
            history: HistoryCandidate::Preserve,
        }
    }
}

impl CoreHost {
    pub fn edit_title(
        &self,
        token: SessionToken,
        id: u64,
        entry: &str,
        title: &str,
    ) -> Result<(), CoreError> {
        if entry.len() > 256 || title.len() > 4096 {
            return Err(CoreError::ResourceLimit);
        }
        {
            let state = self.state()?;
            if !matches!(
                binding(&state, id, token)?.phase,
                SavePhase::Clean | SavePhase::Dirty
            ) {
                return Err(CoreError::Conflict);
            }
        }
        let document = self.document(token)?;
        let mut model = document.lock().map_err(|_| CoreError::Internal)?;
        let mut state = self.state()?;
        if !matches!(
            binding(&state, id, token)?.phase,
            SavePhase::Clean | SavePhase::Dirty
        ) {
            return Err(CoreError::Conflict);
        }
        Self::check_document(&state, token, &document)?;
        if binding(&state, id, token)?.recovery.is_some() {
            return Err(CoreError::Conflict);
        }
        let revision = session(&state, token)?
            .revision
            .checked_add(1)
            .ok_or(CoreError::ResourceLimit)?;
        model.edit_title(entry, title)?;
        state
            .sessions
            .get_mut(&token.handle)
            .ok_or(CoreError::InvalidHandle)?
            .revision = revision;
        let binding = state
            .saves
            .bindings
            .get_mut(&id)
            .ok_or(CoreError::InvalidHandle)?;
        binding.revision = revision;
        #[cfg(feature = "local-write")]
        binding.history.clear();
        binding.phase = SavePhase::Dirty;
        state.changed()
    }
    /// Encode off the host mutex; credentials are borrowed only for this call.
    pub fn save_prepare(
        &self,
        token: SessionToken,
        id: u64,
        credentials: UnlockCredentials<'_>,
    ) -> Result<SavePlan, CoreError> {
        self.prepare_using(token, id, false, None, |model| {
            let state = self.state()?;
            if binding(&state, id, token)?.recovery.is_some() {
                return Err(CoreError::Conflict);
            }
            drop(state);
            model.encode(credentials).map(EncodedCandidate::plain)
        })
    }
    /// Formal session-key encoder: no caller credentials retained by the ledger.
    #[cfg(feature = "local-write")]
    pub fn save_prepare_session(
        &self,
        token: SessionToken,
        id: u64,
    ) -> Result<SavePlan, CoreError> {
        self.prepare_using(token, id, false, None, |model| {
            let state = self.state()?;
            if binding(&state, id, token)?.recovery.is_some() {
                return Err(CoreError::Conflict);
            }
            drop(state);
            model.encode_session().map(EncodedCandidate::plain)
        })
    }
    /// Atomically accept an edit only together with a validated encrypted
    /// candidate. Original model/revision survive every staging failure.
    #[cfg(feature = "local-write")]
    pub fn edit_prepare(
        &self,
        token: SessionToken,
        id: u64,
        entry: &str,
        fields: &[vault_domain::FieldEdit],
    ) -> Result<SavePlan, CoreError> {
        self.edit_prepare_in_group(token, id, entry, fields, None)
    }
    /// Field edits and an optional destination group are staged into one
    /// replacement model, encoded and committed by the same save plan.
    #[cfg(feature = "local-write")]
    pub fn edit_prepare_in_group(
        &self,
        token: SessionToken,
        id: u64,
        entry: &str,
        fields: &[vault_domain::FieldEdit],
        group: Option<&str>,
    ) -> Result<SavePlan, CoreError> {
        self.edit_prepare_with_tags(token, id, entry, fields, group, None)
    }
    /// Field edits, optional group move and optional tags form one staged
    /// replacement. Empty fields are accepted only when tags are supplied.
    #[cfg(feature = "local-write")]
    pub fn edit_prepare_with_tags(
        &self,
        token: SessionToken,
        id: u64,
        entry: &str,
        fields: &[vault_domain::FieldEdit],
        group: Option<&str>,
        tags: Option<&[String]>,
    ) -> Result<SavePlan, CoreError> {
        if entry.len() > 256
            || (fields.is_empty() && tags.is_none())
            || fields.len() > 256
            || group.is_some_and(|value| value.is_empty() || value.len() > 256)
        {
            return Err(CoreError::InvalidArgument);
        }
        self.prepare_using(token, id, true, None, |model| {
            let staged = model.stage_edit_with_tags(entry, fields, group, tags)?;
            Ok(EncodedCandidate {
                encrypted: staged.encrypted,
                replacement: Some(staged.document),
                history: HistoryCandidate::Barrier,
            })
        })
    }
    /// Accept the edit only after the trusted recovery port durably persists and
    /// checks the candidate. Lock/revoke/shutdown never wait for this bulk IO.
    #[cfg(feature = "local-write")]
    pub fn edit_prepare_recoverable(
        &self,
        token: SessionToken,
        id: u64,
        entry: &str,
        fields: &[vault_domain::FieldEdit],
        source: RecoveryId,
        store: &dyn RecoveryStore,
    ) -> Result<SavePlan, CoreError> {
        self.edit_prepare_recoverable_in_group(token, id, entry, fields, None, source, store)
    }
    #[cfg(feature = "local-write")]
    #[allow(clippy::too_many_arguments)]
    pub fn edit_prepare_recoverable_in_group(
        &self,
        token: SessionToken,
        id: u64,
        entry: &str,
        fields: &[vault_domain::FieldEdit],
        group: Option<&str>,
        source: RecoveryId,
        store: &dyn RecoveryStore,
    ) -> Result<SavePlan, CoreError> {
        self.edit_prepare_recoverable_with_tags(
            token, id, entry, fields, group, None, source, store,
        )
    }
    #[cfg(feature = "local-write")]
    #[allow(clippy::too_many_arguments)]
    pub fn edit_prepare_recoverable_with_tags(
        &self,
        token: SessionToken,
        id: u64,
        entry: &str,
        fields: &[vault_domain::FieldEdit],
        group: Option<&str>,
        tags: Option<&[String]>,
        source: RecoveryId,
        store: &dyn RecoveryStore,
    ) -> Result<SavePlan, CoreError> {
        if entry.len() > 256
            || (fields.is_empty() && tags.is_none())
            || fields.len() > 256
            || group.is_some_and(|value| value.is_empty() || value.len() > 256)
        {
            return Err(CoreError::InvalidArgument);
        }
        self.prepare_using(
            token,
            id,
            true,
            Some(RecoveryTarget { id: source, store }),
            |model| {
                let staged = model.stage_edit_with_tags(entry, fields, group, tags)?;
                Ok(EncodedCandidate {
                    encrypted: staged.encrypted,
                    replacement: Some(staged.document),
                    history: HistoryCandidate::Barrier,
                })
            },
        )
    }
    #[cfg(feature = "local-write")]
    #[allow(clippy::too_many_arguments)]
    pub fn edit_prepare_recoverable_with_removals(
        &self,
        token: SessionToken,
        id: u64,
        entry: &str,
        fields: &[vault_domain::FieldEdit],
        group: Option<&str>,
        tags: Option<&[String]>,
        removals: &[&str],
        source: RecoveryId,
        store: &dyn RecoveryStore,
    ) -> Result<SavePlan, CoreError> {
        if entry.len() > 256
            || (fields.is_empty() && tags.is_none() && removals.is_empty())
            || fields.len() > 256
            || group.is_some_and(|value| value.is_empty() || value.len() > 256)
        {
            return Err(CoreError::InvalidArgument);
        }
        self.prepare_using(
            token,
            id,
            true,
            Some(RecoveryTarget { id: source, store }),
            |model| {
                let staged = model
                    .stage_edit_with_tags_and_removals(entry, fields, group, tags, removals)?;
                Ok(EncodedCandidate {
                    encrypted: staged.encrypted,
                    replacement: Some(staged.document),
                    history: HistoryCandidate::Barrier,
                })
            },
        )
    }
    #[cfg(feature = "local-write")]
    pub fn edit_prepare_recoverable_with_attachments(
        &self,
        token: SessionToken,
        id: u64,
        revision: u64,
        edit: vault_domain::EntryEdit<'_>,
        source: RecoveryId,
        store: &dyn RecoveryStore,
    ) -> Result<SavePlan, CoreError> {
        if edit.id.is_empty()
            || edit.id.len() > 256
            || edit.fields.len() > 256
            || edit
                .group
                .is_some_and(|group| group.is_empty() || group.len() > 256)
            || (edit.fields.is_empty()
                && edit.group.is_none()
                && edit.tags.is_none()
                && edit.remove_attachments.is_empty()
                && edit.add_attachments.is_empty())
        {
            return Err(CoreError::InvalidArgument);
        }
        self.prepare_using_revision(
            token,
            id,
            true,
            Some(RecoveryTarget { id: source, store }),
            Some(revision),
            |model| {
                let staged = model.stage_entry_edit(edit)?;
                Ok(EncodedCandidate {
                    encrypted: staged.encrypted,
                    replacement: Some(staged.document),
                    history: HistoryCandidate::Barrier,
                })
            },
        )
    }
    /// New credentials become the session encoding key only together with a
    /// verified, durable encrypted draft. Recovery authenticates that draft
    /// directly with the latest credentials, without needing the former key.
    #[cfg(feature = "local-write")]
    pub fn change_credentials_recoverable(
        &self,
        token: SessionToken,
        id: u64,
        credentials: UnlockCredentials<'_>,
        revision: u64,
        source: RecoveryId,
        store: &dyn RecoveryStore,
    ) -> Result<SavePlan, CoreError> {
        self.prepare_using_revision_inner(
            token,
            id,
            true,
            Some(RecoveryTarget { id: source, store }),
            Some(revision),
            None,
            true,
            |model| {
                let staged = model.stage_credentials(credentials)?;
                Ok(EncodedCandidate {
                    encrypted: staged.encrypted,
                    replacement: Some(staged.document),
                    history: HistoryCandidate::Barrier,
                })
            },
        )
    }
    /// Structure changes use the same durable acceptance/lifecycle transaction.
    #[cfg(feature = "local-write")]
    pub fn mutate_recoverable(
        &self,
        token: SessionToken,
        id: u64,
        mutation: vault_domain::VaultMutation<'_>,
        source: RecoveryId,
        store: &dyn RecoveryStore,
    ) -> Result<SavePlan, CoreError> {
        let expected = match &mutation {
            vault_domain::VaultMutation::EditMetadata { revision, .. }
            | vault_domain::VaultMutation::RestoreHistory { revision, .. }
            | vault_domain::VaultMutation::DeleteHistory { revision, .. }
            | vault_domain::VaultMutation::RemoveField { revision, .. }
            | vault_domain::VaultMutation::AddAttachment { revision, .. }
            | vault_domain::VaultMutation::RemoveAttachment { revision, .. } => Some(*revision),
            _ => None,
        };
        self.mutate_recoverable_expected(token, id, mutation, source, store, expected)
    }
    #[cfg(feature = "local-write")]
    #[allow(clippy::too_many_arguments)]
    pub fn mutate_recoverable_revision(
        &self,
        token: SessionToken,
        id: u64,
        mutation: vault_domain::VaultMutation<'_>,
        source: RecoveryId,
        store: &dyn RecoveryStore,
        expected_revision: u64,
    ) -> Result<SavePlan, CoreError> {
        self.mutate_recoverable_expected(
            token,
            id,
            mutation,
            source,
            store,
            Some(expected_revision),
        )
    }
    /// The new identity is returned only after the same candidate has passed
    /// revision/lifecycle admission and durable recovery acceptance.
    #[cfg(feature = "local-write")]
    #[allow(clippy::too_many_arguments)]
    pub fn create_entry_recoverable_revision(
        &self,
        token: SessionToken,
        id: u64,
        mutation: vault_domain::VaultMutation<'_>,
        source: RecoveryId,
        store: &dyn RecoveryStore,
        expected_revision: u64,
    ) -> Result<(SavePlan, String), CoreError> {
        if !matches!(&mutation, vault_domain::VaultMutation::CreateEntry { .. }) {
            return Err(CoreError::InvalidArgument);
        }
        let mut created = None;
        let plan = self.prepare_using_revision(
            token,
            id,
            true,
            Some(RecoveryTarget { id: source, store }),
            Some(expected_revision),
            |model| {
                let (staged, identity) = model.stage_create_entry(mutation)?;
                if identity.is_empty() || identity.len() > 256 {
                    return Err(CoreError::Internal);
                }
                created = Some(identity);
                Ok(EncodedCandidate {
                    encrypted: staged.encrypted,
                    replacement: Some(staged.document),
                    history: HistoryCandidate::Barrier,
                })
            },
        )?;
        Ok((plan, created.ok_or(CoreError::Internal)?))
    }

    #[cfg(feature = "local-write")]
    fn mutate_recoverable_expected(
        &self,
        token: SessionToken,
        id: u64,
        mutation: vault_domain::VaultMutation<'_>,
        source: RecoveryId,
        store: &dyn RecoveryStore,
        expected: Option<u64>,
    ) -> Result<SavePlan, CoreError> {
        use vault_domain::VaultMutation;
        match &mutation {
            VaultMutation::RestoreHistory {
                id,
                index,
                revision,
            }
            | VaultMutation::DeleteHistory {
                id,
                index,
                revision,
            } => {
                self.validate_history_mutation_target(
                    token,
                    id,
                    *index,
                    expected.unwrap_or(*revision),
                )?;
            }
            VaultMutation::AddAttachment { id, revision, .. }
            | VaultMutation::RemoveAttachment { id, revision, .. } => {
                self.validate_entry_content_target(token, id, expected.unwrap_or(*revision))?;
            }
            _ => (),
        }
        self.prepare_using_revision(
            token,
            id,
            true,
            Some(RecoveryTarget { id: source, store }),
            expected,
            |model| {
                let reservation = if HistoryCandidate::recordable(&mutation) {
                    Some(structural_history::OwnedReceipt::reserve()?)
                } else {
                    None
                };
                let staged = model.stage_mutation_recorded(mutation)?;
                Ok(EncodedCandidate {
                    encrypted: staged.edit.encrypted,
                    replacement: Some(staged.edit.document),
                    history: HistoryCandidate::forward(staged.receipt, reservation)?,
                })
            },
        )
    }
    pub(super) fn prepare_using(
        &self,
        token: SessionToken,
        id: u64,
        editing: bool,
        recovery: Option<RecoveryTarget<'_>>,
        encode: impl FnOnce(&dyn crate::VaultDocument) -> Result<EncodedCandidate, CoreError>,
    ) -> Result<SavePlan, CoreError> {
        self.prepare_using_revision(token, id, editing, recovery, None, encode)
    }
    pub(super) fn prepare_using_revision(
        &self,
        token: SessionToken,
        id: u64,
        editing: bool,
        recovery: Option<RecoveryTarget<'_>>,
        expected_revision: Option<u64>,
        encode: impl FnOnce(&dyn crate::VaultDocument) -> Result<EncodedCandidate, CoreError>,
    ) -> Result<SavePlan, CoreError> {
        #[cfg(feature = "local-write")]
        {
            self.prepare_using_revision_history(
                token,
                id,
                editing,
                recovery,
                expected_revision,
                None,
                encode,
            )
        }
        #[cfg(not(feature = "local-write"))]
        {
            self.prepare_using_revision_inner(
                token,
                id,
                editing,
                recovery,
                expected_revision,
                encode,
            )
        }
    }
    #[cfg(feature = "local-write")]
    #[allow(clippy::too_many_arguments)]
    pub(super) fn prepare_using_revision_history(
        &self,
        token: SessionToken,
        id: u64,
        editing: bool,
        recovery: Option<RecoveryTarget<'_>>,
        expected_revision: Option<u64>,
        history_admission: Option<HistoryAdmission>,
        encode: impl FnOnce(&dyn crate::VaultDocument) -> Result<EncodedCandidate, CoreError>,
    ) -> Result<SavePlan, CoreError> {
        self.prepare_using_revision_inner(
            token,
            id,
            editing,
            recovery,
            expected_revision,
            history_admission,
            false,
            encode,
        )
    }
    #[allow(clippy::too_many_arguments)]
    fn prepare_using_revision_inner(
        &self,
        token: SessionToken,
        id: u64,
        editing: bool,
        recovery: Option<RecoveryTarget<'_>>,
        expected_revision: Option<u64>,
        #[cfg(feature = "local-write")] history_admission: Option<HistoryAdmission>,
        #[cfg(feature = "local-write")] credential_change: bool,
        encode: impl FnOnce(&dyn crate::VaultDocument) -> Result<EncodedCandidate, CoreError>,
    ) -> Result<SavePlan, CoreError> {
        let document = self.document(token)?;
        let (ticket, expected, reservation, original_phase, next_revision) = {
            let mut state = self.state()?;
            Self::check_document(&state, token, &document)?;
            if session(&state, token)?.mutation_receipts.unconfirmed {
                return Err(CoreError::Conflict);
            }
            let current = binding(&state, id, token)?;
            if expected_revision.is_some_and(|revision| revision != current.revision) {
                return Err(CoreError::Conflict);
            }
            #[cfg(feature = "local-write")]
            {
                if editing && current.history.inverse_pending() {
                    return Err(CoreError::Conflict);
                }
                if let Some(admission) = history_admission {
                    if !current.status(id).is_clean_at(current.revision) {
                        return Err(CoreError::Conflict);
                    }
                    current.history.admit(admission)?;
                }
            }
            if current.phase != SavePhase::Dirty && !(editing && current.phase == SavePhase::Clean)
            {
                return Err(CoreError::Conflict);
            }
            if editing
                && current
                    .recovery
                    .is_some_and(|(id, _)| recovery.as_ref().is_none_or(|r| r.id != id))
            {
                return Err(CoreError::Conflict);
            }
            let original_phase = current.phase;
            let next_revision = if editing {
                Some(
                    current
                        .revision
                        .checked_add(1)
                        .ok_or(CoreError::ResourceLimit)?,
                )
            } else {
                None
            };
            if state.encoders_in_flight >= 4
                || state.saves.attempts.len() >= 64
                || state
                    .saves
                    .bindings
                    .values()
                    .filter(|b| {
                        matches!(
                            b.phase,
                            SavePhase::Encoding | SavePhase::Prepared | SavePhase::Saving
                        )
                    })
                    .count()
                    >= 4
            {
                return Err(CoreError::ResourceLimit);
            }
            // Reserve the maximum permitted output and plan metadata BEFORE
            // expensive encode work. No ticket/phase changes on quota refusal.
            let reservation = self
                .plan_budget
                .reserve(plan_budget::MAX_RESERVATION)
                .map_err(|_| CoreError::ResourceLimit)?;
            let ticket = SaveTicket {
                binding: id,
                attempt: allocate_handle()?,
                token,
                generation: state.generation,
                authority: current.authority,
                source_epoch: current.source_epoch,
                revision: current.revision,
            };
            let base = current.base;
            let version = current.version;
            state.saves.attempts.insert(
                ticket.attempt,
                Attempt {
                    ticket,
                    base,
                    candidate: None,
                },
            );
            let binding = state
                .saves
                .bindings
                .get_mut(&id)
                .ok_or(CoreError::InvalidHandle)?;
            binding.attempt = Some(ticket.attempt);
            binding.phase = SavePhase::Encoding;
            state.changed()?;
            state.encoders_in_flight += 1;
            (ticket, version, reservation, original_phase, next_revision)
        };
        let permit = EncoderPermit(self);
        #[cfg(feature = "local-write")]
        let credential_admission = if credential_change {
            let state = self.state()?;
            crate::quick_unlock::configuration::begin_credentials(&state, token)
        } else {
            Ok(None)
        };
        #[cfg(feature = "local-write")]
        let mut credential_effect = None;
        let encoded = document
            .lock()
            .map_err(|_| CoreError::Internal)
            .and_then(|model| {
                #[cfg(feature = "local-write")]
                if let Err(error) = &credential_admission {
                    return Err(*error);
                }
                encode(model.as_ref())
            })
            .and_then(|candidate| {
                let EncodedCandidate {
                    encrypted: bytes,
                    replacement,
                    #[cfg(feature = "local-write")]
                    history,
                } = candidate;
                #[cfg(feature = "local-write")]
                {
                    let state = self.state()?;
                    attempt(&state, ticket)?;
                    binding(&state, id, token)?.history.can_accept(&history)?;
                }
                // Owning wrapper fixes destruction order on every error path.
                let mut plan = SavePlan {
                    ticket,
                    expected,
                    encrypted: bytes,
                    _plan_bytes: reservation,
                };
                if plan.encrypted.len() > MAX_SNAPSHOT_BYTES
                    || plan.encrypted.capacity() > MAX_SNAPSHOT_BYTES
                {
                    return Err(CoreError::ResourceLimit);
                }
                let identity = EncryptedIdentity::of(plan.encrypted());
                let actual = plan
                    .encrypted
                    .capacity()
                    .checked_add(std::mem::size_of::<SavePlan>())
                    .ok_or(CoreError::ResourceLimit)?;
                plan._plan_bytes
                    .shrink_to(actual)
                    .map_err(|_| CoreError::Internal)?;
                if let Some(recovery) = &recovery {
                    let (base, previous) = {
                        let state = self.state()?;
                        let record = attempt(&state, ticket)?;
                        let binding = binding(&state, id, token)?;
                        (record.base, binding.recovery.map(|(_, identity)| identity))
                    };
                    let draft = RecoveryDraft {
                        source: recovery.id,
                        base,
                        previous,
                        revision: next_revision.ok_or(CoreError::Internal)?,
                        encrypted: plan.encrypted(),
                    };
                    #[cfg(feature = "local-write")]
                    if credential_change {
                        credential_effect = self.configuration_revoke_for_attempt(token, ticket)?;
                    }
                    recovery
                        .store
                        .persist(draft, &RecoveryPublication { host: self, ticket })
                        .map_err(|error| match error {
                            StorageError::Conflict => CoreError::Conflict,
                            StorageError::ResourceLimit => CoreError::ResourceLimit,
                            _ => CoreError::Internal,
                        })?;
                }
                Ok(PreparedCandidate {
                    plan,
                    identity,
                    replacement,
                    #[cfg(feature = "local-write")]
                    history,
                })
            });
        drop(permit);
        let mut state = self.state()?;
        let record = attempt(&state, ticket)?;
        let PreparedCandidate {
            mut plan,
            identity,
            replacement,
            #[cfg(feature = "local-write")]
            history,
        } = match encoded {
            Ok(value) if value.identity != record.base => value,
            outcome => {
                state.saves.attempts.remove(&ticket.attempt);
                let binding = state
                    .saves
                    .bindings
                    .get_mut(&id)
                    .ok_or(CoreError::InvalidHandle)?;
                binding.attempt = None;
                binding.phase = original_phase;
                state.changed()?;
                return Err(outcome.err().unwrap_or(CoreError::InvalidDatabase));
            }
        };
        #[cfg(feature = "local-write")]
        crate::quick_unlock::configuration::credentials_accepted(&state, &credential_effect)?;
        if let Some(replacement) = replacement {
            let revision = next_revision.ok_or(CoreError::Internal)?;
            let session = state
                .sessions
                .get_mut(&token.handle)
                .ok_or(CoreError::StaleEpoch)?;
            session.document = Some(std::sync::Arc::new(std::sync::Mutex::new(replacement)));
            session.revision = revision;
            let binding = state
                .saves
                .bindings
                .get_mut(&id)
                .ok_or(CoreError::StaleEpoch)?;
            binding.revision = revision;
            if let Some(recovery) = &recovery {
                binding.recovery = Some((recovery.id, identity));
            }
            plan.ticket.revision = revision;
        }
        let record = state
            .saves
            .attempts
            .get_mut(&ticket.attempt)
            .ok_or(CoreError::StaleEpoch)?;
        record.ticket = plan.ticket;
        record.candidate = Some(identity);
        #[cfg(feature = "local-write")]
        state
            .saves
            .bindings
            .get_mut(&id)
            .ok_or(CoreError::InvalidHandle)?
            .history
            .accept(history, identity, plan.ticket.revision);
        state
            .saves
            .bindings
            .get_mut(&id)
            .ok_or(CoreError::InvalidHandle)?
            .phase = SavePhase::Prepared;
        state.changed()?;
        drop(state);
        #[cfg(feature = "local-write")]
        crate::quick_unlock::configuration::finalize_credentials(credential_effect);
        Ok(plan)
    }
    pub fn save_cancel_prepared(&self, ticket: SaveTicket) -> Result<(), CoreError> {
        self.save_cancel_prepared_status(ticket).map(|_| ())
    }
    /// Return this exact accepted candidate's state while releasing its prepared
    /// reservation; a subsequent command cannot substitute a different revision.
    pub fn save_cancel_prepared_status(&self, ticket: SaveTicket) -> Result<SaveStatus, CoreError> {
        let mut state = self.state()?;
        attempt(&state, ticket)?;
        let binding = state
            .saves
            .bindings
            .get_mut(&ticket.binding)
            .ok_or(CoreError::InvalidHandle)?;
        if binding.phase != SavePhase::Prepared {
            return Err(CoreError::Conflict);
        }
        binding.phase = SavePhase::Dirty;
        binding.attempt = None;
        state.saves.attempts.remove(&ticket.attempt);
        state.changed()?;
        state.saves.status(ticket.binding)
    }
    pub fn save_begin(&self, ticket: SaveTicket) -> Result<(), CoreError> {
        let mut state = self.state()?;
        attempt(&state, ticket)?;
        let binding = state
            .saves
            .bindings
            .get_mut(&ticket.binding)
            .ok_or(CoreError::InvalidHandle)?;
        if binding.phase != SavePhase::Prepared {
            return Err(CoreError::Conflict);
        }
        binding.phase = SavePhase::Saving;
        state.changed()
    }
    /// ONLY a synchronous native fence around a sealed namespace syscall.
    /// Acquire Core first, Native grant second. No IO/hash/sync/registry/Core
    /// reentry inside action. Native revoke observers run outside grant mutex.
    pub fn save_publication<T>(
        &self,
        ticket: SaveTicket,
        action: impl FnOnce() -> T,
    ) -> Result<T, CoreError> {
        let state = self.state()?;
        attempt(&state, ticket)?;
        if state
            .saves
            .bindings
            .get(&ticket.binding)
            .ok_or(CoreError::InvalidHandle)?
            .phase
            != SavePhase::Saving
        {
            return Err(CoreError::Conflict);
        }
        let result = action();
        drop(state);
        Ok(result)
    }
    pub fn save_complete(
        &self,
        ticket: SaveTicket,
        outcome: CommitOutcome,
    ) -> Result<SaveStatus, CoreError> {
        let identity = match &outcome {
            CommitOutcome::Committed(snapshot) if snapshot.bytes.len() <= MAX_SNAPSHOT_BYTES => {
                Some(EncryptedIdentity::of(&snapshot.bytes))
            }
            _ => None,
        };
        let mut state = self.state()?;
        let record = attempt(&state, ticket)?;
        if state
            .saves
            .bindings
            .get(&ticket.binding)
            .ok_or(CoreError::InvalidHandle)?
            .phase
            != SavePhase::Saving
        {
            return Err(CoreError::Conflict);
        }
        let phase = match outcome {
            CommitOutcome::Committed(snapshot)
                if identity == record.candidate
                    && identity.is_some()
                    && snapshot.version.0 != 0 =>
            {
                let version = snapshot.version;
                let observed = identity.ok_or(CoreError::Internal)?;
                match publish_source_snapshot(
                    &mut state,
                    ticket.source_epoch.map(|source| source.0),
                    Some(ticket.token),
                    snapshot,
                ) {
                    Ok(source_epoch) => {
                        let binding = state
                            .saves
                            .bindings
                            .get_mut(&ticket.binding)
                            .ok_or(CoreError::InvalidHandle)?;
                        binding.base = observed;
                        binding.version = version;
                        binding.saved_revision = ticket.revision;
                        #[cfg(feature = "local-write")]
                        binding.history.commit(observed, ticket.revision)?;
                        binding.attempt = None;
                        binding.source_epoch = source_epoch;
                        let session = state
                            .sessions
                            .get_mut(&ticket.token.handle)
                            .ok_or(CoreError::InvalidHandle)?;
                        session.encrypted_identity = observed;
                        session.saved_revision = ticket.revision;
                        state.saves.attempts.remove(&ticket.attempt);
                        SavePhase::Clean
                    }
                    Err(_) => {
                        invalidate_source_cache(
                            &mut state,
                            ticket.source_epoch.map(|source| source.0),
                        );
                        SavePhase::Uncertain
                    }
                }
            }
            CommitOutcome::Committed(_) | CommitOutcome::Failed(StorageError::CommitUncertain) => {
                SavePhase::Uncertain
            }
            CommitOutcome::Failed(StorageError::Conflict | StorageError::ExternalModification) => {
                SavePhase::Conflict
            }
            CommitOutcome::Failed(_) => SavePhase::RecoveryRequired,
        };
        state
            .saves
            .bindings
            .get_mut(&ticket.binding)
            .ok_or(CoreError::InvalidHandle)?
            .phase = phase;
        state.changed()?;
        state.saves.status(ticket.binding)
    }
    /// Call only AFTER Native has explicitly reconciled sidecars and re-read the
    /// actual file in fresh authority. A Clean journal alone is insufficient.
    pub fn save_reconcile(
        &self,
        id: u64,
        attempt_id: u64,
        observed: &EncryptedSnapshot,
    ) -> Result<SaveResolution, CoreError> {
        self.reconcile_inner(id, attempt_id, observed, None)
            .map(|receipt| receipt.0)
    }
    pub fn reconcile_editing_authorization(
        &self,
        w: crate::editing_authorization::EditingAuthorizationWitness,
        id: u64,
        attempt_id: u64,
        observed: &EncryptedSnapshot,
    ) -> Result<crate::editing_authorization::EditingReconciliation, CoreError> {
        let (_, w, status) = self.reconcile_inner(id, attempt_id, observed, Some(w))?;
        Ok(crate::editing_authorization::EditingReconciliation {
            witness: w.ok_or(CoreError::Internal)?,
            status,
        })
    }
    fn reconcile_inner(
        &self,
        id: u64,
        attempt_id: u64,
        observed: &EncryptedSnapshot,
        witness: Option<crate::editing_authorization::EditingAuthorizationWitness>,
    ) -> Result<
        (
            SaveResolution,
            Option<crate::editing_authorization::EditingAuthorizationWitness>,
            SaveStatus,
        ),
        CoreError,
    > {
        if observed.bytes.len() > MAX_SNAPSHOT_BYTES {
            return Err(CoreError::ResourceLimit);
        }
        let identity = EncryptedIdentity::of(&observed.bytes);
        let snapshot = EncryptedSnapshot {
            bytes: observed.bytes.clone(),
            version: observed.version,
        };
        let mut state = self.state()?;
        if let Some(w) = witness {
            crate::editing_authorization::check(&state, &w)?;
            if w.binding.is_none_or(|(binding, _)| binding != id) {
                return Err(CoreError::InvalidHandle);
            }
        }
        let record = state
            .saves
            .attempts
            .get(&attempt_id)
            .copied()
            .ok_or(CoreError::InvalidHandle)?;
        if record.ticket.binding != id {
            return Err(CoreError::InvalidHandle);
        }
        if state.saves.bindings.get(&id).is_some_and(|binding| {
            binding.live
                && matches!(
                    binding.phase,
                    SavePhase::Encoding | SavePhase::Prepared | SavePhase::Saving
                )
        }) {
            return Err(CoreError::Conflict);
        }
        let resolution = if record.candidate == Some(identity) {
            SaveResolution::CandidatePresent
        } else if record.base == identity {
            SaveResolution::OriginalPresent
        } else {
            return Err(CoreError::Conflict);
        };
        let live = attempt(&state, record.ticket).is_ok();
        let model_live = session(&state, record.ticket.token)
            .is_ok_and(|session| session.revision == record.ticket.revision);
        let keep = model_live.then_some(record.ticket.token);
        let updated_source = match publish_source_snapshot(
            &mut state,
            record.ticket.source_epoch.map(|source| source.0),
            keep,
            snapshot,
        ) {
            Ok(value) => value,
            Err(_) => {
                invalidate_source_cache(
                    &mut state,
                    record.ticket.source_epoch.map(|source| source.0),
                );
                state.changed()?;
                return Err(CoreError::ResourceLimit);
            }
        };
        let binding = state
            .saves
            .bindings
            .get_mut(&id)
            .ok_or(CoreError::InvalidHandle)?;
        binding.base = identity;
        binding.version = observed.version;
        binding.attempt = None;
        binding.phase = if !live {
            SavePhase::ReopenRequired
        } else if resolution == SaveResolution::CandidatePresent {
            binding.saved_revision = record.ticket.revision;
            SavePhase::Clean
        } else {
            SavePhase::Dirty
        };
        binding.source_epoch = updated_source;
        if model_live && resolution == SaveResolution::CandidatePresent {
            #[cfg(feature = "local-write")]
            binding.history.commit(identity, record.ticket.revision)?;
            binding.saved_revision = record.ticket.revision;
            let session = state
                .sessions
                .get_mut(&record.ticket.token.handle)
                .ok_or(CoreError::InvalidHandle)?;
            session.encrypted_identity = identity;
            session.saved_revision = record.ticket.revision;
        }
        state.saves.attempts.remove(&attempt_id);
        state.changed()?;
        let status = state.saves.status(id)?;
        let witness = match witness {
            Some(mut w) => {
                let (source, epoch) = updated_source.ok_or(CoreError::StaleEpoch)?;
                if source != w.source {
                    return Err(CoreError::StaleEpoch);
                }
                w.source_epoch = epoch;
                crate::editing_authorization::check(&state, &w)?;
                Some(w)
            }
            None => None,
        };
        Ok((resolution, witness, status))
    }
}
