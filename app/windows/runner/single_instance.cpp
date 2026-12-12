#include "single_instance.h"

namespace keelune::win {

UINT ActivateExistingInstanceMessage() {
  static const UINT kMessage = ::RegisterWindowMessageW(L"Keelune.ActivateMainWindow");
  return kMessage;
}

SingleInstanceGuard::~SingleInstanceGuard() {
  Release();
}

bool SingleInstanceGuard::Acquire(const wchar_t* mutex_name) {
  Release();
  if (mutex_name == nullptr || *mutex_name == L'\0') {
    return false;
  }
  HANDLE handle = ::CreateMutexW(nullptr, FALSE, mutex_name);
  if (handle == nullptr) {
    return false;
  }
  if (::GetLastError() == ERROR_ALREADY_EXISTS) {
    ::CloseHandle(handle);
    return false;
  }
  mutex_ = handle;
  return true;
}

void SingleInstanceGuard::Release() {
  if (mutex_ != nullptr) {
    ::CloseHandle(mutex_);
    mutex_ = nullptr;
  }
}

bool SingleInstanceGuard::NotifyExistingMainWindow() {
  const UINT activate_msg = ActivateExistingInstanceMessage();
  if (activate_msg == 0) {
    return false;
  }
  for (int attempt = 0; attempt < 10; ++attempt) {
    HWND hwnd = ::FindWindowW(kMainWindowClassName, nullptr);
    if (hwnd != nullptr) {
      DWORD pid = 0;
      ::GetWindowThreadProcessId(hwnd, &pid);
      if (pid != 0) {
        ::AllowSetForegroundWindow(pid);
      }
      return ::PostMessageW(hwnd, activate_msg, 0, 0) != FALSE;
    }
    ::Sleep(50);
  }
  return false;
}

}  // namespace keelune::win
