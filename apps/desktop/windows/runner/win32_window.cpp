#include "win32_window.h"

#include <algorithm>
#include <dwmapi.h>
#include <flutter_windows.h>

#include "resource.h"

namespace {

#ifndef KEELUNE_HEADLESS_INTEGRATION
constexpr wchar_t kWindowSettings[] = L"Software\\Keelune\\Window";
constexpr wchar_t kClientSize[] = L"ClientSize";
#endif

/// Window attribute that enables dark mode window decorations.
///
/// Redefined in case the developer's machine has a Windows SDK older than
/// version 10.0.22000.0.
/// See: https://docs.microsoft.com/windows/win32/api/dwmapi/ne-dwmapi-dwmwindowattribute
#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif

constexpr const wchar_t kWindowClassName[] = L"FLUTTER_RUNNER_WIN32_WINDOW";

/// Registry key for app theme preference.
///
/// A value of 0 indicates apps should use dark mode. A non-zero or missing
/// value indicates apps should use light mode.
constexpr const wchar_t kGetPreferredBrightnessRegKey[] =
  L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize";
constexpr const wchar_t kGetPreferredBrightnessRegValue[] = L"AppsUseLightTheme";

// The number of Win32Window objects that currently exist.
static int g_active_window_count = 0;

using EnableNonClientDpiScaling = BOOL __stdcall(HWND hwnd);

// Dynamically loads the |EnableNonClientDpiScaling| from the User32 module.
// This API is only needed for PerMonitor V1 awareness mode.
void EnableFullDpiSupportIfAvailable(HWND hwnd) {
  HMODULE user32_module = LoadLibraryA("User32.dll");
  if (!user32_module) {
    return;
  }
  auto enable_non_client_dpi_scaling =
      reinterpret_cast<EnableNonClientDpiScaling*>(
          GetProcAddress(user32_module, "EnableNonClientDpiScaling"));
  if (enable_non_client_dpi_scaling != nullptr) {
    enable_non_client_dpi_scaling(hwnd);
  }
  FreeLibrary(user32_module);
}

}  // namespace

// Manages the Win32Window's window class registration.
class WindowClassRegistrar {
 public:
  ~WindowClassRegistrar() = default;

  // Returns the singleton registrar instance.
  static WindowClassRegistrar* GetInstance() {
    if (!instance_) {
      instance_ = new WindowClassRegistrar();
    }
    return instance_;
  }

  // Returns the name of the window class, registering the class if it hasn't
  // previously been registered.
  const wchar_t* GetWindowClass();

  // Unregisters the window class. Should only be called if there are no
  // instances of the window.
  void UnregisterWindowClass();

 private:
  WindowClassRegistrar() = default;

  static WindowClassRegistrar* instance_;

  bool class_registered_ = false;
};

WindowClassRegistrar* WindowClassRegistrar::instance_ = nullptr;

const wchar_t* WindowClassRegistrar::GetWindowClass() {
  if (!class_registered_) {
    WNDCLASS window_class{};
    window_class.hCursor = LoadCursor(nullptr, IDC_ARROW);
    window_class.lpszClassName = kWindowClassName;
    window_class.style = CS_HREDRAW | CS_VREDRAW;
    window_class.cbClsExtra = 0;
    window_class.cbWndExtra = 0;
    window_class.hInstance = GetModuleHandle(nullptr);
    window_class.hIcon =
        LoadIcon(window_class.hInstance, MAKEINTRESOURCE(IDI_APP_ICON));
    window_class.hbrBackground = 0;
    window_class.lpszMenuName = nullptr;
    window_class.lpfnWndProc = Win32Window::WndProc;
    RegisterClass(&window_class);
    class_registered_ = true;
  }
  return kWindowClassName;
}

void WindowClassRegistrar::UnregisterWindowClass() {
  UnregisterClass(kWindowClassName, nullptr);
  class_registered_ = false;
}

Win32Window::Win32Window() {
  ++g_active_window_count;
}

Win32Window::~Win32Window() {
  --g_active_window_count;
  Destroy();
}

