//! Workspace save commands and projections. Core owns publication and verification.
use keelune_core::{FileError, draft::Revision, save};
use zeroize::Zeroizing;

use super::session::{ReplyView, core};
use super::workspace_structure::{
    StructureActionView, StructureDecisionView, StructureUndoDirectionView,
};

#[derive(Clone, Copy)]
pub enum DraftSaveIssueView {
    Busy,
    Unavailable,
    Expired,
    NoChanges,
    TitleRequired,
    Conflict,
    ExternalModification,
    OutcomeUncertain,
    NotFound,
    PermissionDenied,
    Unsupported,
    Limit,
    Candidate,
    WriteFailed,
    ReadFailed,
    ReadbackUnavailable,
    InvalidLibraryName,
    InvalidHistoryLimit,
    ConfirmationRequired,
    EmptyCredential,
    CredentialTooLong,
    CredentialConfirmationMismatch,
    CurrentCredentialRejected,
    CredentialKeyFileFailed,
    CredentialSameFile,
    AlreadyExists,
}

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
                use keelune_core::structure::CommandError;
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
            save::Error::CredentialPasswordTooLong => Self::CredentialTooLong,
            save::Error::CredentialConfirmationMismatch => Self::CredentialConfirmationMismatch,
            save::Error::CredentialCurrentRejected => Self::CurrentCredentialRejected,
            save::Error::CredentialKeyFile => Self::CredentialKeyFileFailed,
            save::Error::CredentialSameFile => Self::CredentialSameFile,
            save::Error::CredentialExpired => Self::Expired,
        }
    }
}

impl DraftSaveIssueView {
    /// 可以重试保存，或仅重试读回核对。
    fn retryable(self) -> bool {
        matches!(
            self,
            Self::WriteFailed | Self::ReadFailed | Self::ReadbackUnavailable
        )
    }

    /// 重试无意义，保存入口须停用，直到用户处理外部修改或版本冲突。
    fn blocks_save(self) -> bool {
        matches!(
            self,
            Self::ExternalModification | Self::Conflict | Self::OutcomeUncertain
        )
    }
}

/// 该保存错误是否提供「重试保存」。判定只在 Rust，UI 不按枚举自行推断。
#[flutter_rust_bridge::frb(sync)]
pub fn draft_save_issue_retryable(issue: DraftSaveIssueView) -> bool {
    issue.retryable()
}

/// 该保存错误是否阻断继续保存。
#[flutter_rust_bridge::frb(sync)]
pub fn draft_save_issue_blocks_save(issue: DraftSaveIssueView) -> bool {
    issue.blocks_save()
}

pub enum SaveBlockKindView {
    ExternalModification,
    OutcomeUncertain,
}

