#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter_windows.h>

#include <memory>
#include <optional>
#include <string>

#include "platform_channel.h"
#include "view_controller_ptr.h"
#include "win32_window.h"

namespace keeva::win {
class AppHost;
class WindowManager;
}

class FlutterWindow : public Win32Window, public keeva::win::PlatformWindowHost {
 public:
  FlutterWindow(
      const flutter::DartProject& project,
      std::wstring data_dir,
      keeva::win::AppHost* app_host);
  virtual ~FlutterWindow();

  keeva::win::PlatformChannel* channel() const { return platform_channel_.get(); }
  void SuppressNextFrameShow();
  void CompleteApprovedClose() { AllowCloseAndDestroy(); }

  HWND GetWindowHandle() const override;
  void ActivateWindow() override;
  void StartWindowDrag() override;
  void PerformTitlebarDoubleClick() override;
  bool PerformWindowControl(std::string_view action) override;
  WindowChromeInsets GetWindowChromeInsets() const override;
  void ApplyWindowPresentation(
      const std::optional<std::wstring>& title,
      std::optional<double> min_width,
      std::optional<double> min_height,
      std::optional<uint32_t> background_argb) override;
  void RequestClose() override;
  keeva::win::WindowManager* GetWindowManager() const override;
  void NotifyUiAttached(const std::string& window_id, bool attached) override;

 protected:
  bool OnCreate() override;
  void OnDestroy() override;
  void OnChromeInsetsChanged() override;
  void OnDpiChanged() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  void HandleFileDrop(HDROP drop);

  flutter::DartProject project_;
  std::wstring data_dir_;
  keeva::win::AppHost* app_host_ = nullptr;
  struct FrameShowState {
    FlutterWindow* owner;
    bool alive = true;
  };
  FlutterDesktopEngineRef engine_ = nullptr;
  keeva::win::ViewControllerPtr controller_;
  std::shared_ptr<FrameShowState> frame_show_state_ =
      std::make_shared<FrameShowState>(FrameShowState{this});
  std::unique_ptr<std::shared_ptr<FrameShowState>> frame_callback_context_;
  std::unique_ptr<keeva::win::PlatformChannel> platform_channel_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
