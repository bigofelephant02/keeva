//! Resume an existing submission after authenticating its original file.
use super::credential_recovery::Challenge;
use super::*;

#[derive(Clone)]
pub(super) struct Recovery {
    pub(super) factors: Option<SaveFactors>,
    pub(super) challenge: Option<Challenge>,
    now_ms: u64,
}

impl Recovery {
    pub(super) fn revoke(&mut self) {
        self.factors = None;
        if let Some(challenge) = &mut self.challenge {
            challenge.original_key = None;
        }
    }
}

impl Core {
    pub(in crate::session) fn begin_commit_recovery(
        &self,
        state: &mut State,
        evidence: Evidence,
        digest: Zeroizing<[u8; 32]>,
        original_auth: &draft::Authenticated,
        now_ms: u64,
    ) -> Result<Reply, RecoveryHold> {
        if state.pending_save.is_some() || state.unlocked.is_some() {
            return Err(RecoveryHold::Busy);
        }
        if state.external_modification.is_some() {
            return Err(RecoveryHold::TargetConflict);
        }
        let library = match &evidence {
            Evidence::Prepared(record) => &record.library,
            Evidence::Reserved(reservation) => &reservation.library,
        };
        let original = evidence.original();
        let target = state
            .access
            .target
            .as_ref()
            .filter(|target| {
                &target.id == library
                    && target.identity.as_ref() == Some(&original.identity)
                    && !target.read_only
            })
            .ok_or(RecoveryHold::Unavailable)?;
        if state.access.stopped || self.draft_salt.is_none() {
            return Err(RecoveryHold::Unavailable);
        }
        let store = self.recovery().ok_or(RecoveryHold::Storage)?;
        let execution = store
            .acquire_execution(library)
            .map_err(|error| match error {
                commit_recovery::Error::Busy => RecoveryHold::Busy,
                _ => RecoveryHold::Storage,
            })?;
        let stored = store.evidence(library).map_err(|_| RecoveryHold::Storage)?;
        if stored.as_ref() != Some(&evidence) {
            return Err(RecoveryHold::Storage);
        }
        let key_file = original_auth
            .authorized_source_factor(&original.identity, &original.digest)
            .map_err(|_| RecoveryHold::TargetConflict)?;
        let reference = target.reference.clone();
        let id = state.token();
        let original = original.clone();
        let library = library.clone();
        let (reservation, record, needs_discard) = match evidence {
            Evidence::Reserved(reservation) => {
                let discarding = reservation.discarding;
                (Some(reservation), None, discarding)
            }
            Evidence::Prepared(record) => {
                store
                    .settle_promotion(&record)
                    .map_err(|_| RecoveryHold::Storage)?;
                let discarding = record.discarding;
                (None, Some(record), discarding)
            }
        };
        let mut save = Pending {
            id,
            session: String::new(),
            operation: Operation::Recovery(Recovery {
                factors: Some(SaveFactors { digest, key_file }),
                challenge: None,
                now_ms,
            }),
            original,
            reference,
            readback_reference: None,
            library,
            epoch: state.epoch,
            token: id,
            phase: Phase::Leasing(ReadPurpose::RecoveryStage),
            claimed: false,
            lease: None,
            _execution: execution,
            reservation,
            staged: record.as_ref().map(|record| Staged {
                file: PreparedFile {
                    reference: record.staged_reference.clone(),
                    identity: record.staged.identity.clone(),
                    location_reference: record.location_reference.clone(),
                },
                version: record.staged.clone(),
            }),
            record,
            publication_uncertain: None,
        };
        if needs_discard {
            let mut reply = Reply::default();
            save.discard_stage(state, Some(store), &mut reply, None);
            return Ok(reply);
        }
        let effect = if save.reservation.is_some() {
            let slot = save.stage_slot().expect("reservation has a staging slot");
            let token = save.queue(state, Phase::InspectingStage);
            Effect::RecoverStage { token, slot }
        } else {
            save.read(state, ReadPurpose::RecoveryStage)
        };
        state.pending_save = Some(save);
        Ok(Reply {
            effects: vec![effect],
            events: Vec::new(),
        })
    }

