//! Workspace save commands and projections. Core owns publication and verification.
use keeva_core::{draft::Revision, save};

use super::session::core;
use super::ui::{CommandResultView, dispatch_reply, dispatch_reply_wait};
use super::workspace::BrowseScopeView;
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
    CurrentCredentialRequired,
    CredentialTooLong,
    CredentialConfirmationMismatch,
    CurrentCredentialRejected,
    CredentialKeyFileFailed,
    CredentialSameFile,
    AlreadyExists,
}

/// 该保存错误是否提供「重试保存」。判定只在 Rust，UI 不按枚举自行推断。
#[flutter_rust_bridge::frb(sync)]
pub fn draft_save_issue_retryable(issue: DraftSaveIssueView) -> bool {
    save::Error::from(issue).is_retryable()
}

#[flutter_rust_bridge::frb(sync)]
pub fn draft_save_issue_blocks_save(issue: DraftSaveIssueView) -> bool {
    save::Error::from(issue).blocks_save()
}

pub enum SaveBlockKindView {
    ExternalModification,
    Conflict,
    OutcomeUncertain,
}

#[flutter_rust_bridge::frb(sync)]
pub fn save_block_kind() -> Option<SaveBlockKindView> {
    core().save_block_kind().map(|kind| match kind {
        save::SaveBlockKind::ExternalModification => SaveBlockKindView::ExternalModification,
        save::SaveBlockKind::Conflict => SaveBlockKindView::Conflict,
        save::SaveBlockKind::OutcomeUncertain => SaveBlockKindView::OutcomeUncertain,
    })
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_reload_after_save_block(
    session: String,
) -> Result<CommandResultView, DraftSaveIssueView> {
    Ok(dispatch_reply(core().reload_after_save_block(&session)?))
}

/// Retry only the authenticated readback of one unresolved web TOTP bind.
/// Core never writes again. A wrong bind id returns `Expired`.
#[flutter_rust_bridge::frb(sync)]
pub fn workspace_retry_web_totp_readback(
    session: String,
    bind_id: String,
) -> Result<CommandResultView, DraftSaveIssueView> {
    Ok(dispatch_reply(
        core().retry_web_totp_readback(&session, &bind_id)?,
    ))
}

#[derive(Clone)]
pub struct CredentialKeyFileSelectionView {
    pub reference: u64,
    pub display_name: Option<String>,
}

#[derive(Clone)]
pub enum SaveEventView {
    Failed {
        issue: DraftSaveIssueView,
    },
    Saved {
        entry_id: String,
        group_id: String,
        newly_created: bool,
        group_changed: bool,
        target_scope: BrowseScopeView,
        clear_search: bool,
        remember_scope: bool,
    },
    WebTotpSaved {
        bind_id: String,
        entry_id: String,
        group_id: String,
    },
    PasskeyCreated {
        session_id: String,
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
    ImportSaved {
        reference: u64,
        imported_entries: u64,
        imported_groups: u64,
        target_group_id: String,
        target_group_name: String,
    },
    CredentialKeyFilePicked {
        selection: CredentialKeyFileSelectionView,
    },
    CredentialKeyFileFailed {
        issue: DraftSaveIssueView,
    },
    RecentSaveFailed,
}

pub fn workspace_save_draft(
    session: String,
    revision: String,
) -> Result<CommandResultView, DraftSaveIssueView> {
    let revision = Revision::from_reference(&revision).ok_or(DraftSaveIssueView::Expired)?;
    Ok(dispatch_reply_wait(
        core().request_draft_save(&session, &revision)?,
    ))
}

pub fn workspace_commit_structure(
    session: String,
    reference: u64,
    decision: StructureDecisionView,
) -> Result<CommandResultView, DraftSaveIssueView> {
    Ok(dispatch_reply_wait(core().request_structure_save(
        &session,
        reference,
        keeva_core::structure::Decision {
            confirmed: decision.confirmed,
            destination: decision.destination.as_deref(),
        },
    )?))
}

pub fn workspace_delete_history(
    session: String,
    entry_id: String,
    version_id: String,
    confirmed: bool,
) -> Result<CommandResultView, DraftSaveIssueView> {
    Ok(dispatch_reply_wait(core().request_history_deletion(
        &session,
        &entry_id,
        &version_id,
        confirmed,
    )?))
}

pub fn workspace_undo_structure(
    session: String,
    reference: u64,
    direction: StructureUndoDirectionView,
) -> Result<CommandResultView, DraftSaveIssueView> {
    Ok(dispatch_reply_wait(core().request_structure_undo(
        &session,
        reference,
        direction.into(),
    )?))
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
) -> Result<CommandResultView, DraftSaveIssueView> {
    Ok(dispatch_reply_wait(core().request_library_settings_save(
        &session, reference, confirmed,
    )?))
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
    pub result: CommandResultView,
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_validate_credentials(
    session: String,
    change: CredentialChangeView,
) -> Result<(), DraftSaveIssueView> {
    Ok(core().validate_credentials_change(&session, &change.try_into()?)?)
}

pub fn workspace_change_credentials(
    session: String,
    change: CredentialChangeView,
) -> Result<CredentialSaveRequestView, DraftSaveIssueView> {
    let request = core().request_credentials_save(&session, change.try_into()?)?;
    Ok(CredentialSaveRequestView {
        reference: request.reference,
        result: dispatch_reply_wait(request.reply),
    })
}

pub fn workspace_retry_credentials_readback(
    session: String,
    reference: u64,
) -> Result<CommandResultView, DraftSaveIssueView> {
    Ok(dispatch_reply_wait(
        core().retry_credentials_readback(&session, reference)?,
    ))
}

pub fn workspace_pick_credential_key_file(
    session: String,
) -> Result<CommandResultView, DraftSaveIssueView> {
    Ok(dispatch_reply_wait(
        core().pick_credential_key_file(&session)?,
    ))
}

pub fn workspace_generate_credential_key_file(
    session: String,
) -> Result<CommandResultView, DraftSaveIssueView> {
    Ok(dispatch_reply_wait(
        core().generate_credential_key_file(&session)?,
    ))
}

#[flutter_rust_bridge::frb(sync)]
pub fn format_history_count(count: Option<i64>) -> String {
    save::LibrarySettings::format_history_count(count)
}

#[flutter_rust_bridge::frb(sync)]
pub fn parse_history_count(input: String) -> Result<i64, DraftSaveIssueView> {
    save::LibrarySettings::parse_history_count(&input).map_err(Into::into)
}

#[flutter_rust_bridge::frb(sync)]
pub fn format_history_size_mib(bytes: i64) -> String {
    keeva_core::format_history_size_mib(bytes)
}

#[flutter_rust_bridge::frb(sync)]
pub fn parse_history_size_mib(text: String) -> Result<i64, DraftSaveIssueView> {
    keeva_core::parse_history_size_mib(&text).ok_or(DraftSaveIssueView::InvalidHistoryLimit)
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_clear_credential_key_file(
    session: String,
    reference: u64,
) -> Result<CommandResultView, DraftSaveIssueView> {
    Ok(dispatch_reply(
        core().clear_credential_key_file(&session, reference)?,
    ))
}

#[cfg(test)]
mod tests {
    use super::DraftSaveIssueView as Issue;
    use super::{draft_save_issue_blocks_save, draft_save_issue_retryable};

    const ALL: [Issue; 27] = [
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
        Issue::CurrentCredentialRequired,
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
        use keeva_core::save::Event;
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
        let passkey_created = View::from(Event::PasskeyCreated {
            session_id: "synthetic-session".into(),
            entry: "synthetic-entry".into(),
            group: "synthetic-group".into(),
        });
        assert!(matches!(
            passkey_created,
            View::PasskeyCreated { session_id, entry_id, group_id }
                if session_id == "synthetic-session"
                    && entry_id == "synthetic-entry"
                    && group_id == "synthetic-group"
        ));
        let plain = View::from(Event::Saved {
            entry: "synthetic-entry".into(),
            group: "synthetic-group".into(),
            newly_created: true,
            group_changed: false,
            target_scope: keeva_core::workspace::Scope::Group("synthetic-group".into()),
            clear_search: true,
            remember_scope: true,
        });
        assert!(matches!(
            plain,
            View::Saved {
                entry_id,
                group_id,
                newly_created: true,
                group_changed: false,
                target_scope,
                clear_search: true,
                remember_scope: true,
            } if entry_id == "synthetic-entry"
                && group_id == "synthetic-group"
                && target_scope.kind == super::super::workspace::ScopeKindView::Group
                && target_scope.value.as_deref() == Some("synthetic-group")
        ));
        let key_picked = View::from(Event::CredentialKeyFilePicked(
            keeva_core::save::CredentialKeyFileSelection {
                reference: 9,
                display_name: None,
            },
        ));
        assert!(matches!(
            key_picked,
            View::CredentialKeyFilePicked {
                selection: super::CredentialKeyFileSelectionView {
                    reference: 9,
                    display_name: None,
                }
            }
        ));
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

    #[test]
    fn history_count_formatting_and_parsing_delegate_to_core() {
        assert_eq!(super::format_history_count(None), "");
        assert_eq!(super::format_history_count(Some(0)), "");
        assert_eq!(super::format_history_count(Some(10)), "10");
        assert_eq!(super::parse_history_count(" 15 ".into()).ok(), Some(15));
        assert!(matches!(
            super::parse_history_count("0".into()),
            Err(Issue::InvalidHistoryLimit)
        ));
    }

    #[test]
    fn credential_change_mapping_and_preflight_delegate_to_core() {
        use super::{
            CredentialChangeView, CredentialKeyFileChangeView, workspace_validate_credentials,
        };
        use keeva_core::save::{CredentialChange, CredentialKeyFileChange};

        let keep = CredentialChange::try_from(CredentialChangeView {
            current_password: "synthetic-current".into(),
            new_password: "synthetic-new".into(),
            confirmation: "synthetic-new".into(),
            key_file: CredentialKeyFileChangeView::Keep,
            picked_reference: Some(99),
        })
        .unwrap_or_else(|_| panic!("Keep credential change must convert"));
        assert_eq!(keep.current_password.as_str(), "synthetic-current");
        assert_eq!(keep.new_password.as_str(), "synthetic-new");
        assert_eq!(keep.confirmation.as_str(), "synthetic-new");
        assert!(matches!(keep.key_file, CredentialKeyFileChange::Keep));

        let remove = CredentialChange::try_from(CredentialChangeView {
            current_password: "synthetic-current".into(),
            new_password: String::new(),
            confirmation: String::new(),
            key_file: CredentialKeyFileChangeView::Remove,
            picked_reference: None,
        })
        .unwrap_or_else(|_| panic!("Remove credential change must convert"));
        assert!(matches!(remove.key_file, CredentialKeyFileChange::Remove));

        let replace = CredentialChange::try_from(CredentialChangeView {
            current_password: "synthetic-current".into(),
            new_password: "synthetic-new".into(),
            confirmation: "synthetic-new".into(),
            key_file: CredentialKeyFileChangeView::Replace,
            picked_reference: Some(42),
        })
        .unwrap_or_else(|_| panic!("Replace with reference must convert"));
        assert!(matches!(
            replace.key_file,
            CredentialKeyFileChange::Replace { reference: 42 }
        ));

        let missing_ref = CredentialChange::try_from(CredentialChangeView {
            current_password: "synthetic-current".into(),
            new_password: "synthetic-new".into(),
            confirmation: "synthetic-new".into(),
            key_file: CredentialKeyFileChangeView::Replace,
            picked_reference: None,
        });
        assert!(matches!(missing_ref, Err(Issue::CredentialKeyFileFailed)));

        assert!(matches!(
            workspace_validate_credentials(
                "missing-session".into(),
                CredentialChangeView {
                    current_password: "synthetic-current".into(),
                    new_password: "synthetic-new".into(),
                    confirmation: "synthetic-new".into(),
                    key_file: CredentialKeyFileChangeView::Replace,
                    picked_reference: None,
                },
            ),
            Err(Issue::CredentialKeyFileFailed)
        ));

        assert!(matches!(
            workspace_validate_credentials(
                "missing-session".into(),
                CredentialChangeView {
                    current_password: "synthetic-current".into(),
                    new_password: "synthetic-a".into(),
                    confirmation: "synthetic-b".into(),
                    key_file: CredentialKeyFileChangeView::Keep,
                    picked_reference: None,
                },
            ),
            Err(Issue::CredentialConfirmationMismatch)
        ));

        assert!(matches!(
            workspace_validate_credentials(
                "missing-session".into(),
                CredentialChangeView {
                    current_password: "synthetic-current".into(),
                    new_password: String::new(),
                    confirmation: String::new(),
                    key_file: CredentialKeyFileChangeView::Keep,
                    picked_reference: None,
                },
            ),
            Err(Issue::EmptyCredential)
        ));

        assert!(matches!(
            workspace_validate_credentials(
                "missing-session".into(),
                CredentialChangeView {
                    current_password: "synthetic-current".into(),
                    new_password: "synthetic-new".into(),
                    confirmation: "synthetic-new".into(),
                    key_file: CredentialKeyFileChangeView::Keep,
                    picked_reference: None,
                },
            ),
            Err(Issue::Expired)
        ));
    }
}
