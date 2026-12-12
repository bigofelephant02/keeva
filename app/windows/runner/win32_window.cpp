#include "win32_window.h"

#include <dwmapi.h>
#include <flutter_windows.h>

#include <algorithm>
#include <cmath>

#include "resource.h"

namespace {

#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif

#ifndef DWMWA_CAPTION_COLOR
#define DWMWA_CAPTION_COLOR 35
#endif

#ifndef DWMWA_TEXT_COLOR
#define DWMWA_TEXT_COLOR 36
#endif

constexpr const wchar_t kWindowClassName[] = L"FLUTTER_RUNNER_WIN32_WINDOW";

constexpr const wchar_t kGetPreferredBrightnessRegKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize";
constexpr const wchar_t kGetPreferredBrightnessRegValue[] = L"AppsUseLightTheme";

static int g_active_window_count = 0;

using EnableNonClientDpiScaling = BOOL __stdcall(HWND hwnd);

int Scale(double source, double scale_factor) {
  return static_cast<int>(std::lround(source * scale_factor));
}

void EnableFullDpiSupportIfAvailable(HWND hwnd) {
  HMODULE user32_module = ::LoadLibraryA("User32.dll");
  if (!user32_module) {
    return;
  }
  auto enable_non_client_dpi_scaling =
      reinterpret_cast<EnableNonClientDpiScaling*>(
          ::GetProcAddress(user32_module, "EnableNonClientDpiScaling"));
  if (enable_non_client_dpi_scaling != nullptr) {
    enable_non_client_dpi_scaling(hwnd);
  }
  ::FreeLibrary(user32_module);
}

bool IsDarkArgb(uint32_t argb) {
  const double r = static_cast<double>((argb >> 16) & 0xFF);
  const double g = static_cast<double>((argb >> 8) & 0xFF);
  const double b = static_cast<double>(argb & 0xFF);
  return (0.2126 * r + 0.7152 * g + 0.0722 * b) < 128.0;
}

COLORREF ColorRefFromArgb(uint32_t argb) {
  const BYTE r = static_cast<BYTE>((argb >> 16) & 0xFF);
  const BYTE g = static_cast<BYTE>((argb >> 8) & 0xFF);
  const BYTE b = static_cast<BYTE>(argb & 0xFF);
  return RGB(r, g, b);
}

}  // namespace

class WindowClassRegistrar {
 public:
  ~WindowClassRegistrar() = default;

  static WindowClassRegistrar* GetInstance() {
    if (!instance_) {
      instance_ = new WindowClassRegistrar();
    }
    return instance_;
  }

  const wchar_t* GetWindowClass();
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
    window_class.hCursor = ::LoadCursor(nullptr, IDC_ARROW);
    window_class.lpszClassName = kWindowClassName;
    window_class.style = CS_HREDRAW | CS_VREDRAW;
    window_class.cbClsExtra = 0;
    window_class.cbWndExtra = 0;
    window_class.hInstance = ::GetModuleHandle(nullptr);
    window_class.hIcon =
        ::LoadIcon(window_class.hInstance, MAKEINTRESOURCE(IDI_APP_ICON));
    window_class.hbrBackground = 0;
    window_class.lpszMenuName = nullptr;
    window_class.lpfnWndProc = Win32Window::WndProc;
    ::RegisterClass(&window_class);
    class_registered_ = true;
  }
  return kWindowClassName;
}

void WindowClassRegistrar::UnregisterWindowClass() {
  ::UnregisterClass(kWindowClassName, nullptr);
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
                         const Size& size,
                         HMONITOR preferred_monitor) {
  Destroy();

  const wchar_t* window_class =
      WindowClassRegistrar::GetInstance()->GetWindowClass();

  const POINT target_point = {static_cast<LONG>(origin.x),
                              static_cast<LONG>(origin.y)};
  HMONITOR monitor = preferred_monitor != nullptr
                         ? preferred_monitor
                         : ::MonitorFromPoint(target_point, MONITOR_DEFAULTTONEAREST);
  UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
  double scale_factor = dpi / 96.0;

  int width = Scale(size.width, scale_factor);
  int height = Scale(size.height, scale_factor);
  int x = Scale(origin.x, scale_factor);
  int y = Scale(origin.y, scale_factor);

  MONITORINFO monitor_info{};
  monitor_info.cbSize = sizeof(monitor_info);
  if (::GetMonitorInfoW(monitor, &monitor_info)) {
    const RECT& work = monitor_info.rcWork;
    const int work_w = work.right - work.left;
    const int work_h = work.bottom - work.top;
    width = std::min(width, work_w);
    height = std::min(height, work_h);
    x = work.left + (work_w - width) / 2;
    y = work.top + (work_h - height) / 2;
  }

  HWND window = ::CreateWindow(
      window_class, title.c_str(), WS_OVERLAPPEDWINDOW,
      x, y, width, height,
      nullptr, nullptr, ::GetModuleHandle(nullptr), this);

  if (!window) {
    return false;
  }

  UpdateTheme(window);
  ::SetWindowDisplayAffinity(window, WDA_EXCLUDEFROMCAPTURE);

  return OnCreate();
}