    pub(super) fn finish_recovery_read(
        &self,
        state: &mut State,
        mut save: Pending,
        purpose: ReadPurpose,
        outcome: Result<ReadValue, Error>,
        reply: &mut Reply,
    ) -> bool {
        match outcome {
            Ok(ReadValue::SelectedKeyFileVerified) => {
                reply
                    .effects
                    .push(save.read(state, ReadPurpose::RecoveryStage));
                state.pending_save = Some(save);
                return true;
            }
            Ok(ReadValue::RecoveryStageVerified) => {
                if save.promote_recovered_slot(self.recovery()).is_err() {
                    save.hold_recovery(state, reply, RecoveryHold::Storage);
                    return true;
                }
                reply.effects.push(save.publish(state));
                state.pending_save = Some(save);
                return true;
            }
            Ok(ReadValue::Verified {
                model: Some(model),
                version,
            }) => {
                let record = save
                    .record
                    .as_ref()
                    .expect("recovery requires a durable record");
                let mut access = super::super::Reply::default();
                let Operation::Recovery(recovery) = &save.operation else {
                    unreachable!("only a recovery reply installs a recovered workspace")
                };
                let previous_key = recovery.challenge.as_ref().map(|challenge| {
                    std::mem::replace(&mut state.access.key, challenge.submitted_key.clone())
                });
                let persisted = self
                    .persist_recovered_target(state, record, &version, &model.database, &mut access)
                    .inspect_err(|_| {
                        if let Some(previous_key) = previous_key {
                            state.access.key = previous_key;
                        }
                    });
                let finished = persisted.and_then(|()| {
                    self.recovery()
                        .ok_or(RecoveryHold::Storage)?
                        .clear(record)
                        .map_err(|_| RecoveryHold::Storage)
                });
                if let Err(reason) = finished {
                    reply
                        .effects
                        .extend(access.effects.into_iter().filter_map(|effect| {
                            if let super::super::Effect::ReleaseReference { reference } = effect {
                                Some(Effect::ReleaseReference { reference })
                            } else {
                                None
                            }
                        }));
                    save.hold_recovery(state, reply, reason);
                    return true;
                }
                save.readback_reference = None;
                self.publish_recovered_unlock(state, *model, recovery.now_ms, &mut access);
                self.clear_recovery_key_picker(state, &mut access);
                self.release_access_refs(state, vec![record.staged_reference.clone()], &mut access);
                save.finish_verified(state, reply);
                reply.events.push(Event::RecoveryCompleted { access });
                return false;
            }
            Err(Error::Candidate)
                if purpose == ReadPurpose::RecoveryStage
                    && (save
                        .record
                        .as_ref()
                        .is_some_and(|record| record.changes_credentials)
                        || save
                            .reservation
                            .as_ref()
                            .is_some_and(|reservation| reservation.changes_credentials)) =>
            {
                if save.promote_recovered_slot(self.recovery()).is_ok() {
                    save.await_recovery_credentials(state, reply);
                } else {
                    save.hold_recovery(state, reply, RecoveryHold::Storage);
                }
            }
            Err(Error::ExternalModification | Error::Limit)
                if purpose == ReadPurpose::RecoveryStage && save.reservation.is_some() =>
            {
                save.discard_stage(state, self.recovery(), reply, None);
            }
            _ if purpose == ReadPurpose::SelectedKeyFile => {
                save.await_recovery_credentials(state, reply);
            }
            _ if purpose == ReadPurpose::RecoveryStage => {
                save.hold_recovery(state, reply, RecoveryHold::StageUnavailable);
            }
            Err(Error::ExternalModification) => {
                save.hold_recovery(state, reply, RecoveryHold::TargetConflict);
            }
            _ => save.hold_recovery(state, reply, RecoveryHold::ReadbackUnavailable),
        }
        true
    }
}

impl Pending {
    pub(super) fn hold_recovery(self, state: &mut State, reply: &mut Reply, reason: RecoveryHold) {
        let current = self.epoch == state.epoch;
        if current {
            self.clear_recovery_key_after_failure(state, reply);
        }
        self.finish(state, reply, None);
        if current {
            state.hold_commit_recovery(reason);
            reply.events.push(Event::RecoveryHeld(reason));
        }
    }

    pub(super) fn resolve_recovery_publication(
        &mut self,
        state: &mut State,
        result: Publication,
    ) -> Result<Effect, RecoveryHold> {
        if !self.can_continue(state) {
            return Err(RecoveryHold::Unavailable);
        }
        match result {
            Publication::Unsupported => return Err(RecoveryHold::Unavailable),
            Publication::NotPublished(_) => return Err(RecoveryHold::ReadbackUnavailable),
            Publication::Published { .. }
            | Publication::Unknown { .. }
            | Publication::ConditionFailed => {}
        }
        // A returned reference may follow an object that no longer occupies the target.
        let record = self
            .record
            .as_ref()
            .expect("recovery requires a durable record");
        self.readback_reference = Some(record.location_reference.clone());
        self.publication_uncertain = Some(!matches!(result, Publication::Published { .. }));
        Ok(self.read(state, ReadPurpose::Published))
    }
}

impl State {
    pub(in crate::session) fn is_recovering_commit(&self) -> bool {
        self.pending_save.as_ref().is_some_and(|save| {
            matches!(&save.operation, Operation::Recovery(_)) && save.can_continue(self)
        })
    }
}
