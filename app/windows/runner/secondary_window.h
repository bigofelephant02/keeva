#ifndef RUNNER_SECONDARY_WINDOW_H_
#define RUNNER_SECONDARY_WINDOW_H_

#include <flutter_windows.h>

#include <string>

#include "view_controller_ptr.h"
#include "win32_window.h"

namespace keelune::win {
class WindowManager;
}

class SecondaryFlutterWindow : public Win32Window {
 public:
  SecondaryFlutterWindow(FlutterDesktopEngineRef engine, std::string window_id,
                         keelune::win::WindowManager* manager);
  ~SecondaryFlutterWindow() override;

  int64_t view_id() const { return view_id_; }
  const std::string& window_id() const { return window_id_; }
  void SuppressNextFrameShow() { suppress_show_ = true; }
  void ShowIfAllowed();
  void CompleteApprovedClose() { AllowCloseAndDestroy(); }

 protected:
  bool OnCreate() override;
  void OnDestroy() override;
  void OnChromeInsetsChanged() override;
  LRESULT MessageHandler(HWND hwnd, UINT message, WPARAM wparam,
                         LPARAM lparam) noexcept override;

 private:
  FlutterDesktopEngineRef engine_;
  keelune::win::ViewControllerPtr controller_;
  int64_t view_id_ = -1;
  std::string window_id_;
  keelune::win::WindowManager* manager_;
  bool suppress_show_ = false;
};

#endif  // RUNNER_SECONDARY_WINDOW_H_
