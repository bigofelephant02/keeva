//! Verify reads before replacement and after publication without holding the session lock.
use sha2::{Digest, Sha256};

use super::super::{
    Core, Effect, Event as SessionEvent, FileError, FileIdentity, FileRead, Reply, State, Token,
    draft, kdbx, workspace,
};
use super::{
    Error, Event, FileVersion, Operation, Pending, Phase, SaveFactors, VerifiedModel,
    source_factors,
};
use crate::diagnostics::{
    DiagnosticEvent, DiagnosticLevel, DiagnosticOp, DiagnosticOutcome, DiagnosticReason,
    DiagnosticStage, identity_fingerprint,
};
use crate::kdbx::writer::PreparedCandidate;
use crate::remote::{SourceMode, SourceRead};

pub(super) struct SaveRead {
    pub(super) token: Token,
    pub(super) phase: ReadKind,
    pub(super) session: String,
    pub(super) operation: Operation,
    pub(super) original: FileVersion,
    pub(super) expected_digest: Option<[u8; 32]>,
    pub(super) expected_identity: Option<FileIdentity>,
    pub(super) uncertain: bool,
    pub(super) read: SourceRead,
    pub(super) now_ms: u64,
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub(super) enum ReadKind {
    KeyFile,
    Original,
    Published,
}

pub(super) enum VerifiedRead {
    KeyFile,
    Candidate {
        candidate: PreparedCandidate,
        expected_digest: [u8; 32],
        factors: SaveFactors,
    },
    Published {
        model: Option<Box<VerifiedModel>>,
        version: FileVersion,
        ciphertext: zeroize::Zeroizing<Vec<u8>>,
        updated_at_ms: u64,
    },
    UncertainCandidate,
    UncertainOriginal,
}

impl Core {
    pub(super) fn process_save_read(&self, task: SaveRead) -> Result<VerifiedRead, Error> {
        let SourceRead {
            file,
            remote_version,
            mode,
        } = task.read;
        let FileRead {
            bytes,
            identity,
            writable,
        } = file;
        let identity = identity.filter(|id| !id.scope.is_empty() && !id.value.is_empty());
        match task.phase {
            ReadKind::KeyFile => {
                let id = identity.ok_or(Error::CredentialKeyFile)?;
                if id == task.original.identity {
                    return Err(Error::CredentialSameFile);
                }
                if bytes.len() > kdbx::MAX_KEYFILE_BYTES {
                    return Err(Error::CredentialKeyFile);
                }
                let Operation::Credentials(credentials) = &task.operation else {
                    return Err(Error::Stale);
                };
                credentials.verify_selected_file(&bytes)?;
                Ok(VerifiedRead::KeyFile)
            }
            ReadKind::Original => {
                if writable == Some(false) || mode != SourceMode::Online {
                    return Err(Error::Publish(FileError::PermissionDenied));
                }
                if bytes.len() > kdbx::MAX_DATABASE_BYTES {
                    return Err(Error::Limit);
                }
                let mut observed =
                    FileVersion::observed(identity.ok_or(Error::Unavailable)?, &bytes);
                observed.remote_version = remote_version;
                if observed != task.original {
                    return Err(Error::ExternalModification);
                }
                let candidate =
                    self.prepare_operation(&task.operation, &task.session, &observed, &bytes)?;
                if candidate.source_sha256() != &task.original.digest {
                    return Err(Error::ExternalModification);
                }
                let factors =
                    self.save_verify_factors(&task.operation, &task.session, &observed)?;
                let expected_digest = Sha256::digest(candidate.encrypted_bytes()).into();
                Ok(VerifiedRead::Candidate {
                    candidate,
                    expected_digest,
                    factors,
                })
            }
            ReadKind::Published => {
                if bytes.len() > kdbx::MAX_DATABASE_BYTES {
                    return Err(Error::ReadbackUnavailable);
                }
                let observed_digest: [u8; 32] = Sha256::digest(&bytes).into();
                let expected_digest = task.expected_digest.ok_or(Error::ReadbackUnavailable)?;
                if task.uncertain
                    && observed_digest == task.original.digest
                    && identity.as_ref() == Some(&task.original.identity)
                {
                    return Ok(VerifiedRead::UncertainOriginal);
                }
                if observed_digest != expected_digest {
                    return Err(Error::ExternalModification);
                }
                let Some(observed_identity) = identity else {
                    return Err(Error::OutcomeUncertain);
                };
                if task
                    .expected_identity
                    .as_ref()
                    .is_some_and(|expected| expected != &observed_identity)
                {
                    return Err(Error::OutcomeUncertain);
                }
                if task.original.remote_version.is_some()
                    && observed_identity != task.original.identity
                {
                    return Err(Error::ExternalModification);
                }
                let version = FileVersion {
                    identity: observed_identity,
                    digest: observed_digest,
                    remote_version,
                };
                let factors = self.with(|state| {
                    state
                        .pending_save
                        .as_ref()
                        .filter(|save| save.token == task.token && save.epoch == state.epoch)
                        .and_then(Pending::verify_factors)
                });
                let model = if let Some(factors) = factors {
                    let key = factors.key_file.as_deref().map(String::as_str);
                    let database = kdbx::read_with_canonical_factors(&bytes, &factors.digest, key)
                        .map_err(|_| Error::ReadbackUnavailable)?;
                    let draft_auth = (writable == Some(true) && mode == SourceMode::Online)
                        .then(|| {
                            draft::Authenticated::new(
                                version.identity.clone(),
                                version.remote_version.clone(),
                                &bytes,
                                &factors.digest,
                                key,
                            )
                        })
                        .flatten();
                    Some(Box::new(VerifiedModel {
                        database,
                        draft_auth,
                        digest: factors.digest,
                    }))
                } else {
                    None
                };
                if task.uncertain && task.original.remote_version.is_none() {
                    return Ok(VerifiedRead::UncertainCandidate);
                }
                Ok(VerifiedRead::Published {
                    model,
                    version,
                    ciphertext: bytes,
                    updated_at_ms: task.now_ms,
                })
            }
        }
    }

