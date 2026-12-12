#include "platform_channel.h"

#include <flutter/event_stream_handler_functions.h>
#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>

#include <array>
#include <thread>
#include <utility>

#include "platform_channel_handlers.h"
#include "utils.h"

namespace keelune::win {

namespace {

constexpr std::array<const char*, 5> kSystemEvents = {
    "screenLocked",
    "willSleep",
    "didWake",
    "appActivated",
    "appDeactivated",
};

void PostCallbackToUi(
    const std::shared_ptr<ChannelCallbackState>& state, std::function<void()> cb) {
  HWND hwnd = nullptr;
  {
    std::lock_guard<std::mutex> guard(state->mutex);
    if (!state->alive || state->hwnd == nullptr) {
      return;
    }
    hwnd = state->hwnd;
    state->queue.push(std::move(cb));
  }
  ::PostMessageW(hwnd, kWmChannelCallback, 0, 0);
}

void PostApprovedClose(const std::shared_ptr<ChannelCallbackState>& state) {
  HWND target_hwnd = nullptr;
  {
    std::lock_guard<std::mutex> guard(state->mutex);
    if (!state->alive || state->hwnd == nullptr) {
      return;
    }
    target_hwnd = state->hwnd;
  }
  ::KillTimer(target_hwnd, kTerminationDrainTimerId);
  ::PostMessageW(target_hwnd, kWmApprovedClose, 0, 0);
}

}  // namespace

PlatformChannel::PlatformChannel(flutter::BinaryMessenger* messenger, PlatformWindowHost* host)
    : host_(host),
      drops_(std::make_shared<DroppedFileHandles>()),
      grants_(std::make_shared<SaveGrantStore>()),
      callback_state_(std::make_shared<ChannelCallbackState>()) {
  callback_state_->hwnd = host_ != nullptr ? host_->GetWindowHandle() : nullptr;

  methods_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "keelune/platform", &flutter::StandardMethodCodec::GetInstance());
  events_ = std::make_unique<flutter::EventChannel<flutter::EncodableValue>>(
      messenger, "keelune/platform/events", &flutter::StandardMethodCodec::GetInstance());

  methods_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        DispatchMethod(call.method_name(), call.arguments(), std::move(result));
      });

  auto stream_handler = std::make_unique<flutter::StreamHandlerFunctions<flutter::EncodableValue>>(
      [this](const flutter::EncodableValue*,
             std::unique_ptr<flutter::EventSink<flutter::EncodableValue>>&& sink)
          -> std::unique_ptr<flutter::StreamHandlerError<flutter::EncodableValue>> {
        std::lock_guard<std::mutex> guard(sink_mutex_);
        event_sink_ = std::move(sink);
        return nullptr;
      },
      [this](const flutter::EncodableValue*)
          -> std::unique_ptr<flutter::StreamHandlerError<flutter::EncodableValue>> {
        std::lock_guard<std::mutex> guard(sink_mutex_);
        event_sink_.reset();
        return nullptr;
      });
  events_->SetStreamHandler(std::move(stream_handler));
}

PlatformChannel::~PlatformChannel() {
  Shutdown();
}

void PlatformChannel::Shutdown() {
  {
    std::unique_lock<std::mutex> lock(callback_state_->mutex);
    callback_state_->alive = false;
    callback_state_->hwnd = nullptr;
    while (!callback_state_->queue.empty()) {
      callback_state_->queue.pop();
    }
    callback_state_->workers_cv.wait(
        lock, [this]() { return callback_state_->active_workers == 0; });
  }
  {
    std::lock_guard<std::mutex> guard(sink_mutex_);
    event_sink_.reset();
  }
  if (methods_) {
    methods_->SetMethodCallHandler(nullptr);
  }
  if (events_) {
    events_->SetStreamHandler(nullptr);
  }
}

void PlatformChannel::DrainPostedCallbacks() {
  std::queue<std::function<void()>> local;
  {
    std::lock_guard<std::mutex> guard(callback_state_->mutex);
    if (!callback_state_->alive) {
      return;
    }
    std::swap(local, callback_state_->queue);
  }
  while (!local.empty()) {
    auto fn = std::move(local.front());
    local.pop();
    if (fn) {
      fn();
    }
  }
}

void PlatformChannel::RunAsync(
    std::function<void(std::function<void(std::function<void()>)>)> task) {
  auto state = callback_state_;
  {
    std::lock_guard<std::mutex> guard(state->mutex);
    if (!state->alive) {
      return;
    }
    ++state->active_workers;
  }
  std::thread([state, task = std::move(task)]() mutable {
    auto post = [state](std::function<void()> cb) { PostCallbackToUi(state, std::move(cb)); };
    task(post);
    {
      std::lock_guard<std::mutex> guard(state->mutex);
      --state->active_workers;
    }
    state->workers_cv.notify_all();
  }).detach();
}

