#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>

#include <memory>

#include "platform_channel.h"
#include "win32_window.h"

class FlutterWindow : public Win32Window, public keelune::win::PlatformWindowHost {
 public:
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

  HWND GetWindowHandle() const override;
  void ActivateMainWindow() override;
  void HideMainWindow() override;
  void StartWindowDrag() override;
  void PerformTitlebarDoubleClick() override;
  void ApplyWindowPresentation(
      const std::optional<std::wstring>& title,
      std::optional<double> min_width,
      std::optional<double> min_height,
      std::optional<uint32_t> background_argb) override;
  void CompleteApprovedClose() override;

 protected:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  void HandleFileDrop(HDROP drop);

  flutter::DartProject project_;
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  std::unique_ptr<keelune::win::PlatformChannel> platform_channel_;
  bool wts_registered_ = false;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
