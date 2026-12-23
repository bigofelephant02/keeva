//! Android JNI platform adapter backing `HostRuntime`.
//! Reuses `crate::android_tls` `JavaVM` cache and non-blocking `op_id` completion.

use std::collections::HashMap;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex, OnceLock, mpsc};

use jni::EnvUnowned;
use jni::errors::ThrowRuntimeExAndDefault;
use jni::objects::{JByteArray, JClass, JObject, JString, JValue};
use jni::refs::Global;
use jni::sys::{jboolean, jint, jlong};
use keeva_core::SystemEvent;
use keeva_platform::{
    BiometricMethod, ClipboardClearResult, CreatedFile, FileError, FileIdentity, FileRead,
    FileSelection, ImageReadError, KeychainError, KeychainPolicy, KeychainPromptKind, Platform,
    PlatformFailure, PlatformResult, SaveGrant, StatusItem, SystemErrorDetail, WebAuthError,
};
use zeroize::Zeroizing;

use crate::android_tls::java_vm;
use crate::runtime::close_driver::NoopCloseHostCallbacks;
use crate::runtime::{HostRuntime, labels};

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
const OP_ERR_EMPTY: u32 = 13;

struct OpCompletion {
    status: u32,
    payload: Zeroizing<Vec<u8>>,
    system_error: Option<SystemErrorDetail>,
}

#[derive(Default)]
struct OpTable {
    next_id: AtomicU64,
    pending: Mutex<HashMap<u64, mpsc::SyncSender<OpCompletion>>>,
}

impl OpTable {
    fn allocate(&self) -> (u64, mpsc::Receiver<OpCompletion>) {
        let id = self.next_id.fetch_add(1, Ordering::Relaxed) + 1;
        let (tx, rx) = mpsc::sync_channel(1);
        self.pending
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .insert(id, tx);
        (id, rx)
    }

    fn complete(&self, op_id: u64, completion: OpCompletion) {
        if let Some(tx) = self
            .pending
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .remove(&op_id)
        {
            let _ = tx.send(completion);
        }
    }

