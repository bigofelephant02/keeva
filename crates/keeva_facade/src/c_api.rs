//! Desktop C-ABI bridge matching `crates/keeva_facade/include/keeva_host.h`.
//!
//! Native hosts pass a `KeevaPlatformVTable` at startup and complete async
//! operations via `keeva_host_complete_op` without blocking OS main loops.

use std::collections::HashMap;
use std::ffi::{CStr, CString, c_char, c_void};
use std::ptr;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex, OnceLock, mpsc};

use keeva_core::{CloseCoordinationKind, CloseScope, SystemEvent};
use keeva_platform::{
    BiometricMethod, ClipboardClearResult, CreatedFile, FileError, FileIdentity, FileRead,
    FileSelection, ImageReadError, KeychainError, KeychainPolicy, KeychainPromptKind, Platform,
    PlatformFailure, PlatformResult, SaveGrant, StatusItem, SystemErrorDetail, WebAuthError,
};
use serde::Serialize;
use zeroize::Zeroizing;

use crate::runtime::close_driver::CloseHostCallbacks;
use crate::runtime::{HostRuntime, labels};

pub const KEEVA_HOST_ABI_VERSION: u32 = 1;

const OP_OK: u32 = 0;
const OP_ERR_NOT_FOUND: u32 = 1;
const OP_ERR_PERMISSION_DENIED: u32 = 2;
const OP_ERR_ALREADY_EXISTS: u32 = 3;
const OP_ERR_TOO_LARGE: u32 = 4;
const OP_ERR_INVALID_REFERENCE: u32 = 5;
const OP_ERR_UNSUPPORTED: u32 = 6;
const OP_ERR_IO: u32 = 7;
const OP_ERR_OUTCOME_UNCERTAIN: u32 = 8;
const OP_ERR_CANCELLED: u32 = 10;
const OP_ERR_UNAVAILABLE: u32 = 11;
#[allow(dead_code)]
const OP_ERR_FAILED: u32 = 12;
const OP_ERR_EMPTY: u32 = 13;

#[repr(C)]
#[derive(Clone, Copy)]
pub struct KeevaPlatformVTable {
    pub abi_version: u32,
    pub user_data: *mut c_void,

    pub pick_open_file: Option<unsafe extern "C" fn(*mut c_void, u64, *const c_char)>,
    pub pick_save_file:
        Option<unsafe extern "C" fn(*mut c_void, u64, *const c_char, *const c_char)>,
    pub application_support_directory: Option<unsafe extern "C" fn(*mut c_void, u64)>,
    pub create_reference: Option<unsafe extern "C" fn(*mut c_void, u64, *const c_char)>,
    pub read_file: Option<unsafe extern "C" fn(*mut c_void, u64, *const c_char, u64)>,
    pub atomic_replace:
        Option<unsafe extern "C" fn(*mut c_void, u64, *const c_char, *const u8, usize)>,
    pub write_new_file:
        Option<unsafe extern "C" fn(*mut c_void, u64, *const c_char, *const u8, usize)>,

    pub keychain_put: Option<
        unsafe extern "C" fn(*mut c_void, u64, *const c_char, *const u8, usize, u32, *const c_char),
    >,
    pub keychain_get:
        Option<unsafe extern "C" fn(*mut c_void, u64, *const c_char, bool, *const c_char)>,
    pub keychain_delete: Option<unsafe extern "C" fn(*mut c_void, u64, *const c_char)>,
    pub keychain_list: Option<unsafe extern "C" fn(*mut c_void, u64)>,
    pub biometric_capability: Option<unsafe extern "C" fn(*mut c_void, u64)>,

    pub clipboard_write: Option<unsafe extern "C" fn(*mut c_void, u64, *const c_char, bool)>,
    pub clipboard_clear_if_token: Option<unsafe extern "C" fn(*mut c_void, u64, *const c_char)>,
    pub clipboard_read_image: Option<unsafe extern "C" fn(*mut c_void, u64, u32, u64)>,
    pub capture_screen_image:
        Option<unsafe extern "C" fn(*mut c_void, u64, bool, u32, bool, u32, u64)>,
    pub pick_photo_image: Option<unsafe extern "C" fn(*mut c_void, u64, u32, u64)>,
    pub capture_camera_image: Option<unsafe extern "C" fn(*mut c_void, u64, u32, u64)>,

    pub open_url: Option<unsafe extern "C" fn(*mut c_void, u64, *const c_char)>,
    pub open_web_auth: Option<unsafe extern "C" fn(*mut c_void, u64, *const c_char, *const c_char)>,

    pub release_reference: Option<unsafe extern "C" fn(*mut c_void, *const c_char)>,
    pub discard_handle: Option<unsafe extern "C" fn(*mut c_void, *const c_char)>,
    pub discard_save_grant: Option<unsafe extern "C" fn(*mut c_void, *const c_char)>,
    pub reveal_in_file_manager: Option<unsafe extern "C" fn(*mut c_void, *const c_char)>,
    pub set_status_item: Option<unsafe extern "C" fn(*mut c_void, *const c_char)>,
    pub activate_window: Option<unsafe extern "C" fn(*mut c_void)>,
    pub hide_window: Option<unsafe extern "C" fn(*mut c_void)>,
    pub open_settings_window: Option<unsafe extern "C" fn(*mut c_void, *const c_char)>,
    pub close_secondary_windows: Option<unsafe extern "C" fn(*mut c_void)>,
    pub request_application_termination: Option<unsafe extern "C" fn(*mut c_void)>,