bool Win32Window::Show() {
  return ::ShowWindow(window_handle_, SW_SHOWNORMAL) != FALSE;
}

void Win32Window::ActivateWindow() {
  if (window_handle_ == nullptr) {
    return;
  }
  if (::IsIconic(window_handle_)) {
    ::ShowWindow(window_handle_, SW_RESTORE);
  } else {
    ::ShowWindow(window_handle_, SW_SHOWNORMAL);
  }
  ::SetForegroundWindow(window_handle_);
}

void Win32Window::HideWindow() {
  if (window_handle_ != nullptr) {
    ::ShowWindow(window_handle_, SW_HIDE);
  }
}

bool Win32Window::IsVisible() const {
  return window_handle_ != nullptr && ::IsWindowVisible(window_handle_) != FALSE;
}

bool Win32Window::IsMinimized() const {
  return window_handle_ != nullptr && ::IsIconic(window_handle_) != FALSE;
}

void Win32Window::RestoreWindow(bool visible, bool minimized) {
  if (window_handle_ == nullptr) {
    return;
  }
  if (minimized) {
    ::ShowWindow(window_handle_, SW_SHOWMINNOACTIVE);
  } else if (visible) {
    ::ShowWindow(window_handle_, SW_SHOWNOACTIVATE);
  }
}

void Win32Window::StartWindowDrag() {
  if (window_handle_ == nullptr) {
    return;
  }
  ::ReleaseCapture();
  ::SendMessageW(window_handle_, WM_NCLBUTTONDOWN, HTCAPTION, 0);
}

void Win32Window::PerformTitlebarDoubleClick() {
  if (window_handle_ == nullptr) {
    return;
  }
  const LONG_PTR style = ::GetWindowLongPtrW(window_handle_, GWL_STYLE);
  if ((style & WS_MAXIMIZEBOX) == 0) {
    return;
  }
  ::ShowWindow(
      window_handle_,
      ::IsZoomed(window_handle_) ? SW_RESTORE : SW_MAXIMIZE);
}

