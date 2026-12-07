//! Workspace editing interfaces. Draft revisions retain their issuing session.
use keelune_core::{
    Zeroizing,
    draft::{
        self, AttachmentPickerStatus, Change, Error, Revision, StandardField, Target, Template,
    },
};

use super::session::{FileErrorView, ReplyView, core};

#[derive(Clone, Copy)]
pub enum DraftTemplateView {
    Login,
    SecureNote,
    BankCard,
    Identity,
    Server,
}

impl From<Template> for DraftTemplateView {
    fn from(template: Template) -> Self {
        match template {
            Template::Login => Self::Login,
            Template::SecureNote => Self::SecureNote,
            Template::BankCard => Self::BankCard,
            Template::Identity => Self::Identity,
            Template::Server => Self::Server,
        }
    }
}

impl From<DraftTemplateView> for Template {
    fn from(template: DraftTemplateView) -> Self {
        match template {
            DraftTemplateView::Login => Self::Login,
            DraftTemplateView::SecureNote => Self::SecureNote,
            DraftTemplateView::BankCard => Self::BankCard,
            DraftTemplateView::Identity => Self::Identity,
            DraftTemplateView::Server => Self::Server,
        }
    }
}

pub struct DraftFieldView {
    pub name: String,
    pub value: String,
    pub is_protected: bool,
    pub fixed_name: bool,
}

#[derive(Clone, Copy)]
pub enum DraftStandardFieldView {
    Username,
    Password,
    Url,
    Notes,
}

impl From<StandardField> for DraftStandardFieldView {
    fn from(field: StandardField) -> Self {
        match field {
            StandardField::Username => Self::Username,
            StandardField::Password => Self::Password,
            StandardField::Url => Self::Url,
            StandardField::Notes => Self::Notes,
        }
    }
}

impl From<DraftStandardFieldView> for StandardField {
    fn from(field: DraftStandardFieldView) -> Self {
        match field {
            DraftStandardFieldView::Username => Self::Username,
            DraftStandardFieldView::Password => Self::Password,
            DraftStandardFieldView::Url => Self::Url,
            DraftStandardFieldView::Notes => Self::Notes,
        }
    }
}

pub struct DraftRemovedFieldView {
    pub name: String,
    pub fixed_name: bool,
    pub index: u32,
}

#[derive(Clone, Copy)]
pub enum DraftAttachmentStateView {
    Saved,
    Added,
    Replacement,
}

pub struct DraftAttachmentView {
    pub name: String,
    pub size: u64,
    pub state: DraftAttachmentStateView,
}

pub struct DraftView {
    pub draft_id: String,
    pub revision: String,
    pub entry_id: Option<String>,
    pub group_id: String,
    pub template: Option<DraftTemplateView>,
    pub fields: Vec<DraftFieldView>,
    pub tags: Vec<String>,
    pub has_totp: bool,
    pub attachments: Vec<DraftAttachmentView>,
    pub dirty: bool,
    pub can_undo: bool,
    pub can_redo: bool,
    pub available_standard_fields: Vec<DraftStandardFieldView>,
    pub removed_fields: Vec<DraftRemovedFieldView>,
}

impl DraftView {
    fn project(session: &str, value: draft::View) -> Self {
        let form = value.form;
        let has_totp = form.has_totp();
        Self {
            draft_id: value.revision.draft_id().to_string(),
            revision: value.revision.reference(),
            entry_id: value.entry.map(|entry| format!("{session}/{entry}")),
            group_id: form.group.to_string(),
            template: form.template.map(Into::into),
            fields: form
                .fields
                .into_iter()
                .map(|field| DraftFieldView {
                    name: field.name.to_string(),
                    value: field.value.to_string(),
                    is_protected: field.protected,
                    fixed_name: field.fixed_name,
                })
                .collect(),
            tags: form.tags.into_iter().map(|tag| tag.to_string()).collect(),
            has_totp,
            attachments: form
                .attachments
                .into_iter()
                .map(|attachment| DraftAttachmentView {
                    name: attachment.name.to_string(),
                    size: attachment.size as u64,
                    state: match attachment.state {
                        draft::AttachmentState::Saved => DraftAttachmentStateView::Saved,
                        draft::AttachmentState::Added => DraftAttachmentStateView::Added,
                        draft::AttachmentState::Replacement => {
                            DraftAttachmentStateView::Replacement
                        }
                    },
                })
                .collect(),
            dirty: value.dirty,
            can_undo: value.can_undo,
            can_redo: value.can_redo,
            available_standard_fields: value
                .available_standard_fields
                .into_iter()
                .map(Into::into)
                .collect(),
            removed_fields: value
                .removed_fields
                .into_iter()
                .map(|removed| DraftRemovedFieldView {
                    name: removed.name.to_string(),
                    fixed_name: removed.fixed_name,
                    index: removed.index as u32,
                })
                .collect(),
        }
    }
}