    pub prompt_window_close:
        Option<unsafe extern "C" fn(*mut c_void, *const c_char, *const c_char, u32)>,
    pub hide_secondary_window: Option<unsafe extern "C" fn(*mut c_void, *const c_char)>,
    pub restore_secondary_windows: Option<unsafe extern "C" fn(*mut c_void, *const c_char)>,
    pub complete_termination: Option<unsafe extern "C" fn(*mut c_void, *const c_char)>,
}

// SAFETY: Host vtable pointers and user_data remain valid for the process lifetime.
unsafe impl Send for KeevaPlatformVTable {}
unsafe impl Sync for KeevaPlatformVTable {}

pub(crate) struct OpCompletion {
    pub(crate) status: u32,
    pub(crate) payload: Zeroizing<Vec<u8>>,
    pub(crate) system_error: Option<SystemErrorDetail>,
}

#[derive(Default)]
pub(crate) struct OpTable {
    next_id: AtomicU64,
    pending: Mutex<HashMap<u64, mpsc::SyncSender<OpCompletion>>>,
}

impl OpTable {
    pub(crate) fn allocate(&self) -> (u64, mpsc::Receiver<OpCompletion>) {
        let id = self.next_id.fetch_add(1, Ordering::Relaxed) + 1;
        let (tx, rx) = mpsc::sync_channel(1);
        self.pending
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .insert(id, tx);
        (id, rx)
    }

    pub(crate) fn complete(&self, op_id: u64, completion: OpCompletion) {
        if let Some(tx) = self
            .pending
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .remove(&op_id)
        {
            let _ = tx.send(completion);
        }
    }

    pub(crate) fn cancel_all(&self) {
        let drained: Vec<_> = self
            .pending
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .drain()
            .map(|(_, tx)| tx)
            .collect();
        for tx in drained {
            let _ = tx.send(OpCompletion {
                status: OP_ERR_CANCELLED,
                payload: Zeroizing::new(Vec::new()),
                system_error: None,
            });
        }
    }
}

pub(crate) struct CPlatformAdapter {
    vtable: KeevaPlatformVTable,
    ops: Arc<OpTable>,
}

impl CPlatformAdapter {
    pub(crate) fn new(vtable: KeevaPlatformVTable, ops: Arc<OpTable>) -> Self {
        Self { vtable, ops }
    }

    fn wait_op(&self, rx: mpsc::Receiver<OpCompletion>) -> OpCompletion {
        rx.recv().unwrap_or(OpCompletion {
            status: OP_ERR_CANCELLED,
            payload: Zeroizing::new(Vec::new()),
            system_error: None,
        })
    }

    fn map_file_err(status: u32, sys: Option<SystemErrorDetail>) -> PlatformFailure<FileError> {
        let error = match status {
            OP_ERR_NOT_FOUND => FileError::NotFound,
            OP_ERR_PERMISSION_DENIED => FileError::PermissionDenied,
            OP_ERR_ALREADY_EXISTS => FileError::AlreadyExists,
            OP_ERR_TOO_LARGE => FileError::TooLarge,
            OP_ERR_INVALID_REFERENCE => FileError::InvalidReference,
            OP_ERR_UNSUPPORTED => FileError::Unsupported,
            OP_ERR_IO => FileError::Io,
            OP_ERR_OUTCOME_UNCERTAIN => FileError::OutcomeUncertain,
            _ => FileError::Unexpected,
        };
        PlatformFailure::with_system_error(error, sys)
    }

    fn map_keychain_err(
        status: u32,
        sys: Option<SystemErrorDetail>,
    ) -> PlatformFailure<KeychainError> {
        let error = match status {
            OP_ERR_CANCELLED => KeychainError::Cancelled,
            OP_ERR_NOT_FOUND => KeychainError::NotFound,
            OP_ERR_UNAVAILABLE | OP_ERR_UNSUPPORTED => KeychainError::Unavailable,
            _ => KeychainError::Failed,
        };
        PlatformFailure::with_system_error(error, sys)
    }

    fn map_image_err(
        status: u32,
        sys: Option<SystemErrorDetail>,
    ) -> PlatformFailure<ImageReadError> {
        let error = match status {
            OP_ERR_EMPTY => ImageReadError::Empty,
            OP_ERR_TOO_LARGE => ImageReadError::TooLarge,
            OP_ERR_PERMISSION_DENIED => ImageReadError::PermissionDenied,
            OP_ERR_CANCELLED => ImageReadError::Cancelled,
            OP_ERR_UNAVAILABLE => ImageReadError::Unavailable,
            OP_ERR_UNSUPPORTED => ImageReadError::Unsupported,
            _ => ImageReadError::Failed,
        };
        PlatformFailure::with_system_error(error, sys)
    }

