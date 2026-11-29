//! Reserve durable evidence before allowing the platform to create a stage.
use sha2::{Digest, Sha256};

use super::*;

impl Pending {
    pub(super) fn promote_recovered_slot(
        &mut self,
        store: Option<&commit_recovery::Store>,
    ) -> Result<(), commit_recovery::Error> {
        if let Some(reservation) = &self.reservation {
            let record = self
                .staged_record()
                .ok_or(commit_recovery::Error::Invalid)?;
            store
                .ok_or(commit_recovery::Error::Invalid)?
                .promote_staging(reservation, &record)?;
            self.reservation = None;
            self.record = Some(record);
        }
        Ok(())
    }
    pub(super) fn plan_stage(&mut self, state: &mut State, candidate: PreparedCandidate) -> Effect {
        let operation_id = uuid::Uuid::new_v4().to_string();
        let token = self.queue(
            state,
            Phase::Planning {
                candidate,
                operation_id: operation_id.clone(),
            },
        );
        Effect::PlanStage {
            token,
            reference: self.reference.clone(),
            operation_id,
        }
    }

    pub(super) fn accept_stage_slot(
        mut self,
        state: &mut State,
        store: Option<&commit_recovery::Store>,
        reply: &mut Reply,
        result: Result<StageSlot, FileError>,
    ) {
        let Ok(slot) = result else {
            self.finish(state, reply, Some(Error::Stage));
            return;
        };
        let Phase::Planning {
            candidate,
            operation_id,
        } = std::mem::replace(&mut self.phase, Phase::Unresolved)
        else {
            unreachable!("only a matching stage plan can be accepted");
        };
        if slot.reference == self.reference {
            self.finish(state, reply, Some(Error::Stage));
            return;
        }
        let reservation = StagingReservation {
            library: self.library.clone(),
            operation_id,
            original: self.original.clone(),
            candidate_digest: Sha256::digest(candidate.encrypted_bytes()).into(),
            location_reference: slot.location_reference,
            slot_reference: slot.reference,
            changes_credentials: matches!(&self.operation, Operation::Credentials(_)),
            discarding: false,
        };
        let stored = store
            .ok_or(commit_recovery::Error::Invalid)
            .and_then(|store| store.reserve_staging(&reservation));
        if let Err(error) = stored {
            if !matches!(error, commit_recovery::Error::Durability(_)) {
                self.release_slot(
                    &reservation.slot_reference,
                    &reservation.location_reference,
                    reply,
                );
            }
            self.finish(state, reply, Some(Error::RecoveryStorage));
            return;
        }
        let reference = reservation.slot_reference.clone();
        self.reservation = Some(reservation);
        let token = self.queue(state, Phase::Staging(candidate));
        reply.effects.push(Effect::Stage { token, reference });
        state.pending_save = Some(self);
    }

    pub(super) fn accept_prepared_file(&mut self, prepared: PreparedFile) -> bool {
        let Some(reservation) = &self.reservation else {
            return false;
        };
        if prepared.reference != reservation.slot_reference
            || prepared.location_reference != reservation.location_reference
            || prepared.identity.scope.is_empty()
            || prepared.identity.value.is_empty()
            || prepared.identity == self.original.identity
        {
            return false;
        }
        self.staged = Some(Staged {
            version: FileVersion {
                identity: prepared.identity.clone(),
                digest: reservation.candidate_digest,
            },
            file: prepared,
        });
        true
    }

    fn evidence(&self) -> Option<Evidence> {
        self.record
            .clone()
            .map(Evidence::Prepared)
            .or_else(|| self.reservation.clone().map(Evidence::Reserved))
    }

    fn release_slot(&self, reference: &str, location: &str, reply: &mut Reply) {
        for reference in [reference, location] {
            if !reference.is_empty() && reference != self.reference && !reply.effects.iter().any(|effect| matches!(effect, Effect::ReleaseReference { reference: queued } if queued == reference)) {
                reply.effects.push(Effect::ReleaseReference { reference: reference.to_owned() });
            }
        }
    }

    pub(super) fn stage_slot(&self) -> Option<StageSlot> {
        if let Some(record) = &self.record {
            return Some(StageSlot {
                reference: record.staged_reference.clone(),
                location_reference: record.location_reference.clone(),
            });
        }
        self.reservation.as_ref().map(|reservation| StageSlot {
            reference: reservation.slot_reference.clone(),
            location_reference: reservation.location_reference.clone(),
        })
    }

    pub(super) fn discard_stage(
        mut self,
        state: &mut State,
        store: Option<&commit_recovery::Store>,
        reply: &mut Reply,
        error: Option<Error>,
    ) {
        let Some(mut evidence) = self.evidence() else {
            self.finish(state, reply, error);
            return;
        };
        let marked = store
            .ok_or(commit_recovery::Error::Invalid)
            .and_then(|store| store.mark_discarding(&mut evidence));
        if marked.is_err() {
            self.finish_stage_failure(state, reply, error, false);
            return;
        }
        match evidence {
            Evidence::Reserved(reservation) => self.reservation = Some(reservation),
            Evidence::Prepared(record) => {
                self.record = Some(record);
                self.reservation = None;
            }
        }
        let slot = self
            .stage_slot()
            .expect("discarding requires a durable slot");
        let token = self.queue(state, Phase::Discarding(error));
        reply.effects.push(Effect::DiscardStage { token, slot });
        state.pending_save = Some(self);
    }

    pub(super) fn finish_stage_discard(
        self,
        state: &mut State,
        store: Option<&commit_recovery::Store>,
        reply: &mut Reply,
        error: Option<Error>,
        confirmed: bool,
    ) {
        let cleared = confirmed
            && store.is_some_and(|store| match self.evidence() {
                Some(Evidence::Reserved(reservation)) => store.clear_staging(&reservation).is_ok(),
                Some(Evidence::Prepared(record)) => store.clear(&record).is_ok(),
                None => false,
            });
        if cleared && let Some(slot) = self.stage_slot() {
            self.release_slot(&slot.reference, &slot.location_reference, reply);
        }
        self.finish_stage_failure(state, reply, error, cleared);
    }

    fn finish_stage_failure(
        self,
        state: &mut State,
        reply: &mut Reply,
        error: Option<Error>,
        settled: bool,
    ) {
        if matches!(&self.operation, Operation::Recovery(_)) {
            let hold = if error == Some(Error::ExternalModification) {
                RecoveryHold::TargetConflict
            } else if settled {
                RecoveryHold::StageUnavailable
            } else {
                RecoveryHold::Storage
            };
            self.hold_recovery(state, reply, hold);
        } else {
            let error = if self.epoch != state.epoch {
                None
            } else if !settled && error != Some(Error::ExternalModification) {
                Some(Error::RecoveryStorage)
            } else {
                error
            };
            self.finish(state, reply, error);
        }
    }
}
