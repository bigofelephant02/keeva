//! The unlock page sees stable vault IDs. The host alone transports system resources.
use super::remote::VaultSourceKindView;
use super::session::{OpenErrorView, QuickUnlockErrorView, ReplyView, core};
use super::vault::{KdfKindView, UnavailableReasonView};
use keelune_core as domain;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AccessPhase {
    Welcome,
    Restoring,
    Checking,
    Locked,
    Unlocking,
    Unlocked,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AccessIntentKind {
    OpenOfflineCache,
    OpenFile,
    SelectRecent,
    Retry,
    Reauthorize,
    ChooseKeyFile,
    ClearKeyFile,
    UnlockWithPassword,
    QuickUnlock,
    ForgetRecent,
    RevealRecent,
}

/// Credentials are transient and must never be formatted for logging.
pub struct AccessIntent {
    pub kind: AccessIntentKind,
    pub id: Option<String>,
    pub secret: Option<String>,
}

pub struct AccessAction {
    pub kind: AccessIntentKind,
    pub id: Option<String>,
    pub enabled: bool,
}

pub struct VaultSummary {
    pub id: String,
    pub source_kind: VaultSourceKindView,
    pub source_label: Option<String>,
    pub connection_id: Option<String>,
    pub display_name: Option<String>,
    pub file_name: String,
    pub directory: String,
    pub kdbx_minor: Option<u16>,
    pub kdf: Option<KdfKindView>,
    pub last_opened_ms: Option<u64>,
    pub read_only: bool,
    pub unavailable_reason: Option<UnavailableReasonView>,
    pub key_file_name: Option<String>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AccessIssueKind {
    Open,
    Password,
    KeyFile,
    DifferentFile,
    Quick,
    RequiresPassword,
    SaveFailed,
    Unavailable,
}

pub struct AccessIssue {
    pub serial: u64,
    pub id: Option<String>,
    pub kind: AccessIssueKind,
    pub open_error: Option<OpenErrorView>,
    pub quick_error: Option<QuickUnlockErrorView>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BiometricMethod {
    TouchId,
    FaceId,
    Fingerprint,
    Device,
    WindowsHello,
}

pub struct AccessView {
    pub biometric: Option<BiometricMethod>,
    pub phase: AccessPhase,
    pub target: Option<VaultSummary>,
    pub recent: Vec<VaultSummary>,
    pub actions: Vec<AccessAction>,
    pub issue: Option<AccessIssue>,
}

impl From<domain::VaultSummary> for VaultSummary {
    fn from(row: domain::VaultSummary) -> Self {
        Self {
            id: row.id,
            source_kind: row.source_kind.into(),
            source_label: row.source_label,
            connection_id: row.connection_id,
            display_name: row.display_name,
            file_name: row.file_name,
            directory: row.directory,
            kdbx_minor: row.kdbx_minor,
            kdf: row.kdf.map(Into::into),
            last_opened_ms: row.last_opened_ms,
            read_only: row.read_only,
            unavailable_reason: row.unavailable_reason.map(Into::into),
            key_file_name: row.key_file_name,
        }
    }
}

impl From<domain::AccessIssue> for AccessIssue {
    fn from(issue: domain::AccessIssue) -> Self {
        use domain::AccessIssueKind as I;
        let (kind, open_error, quick_error) = match issue.kind {
            I::Open(error) => (AccessIssueKind::Open, Some(error.into()), None),
            I::Password(error) => (AccessIssueKind::Password, Some(error.into()), None),
            I::KeyFile => (AccessIssueKind::KeyFile, None, None),
            I::DifferentFile => (AccessIssueKind::DifferentFile, None, None),
            I::Quick(error) => (AccessIssueKind::Quick, None, Some(error.into())),
            I::RequiresPassword => (AccessIssueKind::RequiresPassword, None, None),
            I::SaveFailed => (AccessIssueKind::SaveFailed, None, None),
            I::Unavailable => (AccessIssueKind::Unavailable, None, None),
        };
        Self {
            serial: issue.serial,
            id: issue.id,
            kind,
            open_error,
            quick_error,
        }
    }
}

impl From<domain::AccessView> for AccessView {
    fn from(view: domain::AccessView) -> Self {
        Self {
            phase: view.phase.into(),
            biometric: view.biometric.map(Into::into),
            target: view.target.map(Into::into),
            recent: view.recent.into_iter().map(Into::into).collect(),
            actions: view
                .actions
                .into_iter()
                .map(|action| AccessAction {
                    kind: action.kind.into(),
                    id: action.id,
                    enabled: action.enabled,
                })
                .collect(),
            issue: view.issue.map(Into::into),
        }
    }
}

impl TryFrom<AccessIntent> for domain::AccessIntent {
    type Error = OpenErrorView;
    fn try_from(intent: AccessIntent) -> Result<Self, Self::Error> {
        let secret = intent.secret.map(domain::Zeroizing::new);
        let id = || intent.id.ok_or(OpenErrorView::NoSuchItem);
        Ok(match intent.kind {
            // Offline recovery has its own Core entry point, not a substitute access intent.
            AccessIntentKind::OpenOfflineCache => return Err(OpenErrorView::Unsupported),
            AccessIntentKind::OpenFile => Self::OpenFile,
            AccessIntentKind::SelectRecent => Self::SelectRecent(id()?),
            AccessIntentKind::Retry => Self::Retry(id()?),
            AccessIntentKind::Reauthorize => Self::Reauthorize(id()?),
            AccessIntentKind::ChooseKeyFile => Self::ChooseKeyFile(id()?),
            AccessIntentKind::ClearKeyFile => Self::ClearKeyFile(id()?),
            AccessIntentKind::QuickUnlock => Self::QuickUnlock(id()?),
            AccessIntentKind::ForgetRecent => Self::ForgetRecent(id()?),
            AccessIntentKind::RevealRecent => Self::RevealRecent(id()?),
            AccessIntentKind::UnlockWithPassword => Self::UnlockWithPassword {
                id: id()?,
                secret: secret.unwrap_or_default(),
            },
        })
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn access_view() -> AccessView {
    core().access_view().into()
}

pub fn submit_access(intent: AccessIntent) -> Result<ReplyView, OpenErrorView> {
    Ok(core().submit_access(intent.try_into()?).into())
}

/// The host supplies the clock. Rust alone selects and revokes the access operation.
pub fn submit_access_at(intent: AccessIntent, now_ms: u64) -> Result<ReplyView, OpenErrorView> {
    if intent.kind == AccessIntentKind::OpenOfflineCache {
        // A secret is never needed for cache selection. Clear unexpected transient input.
        let _secret = intent.secret.map(domain::Zeroizing::new);
        let id = intent.id.ok_or(OpenErrorView::NoSuchItem)?;
        return core()
            .open_offline_cache(&id, now_ms)
            .map(Into::into)
            .map_err(|error| match error {
                domain::RemoteError::NotFound => OpenErrorView::NotFound,
                domain::RemoteError::NotStarted => OpenErrorView::StaleSession,
                domain::RemoteError::Busy => OpenErrorView::Busy,
                domain::RemoteError::AuthExpired => OpenErrorView::PermissionDenied,
                domain::RemoteError::TooLarge => OpenErrorView::TooLarge,
                domain::RemoteError::Unsupported | domain::RemoteError::DropboxNotConfigured => {
                    OpenErrorView::Unsupported
                }
                _ => OpenErrorView::Io,
            });
    }
    Ok(core().submit_access_at(intent.try_into()?, now_ms).into())
}

pub fn start_access(app_data_dir: String) -> ReplyView {
    core().start(app_data_dir.into()).into()
}
pub fn shutdown() -> ReplyView {
    core().shutdown().into()
}
pub enum DropContextView {
    Access,
    TotpSetup { session: String, revision: String },
}

#[flutter_rust_bridge::frb(sync)]
pub fn file_dropped(handle: String, context: Option<DropContextView>) -> ReplyView {
    let context = match context {
        None | Some(DropContextView::Access) => domain::DropContext::Access,
        Some(DropContextView::TotpSetup { session, revision }) => domain::DropContext::TotpSetup {
            session,
            revision: domain::draft::Revision::from_reference(&revision),
        },
    };
    core().file_dropped_in_context(handle, context).into()
}

impl From<domain::AccessPhase> for AccessPhase {
    fn from(value: domain::AccessPhase) -> Self {
        match value {
            domain::AccessPhase::Welcome => Self::Welcome,
            domain::AccessPhase::Restoring => Self::Restoring,
            domain::AccessPhase::Checking => Self::Checking,
            domain::AccessPhase::Locked => Self::Locked,
            domain::AccessPhase::Unlocking => Self::Unlocking,
            domain::AccessPhase::Unlocked => Self::Unlocked,
        }
    }
}

impl From<domain::AccessActionKind> for AccessIntentKind {
    fn from(value: domain::AccessActionKind) -> Self {
        match value {
            domain::AccessActionKind::OpenOfflineCache => Self::OpenOfflineCache,
            domain::AccessActionKind::OpenFile => Self::OpenFile,
            domain::AccessActionKind::SelectRecent => Self::SelectRecent,
            domain::AccessActionKind::Retry => Self::Retry,
            domain::AccessActionKind::Reauthorize => Self::Reauthorize,
            domain::AccessActionKind::ChooseKeyFile => Self::ChooseKeyFile,
            domain::AccessActionKind::ClearKeyFile => Self::ClearKeyFile,
            domain::AccessActionKind::UnlockWithPassword => Self::UnlockWithPassword,
            domain::AccessActionKind::QuickUnlock => Self::QuickUnlock,
            domain::AccessActionKind::ForgetRecent => Self::ForgetRecent,
            domain::AccessActionKind::RevealRecent => Self::RevealRecent,
        }
    }
}

pub fn set_quick_unlock(id: String, enabled: bool, now_ms: u64) -> ReplyView {
    core().set_quick_unlock(&id, enabled, now_ms).into()
}

impl From<domain::BiometricMethod> for BiometricMethod {
    fn from(value: domain::BiometricMethod) -> Self {
        match value {
            domain::BiometricMethod::TouchId => Self::TouchId,
            domain::BiometricMethod::FaceId => Self::FaceId,
            domain::BiometricMethod::Fingerprint => Self::Fingerprint,
            domain::BiometricMethod::Device => Self::Device,
            domain::BiometricMethod::WindowsHello => Self::WindowsHello,
        }
    }
}

impl From<BiometricMethod> for domain::BiometricMethod {
    fn from(value: BiometricMethod) -> Self {
        match value {
            BiometricMethod::TouchId => Self::TouchId,
            BiometricMethod::FaceId => Self::FaceId,
            BiometricMethod::Fingerprint => Self::Fingerprint,
            BiometricMethod::Device => Self::Device,
            BiometricMethod::WindowsHello => Self::WindowsHello,
        }
    }
}

#[cfg(test)]
mod drop_context_tests {
    use super::*;
    use crate::api::session::{EffectView, EventView};
    use crate::api::workspace_draft::{
        TotpSetupErrorView, TotpSetupSourceView, TotpSetupStatusView,
    };

    #[test]
    fn offline_action_is_exposed_without_substituting_retry() {
        let view = domain::AccessView {
            biometric: None,
            phase: domain::AccessPhase::Welcome,
            target: None,
            recent: Vec::new(),
            actions: vec![domain::AccessAction {
                kind: domain::AccessActionKind::OpenOfflineCache,
                id: Some("synthetic-vault".into()),
                enabled: true,
            }],
            issue: None,
        };
        let actions = AccessView::from(view).actions;
        assert_eq!(
            actions.len(),
            1,
            "Rust's offline recovery action must reach the UI"
        );
        assert_eq!(actions[0].id.as_deref(), Some("synthetic-vault"));
        assert!(actions[0].enabled);
        assert_eq!(actions[0].kind, AccessIntentKind::OpenOfflineCache);
    }

    #[test]
    fn offline_access_uses_its_exact_core_entry_point_and_requires_a_vault_id() {
        assert!(matches!(
            submit_access_at(
                AccessIntent {
                    kind: AccessIntentKind::OpenOfflineCache,
                    id: None,
                    secret: None,
                },
                100_000
            ),
            Err(OpenErrorView::NoSuchItem)
        ));
        assert!(matches!(
            submit_access_at(
                AccessIntent {
                    kind: AccessIntentKind::OpenOfflineCache,
                    id: Some("synthetic-not-started-vault".into()),
                    secret: None,
                },
                100_000
            ),
            Err(OpenErrorView::StaleSession)
        ));
        let intent = AccessIntent {
            kind: AccessIntentKind::OpenOfflineCache,
            id: Some("synthetic-vault".into()),
            secret: None,
        };
        assert!(matches!(
            domain::AccessIntent::try_from(intent),
            Err(OpenErrorView::Unsupported)
        ));
    }

    #[test]
    fn vault_summary_preserves_the_core_source_kind_and_label() {
        let summary = VaultSummary::from(domain::VaultSummary {
            id: "synthetic-vault".into(),
            source_kind: domain::VaultSourceKind::Dropbox,
            source_label: Some("Synthetic source".into()),
            connection_id: Some("synthetic-connection".into()),
            display_name: None,
            file_name: "synthetic.kdbx".into(),
            directory: "/synthetic".into(),
            kdbx_minor: None,
            kdf: None,
            last_opened_ms: None,
            read_only: true,
            unavailable_reason: Some(domain::UnavailableReason::AuthExpired),
            key_file_name: None,
        });
        assert_eq!(summary.source_kind, VaultSourceKindView::Dropbox);
        assert_eq!(summary.source_label.as_deref(), Some("Synthetic source"));
        assert_eq!(
            summary.unavailable_reason,
            Some(UnavailableReasonView::AuthExpired)
        );
    }

    #[test]
    fn totp_drop_context_rejects_malformed_revision_and_stale_workspace_without_leaking_handles() {
        for (revision, expected) in [
            ("malformed".to_owned(), TotpSetupErrorView::StaleRevision),
            (
                "missing-workspace/00000000-0000-0000-0000-000000000000/0".to_owned(),
                TotpSetupErrorView::StaleSession,
            ),
        ] {
            let reply = file_dropped(
                "synthetic-handle".into(),
                Some(DropContextView::TotpSetup {
                    session: "missing-workspace".into(),
                    revision,
                }),
            );
            assert!(
                matches!(reply.effects.as_slice(), [EffectView::DiscardHandle { handle }]
                if handle == "synthetic-handle")
            );
            assert!(matches!(reply.events.as_slice(), [EventView::TotpSetup {
                status: TotpSetupStatusView::Failed { source: TotpSetupSourceView::DropImage, error }
            }] if *error == expected));
            assert!(!reply.changed);
        }
    }
}
