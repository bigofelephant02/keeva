#include "flutter_window.h"

#include <optional>
#include <wtsapi32.h>
#include <flutter/method_channel.h>
#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>

#include "flutter/generated_plugin_registrant.h"
#include "../../../../crates/vault_native/include/keeplune.h"

namespace {
bool RetireWindowsSessions(std::function<bool()>& clear) {
  const auto dll = GetModuleHandleW(L"vault_native.dll");
  if (!dll) return clear && clear();
  const auto retire = reinterpret_cast<decltype(&kl_system_lock_sessions_with_clipboard)>(
      GetProcAddress(dll, "kl_system_lock_sessions_with_clipboard"));
  if (!retire) {
    if (clear) clear();
    return false;
  }
  return retire([](void* context) {
    const auto& clear = *static_cast<const std::function<bool()>*>(context);
    return clear && clear();
  }, &clear) == KL_OK;
}
}  // namespace

std::function<bool(UINT, WPARAM)> RegisterWindowsVaultMethods(
    flutter::BinaryMessenger* messenger, HWND owner,
    std::function<bool()>& revoke_clipboard);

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
  clipboard_events_ = RegisterWindowsVaultMethods(
      flutter_controller_->engine()->messenger(), GetHandle(), revoke_clipboard_);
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
    } else if (call.method_name() == "postSyntheticSystemLock" ||
               call.method_name() == "postSyntheticSessionDisconnect" ||
               call.method_name() == "postSyntheticRemoteDisconnect") {
      const auto event = call.method_name() == "postSyntheticSystemLock"
          ? WTS_SESSION_LOCK
          : call.method_name() == "postSyntheticRemoteDisconnect"
              ? WTS_REMOTE_DISCONNECT : WTS_CONSOLE_DISCONNECT;
      SendMessageW(GetHandle(), WM_WTSSESSION_CHANGE, event, 0);
      result->Success();
    } else if (call.method_name() == "postSyntheticSuspend") {
      SendMessageW(GetHandle(), WM_POWERBROADCAST, PBT_APMSUSPEND, 0);
      result->Success();
    } else if (call.method_name() == "postSyntheticSessionEnd") {
      SendMessageW(GetHandle(), WM_ENDSESSION, TRUE, 0);
      result->Success();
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
  session_notifications_ =
      WTSRegisterSessionNotification(GetHandle(), NOTIFY_FOR_THIS_SESSION) != FALSE;
  flutter::MethodChannel<flutter::EncodableValue> lock_channel(
      flutter_controller_->engine()->messenger(), "dev.keeplune/session-lock",
      &flutter::StandardMethodCodec::GetInstance());
  lock_channel.SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "listen") {
#ifndef KEELUNE_HEADLESS_INTEGRATION
      if (!session_notifications_) {
        result->Error("system_lock_unavailable");
        return;
      }
#endif
      listening_for_lock_ = true;
      result->Success();
      PublishSystemLockReceipt();
    } else if (call.method_name() == "cancel") {
      listening_for_lock_ = false;
      result->Success();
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
  clipboard_events_ = nullptr;
  revoke_clipboard_ = nullptr;
  listening_for_lock_ = false;
  pending_lock_receipt_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::PublishSystemLockReceipt() {
  if (!flutter_controller_ || !listening_for_lock_ || !pending_lock_receipt_) return;
  const auto& codec = flutter::StandardMethodCodec::GetInstance();
  const bool confirmed = *pending_lock_receipt_;
  const auto envelope = confirmed
      ? codec.EncodeSuccessEnvelope()
      : codec.EncodeErrorEnvelope("vault_revocation_unconfirmed", "", nullptr);
  // Preserve an outstanding failure across stream replacement.
  if (confirmed) pending_lock_receipt_.reset();
  flutter_controller_->engine()->messenger()->Send(
      "dev.keeplune/session-lock", envelope->data(), envelope->size());
}

bool FlutterWindow::PostApprovedClose() {
  if (close_approved_) return true;
  close_waiting_for_clipboard_ = clipboard_events_ && clipboard_events_(WM_CLOSE, 0);
  // A busy clipboard is retried by its existing timer. Retain the approval.
  if (close_waiting_for_clipboard_) return true;
  close_approved_ = PostMessageW(GetHandle(), WM_CLOSE, 0, 0) != FALSE;
  return close_approved_;
}

void FlutterWindow::RequestClose() {
  if (close_pending_ || close_waiting_for_clipboard_) return;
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
  if (message != WM_CLOSE && clipboard_events_ && clipboard_events_(message, wparam)) {
    if (message == WM_TIMER && close_waiting_for_clipboard_) PostApprovedClose();
    return 0;
  }
  if (message == WM_DESTROY && session_notifications_) {
    WTSUnRegisterSessionNotification(hwnd);
    session_notifications_ = false;
  }
  if ((message == WM_WTSSESSION_CHANGE &&
       (wparam == WTS_SESSION_LOCK || wparam == WTS_CONSOLE_DISCONNECT ||
        wparam == WTS_REMOTE_DISCONNECT || wparam == WTS_SESSION_LOGOFF)) ||
      (message == WM_POWERBROADCAST && wparam == PBT_APMSUSPEND) ||
      (message == WM_ENDSESSION && wparam != FALSE)) {
    pending_lock_receipt_ = RetireWindowsSessions(revoke_clipboard_);
    PublishSystemLockReceipt();
  }
  if (message == WM_CLOSE && flutter_controller_ && workspace_ready_ &&
      !close_approved_) {
    RequestClose();
    return 0;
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