    fn map_web_auth_err(
        status: u32,
        sys: Option<SystemErrorDetail>,
    ) -> PlatformFailure<WebAuthError> {
        let error = match status {
            OP_ERR_CANCELLED => WebAuthError::Cancelled,
            OP_ERR_UNSUPPORTED => WebAuthError::Unsupported,
            _ => WebAuthError::Failed,
        };
        PlatformFailure::with_system_error(error, sys)
    }

    fn current_locale() -> String {
        HostRuntime::global()
            .map(|rt| rt.locale())
            .unwrap_or_else(|| "zh-CN".to_owned())
    }
}

fn cstr(text: &str) -> CString {
    CString::new(text).unwrap_or_else(|_| CString::new("").unwrap())
}

#[derive(serde::Deserialize)]
struct ReadFileMeta {
    identity: Option<FileIdentity>,
    writable: Option<bool>,
}

#[derive(Serialize)]
struct StatusActionWire<'a> {
    id: &'a str,
    title: &'a str,
    enabled: bool,
    reference: &'a str,
    #[serde(rename = "separatorBefore")]
    separator_before: bool,
}

#[derive(Serialize)]
struct StatusItemWire<'a> {
    header: &'a str,
    #[serde(rename = "primaryReference")]
    primary_reference: &'a str,
    actions: Vec<StatusActionWire<'a>>,
}

impl Platform for CPlatformAdapter {
    fn pick_open_file(
        &self,
        extensions: &[String],
    ) -> PlatformResult<Option<FileSelection>, FileError> {
        let Some(f) = self.vtable.pick_open_file else {
            return Err(PlatformFailure::new(FileError::Unsupported));
        };
        let (op_id, rx) = self.ops.allocate();
        let exts = cstr(&serde_json::to_string(extensions).unwrap_or_else(|_| "[]".into()));
        unsafe { f(self.vtable.user_data, op_id, exts.as_ptr()) };
        let comp = self.wait_op(rx);
        if comp.status != OP_OK {
            return Err(Self::map_file_err(comp.status, comp.system_error));
        }
        if comp.payload.is_empty() {
            return Ok(None);
        }
        serde_json::from_slice(&comp.payload)
            .map(Some)
            .map_err(|_| PlatformFailure::new(FileError::Unexpected))
    }

    fn pick_save_file(
        &self,
        suggested_name: &str,
        extensions: &[String],
    ) -> PlatformResult<Option<SaveGrant>, FileError> {
        let Some(f) = self.vtable.pick_save_file else {
            return Err(PlatformFailure::new(FileError::Unsupported));
        };
        let (op_id, rx) = self.ops.allocate();
        let name = cstr(suggested_name);
        let exts = cstr(&serde_json::to_string(extensions).unwrap_or_else(|_| "[]".into()));
        unsafe { f(self.vtable.user_data, op_id, name.as_ptr(), exts.as_ptr()) };
        let comp = self.wait_op(rx);
        if comp.status != OP_OK {
            return Err(Self::map_file_err(comp.status, comp.system_error));
        }
        if comp.payload.is_empty() {
            return Ok(None);
        }
        #[derive(serde::Deserialize)]
        struct SaveGrantWire {
            token: String,
            display_name: Option<String>,
            directory: Option<String>,
            destination_identity: Option<FileIdentity>,
        }
        serde_json::from_slice::<SaveGrantWire>(&comp.payload)
            .map(|w| {
                Some(SaveGrant {
                    token: w.token,
                    display_name: w.display_name,
                    directory: w.directory,
                    destination_identity: w.destination_identity,
                })
            })
            .map_err(|_| PlatformFailure::new(FileError::Unexpected))
    }

    fn application_support_directory(&self) -> PlatformResult<String, FileError> {
        let Some(f) = self.vtable.application_support_directory else {
            return Err(PlatformFailure::new(FileError::Unsupported));
        };
        let (op_id, rx) = self.ops.allocate();
        unsafe { f(self.vtable.user_data, op_id) };
        let comp = self.wait_op(rx);
        if comp.status != OP_OK {
            return Err(Self::map_file_err(comp.status, comp.system_error));
        }
        String::from_utf8(comp.payload.to_vec())
            .map_err(|_| PlatformFailure::new(FileError::Unexpected))
    }

    fn create_reference(&self, handle: &str) -> PlatformResult<FileSelection, FileError> {
        let Some(f) = self.vtable.create_reference else {
            return Err(PlatformFailure::new(FileError::Unsupported));
        };
        let (op_id, rx) = self.ops.allocate();
        let h = cstr(handle);
        unsafe { f(self.vtable.user_data, op_id, h.as_ptr()) };
        let comp = self.wait_op(rx);
        if comp.status != OP_OK {
            return Err(Self::map_file_err(comp.status, comp.system_error));
        }
        serde_json::from_slice(&comp.payload)
            .map_err(|_| PlatformFailure::new(FileError::Unexpected))
    }

    fn release_reference(&self, reference: &str) {
        if let Some(f) = self.vtable.release_reference {
            let r = cstr(reference);
            unsafe { f(self.vtable.user_data, r.as_ptr()) };
        }
    }

