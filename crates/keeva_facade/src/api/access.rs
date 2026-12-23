//! The unlock page sees stable vault IDs. The host alone transports system resources.
use super::remote::VaultSourceKindView;
use super::session::{OpenErrorView, QuickUnlockErrorView, core};
use super::ui::{CommandResultView, dispatch_reply, dispatch_reply_wait};
use super::vault::UnavailableReasonView;
use keeva_core as domain;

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
    pub file_name: Option<String>,
    pub directory: String,
    pub kdbx_minor: Option<u16>,
    pub last_opened_ms: Option<u64>,
    pub read_only: bool,
    pub unavailable_reason: Option<UnavailableReasonView>,
    pub key_file_name: Option<String>,
    pub can_reveal_in_file_manager: bool,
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

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AccessIssue {
    pub serial: u64,
    pub id: Option<String>,
    pub kind: AccessIssueKind,
    pub open_error: Option<OpenErrorView>,
    pub quick_error: Option<QuickUnlockErrorView>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum RecoveryActionKindView {
    PickOriginalFile,
    ReauthorizeDropbox,
    ReauthorizeWebDav { connection_id: String },
    Retry,
    OpenOfflineCache,
    ChooseAnother,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RecoveryActionView {
    pub kind: RecoveryActionKindView,
    pub id: Option<String>,
    pub enabled: bool,
    pub is_primary: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AccessRecoveryView {
    pub reason: UnavailableReasonView,
    pub actions: Vec<RecoveryActionView>,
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
    pub recovery: Option<AccessRecoveryView>,
    pub issue: Option<AccessIssue>,
    pub auto_quick_unlock_ready: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum WindowVisibilityView {
    Foreground,
    Inactive,
    Hidden,
    Detached,
}

impl From<WindowVisibilityView> for domain::WindowVisibility {
    fn from(value: WindowVisibilityView) -> Self {
        match value {
            WindowVisibilityView::Foreground => Self::Foreground,
            WindowVisibilityView::Inactive => Self::Inactive,
            WindowVisibilityView::Hidden => Self::Hidden,
            WindowVisibilityView::Detached => Self::Detached,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct UnlockPresentationView {
    pub intro_done: bool,
    pub page_unobstructed: bool,
    pub has_password_draft: bool,
}

impl From<UnlockPresentationView> for domain::UnlockPresentation {
    fn from(value: UnlockPresentationView) -> Self {
        Self {
            intro_done: value.intro_done,
            page_unobstructed: value.page_unobstructed,
            has_password_draft: value.has_password_draft,
        }
    }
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
            last_opened_ms: row.last_opened_ms,
            read_only: row.read_only,
            unavailable_reason: row.unavailable_reason.map(Into::into),
            key_file_name: row.key_file_name,
            can_reveal_in_file_manager: row.can_reveal_in_file_manager,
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
            recovery: view.recovery.map(Into::into),
            issue: view.issue.map(Into::into),
            auto_quick_unlock_ready: view.auto_quick_unlock_ready,
        }
    }
}

impl From<domain::RecoveryActionKind> for RecoveryActionKindView {
    fn from(value: domain::RecoveryActionKind) -> Self {
        match value {
            domain::RecoveryActionKind::PickOriginalFile => Self::PickOriginalFile,
            domain::RecoveryActionKind::ReauthorizeDropbox => Self::ReauthorizeDropbox,
            domain::RecoveryActionKind::ReauthorizeWebDav { connection_id } => {
                Self::ReauthorizeWebDav { connection_id }
            }
            domain::RecoveryActionKind::Retry => Self::Retry,
            domain::RecoveryActionKind::OpenOfflineCache => Self::OpenOfflineCache,
            domain::RecoveryActionKind::ChooseAnother => Self::ChooseAnother,
        }
    }
}

impl From<domain::RecoveryAction> for RecoveryActionView {
    fn from(value: domain::RecoveryAction) -> Self {
        Self {
            kind: value.kind.into(),
            id: value.id,
            enabled: value.enabled,
            is_primary: value.is_primary,
        }
    }
}

impl From<domain::AccessRecovery> for AccessRecoveryView {
    fn from(value: domain::AccessRecovery) -> Self {
        Self {
            reason: value.reason.into(),
            actions: value.actions.into_iter().map(Into::into).collect(),
        }
    }
}

impl TryFrom<AccessIntent> for domain::AccessIntent {
    type Error = OpenErrorView;
    fn try_from(intent: AccessIntent) -> Result<Self, Self::Error> {
        let secret = intent.secret.map(domain::Zeroizing::new);
        let id = || intent.id.ok_or(OpenErrorView::NoSuchItem);
        Ok(match intent.kind {
            AccessIntentKind::OpenOfflineCache => Self::OpenOfflineCache(id()?),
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

#[flutter_rust_bridge::frb(sync)]
pub fn report_window_visibility(
    visibility: WindowVisibilityView,
    page_unobstructed: bool,
) -> CommandResultView {
    dispatch_reply(core().report_window_visibility(visibility.into(), page_unobstructed))
}

#[flutter_rust_bridge::frb(sync)]
pub fn report_auto_quick_unlock_input() -> CommandResultView {
    dispatch_reply(core().report_auto_quick_unlock_input())
}

#[flutter_rust_bridge::frb(sync)]
pub fn arm_auto_quick_unlock_for_autofill() -> CommandResultView {
    dispatch_reply(core().arm_auto_quick_unlock_for_autofill())
}

pub fn try_auto_quick_unlock(presentation: UnlockPresentationView) -> CommandResultView {
    dispatch_reply_wait(core().try_auto_quick_unlock(presentation.into()))
}

/// The host supplies the clock. Rust alone selects and revokes the access operation.
pub fn submit_access_at(
    intent: AccessIntent,
    now_ms: u64,
) -> Result<CommandResultView, OpenErrorView> {
    Ok(dispatch_reply_wait(
        core().submit_access_intent_at(intent.try_into()?, now_ms)?,
    ))
}

pub enum DropContextView {
    Access,
    TotpSetup {
        session: String,
        revision: Option<String>,
    },
}

#[flutter_rust_bridge::frb(sync)]
pub fn file_dropped(handle: String, context: Option<DropContextView>) -> CommandResultView {
    let context = match context {
        None | Some(DropContextView::Access) => domain::DropContext::Access,
        Some(DropContextView::TotpSetup { session, revision }) => domain::DropContext::TotpSetup {
            session,
            target: match revision {
                None => domain::DropTotpTarget::NewEntry,
                Some(reference) => domain::DropTotpTarget::Draft(
                    domain::draft::Revision::from_reference(&reference),
                ),
            },
        },
    };
    dispatch_reply(core().file_dropped_in_context(handle, context))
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

impl From<AccessIntentKind> for domain::AccessActionKind {
    fn from(value: AccessIntentKind) -> Self {
        match value {
            AccessIntentKind::OpenOfflineCache => Self::OpenOfflineCache,
            AccessIntentKind::OpenFile => Self::OpenFile,
            AccessIntentKind::SelectRecent => Self::SelectRecent,
            AccessIntentKind::Retry => Self::Retry,
            AccessIntentKind::Reauthorize => Self::Reauthorize,
            AccessIntentKind::ChooseKeyFile => Self::ChooseKeyFile,
            AccessIntentKind::ClearKeyFile => Self::ClearKeyFile,
            AccessIntentKind::UnlockWithPassword => Self::UnlockWithPassword,
            AccessIntentKind::QuickUnlock => Self::QuickUnlock,
            AccessIntentKind::ForgetRecent => Self::ForgetRecent,
            AccessIntentKind::RevealRecent => Self::RevealRecent,
        }
    }
}

pub fn set_quick_unlock(id: String, enabled: bool, now_ms: u64) -> CommandResultView {
    dispatch_reply_wait(core().set_quick_unlock(&id, enabled, now_ms))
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
    use crate::api::session::EventView;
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
            recovery: Some(domain::AccessRecovery {
                reason: domain::UnavailableReason::AuthExpired,
                actions: vec![
                    domain::RecoveryAction {
                        kind: domain::RecoveryActionKind::ReauthorizeWebDav {
                            connection_id: "conn-webdav".into(),
                        },
                        id: Some("synthetic-vault".into()),
                        enabled: true,
                        is_primary: true,
                    },
                    domain::RecoveryAction {
                        kind: domain::RecoveryActionKind::OpenOfflineCache,
                        id: Some("synthetic-vault".into()),
                        enabled: true,
                        is_primary: false,
                    },
                    domain::RecoveryAction {
                        kind: domain::RecoveryActionKind::ChooseAnother,
                        id: None,
                        enabled: true,
                        is_primary: false,
                    },
                ],
            }),
            issue: None,
            auto_quick_unlock_ready: false,
        };
        let mapped = AccessView::from(view);
        let actions = mapped.actions;
        assert_eq!(
            actions.len(),
            1,
            "Rust's offline recovery action must reach the UI"
        );
        assert_eq!(actions[0].id.as_deref(), Some("synthetic-vault"));
        assert!(actions[0].enabled);
        assert_eq!(actions[0].kind, AccessIntentKind::OpenOfflineCache);

        let recovery = mapped.recovery.expect("access recovery must project");
        assert_eq!(recovery.reason, UnavailableReasonView::AuthExpired);
        assert_eq!(recovery.actions.len(), 3);
        assert_eq!(
            recovery.actions[0].kind,
            RecoveryActionKindView::ReauthorizeWebDav {
                connection_id: "conn-webdav".into(),
            }
        );
        assert!(recovery.actions[0].is_primary);
        assert_eq!(
            recovery.actions[1].kind,
            RecoveryActionKindView::OpenOfflineCache
        );
        assert!(!recovery.actions[1].is_primary);
        assert_eq!(
            recovery.actions[2].kind,
            RecoveryActionKindView::ChooseAnother
        );
        assert_eq!(recovery.actions[2].id, None);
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
            Ok(domain::AccessIntent::OpenOfflineCache(id)) if id == "synthetic-vault"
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
            file_name: Some("synthetic.kdbx".into()),
            directory: "/synthetic".into(),
            kdbx_minor: None,
            kdf: None,
            last_opened_ms: None,
            read_only: true,
            unavailable_reason: Some(domain::UnavailableReason::AuthExpired),
            key_file_name: None,
            can_reveal_in_file_manager: false,
        });
        assert_eq!(summary.source_kind, VaultSourceKindView::Dropbox);
        assert_eq!(summary.source_label.as_deref(), Some("Synthetic source"));
        assert_eq!(
            summary.unavailable_reason,
            Some(UnavailableReasonView::AuthExpired)
        );
        assert!(!summary.can_reveal_in_file_manager);
        let local = VaultSummary::from(domain::VaultSummary {
            id: "synthetic-local".into(),
            source_kind: domain::VaultSourceKind::Local,
            source_label: None,
            connection_id: None,
            display_name: None,
            file_name: Some("local.kdbx".into()),
            directory: "/synthetic".into(),
            kdbx_minor: None,
            kdf: None,
            last_opened_ms: None,
            read_only: false,
            unavailable_reason: None,
            key_file_name: None,
            can_reveal_in_file_manager: true,
        });
        assert!(local.can_reveal_in_file_manager);
        assert_eq!(local.file_name.as_deref(), Some("local.kdbx"));

        let missing_name = VaultSummary::from(domain::VaultSummary {
            id: "synthetic-missing".into(),
            source_kind: domain::VaultSourceKind::Local,
            source_label: None,
            connection_id: None,
            display_name: None,
            file_name: None,
            directory: String::new(),
            kdbx_minor: None,
            kdf: None,
            last_opened_ms: None,
            read_only: false,
            unavailable_reason: None,
            key_file_name: None,
            can_reveal_in_file_manager: false,
        });
        assert_eq!(missing_name.file_name, None);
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
            let core_reply = core().file_dropped_in_context(
                "synthetic-handle".into(),
                domain::DropContext::TotpSetup {
                    session: "missing-workspace".into(),
                    target: domain::DropTotpTarget::Draft(domain::draft::Revision::from_reference(
                        &revision,
                    )),
                },
            );
            assert!(
                matches!(core_reply.effects.as_slice(), [keeva_core::Effect::DiscardHandle { handle }]
                if handle == "synthetic-handle")
            );
            let reply = file_dropped(
                "synthetic-handle".into(),
                Some(DropContextView::TotpSetup {
                    session: "missing-workspace".into(),
                    revision: Some(revision),
                }),
            );
            assert!(matches!(reply.events.as_slice(), [EventView::TotpSetup {
                status: TotpSetupStatusView::Failed { source: TotpSetupSourceView::DropImage, error }
            }] if *error == expected));
            assert!(!reply.changed);
        }
    }
}
