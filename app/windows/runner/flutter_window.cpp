#include "flutter_window.h"

#include <shellapi.h>

#include <utility>
#include <vector>

#include <flutter/plugin_registrar_windows.h>

#include "flutter/generated_plugin_registrant.h"
#include "rust_host.h"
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
    const flutter::DartProject& project,
    std::wstring data_dir,
    keeva::win::AppHost* app_host)
    : Win32Window(false),
      project_(project),
      data_dir_(std::move(data_dir)),
      app_host_(app_host) {}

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
  properties.ui_thread_policy =
      static_cast<FlutterDesktopUIThreadPolicy>(project_.ui_thread_policy());
  properties.accessibility_mode =
      static_cast<FlutterDesktopAccessibilityMode>(project_.accessibility_mode());
  properties.impeller_switch =
      static_cast<FlutterDesktopImpellerSwitch>(project_.impeller_switch());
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
  const auto registrar_ref = registry.GetRegistrarForPlugin("KeevaUi");
  if (registrar_ref == nullptr) {
    engine_ = nullptr;
    controller_.reset();
    return false;
  }
  auto* registrar = flutter::PluginRegistrarManager::GetInstance()
                        ->GetRegistrar<flutter::PluginRegistrarWindows>(registrar_ref);
  platform_channel_ =
      std::make_unique<keeva::win::PlatformChannel>(registrar->messenger(), "main", this);
  SetChildContent(FlutterDesktopViewGetHWND(view));

  const HWND hwnd = GetHandle();
  if (hwnd != nullptr) {
    ::DragAcceptFiles(hwnd, TRUE);
  }
  if (app_host_ != nullptr) {
    app_host_->SetMainWindow(this);
  }

  frame_show_state_->alive = true;
  frame_callback_context_ = std::make_unique<std::shared_ptr<FrameShowState>>(frame_show_state_);
  FlutterDesktopEngineSetNextFrameCallback(
      engine_,
      [](void* data) {
        const auto state = *static_cast<std::shared_ptr<FrameShowState>*>(data);
        if (state->alive && !state->owner->closing_approved()) {
          state->owner->Show();
        }
      },
      frame_callback_context_.get());
  FlutterDesktopViewControllerForceRedraw(controller_.get());

  return true;
}

void FlutterWindow::OnDestroy() {
  frame_show_state_->alive = false;
  const HWND hwnd = GetHandle();
  if (hwnd != nullptr) {
    ::KillTimer(hwnd, keeva::win::kWindowDrainTimerId);
  }
  if (platform_channel_) {
    platform_channel_->Shutdown();
  }
  if (app_host_ != nullptr) {
    app_host_->OnMainWindowDestroyed(this);
  }
  platform_channel_.reset();
  engine_ = nullptr;
  controller_.reset();
  frame_callback_context_.reset();

  Win32Window::OnDestroy();
}

void FlutterWindow::SuppressNextFrameShow() {
  frame_show_state_->alive = false;
}

HWND FlutterWindow::GetWindowHandle() const {
  return GetHandle();
}

void FlutterWindow::ActivateWindow() {
  Win32Window::ActivateWindow();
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
  if (app_host_ != nullptr) {
    app_host_->OnDpiChanged();
  }
}

void FlutterWindow::ApplyWindowPresentation(
    const std::optional<std::wstring>& title,
    std::optional<double> min_width,
    std::optional<double> min_height,
    std::optional<uint32_t> background_argb) {
  ApplyPresentation(title, min_width, min_height, background_argb);
}

void FlutterWindow::RequestClose() {
  if (app_host_ != nullptr) {
    app_host_->BeginCloseCoordination(KEEVA_CLOSE_KIND_WINDOW);
  }
}

keeva::win::WindowManager* FlutterWindow::GetWindowManager() const {
  return app_host_ != nullptr ? app_host_->window_manager() : nullptr;
}

void FlutterWindow::NotifyUiAttached(const std::string& window_id, bool attached) {
  if (app_host_ != nullptr) {
    app_host_->SetUiAttached(window_id, attached);
  }
}

void FlutterWindow::HandleFileDrop(HDROP drop) {
  if (drop == nullptr) {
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
      if (app_host_ != nullptr) {
        app_host_->HandleFileDrop(std::move(path), platform_channel_.get());
      }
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
  if (message == WM_CLOSE && !closing_approved()) {
    if (app_host_ != nullptr) {
      app_host_->BeginCloseCoordination(KEEVA_CLOSE_KIND_WINDOW);
    }
    return 0;
  }
  LRESULT result = 0;
  if (controller_ != nullptr &&
      FlutterDesktopViewControllerHandleTopLevelWindowProc(
          controller_.get(), hwnd, message, wparam, lparam, &result) &&
      message != WM_DPICHANGED && message != WM_NCCALCSIZE &&
      !(message == WM_SIZE && wparam == SIZE_MINIMIZED)) {
    return result;
  }

  switch (message) {
    case keeva::win::kWmChannelCallback:
      if (platform_channel_) {
        platform_channel_->DrainPostedCallbacks();
      }
      return 0;

    case keeva::win::kWmApprovedClose:
      CompleteApprovedClose();
      return 0;

    case WM_TIMER:
      if (wparam == keeva::win::kWindowDrainTimerId && platform_channel_) {
        platform_channel_->OnDrainTimeout();
        return 0;
      }
      break;

    case WM_QUERYENDSESSION:
      if (app_host_ != nullptr) {
        app_host_->HandleQueryEndSession();
      }
      return TRUE;

    case WM_ENDSESSION:
      return 0;

    case WM_ACTIVATEAPP:
      if (app_host_ != nullptr) {
        app_host_->ReportSystemEvent(wparam != FALSE ? KEEVA_SYS_EVENT_APP_ACTIVATED
                                                     : KEEVA_SYS_EVENT_APP_DEACTIVATED);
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
