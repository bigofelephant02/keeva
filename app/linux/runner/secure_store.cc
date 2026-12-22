#include "secure_store.h"

#include <libsecret/secret.h>

#include <algorithm>
#include <set>
#include <utility>

namespace keeva::linux_host {

namespace {

constexpr char kApplicationId[] = "tech.taicheng.keeva";

const SecretSchema kKeevaSchema = {
    "tech.taicheng.keeva",
    SECRET_SCHEMA_DONT_MATCH_NAME,
    {
        {"application", SECRET_SCHEMA_ATTRIBUTE_STRING},
        {"account", SECRET_SCHEMA_ATTRIBUTE_STRING},
        {"NULL", static_cast<SecretSchemaAttributeType>(0)},
    },
    0,
    nullptr,
    nullptr,
    nullptr,
    nullptr,
    nullptr,
    nullptr,
    nullptr,
};

bool IsValidAccountName(std::string_view account) {
  if (account.empty() || account.size() > 512) {
    return false;
  }
  for (unsigned char ch : account) {
    if (ch < 0x20 || ch == 0x7F) {
      return false;
    }
  }
  return true;
}

FileOpError MapLibsecretError(GError* err) {
  if (err == nullptr) {
    return FileOpError{"failed", std::nullopt};
  }
  const int code = err->code;
  if (g_error_matches(err, G_IO_ERROR, G_IO_ERROR_CANCELLED)) {
    return FileOpError{"cancelled", std::nullopt};
  }
  if (err->domain == G_IO_ERROR || err->domain == G_DBUS_ERROR ||
      err->domain == SECRET_ERROR) {
    if (err->domain == SECRET_ERROR && code == SECRET_ERROR_IS_LOCKED) {
      return FileOpError{"unavailable", std::nullopt};
    }
    return FileOpError{"unavailable", std::nullopt};
  }
  return FileOpError{"failed", std::nullopt};
}

class LibsecretBackend final : public SecretStoreBackend {
 public:
  FileResult<bool> Put(
      std::string_view account,
      std::string_view encoded_secret) override {
    std::string account_str(account);
    std::string secret_str(encoded_secret);
    GError* err = nullptr;
    const gboolean ok = secret_password_store_sync(
        &kKeevaSchema,
        SECRET_COLLECTION_DEFAULT,
        "Keeva",
        secret_str.c_str(),
        nullptr,
        &err,
        "application", kApplicationId,
        "account", account_str.c_str(),
        nullptr);
    SecureWipe(secret_str);
    if (err != nullptr) {
      auto mapped = MapLibsecretError(err);
      g_error_free(err);
      return FileResult<bool>{std::nullopt, std::move(mapped)};
    }
    return ok == TRUE ? FileResult<bool>::Ok(true)
                      : FileResult<bool>::Err("failed");
  }

  FileResult<std::string> Get(std::string_view account) override {
    std::string account_str(account);
    GError* err = nullptr;
    gchar* password = secret_password_lookup_sync(
        &kKeevaSchema,
        nullptr,
        &err,
        "application", kApplicationId,
        "account", account_str.c_str(),
        nullptr);
    if (err != nullptr) {
      if (password != nullptr) {
        secret_password_free(password);
      }
      auto mapped = MapLibsecretError(err);
      g_error_free(err);
      return FileResult<std::string>{std::nullopt, std::move(mapped)};
    }
    if (password == nullptr) {
      return FileResult<std::string>::Err("notFound");
    }
    std::string result(password);
    secret_password_free(password);
    return FileResult<std::string>::Ok(std::move(result));
  }

  FileResult<bool> Delete(std::string_view account) override {
    std::string account_str(account);
    GError* err = nullptr;
    const gboolean removed = secret_password_clear_sync(
        &kKeevaSchema,
        nullptr,
        &err,
        "application", kApplicationId,
        "account", account_str.c_str(),
        nullptr);
    if (err != nullptr) {
      auto mapped = MapLibsecretError(err);
      g_error_free(err);
      return FileResult<bool>{std::nullopt, std::move(mapped)};
    }
    if (removed != TRUE) {
      return FileResult<bool>::Err("notFound");
    }
    return FileResult<bool>::Ok(true);
  }