    fn discard_handle(&self, handle: &str) {
        if let Some(f) = self.vtable.discard_handle {
            let h = cstr(handle);
            unsafe { f(self.vtable.user_data, h.as_ptr()) };
        }
    }

    fn read_file(&self, reference: &str, max_bytes: u64) -> PlatformResult<FileRead, FileError> {
        let Some(f) = self.vtable.read_file else {
            return Err(PlatformFailure::new(FileError::Unsupported));
        };
        let (op_id, rx) = self.ops.allocate();
        let r = cstr(reference);
        unsafe { f(self.vtable.user_data, op_id, r.as_ptr(), max_bytes) };
        let comp = self.wait_op(rx);
        if comp.status != OP_OK {
            return Err(Self::map_file_err(comp.status, comp.system_error));
        }
        if comp.payload.len() < 4 {
            return Err(PlatformFailure::new(FileError::Unexpected));
        }
        let meta_len = u32::from_le_bytes([
            comp.payload[0],
            comp.payload[1],
            comp.payload[2],
            comp.payload[3],
        ]) as usize;
        if comp.payload.len() < 4 + meta_len {
            return Err(PlatformFailure::new(FileError::Unexpected));
        }
        let meta: ReadFileMeta = serde_json::from_slice(&comp.payload[4..4 + meta_len])
            .map_err(|_| PlatformFailure::new(FileError::Unexpected))?;
        Ok(FileRead {
            bytes: Zeroizing::new(comp.payload[4 + meta_len..].to_vec()),
            identity: meta.identity,
            writable: meta.writable,
        })
    }

    fn atomic_replace(
        &self,
        reference: &str,
        bytes: &[u8],
    ) -> PlatformResult<Option<FileIdentity>, FileError> {
        let Some(f) = self.vtable.atomic_replace else {
            return Err(PlatformFailure::new(FileError::Unsupported));
        };
        let (op_id, rx) = self.ops.allocate();
        let r = cstr(reference);
        unsafe {
            f(
                self.vtable.user_data,
                op_id,
                r.as_ptr(),
                bytes.as_ptr(),
                bytes.len(),
            )
        };
        let comp = self.wait_op(rx);
        if comp.status != OP_OK {
            return Err(Self::map_file_err(comp.status, comp.system_error));
        }
        if comp.payload.is_empty() {
            return Ok(None);
        }
        serde_json::from_slice(&comp.payload)
            .map(Some)
            .map_err(|_| PlatformFailure::new(FileError::Unexpected))
    }

    fn write_new_file(&self, grant: &str, bytes: &[u8]) -> PlatformResult<CreatedFile, FileError> {
        let Some(f) = self.vtable.write_new_file else {
            return Err(PlatformFailure::new(FileError::Unsupported));
        };
        let (op_id, rx) = self.ops.allocate();
        let g = cstr(grant);
        unsafe {
            f(
                self.vtable.user_data,
                op_id,
                g.as_ptr(),
                bytes.as_ptr(),
                bytes.len(),
            )
        };
        let comp = self.wait_op(rx);
        if comp.status != OP_OK {
            return Err(Self::map_file_err(comp.status, comp.system_error));
        }
        #[derive(serde::Deserialize)]
        struct CreatedFileWire {
            reference: String,
            display_name: Option<String>,
            directory: Option<String>,
            identity: Option<FileIdentity>,
        }
        serde_json::from_slice::<CreatedFileWire>(&comp.payload)
            .map(|w| CreatedFile {
                reference: w.reference,
                display_name: w.display_name,
                directory: w.directory,
                identity: w.identity,
            })
            .map_err(|_| PlatformFailure::new(FileError::Unexpected))
    }

    fn discard_save_grant(&self, grant: &str) {
        if let Some(f) = self.vtable.discard_save_grant {
            let g = cstr(grant);
            unsafe { f(self.vtable.user_data, g.as_ptr()) };
        }
    }

    fn keychain_put(
        &self,
        account: &str,
        bytes: &[u8],
        policy: KeychainPolicy,
        prompt: Option<KeychainPromptKind>,
    ) -> PlatformResult<(), KeychainError> {
        let Some(f) = self.vtable.keychain_put else {
            return Err(PlatformFailure::new(KeychainError::Unavailable));
        };
        let (op_id, rx) = self.ops.allocate();
        let acc = cstr(account);
        let policy_code = match policy {
            KeychainPolicy::BiometryCurrentSet => 0,
            KeychainPolicy::WhenUnlockedThisDeviceOnly => 1,
            KeychainPolicy::WindowsHello => 2,
        };
        let prompt_str = prompt
            .map(|p| labels::biometric_prompt_text(p, &Self::current_locale()))
            .unwrap_or("");
        let prompt_c = cstr(prompt_str);
        unsafe {
            f(
                self.vtable.user_data,
                op_id,
                acc.as_ptr(),
                bytes.as_ptr(),
                bytes.len(),
                policy_code,
                prompt_c.as_ptr(),
            )
        };
        let comp = self.wait_op(rx);
        if comp.status != OP_OK {
            return Err(Self::map_keychain_err(comp.status, comp.system_error));
        }
        Ok(())
    }

