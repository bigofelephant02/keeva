//! Submit a draft and relay file operation results. The save state stays in Core.
use keelune_core::{FileError, FileIdentity, FileResult, FileSelection, draft::Revision, save};
use zeroize::Zeroizing;

use super::access::RecoveryHoldView;
use super::session::{
    EffectView, FileErrorView, OutcomeKind, OutcomeView, ReplyView, adopt_open_file, core,
    file_error,
};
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
    NotFound,
    PermissionDenied,
    Unsupported,
    Limit,
    Candidate,
    StageFailed,
    WriteFailed,
    ReadFailed,
    ReadbackUnavailable,
    RecoveryPending,
    RecoveryStorage,
    InvalidLibraryName,
    InvalidHistoryLimit,
    ConfirmationRequired,
    EmptyCredential,
    CredentialTooLong,
    CredentialConfirmationMismatch,
    CurrentCredentialRejected,
    CredentialKeyFileFailed,
    CredentialSameFile,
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
            save::Error::Read(FileError::PermissionDenied)
            | save::Error::Publish(FileError::PermissionDenied) => Self::PermissionDenied,
            save::Error::Read(FileError::Io) => Self::ReadFailed,
            save::Error::Publish(FileError::Io) => Self::WriteFailed,
            save::Error::Unsupported => Self::Unsupported,
            save::Error::Limit => Self::Limit,
            save::Error::Candidate => Self::Candidate,
            save::Error::Stage => Self::StageFailed,
            save::Error::ReadbackUnavailable => Self::ReadbackUnavailable,
            save::Error::RecoveryPending => Self::RecoveryPending,
            save::Error::RecoveryStorage => Self::RecoveryStorage,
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
    /// 原库未被改动，用户重试同一次保存是安全的。
    fn retryable(self) -> bool {
        matches!(
            self,
            Self::StageFailed | Self::WriteFailed | Self::ReadFailed | Self::ReadbackUnavailable
        )
    }

    /// 重试无意义，保存入口须停用，直到用户处理外部修改或版本冲突。
    fn blocks_save(self) -> bool {
        matches!(self, Self::ExternalModification | Self::Conflict)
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

#[flutter_rust_bridge::frb(sync)]
pub fn external_modification_conflict() -> Option<u64> {
    core().external_modification_conflict()
}

#[flutter_rust_bridge::frb(sync)]
pub fn acknowledge_external_modification_conflict(reference: u64) -> bool {
    core().acknowledge_external_modification_conflict(reference)
}

#[derive(Clone, PartialEq, Eq)]
pub struct FileVersionView {
    pub identity_scope: String,
    pub identity_value: String,
    pub digest: Vec<u8>,
}

impl From<save::FileVersion> for FileVersionView {
    fn from(value: save::FileVersion) -> Self {
        Self {
            identity_scope: value.identity.scope,
            identity_value: value.identity.value,
            digest: value.digest.to_vec(),
        }
    }
}

#[derive(Clone, PartialEq, Eq)]
pub struct PreparedFileView {
    pub reference: String,
    pub identity_scope: String,
    pub identity_value: String,
    pub location_reference: String,
}

impl From<save::PreparedFile> for PreparedFileView {
    fn from(file: save::PreparedFile) -> Self {
        Self {
            reference: file.reference,
            identity_scope: file.identity.scope,
            identity_value: file.identity.value,
            location_reference: file.location_reference,
        }
    }
}

impl From<PreparedFileView> for save::PreparedFile {
    fn from(file: PreparedFileView) -> Self {
        Self {
            reference: file.reference,
            location_reference: file.location_reference,
            identity: FileIdentity {
                scope: file.identity_scope,
                value: file.identity_value,
            },
        }
    }
}

#[derive(Clone, PartialEq, Eq)]
pub struct DraftSaveSlotView {
    pub reference: String,
    pub location_reference: String,
}

impl From<save::StageSlot> for DraftSaveSlotView {
    fn from(slot: save::StageSlot) -> Self {
        Self {
            reference: slot.reference,
            location_reference: slot.location_reference,
        }
    }
}

impl From<DraftSaveSlotView> for save::StageSlot {
    fn from(slot: DraftSaveSlotView) -> Self {
        Self {
            reference: slot.reference,
            location_reference: slot.location_reference,
        }
    }
}

#[derive(Clone, Default, PartialEq, Eq)]
pub struct DraftSaveEffectView {
    pub kind: Option<DraftSaveEffectKindView>,
    pub token: u64,
    pub reference: String,
    pub expected: Option<FileVersionView>,
    pub prepared: Option<PreparedFileView>,
    pub prepared_digest: Option<Vec<u8>>,
    pub operation_id: Option<String>,
    pub slot: Option<DraftSaveSlotView>,
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum DraftSaveEffectKindView {
    BeginAccess,
    OpenFile,
    EndAccess,
    PlanSiblingStage,
    StageSiblingFile,
    InspectSiblingStage,
    DiscardSiblingStage,
    PublishIfUnchanged,
    ReleaseReference,
}

impl From<save::Effect> for DraftSaveEffectView {
    fn from(effect: save::Effect) -> Self {
        use DraftSaveEffectKindView as Kind;
        match effect {
            save::Effect::BeginAccess { token, reference } => Self {
                kind: Some(Kind::BeginAccess),
                token,
                reference,
                ..Default::default()
            },
            save::Effect::OpenFile { token, lease } => Self {
                kind: Some(Kind::OpenFile),
                token,
                reference: lease,
                ..Default::default()
            },
            save::Effect::EndAccess { lease } => Self {
                kind: Some(Kind::EndAccess),
                reference: lease,
                ..Default::default()
            },
            save::Effect::PlanStage {
                token,
                reference,
                operation_id,
            } => Self {
                kind: Some(Kind::PlanSiblingStage),
                token,
                reference,
                operation_id: Some(operation_id),
                ..Default::default()
            },
            save::Effect::Stage { token, reference } => Self {
                kind: Some(Kind::StageSiblingFile),
                token,
                reference,
                ..Default::default()
            },
            save::Effect::RecoverStage { token, slot } => Self {
                kind: Some(Kind::InspectSiblingStage),
                token,
                slot: Some(slot.into()),
                ..Default::default()
            },
            save::Effect::DiscardStage { token, slot } => Self {
                kind: Some(Kind::DiscardSiblingStage),
                token,
                slot: Some(slot.into()),
                ..Default::default()
            },
            save::Effect::Publish {
                token,
                reference,
                expected,
                prepared,
                prepared_digest,
            } => Self {
                kind: Some(Kind::PublishIfUnchanged),
                token,
                reference,
                expected: Some(expected.into()),
                prepared: Some(prepared.into()),
                prepared_digest: Some(prepared_digest.to_vec()),
                ..Default::default()
            },
            save::Effect::ReleaseReference { reference } => Self {
                kind: Some(Kind::ReleaseReference),
                reference,
                ..Default::default()
            },
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum DraftSaveEventKindView {
    Failed,
    Saved,
    StructureSaved,
    HistoryDeleted,
    LibrarySettingsSaved,
    CredentialsSaved,
    RecentSaveFailed,
    RecoveryCompleted,
    RecoveryHeld,
}

pub struct DraftSaveEventView {
    pub access: Option<ReplyView>,
    pub kind: DraftSaveEventKindView,
    pub issue: Option<DraftSaveIssueView>,
    pub entry_id: Option<String>,
    pub group_id: Option<String>,
    pub action: Option<StructureActionView>,
    pub reference: Option<u64>,
    pub version_id: Option<String>,
}

impl From<save::Event> for DraftSaveEventView {
    fn from(event: save::Event) -> Self {
        use DraftSaveEventKindView as Kind;
        let mut view = Self {
            kind: Kind::RecentSaveFailed,
            issue: None,
            entry_id: None,
            group_id: None,
            action: None,
            reference: None,
            version_id: None,
            access: None,
        };
        match event {
            save::Event::Failed(error) => {
                view.kind = Kind::Failed;
                view.issue = Some(error.into());
            }
            save::Event::Saved { entry, group } => {
                view.kind = Kind::Saved;
                view.entry_id = Some(entry);
                view.group_id = Some(group);
            }
            save::Event::StructureSaved {
                reference,
                action,
                entry,
                group,
            } => {
                view.kind = Kind::StructureSaved;
                view.reference = Some(reference);
                view.action = Some(action.into());
                view.entry_id = entry;
                view.group_id = group;
            }
            save::Event::HistoryDeleted { entry, version } => {
                view.kind = Kind::HistoryDeleted;
                view.entry_id = Some(entry);
                view.version_id = Some(version);
            }
            save::Event::LibrarySettingsSaved { reference } => {
                view.kind = Kind::LibrarySettingsSaved;
                view.reference = Some(reference);
            }
            save::Event::CredentialsSaved { reference } => {
                view.kind = Kind::CredentialsSaved;
                view.reference = Some(reference);
            }
            save::Event::RecentSaveFailed => {}
            save::Event::RecoveryCompleted { access } => {
                view.kind = Kind::RecoveryCompleted;
                view.access = Some(access.into());
            }
            save::Event::RecoveryHeld(_) => {
                view.kind = Kind::RecoveryHeld;
            }
        }
        view
    }
}

#[flutter_rust_bridge::frb]
pub struct DraftSaveReplyView {
    pub effects: Vec<DraftSaveEffectView>,
    pub events: Vec<DraftSaveEventView>,
    /// 由 Rust 判定：为 true 时宿主通知其他窗口刷新。
    #[frb(default = "false")]
    pub changed: bool,
}

impl From<save::Reply> for DraftSaveReplyView {
    fn from(reply: save::Reply) -> Self {
        Self {
            changed: reply.changed(),
            effects: reply.effects.into_iter().map(Into::into).collect(),
            events: reply.events.into_iter().map(Into::into).collect(),
        }
    }
}

#[derive(Clone, Copy)]
pub enum DraftSaveOutcomeKindView {
    AccessLease,
    FileOpened,
    AccessFailed,
    StagePlanned,
    FileStaged,
    StageFailed,
    StageInspected,
    StageDiscarded,
    Published,
    ConditionFailed,
    Unsupported,
    NotPublished,
    Unknown,
    Skipped,
}

pub struct DraftSaveOutcomeView {
    pub kind: DraftSaveOutcomeKindView,
    pub token: u64,
    pub lease: Option<String>,
    pub reference: Option<String>,
    pub fd: Option<i32>,
    pub identity_scope: Option<String>,
    pub identity_value: Option<String>,
    pub prepared: Option<PreparedFileView>,
    pub error: Option<FileErrorView>,
    pub slot: Option<DraftSaveSlotView>,
}

impl From<DraftSaveOutcomeView> for save::Outcome {
    fn from(value: DraftSaveOutcomeView) -> Self {
        use DraftSaveOutcomeKindView as Kind;
        let token = value.token;
        let access = |result| Self::Access { token, result };
        let published = |result| Self::Published { token, result };
        let error = || file_error(value.error);
        match value.kind {
            Kind::AccessLease => access(
                value
                    .lease
                    .map_or(FileResult::Failed(FileError::Io), FileResult::Lease),
            ),
            Kind::FileOpened => access(adopt_open_file(
                value.fd,
                value
                    .identity_scope
                    .zip(value.identity_value)
                    .map(|(scope, value)| FileIdentity { scope, value }),
            )),
            Kind::AccessFailed => access(FileResult::Failed(error())),
            Kind::StagePlanned => Self::StagePlanned {
                token,
                result: value.error.map_or_else(
                    || value.slot.map(Into::into).ok_or(FileError::Io),
                    |_| Err(error()),
                ),
            },
            Kind::FileStaged => Self::Staged {
                token,
                result: value.prepared.map(Into::into).ok_or(FileError::Io),
            },
            Kind::StageFailed => Self::Staged {
                token,
                result: Err(error()),
            },
            Kind::StageInspected => Self::StageRecovered {
                token,
                result: value
                    .error
                    .map_or_else(|| Ok(value.prepared.map(Into::into)), |_| Err(error())),
            },
            Kind::StageDiscarded => Self::StageDiscarded {
                token,
                result: value.error.map_or(Ok(()), |_| Err(error())),
            },
            Kind::Published => published(
                value
                    .reference
                    .filter(|reference| !reference.is_empty())
                    .map_or(
                        save::Publication::Unknown { reference: None },
                        |reference| save::Publication::Published { reference },
                    ),
            ),
            Kind::ConditionFailed => published(save::Publication::ConditionFailed),
            Kind::Unsupported => published(save::Publication::Unsupported),
            Kind::NotPublished => published(save::Publication::NotPublished(error())),
            Kind::Unknown => published(save::Publication::Unknown {
                reference: value.reference,
            }),
            Kind::Skipped => Self::Skipped { token },
        }
    }
}

pub struct DraftSaveClaimView {
    pub bytes: Option<Vec<u8>>,
}

pub fn workspace_save_draft(
    session: String,
    revision: String,
) -> Result<DraftSaveReplyView, DraftSaveIssueView> {
    let revision = Revision::from_reference(&revision).ok_or(DraftSaveIssueView::Expired)?;
    Ok(core().request_draft_save(&session, &revision)?.into())
}

pub fn workspace_commit_structure(
    session: String,
    reference: u64,
    decision: StructureDecisionView,
) -> Result<DraftSaveReplyView, DraftSaveIssueView> {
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
) -> Result<DraftSaveReplyView, DraftSaveIssueView> {
    Ok(core()
        .request_history_deletion(&session, &entry_id, &version_id, confirmed)?
        .into())
}

pub fn workspace_undo_structure(
    session: String,
    reference: u64,
    direction: StructureUndoDirectionView,
) -> Result<DraftSaveReplyView, DraftSaveIssueView> {
    Ok(core()
        .request_structure_undo(&session, reference, direction.into())?
        .into())
}

pub struct LibrarySettingsView {
    pub name: Option<String>,
    pub history_max_items: Option<i64>,
    pub history_max_size: Option<i64>,
    pub recycle_enabled: bool,
}

pub struct LibrarySettingsEditView {
    pub name: Option<String>,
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
        history_max_items: settings.history_max_items,
        history_max_size: settings.history_max_size,
        recycle_enabled: settings.recycle_enabled,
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
) -> Result<DraftSaveReplyView, DraftSaveIssueView> {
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
    pub reply: DraftSaveReplyView,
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
) -> Result<DraftSaveReplyView, DraftSaveIssueView> {
    Ok(core()
        .retry_credentials_readback(&session, reference)?
        .into())
}

pub struct CredentialRecoveryChallengeView {
    pub reference: u64,
    pub original_key_file_name: Option<String>,
    pub busy: bool,
    pub issue: Option<RecoveryHoldView>,
}

#[derive(Clone, Copy)]
pub enum RecoveryKeyFileView {
    None,
    Original,
    Selected,
}

#[flutter_rust_bridge::frb(sync)]
pub fn credential_recovery_challenge() -> Option<CredentialRecoveryChallengeView> {
    core()
        .credential_recovery_challenge()
        .map(|challenge| CredentialRecoveryChallengeView {
            reference: challenge.reference,
            original_key_file_name: challenge.original_key_file_name,
            busy: challenge.busy,
            issue: challenge.issue.map(Into::into),
        })
}

#[flutter_rust_bridge::frb(sync)]
pub fn pick_recovery_key_file(challenge: u64) -> CredentialPickerReplyView {
    core()
        .pick_recovery_key_file(challenge)
        .unwrap_or_else(|issue| save::CredentialPickerReply {
            issue: Some(issue),
            ..Default::default()
        })
        .into()
}

pub fn submit_credential_recovery(
    challenge: u64,
    password: String,
    key_file: RecoveryKeyFileView,
    key_file_reference: Option<u64>,
) -> Result<DraftSaveReplyView, DraftSaveIssueView> {
    let password = Zeroizing::new(password);
    let key_file = match key_file {
        RecoveryKeyFileView::None => save::RecoveryKeyFile::None,
        RecoveryKeyFileView::Original => save::RecoveryKeyFile::Original,
        RecoveryKeyFileView::Selected => save::RecoveryKeyFile::Selected {
            reference: key_file_reference.ok_or(DraftSaveIssueView::CredentialKeyFileFailed)?,
        },
    };
    Ok(core()
        .submit_credential_recovery(challenge, password, key_file)?
        .into())
}

#[flutter_rust_bridge::frb(sync)]
pub fn cancel_credential_recovery(challenge: u64) -> Result<ReplyView, DraftSaveIssueView> {
    Ok(core().cancel_credential_recovery(challenge)?.into())
}

pub struct CredentialKeyFileSelectionView {
    pub reference: u64,
    pub display_name: String,
}

pub struct CredentialPickerReplyView {
    pub effects: Vec<EffectView>,
    pub selection: Option<CredentialKeyFileSelectionView>,
    pub issue: Option<DraftSaveIssueView>,
}

impl From<save::CredentialPickerReply> for CredentialPickerReplyView {
    fn from(reply: save::CredentialPickerReply) -> Self {
        Self {
            effects: ReplyView::from(keelune_core::Reply {
                effects: reply.effects,
                events: vec![],
            })
            .effects,
            selection: reply.selection.map(|file| CredentialKeyFileSelectionView {
                reference: file.reference,
                display_name: file.display_name,
            }),
            issue: reply.issue.map(Into::into),
        }
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_pick_credential_key_file(session: String) -> CredentialPickerReplyView {
    core()
        .pick_credential_key_file(&session)
        .unwrap_or_else(|issue| save::CredentialPickerReply {
            issue: Some(issue),
            ..Default::default()
        })
        .into()
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_clear_credential_key_file(
    session: String,
    reference: u64,
) -> CredentialPickerReplyView {
    match core().clear_credential_key_file(&session, reference) {
        Ok(reply) => save::CredentialPickerReply {
            effects: reply.effects,
            ..Default::default()
        },
        Err(issue) => save::CredentialPickerReply {
            issue: Some(issue),
            ..Default::default()
        },
    }
    .into()
}

pub fn workspace_report_credential_key_file(outcome: OutcomeView) -> CredentialPickerReplyView {
    let result = match outcome.kind {
        OutcomeKind::FileSelected => {
            FileResult::Selected(outcome.selection.map(|file| FileSelection {
                reference: file.reference,
                file_name: file.file_name,
                directory: file.directory,
                writable: file.writable,
            }))
        }
        OutcomeKind::AccessLease => outcome
            .lease
            .map_or(FileResult::Failed(FileError::Io), FileResult::Lease),
        OutcomeKind::FileOpened => adopt_open_file(
            outcome.fd,
            outcome
                .identity_scope
                .zip(outcome.identity_value)
                .map(|(scope, value)| FileIdentity { scope, value }),
        ),
        OutcomeKind::AccessFailed => FileResult::Failed(file_error(outcome.error)),
        _ => FileResult::Failed(FileError::Io),
    };
    core()
        .report_credential_key_file(outcome.token, result)
        .into()
}

#[flutter_rust_bridge::frb(sync)]
pub fn claim_draft_save_effect(token: u64) -> Option<DraftSaveClaimView> {
    core()
        .claim_save_effect(token)
        .map(|claim| DraftSaveClaimView {
            bytes: match claim {
                save::Claim::Perform => None,
                save::Claim::Stage(bytes) => Some(bytes.to_vec()),
            },
        })
}

pub fn report_draft_save_effect(outcome: DraftSaveOutcomeView) -> DraftSaveReplyView {
    core().report_save(outcome.into()).into()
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
        Issue::NotFound,
        Issue::PermissionDenied,
        Issue::Unsupported,
        Issue::Limit,
        Issue::Candidate,
        Issue::StageFailed,
        Issue::WriteFailed,
        Issue::ReadFailed,
        Issue::ReadbackUnavailable,
        Issue::RecoveryPending,
        Issue::RecoveryStorage,
        Issue::InvalidLibraryName,
        Issue::InvalidHistoryLimit,
        Issue::ConfirmationRequired,
        Issue::EmptyCredential,
        Issue::CredentialTooLong,
        Issue::CredentialConfirmationMismatch,
        Issue::CurrentCredentialRejected,
        Issue::CredentialKeyFileFailed,
        Issue::CredentialSameFile,
    ];

    #[test]
    fn only_unwritten_or_unconfirmed_failures_offer_a_retry() {
        let retryable = |issue| draft_save_issue_retryable(issue);
        for issue in [
            Issue::StageFailed,
            Issue::WriteFailed,
            Issue::ReadFailed,
            Issue::ReadbackUnavailable,
        ] {
            assert!(retryable(issue));
        }
        let others = ALL.iter().filter(|issue| {
            !matches!(
                issue,
                Issue::StageFailed
                    | Issue::WriteFailed
                    | Issue::ReadFailed
                    | Issue::ReadbackUnavailable
            )
        });
        for issue in others {
            assert!(!retryable(*issue));
        }
    }

    #[test]
    fn external_change_and_version_conflict_block_saving_and_never_retry() {
        for issue in [Issue::ExternalModification, Issue::Conflict] {
            assert!(draft_save_issue_blocks_save(issue));
            assert!(!draft_save_issue_retryable(issue));
        }
        for issue in ALL
            .iter()
            .filter(|issue| !matches!(issue, Issue::ExternalModification | Issue::Conflict))
        {
            assert!(!draft_save_issue_blocks_save(*issue));
        }
    }
}