  FileResult<std::vector<std::string>> List() override {
    GError* err = nullptr;
    // libsecret requires at least one attribute in the search table or it silently returns empty.
    GHashTable* attrs = g_hash_table_new(g_str_hash, g_str_equal);
    g_hash_table_insert(attrs, const_cast<char*>("application"), const_cast<char*>(kApplicationId));
    GList* items = secret_service_search_sync(
        nullptr,
        &kKeevaSchema,
        attrs,
        SECRET_SEARCH_ALL,
        nullptr,
        &err);
    g_hash_table_unref(attrs);
    if (err != nullptr) {
      if (items != nullptr) {
        g_list_free_full(items, g_object_unref);
      }
      auto mapped = MapLibsecretError(err);
      g_error_free(err);
      return FileResult<std::vector<std::string>>{std::nullopt, std::move(mapped)};
    }
    std::set<std::string> accounts;
    for (GList* node = items; node != nullptr; node = node->next) {
      SecretItem* item = SECRET_ITEM(node->data);
      GHashTable* item_attrs = secret_item_get_attributes(item);
      if (item_attrs != nullptr) {
        const char* account = static_cast<const char*>(
            g_hash_table_lookup(item_attrs, "account"));
        if (account != nullptr && account[0] != '\0') {
          accounts.emplace(account);
        }
        g_hash_table_unref(item_attrs);
      }
    }
    g_list_free_full(items, g_object_unref);
    return FileResult<std::vector<std::string>>::Ok(
        std::vector<std::string>(accounts.begin(), accounts.end()));
  }
};

}  // namespace

std::unique_ptr<SecretStoreBackend> CreateLibsecretBackend() {
  return std::make_unique<LibsecretBackend>();
}

LinuxSecureStore::LinuxSecureStore(std::unique_ptr<SecretStoreBackend> backend)
    : backend_(std::move(backend)) {}

std::shared_ptr<LinuxSecureStore> LinuxSecureStore::CreateDefault() {
  return std::make_shared<LinuxSecureStore>(CreateLibsecretBackend());
}

std::string LinuxSecureStore::BiometricCapability() const {
  return "unavailable";
}

FileResult<bool> LinuxSecureStore::Put(
    std::string_view account,
    const std::vector<uint8_t>& bytes,
    std::string_view policy) {
  if (!IsValidAccountName(account)) {
    return FileResult<bool>::Err("failed");
  }
  if (policy != "whenUnlockedThisDeviceOnly") {
    return FileResult<bool>::Err("unavailable");
  }
  if (!backend_) {
    return FileResult<bool>::Err("unavailable");
  }
  std::string encoded = Base64Encode(bytes);
  std::lock_guard<std::mutex> lock(mutex_);
  auto res = backend_->Put(account, encoded);
  SecureWipe(encoded);
  return res;
}

FileResult<std::vector<uint8_t>> LinuxSecureStore::Get(std::string_view account) {
  if (!IsValidAccountName(account)) {
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  if (!backend_) {
    return FileResult<std::vector<uint8_t>>::Err("unavailable");
  }
  std::lock_guard<std::mutex> lock(mutex_);
  auto encoded = backend_->Get(account);
  if (!encoded.ok()) {
    return FileResult<std::vector<uint8_t>>{std::nullopt, encoded.error};
  }
  auto decoded = Base64Decode(*encoded.value);
  SecureWipe(*encoded.value);
  if (!decoded.has_value()) {
    return FileResult<std::vector<uint8_t>>::Err("failed");
  }
  return FileResult<std::vector<uint8_t>>::Ok(std::move(*decoded));
}

FileResult<bool> LinuxSecureStore::Delete(std::string_view account) {
  if (!IsValidAccountName(account)) {
    return FileResult<bool>::Err("failed");
  }
  if (!backend_) {
    return FileResult<bool>::Err("unavailable");
  }
  std::lock_guard<std::mutex> lock(mutex_);
  return backend_->Delete(account);
}

FileResult<std::vector<std::string>> LinuxSecureStore::List() {
  if (!backend_) {
    return FileResult<std::vector<std::string>>::Err("unavailable");
  }
  std::lock_guard<std::mutex> lock(mutex_);
  return backend_->List();
}

}  // namespace keeva::linux_host
