//! Android 宿主在网络启动前初始化系统证书验证器。

use std::sync::{
    OnceLock,
    atomic::{AtomicBool, Ordering},
};

use jni::EnvUnowned;
use jni::errors::ThrowRuntimeExAndDefault;
use jni::objects::JObject;

static TLS_VERIFIER_READY: AtomicBool = AtomicBool::new(false);
static JAVA_VM: OnceLock<jni::JavaVM> = OnceLock::new();

pub(crate) fn java_vm() -> Option<&'static jni::JavaVM> {
    JAVA_VM.get()
}

pub(crate) fn is_ready() -> bool {
    TLS_VERIFIER_READY.load(Ordering::Acquire)
}

pub(crate) fn init_android_tls<'caller>(
    env: &mut jni::Env<'caller>,
    context: JObject<'caller>,
) -> jni::errors::Result<()> {
    let _ = JAVA_VM.set(env.get_java_vm()?);
    if TLS_VERIFIER_READY.load(Ordering::Acquire) {
        return Ok(());
    }
    rustls_platform_verifier::android::init_with_env(env, context)?;
    TLS_VERIFIER_READY.store(true, Ordering::Release);
    Ok(())
}

// SAFETY: 此符号对应 MainActivity 的实例方法 nativeInitTlsVerifier(Context)。
// JVM 提供当前线程的环境、实例及 applicationContext。
#[unsafe(no_mangle)]
#[allow(non_snake_case)]
pub extern "system" fn Java_tech_taicheng_keelune_MainActivity_nativeInitTlsVerifier<'caller>(
    mut unowned_env: EnvUnowned<'caller>,
    _this: JObject<'caller>,
    context: JObject<'caller>,
) {
    unowned_env
        .with_env(|env| init_android_tls(env, context))
        .resolve::<ThrowRuntimeExAndDefault>();
}
