use crate::{
    BiometricMethod, ClipboardClearResult, CreatedFile, FileError, FileIdentity, FileRead,
    FileSelection, HttpError, HttpRequest, HttpResponse, ImageReadError, KeychainError,
    KeychainPolicy, MenuItemState, SaveGrant, StatusItem, SystemErrorDetail, Token, WebAuthError,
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
        prompt: String,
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
    HttpRequest {
        token: Token,
        request: HttpRequest,
    },
    RevealInFileManager {
        reference: String,
    },
    SetMenuItems {
        items: Vec<MenuItemState>,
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

impl Effect {
    pub fn capability_name(&self) -> Option<&'static str> {
        Some(match self {
            Self::PickOpenFile { .. } => "pickOpenFile",
            Self::PickSaveFile { .. } => "pickSaveFile",
            Self::LocalIpcListen { .. } => "localIpcListen",
            Self::LocalIpcStop { .. } => "localIpcStop",
            Self::LocalIpcSend { .. } => "localIpcSend",
            Self::LocalIpcClose { .. } => "localIpcClose",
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
            Self::SetMenuItems { .. } => "setMenuItems",
            Self::SetStatusItem { .. } => "setStatusItem",
            Self::ActivateWindow => "activateWindow",
            Self::HideWindow => "hideWindow",
            Self::RequestApplicationTermination => "requestApplicationTermination",
            Self::WakeAt { .. } | Self::HttpRequest { .. } => return None,
        })
    }
}

impl fmt::Debug for Effect {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        let name = match self {
            Self::HttpRequest { .. } => "HttpRequest",
            _ => self.capability_name().unwrap_or("WakeAt"),
        };
        f.debug_tuple("Effect").field(&name).finish()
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
    HttpResponse {
        token: Token,
        result: Result<HttpResponse, HttpError>,
    },
    Woke,
    /// Carries an optional validated OS error detail alongside a receipt `Outcome`.
    WithSystemError {
        outcome: Box<Outcome>,
        system_error: Option<SystemErrorDetail>,
    },
}

impl Outcome {
    /// Wraps `self` with a validated `SystemErrorDetail` when present.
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
            Self::HttpResponse { .. } => "HttpResponse",
            Self::Woke => "Woke",
            Self::WithSystemError { outcome, .. } => return outcome.fmt(f),
        })
    }
}
