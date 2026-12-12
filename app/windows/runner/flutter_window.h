#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>

#include <memory>
#include <string>

#include "platform_channel.h"
#include "tray_icon.h"
#include "web_auth.h"
#include "win32_window.h"

namespace keelune::win {
class WindowManager;
}

class FlutterWindow : public Win32Window, public keelune::win::PlatformWindowHost {
 public:
  FlutterWindow(
      const flutter::DartProject& project,
      std::string window_id,
      bool is_secondary,
      keelune::win::WindowManager* window_manager);
  virtual ~FlutterWindow();

  keelune::win::PlatformChannel* channel() const { return platform_channel_.get(); }
  void SuppressNextFrameShow() { suppress_show_ = true; }
  void ClearTrayIcon() { tray_icon_.Remove(); }

  HWND GetWindowHandle() const override;
  bool IsSecondaryWindow() const override { return is_secondary_; }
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
  bool SetStatusItem(std::optional<keelune::win::TrayItemPresentation> presentation) override;
  void StartWebAuth(
      std::string_view auth_url,
      std::string_view callback_scheme,
      std::function<void(keelune::win::WebAuthOutcome)> completion) override;
  void CancelActiveWebAuth() override;
  keelune::win::WindowManager* GetWindowManager() const override { return window_manager_; }

 protected:
  bool OnCreate() override;
  void OnDestroy() override;
  void OnChromeInsetsChanged() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  void HandleFileDrop(HDROP drop);

  flutter::DartProject project_;
  std::string window_id_;
  bool is_secondary_ = false;
  keelune::win::WindowManager* window_manager_ = nullptr;
  bool suppress_show_ = false;
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  std::unique_ptr<keelune::win::PlatformChannel> platform_channel_;
  keelune::win::TrayIconController tray_icon_;
  keelune::win::WebAuthController web_auth_;
  bool wts_registered_ = false;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
