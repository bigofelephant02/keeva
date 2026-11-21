#include <jni.h>
#include <dlfcn.h>
#include "keeplune.h"

extern "C" JNIEXPORT jint JNICALL
Java_dev_keeplune_keeplune_SystemLockEvents_retireSessions(JNIEnv*, jobject) {
  // Resolve the same library as FRB. Rust verifies whether any hosts exist.
  void* library = dlopen("libvault_native.so", RTLD_NOW | RTLD_LOCAL);
  if (!library) return KL_STORAGE_UNAVAILABLE;
  const auto retire = reinterpret_cast<decltype(&kl_system_lock_sessions)>(
      dlsym(library, "kl_system_lock_sessions"));
  const uint32_t status = retire ? retire() : static_cast<uint32_t>(KL_STORAGE_UNAVAILABLE);
  dlclose(library);
  return static_cast<jint>(status);
}

// The existing Rust image owns authority and clears URL bytes after this
// synchronous callback. No vault/URL cache or second Rust image is created.
// A negative result identifies missing native wiring, outside the Rust status space.
constexpr jint kWebsiteProviderMissing = -1;
using Revision = uint32_t (*)(uint64_t, KlSessionToken, uint64_t *);
struct Launch {
  JNIEnv *env;
  jobject adapter;
  uint64_t host;
  KlSessionToken session;
  Revision revision;
};
static uint32_t launch(void *raw, const uint8_t *bytes, size_t length, uint64_t revision) {
  auto *c = static_cast<Launch *>(raw);
  if (!bytes || length == 0 || length > KL_FIELD_VALUE_MAX_UTF8_BYTES) return 1;
  uint64_t current = 0;
  const auto status = c->revision(c->host, c->session, &current);
  if (status != 0) return status;
  if (current != revision) return 10;
  JNIEnv *env = c->env;
  jbyteArray buffer = env->NewByteArray(static_cast<jsize>(length));
  if (!buffer) { env->ExceptionClear(); return 9; }
  env->SetByteArrayRegion(buffer, 0, static_cast<jsize>(length), reinterpret_cast<const jbyte *>(bytes));
  jclass strings = env->FindClass("java/lang/String");
  jmethodID constructor = strings ? env->GetMethodID(strings, "<init>", "([BLjava/lang/String;)V") : nullptr;
  jstring encoding = env->NewStringUTF("UTF-8");
  jobject url = constructor && encoding ? env->NewObject(strings, constructor, buffer, encoding) : nullptr;
  jclass adapterClass = env->GetObjectClass(c->adapter);
  jmethodID open = adapterClass ? env->GetMethodID(adapterClass, "openWebsite", "(Ljava/lang/String;)Z") : nullptr;
  bool opened = false;
  if (!env->ExceptionCheck() && url && open) opened = env->CallBooleanMethod(c->adapter, open, url) == JNI_TRUE;
  if (env->ExceptionCheck()) { env->ExceptionClear(); opened = false; }
  // Clear temporary byte storage; Java URL exists only for the OS handoff.
  jbyte *data = env->GetByteArrayElements(buffer, nullptr);
  if (data) { for (size_t i = 0; i < length; ++i) data[i] = 0; env->ReleaseByteArrayElements(buffer, data, 0); }
  if (env->ExceptionCheck()) env->ExceptionClear();
  env->DeleteLocalRef(buffer);
  if (encoding) env->DeleteLocalRef(encoding);
  if (url) env->DeleteLocalRef(url);
  if (strings) env->DeleteLocalRef(strings);
  if (adapterClass) env->DeleteLocalRef(adapterClass);
  return opened ? KL_OK : KL_STORAGE_UNAVAILABLE;
}
extern "C" JNIEXPORT jint JNICALL
Java_dev_keeplune_keeplune_ContentActions_consumeWebsite(JNIEnv *env, jobject adapter,
    jlong host, jlong handle, jlong epoch, jlong ticket) {
  if (host <= 0 || handle <= 0 || epoch <= 0 || ticket <= 0) return 1;
  void *library = dlopen("libvault_native.so", RTLD_NOW | RTLD_NOLOAD);
  if (!library) return kWebsiteProviderMissing;
  using Consume = uint32_t (*)(uint64_t, KlSessionToken, uint64_t, KlWebsiteConsumer, void *);
  auto consume = reinterpret_cast<Consume>(dlsym(library, "kl_website_consume"));
  auto revision = reinterpret_cast<Revision>(dlsym(library, "kl_session_revision"));
  if (!consume || !revision) { dlclose(library); return kWebsiteProviderMissing; }
  KlSessionToken session{static_cast<uint64_t>(handle), static_cast<uint64_t>(epoch)};
  Launch context{env, adapter, static_cast<uint64_t>(host), session, revision};
  const auto status = consume(context.host, session, static_cast<uint64_t>(ticket), launch, &context);
  dlclose(library);
  return static_cast<jint>(status);
}

#include "directory_grant.h"

extern "C" JNIEXPORT jlong JNICALL
Java_dev_keeplune_keeplune_VaultDocuments_registerRecoveryRead(
    JNIEnv* env, jobject, jlong host, jlong source, jstring path, jbyteArray locator) {
  if (host <= 0 || source <= 0 || !path || !locator) return 0;
  const auto size = env->GetArrayLength(locator);
  if (size == 0) return 0;
  void* library = dlopen("libvault_native.so", RTLD_NOW | RTLD_NOLOAD);
  if (!library) return -1;
  auto reg = reinterpret_cast<decltype(&kl_recovery_read_scope_register)>(
      dlsym(library, "kl_recovery_read_scope_register"));
  auto derive_identity = reinterpret_cast<decltype(&kl_document_recovery_identity)>(
      dlsym(library, "kl_document_recovery_identity"));
  if (!reg || !derive_identity ||
      !dlsym(library, "kl_recovery_read_scope_unregister")) {
    dlclose(library);
    return -1;
  }
  auto* bytes = env->GetByteArrayElements(locator, nullptr);
  if (!bytes) { dlclose(library); return 0; }
  uint8_t identity[32]{};
  const auto status = derive_identity(reinterpret_cast<const uint8_t*>(bytes), size, identity);
  env->ReleaseByteArrayElements(locator, bytes, JNI_ABORT);
  if (status != KL_OK) { dlclose(library); return 0; }
  const char* directory = env->GetStringUTFChars(path, nullptr);
  if (!directory) { dlclose(library); return 0; }
  auto* grant = DirectoryGrant::OpenPrivate(directory);
  env->ReleaseStringUTFChars(path, directory);
  uint64_t registration = 0;
  if (grant) {
    const auto port = grant->OutputPort();
    if (reg(host, source, identity,
            {1, 0, port.context, port.retain, port.release, port.with_scope},
            &registration) != KL_OK) registration = 0;
    DirectoryGrant::Release(grant);
  }
  dlclose(library);
  return static_cast<jlong>(registration);
}

extern "C" JNIEXPORT jint JNICALL
Java_dev_keeplune_keeplune_VaultDocuments_unregisterRecoveryRead(
    JNIEnv*, jobject, jlong host, jlong registration) {
  if (host <= 0 || registration <= 0) return KL_INVALID_ARGUMENT;
  void* library = dlopen("libvault_native.so", RTLD_NOW | RTLD_NOLOAD);
  if (!library) return -1;
  auto unregister = reinterpret_cast<decltype(&kl_recovery_read_scope_unregister)>(
      dlsym(library, "kl_recovery_read_scope_unregister"));
  const auto status = unregister ? static_cast<jint>(unregister(host, registration)) : -1;
  dlclose(library);
  return status;
}
