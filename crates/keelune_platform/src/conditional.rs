//! Atomic file operations for an adapter that supports conditional publication.
use std::path::Path;

use keelune_core::{Core, FileError, FileIdentity, FileResult, save};

use super::{FakePlatform, Platform, open_file_result};

impl FakePlatform {
    pub fn prepared_file_count(&self) -> usize {
        self.staged_siblings.len()
    }

    pub fn publish_attempt_count(&self) -> usize {
        self.publish_attempts
    }

    fn take_staged_slot(&mut self, reference: &str) -> Option<(FileIdentity, Vec<u8>)> {
        let stage = self.staged_siblings.remove(reference)?;
        self.references.remove(reference);
        if self.identities.get(&stage.slot_path) != Some(&stage.identity) {
            return None;
        }
        self.identities.remove(&stage.slot_path);
        self.files
            .remove(&stage.slot_path)
            .map(|bytes| (stage.identity, bytes))
    }
}

pub trait ConditionalFilePlatform: Platform {
    /// The prepared reference opens the staged file. Its location reference always
    /// opens the current object at the intended destination, including after replacement.
    fn stage_sibling(
        &mut self,
        target: &str,
        bytes: &[u8],
    ) -> Result<save::PreparedFile, FileError>;
    fn publish_file_if_unchanged(
        &mut self,
        target: &str,
        expected: &save::FileVersion,
        prepared: &save::PreparedFile,
        prepared_digest: &[u8; 32],
    ) -> save::Publication;
    /// Discard the staged object only. A consumed staging reference cannot remove a published file.
    fn discard_prepared(&mut self, prepared: &save::PreparedFile);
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
        Effect::Stage { token, reference } => match core.claim_save_effect(token) {
            Some(Claim::Stage(bytes)) => Outcome::Staged {
                token,
                result: platform.stage_sibling(&reference, &bytes),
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
        Effect::Discard { prepared } => {
            platform.discard_prepared(&prepared);
            return save::Reply::default();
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
    identity: FileIdentity,
}

impl ConditionalFilePlatform for FakePlatform {
    fn stage_sibling(
        &mut self,
        target: &str,
        bytes: &[u8],
    ) -> Result<save::PreparedFile, FileError> {
        if self.fail_staging {
            return Err(FileError::Io);
        }
        let path = self
            .references
            .get(target)
            .cloned()
            .ok_or(FileError::NotFound)?;
        if self.read_only.contains(&path) {
            return Err(FileError::PermissionDenied);
        }
        let identity = FileIdentity {
            scope: "fixture".into(),
            value: self.id("object"),
        };
        let reference = self.id("prepared");
        let slot_path = Path::new(&path)
            .with_file_name(format!(".{reference}"))
            .into_os_string()
            .into_string()
            .map_err(|_| FileError::Io)?;
        if self.files.contains_key(&slot_path) {
            return Err(FileError::Io);
        }
        let location_reference = self.id("location");
        self.references
            .insert(location_reference.clone(), path.clone());
        self.references.insert(reference.clone(), slot_path.clone());
        self.files.insert(slot_path.clone(), bytes.to_vec());
        self.identities.insert(slot_path.clone(), identity.clone());
        self.staged_siblings.insert(
            reference.clone(),
            Staged {
                target_path: path,
                slot_path,
                identity: identity.clone(),
            },
        );
        Ok(save::PreparedFile {
            reference,
            identity,
            location_reference,
        })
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
        let Some(path) = self.references.get(target).cloned() else {
            return Publication::NotPublished(FileError::PermissionDenied);
        };
        if self.fail_writes || self.read_only.contains(&path) {
            return Publication::NotPublished(FileError::PermissionDenied);
        }
        let Some(stage) = self.staged_siblings.get(&prepared.reference) else {
            return Publication::NotPublished(FileError::NotFound);
        };
        let Some(bytes) = self.files.get(&stage.slot_path) else {
            return Publication::NotPublished(FileError::NotFound);
        };
        if stage.target_path != path
            || stage.identity != prepared.identity
            || self.references.get(&prepared.reference) != Some(&stage.slot_path)
            || self.references.get(&prepared.location_reference) != Some(&path)
            || self.identities.get(&stage.slot_path) != Some(&stage.identity)
            || &save::FileVersion::observed(stage.identity.clone(), bytes).digest != prepared_digest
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
        let Some((identity, bytes)) = self.take_staged_slot(&prepared.reference) else {
            return Publication::NotPublished(FileError::Io);
        };
        self.files.insert(path.clone(), bytes);
        self.identities.insert(path.clone(), identity);
        let reference = self.id("ref");
        self.references.insert(reference.clone(), path);
        if self.conditional_result_unknown {
            Publication::Unknown {
                reference: Some(reference),
            }
        } else {
            Publication::Published { reference }
        }
    }

    fn discard_prepared(&mut self, prepared: &save::PreparedFile) {
        if self
            .staged_siblings
            .get(&prepared.reference)
            .is_some_and(|stage| stage.identity == prepared.identity)
        {
            self.take_staged_slot(&prepared.reference);
        }
    }
}
