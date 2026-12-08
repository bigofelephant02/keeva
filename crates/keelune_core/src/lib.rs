//! Keelune 业务核心：规则、会话、epoch/generation 撤销。
//! 使用 keepass-rs 模型。加密候选只接受能验证无损往返的内容。

pub mod autofill;
pub use autofill::web_totp::{
    WebTotpBindConfirm, WebTotpBindEntry, WebTotpBindError, WebTotpBindPhase, WebTotpBindTarget,
    WebTotpBindView, WebTotpMatchLevel,
};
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
mod url;
mod view;

pub use diagnostics::{
    DIAGNOSTIC_EXPORT_EXTENSION, DIAGNOSTIC_EXPORT_SUGGESTED_NAME, DIAGNOSTICS_DIR_NAME,
    DIAGNOSTICS_FILE_NAME, DiagnosticClearError, DiagnosticExportError, DiagnosticExportOutcome,
    DiagnosticLevel, DiagnosticMeta, DiagnosticOp, DiagnosticOutcome, DiagnosticReason,
    DiagnosticRecord, DiagnosticStage, DiagnosticStatus, MAX_DIAGNOSTIC_FILE_BYTES,
    MAX_DIAGNOSTIC_FILES,
};
pub use kdbx::{
    CreateError, MAX_DATABASE_BYTES, MAX_PASSWORD_BYTES, ReadError, create, default_kdf,
    inspect_header, read,
};
pub use kdbx::{KdfKind, inspect_kdf};
pub use keelune_platform::{
    BiometricMethod, ClipboardClearResult, CloseScope, CreatedFile, Effect, FileError, FileFailure,
    FileIdentity, FileRead, FileSelection, HttpError, HttpHeader, HttpMethod, HttpRequest,
    HttpResponse, ImageReadError, KeychainError, KeychainFailure, KeychainPolicy, LocalIpcEvent,
    MenuItemState, Outcome, SaveGrant, SystemErrorDetail, SystemErrorDomain, SystemEvent, Token,
    WebAuthError,
};
pub use recent::{MAX_RECENT_VAULTS, UnavailableReason};
pub use remote::{
    BUILTIN_DROPBOX_CLIENT_ID, ConnectionSummary, CoreConfig, RemoteError, RemoteVersion,
    SourceMode, SourceRead, SourceSelection, VaultSource, VaultSourceKind,
    sanitize_dropbox_app_key,
};
pub use session::access::{
    AccessAction, AccessActionKind, AccessIntent, AccessIssue, AccessIssueKind, AccessPhase,
    AccessView, VaultSummary,
};
pub use session::draft::DropContext;
pub use session::{
    ClipboardCopyInfo, ClipboardField, ClipboardSource, Core, CreateDestination,
    CreatedKeyFileState, DEFAULT_CLIPBOARD_MS, DEFAULT_IDLE_MS, Event, LockReason, OpenError,
    QuickUnlockError, Reply,
};
pub use session::{close, draft, generator, menu, save, structure, workspace, workspace_media};
pub use settings::{
    AppSettings, AppearanceMode, ClipboardTimeout, ColorStyle, DropboxSupportError, IconPack,
    IdleTimeout, SettingsSnapshot, SurfaceMaterial,
};
pub use strength::{Strength, password_strength};
pub use view::{EntryDetail, FieldView, GroupNode};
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