void Win32Window::ApplyPresentation(
    const std::optional<std::wstring>& title,
    std::optional<double> min_width,
    std::optional<double> min_height,
    std::optional<uint32_t> background_argb) {
  if (window_handle_ == nullptr) {
    return;
  }
  if (title.has_value()) {
    ::SetWindowTextW(window_handle_, title->c_str());
  }
  bool min_changed = false;
  if (min_width.has_value() && *min_width > 0.0) {
    min_width_ = *min_width;
    min_changed = true;
  }
  if (min_height.has_value() && *min_height > 0.0) {
    min_height_ = *min_height;
    min_changed = true;
  }
  if (background_argb.has_value()) {
    presentation_argb_ = background_argb;
    ApplyDwmPresentation(window_handle_);
  }
  if (min_changed) {
    const UINT dpi = ::GetDpiForWindow(window_handle_);
    const double scale = dpi > 0 ? (dpi / 96.0) : 1.0;
    const int min_px_w = Scale(min_width_, scale);
    const int min_px_h = Scale(min_height_, scale);
    RECT rect{};
    if (::GetWindowRect(window_handle_, &rect)) {
      const int cur_w = rect.right - rect.left;
      const int cur_h = rect.bottom - rect.top;
      if (cur_w < min_px_w || cur_h < min_px_h) {
        ::SetWindowPos(
            window_handle_, nullptr, 0, 0, std::max(cur_w, min_px_w),
            std::max(cur_h, min_px_h), SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
      }
    }
  }
}

void Win32Window::AllowCloseAndDestroy() {
  closing_approved_ = true;
  if (window_handle_ != nullptr) {
    ::DestroyWindow(window_handle_);
  }
}

LRESULT CALLBACK Win32Window::WndProc(HWND const window,
                                      UINT const message,
                                      WPARAM const wparam,
                                      LPARAM const lparam) noexcept {
  if (message == WM_NCCREATE) {
    auto window_struct = reinterpret_cast<CREATESTRUCT*>(lparam);
    ::SetWindowLongPtr(window, GWLP_USERDATA,
                       reinterpret_cast<LONG_PTR>(window_struct->lpCreateParams));

    auto that = static_cast<Win32Window*>(window_struct->lpCreateParams);
    EnableFullDpiSupportIfAvailable(window);
    that->window_handle_ = window;
  } else if (Win32Window* that = GetThisFromHandle(window)) {
    return that->MessageHandler(window, message, wparam, lparam);
  }

  return ::DefWindowProc(window, message, wparam, lparam);
}

LRESULT Win32Window::MessageHandler(HWND hwnd,
                                    UINT const message,
                                    WPARAM const wparam,
                                    LPARAM const lparam) noexcept {
  switch (message) {
    case WM_DESTROY:
      OnDestroy();
      window_handle_ = nullptr;
      if (g_active_window_count == 0) {
        WindowClassRegistrar::GetInstance()->UnregisterWindowClass();
      }
      if (quit_on_close_) {
        ::PostQuitMessage(0);
      }
      return 0;

    case WM_GETMINMAXINFO: {
      auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
      const UINT dpi = ::GetDpiForWindow(hwnd);
      const double scale = dpi > 0 ? (dpi / 96.0) : 1.0;
      info->ptMinTrackSize.x = Scale(min_width_, scale);
      info->ptMinTrackSize.y = Scale(min_height_, scale);
      return 0;
    }

    case WM_DPICHANGED: {
      auto newRectSize = reinterpret_cast<RECT*>(lparam);
      LONG newWidth = newRectSize->right - newRectSize->left;
      LONG newHeight = newRectSize->bottom - newRectSize->top;

      ::SetWindowPos(hwnd, nullptr, newRectSize->left, newRectSize->top, newWidth,
                     newHeight, SWP_NOZORDER | SWP_NOACTIVATE);
      return 0;
    }

    case WM_SIZE: {
      RECT rect = GetClientArea();
      if (child_content_ != nullptr) {
        ::MoveWindow(child_content_, rect.left, rect.top, rect.right - rect.left,
                     rect.bottom - rect.top, TRUE);
      }
      return 0;
    }

    case WM_ACTIVATE:
      if (child_content_ != nullptr) {
        ::SetFocus(child_content_);
      }
      return 0;

    case WM_DWMCOLORIZATIONCOLORCHANGED:
      if (presentation_argb_.has_value()) {
        ApplyDwmPresentation(hwnd);
      } else {
        UpdateTheme(hwnd);
      }
      return 0;
  }

  return ::DefWindowProc(hwnd, message, wparam, lparam);
}

void Win32Window::Destroy() {
  if (window_handle_ != nullptr) {
    ::DestroyWindow(window_handle_);
    window_handle_ = nullptr;
  }
  if (g_active_window_count == 0) {
    WindowClassRegistrar::GetInstance()->UnregisterWindowClass();
  }
}

Win32Window* Win32Window::GetThisFromHandle(HWND const window) noexcept {
  return reinterpret_cast<Win32Window*>(
      ::GetWindowLongPtr(window, GWLP_USERDATA));
}

void Win32Window::SetChildContent(HWND content) {
  child_content_ = content;
  ::SetParent(content, window_handle_);
  RECT frame = GetClientArea();

  ::MoveWindow(content, frame.left, frame.top, frame.right - frame.left,
               frame.bottom - frame.top, true);

  ::SetFocus(child_content_);
}

RECT Win32Window::GetClientArea() const {
  RECT frame{};
  ::GetClientRect(window_handle_, &frame);
  return frame;
}

HWND Win32Window::GetHandle() const {
  return window_handle_;
}

void Win32Window::SetQuitOnClose(bool quit_on_close) {
  quit_on_close_ = quit_on_close;
}

bool Win32Window::OnCreate() {
  return true;
}

void Win32Window::OnDestroy() {}

void Win32Window::UpdateTheme(HWND const window) {
  DWORD light_mode = 1;
  DWORD light_mode_size = sizeof(light_mode);
  LSTATUS result = ::RegGetValue(HKEY_CURRENT_USER, kGetPreferredBrightnessRegKey,
                                 kGetPreferredBrightnessRegValue,
                                 RRF_RT_REG_DWORD, nullptr, &light_mode,
                                 &light_mode_size);

  if (result == ERROR_SUCCESS) {
    BOOL enable_dark_mode = light_mode == 0;
    ::DwmSetWindowAttribute(window, DWMWA_USE_IMMERSIVE_DARK_MODE,
                            &enable_dark_mode, sizeof(enable_dark_mode));
  }
}

void Win32Window::ApplyDwmPresentation(HWND window) {
  if (!presentation_argb_.has_value()) {
    return;
  }
  const uint32_t argb = *presentation_argb_;
  const BOOL dark = IsDarkArgb(argb) ? TRUE : FALSE;
  ::DwmSetWindowAttribute(window, DWMWA_USE_IMMERSIVE_DARK_MODE, &dark, sizeof(dark));
  const COLORREF caption = ColorRefFromArgb(argb);
  ::DwmSetWindowAttribute(window, DWMWA_CAPTION_COLOR, &caption, sizeof(caption));
  const COLORREF text = dark ? RGB(244, 246, 250) : RGB(24, 26, 30);
  ::DwmSetWindowAttribute(window, DWMWA_TEXT_COLOR, &text, sizeof(text));
}