    fn keychain_get(
        &self,
        account: &str,
        interactive: bool,
        prompt: Option<KeychainPromptKind>,
    ) -> PlatformResult<Zeroizing<Vec<u8>>, KeychainError> {
        let Some(f) = self.vtable.keychain_get else {
            return Err(PlatformFailure::new(KeychainError::Unavailable));
        };
        let (op_id, rx) = self.ops.allocate();
        let acc = cstr(account);
        let prompt_str = prompt
            .map(|p| labels::biometric_prompt_text(p, &Self::current_locale()))
            .unwrap_or("");
        let prompt_c = cstr(prompt_str);
        unsafe {
            f(
                self.vtable.user_data,
                op_id,
                acc.as_ptr(),
                interactive,
                prompt_c.as_ptr(),
            )
        };
        let comp = self.wait_op(rx);
        if comp.status != OP_OK {
            return Err(Self::map_keychain_err(comp.status, comp.system_error));
        }
        Ok(comp.payload)
    }

    fn keychain_delete(&self, account: &str) -> PlatformResult<(), KeychainError> {
        let Some(f) = self.vtable.keychain_delete else {
            return Err(PlatformFailure::new(KeychainError::Unavailable));
        };
        let (op_id, rx) = self.ops.allocate();
        let acc = cstr(account);
        unsafe { f(self.vtable.user_data, op_id, acc.as_ptr()) };
        let comp = self.wait_op(rx);
        if comp.status != OP_OK {
            return Err(Self::map_keychain_err(comp.status, comp.system_error));
        }
        Ok(())
    }

    fn keychain_list(&self) -> PlatformResult<Vec<String>, KeychainError> {
        let Some(f) = self.vtable.keychain_list else {
            return Err(PlatformFailure::new(KeychainError::Unavailable));
        };
        let (op_id, rx) = self.ops.allocate();
        unsafe { f(self.vtable.user_data, op_id) };
        let comp = self.wait_op(rx);
        if comp.status != OP_OK {
            return Err(Self::map_keychain_err(comp.status, comp.system_error));
        }
        serde_json::from_slice(&comp.payload)
            .map_err(|_| PlatformFailure::new(KeychainError::Failed))
    }

    fn biometric_capability(&self) -> Option<BiometricMethod> {
        let f = self.vtable.biometric_capability?;
        let (op_id, rx) = self.ops.allocate();
        unsafe { f(self.vtable.user_data, op_id) };
        let comp = self.wait_op(rx);
        if comp.status != OP_OK {
            return None;
        }
        match std::str::from_utf8(&comp.payload).ok()? {
            "touchId" => Some(BiometricMethod::TouchId),
            "faceId" => Some(BiometricMethod::FaceId),
            "fingerprint" => Some(BiometricMethod::Fingerprint),
            "device" => Some(BiometricMethod::Device),
            "windowsHello" => Some(BiometricMethod::WindowsHello),
            _ => None,
        }
    }

    fn clipboard_write(&self, text: &str, concealed: bool) -> Option<String> {
        let f = self.vtable.clipboard_write?;
        let (op_id, rx) = self.ops.allocate();
        let t = cstr(text);
        unsafe { f(self.vtable.user_data, op_id, t.as_ptr(), concealed) };
        let comp = self.wait_op(rx);
        if comp.status != OP_OK || comp.payload.is_empty() {
            return None;
        }
        String::from_utf8(comp.payload.to_vec()).ok()
    }

    fn clipboard_clear_if_token(
        &self,
        clipboard_token: &str,
    ) -> (ClipboardClearResult, Option<SystemErrorDetail>) {
        let Some(f) = self.vtable.clipboard_clear_if_token else {
            return (ClipboardClearResult::Failed, None);
        };
        let (op_id, rx) = self.ops.allocate();
        let tok = cstr(clipboard_token);
        unsafe { f(self.vtable.user_data, op_id, tok.as_ptr()) };
        let comp = self.wait_op(rx);
        match std::str::from_utf8(&comp.payload).ok() {
            Some("cleared") => (ClipboardClearResult::Cleared, None),
            Some("ownerChanged") => (ClipboardClearResult::OwnerChanged, None),
            _ => (ClipboardClearResult::Failed, comp.system_error),
        }
    }

