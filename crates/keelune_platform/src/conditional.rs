//! Atomic file operations for an adapter that supports conditional publication.
use std::path::Path;

use keelune_core::{Core, FileError, FileIdentity, FileResult, save};

use super::{FakePlatform, Platform, open_file_result};

impl FakePlatform {
    pub fn prepared_file_count(&self) -> usize {
        self.staged_siblings
            .values()
            .filter(|stage| matches!(stage.state, SlotState::Written(_)))
            .count()
    }

    pub fn publish_attempt_count(&self) -> usize {
        self.publish_attempts
    }

    fn retire_staged_slot(&mut self, reference: &str) -> Option<Vec<u8>> {
        let stage = self.staged_siblings.get_mut(reference)?;
        // Keep the slot binding so a later call can confirm absence again.
        stage.state = SlotState::Retired;
        self.references.remove(reference);
        self.identities.remove(&stage.slot_path);
        self.files.remove(&stage.slot_path)
    }
}

pub trait ConditionalFilePlatform: Platform {
    /// Reserve references for an operation without creating a file.
    fn plan_sibling_stage(
        &mut self,
        target: &str,
        operation_id: &str,
    ) -> Result<save::StageSlot, FileError>;
    /// Exclusively create and sync a file in a slot issued by `plan_sibling_stage`.
    fn stage_sibling(
        &mut self,
        reference: &str,
        bytes: &[u8],
    ) -> Result<save::PreparedFile, FileError>;
    /// Confirm the owned file in a slot, or confirm the slot is empty.
    fn inspect_sibling_stage(
        &mut self,
        slot: &save::StageSlot,
    ) -> Result<Option<save::PreparedFile>, FileError>;
    /// Confirm durable absence after removing only the object owned by the slot.
    fn discard_sibling_stage(&mut self, slot: &save::StageSlot) -> Result<(), FileError>;
    fn publish_file_if_unchanged(
        &mut self,
        target: &str,
        expected: &save::FileVersion,
        prepared: &save::PreparedFile,
        prepared_digest: &[u8; 32],
    ) -> save::Publication;
}

pub fn drive_save(
    core: &Core,
    platform: &mut impl ConditionalFilePlatform,
    reply: save::Reply,
) -> Vec<save::Event> {
    let mut events = Vec::new();
    let mut queue = std::collections::VecDeque::from([reply]);
    while let Some(reply) = queue.pop_front() {
        events.extend(reply.events);
        queue.extend(
            reply
                .effects
                .into_iter()
                .map(|effect| run_save_effect(core, platform, effect)),
        );
    }
    events
}

pub fn run_save_effect(
    core: &Core,
    platform: &mut impl ConditionalFilePlatform,
    effect: save::Effect,
) -> save::Reply {
    use save::{Claim, Effect, Outcome};
    let outcome = match effect {
        Effect::BeginAccess { token, reference } => {
            if !matches!(core.claim_save_effect(token), Some(Claim::Perform)) {
                Outcome::Skipped { token }
            } else {
                let result = platform
                    .begin_access(&reference)
                    .map(FileResult::Lease)
                    .unwrap_or_else(FileResult::Failed);
                Outcome::Access { token, result }
            }
        }
        Effect::OpenFile { token, lease } => {
            if !matches!(core.claim_save_effect(token), Some(Claim::Perform)) {
                Outcome::Skipped { token }
            } else {
                let result = open_file_result(platform, &lease);
                Outcome::Access { token, result }
            }
        }
        Effect::EndAccess { lease } => {
            platform.end_access(&lease);
            return save::Reply::default();
        }
        Effect::PlanStage {
            token,
            reference,
            operation_id,
        } => match core.claim_save_effect(token) {
            Some(Claim::Perform) => Outcome::StagePlanned {
                token,
                result: platform.plan_sibling_stage(&reference, &operation_id),
            },
            _ => Outcome::Skipped { token },
        },
        Effect::Stage { token, reference } => match core.claim_save_effect(token) {
            Some(Claim::Stage(bytes)) => Outcome::Staged {
                token,
                result: platform.stage_sibling(&reference, &bytes),
            },
            _ => Outcome::Skipped { token },
        },
        Effect::RecoverStage { token, slot } => match core.claim_save_effect(token) {
            Some(Claim::Perform) => Outcome::StageRecovered {
                token,
                result: platform.inspect_sibling_stage(&slot),
            },
            _ => Outcome::Skipped { token },
        },
        Effect::DiscardStage { token, slot } => match core.claim_save_effect(token) {
            Some(Claim::Perform) => Outcome::StageDiscarded {
                token,
                result: platform.discard_sibling_stage(&slot),
            },
            _ => Outcome::Skipped { token },
        },
        Effect::Publish {
            token,
            reference,
            expected,
            prepared,
            prepared_digest,
        } => {
            if !matches!(core.claim_save_effect(token), Some(Claim::Perform)) {
                Outcome::Skipped { token }
            } else {
                Outcome::Published {
                    token,
                    result: platform.publish_file_if_unchanged(
                        &reference,
                        &expected,
                        &prepared,
                        &prepared_digest,
                    ),
                }
            }
        }
        Effect::ReleaseReference { reference } => {
            platform.release_reference(&reference);
            return save::Reply::default();
        }
    };
    core.report_save(outcome)
}

