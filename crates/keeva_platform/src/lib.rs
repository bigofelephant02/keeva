//! Platform capability inventory, typed requests/receipts, and dispatch.

#![forbid(unsafe_code)]

mod effect;
mod platform;
mod types;

pub use effect::{Effect, EffectClass, Outcome};
pub use platform::{Platform, drive_effects, execute_effect};
pub use types::{
    BiometricMethod, ClipboardClearResult, CloseScope, CreatedFile, FileError, FileIdentity,
    FileRead, FileSelection, ImageReadError, KeychainError, KeychainPolicy, KeychainPromptKind,
    LocalIpcEvent, PlatformFailure, PlatformResult, SaveGrant, StatusItem, StatusItemAction,
    SystemErrorDetail, SystemErrorDomain, SystemEvent, Token, WebAuthError,
};

pub const CAPABILITIES: &[&str] = &[
    "pickOpenFile",
    "pickSaveFile",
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
    "setStatusItem",
    "activateWindow",
    "hideWindow",
    "openSettingsWindow",
    "closeSecondaryWindows",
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