#[derive(Clone, Copy)]
pub enum DraftChangeKindView {
    SetValue,
    SetProtection,
    AddField,
    RenameField,
    RemoveField,
    SetGroup,
    SetTags,
    SetTemplate,
    SetTotp,
    RemoveTotp,
    RemoveAttachment,
    Undo,
    Redo,
    AddStandardField,
    RestoreField,
}

pub struct DraftChangeView {
    pub kind: DraftChangeKindView,
    pub field: Option<String>,
    pub text: Option<String>,
    pub flag: Option<bool>,
    pub tags: Option<Vec<String>>,
    pub template: Option<DraftTemplateView>,
    pub edit_group: Option<u64>,
    pub standard_field: Option<DraftStandardFieldView>,
}

impl TryFrom<DraftChangeView> for Change {
    type Error = Error;

    fn try_from(input: DraftChangeView) -> Result<Self, Error> {
        use DraftChangeKindView as Kind;
        let name = || input.field.ok_or(Error::InvalidFieldName);
        let text =
            |value: Option<String>| value.map(Zeroizing::new).ok_or(Error::InvalidFieldValue);
        let flag = || input.flag.ok_or(Error::InvalidFieldValue);
        Ok(match input.kind {
            Kind::SetValue => Self::SetValue {
                field: name()?,
                value: text(input.text)?,
                edit_group: input.edit_group,
            },
            Kind::SetProtection => Self::SetProtection {
                field: name()?,
                protected: flag()?,
            },
            Kind::AddField => Self::AddField {
                name: Zeroizing::new(name()?),
                value: input.text.map(Zeroizing::new).unwrap_or_default(),
                protected: input.flag.unwrap_or(false),
            },
            Kind::RenameField => Self::RenameField {
                field: name()?,
                name: text(input.text)?,
                edit_group: input.edit_group,
            },
            Kind::RemoveField => Self::RemoveField { field: name()? },
            Kind::SetGroup => Self::SetGroup(
                input
                    .text
                    .ok_or(Error::InvalidGroup)?
                    .parse()
                    .map_err(|_| Error::InvalidGroup)?,
            ),
            Kind::SetTags => Self::SetTags(
                input
                    .tags
                    .ok_or(Error::InvalidTag)?
                    .into_iter()
                    .map(Zeroizing::new)
                    .collect(),
            ),
            Kind::SetTemplate => Self::SetTemplate {
                template: input.template.ok_or(Error::TemplateForExisting)?.into(),
                confirmed: input.flag.unwrap_or(false),
            },
            Kind::SetTotp => Self::SetTotp(text(input.text)?),
            Kind::RemoveTotp => Self::RemoveTotp,
            Kind::RemoveAttachment => {
                Self::RemoveAttachment(input.text.ok_or(Error::NoSuchAttachment)?)
            }
            Kind::Undo => Self::Undo,
            Kind::Redo => Self::Redo,
            Kind::AddStandardField => Self::AddStandardField {
                field: input.standard_field.ok_or(Error::NoSuchField)?.into(),
            },
            Kind::RestoreField => Self::RestoreField { field: name()? },
        })
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DraftIssueKindView {
    Stale,
    Busy,
    Unavailable,
    AlreadyOpen,
    InvalidField,
    DuplicateField,
    InvalidGroup,
    InvalidTag,
    InvalidTotp,
    ReplaceAttachment,
    AttachmentExpired,
    TitleRequired,
    TemplateWouldRemoveFields,
    Limit,
    ProtectionFailed,
}

pub struct DraftIssueView {
    pub kind: DraftIssueKindView,
    pub fields: Vec<String>,
}

impl From<Error> for DraftIssueView {
    fn from(error: Error) -> Self {
        use DraftIssueKindView as Kind;
        let mut fields = Vec::new();
        let kind = match error {
            Error::Busy => Kind::Busy,
            Error::StaleSession
            | Error::StaleRevision
            | Error::ConflictingRetry
            | Error::BaseChanged
            | Error::HistoryUnavailable
            | Error::NoDraft
            | Error::NoSuchEntry
            | Error::GeneratorCandidateExpired
            | Error::TotpCandidateExpired => Kind::Stale,
            Error::Unavailable => Kind::Unavailable,
            Error::AlreadyOpen => Kind::AlreadyOpen,
            Error::NoSuchField
            | Error::FixedFieldName
            | Error::InvalidFieldName
            | Error::InvalidFieldValue
            | Error::TemplateForExisting => Kind::InvalidField,
            Error::DuplicateField => Kind::DuplicateField,
            Error::InvalidGroup => Kind::InvalidGroup,
            Error::InvalidTag => Kind::InvalidTag,
            Error::InvalidTotp | Error::UnrecognizedTotp => Kind::InvalidTotp,
            Error::AttachmentReplacementRequired => Kind::ReplaceAttachment,
            Error::NoSuchAttachment
            | Error::AttachmentExpired
            | Error::InvalidAttachmentName
            | Error::AttachmentUploadActive
            | Error::InvalidAttachmentChunk => Kind::AttachmentExpired,
            Error::TitleRequired => Kind::TitleRequired,
            Error::TemplateWouldRemoveFields(names) => {
                fields = names.into_iter().map(|name| name.to_string()).collect();
                Kind::TemplateWouldRemoveFields
            }
            Error::Limit => Kind::Limit,
            Error::ProtectionFailed => Kind::ProtectionFailed,
        };
        Self { kind, fields }
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_begin_draft(
    session: String,
    entry_id: Option<String>,
    group_id: Option<String>,
) -> Result<DraftView, DraftIssueView> {
    let target = match (entry_id, group_id) {
        (Some(id), None) => Target::Existing(id),
        (None, group) => Target::New {
            template: Template::Login,
            group: group
                .map(|id| id.parse().map_err(|_| Error::InvalidGroup))
                .transpose()?,
        },
        (Some(_), Some(_)) => return Err(Error::InvalidGroup.into()),
    };
    Ok(DraftView::project(
        &session,
        core().begin_draft(&session, target)?,
    ))
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_resume_draft(session: String) -> Result<Option<DraftView>, DraftIssueView> {
    Ok(core()
        .resume_draft(&session)?
        .map(|draft| DraftView::project(&session, draft)))
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_update_draft(
    session: String,
    revision: String,
    operation: u64,
    change: DraftChangeView,
) -> Result<DraftView, DraftIssueView> {
    let revision = Revision::from_reference(&revision).ok_or(Error::StaleRevision)?;
    let value = core().update_draft(&session, &revision, operation, change.try_into()?)?;
    Ok(DraftView::project(&session, value))
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_discard_draft(session: String, revision: String) -> Result<(), DraftIssueView> {
    let revision = Revision::from_reference(&revision).ok_or(Error::StaleRevision)?;
    Ok(core().discard_draft(&session, &revision)?)
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_fill_draft_password(
    session: String,
    revision: String,
    operation: u64,
    candidate_id: u64,
) -> Result<DraftView, DraftIssueView> {
    let revision = Revision::from_reference(&revision).ok_or(Error::StaleRevision)?;
    let value = core().fill_draft_password(&session, &revision, operation, candidate_id)?;
    Ok(DraftView::project(&session, value))
}

pub enum DraftAttachmentStatusView {
    Accepted { draft: DraftView },
    ConfirmReplacement { token: u64, name: String },
    Rejected { issue: DraftIssueView },
    ReadFailed { error: FileErrorView },
}

impl From<AttachmentPickerStatus> for DraftAttachmentStatusView {
    fn from(status: AttachmentPickerStatus) -> Self {
        match status {
            AttachmentPickerStatus::Accepted(draft) => {
                let session = draft.revision.session().to_owned();
                Self::Accepted {
                    draft: DraftView::project(&session, *draft),
                }
            }
            AttachmentPickerStatus::ConfirmReplacement { token, name } => {
                Self::ConfirmReplacement {
                    token,
                    name: name.to_string(),
                }
            }
            AttachmentPickerStatus::Rejected(issue) => Self::Rejected {
                issue: issue.into(),
            },
            AttachmentPickerStatus::ReadFailed(error) => Self::ReadFailed {
                error: error.into(),
            },
        }
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_pick_draft_attachment(
    session: String,
    revision: String,
    operation: u64,
) -> Result<ReplyView, DraftIssueView> {
    let revision = Revision::from_reference(&revision).ok_or(Error::StaleRevision)?;
    Ok(core()
        .pick_draft_attachment(&session, &revision, operation)?
        .into())
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_decide_draft_attachment(token: u64, replace: bool) -> ReplyView {
    core().decide_draft_attachment(token, replace).into()
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TotpSetupSourceView {
    Manual,
    PickImage,
    DropImage,
    ClipboardImage,
    ScreenCapture,
    PhotoImage,
    CameraImage,
}

impl From<draft::TotpSetupSource> for TotpSetupSourceView {
    fn from(source: draft::TotpSetupSource) -> Self {
        match source {
            draft::TotpSetupSource::Manual => Self::Manual,
            draft::TotpSetupSource::PickImage => Self::PickImage,
            draft::TotpSetupSource::DropImage => Self::DropImage,
            draft::TotpSetupSource::ClipboardImage => Self::ClipboardImage,
            draft::TotpSetupSource::ScreenCapture => Self::ScreenCapture,
            draft::TotpSetupSource::PhotoImage => Self::PhotoImage,
            draft::TotpSetupSource::CameraImage => Self::CameraImage,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TotpSetupErrorView {
    StaleSession,
    StaleRevision,
    NoDraft,
    ReadOnly,
    Busy,
    SaveBlocked,
    UnrecognizedTotp,
    ClipboardEmpty,
    ScreenPermissionDenied,
    ScreenUnavailable,
    UnsupportedPlatform,
    FileReadFailed,
    TooLarge,
    UnsupportedFormat,
    InvalidImage,
    NoQrFound,
    NotOtpAuth,
    UnsupportedHotp,
    MultipleQrCodes,
    InvalidConfig,
}

impl From<draft::TotpSetupError> for TotpSetupErrorView {
    fn from(error: draft::TotpSetupError) -> Self {
        match error {
            draft::TotpSetupError::StaleSession => Self::StaleSession,
            draft::TotpSetupError::StaleRevision => Self::StaleRevision,
            draft::TotpSetupError::NoDraft => Self::NoDraft,
            draft::TotpSetupError::ReadOnly => Self::ReadOnly,
            draft::TotpSetupError::Busy => Self::Busy,
            draft::TotpSetupError::SaveBlocked => Self::SaveBlocked,
            draft::TotpSetupError::UnrecognizedTotp => Self::UnrecognizedTotp,
            draft::TotpSetupError::ClipboardEmpty => Self::ClipboardEmpty,
            draft::TotpSetupError::ScreenPermissionDenied => Self::ScreenPermissionDenied,
            draft::TotpSetupError::ScreenUnavailable => Self::ScreenUnavailable,
            draft::TotpSetupError::UnsupportedPlatform => Self::UnsupportedPlatform,
            draft::TotpSetupError::FileReadFailed => Self::FileReadFailed,
            draft::TotpSetupError::TooLarge => Self::TooLarge,
            draft::TotpSetupError::UnsupportedFormat => Self::UnsupportedFormat,
            draft::TotpSetupError::InvalidImage => Self::InvalidImage,
            draft::TotpSetupError::NoQrFound => Self::NoQrFound,
            draft::TotpSetupError::NotOtpAuth => Self::NotOtpAuth,
            draft::TotpSetupError::UnsupportedHotp => Self::UnsupportedHotp,
            draft::TotpSetupError::MultipleQrCodes => Self::MultipleQrCodes,
            draft::TotpSetupError::InvalidConfig => Self::InvalidConfig,
        }
    }
}

/// This projection contains a live code, never the configuration URI or seed.
pub struct TotpPreviewView {
    pub candidate: u64,
    pub source: TotpSetupSourceView,
    pub issuer: Option<String>,
    pub account: String,
    pub digits: u8,
    pub period: u32,
    pub code: String,
    pub valid_until_ms: i64,
    pub replaces_existing: bool,
}

impl From<draft::TotpPreview> for TotpPreviewView {
    fn from(preview: draft::TotpPreview) -> Self {
        Self {
            candidate: preview.candidate,
            source: preview.source.into(),
            issuer: preview.issuer,
            account: preview.account,
            digits: preview.digits,
            period: preview.period,
            code: preview.code.to_string(),
            valid_until_ms: preview.valid_until_ms,
            replaces_existing: preview.replaces_existing,
        }
    }
}

pub enum TotpSetupStatusView {
    Preview {
        preview: TotpPreviewView,
    },
    Cancelled,
    Failed {
        source: TotpSetupSourceView,
        error: TotpSetupErrorView,
    },
}

impl From<draft::TotpSetupStatus> for TotpSetupStatusView {
    fn from(status: draft::TotpSetupStatus) -> Self {
        match status {
            draft::TotpSetupStatus::Preview(preview) => Self::Preview {
                preview: preview.into(),
            },
            draft::TotpSetupStatus::Cancelled => Self::Cancelled,
            draft::TotpSetupStatus::Failed { source, error } => Self::Failed {
                source: source.into(),
                error: error.into(),
            },
        }
    }
}

fn totp_revision(reference: &str) -> Result<Revision, TotpSetupErrorView> {
    Revision::from_reference(reference).ok_or(TotpSetupErrorView::StaleRevision)
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_begin_draft_totp_pick_image(
    session: String,
    revision: String,
) -> Result<ReplyView, TotpSetupErrorView> {
    Ok(core()
        .begin_draft_totp_pick_image(&session, &totp_revision(&revision)?)?
        .into())
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_begin_draft_totp_clipboard_image(
    session: String,
    revision: String,
) -> Result<ReplyView, TotpSetupErrorView> {
    Ok(core()
        .begin_draft_totp_clipboard_image(&session, &totp_revision(&revision)?)?
        .into())
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_begin_draft_totp_screen_capture(
    session: String,
    revision: String,
    display_id: Option<u32>,
) -> Result<ReplyView, TotpSetupErrorView> {
    Ok(core()
        .begin_draft_totp_screen_capture(&session, &totp_revision(&revision)?, display_id)?
        .into())
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_begin_draft_totp_photo_image(
    session: String,
    revision: String,
) -> Result<ReplyView, TotpSetupErrorView> {
    Ok(core()
        .begin_draft_totp_photo_image(&session, &totp_revision(&revision)?)?
        .into())
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_begin_draft_totp_camera_image(
    session: String,
    revision: String,
) -> Result<ReplyView, TotpSetupErrorView> {
    Ok(core()
        .begin_draft_totp_camera_image(&session, &totp_revision(&revision)?)?
        .into())
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_preview_draft_totp_manual(
    session: String,
    revision: String,
    input: String,
) -> Result<TotpPreviewView, TotpSetupErrorView> {
    let input = Zeroizing::new(input);
    let revision = totp_revision(&revision)?;
    let now_ms = super::session::now_ms_i64().map_err(|_| TotpSetupErrorView::InvalidConfig)?;
    Ok(core()
        .preview_draft_totp_manual(&session, &revision, input, now_ms)?
        .into())
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_refresh_draft_totp_preview(
    session: String,
    revision: String,
    candidate: u64,
) -> Result<TotpPreviewView, TotpSetupErrorView> {
    let revision = totp_revision(&revision)?;
    let now_ms = super::session::now_ms_i64().map_err(|_| TotpSetupErrorView::InvalidConfig)?;
    Ok(core()
        .refresh_draft_totp_preview(&session, &revision, candidate, now_ms)?
        .into())
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_confirm_draft_totp_candidate(
    session: String,
    revision: String,
    operation: u64,
    candidate: u64,
) -> Result<DraftView, DraftIssueView> {
    let revision = Revision::from_reference(&revision).ok_or(Error::StaleRevision)?;
    let draft = core().confirm_draft_totp_candidate(&session, &revision, operation, candidate)?;
    Ok(DraftView::project(&session, draft))
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_cancel_draft_totp_setup(session: String) -> ReplyView {
    core().cancel_draft_totp_setup(&session).into()
}

#[cfg(test)]
mod totp_view_tests {
    use super::*;

    #[test]
    fn totp_setup_views_preserve_safe_preview_and_typed_errors() {
        let preview = draft::TotpPreview {
            candidate: u64::MAX,
            source: draft::TotpSetupSource::ClipboardImage,
            issuer: Some("Synthetic".into()),
            account: "synthetic-account".into(),
            digits: 8,
            period: 60,
            code: Zeroizing::new("94287082".into()),
            valid_until_ms: 120_000,
            replaces_existing: true,
        };
        let view = TotpSetupStatusView::from(draft::TotpSetupStatus::Preview(preview));
        assert!(matches!(view, TotpSetupStatusView::Preview { preview }
            if preview.candidate == u64::MAX && preview.digits == 8 && preview.period == 60
            && preview.code == "94287082" && preview.valid_until_ms == 120_000
            && preview.account == "synthetic-account" && preview.issuer.as_deref() == Some("Synthetic")
            && preview.replaces_existing && preview.source == TotpSetupSourceView::ClipboardImage));
        assert!(matches!(
            TotpSetupStatusView::from(draft::TotpSetupStatus::Cancelled),
            TotpSetupStatusView::Cancelled
        ));
        for (error, expected) in [
            (
                draft::TotpSetupError::StaleSession,
                TotpSetupErrorView::StaleSession,
            ),
            (
                draft::TotpSetupError::StaleRevision,
                TotpSetupErrorView::StaleRevision,
            ),
            (draft::TotpSetupError::NoDraft, TotpSetupErrorView::NoDraft),
            (
                draft::TotpSetupError::ReadOnly,
                TotpSetupErrorView::ReadOnly,
            ),
            (draft::TotpSetupError::Busy, TotpSetupErrorView::Busy),
            (
                draft::TotpSetupError::SaveBlocked,
                TotpSetupErrorView::SaveBlocked,
            ),
            (
                draft::TotpSetupError::UnrecognizedTotp,
                TotpSetupErrorView::UnrecognizedTotp,
            ),
            (
                draft::TotpSetupError::ClipboardEmpty,
                TotpSetupErrorView::ClipboardEmpty,
            ),
            (
                draft::TotpSetupError::ScreenPermissionDenied,
                TotpSetupErrorView::ScreenPermissionDenied,
            ),
            (
                draft::TotpSetupError::ScreenUnavailable,
                TotpSetupErrorView::ScreenUnavailable,
            ),
            (
                draft::TotpSetupError::UnsupportedPlatform,
                TotpSetupErrorView::UnsupportedPlatform,
            ),
            (
                draft::TotpSetupError::FileReadFailed,
                TotpSetupErrorView::FileReadFailed,
            ),
            (
                draft::TotpSetupError::TooLarge,
                TotpSetupErrorView::TooLarge,
            ),
            (
                draft::TotpSetupError::UnsupportedFormat,
                TotpSetupErrorView::UnsupportedFormat,
            ),
            (
                draft::TotpSetupError::InvalidImage,
                TotpSetupErrorView::InvalidImage,
            ),
            (
                draft::TotpSetupError::NoQrFound,
                TotpSetupErrorView::NoQrFound,
            ),
            (
                draft::TotpSetupError::NotOtpAuth,
                TotpSetupErrorView::NotOtpAuth,
            ),
            (
                draft::TotpSetupError::UnsupportedHotp,
                TotpSetupErrorView::UnsupportedHotp,
            ),
            (
                draft::TotpSetupError::MultipleQrCodes,
                TotpSetupErrorView::MultipleQrCodes,
            ),
            (
                draft::TotpSetupError::InvalidConfig,
                TotpSetupErrorView::InvalidConfig,
            ),
        ] {
            let view = TotpSetupStatusView::from(draft::TotpSetupStatus::Failed {
                source: draft::TotpSetupSource::ScreenCapture,
                error,
            });
            assert!(matches!(view, TotpSetupStatusView::Failed { source, error }
                if source == TotpSetupSourceView::ScreenCapture && error == expected));
        }
    }
}