    fn clipboard_read_image(
        &self,
        max_edge_px: u32,
        max_bytes: u64,
    ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError> {
        let Some(f) = self.vtable.clipboard_read_image else {
            return Err(PlatformFailure::new(ImageReadError::Unsupported));
        };
        let (op_id, rx) = self.ops.allocate();
        unsafe { f(self.vtable.user_data, op_id, max_edge_px, max_bytes) };
        let comp = self.wait_op(rx);
        if comp.status != OP_OK {
            return Err(Self::map_image_err(comp.status, comp.system_error));
        }
        Ok(comp.payload)
    }

    fn capture_screen_image(
        &self,
        display_id: Option<u32>,
        exclude_self: bool,
        max_edge_px: u32,
        max_bytes: u64,
    ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError> {
        let Some(f) = self.vtable.capture_screen_image else {
            return Err(PlatformFailure::new(ImageReadError::Unsupported));
        };
        let (op_id, rx) = self.ops.allocate();
        unsafe {
            f(
                self.vtable.user_data,
                op_id,
                display_id.is_some(),
                display_id.unwrap_or(0),
                exclude_self,
                max_edge_px,
                max_bytes,
            )
        };
        let comp = self.wait_op(rx);
        if comp.status != OP_OK {
            return Err(Self::map_image_err(comp.status, comp.system_error));
        }
        Ok(comp.payload)
    }

    fn pick_photo_image(
        &self,
        max_edge_px: u32,
        max_bytes: u64,
    ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError> {
        let Some(f) = self.vtable.pick_photo_image else {
            return Err(PlatformFailure::new(ImageReadError::Unsupported));
        };
        let (op_id, rx) = self.ops.allocate();
        unsafe { f(self.vtable.user_data, op_id, max_edge_px, max_bytes) };
        let comp = self.wait_op(rx);
        if comp.status != OP_OK {
            return Err(Self::map_image_err(comp.status, comp.system_error));
        }
        Ok(comp.payload)
    }

    fn capture_camera_image(
        &self,
        max_edge_px: u32,
        max_bytes: u64,
    ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError> {
        let Some(f) = self.vtable.capture_camera_image else {
            return Err(PlatformFailure::new(ImageReadError::Unsupported));
        };
        let (op_id, rx) = self.ops.allocate();
        unsafe { f(self.vtable.user_data, op_id, max_edge_px, max_bytes) };
        let comp = self.wait_op(rx);
        if comp.status != OP_OK {
            return Err(Self::map_image_err(comp.status, comp.system_error));
        }
        Ok(comp.payload)
    }

    fn set_status_item(&self, item: Option<&StatusItem>) {
        let Some(f) = self.vtable.set_status_item else {
            return;
        };
        if let Some(item) = item {
            let wire = StatusItemWire {
                header: &item.header,
                primary_reference: &item.primary_reference,
                actions: item
                    .actions
                    .iter()
                    .map(|a| StatusActionWire {
                        id: &a.id,
                        title: &a.title,
                        enabled: a.enabled,
                        reference: &a.reference,
                        separator_before: a.separator_before,
                    })
                    .collect(),
            };
            let json = cstr(&serde_json::to_string(&wire).unwrap_or_else(|_| "null".into()));
            unsafe { f(self.vtable.user_data, json.as_ptr()) };
        } else {
            unsafe { f(self.vtable.user_data, ptr::null()) };
        }
    }

    fn activate_window(&self) {
        if let Some(f) = self.vtable.activate_window {
            unsafe { f(self.vtable.user_data) };
        }
    }

    fn hide_window(&self) {
        if let Some(f) = self.vtable.hide_window {
            unsafe { f(self.vtable.user_data) };
        }
    }

    fn open_settings_window(&self, argument: Option<&str>) {
        if let Some(f) = self.vtable.open_settings_window {
            if let Some(arg) = argument {
                let c = cstr(arg);
                unsafe { f(self.vtable.user_data, c.as_ptr()) };
            } else {
                unsafe { f(self.vtable.user_data, ptr::null()) };
            }
        }
    }

    fn close_secondary_windows(&self) {
        if let Some(f) = self.vtable.close_secondary_windows {
            unsafe { f(self.vtable.user_data) };
        }
    }

    fn request_application_termination(&self) {
        if let Some(f) = self.vtable.request_application_termination {
            unsafe { f(self.vtable.user_data) };
        }
    }

    fn open_url(&self, url: &str) -> bool {
        let Some(f) = self.vtable.open_url else {
            return false;
        };
        let (op_id, rx) = self.ops.allocate();
        let u = cstr(url);
        unsafe { f(self.vtable.user_data, op_id, u.as_ptr()) };
        let comp = self.wait_op(rx);
        comp.status == OP_OK && comp.payload.first() == Some(&1)
    }

    fn open_web_auth(
        &self,
        auth_url: &str,
        callback_scheme: &str,
    ) -> PlatformResult<Zeroizing<String>, WebAuthError> {
        let Some(f) = self.vtable.open_web_auth else {
            return Err(PlatformFailure::new(WebAuthError::Unsupported));
        };
        let (op_id, rx) = self.ops.allocate();
        let u = cstr(auth_url);
        let s = cstr(callback_scheme);
        unsafe { f(self.vtable.user_data, op_id, u.as_ptr(), s.as_ptr()) };
        let comp = self.wait_op(rx);
        if comp.status != OP_OK {
            return Err(Self::map_web_auth_err(comp.status, comp.system_error));
        }
        let text = String::from_utf8(comp.payload.to_vec())
            .map_err(|_| PlatformFailure::new(WebAuthError::Failed))?;
        Ok(Zeroizing::new(text))
    }

    fn reveal_in_file_manager(&self, reference: &str) {
        if let Some(f) = self.vtable.reveal_in_file_manager {
            let r = cstr(reference);
            unsafe { f(self.vtable.user_data, r.as_ptr()) };
        }
    }
}

impl CloseHostCallbacks for CPlatformAdapter {
    fn prompt_window_close(&self, request_id: &str, window_id: &str, scope: CloseScope) {
        if let Some(f) = self.vtable.prompt_window_close {
            let r = cstr(request_id);
            let w = cstr(window_id);
            let code = match scope {
                CloseScope::Window => 0,
                CloseScope::Process => 1,
                CloseScope::SecondaryWindow => 2,
            };
            unsafe { f(self.vtable.user_data, r.as_ptr(), w.as_ptr(), code) };
        }
    }

    fn hide_secondary_window(&self, window_id: &str) {
        if let Some(f) = self.vtable.hide_secondary_window {
            let w = cstr(window_id);
            unsafe { f(self.vtable.user_data, w.as_ptr()) };
        }
    }

    fn restore_secondary_windows(&self, window_ids: &[String]) {
        if let Some(f) = self.vtable.restore_secondary_windows {
            let json = cstr(&serde_json::to_string(window_ids).unwrap_or_else(|_| "[]".into()));
            unsafe { f(self.vtable.user_data, json.as_ptr()) };
        }
    }

    fn complete_termination(&self, close_window_ids: &[String]) {
        if let Some(f) = self.vtable.complete_termination {
            let json =
                cstr(&serde_json::to_string(close_window_ids).unwrap_or_else(|_| "[]".into()));
            unsafe { f(self.vtable.user_data, json.as_ptr()) };
        }
    }
}

static GLOBAL_OPS: OnceLock<Arc<OpTable>> = OnceLock::new();

fn global_ops() -> Arc<OpTable> {
    Arc::clone(GLOBAL_OPS.get_or_init(|| Arc::new(OpTable::default())))
}

unsafe fn read_cstr(ptr: *const c_char) -> String {
    if ptr.is_null() {
        return String::new();
    }
    unsafe { CStr::from_ptr(ptr) }
        .to_str()
        .unwrap_or_default()
        .to_owned()
}

/// # Safety
///
/// `vtable`, when non-null, must point to a valid `KeevaPlatformVTable` whose
/// function pointers and `user_data` remain valid for the process lifetime.
/// `support_dir` and `locale`, when non-null, must be valid NUL-terminated UTF-8 strings.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn keeva_host_init(
    vtable: *const KeevaPlatformVTable,
    support_dir: *const c_char,
    locale: *const c_char,
) -> bool {
    if vtable.is_null() {
        return false;
    }
    let table = unsafe { *vtable };
    if table.abi_version != KEEVA_HOST_ABI_VERSION {
        return false;
    }
    let support = unsafe { read_cstr(support_dir) };
    let loc = unsafe { read_cstr(locale) };
    let ops = global_ops();
    let adapter = Arc::new(CPlatformAdapter::new(table, ops));
    let _ = HostRuntime::init(adapter.clone(), adapter, support, loc);
    true
}

#[unsafe(no_mangle)]
pub extern "C" fn keeva_host_shutdown() {
    global_ops().cancel_all();
    if let Some(rt) = HostRuntime::global() {
        rt.shutdown();
    }
}

/// # Safety
///
/// `locale`, when non-null, must be a valid NUL-terminated UTF-8 string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn keeva_host_set_locale(locale: *const c_char) {
    let loc = unsafe { read_cstr(locale) };
    if let Some(rt) = HostRuntime::global() {
        rt.set_locale(loc);
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn keeva_host_report_system_event(event_code: u32) {
    let event = match event_code {
        0 => SystemEvent::ScreenLocked,
        1 => SystemEvent::WillSleep,
        2 => SystemEvent::DidWake,
        3 => SystemEvent::AppActivated,
        4 => SystemEvent::AppDeactivated,
        _ => return,
    };
    if let Some(rt) = HostRuntime::global() {
        rt.report_system_event(event);
    }
}

/// # Safety
///
/// `reference`, when non-null, must be a valid NUL-terminated UTF-8 string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn keeva_host_execute_status_action(reference: *const c_char) {
    let r = unsafe { read_cstr(reference) };
    if let Some(rt) = HostRuntime::global() {
        rt.execute_status_action(&r);
    }
}

/// # Safety
///
/// `handle`, when non-null, must be a valid NUL-terminated UTF-8 string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn keeva_host_file_dropped(handle: *const c_char) {
    let h = unsafe { read_cstr(handle) };
    if let Some(rt) = HostRuntime::global() {
        rt.file_dropped(h);
    }
}

/// # Safety
///
/// `window_id`, when non-null, must be a valid NUL-terminated UTF-8 string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn keeva_host_set_ui_attached(window_id: *const c_char, attached: bool) {
    let w = unsafe { read_cstr(window_id) };
    if !attached && let Some(rt) = HostRuntime::global() {
        rt.detach_ui(&w);
    }
}

/// # Safety
///
/// `secondary_ids_json`, when non-null, must be a valid NUL-terminated UTF-8 JSON array string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn keeva_host_begin_close_coordination(
    kind: u32,
    secondary_ids_json: *const c_char,
) {
    let kind = match kind {
        0 => CloseCoordinationKind::Window,
        1 => CloseCoordinationKind::Termination,
        _ => return,
    };
    let json = unsafe { read_cstr(secondary_ids_json) };
    let ids: Vec<String> = serde_json::from_str(&json).unwrap_or_default();
    if let Some(rt) = HostRuntime::global() {
        rt.begin_close_coordination(kind, ids);
    }
}

