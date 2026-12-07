//! Platform capability inventory, typed requests/receipts, and dispatch.

mod effect;
mod platform;
mod types;

pub use effect::{Effect, Outcome};
pub use platform::{Platform, drive_effects, execute_effect};
pub use types::{
    BiometricMethod, ClipboardClearResult, CloseScope, CreatedFile, FileError, FileFailure,
    FileIdentity, FileRead, FileSelection, HttpError, HttpHeader, HttpMethod, HttpRequest,
    HttpResponse, ImageReadError, KeychainError, KeychainFailure, KeychainPolicy, LocalIpcEvent,
    MenuItemState, SaveGrant, StatusItem, StatusItemAction, SystemErrorDetail, SystemErrorDomain,
    SystemEvent, Token, WebAuthError,
};

pub const CAPABILITIES: &[&str] = &[
    "pickOpenFile",
    "pickSaveFile",
    "localIpcListen",
    "localIpcStop",
    "localIpcSend",
    "localIpcClose",
    "applicationSupportDirectory",
    "createReference",
    "releaseReference",
    "discardHandle",
    "readFile",
    "atomicReplace",
    "writeNewFile",
    "discardSaveGrant",
    "keychainPut",
    "keychainGet",
    "keychainDelete",
    "keychainList",
    "biometricCapability",
    "clipboardWrite",
    "clipboardClearIfToken",
    "clipboardReadImage",
    "captureScreenImage",
    "pickPhotoImage",
    "captureCameraImage",
    "setMenuItems",
    "setStatusItem",
    "activateWindow",
    "hideWindow",
    "requestApplicationTermination",
    "openURL",
    "openWebAuth",
    "revealInFileManager",
];

pub const BANNED_WORDS: &[&str] = &[
    "vault",
    "unlock",
    "entry",
    "recycle",
    "attachment",
    "creation",
    "recovery",
    "cleanup",
    "backup",
    "preference",
    "quickunlock",
    "editing",
    "history",
    "epoch",
    "generation",
    "selection",
    "browser",
    "chrome",
    "autofill",
    "credential",
    "session",
];