pub(super) struct Staged {
    target_path: String,
    slot_path: String,
    location_reference: String,
    state: SlotState,
}

enum SlotState {
    Planned,
    Written(FileIdentity),
    Retired,
}

impl ConditionalFilePlatform for FakePlatform {
    fn plan_sibling_stage(
        &mut self,
        target: &str,
        operation_id: &str,
    ) -> Result<save::StageSlot, FileError> {
        if operation_id.is_empty() {
            return Err(FileError::Io);
        }
        let target_path = self
            .reference_locations
            .get(target)
            .cloned()
            .ok_or(FileError::NotFound)?;
        if self.read_only.contains(&target_path) {
            return Err(FileError::PermissionDenied);
        }
        let reference = format!("stage-slot-{operation_id}");
        if let Some(stage) = self.staged_siblings.get(&reference) {
            if stage.target_path != target_path {
                return Err(FileError::Io);
            }
            return Ok(save::StageSlot {
                reference,
                location_reference: stage.location_reference.clone(),
            });
        }
        let slot_name = self.id(".prepared");
        let slot_path = Path::new(&target_path)
            .with_file_name(slot_name)
            .into_os_string()
            .into_string()
            .map_err(|_| FileError::Io)?;
        if self.files.contains_key(&slot_path) {
            return Err(FileError::Io);
        }
        let location_reference = self.grant_location("location", &target_path);
        self.references.insert(reference.clone(), slot_path.clone());
        self.staged_siblings.insert(
            reference.clone(),
            Staged {
                target_path,
                slot_path,
                location_reference: location_reference.clone(),
                state: SlotState::Planned,
            },
        );
        Ok(save::StageSlot {
            reference,
            location_reference,
        })
    }

    fn stage_sibling(
        &mut self,
        reference: &str,
        bytes: &[u8],
    ) -> Result<save::PreparedFile, FileError> {
        if self.fail_staging {
            return Err(FileError::Io);
        }
        let stage = self
            .staged_siblings
            .get(reference)
            .ok_or(FileError::NotFound)?;
        if self.read_only.contains(&stage.target_path) || self.read_only.contains(&stage.slot_path)
        {
            return Err(FileError::PermissionDenied);
        }
        if !matches!(stage.state, SlotState::Planned)
            || self.references.get(reference) != Some(&stage.slot_path)
            || self.files.contains_key(&stage.slot_path)
        {
            return Err(FileError::Io);
        }
        let location_reference = stage.location_reference.clone();
        let slot_path = stage.slot_path.clone();
        let identity = FileIdentity {
            scope: "fixture".into(),
            value: self.id("object"),
        };
        self.files.insert(slot_path.clone(), bytes.to_vec());
        self.identities.insert(slot_path, identity.clone());
        self.staged_siblings
            .get_mut(reference)
            .expect("verified staging slot")
            .state = SlotState::Written(identity.clone());
        Ok(save::PreparedFile {
            reference: reference.into(),
            identity,
            location_reference,
        })
    }