/// # Safety
///
/// `request_id`, when non-null, must be a valid NUL-terminated UTF-8 string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn keeva_host_report_window_close_result(
    request_id: *const c_char,
    approved: bool,
) {
    let req = unsafe { read_cstr(request_id) };
    if let Some(rt) = HostRuntime::global() {
        rt.report_window_close_result(&req, approved);
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn keeva_host_wake_now() {
    if let Some(rt) = HostRuntime::global() {
        rt.wake_now();
    }
}

/// # Safety
///
/// When `payload_len > 0`, `payload` must be valid for reads of `payload_len` bytes.
/// `sys_domain`, when non-null, must be a valid NUL-terminated UTF-8 string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn keeva_host_complete_op(
    op_id: u64,
    status: u32,
    payload: *const u8,
    payload_len: usize,
    sys_domain: *const c_char,
    sys_code: i32,
) {
    let bytes = if payload.is_null() || payload_len == 0 {
        Zeroizing::new(Vec::new())
    } else {
        let slice = unsafe { std::slice::from_raw_parts(payload, payload_len) };
        Zeroizing::new(slice.to_vec())
    };
    let system_error = if sys_domain.is_null() {
        None
    } else {
        let dom = unsafe { read_cstr(sys_domain) };
        SystemErrorDetail::from_whitelisted(&dom, sys_code)
    };
    global_ops().complete(
        op_id,
        OpCompletion {
            status,
            payload: bytes,
            system_error,
        },
    );
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::thread;

    #[test]
    fn c_platform_adapter_completes_async_ops_propagates_errors_and_cancels_on_shutdown() {
        let ops = Arc::new(OpTable::default());
        let ops_c = Arc::clone(&ops);
        let ops_ptr = Box::into_raw(Box::new(ops_c)).cast::<c_void>();

        unsafe extern "C" fn mock_read(
            user_data: *mut c_void,
            op_id: u64,
            _ref_ptr: *const c_char,
            _max_bytes: u64,
        ) {
            let ops = unsafe { &*user_data.cast::<Arc<OpTable>>() }.clone();
            thread::spawn(move || {
                let meta = br#"{"identity":{"scope":"s","value":"v"},"writable":true}"#;
                let mut payload = Vec::new();
                payload.extend_from_slice(&(meta.len() as u32).to_le_bytes());
                payload.extend_from_slice(meta);
                payload.extend_from_slice(b"hello");
                ops.complete(
                    op_id,
                    OpCompletion {
                        status: OP_OK,
                        payload: Zeroizing::new(payload),
                        system_error: None,
                    },
                );
            });
        }

        unsafe extern "C" fn mock_keychain_get(
            user_data: *mut c_void,
            op_id: u64,
            _acc: *const c_char,
            _interactive: bool,
            _prompt: *const c_char,
        ) {
            let ops = unsafe { &*user_data.cast::<Arc<OpTable>>() }.clone();
            ops.complete(
                op_id,
                OpCompletion {
                    status: OP_ERR_NOT_FOUND,
                    payload: Zeroizing::new(Vec::new()),
                    system_error: SystemErrorDetail::from_whitelisted("OsStatus", -25300),
                },
            );
        }

        let vtable = KeevaPlatformVTable {
            abi_version: KEEVA_HOST_ABI_VERSION,
            user_data: ops_ptr,
            pick_open_file: None,
            pick_save_file: None,
            application_support_directory: None,
            create_reference: None,
            read_file: Some(mock_read),
            atomic_replace: None,
            write_new_file: None,
            keychain_put: None,
            keychain_get: Some(mock_keychain_get),
            keychain_delete: None,
            keychain_list: None,
            biometric_capability: None,
            clipboard_write: None,
            clipboard_clear_if_token: None,
            clipboard_read_image: None,
            capture_screen_image: None,
            pick_photo_image: None,
            capture_camera_image: None,
            open_url: None,
            open_web_auth: None,
            release_reference: None,
            discard_handle: None,
            discard_save_grant: None,
            reveal_in_file_manager: None,
            set_status_item: None,
            activate_window: None,
            hide_window: None,
            open_settings_window: None,
            close_secondary_windows: None,
            request_application_termination: None,
            prompt_window_close: None,
            hide_secondary_window: None,
            restore_secondary_windows: None,
            complete_termination: None,
        };
        let adapter = CPlatformAdapter::new(vtable, Arc::clone(&ops));
        let read = adapter.read_file("ref-1", 1024).unwrap();
        assert_eq!(read.bytes.as_slice(), b"hello");
        assert_eq!(read.writable, Some(true));

        let err = adapter.keychain_get("acc", false, None).unwrap_err();
        assert_eq!(err.error, KeychainError::NotFound);
        assert_eq!(
            err.system_error,
            SystemErrorDetail::from_whitelisted("os_status", -25300)
        );

        let (pending_id, rx) = ops.allocate();
        ops.cancel_all();
        let cancelled = rx.recv().unwrap();
        assert_eq!(cancelled.status, OP_ERR_CANCELLED);
        let _ = pending_id;

        unsafe { drop(Box::from_raw(ops_ptr.cast::<Arc<OpTable>>())) };
    }
}
