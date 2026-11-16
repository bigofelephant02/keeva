#include "flutter_window.h"

#include <optional>
#include <wtsapi32.h>
#include <flutter/method_channel.h>
#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>

#include "flutter/generated_plugin_registrant.h"

std::function<bool(UINT, WPARAM)> RegisterWindowsVaultMethods(
    flutter::BinaryMessenger* messenger, HWND owner);

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  clipboard_event_ = RegisterWindowsVaultMethods(
      flutter_controller_->engine()->messenger(), GetHandle());
  flutter::MethodChannel<flutter::EncodableValue> workspace_channel(
      flutter_controller_->engine()->messenger(), "dev.keeplune/window",
      &flutter::StandardMethodCodec::GetInstance());
  workspace_channel.SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "interfaceState") {
      workspace_ready_ = true;
      result->Success(flutter::EncodableValue(true));
    } else if (call.method_name() == "applyAppearance") {
      const auto* value = call.arguments() ? std::get_if<std::string>(call.arguments()) : nullptr;
      if (!value || (*value != "system" && *value != "light" && *value != "dark")) {
        result->Error("invalid_appearance");
        return;
      }
      auto appearance = FrameAppearance::kSystem;
      if (*value == "light") appearance = FrameAppearance::kLight;
      if (*value == "dark") appearance = FrameAppearance::kDark;
      if (SetFrameAppearance(appearance)) {
        result->Success(flutter::EncodableValue(true));
      } else {
        result->Error("appearance_unavailable");
      }
    } else if (call.method_name() == "requestApplicationExit") {
      // The shared document workflow invokes this after user confirmation
      // and successful session retirement.
      if (workspace_ready_ && PostApprovedClose()) {
        result->Success();
      } else {
        result->Error("window_close_unavailable");
      }
#ifdef KEELUNE_HEADLESS_INTEGRATION
    } else if (call.method_name() == "inspectSyntheticWindow") {
      const RECT client = GetClientArea();
      using Value = flutter::EncodableValue;
      result->Success(Value(flutter::EncodableMap{
          {Value("width"), Value(static_cast<int>(client.right - client.left))},
          {Value("height"), Value(static_cast<int>(client.bottom - client.top))},
          {Value("visible"), Value(IsWindowVisible(GetHandle()) != FALSE)},
      }));
#endif
    } else {
      result->NotImplemented();
    }
  });
  notification_window_ = GetHandle();
  session_notifications_ =
      WTSRegisterSessionNotification(notification_window_, NOTIFY_FOR_THIS_SESSION) != FALSE;
  flutter::MethodChannel<flutter::EncodableValue> lock_channel(
      flutter_controller_->engine()->messenger(), "dev.keeplune/session-lock",
      &flutter::StandardMethodCodec::GetInstance());
  lock_channel.SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "listen") {
      if (!session_notifications_) {
        session_notifications_ = WTSRegisterSessionNotification(
            GetHandle(), NOTIFY_FOR_THIS_SESSION) != FALSE;
      }
      if (!session_notifications_) {
        result->Error("system_lock_unavailable");
        return;
      }
      listening_for_lock_ = true;
      result->Success();
    } else if (call.method_name() == "cancel") {
      listening_for_lock_ = false;
      result->Success();
#ifdef KEELUNE_HEADLESS_INTEGRATION
    } else if (call.method_name() == "postSyntheticSystemLock" ||
               call.method_name() == "postSyntheticSessionDisconnect" ||
               call.method_name() == "postSyntheticRemoteDisconnect") {
      const auto event = call.method_name() == "postSyntheticSystemLock"
          ? WTS_SESSION_LOCK
          : call.method_name() == "postSyntheticRemoteDisconnect"
              ? WTS_REMOTE_DISCONNECT : WTS_CONSOLE_DISCONNECT;
      if (PostMessageW(GetHandle(), WM_WTSSESSION_CHANGE, event, 0)) {
        result->Success();
      } else {
        result->Error("system_lock_message_failed");
      }
    } else if (call.method_name() == "postSyntheticSuspend") {
      if (PostMessageW(GetHandle(), WM_POWERBROADCAST, PBT_APMSUSPEND, 0)) {
        result->Success();
      } else {
        result->Error("system_lock_message_failed");
      }
    } else if (call.method_name() == "postSyntheticSessionEnd") {
      if (PostMessageW(GetHandle(), WM_ENDSESSION, TRUE, 0)) {
        result->Success();
      } else {
        result->Error("system_lock_message_failed");
      }
#endif
    } else {
      result->NotImplemented();
    }
  });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
#ifndef KEELUNE_HEADLESS_INTEGRATION
    this->Show();
#endif
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (session_notifications_) {
    WTSUnRegisterSessionNotification(notification_window_);
    session_notifications_ = false;
  }
  notification_window_ = nullptr;
  listening_for_lock_ = false;
  if (clipboard_event_) {
    clipboard_event_(WM_DESTROY, 0);
    clipboard_event_ = {};
  }
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

bool FlutterWindow::PostApprovedClose() {
  if (close_approved_) return true;
  close_approved_ = PostMessageW(GetHandle(), WM_CLOSE, 0, 0) != FALSE;
  return close_approved_;
}

void FlutterWindow::RequestClose() {
  if (close_pending_) return;
  close_pending_ = true;
  using Value = flutter::EncodableValue;
  const auto finish = [this](bool approved) {
    close_pending_ = false;
    if (approved) PostApprovedClose();
  };
  flutter::MethodChannel<Value> channel(flutter_controller_->engine()->messenger(),
      "dev.keeplune/window", &flutter::StandardMethodCodec::GetInstance());
  channel.InvokeMethod("requestClose", std::make_unique<Value>(false),
      std::make_unique<flutter::MethodResultFunctions<Value>>(
          [finish](const Value* response) {
            const auto* approved = response ? std::get_if<bool>(response) : nullptr;
            finish(approved && *approved);
          },
          [finish](const auto&, const auto&, const auto*) { finish(false); },
          [finish]() { finish(false); }));
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (clipboard_event_ && clipboard_event_(message, wparam)) return 0;
  if (message == WM_CLOSE && flutter_controller_ && workspace_ready_ &&
      !close_approved_) {
    RequestClose();
    return 0;
  }
  if (flutter_controller_ && listening_for_lock_ &&
      ((message == WM_WTSSESSION_CHANGE &&
        (wparam == WTS_SESSION_LOCK || wparam == WTS_CONSOLE_DISCONNECT ||
         wparam == WTS_REMOTE_DISCONNECT || wparam == WTS_SESSION_LOGOFF)) ||
       (message == WM_POWERBROADCAST && wparam == PBT_APMSUSPEND) ||
       (message == WM_ENDSESSION && wparam != FALSE))) {
    const auto envelope =
        flutter::StandardMethodCodec::GetInstance().EncodeSuccessEnvelope();
    flutter_controller_->engine()->messenger()->Send(
        "dev.keeplune/session-lock", envelope->data(), envelope->size());
  }
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      if (flutter_controller_) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
