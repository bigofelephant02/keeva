//! Submit a draft and relay file operation results. The save state stays in Core.
use keelune_core::{FileError, FileIdentity, FileResult, draft::Revision, save};

use super::session::{FileErrorView, adopt_open_file, core, file_error};

#[derive(Clone, Copy)]
pub enum DraftSaveIssueView {
    Busy,
    Unavailable,
    Expired,
    NoChanges,
    TitleRequired,
    Conflict,
    NotFound,
    PermissionDenied,
    Unsupported,
    Limit,
    Candidate,
    StageFailed,
    WriteFailed,
    ReadFailed,
    ReadbackUnavailable,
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
        }
    }
}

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

pub struct PreparedFileView {
    pub reference: String,
    pub identity_scope: String,
    pub identity_value: String,
}

impl From<save::PreparedFile> for PreparedFileView {
    fn from(file: save::PreparedFile) -> Self {
        Self {
            reference: file.reference,
            identity_scope: file.identity.scope,
            identity_value: file.identity.value,
        }
    }
}

impl From<PreparedFileView> for save::PreparedFile {
    fn from(file: PreparedFileView) -> Self {
        Self {
            reference: file.reference,
            identity: FileIdentity {
                scope: file.identity_scope,
                value: file.identity_value,
            },
        }
    }
}

#[derive(Default)]
pub struct DraftSaveEffectView {
    pub kind: Option<DraftSaveEffectKindView>,
    pub token: u64,
    pub reference: String,
    pub expected: Option<FileVersionView>,
    pub prepared: Option<PreparedFileView>,
    pub prepared_digest: Option<Vec<u8>>,
}

#[derive(Clone, Copy)]
pub enum DraftSaveEffectKindView {
    BeginAccess,
    OpenFile,
    EndAccess,
    StageSiblingFile,
    PublishIfUnchanged,
    DiscardPreparedFile,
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
            save::Effect::Stage { token, reference } => Self {
                kind: Some(Kind::StageSiblingFile),
                token,
                reference,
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
            },
            save::Effect::Discard { prepared } => Self {
                kind: Some(Kind::DiscardPreparedFile),
                prepared: Some(prepared.into()),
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
    RecentSaveFailed,
}

pub struct DraftSaveEventView {
    pub kind: DraftSaveEventKindView,
    pub issue: Option<DraftSaveIssueView>,
    pub entry_id: Option<String>,
    pub group_id: Option<String>,
}

impl From<save::Event> for DraftSaveEventView {
    fn from(event: save::Event) -> Self {
        use DraftSaveEventKindView as Kind;
        let (kind, issue, entry_id, group_id) = match event {
            save::Event::Failed(error) => (Kind::Failed, Some(error.into()), None, None),
            save::Event::Saved { entry, group } => (Kind::Saved, None, Some(entry), Some(group)),
            save::Event::RecentSaveFailed => (Kind::RecentSaveFailed, None, None, None),
        };
        Self {
            kind,
            issue,
            entry_id,
            group_id,
        }
    }
}

pub struct DraftSaveReplyView {
    pub effects: Vec<DraftSaveEffectView>,
    pub events: Vec<DraftSaveEventView>,
}

impl From<save::Reply> for DraftSaveReplyView {
    fn from(reply: save::Reply) -> Self {
        Self {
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
    FileStaged,
    StageFailed,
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
            Kind::FileStaged => Self::Staged {
                token,
                result: value.prepared.map(Into::into).ok_or(FileError::Io),
            },
            Kind::StageFailed => Self::Staged {
                token,
                result: Err(error()),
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
