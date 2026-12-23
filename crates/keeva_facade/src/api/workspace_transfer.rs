//! Vault import and export commands, previews, and transfer status projections.
use keeva_core::{
    ExportFormat, ExportPhase, ImportFormat, ImportPhase, ImportPreview, ImportSourceHint,
    TransferApiError, TransferError, TransferFailure, TransferStatus, Zeroizing,
};

use super::session::{FileErrorView, core};
use super::ui::{CommandResultView, dispatch_reply, dispatch_reply_wait};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ImportFormatView {
    Csv,
    BitwardenJson,
    Kdbx,
}

impl From<ImportFormat> for ImportFormatView {
    fn from(value: ImportFormat) -> Self {
        match value {
            ImportFormat::Csv => Self::Csv,
            ImportFormat::BitwardenJson => Self::BitwardenJson,
            ImportFormat::Kdbx => Self::Kdbx,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ImportSourceHintView {
    Generic,
    KeePassXc,
    Bitwarden,
    OnePassword,
    Safari,
    Chrome,
    Firefox,
    Kdbx,
}

impl From<ImportSourceHint> for ImportSourceHintView {
    fn from(value: ImportSourceHint) -> Self {
        match value {
            ImportSourceHint::Generic => Self::Generic,
            ImportSourceHint::KeePassXc => Self::KeePassXc,
            ImportSourceHint::Bitwarden => Self::Bitwarden,
            ImportSourceHint::OnePassword => Self::OnePassword,
            ImportSourceHint::Safari => Self::Safari,
            ImportSourceHint::Chrome => Self::Chrome,
            ImportSourceHint::Firefox => Self::Firefox,
            ImportSourceHint::Kdbx => Self::Kdbx,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ExportFormatView {
    Kdbx,
    Csv,
}

impl From<ExportFormat> for ExportFormatView {
    fn from(value: ExportFormat) -> Self {
        match value {
            ExportFormat::Kdbx => Self::Kdbx,
            ExportFormat::Csv => Self::Csv,
        }
    }
}

impl From<ExportFormatView> for ExportFormat {
    fn from(value: ExportFormatView) -> Self {
        match value {
            ExportFormatView::Kdbx => Self::Kdbx,
            ExportFormatView::Csv => Self::Csv,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TransferErrorView {
    UnrecognizedFormat,
    EmptySource,
    EncryptedJsonUnsupported,
    TooLarge,
    TooManyItems,
    Corrupted,
    NotUtf8,
    WrongPassword,
    InvalidKeyFile,
    UnsupportedVersion,
    ResourceLimit,
    EncodeFailed,
}

impl From<TransferError> for TransferErrorView {
    fn from(value: TransferError) -> Self {
        match value {
            TransferError::UnrecognizedFormat => Self::UnrecognizedFormat,
            TransferError::EmptySource => Self::EmptySource,
            TransferError::EncryptedJsonUnsupported => Self::EncryptedJsonUnsupported,
            TransferError::TooLarge => Self::TooLarge,
            TransferError::TooManyItems => Self::TooManyItems,
            TransferError::Corrupted => Self::Corrupted,
            TransferError::NotUtf8 => Self::NotUtf8,
            TransferError::WrongPassword => Self::WrongPassword,
            TransferError::InvalidKeyFile => Self::InvalidKeyFile,
            TransferError::UnsupportedVersion => Self::UnsupportedVersion,
            TransferError::ResourceLimit => Self::ResourceLimit,
            TransferError::EncodeFailed => Self::EncodeFailed,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TransferFailureView {
    Transfer(TransferErrorView),
    File(FileErrorView),
}

impl From<TransferFailure> for TransferFailureView {
    fn from(value: TransferFailure) -> Self {
        match value {
            TransferFailure::Transfer(err) => Self::Transfer(err.into()),
            TransferFailure::File(err) => Self::File(err.into()),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TransferApiErrorView {
    Stale,
    Busy,
    ReadOnly,
    SaveBlocked,
    NotReady,
    WrongPassword,
    Unsupported,
}

impl From<TransferApiError> for TransferApiErrorView {
    fn from(value: TransferApiError) -> Self {
        match value {
            TransferApiError::Stale => Self::Stale,
            TransferApiError::Busy => Self::Busy,
            TransferApiError::ReadOnly => Self::ReadOnly,
            TransferApiError::SaveBlocked => Self::SaveBlocked,
            TransferApiError::NotReady => Self::NotReady,
            TransferApiError::WrongPassword => Self::WrongPassword,
            TransferApiError::Unsupported => Self::Unsupported,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ImportPreviewView {
    pub format: ImportFormatView,
    pub hint: ImportSourceHintView,
    pub entry_count: u64,
    pub group_count: u64,
    pub attachment_count: u64,
    pub skipped_rows: u64,
}

impl From<ImportPreview> for ImportPreviewView {
    fn from(value: ImportPreview) -> Self {
        Self {
            format: value.format.into(),
            hint: value.hint.into(),
            entry_count: value.entry_count as u64,
            group_count: value.group_count as u64,
            attachment_count: value.attachment_count as u64,
            skipped_rows: value.skipped_rows as u64,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ImportPhaseView {
    Idle,
    Choosing,
    Reading,
    NeedsCredentials {
        file_name: Option<String>,
        has_key_file: bool,
        key_file_name: Option<String>,
        error: Option<TransferFailureView>,
    },
    Ready {
        file_name: Option<String>,
        preview: ImportPreviewView,
        target_group_name: String,
    },
    Saving,
}

impl From<ImportPhase> for ImportPhaseView {
    fn from(value: ImportPhase) -> Self {
        match value {
            ImportPhase::Idle => Self::Idle,
            ImportPhase::Choosing => Self::Choosing,
            ImportPhase::Reading => Self::Reading,
            ImportPhase::NeedsCredentials {
                file_name,
                has_key_file,
                key_file_name,
                error,
            } => Self::NeedsCredentials {
                file_name,
                has_key_file,
                key_file_name,
                error: error.map(Into::into),
            },
            ImportPhase::Ready {
                file_name,
                preview,
                target_group_name,
            } => Self::Ready {
                file_name,
                preview: preview.into(),
                target_group_name,
            },
            ImportPhase::Saving => Self::Saving,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ExportPhaseView {
    Idle,
    Choosing,
    Preparing,
    Writing,
}

impl From<ExportPhase> for ExportPhaseView {
    fn from(value: ExportPhase) -> Self {
        match value {
            ExportPhase::Idle => Self::Idle,
            ExportPhase::Choosing => Self::Choosing,
            ExportPhase::Preparing => Self::Preparing,
            ExportPhase::Writing => Self::Writing,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TransferStatusView {
    pub import_phase: ImportPhaseView,
    pub export_phase: ExportPhaseView,
    pub can_import: bool,
    pub can_export: bool,
    pub export_busy: bool,
}

impl From<TransferStatus> for TransferStatusView {
    fn from(value: TransferStatus) -> Self {
        Self {
            import_phase: value.import_phase.into(),
            export_phase: value.export_phase.into(),
            can_import: value.can_import,
            can_export: value.can_export,
            export_busy: value.export_busy,
        }
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_transfer_status(
    session: String,
) -> Result<TransferStatusView, TransferApiErrorView> {
    Ok(core().workspace_transfer_status(&session)?.into())
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_import_pick_file(
    session: String,
) -> Result<CommandResultView, TransferApiErrorView> {
    Ok(dispatch_reply(core().workspace_import_pick_file(&session)?))
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_import_pick_key_file(
    session: String,
) -> Result<CommandResultView, TransferApiErrorView> {
    Ok(dispatch_reply(
        core().workspace_import_pick_key_file(&session)?,
    ))
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_import_clear_key_file(
    session: String,
) -> Result<CommandResultView, TransferApiErrorView> {
    Ok(dispatch_reply(
        core().workspace_import_clear_key_file(&session)?,
    ))
}

pub fn workspace_import_unlock_kdbx(
    session: String,
    password: String,
) -> Result<CommandResultView, TransferApiErrorView> {
    let password = Zeroizing::new(password);
    Ok(dispatch_reply_wait(
        core().workspace_import_unlock_kdbx(&session, password)?,
    ))
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_import_cancel(session: String) -> Result<CommandResultView, TransferApiErrorView> {
    Ok(dispatch_reply(core().workspace_import_cancel(&session)?))
}

pub fn workspace_commit_import(session: String) -> Result<CommandResultView, TransferApiErrorView> {
    Ok(dispatch_reply_wait(
        core().workspace_commit_import(&session)?,
    ))
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_export_vault(
    session: String,
    format: ExportFormatView,
    current_password: Option<String>,
) -> Result<CommandResultView, TransferApiErrorView> {
    let current_password = current_password.map(Zeroizing::new);
    Ok(dispatch_reply(core().workspace_export_vault(
        &session,
        format.into(),
        current_password,
    )?))
}

#[cfg(test)]
mod tests {
    use super::*;
    use keeva_core::FileError;

    #[test]
    fn transfer_views_map_all_variants_and_errors_without_loss() {
        let preview = ImportPreviewView::from(ImportPreview {
            format: ImportFormat::BitwardenJson,
            hint: ImportSourceHint::Bitwarden,
            entry_count: 12,
            group_count: 3,
            attachment_count: 1,
            skipped_rows: 2,
        });
        assert_eq!(preview.format, ImportFormatView::BitwardenJson);
        assert_eq!(preview.hint, ImportSourceHintView::Bitwarden);
        assert_eq!(preview.entry_count, 12);
        assert_eq!(preview.group_count, 3);
        assert_eq!(preview.attachment_count, 1);
        assert_eq!(preview.skipped_rows, 2);

        let failure = TransferFailureView::from(TransferFailure::Transfer(
            TransferError::EncryptedJsonUnsupported,
        ));
        assert_eq!(
            failure,
            TransferFailureView::Transfer(TransferErrorView::EncryptedJsonUnsupported)
        );
        let file_failure =
            TransferFailureView::from(TransferFailure::File(FileError::OutcomeUncertain));
        assert_eq!(
            file_failure,
            TransferFailureView::File(FileErrorView::OutcomeUncertain)
        );

        assert_eq!(
            workspace_transfer_status("missing-session".into()).err(),
            Some(TransferApiErrorView::Stale)
        );
        assert_eq!(
            workspace_export_vault("missing-session".into(), ExportFormatView::Kdbx, None).err(),
            Some(TransferApiErrorView::Stale)
        );
    }
}
