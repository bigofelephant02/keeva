#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <cstdint>
#include <functional>
#include <optional>
#include <string>
#include <tuple>

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>

#include <memory>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  std::function<bool(UINT, WPARAM)> clipboard_events_;
  std::function<bool()> revoke_clipboard_;
  bool session_notifications_ = false;
  bool listening_for_lock_ = false;
  std::optional<bool> pending_lock_receipt_;
  void PublishSystemLockReceipt();
  void RequestClose();
  bool PostApprovedClose();
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  bool workspace_ready_ = false;
  std::optional<std::tuple<std::string, int64_t, int64_t>> close_context_;
  uint64_t close_generation_ = 0;
  std::optional<uint64_t> close_approved_;
  bool close_pending_ = false;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
