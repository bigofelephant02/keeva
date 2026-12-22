#ifndef RUNNER_SECURE_STORE_H_
#define RUNNER_SECURE_STORE_H_

#include <cstdint>
#include <memory>
#include <mutex>
#include <string>
#include <string_view>
#include <vector>

#include "utils.h"

namespace keeva::linux_host {

class SecretStoreBackend {
 public:
  virtual ~SecretStoreBackend() = default;
  virtual FileResult<bool> Put(
      std::string_view account,
      std::string_view encoded_secret) = 0;
  virtual FileResult<std::string> Get(std::string_view account) = 0;
  virtual FileResult<bool> Delete(std::string_view account) = 0;
  virtual FileResult<std::vector<std::string>> List() = 0;
};

std::unique_ptr<SecretStoreBackend> CreateLibsecretBackend();

class LinuxSecureStore {
 public:
  explicit LinuxSecureStore(std::unique_ptr<SecretStoreBackend> backend);

  static std::shared_ptr<LinuxSecureStore> CreateDefault();

  std::string BiometricCapability() const;

  FileResult<bool> Put(
      std::string_view account,
      const std::vector<uint8_t>& bytes,
      std::string_view policy);
  FileResult<std::vector<uint8_t>> Get(std::string_view account);
  FileResult<bool> Delete(std::string_view account);
  FileResult<std::vector<std::string>> List();

 private:
  std::unique_ptr<SecretStoreBackend> backend_;
  std::mutex mutex_;
};

}  // namespace keeva::linux_host

#endif  // RUNNER_SECURE_STORE_H_
