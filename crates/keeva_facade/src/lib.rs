//! 对 UI 开放的唯一接口层（facade）。
//! 只暴露自定义的视图类型与命令；keepass-rs、存储与加密细节不出现在签名中。

#[cfg(any(target_os = "android", test))]
mod android_autofill_codec;
#[cfg(target_os = "android")]
mod android_autofill_jni;
#[cfg(any(target_os = "android", test))]
mod android_autofill_json;
#[cfg(any(target_os = "android", test))]
mod android_passkey_codec;
#[cfg(target_os = "android")]
mod android_passkey_jni;
#[cfg(target_os = "android")]
mod android_platform_jni;
#[cfg(target_os = "android")]
mod android_tls;
pub mod api;
#[cfg(not(target_os = "android"))]
pub mod c_api;
mod frb_generated;
mod http;
mod local_ipc;
mod proxy;
mod runtime;
