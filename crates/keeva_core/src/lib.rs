//! Keeva 业务核心：规则、会话、epoch/generation 撤销。
//! 使用 keepass-rs 模型。加密候选只接受能验证无损往返的内容。

#![forbid(unsafe_code)]

pub mod autofill;
pub use autofill::system::{
    OWN_ANDROID_PACKAGE, PRIVILEGED_ANDROID_BROWSERS_JSON, SystemAssistNode, SystemCallingOrigin,
    SystemFieldHint, SystemFillCandidate, SystemFillConfirmedRelease, SystemFillFieldSet,
    SystemFillMatchLevel, SystemFillQuery, SystemFillQueryResult, SystemFillRelease,
    SystemFillReleaseError, SystemFillTarget, SystemParsedAssistForm, SystemRawOriginQuery,
    classify_assist_form, parse_calling_origin, privileged_android_browsers_json,
    resolve_target_label,
};
pub use autofill::web_totp::{
    WebTotpBindConfirm, WebTotpBindEntry, WebTotpBindError, WebTotpBindPhase, WebTotpBindTarget,
    WebTotpBindView, WebTotpMatchLevel,
};
mod clock;
pub use clock::{Clock, SystemClock};
pub mod http;
pub use http::{HttpError, HttpHeader, HttpMethod, HttpRequest, HttpResponse};
pub mod connections;
#[path = "generator.rs"]
mod credential_generator;
mod diagnostics;
mod kdbx;
mod recent;
pub mod remote;
mod session;
mod settings;
mod storage;
mod strength;
mod template;
pub mod totp;
mod transfer;
mod url;
mod view;

pub use diagnostics::{
    DIAGNOSTICS_DIR_NAME, DIAGNOSTICS_FILE_NAME, DiagnosticClearError, DiagnosticExportError,
    DiagnosticExportOutcome, DiagnosticLevel, DiagnosticMeta, DiagnosticOp, DiagnosticOutcome,
    DiagnosticReason, DiagnosticRecord, DiagnosticStage, DiagnosticStatus, MAX_DIAGNOSTIC_FILES,
};
pub use kdbx::writer::vault_settings::{
    format_history_count, format_history_size_mib, parse_history_count, parse_history_size_mib,
};
pub use kdbx::{
    CreateError, MAX_DATABASE_BYTES, MAX_PASSWORD_BYTES, ReadError, create, inspect_header, read,
};
pub use kdbx::{KdfKind, inspect_kdf};
pub use keeva_platform::{
    BiometricMethod, ClipboardClearResult, CloseScope, CreatedFile, Effect, FileError,
    FileIdentity, FileRead, FileSelection, ImageReadError, KeychainError, KeychainPolicy,
    LocalIpcEvent, Outcome, SaveGrant, SystemErrorDetail, SystemErrorDomain, SystemEvent, Token,
    WebAuthError,
};
pub use recent::UnavailableReason;
pub use remote::dropbox::REDIRECT_URI as DROPBOX_REDIRECT_URI;
pub use remote::{
    BUILTIN_DROPBOX_CLIENT_ID, ConnectionSummary, CoreConfig, RemoteError, RemoteVersion,
    SourceMode, SourceRead, SourceSelection, VaultSource, VaultSourceKind,
    sanitize_dropbox_app_key,
};
pub use session::access::{
    AccessAction, AccessActionKind, AccessIntent, AccessIssue, AccessIssueKind, AccessPhase,
    AccessRecovery, AccessView, RecoveryAction, RecoveryActionKind, VaultSummary,
};
pub use session::close::{
    CloseCoordinationKind, CloseCoordinationStep, TERMINATION_STEP_TIMEOUT_MS,
};
pub use session::draft::{DropContext, SaveOutcome, TemplateFieldKind, TemplateFieldSpec};
pub use session::generator::{CharacterClass, CharacterClasses};
pub use session::menu::{MenuItemAction, StatusAction, StatusProjection, StatusTitleKind};
pub use session::transfer::{
    ExportPhase, ImportPhase, TransferApiError, TransferFailure, TransferStatus,
};
pub use session::workspace::DraftGroup;
pub use session::{
    ClipboardCopyInfo, ClipboardField, ClipboardSource, Core, CreateDestination,
    CreateValidationError, CreatedKeyFileState, DEFAULT_CLIPBOARD_MS, DROPBOX_WEB_AUTH_TIMEOUT_MS,
    Event, HttpTaskSpec, LockReason, OpenError, QuickUnlockError, RemoteSubmitError,
    RemoteSubmitKind, RemoteSubmitNavigation, RemoteSubmitOutcome, Reply, SettingsProjection,
    app_data_dir_from_support, remote_error_for_unavailable, validate_create_vault_input,
};
pub use session::{
    close, draft, generator, menu, save, structure, transfer as session_transfer, workspace,
    workspace_media,
};
pub use settings::{
    AppSettings, AppearanceMode, ClipboardTimeout, ColorStyle, DropboxSupportError, IconPack,
    IdleTimeout, SettingsSnapshot, SurfaceMaterial,
};
pub use strength::{Strength, password_strength};
pub use totp::qr::probe_luma_qr_presence;
pub use transfer::{ExportFormat, ImportFormat, ImportPreview, ImportSourceHint, TransferError};
pub use view::{EntryDetail, EntryGlyphKind, FieldRole, FieldView, GroupNode, RemoveMenuKind};
pub use zeroize::Zeroizing;

/// 核心 crate 版本，用于打通 UI → facade → core 调用链。
pub fn version() -> &'static str {
    env!("CARGO_PKG_VERSION")
}

#[cfg(test)]
mod tests {
    #[test]
    fn version_is_package_version() {
        assert_eq!(super::version(), "0.1.0");
    }
}
