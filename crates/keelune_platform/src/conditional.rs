//! Atomic file operations for an adapter that supports conditional publication.
use keelune_core::{Core, FileError, FileIdentity, FileResult, save};

use super::{FakePlatform, Platform, open_file_result};

impl FakePlatform {
    pub fn prepared_file_count(&self) -> usize {
        self.staged_siblings.len()
    }
}

pub trait ConditionalFilePlatform: Platform {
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
    pub(super) path: String,
    pub(super) version: save::FileVersion,
    pub(super) bytes: Vec<u8>,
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
        let location_reference = self.id("location");
        self.references
            .insert(location_reference.clone(), path.clone());
        self.staged_siblings.insert(
            reference.clone(),
            Staged {
                path,
                version: save::FileVersion::observed(identity.clone(), bytes),
                bytes: bytes.to_vec(),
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
        if self.conditional_unsupported {
            return Publication::Unsupported;
        }
        let Some(path) = self.references.get(target).cloned() else {
            return Publication::NotPublished(FileError::PermissionDenied);
        };
        if self.fail_writes || self.read_only.contains(&path) {
            return Publication::NotPublished(FileError::PermissionDenied);
        }
        if !self.files.contains_key(&path) {
            return Publication::NotPublished(FileError::NotFound);
        }
        let observed = self
            .identities
            .get(&path)
            .zip(self.files.get(&path))
            .map(|(identity, bytes)| save::FileVersion::observed(identity.clone(), bytes));
        if observed.as_ref() != Some(expected) {
            return Publication::ConditionFailed;
        }
        let Some(stage) = self.staged_siblings.get(&prepared.reference) else {
            return Publication::NotPublished(FileError::NotFound);
        };
        if stage.path != path
            || stage.version.identity != prepared.identity
            || &stage.version.digest != prepared_digest
        {
            return Publication::NotPublished(FileError::Io);
        }
        let Some(stage) = self.staged_siblings.remove(&prepared.reference) else {
            return Publication::NotPublished(FileError::Io);
        };
        self.files.insert(path.clone(), stage.bytes);
        self.identities.insert(path.clone(), stage.version.identity);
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
            .is_some_and(|stage| stage.version.identity == prepared.identity)
        {
            self.staged_siblings.remove(&prepared.reference);
        }
    }
}
