#ifndef RUNNER_WIN32_WINDOW_H_
#define RUNNER_WIN32_WINDOW_H_

#include <windows.h>

#include <cstdint>
#include <optional>
#include <string>
#include <string_view>

struct WindowChromeInsets {
  double top_inset = 32.0;
  bool extends_into_titlebar = true;
  bool is_maximized = false;
  double control_x = 0.0;
  double control_y = 0.0;
  double control_width = 138.0;
  double control_height = 32.0;

  bool operator==(const WindowChromeInsets& other) const {
    return top_inset == other.top_inset &&
           extends_into_titlebar == other.extends_into_titlebar &&
           is_maximized == other.is_maximized &&
           control_x == other.control_x &&
           control_y == other.control_y &&
           control_width == other.control_width &&
           control_height == other.control_height;
  }

  bool operator!=(const WindowChromeInsets& other) const {
    return !(*this == other);
  }
};

struct SavedWindowBounds {
  int left = 0;
  int top = 0;
  int width = 0;
  int height = 0;
  bool maximized = false;
};

RECT ClampWindowRectToWorkArea(
    const SavedWindowBounds& bounds,
    const RECT& work_area,
    int min_width,
    int min_height);
std::optional<SavedWindowBounds> LoadSavedWindowBounds(const std::wstring& path);
bool SaveWindowBounds(const std::wstring& path, const SavedWindowBounds& bounds);

class Win32Window {
 public:
  struct Point {
    unsigned int x;
    unsigned int y;
    Point(unsigned int x, unsigned int y) : x(x), y(y) {}
  };

  struct Size {
    unsigned int width;
    unsigned int height;
    Size(unsigned int width, unsigned int height)
        : width(width), height(height) {}
  };

  explicit Win32Window(bool is_secondary = false);
  virtual ~Win32Window();

  bool Create(const std::wstring& title,
              const Point& origin,
              const Size& size,
              HMONITOR preferred_monitor = nullptr);
  bool Show();
  void Destroy();
  void SetChildContent(HWND content);
  HWND GetHandle() const;
  void SetQuitOnClose(bool quit_on_close);
  void SetPersistenceKey(std::string key);
  RECT GetClientArea() const;

  void ActivateWindow();
  void HideWindow();
  bool IsVisible() const;
  bool IsMinimized() const;
  void RestoreWindow(bool visible, bool minimized);
  void StartWindowDrag();
  void PerformTitlebarDoubleClick();
  bool PerformWindowControl(std::string_view action);
  WindowChromeInsets ComputeChromeInsets() const;
  void ApplyPresentation(
      const std::optional<std::wstring>& title,
      std::optional<double> min_width,
      std::optional<double> min_height,
      std::optional<uint32_t> background_argb);

 protected:
  virtual LRESULT MessageHandler(HWND window,
                                 UINT const message,
                                 WPARAM const wparam,
                                 LPARAM const lparam) noexcept;
  virtual bool OnCreate();
  virtual void OnDestroy();
  virtual void OnChromeInsetsChanged();
  virtual void OnDpiChanged();
  void DetachChildSubclass();
  void AllowCloseAndDestroy();
  bool closing_approved() const { return closing_approved_; }

 private:
  friend class WindowClassRegistrar;

  static LRESULT CALLBACK WndProc(HWND const window,
                                  UINT const message,
                                  WPARAM const wparam,
                                  LPARAM const lparam) noexcept;
  static LRESULT CALLBACK ChildHitTestSubclassProc(HWND hwnd,
                                                   UINT message,
                                                   WPARAM wparam,
                                                   LPARAM lparam,
                                                   UINT_PTR subclass_id,
                                                   DWORD_PTR ref_data) noexcept;
  static Win32Window* GetThisFromHandle(HWND const window) noexcept;
  static void UpdateTheme(HWND const window);
  void ApplyDwmFrameAndTheme(HWND window);
  void ApplyDwmPresentation(HWND window);
  void RefreshWindowIcons();
  void ReleaseWindowIcons();
  void PersistCurrentBounds(HWND hwnd) const;
  std::optional<std::wstring> ResolveBoundsPath() const;

  bool is_secondary_window_ = false;
  bool quit_on_close_ = false;
  bool closing_approved_ = false;
  bool child_subclassed_ = false;
  bool restore_maximized_ = false;
  std::string persistence_key_;
  double min_width_ = 320.0;
  double min_height_ = 240.0;
  std::optional<uint32_t> presentation_argb_;
  HWND window_handle_ = nullptr;
  HWND child_content_ = nullptr;
  HICON large_icon_ = nullptr;
  HICON small_icon_ = nullptr;
};

#endif  // RUNNER_WIN32_WINDOW_H_