bool PlatformChannel::EmitRawEvent(flutter::EncodableValue value) {
  std::lock_guard<std::mutex> guard(sink_mutex_);
  if (!event_sink_) {
    return false;
  }
  event_sink_->Success(value);
  return true;
}

bool PlatformChannel::EmitEventMap(flutter::EncodableMap payload) {
  return EmitRawEvent(flutter::EncodableValue(std::move(payload)));
}

bool PlatformChannel::EmitSystemEvent(std::string_view event_name) {
  for (const char* allowed : kSystemEvents) {
    if (event_name == allowed) {
      return EmitRawEvent(flutter::EncodableValue(std::string(allowed)));
    }
  }
  return false;
}

void PlatformChannel::ReceiveFileDrop(std::wstring path) {
  auto reg = drops_->RegisterDrop(std::move(path));
  if (!reg.ok()) {
    return;
  }
  const std::string handle = *reg.value;
  if (!EmitEventMap(flutter::EncodableMap{
          {flutter::EncodableValue("event"), flutter::EncodableValue("fileDropped")},
          {flutter::EncodableValue("handle"), flutter::EncodableValue(handle)},
      })) {
    drops_->DiscardDrop(handle);
  }
}

void PlatformChannel::BeginCloseCoordination(std::string_view kind) {
  if (termination_draining_) {
    return;
  }
  if (!methods_) {
    PostApprovedClose(callback_state_);
    return;
  }
  auto state = callback_state_;
  auto args = std::make_unique<flutter::EncodableValue>(flutter::EncodableMap{
      {flutter::EncodableValue("kind"), flutter::EncodableValue(std::string(kind))},
      {flutter::EncodableValue("secondaryWindowIds"),
       flutter::EncodableValue(flutter::EncodableList{})},
  });
  auto reply_handler = std::make_unique<flutter::MethodResultFunctions<flutter::EncodableValue>>(
      [](const flutter::EncodableValue*) {},
      [state](const std::string&, const std::string&, const flutter::EncodableValue*) {
        PostApprovedClose(state);
      },
      [state]() { PostApprovedClose(state); });
  methods_->InvokeMethod("coordinateTermination", std::move(args), std::move(reply_handler));
}

void PlatformChannel::BeginTerminationDrain() {
  if (termination_draining_) {
    return;
  }
  termination_draining_ = true;
  auto state = callback_state_;
  HWND hwnd = host_ != nullptr ? host_->GetWindowHandle() : nullptr;
  if (hwnd != nullptr) {
    ::SetTimer(hwnd, kTerminationDrainTimerId, 10000, nullptr);
  }
  if (!methods_) {
    PostApprovedClose(state);
    return;
  }
  auto reply_handler = std::make_unique<flutter::MethodResultFunctions<flutter::EncodableValue>>(
      [state](const flutter::EncodableValue*) { PostApprovedClose(state); },
      [state](const std::string&, const std::string&, const flutter::EncodableValue*) {
        PostApprovedClose(state);
      },
      [state]() { PostApprovedClose(state); });
  methods_->InvokeMethod("applicationWillTerminate", nullptr, std::move(reply_handler));
}

void PlatformChannel::OnTerminationDrainTimeout() {
  if (!termination_draining_) {
    return;
  }
  PostApprovedClose(callback_state_);
}

void PlatformChannel::OnApprovedCloseMessage() {
  if (modal_dialog_depth_ > 0) {
    pending_approved_close_ = true;
    return;
  }
  HWND hwnd = host_ != nullptr ? host_->GetWindowHandle() : nullptr;
  if (hwnd != nullptr) {
    ::KillTimer(hwnd, kTerminationDrainTimerId);
  }
  if (host_ != nullptr) {
    host_->CompleteApprovedClose();
  }
}

void PlatformChannel::FinishModalDialog() {
  if (modal_dialog_depth_ > 0) {
    --modal_dialog_depth_;
  }
  if (modal_dialog_depth_ == 0 && pending_approved_close_) {
    pending_approved_close_ = false;
    PostApprovedClose(callback_state_);
  }
}

