use super::workspace_save::{
    CredentialChangeView, CredentialKeyFileChangeView, CredentialKeyFileSelectionView,
    DraftSaveIssueView, SaveEventView,
};
use keeva_core::{FileError, Zeroizing, save};

impl From<save::Error> for DraftSaveIssueView {
    fn from(error: save::Error) -> Self {
        match error {
            save::Error::Busy => Self::Busy,
            save::Error::Unavailable => Self::Unavailable,
            save::Error::Stale => Self::Expired,
            save::Error::NoChanges => Self::NoChanges,
            save::Error::TitleRequired => Self::TitleRequired,
            save::Error::Conflict => Self::Conflict,
            save::Error::ExternalModification => Self::ExternalModification,
            save::Error::Read(FileError::NotFound) | save::Error::Publish(FileError::NotFound) => {
                Self::NotFound
            }
            save::Error::Read(FileError::AlreadyExists)
            | save::Error::Publish(FileError::AlreadyExists) => Self::AlreadyExists,
            save::Error::Read(FileError::PermissionDenied)
            | save::Error::Publish(FileError::PermissionDenied) => Self::PermissionDenied,
            save::Error::OutcomeUncertain
            | save::Error::Read(FileError::OutcomeUncertain)
            | save::Error::Publish(FileError::OutcomeUncertain) => Self::OutcomeUncertain,
            save::Error::Read(FileError::Unsupported)
            | save::Error::Publish(FileError::Unsupported) => Self::Unsupported,
            save::Error::Read(FileError::TooLarge) | save::Error::Publish(FileError::TooLarge) => {
                Self::Limit
            }
            save::Error::Read(_) => Self::ReadFailed,
            save::Error::Publish(_) => Self::WriteFailed,
            save::Error::Unsupported => Self::Unsupported,
            save::Error::Limit => Self::Limit,
            save::Error::Candidate => Self::Candidate,
            save::Error::ReadbackUnavailable => Self::ReadbackUnavailable,
            save::Error::Structure(issue) => {
                use keeva_core::structure::CommandError;
                match issue {
                    CommandError::WriteRestricted(_) => Self::Unavailable,
                    CommandError::Expired | CommandError::Missing => Self::Expired,
                    CommandError::NoChanges | CommandError::Empty => Self::NoChanges,
                    CommandError::Limit => Self::Limit,
                    _ => Self::Candidate,
                }
            }
            save::Error::HistoryConfirmationRequired => Self::Candidate,
            save::Error::HistoryUnavailable => Self::Expired,
            save::Error::SettingsInvalidName => Self::InvalidLibraryName,
            save::Error::SettingsInvalidHistoryLimit => Self::InvalidHistoryLimit,
            save::Error::SettingsConfirmationRequired => Self::ConfirmationRequired,
            save::Error::SettingsExpired => Self::Expired,
            save::Error::CredentialEmptyPassword => Self::EmptyCredential,
            save::Error::CredentialCurrentRequired => Self::CurrentCredentialRequired,
            save::Error::CredentialPasswordTooLong => Self::CredentialTooLong,
            save::Error::CredentialConfirmationMismatch => Self::CredentialConfirmationMismatch,
            save::Error::CredentialCurrentRejected => Self::CurrentCredentialRejected,
            save::Error::CredentialKeyFile => Self::CredentialKeyFileFailed,
            save::Error::CredentialSameFile => Self::CredentialSameFile,
            save::Error::CredentialExpired => Self::Expired,
        }
    }
}

