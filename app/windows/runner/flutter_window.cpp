#include "flutter_window.h"

#include <shellapi.h>
#include <wtsapi32.h>

#include <optional>
#include <vector>

#include "flutter/generated_plugin_registrant.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  platform_channel_ = std::make_unique<keelune::win::PlatformChannel>(
      flutter_controller_->engine()->messenger(), this);

  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  const HWND hwnd = GetHandle();
  if (hwnd != nullptr) {
    ::DragAcceptFiles(hwnd, TRUE);
    wts_registered_ = ::WTSRegisterSessionNotification(hwnd, NOTIFY_FOR_THIS_SESSION) != FALSE;
  }

  flutter_controller_->engine()->SetNextFrameCallback([this]() {
    this->Show();
  });
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  const HWND hwnd = GetHandle();
  if (wts_registered_ && hwnd != nullptr) {
    ::WTSUnRegisterSessionNotification(hwnd);
    wts_registered_ = false;
  }
  if (platform_channel_) {
    platform_channel_->Shutdown();
    platform_channel_.reset();
  }
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

HWND FlutterWindow::GetWindowHandle() const {
  return GetHandle();
}

void FlutterWindow::ActivateMainWindow() {
  ActivateWindow();
}

void FlutterWindow::HideMainWindow() {
  HideWindow();
}

void FlutterWindow::StartWindowDrag() {
  Win32Window::StartWindowDrag();
}

void FlutterWindow::PerformTitlebarDoubleClick() {
  Win32Window::PerformTitlebarDoubleClick();
}

void FlutterWindow::ApplyWindowPresentation(
    const std::optional<std::wstring>& title,
    std::optional<double> min_width,
    std::optional<double> min_height,
    std::optional<uint32_t> background_argb) {
  ApplyPresentation(title, min_width, min_height, background_argb);
}

void FlutterWindow::CompleteApprovedClose() {
  AllowCloseAndDestroy();
}

void FlutterWindow::HandleFileDrop(HDROP drop) {
  if (!platform_channel_ || drop == nullptr) {
    if (drop != nullptr) {
      ::DragFinish(drop);
    }
    return;
  }
  const UINT count = ::DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
  for (UINT i = 0; i < count; ++i) {
    const UINT len = ::DragQueryFileW(drop, i, nullptr, 0);
    if (len == 0) {
      continue;
    }
    std::wstring path(len + 1, L'\0');
    if (::DragQueryFileW(drop, i, path.data(), len + 1) == len) {
      path.resize(len);
      platform_channel_->ReceiveFileDrop(std::move(path));
    }
  }
  ::DragFinish(drop);
}

LRESULT FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                                      WPARAM const wparam,
                                      LPARAM const lparam) noexcept {
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam, lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case keelune::win::kWmChannelCallback:
      if (platform_channel_) {
        platform_channel_->DrainPostedCallbacks();
      }
      return 0;

    case keelune::win::kWmApprovedClose:
      if (platform_channel_) {
        platform_channel_->OnApprovedCloseMessage();
      }
      return 0;

    case WM_TIMER:
      if (wparam == keelune::win::kTerminationDrainTimerId && platform_channel_) {
        platform_channel_->OnTerminationDrainTimeout();
        return 0;
      }
      break;

    case WM_CLOSE:
      if (!closing_approved() && platform_channel_) {
        platform_channel_->BeginCloseCoordination("window");
        return 0;
      }
      break;

    case WM_WTSSESSION_CHANGE:
      if (wparam == WTS_SESSION_LOCK && platform_channel_) {
        platform_channel_->EmitSystemEvent("screenLocked");
      }
      return 0;

    case WM_POWERBROADCAST:
      if (platform_channel_) {
        if (wparam == PBT_APMSUSPEND) {
          platform_channel_->EmitSystemEvent("willSleep");
        } else if (wparam == PBT_APMRESUMEAUTOMATIC || wparam == PBT_APMRESUMESUSPEND) {
          platform_channel_->EmitSystemEvent("didWake");
        }
      }
      return TRUE;

    case WM_ACTIVATEAPP:
      if (platform_channel_) {
        platform_channel_->EmitSystemEvent(wparam != FALSE ? "appActivated" : "appDeactivated");
      }
      break;

    case WM_DROPFILES:
      HandleFileDrop(reinterpret_cast<HDROP>(wparam));
      return 0;

    case WM_FONTCHANGE:
      if (flutter_controller_ && flutter_controller_->engine()) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
