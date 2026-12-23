use crate::{
    BiometricMethod, ClipboardClearResult, CreatedFile, FileError, FileIdentity, FileRead,
    FileSelection, ImageReadError, KeychainError, KeychainPolicy, SaveGrant, StatusItem,
    SystemErrorDetail, Token, WebAuthError,
};
use std::fmt;
use zeroize::Zeroizing;

/// A host request. Platform implementations do not interpret the token.
#[derive(PartialEq, Eq)]
pub enum Effect {
    PickOpenFile {
        token: Token,
        extensions: Vec<String>,
    },
    PickSaveFile {
        token: Token,
        suggested_name: String,
        extensions: Vec<String>,
    },
    LocalIpcListen {
        token: Token,
        endpoint: String,
    },
    LocalIpcStop {
        token: Token,
        endpoint: String,
    },
    LocalIpcSend {
        token: Token,
        connection_id: String,
        bytes: Zeroizing<Vec<u8>>,
    },
    LocalIpcClose {
        token: Token,
        connection_id: String,
    },
    CreateReference {
        token: Token,
        handle: String,
    },
    ReleaseReference {
        reference: String,
    },
    DiscardHandle {
        handle: String,
    },
    ReadFile {
        token: Token,
        reference: String,
        max_bytes: u64,
    },
    AtomicReplace {
        token: Token,
        reference: String,
        bytes: Zeroizing<Vec<u8>>,
    },
    WriteNewFile {
        token: Token,
        grant: String,
        bytes: Zeroizing<Vec<u8>>,
    },
    DiscardSaveGrant {
        grant: String,
    },
    KeychainPut {
        token: Token,
        account: String,
        policy: KeychainPolicy,
        bytes: Zeroizing<Vec<u8>>,
    },
    KeychainGet {
        token: Token,
        account: String,
        interactive: bool,
    },
    KeychainDelete {
        token: Token,
        account: String,
    },
    KeychainList {
        token: Token,
    },
    BiometricCapability {
        token: Token,
    },
    ClipboardWrite {
        token: Token,
        text: Zeroizing<String>,
        concealed: bool,
    },
    ClipboardClearIfToken {
        token: Token,
        clipboard_token: String,
    },
    ClipboardReadImage {
        token: Token,
        max_edge_px: u32,
        max_bytes: u64,
    },
    CaptureScreenImage {
        token: Token,
        display_id: Option<u32>,
        exclude_self: bool,
        max_edge_px: u32,
        max_bytes: u64,
    },
    PickPhotoImage {
        token: Token,
        max_edge_px: u32,
        max_bytes: u64,
    },
    CaptureCameraImage {
        token: Token,
        max_edge_px: u32,
        max_bytes: u64,
    },
    OpenUrl {
        token: Token,
        url: String,
    },
    OpenWebAuth {
        token: Token,
        auth_url: Zeroizing<String>,
        callback_scheme: String,
    },
    RevealInFileManager {
        reference: String,
    },
    SetStatusItem {
        item: Option<StatusItem>,
    },
    ActivateWindow,
    HideWindow,
    RequestApplicationTermination,
    WakeAt {
        at_ms: u64,
    },
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum EffectClass {
    RuntimeOwned,
    HeadlessReadOnly,
    HeadlessMutating,
    InteractiveUi,
}

impl Effect {
    pub fn execution_class(&self) -> EffectClass {
        match self {
            Self::WakeAt { .. }
            | Self::LocalIpcListen { .. }
            | Self::LocalIpcStop { .. }
            | Self::LocalIpcSend { .. }
            | Self::LocalIpcClose { .. } => EffectClass::RuntimeOwned,
            Self::ReadFile { .. }
            | Self::KeychainGet {
                interactive: false, ..
            }
            | Self::KeychainList { .. }
            | Self::BiometricCapability { .. } => EffectClass::HeadlessReadOnly,
            Self::PickOpenFile { .. }
            | Self::PickSaveFile { .. }
            | Self::KeychainPut {
                policy: KeychainPolicy::BiometryCurrentSet | KeychainPolicy::WindowsHello,
                ..
            }
            | Self::KeychainGet {
                interactive: true, ..
            }
            | Self::ClipboardReadImage { .. }
            | Self::CaptureScreenImage { .. }
            | Self::PickPhotoImage { .. }
            | Self::CaptureCameraImage { .. }
            | Self::OpenWebAuth { .. } => EffectClass::InteractiveUi,
            Self::CreateReference { .. }
            | Self::ReleaseReference { .. }
            | Self::DiscardHandle { .. }
            | Self::AtomicReplace { .. }
            | Self::WriteNewFile { .. }
            | Self::DiscardSaveGrant { .. }
            | Self::KeychainPut {
                policy: KeychainPolicy::WhenUnlockedThisDeviceOnly,
                ..
            }
            | Self::KeychainDelete { .. }
            | Self::ClipboardWrite { .. }
            | Self::ClipboardClearIfToken { .. }
            | Self::SetStatusItem { .. }
            | Self::ActivateWindow
            | Self::HideWindow
            | Self::RequestApplicationTermination
            | Self::OpenUrl { .. }
            | Self::RevealInFileManager { .. } => EffectClass::HeadlessMutating,
        }
    }