    fn cancel_all(&self) {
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

static GLOBAL_OPS: OnceLock<Arc<OpTable>> = OnceLock::new();

fn global_ops() -> Arc<OpTable> {
    Arc::clone(GLOBAL_OPS.get_or_init(|| Arc::new(OpTable::default())))
}

struct JniPlatformAdapter {
    host: Global<JObject<'static>>,
    ops: Arc<OpTable>,
}

impl JniPlatformAdapter {
    fn wait_op(&self, rx: mpsc::Receiver<OpCompletion>) -> OpCompletion {
        rx.recv().unwrap_or(OpCompletion {
            status: OP_ERR_CANCELLED,
            payload: Zeroizing::new(Vec::new()),
            system_error: None,
        })
    }

    fn call_op_json(&self, method: &str, arg: &str) -> OpCompletion {
        let Some(vm) = java_vm() else {
            return OpCompletion {
                status: OP_ERR_UNAVAILABLE,
                payload: Zeroizing::new(Vec::new()),
                system_error: None,
            };
        };
        let (op_id, rx) = self.ops.allocate();
        let dispatch = vm.attach_current_thread(|env| -> jni::errors::Result<()> {
            let jmethod = env.new_string(method)?;
            let jarg = env.new_string(arg)?;
            let _ = env.call_method(
                self.host.as_obj(),
                jni::jni_str!("dispatchOp"),
                jni::jni_sig!("(JLjava/lang/String;Ljava/lang/String;[B)V"),
                &[
                    JValue::Long(op_id as jlong),
                    JValue::Object(&jmethod),
                    JValue::Object(&jarg),
                    JValue::Object(&JObject::null()),
                ],
            );
            Ok(())
        });
        if dispatch.is_err() {
            let _ = self
                .ops
                .pending
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .remove(&op_id);
            return OpCompletion {
                status: OP_ERR_UNAVAILABLE,
                payload: Zeroizing::new(Vec::new()),
                system_error: None,
            };
        }
        self.wait_op(rx)
    }

    fn call_op_bytes(&self, method: &str, arg: &str, bytes: &[u8]) -> OpCompletion {
        let Some(vm) = java_vm() else {
            return OpCompletion {
                status: OP_ERR_UNAVAILABLE,
                payload: Zeroizing::new(Vec::new()),
                system_error: None,
            };
        };
        let (op_id, rx) = self.ops.allocate();
        let dispatch = vm.attach_current_thread(|env| -> jni::errors::Result<()> {
            let jmethod = env.new_string(method)?;
            let jarg = env.new_string(arg)?;
            let jbytes = env.byte_array_from_slice(bytes)?;
            let _ = env.call_method(
                self.host.as_obj(),
                jni::jni_str!("dispatchOp"),
                jni::jni_sig!("(JLjava/lang/String;Ljava/lang/String;[B)V"),
                &[
                    JValue::Long(op_id as jlong),
                    JValue::Object(&jmethod),
                    JValue::Object(&jarg),
                    JValue::Object(&jbytes),
                ],
            );
            Ok(())
        });
        if dispatch.is_err() {
            let _ = self
                .ops
                .pending
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .remove(&op_id);
            return OpCompletion {
                status: OP_ERR_UNAVAILABLE,
                payload: Zeroizing::new(Vec::new()),
                system_error: None,
            };
        }
        self.wait_op(rx)
    }

    fn call_immediate(&self, method: &str, arg: &str) {
        let Some(vm) = java_vm() else {
            return;
        };
        let _ = vm.attach_current_thread(|env| -> jni::errors::Result<()> {
            let jmethod = env.new_string(method)?;
            let jarg = env.new_string(arg)?;
            let _ = env.call_method(
                self.host.as_obj(),
                jni::jni_str!("dispatchImmediate"),
                jni::jni_sig!("(Ljava/lang/String;Ljava/lang/String;)V"),
                &[JValue::Object(&jmethod), JValue::Object(&jarg)],
            );
            Ok(())
        });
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

    fn current_locale() -> String {
        HostRuntime::global()
            .map(|rt| rt.locale())
            .unwrap_or_else(|| "zh-CN".to_owned())
    }
}

impl Platform for JniPlatformAdapter {
    fn pick_open_file(
        &self,
        extensions: &[String],
    ) -> PlatformResult<Option<FileSelection>, FileError> {
        let arg = serde_json::json!({ "extensions": extensions }).to_string();
        let comp = self.call_op_json("pickOpenFile", &arg);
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
        let arg = serde_json::json!({
            "suggestedName": suggested_name,
            "extensions": extensions,
        })
        .to_string();
        let comp = self.call_op_json("pickSaveFile", &arg);
        if comp.status != OP_OK {
            return Err(Self::map_file_err(comp.status, comp.system_error));
        }
        if comp.payload.is_empty() {
            return Ok(None);
        }
        #[derive(serde::Deserialize)]
        struct Wire {
            token: String,
            display_name: Option<String>,
            directory: Option<String>,
            destination_identity: Option<FileIdentity>,
        }
        serde_json::from_slice::<Wire>(&comp.payload)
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
        let comp = self.call_op_json("applicationSupportDirectory", "{}");
        if comp.status != OP_OK {
            return Err(Self::map_file_err(comp.status, comp.system_error));
        }
        String::from_utf8(comp.payload.to_vec())
            .map_err(|_| PlatformFailure::new(FileError::Unexpected))
    }

    fn create_reference(&self, _handle: &str) -> PlatformResult<FileSelection, FileError> {
        Err(PlatformFailure::new(FileError::Unsupported))
    }

    fn release_reference(&self, reference: &str) {
        self.call_immediate("releaseReference", reference);
    }

    fn discard_handle(&self, _handle: &str) {}

    fn read_file(&self, reference: &str, max_bytes: u64) -> PlatformResult<FileRead, FileError> {
        let arg = serde_json::json!({
            "reference": reference,
            "maxBytes": max_bytes,
        })
        .to_string();
        let comp = self.call_op_json("readFile", &arg);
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
        #[derive(serde::Deserialize)]
        struct Meta {
            identity: Option<FileIdentity>,
            writable: Option<bool>,
        }
        let meta: Meta = serde_json::from_slice(&comp.payload[4..4 + meta_len])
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
        let arg = serde_json::json!({ "reference": reference }).to_string();
        let comp = self.call_op_bytes("atomicReplace", &arg, bytes);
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
        let arg = serde_json::json!({ "grant": grant }).to_string();
        let comp = self.call_op_bytes("writeNewFile", &arg, bytes);
        if comp.status != OP_OK {
            return Err(Self::map_file_err(comp.status, comp.system_error));
        }
        #[derive(serde::Deserialize)]
        struct Wire {
            reference: String,
            display_name: Option<String>,
            directory: Option<String>,
            identity: Option<FileIdentity>,
        }
        serde_json::from_slice::<Wire>(&comp.payload)
            .map(|w| CreatedFile {
                reference: w.reference,
                display_name: w.display_name,
                directory: w.directory,
                identity: w.identity,
            })
            .map_err(|_| PlatformFailure::new(FileError::Unexpected))
    }

    fn discard_save_grant(&self, grant: &str) {
        self.call_immediate("discardSaveGrant", grant);
    }

    fn keychain_put(
        &self,
        account: &str,
        bytes: &[u8],
        policy: KeychainPolicy,
        prompt: Option<KeychainPromptKind>,
    ) -> PlatformResult<(), KeychainError> {
        let prompt_str = prompt
            .map(|p| labels::biometric_prompt_text(p, &Self::current_locale()))
            .unwrap_or("");
        let arg = serde_json::json!({
            "account": account,
            "policy": policy.as_str(),
            "prompt": prompt_str,
        })
        .to_string();
        let comp = self.call_op_bytes("keychainPut", &arg, bytes);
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
        let prompt_str = prompt
            .map(|p| labels::biometric_prompt_text(p, &Self::current_locale()))
            .unwrap_or("");
        let arg = serde_json::json!({
            "account": account,
            "interactive": interactive,
            "prompt": prompt_str,
        })
        .to_string();
        let comp = self.call_op_json("keychainGet", &arg);
        if comp.status != OP_OK {
            return Err(Self::map_keychain_err(comp.status, comp.system_error));
        }
        Ok(comp.payload)
    }

    fn keychain_delete(&self, account: &str) -> PlatformResult<(), KeychainError> {
        let arg = serde_json::json!({ "account": account }).to_string();
        let comp = self.call_op_json("keychainDelete", &arg);
        if comp.status != OP_OK {
            return Err(Self::map_keychain_err(comp.status, comp.system_error));
        }
        Ok(())
    }

    fn keychain_list(&self) -> PlatformResult<Vec<String>, KeychainError> {
        let comp = self.call_op_json("keychainList", "{}");
        if comp.status != OP_OK {
            return Err(Self::map_keychain_err(comp.status, comp.system_error));
        }
        serde_json::from_slice(&comp.payload)
            .map_err(|_| PlatformFailure::new(KeychainError::Failed))
    }

    fn biometric_capability(&self) -> Option<BiometricMethod> {
        let comp = self.call_op_json("biometricCapability", "{}");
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
        let arg = serde_json::json!({ "text": text, "concealed": concealed }).to_string();
        let comp = self.call_op_json("clipboardWrite", &arg);
        if comp.status != OP_OK || comp.payload.is_empty() {
            return None;
        }
        String::from_utf8(comp.payload.to_vec()).ok()
    }

    fn clipboard_clear_if_token(
        &self,
        clipboard_token: &str,
    ) -> (ClipboardClearResult, Option<SystemErrorDetail>) {
        let arg = serde_json::json!({ "token": clipboard_token }).to_string();
        let comp = self.call_op_json("clipboardClearIfToken", &arg);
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
        let arg =
            serde_json::json!({ "maxEdgePx": max_edge_px, "maxBytes": max_bytes }).to_string();
        let comp = self.call_op_json("clipboardReadImage", &arg);
        if comp.status != OP_OK {
            return Err(Self::map_image_err(comp.status, comp.system_error));
        }
        Ok(comp.payload)
    }

    fn capture_screen_image(
        &self,
        _: Option<u32>,
        _: bool,
        _: u32,
        _: u64,
    ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError> {
        Err(PlatformFailure::new(ImageReadError::Unsupported))
    }

    fn pick_photo_image(
        &self,
        max_edge_px: u32,
        max_bytes: u64,
    ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError> {
        let arg =
            serde_json::json!({ "maxEdgePx": max_edge_px, "maxBytes": max_bytes }).to_string();
        let comp = self.call_op_json("pickPhotoImage", &arg);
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
        let arg =
            serde_json::json!({ "maxEdgePx": max_edge_px, "maxBytes": max_bytes }).to_string();
        let comp = self.call_op_json("captureCameraImage", &arg);
        if comp.status != OP_OK {
            return Err(Self::map_image_err(comp.status, comp.system_error));
        }
        Ok(comp.payload)
    }

    fn set_status_item(&self, _: Option<&StatusItem>) {}
    fn activate_window(&self) {}
    fn hide_window(&self) {}
    fn open_settings_window(&self, _: Option<&str>) {}
    fn close_secondary_windows(&self) {}
    fn request_application_termination(&self) {}

    fn open_url(&self, url: &str) -> bool {
        let comp = self.call_op_json("openURL", url);
        comp.status == OP_OK && comp.payload.first() == Some(&1)
    }

    fn open_web_auth(
        &self,
        auth_url: &str,
        callback_scheme: &str,
    ) -> PlatformResult<Zeroizing<String>, WebAuthError> {
        let arg = serde_json::json!({
            "authUrl": auth_url,
            "callbackScheme": callback_scheme,
        })
        .to_string();
        let comp = self.call_op_json("openWebAuth", &arg);
        if comp.status != OP_OK {
            let err = match comp.status {
                OP_ERR_CANCELLED => WebAuthError::Cancelled,
                OP_ERR_UNSUPPORTED => WebAuthError::Unsupported,
                _ => WebAuthError::Failed,
            };
            return Err(PlatformFailure::with_system_error(err, comp.system_error));
        }
        let url = String::from_utf8(comp.payload.to_vec())
            .map_err(|_| PlatformFailure::new(WebAuthError::Failed))?;
        Ok(Zeroizing::new(url))
    }

    fn reveal_in_file_manager(&self, _: &str) {}
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_tech_taicheng_keeva_AndroidPlatformHost_nativeInitRuntime<'caller>(
    mut env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
    platform_host: JObject<'caller>,
    support_dir: JString<'caller>,
    locale: JString<'caller>,
) -> jboolean {
    let outcome = env.with_env(|env| -> jni::errors::Result<bool> {
        let global = env.new_global_ref(platform_host)?;
        let dir = support_dir.try_to_string(env)?;
        let loc = locale.try_to_string(env)?;
        let adapter = Arc::new(JniPlatformAdapter {
            host: global,
            ops: global_ops(),
        });
        let _ = HostRuntime::init(adapter, Arc::new(NoopCloseHostCallbacks), dir, loc);
        Ok(true)
    });
    outcome.resolve::<ThrowRuntimeExAndDefault>()
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_tech_taicheng_keeva_AndroidPlatformHost_nativeShutdown<'caller>(
    _env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
) {
    global_ops().cancel_all();
    if let Some(rt) = HostRuntime::global() {
        rt.shutdown();
    }
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_tech_taicheng_keeva_AndroidPlatformHost_nativeSetLocale<'caller>(
    mut env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
    locale: JString<'caller>,
) {
    let _ = env.with_env(|env| -> jni::errors::Result<()> {
        let loc = locale.try_to_string(env)?;
        if let Some(rt) = HostRuntime::global() {
            rt.set_locale(loc);
        }
        Ok(())
    });
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_tech_taicheng_keeva_AndroidPlatformHost_nativeReportSystemEvent<
    'caller,
>(
    _env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
    event_code: jint,
) {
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

#[unsafe(no_mangle)]
pub extern "system" fn Java_tech_taicheng_keeva_AndroidPlatformHost_nativeWakeNow<'caller>(
    _env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
) {
    if let Some(rt) = HostRuntime::global() {
        rt.wake_now();
    }
}

#[unsafe(no_mangle)]
pub extern "system" fn Java_tech_taicheng_keeva_AndroidPlatformHost_nativeCompleteOp<'caller>(
    mut env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
    op_id: jlong,
    status: jint,
    payload: JByteArray<'caller>,
    sys_domain: JString<'caller>,
    sys_code: jint,
) {
    let _ = env.with_env(|env| -> jni::errors::Result<()> {
        let bytes = if payload.is_null() {
            Vec::new()
        } else {
            env.convert_byte_array(&payload)?
        };
        let system_error = if sys_domain.is_null() {
            None
        } else {
            let dom = sys_domain.try_to_string(env)?;
            SystemErrorDetail::from_whitelisted(&dom, sys_code)
        };
        global_ops().complete(
            op_id as u64,
            OpCompletion {
                status: status as u32,
                payload: Zeroizing::new(bytes),
                system_error,
            },
        );
        Ok(())
    });
}