bool Win32Window::Create(const std::wstring& title,
                         const Point& origin,
                         const Size& size) {
  Destroy();

  const wchar_t* window_class =
      WindowClassRegistrar::GetInstance()->GetWindowClass();

  const POINT target_point = {static_cast<LONG>(origin.x),
                              static_cast<LONG>(origin.y)};
  HMONITOR monitor = MonitorFromPoint(target_point, MONITOR_DEFAULTTONEAREST);
  UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);

  constexpr DWORD style = WS_OVERLAPPEDWINDOW;
  ULONGLONG saved_size = 0;
#ifdef KEELUNE_HEADLESS_INTEGRATION
  const bool has_saved_size = false;
#else
  DWORD saved_size_bytes = sizeof(saved_size);
  const bool has_saved_size = RegGetValueW(
      HKEY_CURRENT_USER, kWindowSettings, kClientSize, RRF_RT_REG_QWORD,
      nullptr, &saved_size, &saved_size_bytes) == ERROR_SUCCESS;
#endif
  const unsigned saved_width = static_cast<unsigned>(saved_size >> 32);
  const unsigned saved_height = static_cast<unsigned>(saved_size);
  const bool valid_size = has_saved_size && saved_width > 0 &&
      saved_height > 0 && saved_width <= 32768 && saved_height <= 32768;
  const int client_width = MulDiv(valid_size ? saved_width : size.width, dpi, 96);
  const int client_height = MulDiv(valid_size ? saved_height : size.height, dpi, 96);
  RECT bounds = {0, 0, client_width, client_height};
  AdjustWindowRectExForDpi(&bounds, style, FALSE, 0, dpi);
  int width = bounds.right - bounds.left;
  int height = bounds.bottom - bounds.top;
  LONG x = MulDiv(origin.x, dpi, 96);
  LONG y = MulDiv(origin.y, dpi, 96);
  MONITORINFO work_area = {};
  work_area.cbSize = sizeof(work_area);
  if (GetMonitorInfoW(monitor, &work_area)) {
    const RECT& work = work_area.rcWork;
    width = std::min(width, static_cast<int>(work.right - work.left));
    height = std::min(height, static_cast<int>(work.bottom - work.top));
    x = std::clamp(x, work.left, work.right - width);
    y = std::clamp(y, work.top, work.bottom - height);
  }

  HWND window = CreateWindow(
      window_class, title.c_str(), style,
      x, y, width, height,
      nullptr, nullptr, GetModuleHandle(nullptr), this);

  if (!window) {
    return false;
  }

  UpdateTheme(window);

  return OnCreate();
}

bool Win32Window::Show() {
  return ShowWindow(window_handle_, SW_SHOWNORMAL);
}

// static
LRESULT CALLBACK Win32Window::WndProc(HWND const window,
                                      UINT const message,
                                      WPARAM const wparam,
                                      LPARAM const lparam) noexcept {
  if (message == WM_NCCREATE) {
    auto window_struct = reinterpret_cast<CREATESTRUCT*>(lparam);
    SetWindowLongPtr(window, GWLP_USERDATA,
                     reinterpret_cast<LONG_PTR>(window_struct->lpCreateParams));

    auto that = static_cast<Win32Window*>(window_struct->lpCreateParams);
    EnableFullDpiSupportIfAvailable(window);
    that->window_handle_ = window;
  } else if (Win32Window* that = GetThisFromHandle(window)) {
    return that->MessageHandler(window, message, wparam, lparam);
  }

  return DefWindowProc(window, message, wparam, lparam);
}

