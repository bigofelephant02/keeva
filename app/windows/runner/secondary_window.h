#ifndef RUNNER_SECONDARY_WINDOW_H_
#define RUNNER_SECONDARY_WINDOW_H_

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

// Secondary desktop window hosting its own independent FlutterEngine (Option 1A).
class SecondaryFlutterWindow : public Win32Window, public keeva::win::PlatformWindowHost {
 public:
  SecondaryFlutterWindow(
      std::wstring data_dir,
      std::string window_id,
      std::string entrypoint,
      std::optional<std::string> initial_argument,
      keeva::win::WindowManager* manager,
      keeva::win::AppHost* app_host);
  ~SecondaryFlutterWindow() override;

  const std::string& window_id() const { return window_id_; }
  keeva::win::PlatformChannel* channel() const { return platform_channel_.get(); }
  void SuppressNextFrameShow() { suppress_show_ = true; }
  void ShowIfAllowed();
  void DeliverArgument(std::string argument);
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
  keeva::win::WindowManager* GetWindowManager() const override { return manager_; }
  void NotifyUiAttached(const std::string& window_id, bool attached) override;

 protected:
  bool OnCreate() override;
  void OnDestroy() override;
  void OnChromeInsetsChanged() override;
  LRESULT MessageHandler(HWND hwnd, UINT message, WPARAM wparam,
                         LPARAM lparam) noexcept override;

 private:
  struct FrameShowState {
    SecondaryFlutterWindow* owner;
    bool alive = true;
  };

  std::wstring data_dir_;
  std::string window_id_;
  std::string entrypoint_;
  std::optional<std::string> initial_argument_;
  keeva::win::WindowManager* manager_ = nullptr;
  keeva::win::AppHost* app_host_ = nullptr;
  FlutterDesktopEngineRef engine_ = nullptr;
  keeva::win::ViewControllerPtr controller_;
  std::shared_ptr<FrameShowState> frame_show_state_ =
      std::make_shared<FrameShowState>(FrameShowState{this});
  std::unique_ptr<std::shared_ptr<FrameShowState>> frame_callback_context_;
  std::unique_ptr<keeva::win::PlatformChannel> platform_channel_;
  bool suppress_show_ = false;
};

#endif  // RUNNER_SECONDARY_WINDOW_H_
