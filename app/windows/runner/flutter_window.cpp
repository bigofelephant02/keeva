#include "flutter_window.h"

#include <shellapi.h>
#include <wtsapi32.h>

#include <optional>
#include <utility>
#include <vector>

#include "flutter/generated_plugin_registrant.h"
#include "single_instance.h"
#include "utils.h"
#include "window_manager.h"

FlutterWindow::FlutterWindow(
    const flutter::DartProject& project,
    std::string window_id,
    bool is_secondary,
    keelune::win::WindowManager* window_manager)
    : Win32Window(is_secondary),
      project_(project),
      window_id_(std::move(window_id)),
      is_secondary_(is_secondary),
      window_manager_(window_manager) {}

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
  if (!is_secondary_ && hwnd != nullptr) {
    ::DragAcceptFiles(hwnd, TRUE);
    wts_registered_ = ::WTSRegisterSessionNotification(hwnd, NOTIFY_FOR_THIS_SESSION) != FALSE;
    tray_icon_.Attach(
        hwnd,
        keelune::win::kWmTrayIcon,
        [this](const std::string& reference) {
          if (platform_channel_) {
            platform_channel_->EmitMenuSelected(reference);
          }
        },
        [this]() {
          return !platform_channel_ || platform_channel_->IsUiBlockedForTray();
        });
    web_auth_.AttachTimers(
        [hwnd](UINT timeout_ms) {
          ::SetTimer(hwnd, keelune::win::kWebAuthTimeoutTimerId, timeout_ms, nullptr);
        },
        [hwnd]() {
          ::KillTimer(hwnd, keelune::win::kWebAuthTimeoutTimerId);
        });
  }
  if (!is_secondary_ && window_manager_ != nullptr) {
    window_manager_->SetMainWindow(this);
  }

  flutter_controller_->engine()->SetNextFrameCallback([this]() {
    if (!this->suppress_show_ && !this->closing_approved()) {
      if (this->is_secondary_) {
        this->ActivateWindow();
      } else {
        this->Show();
      }
    }
  });
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  const HWND hwnd = GetHandle();
  if (!is_secondary_ && hwnd != nullptr) {
    ::KillTimer(hwnd, keelune::win::kWebAuthTimeoutTimerId);
  }
  web_auth_.CancelActive();
  tray_icon_.Remove();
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
  if (window_manager_ != nullptr) {
    window_manager_->OnWindowDestroyed(window_id_, this);
  }

  Win32Window::OnDestroy();
}

HWND FlutterWindow::GetWindowHandle() const {
  return GetHandle();
}

void FlutterWindow::ActivateMainWindow() {
  suppress_show_ = false;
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

bool FlutterWindow::PerformWindowControl(std::string_view action) {
  return Win32Window::PerformWindowControl(action);
}

WindowChromeInsets FlutterWindow::GetWindowChromeInsets() const {
  return Win32Window::ComputeChromeInsets();
}

void FlutterWindow::OnChromeInsetsChanged() {
  if (platform_channel_) {
    platform_channel_->EmitWindowInsetsIfChanged();
  }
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

void FlutterWindow::RequestSecondaryClose() {
  if (is_secondary_ && window_manager_ != nullptr) {
    window_manager_->RequestSecondaryClose(window_id_);
  }
}

bool FlutterWindow::SetStatusItem(
    std::optional<keelune::win::TrayItemPresentation> presentation) {
  if (is_secondary_) {
    return false;
  }
  return tray_icon_.SetPresentation(std::move(presentation));
}

void FlutterWindow::StartWebAuth(
    std::string_view auth_url,
    std::string_view callback_scheme,
    std::function<void(keelune::win::WebAuthOutcome)> completion) {
  if (is_secondary_) {
    if (completion) {
      completion(keelune::win::WebAuthOutcome{false, "", "unsupported"});
    }
    return;
  }
  web_auth_.Start(auth_url, callback_scheme, std::move(completion));
}

void FlutterWindow::CancelActiveWebAuth() {
  if (!is_secondary_) {
    web_auth_.CancelActive();
  }
}

void FlutterWindow::HandleFileDrop(HDROP drop) {
  if (is_secondary_ || !platform_channel_ || drop == nullptr) {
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

  const UINT activate_msg = keelune::win::ActivateExistingInstanceMessage();
  if (!is_secondary_ && activate_msg != 0 && message == activate_msg) {
    ActivateWindow();
    return 0;
  }
  const UINT taskbar_msg = tray_icon_.taskbar_created_message();
  if (!is_secondary_ && taskbar_msg != 0 && message == taskbar_msg) {
    tray_icon_.OnTaskbarCreated();
    return 0;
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

    case keelune::win::kWmRetireWindows:
      if (!is_secondary_ && window_manager_ != nullptr) {
        window_manager_->FlushRetiredWindows();
      }
      return 0;

    case keelune::win::kWmManagerWork:
      if (!is_secondary_ && window_manager_ != nullptr) {
        window_manager_->FlushDeferredTasks();
      }
      return 0;

    case keelune::win::kWmTrayIcon:
      if (!is_secondary_) {
        tray_icon_.HandleTrayMessage(lparam);
      }
      return 0;

    case WM_TIMER:
      if (wparam == keelune::win::kTerminationDrainTimerId && platform_channel_) {
        platform_channel_->OnTerminationDrainTimeout();
        return 0;
      }
      if (!is_secondary_ && wparam == keelune::win::kWebAuthTimeoutTimerId) {
        web_auth_.OnTimeout();
        return 0;
      }
      break;

    case WM_COPYDATA:
      if (!is_secondary_) {
        std::string uri;
        if (keelune::win::ParseWebAuthCopyData(
                reinterpret_cast<const COPYDATASTRUCT*>(lparam), &uri)) {
          web_auth_.HandleCallbackUri(std::move(uri));
          SecureWipe(uri);
          return TRUE;
        }
      }
      break;

    case WM_CLOSE:
      if (!closing_approved() && window_manager_ != nullptr) {
        if (is_secondary_) {
          window_manager_->RequestSecondaryClose(window_id_);
        } else {
          window_manager_->BeginMainCloseCoordination("window");
        }
        return 0;
      }
      break;

    case WM_WTSSESSION_CHANGE:
      if (!is_secondary_ && wparam == WTS_SESSION_LOCK && platform_channel_) {
        platform_channel_->EmitSystemEvent("screenLocked");
      }
      return 0;

    case WM_POWERBROADCAST:
      if (!is_secondary_ && platform_channel_) {
        if (wparam == PBT_APMSUSPEND) {
          platform_channel_->EmitSystemEvent("willSleep");
        } else if (wparam == PBT_APMRESUMEAUTOMATIC || wparam == PBT_APMRESUMESUSPEND) {
          platform_channel_->EmitSystemEvent("didWake");
        }
      }
      return TRUE;

    case WM_ACTIVATEAPP:
      if (!is_secondary_ && platform_channel_) {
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
