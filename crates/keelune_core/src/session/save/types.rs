//! Rust command boundary for a host that can conditionally publish a file.
use std::fmt;

use sha2::{Digest, Sha256};
use zeroize::Zeroizing;

use super::super::{FileError, FileIdentity, FileResult, Token, structure};

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FileVersion {
    pub identity: FileIdentity,
    pub digest: [u8; 32],
}

impl FileVersion {
    pub fn observed(identity: FileIdentity, bytes: &[u8]) -> Self {
        Self {
            identity,
            digest: Sha256::digest(bytes).into(),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PreparedFile {
    pub reference: String,
    pub identity: FileIdentity,
    pub location_reference: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct StageSlot {
    pub reference: String,
    pub location_reference: String,
}

#[derive(Debug, PartialEq, Eq)]
pub enum Error {
    Busy,
    Unavailable,
    Stale,
    NoChanges,
    TitleRequired,
    Conflict,
    ExternalModification,
    Read(FileError),
    Unsupported,
    Limit,
    Candidate,
    Stage,
    Publish(FileError),
    ReadbackUnavailable,
    RecoveryPending,
    RecoveryStorage,
    Structure(structure::CommandError),
    HistoryConfirmationRequired,
    HistoryUnavailable,
    SettingsInvalidName,
    SettingsInvalidHistoryLimit,
    SettingsConfirmationRequired,
    SettingsExpired,
    CredentialEmptyPassword,
    CredentialPasswordTooLong,
    CredentialConfirmationMismatch,
    CredentialCurrentRejected,
    CredentialKeyFile,
    CredentialSameFile,
    CredentialExpired,
}

#[derive(Debug, PartialEq, Eq)]
pub enum Event {
    Failed(Error),
    Saved {
        entry: String,
        group: String,
    },
    StructureSaved {
        reference: Token,
        action: structure::Action,
        entry: Option<String>,
        group: Option<String>,
    },
    HistoryDeleted {
        entry: String,
        version: String,
    },
    LibrarySettingsSaved {
        reference: Token,
    },
    CredentialsSaved {
        reference: Token,
    },
    RecentSaveFailed,
    RecoveryCompleted {
        access: super::super::Reply,
    },
    RecoveryHeld(RecoveryHold),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RecoveryHold {
    Busy,
    Unavailable,
    Storage,
    StageUnavailable,
    CandidateAuthentication,
    TargetConflict,
    ReadbackUnavailable,
}

#[derive(Debug, PartialEq, Eq)]
pub struct CredentialRecoveryChallenge {
    pub reference: Token,
    pub original_key_file_name: Option<String>,
    pub busy: bool,
    pub issue: Option<RecoveryHold>,
}

pub enum RecoveryKeyFile {
    None,
    Original,
    Selected { reference: Token },
}

#[derive(PartialEq, Eq)]
pub enum Effect {
    BeginAccess {
        token: Token,
        reference: String,
    },
    OpenFile {
        token: Token,
        lease: String,
    },
    EndAccess {
        lease: String,
    },
    PlanStage {
        token: Token,
        reference: String,
        operation_id: String,
    },
    Stage {
        token: Token,
        reference: String,
    },
    RecoverStage {
        token: Token,
        slot: StageSlot,
    },
    DiscardStage {
        token: Token,
        slot: StageSlot,
    },
    Publish {
        token: Token,
        reference: String,
        expected: FileVersion,
        prepared: PreparedFile,
        prepared_digest: [u8; 32],
    },
    ReleaseReference {
        reference: String,
    },
}

impl fmt::Debug for Effect {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            Self::BeginAccess { .. } => "BeginAccess",
            Self::OpenFile { .. } => "OpenFile",
            Self::EndAccess { .. } => "EndAccess",
            Self::PlanStage { .. } => "PlanStage",
            Self::Stage { .. } => "Stage",
            Self::RecoverStage { .. } => "RecoverStage",
            Self::DiscardStage { .. } => "DiscardStage",
            Self::Publish { .. } => "Publish",
            Self::ReleaseReference { .. } => "ReleaseReference",
        })
    }
}

pub enum Claim {
    Perform,
    Stage(Zeroizing<Vec<u8>>),
}

pub enum Outcome {
    Access {
        token: Token,
        result: FileResult,
    },
    StagePlanned {
        token: Token,
        result: Result<StageSlot, FileError>,
    },
    Staged {
        token: Token,
        result: Result<PreparedFile, FileError>,
    },
    StageRecovered {
        token: Token,
        result: Result<Option<PreparedFile>, FileError>,
    },
    StageDiscarded {
        token: Token,
        result: Result<(), FileError>,
    },
    Published {
        token: Token,
        result: Publication,
    },
    Skipped {
        token: Token,
    },
}

#[derive(Debug, PartialEq, Eq)]
pub enum Publication {
    Published {
        reference: String,
    },
    /// The target exists but its identity or bytes differ from the expectation.
    ConditionFailed,
    Unsupported,
    NotPublished(FileError),
    Unknown {
        reference: Option<String>,
    },
}

impl Outcome {
    pub(super) fn token(&self) -> Token {
        match self {
            Self::Access { token, .. }
            | Self::StagePlanned { token, .. }
            | Self::Staged { token, .. }
            | Self::StageRecovered { token, .. }
            | Self::StageDiscarded { token, .. }
            | Self::Published { token, .. }
            | Self::Skipped { token } => *token,
        }
    }
}

#[derive(Default)]
pub struct Reply {
    pub effects: Vec<Effect>,
    pub events: Vec<Event>,
}

impl Reply {
    /// 本次回执是否改变了其他窗口可见的状态，需要通知它们刷新。
    /// 保存成功、待核对记录、外部修改冲突会改变可见状态。其余失败和收尾事件不会。
    pub fn changed(&self) -> bool {
        self.events.iter().any(|event| {
            matches!(
                event,
                Event::Saved { .. }
                    | Event::StructureSaved { .. }
                    | Event::HistoryDeleted { .. }
                    | Event::LibrarySettingsSaved { .. }
                    | Event::CredentialsSaved { .. }
                    | Event::RecoveryHeld(_)
                    | Event::Failed(Error::ExternalModification)
            )
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn reply(events: Vec<Event>) -> Reply {
        Reply {
            effects: Vec::new(),
            events,
        }
    }

    #[test]
    fn saved_results_and_external_change_notify_other_windows() {
        assert!(
            reply(vec![Event::Saved {
                entry: "e".into(),
                group: "g".into(),
            }])
            .changed()
        );
        assert!(reply(vec![Event::Failed(Error::ExternalModification)]).changed());
    }

    #[test]
    fn ordinary_failures_and_empty_replies_do_not_notify() {
        assert!(!reply(Vec::new()).changed());
        assert!(!reply(vec![Event::Failed(Error::Busy)]).changed());
        assert!(!reply(vec![Event::RecentSaveFailed]).changed());
    }
}