impl From<DraftSaveIssueView> for save::Error {
    fn from(issue: DraftSaveIssueView) -> Self {
        match issue {
            DraftSaveIssueView::Busy => Self::Busy,
            DraftSaveIssueView::Unavailable => Self::Unavailable,
            DraftSaveIssueView::Expired => Self::Stale,
            DraftSaveIssueView::NoChanges => Self::NoChanges,
            DraftSaveIssueView::TitleRequired => Self::TitleRequired,
            DraftSaveIssueView::Conflict => Self::Conflict,
            DraftSaveIssueView::ExternalModification => Self::ExternalModification,
            DraftSaveIssueView::OutcomeUncertain => Self::OutcomeUncertain,
            DraftSaveIssueView::NotFound => Self::Read(FileError::NotFound),
            DraftSaveIssueView::PermissionDenied => Self::Read(FileError::PermissionDenied),
            DraftSaveIssueView::Unsupported => Self::Unsupported,
            DraftSaveIssueView::Limit => Self::Limit,
            DraftSaveIssueView::Candidate => Self::Candidate,
            DraftSaveIssueView::WriteFailed => Self::Publish(FileError::Io),
            DraftSaveIssueView::ReadFailed => Self::Read(FileError::Io),
            DraftSaveIssueView::ReadbackUnavailable => Self::ReadbackUnavailable,
            DraftSaveIssueView::InvalidLibraryName => Self::SettingsInvalidName,
            DraftSaveIssueView::InvalidHistoryLimit => Self::SettingsInvalidHistoryLimit,
            DraftSaveIssueView::ConfirmationRequired => Self::SettingsConfirmationRequired,
            DraftSaveIssueView::EmptyCredential => Self::CredentialEmptyPassword,
            DraftSaveIssueView::CurrentCredentialRequired => Self::CredentialCurrentRequired,
            DraftSaveIssueView::CredentialTooLong => Self::CredentialPasswordTooLong,
            DraftSaveIssueView::CredentialConfirmationMismatch => {
                Self::CredentialConfirmationMismatch
            }
            DraftSaveIssueView::CurrentCredentialRejected => Self::CredentialCurrentRejected,
            DraftSaveIssueView::CredentialKeyFileFailed => Self::CredentialKeyFile,
            DraftSaveIssueView::CredentialSameFile => Self::CredentialSameFile,
            DraftSaveIssueView::AlreadyExists => Self::Publish(FileError::AlreadyExists),
        }
    }
}

impl From<save::Event> for SaveEventView {
    fn from(event: save::Event) -> Self {
        match event {
            save::Event::Failed(issue) => Self::Failed {
                issue: issue.into(),
            },
            save::Event::Saved {
                entry,
                group,
                newly_created,
                group_changed,
                target_scope,
                clear_search,
                remember_scope,
            } => Self::Saved {
                entry_id: entry,
                group_id: group,
                newly_created,
                group_changed,
                target_scope: target_scope.into(),
                clear_search,
                remember_scope,
            },
            save::Event::WebTotpSaved {
                bind_id,
                entry,
                group,
            } => Self::WebTotpSaved {
                bind_id,
                entry_id: entry,
                group_id: group,
            },
            save::Event::StructureSaved {
                reference,
                action,
                entry,
                group,
            } => Self::StructureSaved {
                reference,
                action: action.into(),
                entry_id: entry,
                group_id: group,
            },
            save::Event::HistoryDeleted { entry, version } => Self::HistoryDeleted {
                entry_id: entry,
                version_id: version,
            },
            save::Event::LibrarySettingsSaved { reference } => {
                Self::LibrarySettingsSaved { reference }
            }
            save::Event::CredentialsSaved { reference } => Self::CredentialsSaved { reference },
            save::Event::ImportSaved {
                reference,
                imported_entries,
                imported_groups,
                target_group_id,
                target_group_name,
            } => Self::ImportSaved {
                reference,
                imported_entries,
                imported_groups,
                target_group_id,
                target_group_name,
            },
            save::Event::CredentialKeyFilePicked(file) => Self::CredentialKeyFilePicked {
                selection: CredentialKeyFileSelectionView {
                    reference: file.reference,
                    display_name: file.display_name,
                },
            },
            save::Event::CredentialKeyFileFailed(issue) => Self::CredentialKeyFileFailed {
                issue: issue.into(),
            },
            save::Event::PasskeyCreated {
                session_id,
                entry,
                group,
            } => Self::PasskeyCreated {
                session_id,
                entry_id: entry,
                group_id: group,
            },
            save::Event::RecentSaveFailed => Self::RecentSaveFailed,
        }
    }
}

impl TryFrom<CredentialChangeView> for save::CredentialChange {
    type Error = DraftSaveIssueView;

    fn try_from(change: CredentialChangeView) -> Result<Self, Self::Error> {
        let current_password = Zeroizing::new(change.current_password);
        let new_password = Zeroizing::new(change.new_password);
        let confirmation = Zeroizing::new(change.confirmation);
        let key_file = match change.key_file {
            CredentialKeyFileChangeView::Keep => save::CredentialKeyFileChange::Keep,
            CredentialKeyFileChangeView::Remove => save::CredentialKeyFileChange::Remove,
            CredentialKeyFileChangeView::Replace => save::CredentialKeyFileChange::Replace {
                reference: change
                    .picked_reference
                    .ok_or(DraftSaveIssueView::CredentialKeyFileFailed)?,
            },
        };
        Ok(Self {
            current_password,
            new_password,
            confirmation,
            key_file,
        })
    }
}
