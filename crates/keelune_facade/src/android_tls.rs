//! Android 宿主在网络启动前初始化系统证书验证器。

use std::sync::atomic::{AtomicBool, Ordering};

use jni::EnvUnowned;
use jni::errors::ThrowRuntimeExAndDefault;
use jni::objects::JObject;

static TLS_VERIFIER_READY: AtomicBool = AtomicBool::new(false);

pub(crate) fn is_ready() -> bool {
    TLS_VERIFIER_READY.load(Ordering::Acquire)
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
        .with_env(|env| -> jni::errors::Result<()> {
            rustls_platform_verifier::android::init_with_env(env, context)?;
            TLS_VERIFIER_READY.store(true, Ordering::Release);
            Ok(())
        })
        .resolve::<ThrowRuntimeExAndDefault>();
}
