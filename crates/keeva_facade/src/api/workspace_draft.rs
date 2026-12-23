//! Workspace editing interfaces. Draft revisions retain their issuing session.
use keeva_core::{
    Zeroizing,
    draft::{Error, Revision},
};

use super::session::{FileErrorView, core};
use super::ui::{CommandResultView, dispatch_reply};
use super::vault::{EntryGlyphKindView, FieldRoleView, PasskeySummaryView};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DraftTemplateView {
    Login,
    SecureNote,
    BankCard,
    Identity,
    Server,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TemplateFieldKindView {
    Title,
    Username,
    Password,
    Url,
    Notes,
    Cardholder,
    CardNumber,
    ExpiryDate,
    SecurityCode,
    FullName,
    IdNumber,
    BirthDate,
    Host,
    Port,
    PrivateKey,
}

#[derive(Clone)]
pub struct DraftFieldView {
    pub name: String,
    pub role: FieldRoleView,
    pub value: String,
    pub is_protected: bool,
    pub is_secret: bool,
    pub fixed_name: bool,
    pub template_field_kind: Option<TemplateFieldKindView>,
}

#[derive(Clone, Copy)]
pub enum DraftStandardFieldView {
    Username,
    Password,
    Url,
    Notes,
}

#[derive(Clone)]
pub struct DraftRemovedFieldView {
    pub name: String,
    pub role: FieldRoleView,
    pub fixed_name: bool,
    pub index: u32,
    pub template_field_kind: Option<TemplateFieldKindView>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DraftOrderedFieldView {
    pub name: String,
    pub role: FieldRoleView,
    pub is_removed: bool,
    pub value: Option<String>,
    pub is_protected: bool,
    pub is_secret: bool,
    pub fixed_name: bool,
    pub removed_index: Option<u32>,
    pub template_field_kind: Option<TemplateFieldKindView>,
}

#[derive(Clone, Copy)]
pub enum DraftAttachmentStateView {
    Saved,
    Added,
    Replacement,
}

#[derive(Clone)]
pub struct DraftAttachmentView {
    pub name: String,
    pub size: u64,
    pub state: DraftAttachmentStateView,
    pub slow_save_warning: bool,
}

#[derive(Clone)]
pub struct DraftView {
    pub draft_id: String,
    pub revision: String,
    pub entry_id: Option<String>,
    pub group_id: String,
    pub template: Option<DraftTemplateView>,
    pub glyph: EntryGlyphKindView,
    pub tone_slot: u8,
    pub fields: Vec<DraftFieldView>,
    pub ordered_fields: Vec<DraftOrderedFieldView>,
    pub tags: Vec<String>,
    pub has_totp: bool,
    pub supports_totp: bool,
    pub passkey: Option<PasskeySummaryView>,
    pub attachments: Vec<DraftAttachmentView>,
    pub dirty: bool,
    pub can_undo: bool,
    pub can_redo: bool,
    pub available_standard_fields: Vec<DraftStandardFieldView>,
    pub removed_fields: Vec<DraftRemovedFieldView>,
    pub last_added_field: Option<String>,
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
    RemovePasskey,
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

#[derive(Clone)]
pub struct DraftIssueView {
    pub kind: DraftIssueKindView,
    pub fields: Vec<String>,
}

pub(crate) fn workspace_begin_draft_with(
    target: &keeva_core::Core,
    session: String,
    entry_id: Option<String>,
    group_id: Option<String>,
) -> Result<DraftView, DraftIssueView> {
    Ok(target
        .begin_draft_for(&session, entry_id.as_deref(), group_id.as_deref())?
        .into())
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_begin_draft(
    session: String,
    entry_id: Option<String>,
    group_id: Option<String>,
) -> Result<DraftView, DraftIssueView> {
    workspace_begin_draft_with(core(), session, entry_id, group_id)
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_resume_draft(session: String) -> Result<Option<DraftView>, DraftIssueView> {
    Ok(core().resume_draft(&session)?.map(Into::into))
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
    Ok(value.into())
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
    Ok(value.into())
}

#[derive(Clone)]
pub enum DraftAttachmentStatusView {
    Accepted { draft: Box<DraftView> },
    ConfirmReplacement { token: u64, name: String },
    Rejected { issue: DraftIssueView },
    ReadFailed { error: FileErrorView },
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_pick_draft_attachment(
    session: String,
    revision: String,
    operation: u64,
) -> Result<CommandResultView, DraftIssueView> {
    let revision = Revision::from_reference(&revision).ok_or(Error::StaleRevision)?;
    Ok(dispatch_reply(
        core().pick_draft_attachment(&session, &revision, operation)?,
    ))
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_decide_draft_attachment(token: u64, replace: bool) -> CommandResultView {
    dispatch_reply(core().decide_draft_attachment(token, replace))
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

/// This projection contains a live code, never the configuration URI or seed.
#[derive(Clone)]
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

#[derive(Clone)]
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

fn totp_revision(reference: Option<&str>) -> Result<Option<Revision>, TotpSetupErrorView> {
    reference
        .map(|value| Revision::from_reference(value).ok_or(TotpSetupErrorView::StaleRevision))
        .transpose()
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_begin_draft_totp_pick_image(
    session: String,
    revision: Option<String>,
) -> Result<CommandResultView, TotpSetupErrorView> {
    let revision = totp_revision(revision.as_deref())?;
    Ok(dispatch_reply(core().begin_draft_totp_pick_image(
        &session,
        revision.as_ref(),
    )?))
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_begin_draft_totp_clipboard_image(
    session: String,
    revision: Option<String>,
) -> Result<CommandResultView, TotpSetupErrorView> {
    let revision = totp_revision(revision.as_deref())?;
    Ok(dispatch_reply(core().begin_draft_totp_clipboard_image(
        &session,
        revision.as_ref(),
    )?))
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_begin_draft_totp_screen_capture(
    session: String,
    revision: Option<String>,
    display_id: Option<u32>,
) -> Result<CommandResultView, TotpSetupErrorView> {
    let revision = totp_revision(revision.as_deref())?;
    Ok(dispatch_reply(core().begin_draft_totp_screen_capture(
        &session,
        revision.as_ref(),
        display_id,
    )?))
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_begin_draft_totp_photo_image(
    session: String,
    revision: Option<String>,
) -> Result<CommandResultView, TotpSetupErrorView> {
    let revision = totp_revision(revision.as_deref())?;
    Ok(dispatch_reply(core().begin_draft_totp_photo_image(
        &session,
        revision.as_ref(),
    )?))
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_begin_draft_totp_camera_image(
    session: String,
    revision: Option<String>,
) -> Result<CommandResultView, TotpSetupErrorView> {
    let revision = totp_revision(revision.as_deref())?;
    Ok(dispatch_reply(core().begin_draft_totp_camera_image(
        &session,
        revision.as_ref(),
    )?))
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_preview_draft_totp_manual(
    session: String,
    revision: Option<String>,
    input: String,
) -> Result<TotpPreviewView, TotpSetupErrorView> {
    let input = Zeroizing::new(input);
    let revision = totp_revision(revision.as_deref())?;
    Ok(core()
        .preview_draft_totp_manual_now(&session, revision.as_ref(), input)?
        .into())
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_refresh_draft_totp_preview(
    session: String,
    revision: Option<String>,
    candidate: u64,
) -> Result<TotpPreviewView, TotpSetupErrorView> {
    let revision = totp_revision(revision.as_deref())?;
    Ok(core()
        .refresh_draft_totp_preview_now(&session, revision.as_ref(), candidate)?
        .into())
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_begin_draft_from_totp_candidate(
    session: String,
    candidate: u64,
) -> Result<DraftView, DraftIssueView> {
    Ok(core()
        .begin_draft_from_totp_candidate(&session, candidate)?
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
    Ok(draft.into())
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_cancel_draft_totp_setup(session: String) -> CommandResultView {
    dispatch_reply(core().cancel_draft_totp_setup(&session))
}

#[cfg(test)]
mod totp_view_tests {
    use super::*;
    use keeva_core::draft::{self, Change, Target, Template};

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

    #[test]
    fn draft_view_projects_ordered_and_removed_fields_glyph_tone_and_attachment_warning() {
        use keepass::{
            Database, DatabaseKey,
            config::{DatabaseVersion, KdfConfig},
            db::{Value, fields},
        };
        use keeva_core::{
            AccessIntent, Core, Effect, FileIdentity, FileRead, FileSelection, Outcome,
        };

        let mut db = Database::new();
        db.config.version = DatabaseVersion::KDB4(0);
        db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
        let existing_entry_uuid = {
            let mut root = db.root_mut();
            let mut entry = root.add_entry();
            entry.set_unprotected(fields::TITLE, "With Attachments");
            entry.add_attachment(
                "under.bin",
                Value::unprotected(vec![0u8; 10 * 1024 * 1024 - 1]),
            );
            entry.add_attachment(
                "at_threshold.bin",
                Value::unprotected(vec![0u8; 10 * 1024 * 1024]),
            );
            entry.id().uuid()
        };
        let mut bytes = Vec::new();
        db.save(&mut bytes, DatabaseKey::new().with_password("synthetic-pw"))
            .unwrap();

        let dir = tempfile::tempdir().unwrap();
        let test_core = Core::new();
        test_core.start(dir.path().to_owned());

        let pick_reply = test_core.submit_access_at(AccessIntent::OpenFile, 1);
        let pick_token = match pick_reply.effects.as_slice() {
            [Effect::PickOpenFile { token, .. }] => *token,
            other => panic!("unexpected pick effects: {other:?}"),
        };
        let picked = test_core.report(
            Outcome::OpenFilePicked {
                token: pick_token,
                result: Ok(Some(FileSelection {
                    reference: "ref-1".into(),
                    display_name: Some("vault.kdbx".into()),
                    directory: None,
                    writable: Some(true),
                })),
            },
            2,
        );
        let inspect_token = match picked.effects.as_slice() {
            [Effect::ReadFile { token, .. }] => *token,
            _ => panic!("file selection must request inspection before publishing the target"),
        };
        test_core.report(
            Outcome::FileRead {
                token: inspect_token,
                result: Ok(FileRead {
                    bytes: Zeroizing::new(bytes.clone()),
                    identity: Some(FileIdentity {
                        scope: "dev".into(),
                        value: "ino-1".into(),
                    }),
                    writable: Some(true),
                }),
            },
            2,
        );
        let id = test_core.access_view().target.unwrap().id;
        let unlock_reply = test_core.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id,
                secret: Zeroizing::new("synthetic-pw".into()),
            },
            3,
        );
        let read_token = match unlock_reply.effects.as_slice() {
            [Effect::ReadFile { token, .. }] => *token,
            other => panic!("unexpected read effects: {other:?}"),
        };
        let _ = test_core.report(
            Outcome::FileRead {
                token: read_token,
                result: Ok(FileRead {
                    bytes: Zeroizing::new(bytes),
                    identity: Some(FileIdentity {
                        scope: "dev".into(),
                        value: "ino-1".into(),
                    }),
                    writable: Some(true),
                }),
            },
            4,
        );

        let start = test_core.workspace_start(1).unwrap();
        let initial = test_core
            .begin_draft(
                &start.session,
                Target::New {
                    template: Template::BankCard,
                    group: None,
                },
            )
            .unwrap();
        let updated = test_core
            .update_draft(
                &start.session,
                &initial.revision,
                1,
                Change::RemoveField {
                    field: "持卡人".into(),
                },
            )
            .unwrap();
        let rev = updated.revision.clone();
        let expected_glyph = EntryGlyphKindView::from(updated.entry_glyph());
        let expected_tone = updated.tone_slot();
        let expected_supports_totp = updated.supports_totp;
        let expected_entry_id = updated.entry_id();
        let view = DraftView::from(updated);

        assert_eq!(view.entry_id, expected_entry_id);
        assert_eq!(view.supports_totp, expected_supports_totp);
        assert!(!view.supports_totp);
        assert_eq!(view.last_added_field, None);
        assert_eq!(view.glyph, expected_glyph);
        assert_eq!(view.tone_slot, expected_tone);
        assert!(!view.ordered_fields.is_empty());
        assert!(view.ordered_fields.iter().any(|item| {
            item.name == "持卡人"
                && item.is_removed
                && item.value.is_none()
                && item.removed_index.is_some()
                && item.role == FieldRoleView::Custom
                && item.template_field_kind == Some(TemplateFieldKindView::Cardholder)
                && !item.is_secret
        }));
        assert!(view.ordered_fields.iter().any(|item| {
            item.name == "Title"
                && !item.is_removed
                && item.value.is_some()
                && item.role == FieldRoleView::Title
                && item.template_field_kind == Some(TemplateFieldKindView::Title)
                && !item.is_secret
        }));
        assert!(view.fields.iter().any(|f| {
            f.name == "卡号"
                && f.is_secret
                && f.template_field_kind == Some(TemplateFieldKindView::CardNumber)
        }));
        assert_eq!(view.fields[0].role, FieldRoleView::Title);
        assert_eq!(view.removed_fields[0].role, FieldRoleView::Custom);
        assert_eq!(
            view.removed_fields[0].template_field_kind,
            Some(TemplateFieldKindView::Cardholder)
        );
        assert!(
            view.ordered_fields.last().map(|f| f.role) == Some(FieldRoleView::Notes),
            "Notes must sort last in ordered_fields"
        );

        test_core.discard_draft(&start.session, &rev).unwrap();

        assert!(matches!(
            workspace_begin_draft_with(
                &test_core,
                start.session.clone(),
                Some("s/e".into()),
                Some("not-allowed".into()),
            ),
            Err(DraftIssueView {
                kind: DraftIssueKindView::InvalidGroup,
                ..
            })
        ));
        let login_draft = workspace_begin_draft_with(&test_core, start.session.clone(), None, None)
            .unwrap_or_else(|e| panic!("unexpected draft issue: {:?}", e.kind));
        assert!(login_draft.supports_totp);
        assert_eq!(login_draft.last_added_field, None);
        let added = DraftView::from(
            test_core
                .update_draft(
                    &start.session,
                    &Revision::from_reference(&login_draft.revision).unwrap(),
                    1,
                    Change::AddField {
                        name: Zeroizing::new("ApiKey".into()),
                        value: Zeroizing::new("synthetic-api-key".into()),
                        protected: true,
                    },
                )
                .unwrap(),
        );
        assert_eq!(added.last_added_field.as_deref(), Some("ApiKey"));
        let unprotected_pw = DraftView::from(
            test_core
                .update_draft(
                    &start.session,
                    &Revision::from_reference(&added.revision).unwrap(),
                    2,
                    Change::SetProtection {
                        field: fields::PASSWORD.into(),
                        protected: false,
                    },
                )
                .unwrap(),
        );
        assert_eq!(unprotected_pw.last_added_field, None);
        assert!(
            unprotected_pw
                .fields
                .iter()
                .find(|f| f.role == FieldRoleView::Password)
                .is_some_and(|f| !f.is_protected && f.is_secret)
        );
        test_core
            .discard_draft(
                &start.session,
                &Revision::from_reference(&unprotected_pw.revision).unwrap(),
            )
            .unwrap();

        let existing_id = format!("{}/{}", start.session, existing_entry_uuid);
        let existing_draft = workspace_begin_draft_with(
            &test_core,
            start.session.clone(),
            Some(existing_id.clone()),
            None,
        )
        .unwrap_or_else(|e| panic!("unexpected draft issue: {:?}", e.kind));
        assert_eq!(
            existing_draft.entry_id.as_deref(),
            Some(existing_id.as_str())
        );
        let existing_view = existing_draft;
        assert!(
            !existing_view
                .attachments
                .iter()
                .find(|a| a.name == "under.bin")
                .unwrap()
                .slow_save_warning
        );
        assert!(
            existing_view
                .attachments
                .iter()
                .find(|a| a.name == "at_threshold.bin")
                .unwrap()
                .slow_save_warning
        );
    }
}
