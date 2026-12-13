#include "secondary_window.h"

#include <utility>

#include "platform_channel.h"
#include "window_manager.h"

// Flutter 3.50.1 internal ABI: this controller does not own the engine.
// engine/src/flutter/shell/platform/windows/flutter_windows_internal.h
extern "C" {
typedef struct {
  int width;
  int height;
} FlutterDesktopViewControllerProperties;
FLUTTER_EXPORT FlutterDesktopViewControllerRef FlutterDesktopEngineCreateViewController(
    FlutterDesktopEngineRef engine, const FlutterDesktopViewControllerProperties* properties);
}

SecondaryFlutterWindow::SecondaryFlutterWindow(
    FlutterDesktopEngineRef engine, std::string window_id, keelune::win::WindowManager* manager)
    : Win32Window(true), engine_(engine), window_id_(std::move(window_id)), manager_(manager) {}

SecondaryFlutterWindow::~SecondaryFlutterWindow() {
  Destroy();
}

bool SecondaryFlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate() || engine_ == nullptr) {
    return false;
  }
  const RECT frame = GetClientArea();
  const FlutterDesktopViewControllerProperties properties{
      frame.right - frame.left, frame.bottom - frame.top};
  controller_ = FlutterDesktopEngineCreateViewController(engine_, &properties);
  if (controller_ == nullptr) {
    return false;
  }
  const auto view = FlutterDesktopViewControllerGetView(controller_);
  if (view == nullptr) {
    FlutterDesktopViewControllerDestroy(controller_);
    controller_ = nullptr;
    return false;
  }
  view_id_ = FlutterDesktopViewControllerGetViewId(controller_);
  SetChildContent(FlutterDesktopViewGetHWND(view));
  FlutterDesktopViewControllerForceRedraw(controller_);
  return true;
}

void SecondaryFlutterWindow::ShowIfAllowed() {
  if (!suppress_show_ && !closing_approved()) {
    ActivateWindow();
  }
}

void SecondaryFlutterWindow::OnDestroy() {
  suppress_show_ = true;
  if (controller_ != nullptr) {
    FlutterDesktopViewControllerDestroy(controller_);
    controller_ = nullptr;
  }
  engine_ = nullptr;
  if (manager_ != nullptr) {
    manager_->OnSecondaryWindowDestroyed(window_id_, this);
  }
  Win32Window::OnDestroy();
}

void SecondaryFlutterWindow::OnChromeInsetsChanged() {
  if (manager_ != nullptr) {
    manager_->NotifySecondaryInsetsChanged(window_id_);
  }
}

LRESULT SecondaryFlutterWindow::MessageHandler(
    HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) noexcept {
  if (message == WM_DESTROY) {
    return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
  }
  if (message == keelune::win::kWmApprovedClose) {
    CompleteApprovedClose();
    return 0;
  }
  if (message == WM_CLOSE && !closing_approved()) {
    if (manager_ != nullptr) {
      manager_->RequestSecondaryClose(window_id_);
    }
    return 0;
  }
  if (message == WM_SIZE && wparam == SIZE_MINIMIZED) {
    return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
  }
  LRESULT result = 0;
  if (controller_ != nullptr && FlutterDesktopViewControllerHandleTopLevelWindowProc(
          controller_, hwnd, message, wparam, lparam, &result) &&
      message != WM_DPICHANGED && message != WM_NCCALCSIZE) {
    return result;
  }
  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