    pub fn requires_claim(&self) -> bool {
        matches!(
            self,
            Self::AtomicReplace { .. }
                | Self::WriteNewFile { .. }
                | Self::KeychainPut { .. }
                | Self::ClipboardWrite { .. }
                | Self::LocalIpcSend { .. }
                | Self::OpenUrl { .. }
        )
    }

    pub fn is_cleanup(&self) -> bool {
        match self {
            Self::ReleaseReference { .. }
            | Self::DiscardHandle { .. }
            | Self::DiscardSaveGrant { .. }
            | Self::KeychainDelete { .. }
            | Self::ClipboardClearIfToken { .. }
            | Self::LocalIpcStop { .. }
            | Self::LocalIpcClose { .. } => true,
            Self::SetStatusItem { item } => item.is_none(),
            _ => false,
        }
    }

    pub fn capability_name(&self) -> Option<&'static str> {
        Some(match self {
            Self::PickOpenFile { .. } => "pickOpenFile",
            Self::PickSaveFile { .. } => "pickSaveFile",
            Self::LocalIpcListen { .. }
            | Self::LocalIpcStop { .. }
            | Self::LocalIpcSend { .. }
            | Self::LocalIpcClose { .. } => return None,
            Self::CreateReference { .. } => "createReference",
            Self::ReleaseReference { .. } => "releaseReference",
            Self::DiscardHandle { .. } => "discardHandle",
            Self::ReadFile { .. } => "readFile",
            Self::AtomicReplace { .. } => "atomicReplace",
            Self::WriteNewFile { .. } => "writeNewFile",
            Self::DiscardSaveGrant { .. } => "discardSaveGrant",
            Self::KeychainPut { .. } => "keychainPut",
            Self::KeychainGet { .. } => "keychainGet",
            Self::KeychainDelete { .. } => "keychainDelete",
            Self::KeychainList { .. } => "keychainList",
            Self::BiometricCapability { .. } => "biometricCapability",
            Self::ClipboardWrite { .. } => "clipboardWrite",
            Self::ClipboardClearIfToken { .. } => "clipboardClearIfToken",
            Self::ClipboardReadImage { .. } => "clipboardReadImage",
            Self::CaptureScreenImage { .. } => "captureScreenImage",
            Self::PickPhotoImage { .. } => "pickPhotoImage",
            Self::CaptureCameraImage { .. } => "captureCameraImage",
            Self::OpenUrl { .. } => "openURL",
            Self::OpenWebAuth { .. } => "openWebAuth",
            Self::RevealInFileManager { .. } => "revealInFileManager",
            Self::SetStatusItem { .. } => "setStatusItem",
            Self::ActivateWindow => "activateWindow",
            Self::HideWindow => "hideWindow",
            Self::RequestApplicationTermination => "requestApplicationTermination",
            Self::WakeAt { .. } => return None,
        })
    }

    pub fn debug_name(&self) -> &'static str {
        if let Some(name) = self.capability_name() {
            return name;
        }
        match self {
            Self::LocalIpcListen { .. } => "localIpcListen",
            Self::LocalIpcStop { .. } => "localIpcStop",
            Self::LocalIpcSend { .. } => "localIpcSend",
            Self::LocalIpcClose { .. } => "localIpcClose",
            Self::WakeAt { .. } => "WakeAt",
            _ => unreachable!("non-runtime effect missing capability_name"),
        }
    }
}

impl fmt::Debug for Effect {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_tuple("Effect").field(&self.debug_name()).finish()
    }
}