    fn save_verify_factors(
        &self,
        operation: &Operation,
        session: &str,
        original: &FileVersion,
    ) -> Result<SaveFactors, Error> {
        let current =
            self.with(|state| source_factors(super::save_workspace(state, session)?, original))?;
        match operation {
            Operation::Credentials(credentials) => credentials.verify_factors(current),
            _ => Ok(current),
        }
    }

    pub(super) fn complete_save_read(
        &self,
        state: &mut State,
        token: Token,
        outcome: Result<VerifiedRead, Error>,
        reply: &mut Reply,
    ) {
        let Some(mut save) = state.pending_save.take_if(|pending| pending.token == token) else {
            return;
        };
        let phase = match &save.phase {
            Phase::ReadingKeyFile => ReadKind::KeyFile,
            Phase::ReadingOriginal => ReadKind::Original,
            Phase::ReadingPublished { .. } => ReadKind::Published,
            _ => {
                state.pending_save = Some(save);
                return;
            }
        };
        match outcome {
            Ok(VerifiedRead::KeyFile) if save.can_continue(state) => {
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::INFO,
                        DiagnosticOp::SafeSave,
                        DiagnosticStage::PrewriteCheck,
                        DiagnosticOutcome::Succeeded,
                        save.op_id,
                    )
                    .vault(Some(save.library.clone())),
                );
                let next = save.queue_read(self, state, Phase::ReadingOriginal);
                match next {
                    Ok(next) => {
                        reply.effects.push(next);
                        state.pending_save = Some(save);
                    }
                    Err(error) => save.finish(state, reply, Some(error)),
                }
            }
            Ok(VerifiedRead::Candidate {
                candidate,
                expected_digest,
                factors,
            }) if save.can_continue(state) => {
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::INFO,
                        DiagnosticOp::SafeSave,
                        DiagnosticStage::PrewriteCheck,
                        DiagnosticOutcome::Succeeded,
                        save.op_id,
                    )
                    .vault(Some(save.library.clone())),
                );
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::INFO,
                        DiagnosticOp::SafeSave,
                        DiagnosticStage::AtomicReplace,
                        DiagnosticOutcome::Started,
                        save.op_id,
                    )
                    .vault(Some(save.library.clone())),
                );
                let bytes = zeroize::Zeroizing::new(candidate.encrypted_bytes().to_vec());
                let token = state.token();
                save.token = token;
                save.phase = Phase::Replacing {
                    expected_digest,
                    factors,
                    claimed: false,
                };
                let effect =
                    if let Some(reference) = save.source.local_reference().map(str::to_owned) {
                        Ok(Effect::AtomicReplace {
                            token,
                            reference,
                            bytes,
                        })
                    } else {
                        self.queue_remote_save_write(
                            state,
                            token,
                            save.source.clone(),
                            save.original.remote_version.clone(),
                            bytes,
                        )
                    };
                match effect {
                    Ok(effect) => {
                        reply.effects.push(effect);
                        state.pending_save = Some(save);
                    }
                    Err(error) => save.finish(state, reply, Some(error)),
                }
            }
            Ok(VerifiedRead::KeyFile | VerifiedRead::Candidate { .. }) => {
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::WARN,
                        DiagnosticOp::SafeSave,
                        DiagnosticStage::LateReceipt,
                        DiagnosticOutcome::Revoked,
                        save.op_id,
                    )
                    .vault(Some(save.library.clone())),
                );
                save.finish(state, reply, None)
            }
            Ok(VerifiedRead::Published {
                model,
                version,
                ciphertext,
                updated_at_ms,
            }) => {
                let fp = identity_fingerprint(&version.identity);
                let recent_saved = self.record_published_identity(state, &save, &version, reply);
                if save.epoch == state.epoch {
                    if model.is_some()
                        && save.source.connection_id().is_some()
                        && let Some(target) = state
                            .access
                            .target
                            .as_ref()
                            .filter(|target| target.id == save.library)
                    {
                        self.cache_authenticated_remote(
                            target,
                            version.remote_version.clone(),
                            &ciphertext,
                            updated_at_ms,
                            reply,
                        );
                    }
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::INFO,
                            DiagnosticOp::SafeSave,
                            DiagnosticStage::Readback,
                            DiagnosticOutcome::Succeeded,
                            save.op_id,
                        )
                        .vault(Some(save.library.clone()))
                        .fingerprint(fp),
                    );
                    let snapshot = model.as_ref().map(|_| state.token());
                    let mut web_totp_receipt = None;
                    if let Ok(live) = workspace::unlocked_mut(state, &save.session)
                        && (!matches!(save.operation, Operation::WebTotpBind(_))
                            || save.operation.is_current(live))
                    {
                        save.operation.complete(live, &save.original);
                        if let Some((model, snapshot)) = model.zip(snapshot)
                            && let Some(event) =
                                save.operation.event(&model.database, &save.session)
                        {
                            if let Operation::WebTotpBind(operation) = &save.operation
                                && let Event::WebTotpSaved { entry, group, .. } = &event
                            {
                                web_totp_receipt = Some(super::VerifiedWebTotpSave {
                                    bind_id: operation.bind_id.clone(),
                                    epoch: save.epoch,
                                    library: save.library.clone(),
                                    old_snapshot: live.snapshot,
                                    new_snapshot: snapshot,
                                    entry_id: operation.entry_id(),
                                    entry_ref: entry.clone(),
                                    group_ref: group.clone(),
                                });
                            }
                            save.operation.update_history(
                                &mut live.structure_history,
                                &live.database,
                                &model.database,
                                &save.original,
                                &version,
                            );
                            live.database = model.database;
                            live.remember_history_limits();
                            live.draft_auth = model.draft_auth;
                            live.digest = model.digest;
                            live.snapshot = snapshot;
                            live.structure_command = None;
                            live.settings_preview = None;
                            if let Some(export) = live.pending_export.take() {
                                export.revoke(state, reply);
                            }
                            reply.events.push(SessionEvent::Save(event));
                            if !recent_saved {
                                reply
                                    .events
                                    .push(SessionEvent::Save(Event::RecentSaveFailed));
                            }
                        }
                    }
                    if let Some(receipt) = web_totp_receipt {
                        state.verified_web_totp_save = Some(receipt);
                        state.failed_web_totp_save = None;
                    }
                } else {
                    self.diagnostics.record(
                        DiagnosticEvent::new(
                            DiagnosticLevel::WARN,
                            DiagnosticOp::SafeSave,
                            DiagnosticStage::LateReceipt,
                            DiagnosticOutcome::Revoked,
                            save.op_id,
                        )
                        .vault(Some(save.library.clone()))
                        .fingerprint(fp),
                    );
                }
                save.finish_verified(state, reply);
            }
            Ok(VerifiedRead::UncertainOriginal) => {
                let (stage, level, outcome_kind) = if save.epoch == state.epoch {
                    (
                        DiagnosticStage::PostUncertainCheck,
                        DiagnosticLevel::ERROR,
                        DiagnosticOutcome::Failed,
                    )
                } else {
                    (
                        DiagnosticStage::LateReceipt,
                        DiagnosticLevel::WARN,
                        DiagnosticOutcome::Revoked,
                    )
                };
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        level,
                        DiagnosticOp::SafeSave,
                        stage,
                        outcome_kind,
                        save.op_id,
                    )
                    .vault(Some(save.library.clone()))
                    .reason(Some(DiagnosticReason::UncertainOriginal)),
                );
                let error = (save.epoch == state.epoch).then_some(Error::Publish(FileError::Io));
                save.finish(state, reply, error);
            }
            Ok(VerifiedRead::UncertainCandidate) => {
                let (stage, outcome_kind) = if save.epoch == state.epoch {
                    (
                        DiagnosticStage::PostUncertainCheck,
                        DiagnosticOutcome::Blocked,
                    )
                } else {
                    (DiagnosticStage::LateReceipt, DiagnosticOutcome::Revoked)
                };
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::WARN,
                        DiagnosticOp::SafeSave,
                        stage,
                        outcome_kind,
                        save.op_id,
                    )
                    .vault(Some(save.library.clone()))
                    .reason(Some(DiagnosticReason::UncertainCandidate)),
                );
                // Keep the draft intact and block further writes until the user explicitly reloads or discards.
                let error = (save.epoch == state.epoch).then_some(Error::OutcomeUncertain);
                save.finish(state, reply, error);
            }
            Err(Error::OutcomeUncertain) if phase == ReadKind::Published => {
                let uncertain = matches!(
                    save.phase,
                    Phase::ReadingPublished {
                        uncertain: true,
                        ..
                    }
                );
                let stage = if save.epoch != state.epoch {
                    DiagnosticStage::LateReceipt
                } else if uncertain {
                    DiagnosticStage::PostUncertainCheck
                } else {
                    DiagnosticStage::Readback
                };
                let outcome_kind = if save.epoch == state.epoch {
                    DiagnosticOutcome::Uncertain
                } else {
                    DiagnosticOutcome::Revoked
                };
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::WARN,
                        DiagnosticOp::SafeSave,
                        stage,
                        outcome_kind,
                        save.op_id,
                    )
                    .vault(Some(save.library.clone()))
                    .reason(Some(DiagnosticReason::OutcomeUncertain)),
                );
                let error = (save.epoch == state.epoch).then_some(Error::OutcomeUncertain);
                save.finish(state, reply, error);
            }
            Err(Error::Read(_) | Error::Limit | Error::ReadbackUnavailable)
                if phase == ReadKind::Published =>
            {
                let uncertain = matches!(
                    save.phase,
                    Phase::ReadingPublished {
                        uncertain: true,
                        ..
                    }
                );
                let stage = if save.epoch != state.epoch {
                    DiagnosticStage::LateReceipt
                } else if uncertain {
                    DiagnosticStage::PostUncertainCheck
                } else {
                    DiagnosticStage::Readback
                };
                let outcome_kind = if save.epoch == state.epoch {
                    DiagnosticOutcome::Unresolved
                } else {
                    DiagnosticOutcome::Revoked
                };
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        DiagnosticLevel::WARN,
                        DiagnosticOp::SafeSave,
                        stage,
                        outcome_kind,
                        save.op_id,
                    )
                    .vault(Some(save.library.clone()))
                    .reason(Some(DiagnosticReason::ReadbackUnavailable)),
                );
                save.mark_unresolved(state, reply);
            }
            Err(error) => {
                let (stage, level, outcome_kind, reason) = if save.epoch != state.epoch {
                    (
                        DiagnosticStage::LateReceipt,
                        DiagnosticLevel::WARN,
                        DiagnosticOutcome::Revoked,
                        None,
                    )
                } else if matches!(error, Error::ExternalModification) {
                    (
                        DiagnosticStage::ExternalModification,
                        DiagnosticLevel::WARN,
                        DiagnosticOutcome::Blocked,
                        Some(DiagnosticReason::ExternalModification),
                    )
                } else {
                    let stage = match phase {
                        ReadKind::KeyFile | ReadKind::Original => DiagnosticStage::PrewriteCheck,
                        ReadKind::Published => DiagnosticStage::Readback,
                    };
                    let reason = match error {
                        Error::Conflict => Some(DiagnosticReason::Conflict),
                        Error::Publish(FileError::PermissionDenied) => {
                            Some(DiagnosticReason::PermissionDenied)
                        }
                        Error::Limit => Some(DiagnosticReason::TooLarge),
                        Error::Unavailable => Some(DiagnosticReason::IdentityMissing),
                        _ => Some(DiagnosticReason::SaveFailed),
                    };
                    (
                        stage,
                        DiagnosticLevel::ERROR,
                        DiagnosticOutcome::Failed,
                        reason,
                    )
                };
                self.diagnostics.record(
                    DiagnosticEvent::new(
                        level,
                        DiagnosticOp::SafeSave,
                        stage,
                        outcome_kind,
                        save.op_id,
                    )
                    .vault(Some(save.library.clone()))
                    .reason(reason),
                );
                let error = (save.epoch == state.epoch).then_some(error);
                save.finish(state, reply, error);
            }
        }
    }

    fn record_published_identity(
        &self,
        state: &mut State,
        save: &Pending,
        published: &FileVersion,
        reply: &mut Reply,
    ) -> bool {
        let recent = self.recent();
        let active_target = state
            .access
            .target
            .as_ref()
            .filter(|v| v.id == save.library);
        let Some(mut vault) = active_target.cloned().or_else(|| {
            recent?
                .all_entries()
                .into_iter()
                .find(|v| v.id == save.library)
        }) else {
            return recent.is_some();
        };
        vault.identity = Some(published.identity.clone());
        vault.remote_version = published.remote_version.clone();
        if vault.source.connection_id().is_some() {
            vault.read_only = published.remote_version.is_none();
            vault.unavailable_reason = None;
        }
        if vault.quick_unlock.is_none() {
            vault.quick_unlock = recent.and_then(|r| r.registration(&vault.id));
        }
        let retired = save.operation.update_recent(&mut vault);
        let (recent_saved, mut drop_refs) =
            match recent.and_then(|r| r.store_entry(vault.clone(), false).ok()) {
                Some(released) => (true, released),
                None => (false, Vec::new()),
            };
        if let Some(target) = state.access.target.as_mut().filter(|t| t.id == vault.id) {
            target.identity = vault.identity;
            target.remote_version = vault.remote_version;
            target.read_only = vault.read_only;
            target.unavailable_reason = vault.unavailable_reason;
            target.display_name = vault.display_name;
            target.key_file = vault.key_file.clone();
            target.quick_unlock = vault.quick_unlock;
        }
        if state
            .access
            .target
            .as_ref()
            .is_some_and(|t| t.id == vault.id)
            && matches!(save.operation, Operation::Credentials(_))
            && let Some(old_key) = state.access.accept_saved_key_file(vault.key_file)
        {
            drop_refs.push(old_key);
        }
        if let Some(old_key) = retired {
            drop_refs.push(old_key);
        }
        self.release_access_refs(state, drop_refs, reply);
        recent_saved
    }
}
