#include "flutter_window.h"

#include <shellapi.h>
#include <wtsapi32.h>

#include <optional>
#include <utility>
#include <vector>

#include <flutter/plugin_registrar_windows.h>

#include "flutter/generated_plugin_registrant.h"
#include "single_instance.h"
#include "utils.h"
#include "window_manager.h"

namespace {
class EnginePluginRegistry : public flutter::PluginRegistry {
 public:
  explicit EnginePluginRegistry(FlutterDesktopEngineRef engine) : engine_(engine) {}
  FlutterDesktopPluginRegistrarRef GetRegistrarForPlugin(const std::string& name) override {
    return FlutterDesktopEngineGetPluginRegistrar(engine_, name.c_str());
  }
 private:
  FlutterDesktopEngineRef engine_;
};
}  // namespace

FlutterWindow::FlutterWindow(
    const flutter::DartProject& project, std::wstring data_dir,
    keeva::win::WindowManager* window_manager)
    : Win32Window(false), project_(project), data_dir_(std::move(data_dir)),
      window_manager_(window_manager) {}

FlutterWindow::~FlutterWindow() {
  Destroy();
}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  const std::wstring assets_path = data_dir_ + L"\\flutter_assets";
  const std::wstring icu_data_path = data_dir_ + L"\\icudtl.dat";
  const std::wstring aot_library_path = data_dir_ + L"\\app.so";
  FlutterDesktopEngineProperties properties{};
  properties.assets_path = assets_path.c_str();
  properties.icu_data_path = icu_data_path.c_str();
  properties.aot_library_path = aot_library_path.c_str();
  properties.dart_entrypoint = project_.dart_entrypoint().c_str();
  properties.gpu_preference = static_cast<FlutterDesktopGpuPreference>(project_.gpu_preference());
  properties.ui_thread_policy = static_cast<FlutterDesktopUIThreadPolicy>(project_.ui_thread_policy());
  properties.accessibility_mode =
      static_cast<FlutterDesktopAccessibilityMode>(project_.accessibility_mode());
  properties.impeller_switch = static_cast<FlutterDesktopImpellerSwitch>(project_.impeller_switch());
  properties.enable_flutter_gpu = project_.enable_flutter_gpu();
  std::vector<const char*> arguments;
  for (const auto& argument : project_.dart_entrypoint_arguments()) {
    arguments.push_back(argument.c_str());
  }
  properties.dart_entrypoint_argc = static_cast<int>(arguments.size());
  properties.dart_entrypoint_argv = arguments.empty() ? nullptr : arguments.data();
  engine_ = FlutterDesktopEngineCreate(&properties);
  if (engine_ == nullptr) {
    return false;
  }
  const RECT frame = GetClientArea();
  controller_.reset(FlutterDesktopViewControllerCreate(
      frame.right - frame.left, frame.bottom - frame.top, engine_));
  if (controller_ == nullptr) {
    engine_ = nullptr;
    return false;
  }
  const auto view = FlutterDesktopViewControllerGetView(controller_.get());
  if (view == nullptr) {
    engine_ = nullptr;
    controller_.reset();
    return false;
  }
  EnginePluginRegistry registry(engine_);
  RegisterPlugins(&registry);
  const auto registrar_ref = registry.GetRegistrarForPlugin("KeevaPlatform");
  if (registrar_ref == nullptr) {
    return false;
  }
  auto* registrar = flutter::PluginRegistrarManager::GetInstance()
                        ->GetRegistrar<flutter::PluginRegistrarWindows>(registrar_ref);
  platform_channel_ = std::make_unique<keeva::win::PlatformChannel>(registrar->messenger(), this);
  SetChildContent(FlutterDesktopViewGetHWND(view));

  const HWND hwnd = GetHandle();
  if (hwnd != nullptr) {
    ::DragAcceptFiles(hwnd, TRUE);
    wts_registered_ = ::WTSRegisterSessionNotification(hwnd, NOTIFY_FOR_THIS_SESSION) != FALSE;
    tray_icon_.Attach(
        hwnd,
        keeva::win::kWmTrayIcon,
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
          ::SetTimer(hwnd, keeva::win::kWebAuthTimeoutTimerId, timeout_ms, nullptr);
        },
        [hwnd]() {
          ::KillTimer(hwnd, keeva::win::kWebAuthTimeoutTimerId);
        });
  }
  if (window_manager_ != nullptr) {
    window_manager_->SetMainWindow(this);
  }

  frame_show_state_->alive = true;
  frame_callback_context_ = std::make_unique<std::shared_ptr<FrameShowState>>(frame_show_state_);
  FlutterDesktopEngineSetNextFrameCallback(engine_, [](void* data) {
    const auto state = *static_cast<std::shared_ptr<FrameShowState>*>(data);
    if (state->alive && !state->owner->closing_approved()) {
      state->owner->Show();
    }
  }, frame_callback_context_.get());
  FlutterDesktopViewControllerForceRedraw(controller_.get());

  return true;
}

