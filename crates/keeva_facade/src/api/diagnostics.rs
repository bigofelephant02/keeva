//! 诊断日志状态、开关、导出与清除接口。只暴露 facade 自有的视图类型。

use keeva_core::{
    DiagnosticClearError, DiagnosticExportError, DiagnosticExportOutcome, DiagnosticStatus,
};

use super::session::{FileErrorView, core};
use super::ui::{CommandResultView, dispatch_reply};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DiagnosticClearErrorView {
    Busy,
    Unavailable,
    Io,
}

impl From<DiagnosticClearError> for DiagnosticClearErrorView {
    fn from(value: DiagnosticClearError) -> Self {
        match value {
            DiagnosticClearError::Busy => Self::Busy,
            DiagnosticClearError::Unavailable => Self::Unavailable,
            DiagnosticClearError::Io => Self::Io,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DiagnosticExportErrorView {
    NoLogs,
    Busy,
    Unavailable,
    File(FileErrorView),
}

impl From<DiagnosticExportError> for DiagnosticExportErrorView {
    fn from(value: DiagnosticExportError) -> Self {
        match value {
            DiagnosticExportError::NoLogs => Self::NoLogs,
            DiagnosticExportError::Busy => Self::Busy,
            DiagnosticExportError::Unavailable => Self::Unavailable,
            DiagnosticExportError::File(err) => Self::File(err.into()),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DiagnosticExportOutcomeView {
    Succeeded,
    Cancelled,
    OutcomeUncertain,
    Failed(DiagnosticExportErrorView),
}

impl From<DiagnosticExportOutcome> for DiagnosticExportOutcomeView {
    fn from(value: DiagnosticExportOutcome) -> Self {
        match value {
            DiagnosticExportOutcome::Succeeded => Self::Succeeded,
            DiagnosticExportOutcome::Cancelled => Self::Cancelled,
            DiagnosticExportOutcome::OutcomeUncertain => Self::OutcomeUncertain,
            DiagnosticExportOutcome::Failed(err) => Self::Failed(err.into()),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct DiagnosticStatusView {
    pub enabled: bool,
    pub has_logs: Option<bool>,
    pub clearing: bool,
    pub export_in_progress: bool,
    pub can_export: bool,
    pub can_clear: bool,
    pub last_export: Option<DiagnosticExportOutcomeView>,
}

impl From<DiagnosticStatus> for DiagnosticStatusView {
    fn from(value: DiagnosticStatus) -> Self {
        Self {
            enabled: value.enabled,
            has_logs: value.has_logs,
            clearing: value.clearing,
            export_in_progress: value.export_in_progress,
            can_export: value.can_export,
            can_clear: value.can_clear,
            last_export: value.last_export.map(Into::into),
        }
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn diagnostic_status() -> DiagnosticStatusView {
    core().diagnostic_status().into()
}

pub fn set_diagnostic_logging_enabled(enabled: bool) -> bool {
    core().set_diagnostic_logging_enabled(enabled)
}

#[flutter_rust_bridge::frb(sync)]
pub fn export_diagnostic_logs() -> Result<CommandResultView, DiagnosticExportErrorView> {
    core()
        .export_diagnostic_logs()
        .map(dispatch_reply)
        .map_err(Into::into)
}

pub fn clear_diagnostic_logs() -> Result<(), DiagnosticClearErrorView> {
    core().clear_diagnostic_logs().map_err(Into::into)
}

#[cfg(test)]
mod tests {
    use super::*;
    use keeva_core::{Core, Effect, FileError, Outcome, SaveGrant, SystemErrorDetail};

    #[test]
    fn status_toggle_export_and_clear_views_map_core_types() {
        let dir = tempfile::tempdir().unwrap();
        let core = Core::new();
        core.start(dir.path().to_owned());

        let initial: DiagnosticStatusView = core.diagnostic_status().into();
        assert!(!initial.enabled);
        assert_eq!(initial.has_logs, Some(false));
        assert!(!initial.clearing);
        assert!(!initial.export_in_progress);
        assert!(!initial.can_export);
        assert!(!initial.can_clear);
        assert_eq!(initial.last_export, None);
        assert_eq!(
            core.export_diagnostic_logs().err().map(Into::into),
            Some(DiagnosticExportErrorView::NoLogs)
        );

        assert!(core.set_diagnostic_logging_enabled(true));
        let enabled_status: DiagnosticStatusView = core.diagnostic_status().into();
        assert!(enabled_status.enabled);
        assert_eq!(enabled_status.has_logs, Some(true));
        assert!(enabled_status.can_export);
        assert!(enabled_status.can_clear);

        let reply = core.export_diagnostic_logs().unwrap();
        let token = match reply.effects.as_slice() {
            [Effect::PickSaveFile { token, .. }] => *token,
            other => panic!("unexpected effects: {other:?}"),
        };
        let picked = core.report(
            Outcome::SaveFilePicked {
                token,
                result: Ok(Some(SaveGrant {
                    token: "grant-1".into(),
                    display_name: Some("diag.jsonl".into()),
                    directory: None,
                    destination_identity: None,
                })),
            },
            10,
        );
        let write_token = match picked.effects.as_slice() {
            [Effect::WriteNewFile { token, .. }] => *token,
            other => panic!("unexpected effects: {other:?}"),
        };
        assert!(core.claim_effect(write_token));
        let _ = core.report(
            Outcome::NewFileWritten {
                token: write_token,
                result: Err(FileError::AlreadyExists),
            }
            .with_system_error(SystemErrorDetail::from_whitelisted("posix", 17)),
            20,
        );
        let after_fail: DiagnosticStatusView = core.diagnostic_status().into();
        assert_eq!(
            after_fail.last_export,
            Some(DiagnosticExportOutcomeView::Failed(
                DiagnosticExportErrorView::File(FileErrorView::AlreadyExists)
            ))
        );

        assert_eq!(
            core.clear_diagnostic_logs().map_err(Into::into),
            Ok::<(), DiagnosticClearErrorView>(())
        );
        let after_clear: DiagnosticStatusView = core.diagnostic_status().into();
        assert!(after_clear.enabled);
        assert_eq!(after_clear.has_logs, Some(false));
        assert!(!after_clear.can_export);
        assert!(!after_clear.can_clear);
    }

    #[cfg(unix)]
    #[test]
    fn unreadable_logs_report_none_has_logs_and_export_file_error() {
        use std::os::unix::fs::PermissionsExt as _;

        let dir = tempfile::tempdir().unwrap();
        let core = Core::new();
        core.start(dir.path().to_owned());
        assert!(core.set_diagnostic_logging_enabled(true));

        let log_path = dir
            .path()
            .join(keeva_core::DIAGNOSTICS_DIR_NAME)
            .join(keeva_core::DIAGNOSTICS_FILE_NAME);
        std::fs::set_permissions(&log_path, std::fs::Permissions::from_mode(0o000)).unwrap();

        let status: DiagnosticStatusView = core.diagnostic_status().into();
        assert_eq!(status.has_logs, None);
        assert_eq!(
            core.export_diagnostic_logs().err().map(Into::into),
            Some(DiagnosticExportErrorView::File(
                FileErrorView::PermissionDenied
            ))
        );
        assert_eq!(
            core.clear_diagnostic_logs().map_err(Into::into),
            Ok::<(), DiagnosticClearErrorView>(())
        );
        assert_eq!(
            DiagnosticStatusView::from(core.diagnostic_status()).has_logs,
            Some(false)
        );
    }
}