    fn inspect_sibling_stage(
        &mut self,
        slot: &save::StageSlot,
    ) -> Result<Option<save::PreparedFile>, FileError> {
        let stage = self
            .staged_siblings
            .get(&slot.reference)
            .ok_or(FileError::NotFound)?;
        if slot.location_reference != stage.location_reference {
            return Err(FileError::Io);
        }
        if !self.files.contains_key(&stage.slot_path) {
            return Ok(None);
        }
        let SlotState::Written(identity) = &stage.state else {
            return Err(FileError::Io);
        };
        if self.references.get(&slot.reference) != Some(&stage.slot_path)
            || self.identities.get(&stage.slot_path) != Some(identity)
        {
            return Err(FileError::Io);
        }
        Ok(Some(save::PreparedFile {
            reference: slot.reference.clone(),
            identity: identity.clone(),
            location_reference: slot.location_reference.clone(),
        }))
    }

    fn discard_sibling_stage(&mut self, slot: &save::StageSlot) -> Result<(), FileError> {
        let owned = self.inspect_sibling_stage(slot)?;
        if owned.is_some()
            && self
                .read_only
                .contains(&self.staged_siblings[&slot.reference].slot_path)
        {
            return Err(FileError::PermissionDenied);
        }
        self.retire_staged_slot(&slot.reference);
        Ok(())
    }

    fn publish_file_if_unchanged(
        &mut self,
        target: &str,
        expected: &save::FileVersion,
        prepared: &save::PreparedFile,
        prepared_digest: &[u8; 32],
    ) -> save::Publication {
        use save::Publication;
        self.publish_attempts += 1;
        if self.conditional_unsupported {
            return Publication::Unsupported;
        }
        let Some(path) = self.reference_locations.get(target).cloned() else {
            return Publication::NotPublished(FileError::PermissionDenied);
        };
        if self.fail_writes || self.read_only.contains(&path) {
            return Publication::NotPublished(FileError::PermissionDenied);
        }
        let slot = save::StageSlot {
            reference: prepared.reference.clone(),
            location_reference: prepared.location_reference.clone(),
        };
        match self.inspect_sibling_stage(&slot) {
            Ok(Some(staged)) if &staged == prepared => {}
            Ok(Some(_)) => return Publication::NotPublished(FileError::Io),
            Ok(None) => return Publication::NotPublished(FileError::NotFound),
            Err(error) => return Publication::NotPublished(error),
        }
        let stage = &self.staged_siblings[&prepared.reference];
        let bytes = &self.files[&stage.slot_path];
        if stage.target_path != path
            || stage.location_reference != target
            || &save::FileVersion::observed(prepared.identity.clone(), bytes).digest
                != prepared_digest
        {
            return Publication::NotPublished(FileError::Io);
        }
        let Some(original_bytes) = self.files.get(&path) else {
            return Publication::NotPublished(FileError::NotFound);
        };
        let Some(original_identity) = self.identities.get(&path) else {
            return Publication::NotPublished(FileError::Io);
        };
        let observed = save::FileVersion::observed(original_identity.clone(), original_bytes);
        if &observed != expected {
            return Publication::ConditionFailed;
        }
        let Some(bytes) = self.retire_staged_slot(&prepared.reference) else {
            return Publication::NotPublished(FileError::Io);
        };
        self.files.insert(path.clone(), bytes);
        self.identities
            .insert(path.clone(), prepared.identity.clone());
        let reference = self.grant_location("ref", &path);
        if self.conditional_result_unknown {
            Publication::Unknown {
                reference: Some(reference),
            }
        } else {
            Publication::Published { reference }
        }
    }
}
