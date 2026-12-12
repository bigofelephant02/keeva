#ifndef RUNNER_SINGLE_INSTANCE_H_
#define RUNNER_SINGLE_INSTANCE_H_

#include <windows.h>

namespace keelune::win {

inline constexpr wchar_t kMainWindowClassName[] = L"KEELUNE_MAIN_FLUTTER_WINDOW";
inline constexpr wchar_t kSecondaryWindowClassName[] = L"KEELUNE_SECONDARY_FLUTTER_WINDOW";

UINT ActivateExistingInstanceMessage();

// Per-user single-instance named mutex guard with existing-window activation helper.
class SingleInstanceGuard {
 public:
  SingleInstanceGuard() = default;
  ~SingleInstanceGuard();

  SingleInstanceGuard(const SingleInstanceGuard&) = delete;
  SingleInstanceGuard& operator=(const SingleInstanceGuard&) = delete;

  bool Acquire(const wchar_t* mutex_name = L"Local\\Keelune.SingleInstance.Mutex");
  void Release();

  static bool NotifyExistingMainWindow();

 private:
  HANDLE mutex_ = nullptr;
};

}  // namespace keelune::win

#endif  // RUNNER_SINGLE_INSTANCE_H_
