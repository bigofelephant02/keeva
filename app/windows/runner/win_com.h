#ifndef RUNNER_WIN_COM_H_
#define RUNNER_WIN_COM_H_

#include <objbase.h>
#include <windows.h>

#include <cstdint>
#include <string>

namespace keelune::win {

struct SystemError {
  std::string domain;
  int32_t code = 0;
};

inline SystemError Win32Error(DWORD code) {
  return SystemError{"win32", static_cast<int32_t>(code)};
}

inline SystemError HResultError(HRESULT hr) {
  return SystemError{"h_result", static_cast<int32_t>(hr)};
}

template <typename T>
struct ComPtr {
  T* ptr = nullptr;
  ~ComPtr() {
    if (ptr != nullptr) {
      ptr->Release();
    }
  }
  ComPtr() = default;
  ComPtr(const ComPtr&) = delete;
  ComPtr& operator=(const ComPtr&) = delete;
};

struct CoTaskMemGuard {
  void* ptr = nullptr;
  ~CoTaskMemGuard() {
    if (ptr != nullptr) {
      ::CoTaskMemFree(ptr);
    }
  }
  CoTaskMemGuard() = default;
  explicit CoTaskMemGuard(void* p) : ptr(p) {}
  CoTaskMemGuard(const CoTaskMemGuard&) = delete;
  CoTaskMemGuard& operator=(const CoTaskMemGuard&) = delete;
};

struct ComScope {
  HRESULT hr = E_FAIL;
  ComScope() { hr = ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED); }
  ~ComScope() {
    if (hr == S_OK || hr == S_FALSE) {
      ::CoUninitialize();
    }
  }
  ComScope(const ComScope&) = delete;
  ComScope& operator=(const ComScope&) = delete;
  bool ok() const { return SUCCEEDED(hr) || hr == RPC_E_CHANGED_MODE; }
};

}  // namespace keelune::win

#endif  // RUNNER_WIN_COM_H_