void PlatformChannel::DispatchMethod(
    const std::string& method,
    const flutter::EncodableValue* arguments,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto* args = AsArgMap(arguments);
  const HWND owner = host_ != nullptr ? host_->GetWindowHandle() : nullptr;
  AsyncRunner async_runner = [this](AsyncTask task) { RunAsync(std::move(task)); };

  if (method == "applicationSupportDirectory") {
    std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> shared(std::move(result));
    RunAsync([shared](auto post) {
      auto dir = ApplicationSupportDirectory();
      post([shared, dir = std::move(dir)]() {
        if (dir.ok()) {
          shared->Success(flutter::EncodableValue(*dir.value));
        } else {
          ReplyFileOpError(shared.get(), *dir.error);
        }
      });
    });
  } else if (method == "pickOpenFile") {
    ++modal_dialog_depth_;
    HandlePickOpenFileCall(owner, args, std::move(result));
    FinishModalDialog();
  } else if (method == "pickSaveFile") {
    ++modal_dialog_depth_;
    HandlePickSaveFileCall(owner, *grants_, args, std::move(result));
    FinishModalDialog();
  } else if (method == "createReference") {
    HandleCreateReferenceCall(args, *drops_, std::move(result));
  } else if (method == "releaseReference") {
    auto ref = GetStringArg(args, "reference");
    if (!ref.has_value() || !DecodePathReference(*ref).ok()) {
      result->Error("invalidReference");
    } else {
      result->Success();
    }
  } else if (method == "discardHandle") {
    auto handle = GetStringArg(args, "handle");
    if (!handle.has_value()) {
      result->Error("io");
    } else {
      drops_->DiscardDrop(*handle);
      result->Success();
    }
  } else if (method == "readFile") {
    HandleReadFileCall(args, async_runner, std::move(result));
  } else if (method == "atomicReplace") {
    HandleAtomicReplaceCall(args, async_runner, std::move(result));
  } else if (method == "writeNewFile") {
    HandleWriteNewFileCall(args, grants_, async_runner, std::move(result));
  } else if (method == "discardSaveGrant") {
    auto grant = GetStringArg(args, "grant");
    if (!grant.has_value()) {
      result->Error("io");
    } else {
      grants_->DiscardGrant(*grant);
      result->Success();
    }
  } else if (method == "clipboardWrite") {
    HandleClipboardWriteCall(owner, args, std::move(result));
  } else if (method == "clipboardClearIfToken") {
    HandleClipboardClearCall(owner, args, std::move(result));
  } else if (method == "clipboardReadImage") {
    HandleClipboardReadImageCall(owner, args, std::move(result));
  } else if (method == "openURL") {
    auto url = GetStringArg(args, "url");
    result->Success(flutter::EncodableValue(url.has_value() && OpenHttpOrHttpsUrl(*url)));
  } else if (method == "revealInFileManager") {
    auto ref = GetStringArg(args, "reference");
    if (!ref.has_value()) {
      result->Error("invalidReference");
      return;
    }
    auto revealed = RevealReferenceInExplorer(*ref);
    if (!revealed.ok()) {
      ReplyFileOpError(result.get(), *revealed.error);
    } else {
      result->Success();
    }
  } else if (method == "biometricCapability") {
    result->Success(flutter::EncodableValue("unavailable"));
  } else if (method == "keychainPut") {
    // TODO(windows-stage2): Implement TPM-anchored envelope storage after security policy approval.
    result->Error("unavailable");
  } else if (method == "keychainGet") {
    // TODO(windows-stage2): Implement TPM-anchored envelope storage after security policy approval.
    result->Error("unavailable");
  } else if (method == "keychainDelete") {
    // TODO(windows-stage2): Implement TPM-anchored envelope storage after security policy approval.
    result->Error("unavailable");
  } else if (method == "keychainList") {
    // TODO(windows-stage2): Implement TPM-anchored envelope storage after security policy approval.
    result->Error("unavailable");
  } else if (method == "captureScreenImage") {
    // TODO(windows-stage2): Implement Windows Graphics Capture single-frame PNG capture.
    result->Error("unsupported");
  } else if (method == "pickPhotoImage") {
    result->Error("unsupported");
  } else if (method == "captureCameraImage") {
    result->Error("unsupported");
  } else if (method == "openWebAuth") {
    // TODO(windows-stage2): Implement default browser + keelune:// single-instance callback.
    result->Error("unsupported");
  } else if (method == "localIpcListen") {
    // TODO(windows-stage3): Implement current-user Named Pipe IPC for Chrome native messaging.
    result->Error("unsupported");
  } else if (method == "localIpcStop") {
    // TODO(windows-stage3): Implement current-user Named Pipe IPC stop.
    result->Error("unsupported");
  } else if (method == "localIpcSend") {
    // TODO(windows-stage3): Implement current-user Named Pipe IPC frame send.
    result->Error("unsupported");
  } else if (method == "localIpcClose") {
    // TODO(windows-stage3): Implement current-user Named Pipe IPC connection close.
    result->Error("unsupported");
  } else if (method == "setStatusItem") {
    // TODO(windows-stage2): Implement Shell_NotifyIconW tray menu.
    result->Error("unsupported");
  } else if (method == "activateWindow") {
    if (host_ != nullptr) {
      host_->ActivateMainWindow();
      result->Success();
    } else {
      result->Error("notFound");
    }
  } else if (method == "hideWindow") {
    if (host_ != nullptr) {
      host_->HideMainWindow();
      result->Success();
    } else {
      result->Error("invalidArgument");
    }
  } else if (method == "requestApplicationTermination") {
    BeginCloseCoordination("termination");
    result->Success();
  } else if (method == "stateChanged") {
    EmitEventMap(flutter::EncodableMap{
        {flutter::EncodableValue("event"), flutter::EncodableValue("stateChanged")},
    });
    result->Success();
  } else if (method == "windowInsets") {
    result->Success(flutter::EncodableValue(flutter::EncodableMap{
        {flutter::EncodableValue("topInset"), flutter::EncodableValue(0.0)},
        {flutter::EncodableValue("extendsIntoTitlebar"), flutter::EncodableValue(false)},
        {flutter::EncodableValue("controlRects"),
         flutter::EncodableValue(flutter::EncodableList{})},
    }));
  } else if (method == "startWindowDrag") {
    if (host_ != nullptr) {
      host_->StartWindowDrag();
    }
    result->Success();
  } else if (method == "performTitlebarDoubleClick") {
    if (host_ != nullptr) {
      host_->PerformTitlebarDoubleClick();
    }
    result->Success();
  } else if (method == "setSecureInputActive") {
    result->Error("unsupported");
  } else if (method == "setMenuItems") {
    result->Error("unsupported");
  } else if (method == "setWindowPresentation") {
    std::optional<std::wstring> title_w;
    if (auto title = GetStringArg(args, "title")) {
      title_w = Utf16FromUtf8(*title);
    }
    const auto min_w = GetDoubleArg(args, "minWidth");
    const auto min_h = GetDoubleArg(args, "minHeight");
    std::optional<uint32_t> argb;
    if (auto raw_argb = GetIntArg(args, "backgroundArgb")) {
      argb = static_cast<uint32_t>(*raw_argb);
    }
    if (host_ != nullptr) {
      host_->ApplyWindowPresentation(title_w, min_w, min_h, argb);
    }
    result->Success();
  } else if (method == "openWindow") {
    // TODO(windows-stage2): Implement standalone secondary window engine.
    result->Error("unsupported");
  } else if (method == "closeWindow") {
    result->Error("invalidArgument");
  } else if (method == "promptWindowClose") {
    auto request_id = GetStringArg(args, "requestId");
    auto window_id = GetStringArg(args, "windowId");
    auto scope = GetStringArg(args, "scope");
    if (!request_id.has_value() || !window_id.has_value() || *window_id != "main" ||
        !scope.has_value() || (*scope != "window" && *scope != "process") || !methods_) {
      result->Error("invalidArgument");
      return;
    }
    std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> shared(std::move(result));
    auto req_args = std::make_unique<flutter::EncodableValue>(flutter::EncodableMap{
        {flutter::EncodableValue("id"), flutter::EncodableValue(*request_id)},
        {flutter::EncodableValue("scope"), flutter::EncodableValue(*scope)},
    });
    auto reply_handler =
        std::make_unique<flutter::MethodResultFunctions<flutter::EncodableValue>>(
            [shared](const flutter::EncodableValue* value) {
              const bool approved =
                  value != nullptr && std::holds_alternative<bool>(*value) && std::get<bool>(*value);
              shared->Success(flutter::EncodableValue(approved));
            },
            [shared](const std::string&, const std::string&, const flutter::EncodableValue*) {
              shared->Success(flutter::EncodableValue(false));
            },
            [shared]() { shared->Success(flutter::EncodableValue(false)); });
    methods_->InvokeMethod("requestClose", std::move(req_args), std::move(reply_handler));
  } else if (method == "hideSecondaryWindow") {
    result->Error("unsupported");
  } else if (method == "restoreSecondaryWindows") {
    result->Success();
  } else if (method == "completeTermination") {
    result->Success();
    PostCallbackToUi(callback_state_, [state = callback_state_, this]() {
      {
        std::lock_guard<std::mutex> guard(state->mutex);
        if (!state->alive) {
          return;
        }
      }
      BeginTerminationDrain();
    });
  } else {
    result->NotImplemented();
  }
}

}  // namespace keelune::win