/// A host receipt. Failure and cancellation are distinct where provided by the OS.
#[derive(PartialEq, Eq)]
pub enum Outcome {
    OpenFilePicked {
        token: Token,
        result: Result<Option<FileSelection>, FileError>,
    },
    SaveFilePicked {
        token: Token,
        result: Result<Option<SaveGrant>, FileError>,
    },
    LocalIpcListening {
        token: Token,
        result: Result<(), FileError>,
    },
    LocalIpcStopped {
        token: Token,
        result: Result<(), FileError>,
    },
    LocalIpcSent {
        token: Token,
        result: Result<(), FileError>,
    },
    LocalIpcClosed {
        token: Token,
        result: Result<(), FileError>,
    },
    ReferenceCreated {
        token: Token,
        result: Result<FileSelection, FileError>,
    },
    FileRead {
        token: Token,
        result: Result<FileRead, FileError>,
    },
    FileReplaced {
        token: Token,
        result: Result<Option<FileIdentity>, FileError>,
    },
    NewFileWritten {
        token: Token,
        result: Result<CreatedFile, FileError>,
    },
    KeychainStored {
        token: Token,
        result: Result<(), KeychainError>,
    },
    KeychainRead {
        token: Token,
        result: Result<Zeroizing<Vec<u8>>, KeychainError>,
    },
    KeychainDeleted {
        token: Token,
        result: Result<(), KeychainError>,
    },
    KeychainListed {
        token: Token,
        result: Result<Vec<String>, KeychainError>,
    },
    BiometricCapability {
        token: Token,
        method: Option<BiometricMethod>,
    },
    ClipboardWritten {
        token: Token,
        clipboard_token: Option<String>,
    },
    ClipboardCleared {
        token: Token,
        result: ClipboardClearResult,
    },
    ClipboardImageRead {
        token: Token,
        result: Result<Zeroizing<Vec<u8>>, ImageReadError>,
    },
    ScreenImageCaptured {
        token: Token,
        result: Result<Zeroizing<Vec<u8>>, ImageReadError>,
    },
    PhotoImagePicked {
        token: Token,
        result: Result<Zeroizing<Vec<u8>>, ImageReadError>,
    },
    CameraImageCaptured {
        token: Token,
        result: Result<Zeroizing<Vec<u8>>, ImageReadError>,
    },
    UrlOpened {
        token: Token,
        opened: bool,
    },
    WebAuthOpened {
        token: Token,
        result: Result<Zeroizing<String>, WebAuthError>,
    },
    Woke,
    WithSystemError {
        outcome: Box<Outcome>,
        system_error: Option<SystemErrorDetail>,
    },
}

impl Outcome {
    pub fn with_system_error(self, system_error: Option<SystemErrorDetail>) -> Self {
        let (inner, existing) = self.into_parts();
        match system_error.or(existing) {
            Some(detail) => Self::WithSystemError {
                outcome: Box::new(inner),
                system_error: Some(detail),
            },
            None => inner,
        }
    }

    /// Unwraps any `WithSystemError` layer, returning the base `Outcome` and its detail.
    pub fn into_parts(self) -> (Self, Option<SystemErrorDetail>) {
        let mut current = self;
        let mut detail = None;
        while let Self::WithSystemError {
            outcome,
            system_error,
        } = current
        {
            if detail.is_none() {
                detail = system_error;
            }
            current = *outcome;
        }
        (current, detail)
    }

    pub fn system_error(&self) -> Option<SystemErrorDetail> {
        match self {
            Self::WithSystemError {
                outcome,
                system_error,
            } => system_error.or_else(|| outcome.system_error()),
            _ => None,
        }
    }
}

impl fmt::Debug for Outcome {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            Self::OpenFilePicked { .. } => "OpenFilePicked",
            Self::SaveFilePicked { .. } => "SaveFilePicked",
            Self::LocalIpcListening { .. } => "LocalIpcListening",
            Self::LocalIpcStopped { .. } => "LocalIpcStopped",
            Self::LocalIpcSent { .. } => "LocalIpcSent",
            Self::LocalIpcClosed { .. } => "LocalIpcClosed",
            Self::ReferenceCreated { .. } => "ReferenceCreated",
            Self::FileRead { .. } => "FileRead",
            Self::FileReplaced { .. } => "FileReplaced",
            Self::NewFileWritten { .. } => "NewFileWritten",
            Self::KeychainStored { .. } => "KeychainStored",
            Self::KeychainRead { .. } => "KeychainRead",
            Self::KeychainDeleted { .. } => "KeychainDeleted",
            Self::KeychainListed { .. } => "KeychainListed",
            Self::BiometricCapability { .. } => "BiometricCapability",
            Self::ClipboardWritten { .. } => "ClipboardWritten",
            Self::ClipboardCleared { .. } => "ClipboardCleared",
            Self::ClipboardImageRead { .. } => "ClipboardImageRead",
            Self::ScreenImageCaptured { .. } => "ScreenImageCaptured",
            Self::PhotoImagePicked { .. } => "PhotoImagePicked",
            Self::CameraImageCaptured { .. } => "CameraImageCaptured",
            Self::UrlOpened { .. } => "UrlOpened",
            Self::WebAuthOpened { .. } => "WebAuthOpened",
            Self::Woke => "Woke",
            Self::WithSystemError { outcome, .. } => return outcome.fmt(f),
        })
    }
}
