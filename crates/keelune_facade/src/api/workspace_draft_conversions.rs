use super::workspace_draft::{
    DraftAttachmentStateView, DraftAttachmentView, DraftChangeKindView, DraftChangeView,
    DraftFieldView, DraftIssueKindView, DraftIssueView, DraftOrderedFieldView,
    DraftRemovedFieldView, DraftStandardFieldView, DraftTemplateView, DraftView,
    TemplateFieldKindView, TemplateFieldSpecView, TotpPreviewView, TotpSetupErrorView,
    TotpSetupSourceView, TotpSetupStatusView,
};
use keelune_core::{
    Zeroizing,
    draft::{
        self, AttachmentPickerStatus, Change, Error, StandardField, Template, TemplateFieldKind,
        TemplateFieldSpec,
    },
};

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

impl From<TemplateFieldKind> for TemplateFieldKindView {
    fn from(kind: TemplateFieldKind) -> Self {
        match kind {
            TemplateFieldKind::Title => Self::Title,
            TemplateFieldKind::Username => Self::Username,
            TemplateFieldKind::Password => Self::Password,
            TemplateFieldKind::Url => Self::Url,
            TemplateFieldKind::Notes => Self::Notes,
            TemplateFieldKind::Cardholder => Self::Cardholder,
            TemplateFieldKind::CardNumber => Self::CardNumber,
            TemplateFieldKind::ExpiryDate => Self::ExpiryDate,
            TemplateFieldKind::SecurityCode => Self::SecurityCode,
            TemplateFieldKind::FullName => Self::FullName,
            TemplateFieldKind::IdNumber => Self::IdNumber,
            TemplateFieldKind::BirthDate => Self::BirthDate,
            TemplateFieldKind::Host => Self::Host,
            TemplateFieldKind::Port => Self::Port,
            TemplateFieldKind::PrivateKey => Self::PrivateKey,
        }
    }
}

impl From<TemplateFieldSpec> for TemplateFieldSpecView {
    fn from(spec: TemplateFieldSpec) -> Self {
        Self {
            kind: spec.kind.into(),
            storage_key: spec.storage_key.to_owned(),
            protected: spec.protected,
        }
    }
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

fn project_ordered_fields(value: &draft::View) -> Vec<DraftOrderedFieldView> {
    let template = value.form.template;
    value
        .ordered_fields()
        .into_iter()
        .map(|item| {
            let role = item.role().into();
            let is_secret = item.is_secret();
            let template_field_kind = item.template_field_kind(template).map(Into::into);
            match item {
                draft::ViewFieldItem::Active(field) => DraftOrderedFieldView {
                    name: field.name.to_string(),
                    role,
                    is_removed: false,
                    value: Some(field.value.to_string()),
                    is_protected: field.protected,
                    is_secret,
                    fixed_name: field.fixed_name,
                    removed_index: None,
                    template_field_kind,
                },
                draft::ViewFieldItem::Removed(removed) => DraftOrderedFieldView {
                    name: removed.name.to_string(),
                    role,
                    is_removed: true,
                    value: None,
                    is_protected: false,
                    is_secret,
                    fixed_name: removed.fixed_name,
                    removed_index: Some(removed.index as u32),
                    template_field_kind,
                },
            }
        })
        .collect()
}

fn project_active_fields(
    fields: Vec<draft::Field>,
    template: Option<Template>,
) -> Vec<DraftFieldView> {
    fields
        .into_iter()
        .map(|field| {
            let role = field.role().into();
            let is_secret = field.is_secret();
            let template_field_kind = field.template_field_kind(template).map(Into::into);
            DraftFieldView {
                name: field.name.to_string(),
                role,
                value: field.value.to_string(),
                is_protected: field.protected,
                is_secret,
                fixed_name: field.fixed_name,
                template_field_kind,
            }
        })
        .collect()
}

fn project_attachments(attachments: Vec<draft::Attachment>) -> Vec<DraftAttachmentView> {
    attachments
        .into_iter()
        .map(|attachment| {
            let slow_save_warning = attachment.slow_save_warning();
            DraftAttachmentView {
                name: attachment.name.to_string(),
                size: attachment.size as u64,
                state: match attachment.state {
                    draft::AttachmentState::Saved => DraftAttachmentStateView::Saved,
                    draft::AttachmentState::Added => DraftAttachmentStateView::Added,
                    draft::AttachmentState::Replacement => DraftAttachmentStateView::Replacement,
                },
                slow_save_warning,
            }
        })
        .collect()
}

fn project_removed_fields(
    removed_fields: Vec<draft::RemovedField>,
    template: Option<Template>,
) -> Vec<DraftRemovedFieldView> {
    removed_fields
        .into_iter()
        .map(|removed| {
            let role = removed.role().into();
            let template_field_kind = removed.template_field_kind(template).map(Into::into);
            DraftRemovedFieldView {
                name: removed.name.to_string(),
                role,
                fixed_name: removed.fixed_name,
                index: removed.index as u32,
                template_field_kind,
            }
        })
        .collect()
}

impl From<draft::View> for DraftView {
    fn from(value: draft::View) -> Self {
        let entry_id = value.entry_id();
        let glyph = value.entry_glyph().into();
        let tone_slot = value.tone_slot();
        let ordered_fields = project_ordered_fields(&value);
        let form = value.form;
        let template = form.template;
        let has_totp = form.has_totp();
        Self {
            draft_id: value.revision.draft_id().to_string(),
            revision: value.revision.reference(),
            entry_id,
            group_id: form.group.to_string(),
            template: template.map(Into::into),
            glyph,
            tone_slot,
            fields: project_active_fields(form.fields, template),
            ordered_fields,
            tags: form.tags.into_iter().map(|tag| tag.to_string()).collect(),
            has_totp,
            supports_totp: value.supports_totp,
            attachments: project_attachments(form.attachments),
            dirty: value.dirty,
            can_undo: value.can_undo,
            can_redo: value.can_redo,
            available_standard_fields: value
                .available_standard_fields
                .into_iter()
                .map(Into::into)
                .collect(),
            removed_fields: project_removed_fields(value.removed_fields, template),
            last_added_field: value.last_added_field.map(|field| field.to_string()),
        }
    }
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

impl From<AttachmentPickerStatus> for super::workspace_draft::DraftAttachmentStatusView {
    fn from(status: AttachmentPickerStatus) -> Self {
        match status {
            AttachmentPickerStatus::Accepted(draft) => Self::Accepted {
                draft: Box::new(DraftView::from(*draft)),
            },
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
