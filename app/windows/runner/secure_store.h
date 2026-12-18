#ifndef RUNNER_SECURE_STORE_H_
#define RUNNER_SECURE_STORE_H_

#include <windows.h>

#include <cstdint>
#include <memory>
#include <mutex>
#include <string>
#include <string_view>
#include <vector>

#include "file_store.h"

namespace keeva::win {

enum class HelloVerifyStatus {
  kVerified,
  kCancelled,
  kUnavailable,
  kFailed,
};

class KeyWrappingBackend {
 public:
  virtual ~KeyWrappingBackend() = default;
  virtual bool IsAvailable() = 0;
  virtual FileResult<std::vector<uint8_t>> WrapKey(const std::vector<uint8_t>& dek) = 0;
  virtual FileResult<std::vector<uint8_t>> UnwrapKey(const std::vector<uint8_t>& wrapped) = 0;
};

class HelloVerifier {
 public:
  virtual ~HelloVerifier() = default;
  virtual bool IsAvailable() = 0;
  virtual HelloVerifyStatus Verify(HWND owner, std::wstring_view prompt) = 0;
  virtual void CancelActive() {}
};

std::unique_ptr<KeyWrappingBackend> CreateTpmKeyWrapper();
std::unique_ptr<HelloVerifier> CreateWinRtHelloVerifier();

class WindowsSecureStore {
 public:
  WindowsSecureStore(
      std::wstring directory,
      std::unique_ptr<KeyWrappingBackend> wrapper,
      std::unique_ptr<HelloVerifier> hello);

  static std::shared_ptr<WindowsSecureStore> CreateDefault();

  std::string BiometricCapability();
  FileResult<bool> Put(
      HWND owner,
      std::string_view account,
      const std::vector<uint8_t>& bytes,
      std::string_view policy,
      std::string_view prompt);
  FileResult<std::vector<uint8_t>> Get(
      HWND owner,
      std::string_view account,
      std::string_view prompt);
  FileResult<bool> Delete(std::string_view account);
  FileResult<std::vector<std::string>> List();
  void CancelPendingAuth();

 private:
  std::wstring EnvelopePathForAccount(std::string_view account) const;

  std::wstring directory_;
  std::unique_ptr<KeyWrappingBackend> wrapper_;
  std::unique_ptr<HelloVerifier> hello_;
  std::mutex io_mutex_;
};

}  // namespace keeva::win

#endif  // RUNNER_SECURE_STORE_H_
