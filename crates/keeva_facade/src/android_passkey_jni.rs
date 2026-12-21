//! Android Credential Provider passkey JNI entrypoints.
//! All origin validation, matching, signing, and persistence rules stay in `keeva_core`.

use jni::EnvUnowned;
use jni::errors::ThrowRuntimeExAndDefault;
use jni::objects::{JClass, JString};
use jni::refs::Reference as _;
use jni::sys::jlong;
use keeva_core::Zeroizing;

use crate::android_passkey_codec::{
    passkey_begin_create_status_json, passkey_clear_internal, passkey_confirm_assert_json,
    passkey_query_assert_json, passkey_sign_assert_json, passkey_take_create_response_json,
};

fn clamp_now_ms(now_ms: jlong) -> u64 {
    if now_ms <= 0 { 0 } else { now_ms as u64 }
}

// SAFETY: Corresponds to `SystemAutofillNative.nativePasskeyQueryAssert(String, long)`.
#[unsafe(no_mangle)]
#[allow(non_snake_case)]
pub extern "system" fn Java_tech_taicheng_keeva_SystemAutofillNative_nativePasskeyQueryAssert<
    'caller,
>(
    mut unowned_env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
    request_json: JString<'caller>,
    now_ms: jlong,
) -> JString<'caller> {
    unowned_env
        .with_env(|env| -> jni::errors::Result<JString<'caller>> {
            let input = request_json.try_to_string(env)?;
            let reply = passkey_query_assert_json(&input, clamp_now_ms(now_ms));
            JString::from_str(env, reply)
        })
        .resolve::<ThrowRuntimeExAndDefault>()
}

// SAFETY: Corresponds to `SystemAutofillNative.nativePasskeyConfirmAssert(String, long)`.
#[unsafe(no_mangle)]
#[allow(non_snake_case)]
pub extern "system" fn Java_tech_taicheng_keeva_SystemAutofillNative_nativePasskeyConfirmAssert<
    'caller,
>(
    mut unowned_env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
    token: JString<'caller>,
    now_ms: jlong,
) -> JString<'caller> {
    unowned_env
        .with_env(|env| -> jni::errors::Result<JString<'caller>> {
            let tok = token.try_to_string(env)?;
            let reply = passkey_confirm_assert_json(&tok, clamp_now_ms(now_ms));
            let j_reply = JString::from_str(env, reply.as_str())?;
            drop(reply);
            Ok(j_reply)
        })
        .resolve::<ThrowRuntimeExAndDefault>()
}

// SAFETY: Corresponds to `SystemAutofillNative.nativePasskeySignAssert(String, String, long)`.
#[unsafe(no_mangle)]
#[allow(non_snake_case)]
pub extern "system" fn Java_tech_taicheng_keeva_SystemAutofillNative_nativePasskeySignAssert<
    'caller,
>(
    mut unowned_env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
    token: JString<'caller>,
    confirmation_token: JString<'caller>,
    now_ms: jlong,
) -> JString<'caller> {
    unowned_env
        .with_env(|env| -> jni::errors::Result<JString<'caller>> {
            let tok = token.try_to_string(env)?;
            let confirmation = if confirmation_token.is_null() {
                None
            } else {
                Some(Zeroizing::new(confirmation_token.try_to_string(env)?))
            };
            let reply = passkey_sign_assert_json(
                &tok,
                confirmation.as_deref().map(String::as_str),
                clamp_now_ms(now_ms),
            );
            let j_reply = JString::from_str(env, reply.as_str())?;
            drop(reply);
            Ok(j_reply)
        })
        .resolve::<ThrowRuntimeExAndDefault>()
}

// SAFETY: Corresponds to `SystemAutofillNative.nativePasskeyBeginCreateStatus(String, long)`.
#[unsafe(no_mangle)]
#[allow(non_snake_case)]
pub extern "system" fn Java_tech_taicheng_keeva_SystemAutofillNative_nativePasskeyBeginCreateStatus<
    'caller,
>(
    mut unowned_env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
    request_json: JString<'caller>,
    now_ms: jlong,
) -> JString<'caller> {
    unowned_env
        .with_env(|env| -> jni::errors::Result<JString<'caller>> {
            let input = request_json.try_to_string(env)?;
            let reply = passkey_begin_create_status_json(&input, clamp_now_ms(now_ms));
            JString::from_str(env, reply)
        })
        .resolve::<ThrowRuntimeExAndDefault>()
}

// SAFETY: Corresponds to `SystemAutofillNative.nativePasskeyTakeCreateResponse(String, long)`.
#[unsafe(no_mangle)]
#[allow(non_snake_case)]
pub extern "system" fn Java_tech_taicheng_keeva_SystemAutofillNative_nativePasskeyTakeCreateResponse<
    'caller,
>(
    mut unowned_env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
    session_id: JString<'caller>,
    now_ms: jlong,
) -> JString<'caller> {
    unowned_env
        .with_env(|env| -> jni::errors::Result<JString<'caller>> {
            let sid = session_id.try_to_string(env)?;
            let reply = passkey_take_create_response_json(&sid, clamp_now_ms(now_ms));
            let j_reply = JString::from_str(env, reply.as_str())?;
            drop(reply);
            Ok(j_reply)
        })
        .resolve::<ThrowRuntimeExAndDefault>()
}

// SAFETY: Corresponds to `SystemAutofillNative.nativePasskeyClear()`.
#[unsafe(no_mangle)]
#[allow(non_snake_case)]
pub extern "system" fn Java_tech_taicheng_keeva_SystemAutofillNative_nativePasskeyClear<'caller>(
    mut unowned_env: EnvUnowned<'caller>,
    _class: JClass<'caller>,
) {
    unowned_env
        .with_env(|_env| -> jni::errors::Result<()> {
            passkey_clear_internal();
            Ok(())
        })
        .resolve::<ThrowRuntimeExAndDefault>();
}
