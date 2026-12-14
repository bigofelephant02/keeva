#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter_windows.h>

#include <memory>
#include <string>

#include "platform_channel.h"
#include "tray_icon.h"
#include "view_controller_ptr.h"
#include "web_auth.h"
#include "win32_window.h"

namespace keeva::win {
class WindowManager;
}

class FlutterWindow : public Win32Window, public keeva::win::PlatformWindowHost {
 public:
  FlutterWindow(
      const flutter::DartProject& project,
      std::wstring data_dir,
      keeva::win::WindowManager* window_manager);
  virtual ~FlutterWindow();

  keeva::win::PlatformChannel* channel() const { return platform_channel_.get(); }
  void SuppressNextFrameShow() { suppress_show_ = true; }
  void ClearTrayIcon() { tray_icon_.Remove(); }
  FlutterDesktopEngineRef engine_ref() const { return engine_; }

  HWND GetWindowHandle() const override;
  bool IsSecondaryWindow() const override { return false; }
  void ActivateMainWindow() override;
  void HideMainWindow() override;
  void StartWindowDrag() override;
  void PerformTitlebarDoubleClick() override;
  bool PerformWindowControl(std::string_view action) override;
  WindowChromeInsets GetWindowChromeInsets() const override;
  void ApplyWindowPresentation(
      const std::optional<std::wstring>& title,
      std::optional<double> min_width,
      std::optional<double> min_height,
      std::optional<uint32_t> background_argb) override;
  void CompleteApprovedClose() override;
  void RequestSecondaryClose() override;
  bool SetStatusItem(std::optional<keeva::win::TrayItemPresentation> presentation) override;
  void StartWebAuth(
      std::string_view auth_url,
      std::string_view callback_scheme,
      std::function<void(keeva::win::WebAuthOutcome)> completion) override;
  void CancelActiveWebAuth() override;
  keeva::win::WindowManager* GetWindowManager() const override { return window_manager_; }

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
  keeva::win::WindowManager* window_manager_ = nullptr;
  bool suppress_show_ = false;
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
  keeva::win::TrayIconController tray_icon_;
  keeva::win::WebAuthController web_auth_;
  bool wts_registered_ = false;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
