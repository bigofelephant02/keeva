//! Android system autofill (`AutofillService` + `CredentialProviderService`) JNI entrypoints.
//! All matching, token lifetime, and release confirmation decisions stay in `keelune_core`.

use jni::EnvUnowned;
use jni::errors::ThrowRuntimeExAndDefault;
use jni::objects::{JByteArray, JClass, JObject, JString};
use jni::refs::Reference as _;
use jni::sys::{jboolean, jint, jlong};
use zeroize::Zeroizing;

use crate::android_autofill_codec::{
    classify_assist_json, privileged_browser_allowlist_json, probe_luma_qr_presence_i32,
    system_autofill_clear_internal, system_autofill_confirm_json, system_autofill_query_json,
    system_autofill_release_json,
};
use crate::android_tls::init_android_tls;

fn clamp_now_ms(now_ms: jlong) -> u64 {
    if now_ms <= 0 { 0 } else { now_ms as u64 }
}

// SAFETY: Corresponds to `SystemAutofillNative.nativeInitTlsVerifier(Context)`.
#[unsafe(no_mangle)]
#[allow(non_snake_case)]
pub extern "system" fn Java_tech_taicheng_keelune_SystemAutofillNative_nativeInitTlsVerifier<
    'caller,
>(
    mut unowned_env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
    context: JObject<'caller>,
) {
    unowned_env
        .with_env(|env| init_android_tls(env, context))
        .resolve::<ThrowRuntimeExAndDefault>();
}

// SAFETY: Corresponds to `SystemAutofillNative.nativePrivilegedBrowserAllowlist()`.
#[unsafe(no_mangle)]
#[allow(non_snake_case)]
pub extern "system" fn Java_tech_taicheng_keelune_SystemAutofillNative_nativePrivilegedBrowserAllowlist<
    'caller,
>(
    mut unowned_env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
) -> JString<'caller> {
    unowned_env
        .with_env(|env| JString::from_str(env, privileged_browser_allowlist_json()))
        .resolve::<ThrowRuntimeExAndDefault>()
}

// SAFETY: Corresponds to `SystemAutofillNative.nativeClassifyAssist(String)`.
#[unsafe(no_mangle)]
#[allow(non_snake_case)]
pub extern "system" fn Java_tech_taicheng_keelune_SystemAutofillNative_nativeClassifyAssist<
    'caller,
>(
    mut unowned_env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
    query_json: JString<'caller>,
) -> JString<'caller> {
    unowned_env
        .with_env(|env| -> jni::errors::Result<JString<'caller>> {
            let input = query_json.try_to_string(env)?;
            let reply = classify_assist_json(&input);
            JString::from_str(env, reply)
        })
        .resolve::<ThrowRuntimeExAndDefault>()
}

// SAFETY: Corresponds to `SystemAutofillNative.nativeQuery(String, long)`.
#[unsafe(no_mangle)]
#[allow(non_snake_case)]
pub extern "system" fn Java_tech_taicheng_keelune_SystemAutofillNative_nativeQuery<'caller>(
    mut unowned_env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
    query_json: JString<'caller>,
    now_ms: jlong,
) -> JString<'caller> {
    unowned_env
        .with_env(|env| -> jni::errors::Result<JString<'caller>> {
            let input = query_json.try_to_string(env)?;
            let reply = system_autofill_query_json(&input, clamp_now_ms(now_ms));
            JString::from_str(env, reply)
        })
        .resolve::<ThrowRuntimeExAndDefault>()
}

// SAFETY: Corresponds to `SystemAutofillNative.nativeConfirm(String, long)`.
#[unsafe(no_mangle)]
#[allow(non_snake_case)]
pub extern "system" fn Java_tech_taicheng_keelune_SystemAutofillNative_nativeConfirm<'caller>(
    mut unowned_env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
    entry_token: JString<'caller>,
    now_ms: jlong,
) -> JString<'caller> {
    unowned_env
        .with_env(|env| -> jni::errors::Result<JString<'caller>> {
            let token = entry_token.try_to_string(env)?;
            let reply = system_autofill_confirm_json(&token, clamp_now_ms(now_ms));
            let j_reply = JString::from_str(env, reply.as_str())?;
            drop(reply);
            Ok(j_reply)
        })
        .resolve::<ThrowRuntimeExAndDefault>()
}

// SAFETY: Corresponds to `SystemAutofillNative.nativeRelease(String, String, long)`.
#[unsafe(no_mangle)]
#[allow(non_snake_case)]
pub extern "system" fn Java_tech_taicheng_keelune_SystemAutofillNative_nativeRelease<'caller>(
    mut unowned_env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
    entry_token: JString<'caller>,
    confirmation_token: JString<'caller>,
    now_ms: jlong,
) -> JString<'caller> {
    unowned_env
        .with_env(|env| -> jni::errors::Result<JString<'caller>> {
            let token = entry_token.try_to_string(env)?;
            let confirmation = if confirmation_token.is_null() {
                None
            } else {
                Some(Zeroizing::new(confirmation_token.try_to_string(env)?))
            };
            let reply = system_autofill_release_json(
                &token,
                confirmation.as_deref().map(String::as_str),
                clamp_now_ms(now_ms),
            );
            let j_reply = JString::from_str(env, reply.as_str())?;
            drop(reply);
            Ok(j_reply)
        })
        .resolve::<ThrowRuntimeExAndDefault>()
}

// SAFETY: Corresponds to `SystemAutofillNative.nativeClear()`.
#[unsafe(no_mangle)]
#[allow(non_snake_case)]
pub extern "system" fn Java_tech_taicheng_keelune_SystemAutofillNative_nativeClear<'caller>(
    mut unowned_env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
) {
    unowned_env
        .with_env(|_env| -> jni::errors::Result<()> {
            system_autofill_clear_internal();
            Ok(())
        })
        .resolve::<ThrowRuntimeExAndDefault>();
}

// SAFETY: Corresponds to `SystemAutofillNative.nativeProbeLumaQrPresence(byte[], int, int, int)`.
#[unsafe(no_mangle)]
#[allow(non_snake_case)]
pub extern "system" fn Java_tech_taicheng_keelune_SystemAutofillNative_nativeProbeLumaQrPresence<
    'caller,
>(
    mut unowned_env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
    luma: JByteArray<'caller>,
    width: jint,
    height: jint,
    row_stride: jint,
) -> jboolean {
    unowned_env
        .with_env(|env| -> jni::errors::Result<jboolean> {
            if luma.is_null() {
                return Ok(false);
            }
            let bytes = env.convert_byte_array(&luma)?;
            Ok(probe_luma_qr_presence_i32(
                &bytes, width, height, row_stride,
            ))
        })
        .resolve::<ThrowRuntimeExAndDefault>()
}
