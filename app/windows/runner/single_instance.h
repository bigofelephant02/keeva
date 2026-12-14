#ifndef RUNNER_SINGLE_INSTANCE_H_
#define RUNNER_SINGLE_INSTANCE_H_

#include <windows.h>

#include <optional>
#include <string_view>

namespace keeva::win {

inline constexpr wchar_t kMainWindowClassName[] = L"KEEVA_MAIN_FLUTTER_WINDOW";
inline constexpr wchar_t kSecondaryWindowClassName[] = L"KEEVA_SECONDARY_FLUTTER_WINDOW";

UINT ActivateExistingInstanceMessage();

// Per-user single-instance named mutex guard with existing-window activation helper.
class SingleInstanceGuard {
 public:
  SingleInstanceGuard() = default;
  ~SingleInstanceGuard();

  SingleInstanceGuard(const SingleInstanceGuard&) = delete;
  SingleInstanceGuard& operator=(const SingleInstanceGuard&) = delete;

  bool Acquire(const wchar_t* mutex_name = L"Local\\Keeva.SingleInstance.Mutex");
  void Release();

  static bool NotifyExistingMainWindow(
      std::optional<std::string_view> callback_uri = std::nullopt);

 private:
  HANDLE mutex_ = nullptr;
};

}  // namespace keeva::win

#endif  // RUNNER_SINGLE_INSTANCE_H_
