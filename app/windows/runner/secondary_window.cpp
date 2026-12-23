#include "secondary_window.h"

#include <flutter/dart_project.h>
#include <flutter/plugin_registrar_windows.h>

#include <utility>

#include "flutter/generated_plugin_registrant.h"
#include "rust_host.h"
#include "window_manager.h"

namespace {

class SecondaryEnginePluginRegistry : public flutter::PluginRegistry {
 public:
  explicit SecondaryEnginePluginRegistry(FlutterDesktopEngineRef engine) : engine_(engine) {}
  FlutterDesktopPluginRegistrarRef GetRegistrarForPlugin(const std::string& name) override {
    return FlutterDesktopEngineGetPluginRegistrar(engine_, name.c_str());
  }

 private:
  FlutterDesktopEngineRef engine_;
};

}  // namespace

SecondaryFlutterWindow::SecondaryFlutterWindow(
    std::wstring data_dir,
    std::string window_id,
    std::string entrypoint,
    std::optional<std::string> initial_argument,
    keeva::win::WindowManager* manager,
    keeva::win::AppHost* app_host)
    : Win32Window(true),
      data_dir_(std::move(data_dir)),
      window_id_(std::move(window_id)),
      entrypoint_(std::move(entrypoint)),
      initial_argument_(std::move(initial_argument)),
      manager_(manager),
      app_host_(app_host) {}

SecondaryFlutterWindow::~SecondaryFlutterWindow() {
  Destroy();
}

bool SecondaryFlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  flutter::DartProject project(data_dir_);
  project.set_dart_entrypoint(entrypoint_);
  project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);

  const std::wstring assets_path = data_dir_ + L"\\flutter_assets";
  const std::wstring icu_data_path = data_dir_ + L"\\icudtl.dat";
  const std::wstring aot_library_path = data_dir_ + L"\\app.so";

  FlutterDesktopEngineProperties properties{};
  properties.assets_path = assets_path.c_str();
  properties.icu_data_path = icu_data_path.c_str();
  properties.aot_library_path = aot_library_path.c_str();
  properties.dart_entrypoint = project.dart_entrypoint().c_str();
  properties.gpu_preference = static_cast<FlutterDesktopGpuPreference>(project.gpu_preference());
  properties.ui_thread_policy =
      static_cast<FlutterDesktopUIThreadPolicy>(project.ui_thread_policy());
  properties.accessibility_mode =
      static_cast<FlutterDesktopAccessibilityMode>(project.accessibility_mode());
  properties.impeller_switch =
      static_cast<FlutterDesktopImpellerSwitch>(project.impeller_switch());
  properties.enable_flutter_gpu = project.enable_flutter_gpu();
  properties.dart_entrypoint_argc = 0;
  properties.dart_entrypoint_argv = nullptr;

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

  SecondaryEnginePluginRegistry registry(engine_);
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
      std::make_unique<keeva::win::PlatformChannel>(registrar->messenger(), window_id_, this);
  if (initial_argument_.has_value()) {
    platform_channel_->DeliverWindowArgument(std::move(*initial_argument_));
    initial_argument_.reset();
  }

  SetChildContent(FlutterDesktopViewGetHWND(view));

  frame_show_state_->alive = true;
  frame_callback_context_ = std::make_unique<std::shared_ptr<FrameShowState>>(frame_show_state_);
  FlutterDesktopEngineSetNextFrameCallback(
      engine_,
      [](void* data) {
        const auto state = *static_cast<std::shared_ptr<FrameShowState>*>(data);
        if (state->alive && !state->owner->closing_approved()) {
          state->owner->ShowIfAllowed();
        }
      },
      frame_callback_context_.get());
  FlutterDesktopViewControllerForceRedraw(controller_.get());
  return true;
}

void SecondaryFlutterWindow::ShowIfAllowed() {
  if (!suppress_show_ && !closing_approved()) {
    Win32Window::ActivateWindow();
  }
}

void SecondaryFlutterWindow::DeliverArgument(std::string argument) {
  if (platform_channel_) {
    platform_channel_->DeliverWindowArgument(std::move(argument));
  } else {
    initial_argument_ = std::move(argument);
  }
}

void SecondaryFlutterWindow::OnDestroy() {
  frame_show_state_->alive = false;
  suppress_show_ = true;
  if (platform_channel_) {
    platform_channel_->Shutdown();
  }
  if (manager_ != nullptr) {
    manager_->OnSecondaryWindowDestroyed(window_id_, this);
  }
  platform_channel_.reset();
  engine_ = nullptr;
  controller_.reset();
  frame_callback_context_.reset();
  Win32Window::OnDestroy();
}

void SecondaryFlutterWindow::OnChromeInsetsChanged() {
  if (platform_channel_) {
    platform_channel_->EmitWindowInsetsIfChanged();
  }
}

HWND SecondaryFlutterWindow::GetWindowHandle() const {
  return GetHandle();
}

void SecondaryFlutterWindow::ActivateWindow() {
  Win32Window::ActivateWindow();
}

void SecondaryFlutterWindow::StartWindowDrag() {
  Win32Window::StartWindowDrag();
}

void SecondaryFlutterWindow::PerformTitlebarDoubleClick() {
  Win32Window::PerformTitlebarDoubleClick();
}

bool SecondaryFlutterWindow::PerformWindowControl(std::string_view action) {
  return Win32Window::PerformWindowControl(action);
}

WindowChromeInsets SecondaryFlutterWindow::GetWindowChromeInsets() const {
  return Win32Window::ComputeChromeInsets();
}

void SecondaryFlutterWindow::ApplyWindowPresentation(
    const std::optional<std::wstring>& title,
    std::optional<double> min_width,
    std::optional<double> min_height,
    std::optional<uint32_t> background_argb) {
  ApplyPresentation(title, min_width, min_height, background_argb);
}

void SecondaryFlutterWindow::RequestClose() {
  if (manager_ != nullptr) {
    manager_->RequestSecondaryClose(window_id_);
  }
}

void SecondaryFlutterWindow::NotifyUiAttached(const std::string& window_id, bool attached) {
  if (app_host_ != nullptr) {
    app_host_->SetUiAttached(window_id, attached);
  }
}

LRESULT SecondaryFlutterWindow::MessageHandler(
    HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) noexcept {
  if (message == WM_DESTROY) {
    return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
  }
  if (message == keeva::win::kWmApprovedClose) {
    CompleteApprovedClose();
    return 0;
  }
  if (message == WM_CLOSE && !closing_approved()) {
    if (manager_ != nullptr) {
      manager_->RequestSecondaryClose(window_id_);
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
    case WM_TIMER:
      if (wparam == keeva::win::kWindowDrainTimerId && platform_channel_) {
        platform_channel_->OnDrainTimeout();
        return 0;
      }
      break;
    case WM_FONTCHANGE:
      if (engine_ != nullptr) {
        FlutterDesktopEngineReloadSystemFonts(engine_);
      }
      break;
  }
  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