void FlutterWindow::OnDestroy() {
  frame_show_state_->alive = false;
  const HWND hwnd = GetHandle();
  if (hwnd != nullptr) {
    ::KillTimer(hwnd, keeva::win::kWebAuthTimeoutTimerId);
  }
  web_auth_.CancelActive();
  tray_icon_.Remove();
  if (wts_registered_ && hwnd != nullptr) {
    ::WTSUnRegisterSessionNotification(hwnd);
    wts_registered_ = false;
  }
  if (platform_channel_) {
    platform_channel_->Shutdown();
  }
  if (window_manager_ != nullptr) {
    window_manager_->OnMainWindowDestroyed(this);
  }
  platform_channel_.reset();
  engine_ = nullptr;
  controller_.reset();
  frame_callback_context_.reset();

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

void FlutterWindow::OnDpiChanged() {
  tray_icon_.OnDpiChanged();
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
  if (window_manager_ != nullptr) {
    window_manager_->BeginMainCloseCoordination("window");
  }
}

bool FlutterWindow::SetStatusItem(
    std::optional<keeva::win::TrayItemPresentation> presentation) {
  return tray_icon_.SetPresentation(std::move(presentation));
}

void FlutterWindow::StartWebAuth(
    std::string_view auth_url,
    std::string_view callback_scheme,
    std::function<void(keeva::win::WebAuthOutcome)> completion) {
  web_auth_.Start(auth_url, callback_scheme, std::move(completion));
}

void FlutterWindow::CancelActiveWebAuth() {
  web_auth_.CancelActive();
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
  if (message == WM_DESTROY) {
    return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
  }
  if (message == WM_CLOSE && !closing_approved() && window_manager_ != nullptr) {
    window_manager_->BeginMainCloseCoordination("window");
    return 0;
  }
  LRESULT result = 0;
  if (controller_ != nullptr && FlutterDesktopViewControllerHandleTopLevelWindowProc(
          controller_.get(), hwnd, message, wparam, lparam, &result) &&
      message != WM_DPICHANGED && message != WM_NCCALCSIZE &&
      !(message == WM_SIZE && wparam == SIZE_MINIMIZED)) {
    return result;
  }

  const UINT activate_msg = keeva::win::ActivateExistingInstanceMessage();
  if (activate_msg != 0 && message == activate_msg) {
    ActivateMainWindow();
    return 0;
  }
  const UINT taskbar_msg = tray_icon_.taskbar_created_message();
  if (taskbar_msg != 0 && message == taskbar_msg) {
    tray_icon_.OnTaskbarCreated();
    return 0;
  }

  switch (message) {
    case keeva::win::kWmChannelCallback:
      if (platform_channel_) {
        platform_channel_->DrainPostedCallbacks();
      }
      return 0;

    case keeva::win::kWmApprovedClose:
      if (platform_channel_) {
        platform_channel_->OnApprovedCloseMessage();
      }
      return 0;

    case keeva::win::kWmRetireWindows:
      if (window_manager_ != nullptr) {
        window_manager_->FlushRetiredWindows();
      }
      return 0;

    case keeva::win::kWmManagerWork:
      if (window_manager_ != nullptr) {
        window_manager_->FlushDeferredTasks();
      }
      return 0;

    case keeva::win::kWmTrayIcon:
      tray_icon_.HandleTrayMessage(lparam);
      return 0;

    case WM_TIMER:
      if (platform_channel_ && platform_channel_->OnSecondaryWindowDrainTimeout(wparam)) {
        return 0;
      }
      if (wparam == keeva::win::kTerminationDrainTimerId && platform_channel_) {
        platform_channel_->OnTerminationDrainTimeout();
        return 0;
      }
      if (wparam == keeva::win::kWebAuthTimeoutTimerId) {
        web_auth_.OnTimeout();
        return 0;
      }
      break;

    case WM_COPYDATA:
      {
        std::string uri;
        if (keeva::win::ParseWebAuthCopyData(
                reinterpret_cast<const COPYDATASTRUCT*>(lparam), &uri)) {
          web_auth_.HandleCallbackUri(std::move(uri));
          SecureWipe(uri);
          return TRUE;
        }
      }
      break;

    case WM_CLOSE:
      if (!closing_approved() && window_manager_ != nullptr) {
        window_manager_->BeginMainCloseCoordination("window");
        return 0;
      }
      break;

    case WM_QUERYENDSESSION:
      if (platform_channel_) {
        platform_channel_->EmitSystemEvent("willSleep");
      }
      if (!closing_approved() && window_manager_ != nullptr) {
        window_manager_->BeginMainCloseCoordination("termination");
      }
      return TRUE;

    case WM_ENDSESSION:
      if (wparam != FALSE) {
        web_auth_.CancelActive();
        if (platform_channel_) {
          platform_channel_->Shutdown();
        }
      }
      return 0;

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
      if (engine_ != nullptr) {
        FlutterDesktopEngineReloadSystemFonts(engine_);
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
