//! Keeva 业务核心：规则、会话、epoch/generation 撤销。
//! 使用 keepass-rs 模型。加密候选只接受能验证无损往返的内容。

#![forbid(unsafe_code)]

pub mod autofill;
pub use autofill::system::{
    OWN_ANDROID_PACKAGE, PRIVILEGED_ANDROID_BROWSERS_JSON, SystemAssistNode, SystemFieldHint,
    SystemFillCandidate, SystemFillConfirmedRelease, SystemFillFieldSet, SystemFillMatchLevel,
    SystemFillQuery, SystemFillQueryResult, SystemFillRelease, SystemFillReleaseError,
    SystemFillTarget, SystemParsedAssistForm, SystemRawOriginQuery, classify_assist_form,
};
pub use autofill::web_passkey::{WebPasskeyCreatePhase, WebPasskeyCreateView};
pub use autofill::web_totp::{
    WebTotpBindConfirm, WebTotpBindEntry, WebTotpBindError, WebTotpBindPhase, WebTotpBindTarget,
    WebTotpBindView, WebTotpMatchLevel,
};
mod clock;
pub use clock::{Clock, SystemClock};
pub mod http;
pub use http::{HttpError, HttpHeader, HttpMethod, HttpRequest, HttpResponse};
pub mod passkey;
pub use autofill::passkey_session::{
    PasskeyAssertCandidate, PasskeyAssertQueryResult, PasskeyAssertSignOutcome,
    PasskeyBeginCreateStatus, PasskeyBlockReason, PasskeyCreateCandidate, PasskeyCreateConfirm,
    PasskeyCreatePreview, PasskeyCreateTarget, PasskeyRequestContext, PasskeySessionError,
};
pub use passkey::{PasskeyCallerOrigin, PasskeyError, PasskeyMatch, PasskeyRecord, PasskeySummary};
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
    DiagnosticExportOutcome, DiagnosticLevel, DiagnosticOp, DiagnosticOutcome, DiagnosticReason,
    DiagnosticRecord, DiagnosticStage, DiagnosticStatus, MAX_DIAGNOSTIC_FILES,
};
pub use kdbx::writer::vault_settings::{
    format_history_count, format_history_size_mib, parse_history_count, parse_history_size_mib,
};
pub use kdbx::{KdfKind, inspect_kdf};
pub use kdbx::{MAX_DATABASE_BYTES, MAX_PASSWORD_BYTES, ReadError, inspect_header, read};
pub use keeva_platform::{
    BiometricMethod, ClipboardClearResult, CloseScope, CreatedFile, Effect, FileError,
    FileIdentity, FileRead, FileSelection, ImageReadError, KeychainError, KeychainPolicy,
    LocalIpcEvent, Outcome, SaveGrant, SystemErrorDetail, SystemErrorDomain, SystemEvent, Token,
    WebAuthError,
};
pub use recent::UnavailableReason;
pub use remote::dropbox::REDIRECT_URI as DROPBOX_REDIRECT_URI;
pub use remote::{
    ConnectionSummary, CoreConfig, RemoteError, RemoteVersion, SourceSelection, VaultSource,
    VaultSourceKind,
};
pub use session::access::{
    AccessAction, AccessActionKind, AccessIntent, AccessIssue, AccessIssueKind, AccessPhase,
    AccessRecovery, AccessView, RecoveryAction, RecoveryActionKind, VaultSummary,
};
pub use session::close::{
    CloseCoordinationKind, CloseCoordinationStep, TERMINATION_STEP_TIMEOUT_MS,
};
pub use session::draft::{DropContext, DropTotpTarget, TemplateFieldKind};
pub use session::generator::{CharacterClass, CharacterClasses};
pub use session::menu::{MenuItemAction, StatusAction, StatusProjection, StatusTitleKind};
pub use session::transfer::{
    ExportPhase, ImportPhase, TransferApiError, TransferFailure, TransferStatus,
};
pub use session::workspace::DraftGroup;
pub use session::{
    AUTO_QUICK_POST_BUSY_COOLDOWN_MS, ClipboardCopyInfo, ClipboardField, ClipboardSource, Core,
    CreateDestination, CreateValidationError, CreatedKeyFileState, DEFAULT_CLIPBOARD_MS,
    DROPBOX_WEB_AUTH_TIMEOUT_MS, DropboxAppKeyBlockReason, Event, HttpTaskSpec, LockReason,
    OpenError, QuickUnlockError, RemoteSubmitError, RemoteSubmitKind, RemoteSubmitNavigation,
    RemoteSubmitOutcome, Reply, SettingsProjection, UnlockPresentation, WindowVisibility,
    remote_error_for_unavailable, validate_create_vault_input,
};
pub use session::{close, draft, generator, menu, save, structure, workspace, workspace_media};
pub use settings::{
    AppSettings, AppearanceMode, ClipboardTimeout, ColorStyle, DropboxSupportError, IconPack,
    IdleTimeout, SettingsSnapshot, StableSection, SurfaceMaterial, UnlockLanding,
};
pub use strength::{Strength, password_strength};
pub use totp::qr::probe_luma_qr_presence;
pub use transfer::{ExportFormat, ImportFormat, ImportPreview, ImportSourceHint, TransferError};
pub use view::{EntryDetail, EntryGlyphKind, FieldRole, FieldView, GroupNode, RemoveMenuKind};
pub use zeroize::Zeroizing;
