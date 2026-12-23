//! Public save errors and events routed through the shared session reply.
use sha2::{Digest, Sha256};

use super::super::{FileError, FileIdentity, Token, structure, workspace};

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FileVersion {
    pub identity: FileIdentity,
    pub digest: [u8; 32],
    pub remote_version: Option<crate::remote::RemoteVersion>,
}

impl FileVersion {
    pub fn observed(identity: FileIdentity, bytes: &[u8]) -> Self {
        Self {
            identity,
            digest: Sha256::digest(bytes).into(),
            remote_version: None,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SaveBlockKind {
    ExternalModification,
    Conflict,
    OutcomeUncertain,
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
    OutcomeUncertain,
    Read(FileError),
    Unsupported,
    Limit,
    Candidate,
    Publish(FileError),
    ReadbackUnavailable,
    Structure(structure::CommandError),
    HistoryConfirmationRequired,
    HistoryUnavailable,
    SettingsInvalidName,
    SettingsInvalidHistoryLimit,
    SettingsConfirmationRequired,
    SettingsExpired,
    CredentialEmptyPassword,
    CredentialCurrentRequired,
    CredentialPasswordTooLong,
    CredentialConfirmationMismatch,
    CredentialCurrentRejected,
    CredentialKeyFile,
    CredentialSameFile,
    CredentialExpired,
}

impl Error {
    /// Whether retrying the save (or readback verification) can resolve this error.
    pub fn is_retryable(&self) -> bool {
        matches!(
            self,
            Self::Read(FileError::InvalidReference | FileError::Io | FileError::Unexpected)
                | Self::Publish(FileError::InvalidReference | FileError::Io)
                | Self::ReadbackUnavailable
        )
    }

    /// Whether continuing to save must remain blocked until external changes or uncertain outcomes are resolved.
    pub fn blocks_save(&self) -> bool {
        matches!(
            self,
            Self::ExternalModification
                | Self::Conflict
                | Self::OutcomeUncertain
                | Self::Read(FileError::OutcomeUncertain)
                | Self::Publish(FileError::OutcomeUncertain)
        )
    }
}

#[derive(Debug, PartialEq, Eq)]
pub enum Event {
    Failed(Error),
    WebTotpSaved {
        bind_id: String,
        entry: String,
        group: String,
    },
    PasskeyCreated {
        session_id: String,
        entry: String,
        group: String,
    },
    Saved {
        entry: String,
        group: String,
        newly_created: bool,
        group_changed: bool,
        target_scope: workspace::Scope,
        clear_search: bool,
        remember_scope: bool,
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
    ImportSaved {
        reference: Token,
        imported_entries: u64,
        imported_groups: u64,
        target_group_id: String,
        target_group_name: String,
    },
    CredentialKeyFilePicked(super::CredentialKeyFileSelection),
    CredentialKeyFileFailed(Error),
    RecentSaveFailed,
}

impl Event {
    pub(in crate::session) fn changes_visible_state(&self) -> bool {
        matches!(
            self,
            Self::Saved { .. }
                | Self::WebTotpSaved { .. }
                | Self::PasskeyCreated { .. }
                | Self::StructureSaved { .. }
                | Self::HistoryDeleted { .. }
                | Self::LibrarySettingsSaved { .. }
                | Self::CredentialsSaved { .. }
                | Self::ImportSaved { .. }
                | Self::Failed(
                    Error::ExternalModification | Error::Conflict | Error::OutcomeUncertain,
                )
        )
    }
}