LRESULT
Win32Window::MessageHandler(HWND hwnd,
                            UINT const message,
                            WPARAM const wparam,
                            LPARAM const lparam) noexcept {
  switch (message) {
    case WM_DESTROY:
      window_handle_ = nullptr;
      Destroy();
      if (quit_on_close_) {
        PostQuitMessage(0);
      }
      return 0;

    case WM_DPICHANGED: {
      auto newRectSize = reinterpret_cast<RECT*>(lparam);
      LONG newWidth = newRectSize->right - newRectSize->left;
      LONG newHeight = newRectSize->bottom - newRectSize->top;

      SetWindowPos(hwnd, nullptr, newRectSize->left, newRectSize->top, newWidth,
                   newHeight, SWP_NOZORDER | SWP_NOACTIVATE);

      return 0;
    }
#ifndef KEELUNE_HEADLESS_INTEGRATION
    case WM_EXITSIZEMOVE: {
      RECT client = {};
      const UINT dpi = GetDpiForWindow(hwnd);
      if (dpi && !IsZoomed(hwnd) && !IsIconic(hwnd) && GetClientRect(hwnd, &client)) {
        const int width = MulDiv(client.right - client.left, 96, dpi);
        const int height = MulDiv(client.bottom - client.top, 96, dpi);
        if (width > 0 && height > 0) {
          const ULONGLONG size = (static_cast<ULONGLONG>(width) << 32) |
                                 static_cast<unsigned>(height);
          RegSetKeyValueW(HKEY_CURRENT_USER, kWindowSettings, kClientSize,
                          REG_QWORD, &size, sizeof(size));
        }
      }
      break;
    }
#endif
    case WM_SIZE: {
      RECT rect = GetClientArea();
      if (child_content_ != nullptr) {
        // Size and position the child window.
        MoveWindow(child_content_, rect.left, rect.top, rect.right - rect.left,
                   rect.bottom - rect.top, TRUE);
      }
      return 0;
    }

    case WM_ACTIVATE:
      if (child_content_ != nullptr) {
        SetFocus(child_content_);
      }
      return 0;

    case WM_DWMCOLORIZATIONCOLORCHANGED:
      UpdateTheme(hwnd);
      return 0;
    case WM_SETTINGCHANGE:
      UpdateTheme(hwnd);
      break;
  }

  return DefWindowProc(window_handle_, message, wparam, lparam);
}

void Win32Window::Destroy() {
  OnDestroy();

  if (window_handle_) {
    DestroyWindow(window_handle_);
    window_handle_ = nullptr;
  }
  if (g_active_window_count == 0) {
    WindowClassRegistrar::GetInstance()->UnregisterWindowClass();
  }
}

Win32Window* Win32Window::GetThisFromHandle(HWND const window) noexcept {
  return reinterpret_cast<Win32Window*>(
      GetWindowLongPtr(window, GWLP_USERDATA));
}

void Win32Window::SetChildContent(HWND content) {
  child_content_ = content;
  SetParent(content, window_handle_);
  RECT frame = GetClientArea();

  MoveWindow(content, frame.left, frame.top, frame.right - frame.left,
             frame.bottom - frame.top, true);

  SetFocus(child_content_);
}

RECT Win32Window::GetClientArea() {
  RECT frame;
  GetClientRect(window_handle_, &frame);
  return frame;
}

HWND Win32Window::GetHandle() {
  return window_handle_;
}

void Win32Window::SetQuitOnClose(bool quit_on_close) {
  quit_on_close_ = quit_on_close;
}

bool Win32Window::OnCreate() {
  // No-op; provided for subclasses.
  return true;
}

void Win32Window::OnDestroy() {
  // No-op; provided for subclasses.
}

bool Win32Window::SetFrameAppearance(FrameAppearance appearance) {
  const auto previous = frame_appearance_;
  frame_appearance_ = appearance;
  if (UpdateTheme(window_handle_)) {
    return true;
  }
  frame_appearance_ = previous;
  return false;
}

bool Win32Window::UpdateTheme(HWND window) {
  BOOL enable_dark_mode = frame_appearance_ == FrameAppearance::kDark;
  if (frame_appearance_ == FrameAppearance::kSystem) {
    DWORD light_mode = 1;
    DWORD light_mode_size = sizeof(light_mode);
    if (RegGetValue(HKEY_CURRENT_USER, kGetPreferredBrightnessRegKey,
                    kGetPreferredBrightnessRegValue, RRF_RT_REG_DWORD,
                    nullptr, &light_mode, &light_mode_size) == ERROR_SUCCESS) {
      enable_dark_mode = light_mode == 0;
    }
  }
  HIGHCONTRASTW contrast{};
  contrast.cbSize = sizeof(contrast);
  if (SystemParametersInfoW(SPI_GETHIGHCONTRAST, contrast.cbSize, &contrast, 0) &&
      (contrast.dwFlags & HCF_HIGHCONTRASTON)) {
    enable_dark_mode = FALSE;
  }
  return SUCCEEDED(DwmSetWindowAttribute(window, DWMWA_USE_IMMERSIVE_DARK_MODE,
                                         &enable_dark_mode, sizeof(enable_dark_mode)));
}
