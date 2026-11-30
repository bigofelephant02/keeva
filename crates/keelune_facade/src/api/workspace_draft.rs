//! Workspace editing interfaces. Draft revisions retain their issuing session.
use keelune_core::{
    FileError, FileResult, FileSelection, Reply, Zeroizing,
    draft::{
        self, AttachmentPickerReply, AttachmentPickerStatus, Change, Error, Revision,
        StandardField, Target, Template,
    },
};

use super::session::{
    EffectView, FileErrorView, OutcomeKind, OutcomeView, ReplyView, adopt_open_file, core,
    file_error,
};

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
            | Error::GeneratorCandidateExpired => Kind::Stale,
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

pub struct DraftAttachmentDecisionView {
    pub token: u64,
    pub name: String,
}

pub struct DraftAttachmentReplyView {
    pub effects: Vec<EffectView>,
    pub draft: Option<DraftView>,
    pub decision: Option<DraftAttachmentDecisionView>,
    pub issue: Option<DraftIssueView>,
    pub file_error: Option<FileErrorView>,
}

impl From<AttachmentPickerReply> for DraftAttachmentReplyView {
    fn from(reply: AttachmentPickerReply) -> Self {
        let mut view = Self {
            effects: ReplyView::from(Reply {
                effects: reply.effects,
                events: Vec::new(),
            })
            .effects,
            draft: None,
            decision: None,
            issue: None,
            file_error: None,
        };
        match reply.status {
            Some(AttachmentPickerStatus::Accepted(draft)) => {
                let session = draft.revision.session().to_owned();
                view.draft = Some(DraftView::project(&session, *draft));
            }
            Some(AttachmentPickerStatus::ConfirmReplacement { token, name }) => {
                view.decision = Some(DraftAttachmentDecisionView {
                    token,
                    name: name.to_string(),
                });
            }
            Some(AttachmentPickerStatus::Rejected(error)) => view.issue = Some(error.into()),
            Some(AttachmentPickerStatus::ReadFailed(error)) => {
                view.file_error = Some(match error {
                    FileError::NotFound => FileErrorView::NotFound,
                    FileError::PermissionDenied => FileErrorView::PermissionDenied,
                    FileError::Io => FileErrorView::Io,
                });
            }
            None => {}
        }
        view
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_pick_draft_attachment(
    session: String,
    revision: String,
    operation: u64,
) -> Result<DraftAttachmentReplyView, DraftIssueView> {
    let revision = Revision::from_reference(&revision).ok_or(Error::StaleRevision)?;
    Ok(core()
        .pick_draft_attachment(&session, &revision, operation)?
        .into())
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_decide_draft_attachment(token: u64, replace: bool) -> DraftAttachmentReplyView {
    core().decide_draft_attachment(token, replace).into()
}

/// A file-open receipt transfers the owned descriptor to Rust for bounded reading.
/// This runs on FRB's asynchronous executor and never returns attachment bytes.
pub fn workspace_report_draft_attachment(outcome: OutcomeView) -> DraftAttachmentReplyView {
    let result = match outcome.kind {
        OutcomeKind::FileSelected => {
            FileResult::Selected(outcome.selection.map(|file| FileSelection {
                reference: file.reference,
                file_name: file.file_name,
                directory: None,
                writable: None,
            }))
        }
        OutcomeKind::AccessLease => outcome
            .lease
            .map_or(FileResult::Failed(FileError::Io), FileResult::Lease),
        OutcomeKind::FileOpened => adopt_open_file(outcome.fd, None),
        OutcomeKind::AccessFailed => FileResult::Failed(file_error(outcome.error)),
        _ => FileResult::Failed(FileError::Io),
    };
    core().report_draft_attachment(outcome.token, result).into()
}
