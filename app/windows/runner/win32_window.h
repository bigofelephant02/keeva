#ifndef RUNNER_WIN32_WINDOW_H_
#define RUNNER_WIN32_WINDOW_H_

#include <windows.h>

#include <cstdint>
#include <optional>
#include <string>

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

  Win32Window();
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
  RECT GetClientArea() const;

  void ActivateWindow();
  void HideWindow();
  bool IsVisible() const;
  bool IsMinimized() const;
  void RestoreWindow(bool visible, bool minimized);
  void StartWindowDrag();
  void PerformTitlebarDoubleClick();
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
  void AllowCloseAndDestroy();
  bool closing_approved() const { return closing_approved_; }

 private:
  friend class WindowClassRegistrar;

  static LRESULT CALLBACK WndProc(HWND const window,
                                  UINT const message,
                                  WPARAM const wparam,
                                  LPARAM const lparam) noexcept;
  static Win32Window* GetThisFromHandle(HWND const window) noexcept;
  static void UpdateTheme(HWND const window);
  void ApplyDwmPresentation(HWND window);

  bool quit_on_close_ = false;
  bool closing_approved_ = false;
  double min_width_ = 320.0;
  double min_height_ = 240.0;
  std::optional<uint32_t> presentation_argb_;
  HWND window_handle_ = nullptr;
  HWND child_content_ = nullptr;
};

#endif  // RUNNER_WIN32_WINDOW_H_
