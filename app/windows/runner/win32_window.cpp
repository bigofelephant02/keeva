#include "win32_window.h"

#include <commctrl.h>
#include <dwmapi.h>
#include <flutter_windows.h>

#include <algorithm>
#include <charconv>
#include <cmath>
#include <cstdio>
#include <cstring>

#include "file_store.h"
#include "resource.h"
#include "utils.h"
#include "single_instance.h"

namespace {

#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif

#ifndef DWMWA_WINDOW_CORNER_PREFERENCE
#define DWMWA_WINDOW_CORNER_PREFERENCE 33
#endif

constexpr DWORD kDwmWindowCornerRound = 2;
constexpr double kImmersiveTitlebarHeight = 32.0;
constexpr double kImmersiveControlsWidth = 138.0;
constexpr UINT_PTR kChildHitTestSubclassId = 1;

constexpr const wchar_t kGetPreferredBrightnessRegKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize";
constexpr const wchar_t kGetPreferredBrightnessRegValue[] = L"AppsUseLightTheme";

static int g_active_main_window_count = 0;
static int g_active_secondary_window_count = 0;

using EnableNonClientDpiScaling = BOOL __stdcall(HWND hwnd);

int Scale(double source, double scale_factor) {
  return static_cast<int>(std::lround(source * scale_factor));
}

int CursorX(LPARAM lparam) {
  return static_cast<int>(static_cast<short>(LOWORD(lparam)));
}

int CursorY(LPARAM lparam) {
  return static_cast<int>(static_cast<short>(HIWORD(lparam)));
}

UINT GetEffectiveDpi(HWND hwnd) {
  if (hwnd != nullptr) {
    const UINT dpi = ::GetDpiForWindow(hwnd);
    if (dpi > 0) {
      return dpi;
    }
  }
  return 96;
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

int TopResizeBorderPx(HWND hwnd) {
  const UINT dpi = GetEffectiveDpi(hwnd);
  const int frame_y =
      ::GetSystemMetricsForDpi(SM_CYFRAME, dpi) +
      ::GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
  return std::max(frame_y, Scale(4.0, dpi / 96.0));
}

bool IsSafePersistenceKey(std::string_view key) {
  if (key.empty() || key.size() > 64) {
    return false;
  }
  for (char ch : key) {
    const bool ok = (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') ||
                    (ch >= '0' && ch <= '9') || ch == '_' || ch == '-';
    if (!ok) {
      return false;
    }
  }
  return true;
}

bool ParseJsonIntField(std::string_view text, std::string_view key, int* out) {
  std::string needle = "\"";
  needle.append(key);
  needle.append("\":");
  const size_t pos = text.find(needle);
  if (pos == std::string_view::npos) {
    return false;
  }
  size_t i = pos + needle.size();
  while (i < text.size() && (text[i] == ' ' || text[i] == '\t')) {
    ++i;
  }
  size_t end = i;
  if (end < text.size() && text[end] == '-') {
    ++end;
  }
  while (end < text.size() && text[end] >= '0' && text[end] <= '9') {
    ++end;
  }
  if (end == i) {
    return false;
  }
  int value = 0;
  const auto res = std::from_chars(text.data() + i, text.data() + end, value);
  if (res.ec != std::errc() || res.ptr != text.data() + end) {
    return false;
  }
  *out = value;
  return true;
}

bool ParseJsonBoolField(std::string_view text, std::string_view key, bool* out) {
  std::string needle = "\"";
  needle.append(key);
  needle.append("\":");
  const size_t pos = text.find(needle);
  if (pos == std::string_view::npos) {
    return false;
  }
  size_t i = pos + needle.size();
  while (i < text.size() && (text[i] == ' ' || text[i] == '\t')) {
    ++i;
  }
  if (text.substr(i, 4) == "true") {
    *out = true;
    return true;
  }
  if (text.substr(i, 5) == "false") {
    *out = false;
    return true;
  }
  return false;
}

}  // namespace

RECT ClampWindowRectToWorkArea(
    const SavedWindowBounds& bounds,
    const RECT& work_area,
    int min_width,
    int min_height) {
  const int work_w = std::max(1, static_cast<int>(work_area.right - work_area.left));
  const int work_h = std::max(1, static_cast<int>(work_area.bottom - work_area.top));
  const int eff_min_w = std::min(std::max(1, min_width), work_w);
  const int eff_min_h = std::min(std::max(1, min_height), work_h);
  const int width = std::clamp(bounds.width, eff_min_w, work_w);
  const int height = std::clamp(bounds.height, eff_min_h, work_h);
  const int max_left = work_area.right - width;
  const int max_top = work_area.bottom - height;
  const int left = std::clamp(bounds.left, static_cast<int>(work_area.left), max_left);
  const int top = std::clamp(bounds.top, static_cast<int>(work_area.top), max_top);
  return RECT{left, top, left + width, top + height};
}

bool ShouldFocusChildOnActivate(WPARAM wparam, bool window_visible, HWND child_content) {
  return LOWORD(wparam) != WA_INACTIVE && HIWORD(wparam) == 0 &&
         window_visible && child_content != nullptr;
}

std::optional<SavedWindowBounds> LoadSavedWindowBounds(const std::wstring& path) {
  HANDLE handle = ::CreateFileW(
      path.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING,
      FILE_ATTRIBUTE_NORMAL, nullptr);
  if (handle == INVALID_HANDLE_VALUE) {
    return std::nullopt;
  }
  LARGE_INTEGER size{};
  const bool sized = ::GetFileSizeEx(handle, &size) != FALSE;
  if (!sized || size.QuadPart <= 0 || size.QuadPart > 4096) {
    ::CloseHandle(handle);
    return std::nullopt;
  }
  std::string raw(static_cast<size_t>(size.QuadPart), '\0');
  DWORD read = 0;
  const bool ok =
      ::ReadFile(handle, raw.data(), static_cast<DWORD>(raw.size()), &read, nullptr) != FALSE &&
      read == raw.size();
  ::CloseHandle(handle);
  if (!ok) {
    return std::nullopt;
  }
  SavedWindowBounds bounds{};
  if (!ParseJsonIntField(raw, "left", &bounds.left) ||
      !ParseJsonIntField(raw, "top", &bounds.top) ||
      !ParseJsonIntField(raw, "width", &bounds.width) ||
      !ParseJsonIntField(raw, "height", &bounds.height) ||
      !ParseJsonBoolField(raw, "maximized", &bounds.maximized)) {
    return std::nullopt;
  }
  if (bounds.width <= 0 || bounds.height <= 0 || bounds.width > 16384 || bounds.height > 16384) {
    return std::nullopt;
  }
  return bounds;
}

bool SaveWindowBounds(const std::wstring& path, const SavedWindowBounds& bounds) {
  if (bounds.width <= 0 || bounds.height <= 0) {
    return false;
  }
  char payload[256];
  const int len = std::snprintf(
      payload, sizeof(payload),
      "{\"left\":%d,\"top\":%d,\"width\":%d,\"height\":%d,\"maximized\":%s}\n",
      bounds.left, bounds.top, bounds.width, bounds.height,
      bounds.maximized ? "true" : "false");
  if (len <= 0 || static_cast<size_t>(len) >= sizeof(payload)) {
    return false;
  }
  const std::wstring temp = path + L".tmp";
  HANDLE handle = ::CreateFileW(
      temp.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (handle == INVALID_HANDLE_VALUE) {
    return false;
  }
  DWORD written = 0;
  const bool wrote =
      ::WriteFile(handle, payload, static_cast<DWORD>(len), &written, nullptr) != FALSE &&
      written == static_cast<DWORD>(len);
  ::CloseHandle(handle);
  if (!wrote) {
    ::DeleteFileW(temp.c_str());
    return false;
  }
  if (!::MoveFileExW(temp.c_str(), path.c_str(), MOVEFILE_REPLACE_EXISTING)) {
    ::DeleteFileW(temp.c_str());
    return false;
  }
  return true;
}

class WindowClassRegistrar {
 public:
  ~WindowClassRegistrar() = default;

  static WindowClassRegistrar* GetInstance() {
    if (!instance_) {
      instance_ = new WindowClassRegistrar();
    }
    return instance_;
  }

  const wchar_t* GetWindowClass(bool is_secondary);
  void UnregisterWindowClass(bool is_secondary);

 private:
  WindowClassRegistrar() = default;

  static WindowClassRegistrar* instance_;
  bool main_registered_ = false;
  bool secondary_registered_ = false;
};

WindowClassRegistrar* WindowClassRegistrar::instance_ = nullptr;

const wchar_t* WindowClassRegistrar::GetWindowClass(bool is_secondary) {
  const wchar_t* class_name =
      is_secondary ? keeva::win::kSecondaryWindowClassName
                   : keeva::win::kMainWindowClassName;
  bool& registered = is_secondary ? secondary_registered_ : main_registered_;
  if (!registered) {
    WNDCLASSEXW window_class{};
    window_class.cbSize = sizeof(window_class);
    window_class.hCursor = ::LoadCursor(nullptr, IDC_ARROW);
    window_class.lpszClassName = class_name;
    window_class.style = CS_HREDRAW | CS_VREDRAW;
    window_class.cbClsExtra = 0;
    window_class.cbWndExtra = 0;
    window_class.hInstance = ::GetModuleHandle(nullptr);
    window_class.hIcon = static_cast<HICON>(::LoadImageW(
        window_class.hInstance, MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
        ::GetSystemMetrics(SM_CXICON), ::GetSystemMetrics(SM_CYICON), LR_SHARED));
    window_class.hIconSm = static_cast<HICON>(::LoadImageW(
        window_class.hInstance, MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
        ::GetSystemMetrics(SM_CXSMICON), ::GetSystemMetrics(SM_CYSMICON), LR_SHARED));
    window_class.hbrBackground = 0;
    window_class.lpszMenuName = nullptr;
    window_class.lpfnWndProc = Win32Window::WndProc;
    ::RegisterClassExW(&window_class);
    registered = true;
  }
  return class_name;
}

void WindowClassRegistrar::UnregisterWindowClass(bool is_secondary) {
  const wchar_t* class_name =
      is_secondary ? keeva::win::kSecondaryWindowClassName
                   : keeva::win::kMainWindowClassName;
  bool& registered = is_secondary ? secondary_registered_ : main_registered_;
  if (registered) {
    ::UnregisterClass(class_name, nullptr);
    registered = false;
  }
}

Win32Window::Win32Window(bool is_secondary)
    : is_secondary_window_(is_secondary) {
  if (is_secondary_window_) {
    ++g_active_secondary_window_count;
  } else {
    ++g_active_main_window_count;
  }
}

Win32Window::~Win32Window() {
  if (is_secondary_window_) {
    --g_active_secondary_window_count;
  } else {
    --g_active_main_window_count;
  }
  Destroy();
}

bool Win32Window::Create(const std::wstring& title,
                         const Point& origin,
                         const Size& size,
                         HMONITOR preferred_monitor) {
  Destroy();

  const wchar_t* window_class =
      WindowClassRegistrar::GetInstance()->GetWindowClass(is_secondary_window_);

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
  restore_maximized_ = false;

  std::optional<SavedWindowBounds> saved_bounds;
  if (const auto bounds_path = ResolveBoundsPath()) {
    saved_bounds = LoadSavedWindowBounds(*bounds_path);
  }
  if (saved_bounds.has_value()) {
    RECT saved_rect{
        saved_bounds->left,
        saved_bounds->top,
        saved_bounds->left + saved_bounds->width,
        saved_bounds->top + saved_bounds->height,
    };
    monitor = ::MonitorFromRect(&saved_rect, MONITOR_DEFAULTTONEAREST);
    dpi = FlutterDesktopGetDpiForMonitor(monitor);
    scale_factor = dpi / 96.0;
  }

  MONITORINFO monitor_info{};
  monitor_info.cbSize = sizeof(monitor_info);
  if (::GetMonitorInfoW(monitor, &monitor_info)) {
    const RECT& work = monitor_info.rcWork;
    if (saved_bounds.has_value()) {
      const RECT clamped = ClampWindowRectToWorkArea(
          *saved_bounds, work,
          Scale(static_cast<int>(std::ceil(min_width_)), scale_factor),
          Scale(static_cast<int>(std::ceil(min_height_)), scale_factor));
      x = clamped.left;
      y = clamped.top;
      width = clamped.right - clamped.left;
      height = clamped.bottom - clamped.top;
      restore_maximized_ = saved_bounds->maximized;
    } else {
      const int work_w = work.right - work.left;
      const int work_h = work.bottom - work.top;
      width = std::min(width, work_w);
      height = std::min(height, work_h);
      x = work.left + (work_w - width) / 2;
      y = work.top + (work_h - height) / 2;
    }
  }

  HWND window = ::CreateWindow(
      window_class, title.c_str(), WS_OVERLAPPEDWINDOW,
      x, y, width, height,
      nullptr, nullptr, ::GetModuleHandle(nullptr), this);

  if (!window) {
    return false;
  }

  RefreshWindowIcons();
  ApplyDwmFrameAndTheme(window);
  ::SetWindowPos(
      window, nullptr, 0, 0, 0, 0,
      SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
  ::SetWindowDisplayAffinity(window, WDA_EXCLUDEFROMCAPTURE);

  return OnCreate();
}

bool Win32Window::Show() {
  const int cmd = restore_maximized_ ? SW_SHOWMAXIMIZED : SW_SHOWNORMAL;
  restore_maximized_ = false;
  return ::ShowWindow(window_handle_, cmd) != FALSE;
}

void Win32Window::ActivateWindow() {
  if (window_handle_ == nullptr) {
    return;
  }
  if (::IsIconic(window_handle_)) {
    ::ShowWindow(window_handle_, SW_RESTORE);
  } else if (restore_maximized_) {
    restore_maximized_ = false;
    ::ShowWindow(window_handle_, SW_SHOWMAXIMIZED);
  } else if (!::IsWindowVisible(window_handle_)) {
    ::ShowWindow(window_handle_, SW_SHOW);
  }

  if (::GetForegroundWindow() != window_handle_ &&
      ::SetForegroundWindow(window_handle_) == FALSE) {
    const HWND fg_window = ::GetForegroundWindow();
    const DWORD cur_thread = ::GetCurrentThreadId();
    const DWORD fg_thread =
        fg_window != nullptr ? ::GetWindowThreadProcessId(fg_window, nullptr) : 0;
    bool attached = false;
    if (fg_window != nullptr && fg_thread != 0 && fg_thread != cur_thread &&
        !::IsHungAppWindow(fg_window)) {
      attached = ::AttachThreadInput(fg_thread, cur_thread, TRUE) != FALSE;
    }
    ::BringWindowToTop(window_handle_);
    ::SetForegroundWindow(window_handle_);
    ::SetActiveWindow(window_handle_);
    if (attached) {
      ::AttachThreadInput(fg_thread, cur_thread, FALSE);
    }
  }

  if (::GetForegroundWindow() != window_handle_) {
    // Raise above normal windows when foreground lock or UIPI blocks direct activation.
    ::SetWindowPos(
        window_handle_, HWND_TOPMOST, 0, 0, 0, 0,
        SWP_NOMOVE | SWP_NOSIZE | SWP_SHOWWINDOW);
    ::SetWindowPos(
        window_handle_, HWND_NOTOPMOST, 0, 0, 0, 0,
        SWP_NOMOVE | SWP_NOSIZE | SWP_SHOWWINDOW);
    ::SetForegroundWindow(window_handle_);
  }

  if (::GetForegroundWindow() == window_handle_) {
    ::BringWindowToTop(window_handle_);
    if (child_content_ != nullptr) {
      ::SetFocus(child_content_);
    }
  } else {
    FLASHWINFO flash{};
    flash.cbSize = sizeof(flash);
    flash.hwnd = window_handle_;
    flash.dwFlags = FLASHW_TRAY | FLASHW_TIMERNOFG;
    flash.uCount = 3;
    flash.dwTimeout = 0;
    ::FlashWindowEx(&flash);
  }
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

bool Win32Window::PerformWindowControl(std::string_view action) {
  if (window_handle_ == nullptr) {
    return false;
  }
  if (action == "minimize") {
    ::ShowWindow(window_handle_, SW_MINIMIZE);
    return true;
  }
  if (action == "maximize") {
    PerformTitlebarDoubleClick();
    return true;
  }
  if (action == "close") {
    ::PostMessageW(window_handle_, WM_CLOSE, 0, 0);
    return true;
  }
  return false;
}

WindowChromeInsets Win32Window::ComputeChromeInsets() const {
  WindowChromeInsets insets{};
  insets.top_inset = kImmersiveTitlebarHeight;
  insets.extends_into_titlebar = true;
  insets.control_y = 0.0;
  insets.control_height = kImmersiveTitlebarHeight;
  if (window_handle_ == nullptr) {
    insets.is_maximized = false;
    insets.control_x = 0.0;
    insets.control_width = kImmersiveControlsWidth;
    return insets;
  }
  insets.is_maximized = ::IsZoomed(window_handle_) != FALSE;
  RECT rect{};
  ::GetClientRect(window_handle_, &rect);
  const UINT dpi = GetEffectiveDpi(window_handle_);
  const double scale = dpi / 96.0;
  const double logical_w = std::max(0.0, (rect.right - rect.left) / scale);
  const double controls_w = std::min(kImmersiveControlsWidth, logical_w);
  insets.control_x = std::max(0.0, logical_w - controls_w);
  insets.control_width = controls_w;
  return insets;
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
    const UINT dpi = GetEffectiveDpi(window_handle_);
    const double scale = dpi / 96.0;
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

LRESULT CALLBACK Win32Window::ChildHitTestSubclassProc(
    HWND hwnd,
    UINT message,
    WPARAM wparam,
    LPARAM lparam,
    UINT_PTR subclass_id,
    DWORD_PTR ref_data) noexcept {
  auto* parent = reinterpret_cast<Win32Window*>(ref_data);
  if (message == WM_NCHITTEST && parent != nullptr &&
      parent->window_handle_ != nullptr && !::IsZoomed(parent->window_handle_)) {
    POINT pt{CursorX(lparam), CursorY(lparam)};
    if (::ScreenToClient(parent->window_handle_, &pt)) {
      const int top_border = TopResizeBorderPx(parent->window_handle_);
      if (pt.y >= 0 && pt.y < top_border) {
        return HTTRANSPARENT;
      }
    }
  } else if (message == WM_NCDESTROY) {
    ::RemoveWindowSubclass(hwnd, ChildHitTestSubclassProc, subclass_id);
    if (parent != nullptr) {
      parent->child_subclassed_ = false;
    }
  }
  return ::DefSubclassProc(hwnd, message, wparam, lparam);
}

LRESULT Win32Window::MessageHandler(HWND hwnd,
                                    UINT const message,
                                    WPARAM const wparam,
                                    LPARAM const lparam) noexcept {
  switch (message) {
    case WM_DESTROY:
      PersistCurrentBounds(hwnd);
      DetachChildSubclass();
      child_content_ = nullptr;
      OnDestroy();
      ReleaseWindowIcons();
      window_handle_ = nullptr;
      if ((is_secondary_window_ ? g_active_secondary_window_count
                                : g_active_main_window_count) == 0) {
        WindowClassRegistrar::GetInstance()->UnregisterWindowClass(is_secondary_window_);
      }
      if (quit_on_close_) {
        ::PostQuitMessage(0);
      }
      return 0;

    case WM_NCCALCSIZE:
      if (::IsIconic(hwnd)) {
        break;
      }
      if (wparam == TRUE) {
        auto* params = reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam);
        const UINT dpi = GetEffectiveDpi(hwnd);
        const int frame_x =
            ::GetSystemMetricsForDpi(SM_CXFRAME, dpi) +
            ::GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
        const int frame_y =
            ::GetSystemMetricsForDpi(SM_CYFRAME, dpi) +
            ::GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
        params->rgrc[0].left += frame_x;
        params->rgrc[0].right -= frame_x;
        params->rgrc[0].bottom -= frame_y;
        if (::IsZoomed(hwnd)) {
          params->rgrc[0].top += frame_y;
        }
        return 0;
      }
      break;

    case WM_NCHITTEST:
      if (!::IsZoomed(hwnd)) {
        POINT pt{CursorX(lparam), CursorY(lparam)};
        if (::ScreenToClient(hwnd, &pt)) {
          const int top_border = TopResizeBorderPx(hwnd);
          if (pt.y >= 0 && pt.y < top_border) {
            const UINT dpi = GetEffectiveDpi(hwnd);
            const int frame_x =
                ::GetSystemMetricsForDpi(SM_CXFRAME, dpi) +
                ::GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
            RECT client{};
            ::GetClientRect(hwnd, &client);
            if (pt.x < frame_x) {
              return HTTOPLEFT;
            }
            if (pt.x >= client.right - frame_x) {
              return HTTOPRIGHT;
            }
            return HTTOP;
          }
        }
      }
      break;

    case WM_GETMINMAXINFO: {
      auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
      const UINT dpi = GetEffectiveDpi(hwnd);
      const double scale = dpi / 96.0;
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
      RefreshWindowIcons();
      OnDpiChanged();
      OnChromeInsetsChanged();
      return 0;
    }

    case WM_SIZE: {
      if (wparam == SIZE_MINIMIZED) {
        return 0;
      }
      RECT rect = GetClientArea();
      if (child_content_ != nullptr) {
        ::MoveWindow(child_content_, rect.left, rect.top, rect.right - rect.left,
                     rect.bottom - rect.top, TRUE);
      }
      OnChromeInsetsChanged();
      return 0;
    }

    case WM_ACTIVATE:
      if (ShouldFocusChildOnActivate(
              wparam, ::IsWindowVisible(hwnd) != FALSE, child_content_)) {
        ::SetFocus(child_content_);
        return 0;
      }
      break;

    case WM_DWMCOMPOSITIONCHANGED:
      ApplyDwmFrameAndTheme(hwnd);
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
  DetachChildSubclass();
  if (window_handle_ != nullptr) {
    ::DestroyWindow(window_handle_);
    window_handle_ = nullptr;
  }
  ReleaseWindowIcons();
  if ((is_secondary_window_ ? g_active_secondary_window_count
                            : g_active_main_window_count) == 0) {
    WindowClassRegistrar::GetInstance()->UnregisterWindowClass(is_secondary_window_);
  }
}

void Win32Window::DetachChildSubclass() {
  if (child_subclassed_ && child_content_ != nullptr) {
    ::RemoveWindowSubclass(child_content_, ChildHitTestSubclassProc, kChildHitTestSubclassId);
    child_subclassed_ = false;
  }
}

Win32Window* Win32Window::GetThisFromHandle(HWND const window) noexcept {
  return reinterpret_cast<Win32Window*>(
      ::GetWindowLongPtr(window, GWLP_USERDATA));
}

void Win32Window::SetChildContent(HWND content) {
  DetachChildSubclass();
  child_content_ = content;
  ::SetParent(content, window_handle_);
  if (content != nullptr) {
    child_subclassed_ = ::SetWindowSubclass(
        content, ChildHitTestSubclassProc, kChildHitTestSubclassId,
        reinterpret_cast<DWORD_PTR>(this)) != FALSE;
  }
  RECT frame = GetClientArea();

  const int child_width = frame.right - frame.left;
  const int child_height = frame.bottom - frame.top;
  ::MoveWindow(content, frame.left, frame.top, child_width, child_height, true);

  // Flutter 的 message-only 视图创建时沿用主显示器 DPR；跨 DPI 显示器重挂到宿主后，
  // 需主动刷新 DPI 并重新发送尺寸，否则 Flutter 逻辑坐标与宿主原生坐标会错位。
  const UINT dpi = GetEffectiveDpi(window_handle_);
  ::SendMessageW(content, WM_DPICHANGED_BEFOREPARENT, MAKEWPARAM(dpi, dpi), 0);
  ::SendMessageW(content, WM_SIZE, SIZE_RESTORED,
                 MAKELPARAM(child_width, child_height));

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

void Win32Window::SetPersistenceKey(std::string key) {
  persistence_key_ = IsSafePersistenceKey(key) ? std::move(key) : std::string();
}

std::optional<std::wstring> Win32Window::ResolveBoundsPath() const {
  if (!IsSafePersistenceKey(persistence_key_)) {
    return std::nullopt;
  }
  auto dir = keeva::win::ApplicationSupportDirectory();
  if (!dir.ok()) {
    return std::nullopt;
  }
  auto wide_dir = Utf16FromUtf8(*dir.value);
  auto wide_key = Utf16FromUtf8(persistence_key_);
  if (!wide_dir || !wide_key) {
    return std::nullopt;
  }
  return *wide_dir + L"\\window_bounds_" + *wide_key + L".json";
}

void Win32Window::PersistCurrentBounds(HWND hwnd) const {
  if (hwnd == nullptr) {
    return;
  }
  const auto path = ResolveBoundsPath();
  if (!path.has_value()) {
    return;
  }
  WINDOWPLACEMENT wp{};
  wp.length = sizeof(wp);
  if (!::GetWindowPlacement(hwnd, &wp)) {
    return;
  }
  const RECT& normal = wp.rcNormalPosition;
  const int width = normal.right - normal.left;
  const int height = normal.bottom - normal.top;
  if (width <= 0 || height <= 0) {
    return;
  }
  SavedWindowBounds bounds{
      normal.left,
      normal.top,
      width,
      height,
      wp.showCmd == SW_SHOWMAXIMIZED || ::IsZoomed(hwnd) != FALSE,
  };
  SaveWindowBounds(*path, bounds);
}

bool Win32Window::OnCreate() {
  return true;
}

void Win32Window::OnDestroy() {}

void Win32Window::OnChromeInsetsChanged() {}

void Win32Window::OnDpiChanged() {}

void Win32Window::RefreshWindowIcons() {
  if (window_handle_ == nullptr) {
    return;
  }
  const UINT dpi = GetEffectiveDpi(window_handle_);
  const HINSTANCE instance = ::GetModuleHandleW(nullptr);
  HICON large = static_cast<HICON>(::LoadImageW(
      instance, MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
      ::GetSystemMetricsForDpi(SM_CXICON, dpi),
      ::GetSystemMetricsForDpi(SM_CYICON, dpi), 0));
  if (large != nullptr) {
    ::SendMessageW(window_handle_, WM_SETICON, ICON_BIG,
                   reinterpret_cast<LPARAM>(large));
    if (large_icon_ != nullptr) {
      ::DestroyIcon(large_icon_);
    }
    large_icon_ = large;
  } else if (large_icon_ == nullptr) {
    ::SendMessageW(window_handle_, WM_SETICON, ICON_BIG,
                   reinterpret_cast<LPARAM>(::LoadIconW(nullptr, IDI_APPLICATION)));
  }
  HICON small_icon = static_cast<HICON>(::LoadImageW(
      instance, MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
      ::GetSystemMetricsForDpi(SM_CXSMICON, dpi),
      ::GetSystemMetricsForDpi(SM_CYSMICON, dpi), 0));
  if (small_icon != nullptr) {
    ::SendMessageW(window_handle_, WM_SETICON, ICON_SMALL,
                   reinterpret_cast<LPARAM>(small_icon));
    if (small_icon_ != nullptr) {
      ::DestroyIcon(small_icon_);
    }
    small_icon_ = small_icon;
  } else if (small_icon_ == nullptr) {
    ::SendMessageW(window_handle_, WM_SETICON, ICON_SMALL,
                   reinterpret_cast<LPARAM>(::LoadIconW(nullptr, IDI_APPLICATION)));
  }
}

void Win32Window::ReleaseWindowIcons() {
  if (large_icon_ != nullptr) {
    ::DestroyIcon(large_icon_);
    large_icon_ = nullptr;
  }
  if (small_icon_ != nullptr) {
    ::DestroyIcon(small_icon_);
    small_icon_ = nullptr;
  }
}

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

void Win32Window::ApplyDwmFrameAndTheme(HWND window) {
  const MARGINS margins = {0, 0, 1, 0};
  ::DwmExtendFrameIntoClientArea(window, &margins);
  const DWORD corner = kDwmWindowCornerRound;
  ::DwmSetWindowAttribute(window, DWMWA_WINDOW_CORNER_PREFERENCE, &corner, sizeof(corner));
  if (presentation_argb_.has_value()) {
    ApplyDwmPresentation(window);
  } else {
    UpdateTheme(window);
  }
}

void Win32Window::ApplyDwmPresentation(HWND window) {
  if (!presentation_argb_.has_value()) {
    return;
  }
  const uint32_t argb = *presentation_argb_;
  const BOOL dark = IsDarkArgb(argb) ? TRUE : FALSE;
  ::DwmSetWindowAttribute(window, DWMWA_USE_IMMERSIVE_DARK_MODE, &dark, sizeof(dark));
}