#[flutter_rust_bridge::frb(sync)]
pub fn save_block_kind() -> Option<SaveBlockKindView> {
    core().save_block_kind().map(|kind| match kind {
        save::SaveBlockKind::ExternalModification => SaveBlockKindView::ExternalModification,
        save::SaveBlockKind::OutcomeUncertain => SaveBlockKindView::OutcomeUncertain,
    })
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_reload_after_save_block(session: String) -> Result<ReplyView, DraftSaveIssueView> {
    Ok(core().reload_after_save_block(&session)?.into())
}

/// Retry only the authenticated readback of one unresolved web TOTP bind.
/// Core never writes again. A wrong bind id returns `Expired`.
#[flutter_rust_bridge::frb(sync)]
pub fn workspace_retry_web_totp_readback(
    session: String,
    bind_id: String,
) -> Result<ReplyView, DraftSaveIssueView> {
    Ok(core().retry_web_totp_readback(&session, &bind_id)?.into())
}

pub struct CredentialKeyFileSelectionView {
    pub reference: u64,
    pub display_name: String,
}

pub enum SaveEventView {
    Failed {
        issue: DraftSaveIssueView,
    },
    Saved {
        entry_id: String,
        group_id: String,
    },
    WebTotpSaved {
        bind_id: String,
        entry_id: String,
        group_id: String,
    },
    StructureSaved {
        reference: u64,
        action: StructureActionView,
        entry_id: Option<String>,
        group_id: Option<String>,
    },
    HistoryDeleted {
        entry_id: String,
        version_id: String,
    },
    LibrarySettingsSaved {
        reference: u64,
    },
    CredentialsSaved {
        reference: u64,
    },
    CredentialKeyFilePicked {
        selection: CredentialKeyFileSelectionView,
    },
    CredentialKeyFileFailed {
        issue: DraftSaveIssueView,
    },
    RecentSaveFailed,
}

impl From<save::Event> for SaveEventView {
    fn from(event: save::Event) -> Self {
        match event {
            save::Event::Failed(issue) => Self::Failed {
                issue: issue.into(),
            },
            save::Event::Saved { entry, group } => Self::Saved {
                entry_id: entry,
                group_id: group,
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
            save::Event::CredentialKeyFilePicked(file) => Self::CredentialKeyFilePicked {
                selection: CredentialKeyFileSelectionView {
                    reference: file.reference,
                    display_name: file.display_name,
                },
            },
            save::Event::CredentialKeyFileFailed(issue) => Self::CredentialKeyFileFailed {
                issue: issue.into(),
            },
            save::Event::RecentSaveFailed => Self::RecentSaveFailed,
        }
    }
}

pub fn workspace_save_draft(
    session: String,
    revision: String,
) -> Result<ReplyView, DraftSaveIssueView> {
    let revision = Revision::from_reference(&revision).ok_or(DraftSaveIssueView::Expired)?;
    Ok(core().request_draft_save(&session, &revision)?.into())
}

pub fn workspace_commit_structure(
    session: String,
    reference: u64,
    decision: StructureDecisionView,
) -> Result<ReplyView, DraftSaveIssueView> {
    Ok(core()
        .request_structure_save(
            &session,
            reference,
            keelune_core::structure::Decision {
                confirmed: decision.confirmed,
                destination: decision.destination.as_deref(),
            },
        )?
        .into())
}

pub fn workspace_delete_history(
    session: String,
    entry_id: String,
    version_id: String,
    confirmed: bool,
) -> Result<ReplyView, DraftSaveIssueView> {
    Ok(core()
        .request_history_deletion(&session, &entry_id, &version_id, confirmed)?
        .into())
}

pub fn workspace_undo_structure(
    session: String,
    reference: u64,
    direction: StructureUndoDirectionView,
) -> Result<ReplyView, DraftSaveIssueView> {
    Ok(core()
        .request_structure_undo(&session, reference, direction.into())?
        .into())
}

pub struct LibrarySettingsView {
    pub name: Option<String>,
    pub history_enabled: bool,
    pub history_max_items: Option<i64>,
    pub history_max_size: Option<i64>,
    pub recycle_enabled: bool,
    pub pending_settings_readback: Option<u64>,
    pub pending_credentials_readback: Option<u64>,
}

pub struct LibrarySettingsEditView {
    pub name: Option<String>,
    pub history_enabled: Option<bool>,
    pub history_max_items: Option<i64>,
    pub history_max_size: Option<i64>,
    pub recycle_enabled: Option<bool>,
}

pub struct LibrarySettingsPreviewView {
    pub reference: u64,
    pub affected_entries: u64,
    pub removed_versions: u64,
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_library_settings(
    session: String,
) -> Result<LibrarySettingsView, DraftSaveIssueView> {
    let settings = core().library_settings(&session)?;
    Ok(LibrarySettingsView {
        name: settings.name,
        history_enabled: settings.history_enabled,
        history_max_items: settings.history_max_items,
        history_max_size: settings.history_max_size,
        recycle_enabled: settings.recycle_enabled,
        pending_settings_readback: settings.pending_settings_readback,
        pending_credentials_readback: settings.pending_credentials_readback,
    })
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_preview_library_settings(
    session: String,
    edit: LibrarySettingsEditView,
) -> Result<LibrarySettingsPreviewView, DraftSaveIssueView> {
    let preview = core().preview_library_settings(
        &session,
        save::LibrarySettingsEdit {
            name: edit.name,
            history_enabled: edit.history_enabled,
            history_max_items: edit.history_max_items,
            history_max_size: edit.history_max_size,
            recycle_enabled: edit.recycle_enabled,
        },
    )?;
    Ok(LibrarySettingsPreviewView {
        reference: preview.reference,
        affected_entries: preview.affected_entries,
        removed_versions: preview.removed_versions,
    })
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_cancel_library_settings(
    session: String,
    reference: u64,
) -> Result<(), DraftSaveIssueView> {
    Ok(core().cancel_library_settings_preview(&session, reference)?)
}

pub fn workspace_save_library_settings(
    session: String,
    reference: u64,
    confirmed: bool,
) -> Result<ReplyView, DraftSaveIssueView> {
    Ok(core()
        .request_library_settings_save(&session, reference, confirmed)?
        .into())
}

#[derive(Clone, Copy)]
pub enum CredentialKeyFileChangeView {
    Keep,
    Remove,
    Replace,
}

pub struct CredentialChangeView {
    pub current_password: String,
    pub new_password: String,
    pub confirmation: String,
    pub key_file: CredentialKeyFileChangeView,
    pub picked_reference: Option<u64>,
}

pub struct CredentialSaveRequestView {
    pub reference: u64,
    pub reply: ReplyView,
}

pub fn workspace_change_credentials(
    session: String,
    change: CredentialChangeView,
) -> Result<CredentialSaveRequestView, DraftSaveIssueView> {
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
    let request = core().request_credentials_save(
        &session,
        save::CredentialChange {
            current_password,
            new_password,
            confirmation,
            key_file,
        },
    )?;
    Ok(CredentialSaveRequestView {
        reference: request.reference,
        reply: request.reply.into(),
    })
}

pub fn workspace_retry_credentials_readback(
    session: String,
    reference: u64,
) -> Result<ReplyView, DraftSaveIssueView> {
    Ok(core()
        .retry_credentials_readback(&session, reference)?
        .into())
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_pick_credential_key_file(
    session: String,
) -> Result<ReplyView, DraftSaveIssueView> {
    Ok(core().pick_credential_key_file(&session)?.into())
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_generate_credential_key_file(
    session: String,
) -> Result<ReplyView, DraftSaveIssueView> {
    Ok(core().generate_credential_key_file(&session)?.into())
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_clear_credential_key_file(
    session: String,
    reference: u64,
) -> Result<ReplyView, DraftSaveIssueView> {
    Ok(core()
        .clear_credential_key_file(&session, reference)?
        .into())
}

#[cfg(test)]
mod tests {
    use super::DraftSaveIssueView as Issue;
    use super::{draft_save_issue_blocks_save, draft_save_issue_retryable};

    const ALL: [Issue; 26] = [
        Issue::Busy,
        Issue::Unavailable,
        Issue::Expired,
        Issue::NoChanges,
        Issue::TitleRequired,
        Issue::Conflict,
        Issue::ExternalModification,
        Issue::OutcomeUncertain,
        Issue::NotFound,
        Issue::PermissionDenied,
        Issue::Unsupported,
        Issue::Limit,
        Issue::Candidate,
        Issue::WriteFailed,
        Issue::ReadFailed,
        Issue::ReadbackUnavailable,
        Issue::InvalidLibraryName,
        Issue::InvalidHistoryLimit,
        Issue::ConfirmationRequired,
        Issue::EmptyCredential,
        Issue::CredentialTooLong,
        Issue::CredentialConfirmationMismatch,
        Issue::CurrentCredentialRejected,
        Issue::CredentialKeyFileFailed,
        Issue::CredentialSameFile,
        Issue::AlreadyExists,
    ];

    #[test]
    fn only_unwritten_or_unconfirmed_failures_offer_a_retry() {
        for issue in [
            Issue::WriteFailed,
            Issue::ReadFailed,
            Issue::ReadbackUnavailable,
        ] {
            assert!(draft_save_issue_retryable(issue));
        }
        let others = ALL.iter().filter(|issue| {
            !matches!(
                issue,
                Issue::WriteFailed | Issue::ReadFailed | Issue::ReadbackUnavailable
            )
        });
        for issue in others {
            assert!(!draft_save_issue_retryable(*issue));
        }
    }

    #[test]
    fn web_totp_saved_event_keeps_bind_identity_and_plain_saved_stays_plain() {
        use super::SaveEventView as View;
        use keelune_core::save::Event;
        let bound = View::from(Event::WebTotpSaved {
            bind_id: "synthetic-bind".into(),
            entry: "synthetic-entry".into(),
            group: "synthetic-group".into(),
        });
        assert!(matches!(
            bound,
            View::WebTotpSaved { bind_id, entry_id, group_id }
                if bind_id == "synthetic-bind"
                    && entry_id == "synthetic-entry"
                    && group_id == "synthetic-group"
        ));
        let plain = View::from(Event::Saved {
            entry: "synthetic-entry".into(),
            group: "synthetic-group".into(),
        });
        assert!(matches!(plain, View::Saved { .. }));
    }

    #[test]
    fn external_change_and_version_conflict_block_saving_and_never_retry() {
        for issue in [
            Issue::ExternalModification,
            Issue::Conflict,
            Issue::OutcomeUncertain,
        ] {
            assert!(draft_save_issue_blocks_save(issue));
            assert!(!draft_save_issue_retryable(issue));
        }
        for issue in ALL.iter().filter(|issue| {
            !matches!(
                issue,
                Issue::ExternalModification | Issue::Conflict | Issue::OutcomeUncertain
            )
        }) {
            assert!(!draft_save_issue_blocks_save(*issue));
        }
    }
}
