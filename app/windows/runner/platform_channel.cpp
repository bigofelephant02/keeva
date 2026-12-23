#include "platform_channel.h"

#include <flutter/event_stream_handler_functions.h>
#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>

#include <array>
#include <thread>
#include <utility>

#include "platform_channel_handlers.h"
#include "utils.h"

namespace keeva::win {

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

flutter::EncodableMap EncodeWindowInsets(const WindowChromeInsets& insets) {
  flutter::EncodableList control_rects;
  if (insets.control_width > 0.0 && insets.control_height > 0.0) {
    control_rects.emplace_back(flutter::EncodableMap{
        {flutter::EncodableValue("x"), flutter::EncodableValue(insets.control_x)},
        {flutter::EncodableValue("y"), flutter::EncodableValue(insets.control_y)},
        {flutter::EncodableValue("width"), flutter::EncodableValue(insets.control_width)},
        {flutter::EncodableValue("height"), flutter::EncodableValue(insets.control_height)},
    });
  }
  return flutter::EncodableMap{
      {flutter::EncodableValue("topInset"), flutter::EncodableValue(insets.top_inset)},
      {flutter::EncodableValue("extendsIntoTitlebar"),
       flutter::EncodableValue(insets.extends_into_titlebar)},
      {flutter::EncodableValue("isMaximized"), flutter::EncodableValue(insets.is_maximized)},
      {flutter::EncodableValue("controlRects"), flutter::EncodableValue(std::move(control_rects))},
  };
}

}  // namespace

PlatformChannel::PlatformChannel(flutter::BinaryMessenger* messenger, PlatformWindowHost* host)
    : host_(host),
      drops_(std::make_shared<DroppedFileHandles>()),
      grants_(std::make_shared<SaveGrantStore>()),
      secure_store_(WindowsSecureStore::CreateDefault()),
      callback_state_(std::make_shared<ChannelCallbackState>()) {
  callback_state_->hwnd = host_ != nullptr ? host_->GetWindowHandle() : nullptr;
  if (host_ != nullptr) {
    auto state = callback_state_;
    local_ipc_ = std::make_shared<LocalIpcServer>(
        [this, state](LocalIpcEventPayload payload) mutable {
          auto shared_payload = std::make_shared<LocalIpcEventPayload>(std::move(payload));
          PostCallbackToUi(state, [this, shared_payload]() {
            if (shared_payload) {
              EmitLocalIpcEvent(std::move(*shared_payload));
              SecureWipe(shared_payload->bytes);
            }
          });
        });
  }

  methods_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "keeva/platform", &flutter::StandardMethodCodec::GetInstance());
  events_ = std::make_unique<flutter::EventChannel<flutter::EncodableValue>>(
      messenger, "keeva/platform/events", &flutter::StandardMethodCodec::GetInstance());

  methods_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        DispatchMethod(call.method_name(), call.arguments(), std::move(result));
      });

  auto stream_handler = std::make_unique<flutter::StreamHandlerFunctions<flutter::EncodableValue>>(
      [this](const flutter::EncodableValue*,
             std::unique_ptr<flutter::EventSink<flutter::EncodableValue>>&& sink)
          -> std::unique_ptr<flutter::StreamHandlerError<flutter::EncodableValue>> {
        std::vector<std::pair<std::string, std::string>> pending_args;
        {
          std::lock_guard<std::mutex> guard(sink_mutex_);
          event_sink_ = std::move(sink);
          pending_args.swap(pending_window_arguments_);
        }
        for (const auto& arg : pending_args) {
          EmitEventMap({
              {flutter::EncodableValue("event"), flutter::EncodableValue("windowArgument")},
              {flutter::EncodableValue("windowId"), flutter::EncodableValue(arg.first)},
              {flutter::EncodableValue("argument"), flutter::EncodableValue(arg.second)},
          });
        }
        EmitWindowInsetsIfChanged();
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
  if (host_ != nullptr) {
    host_->CancelActiveWebAuth();
  }
  if (secure_store_) {
    secure_store_->CancelPendingAuth();
  }
  if (local_ipc_) {
    local_ipc_->Shutdown();
    local_ipc_.reset();
  }
  HWND hwnd = nullptr;
  {
    std::unique_lock<std::mutex> lock(callback_state_->mutex);
    hwnd = callback_state_->hwnd;
    callback_state_->alive = false;
    callback_state_->hwnd = nullptr;
    while (!callback_state_->queue.empty()) {
      callback_state_->queue.pop();
    }
    callback_state_->workers_cv.wait(
        lock, [this]() { return callback_state_->active_workers == 0; });
  }
  if (hwnd != nullptr) {
    ::KillTimer(hwnd, kTerminationDrainTimerId);
  }
  drain_timeout_callback_ = nullptr;
  for (auto& [_, drain] : secondary_drains_) {
    *drain.settled = true;
    if (host_ != nullptr) {
      ::KillTimer(host_->GetWindowHandle(), drain.timer);
    }
  }
  secondary_drains_.clear();
  {
    std::lock_guard<std::mutex> guard(sink_mutex_);
    event_sink_.reset();
    pending_window_arguments_.clear();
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

void PlatformChannel::EmitPeerStateChanged() {
  EmitEventMap({
      {flutter::EncodableValue("event"), flutter::EncodableValue("stateChanged")},
  });
}

void PlatformChannel::EmitMenuSelected(const std::string& reference) {
  EmitEventMap({
      {flutter::EncodableValue("event"), flutter::EncodableValue("menuSelected")},
      {flutter::EncodableValue("item"), flutter::EncodableValue(reference)},
  });
}

void PlatformChannel::EmitLocalIpcEvent(LocalIpcEventPayload payload) {
  switch (payload.kind) {
    case LocalIpcEventPayload::Kind::kConnected:
      EmitEventMap({
          {flutter::EncodableValue("event"), flutter::EncodableValue("localIpcConnected")},
          {flutter::EncodableValue("connectionId"), flutter::EncodableValue(payload.connection_id)},
          {flutter::EncodableValue("peer"), flutter::EncodableValue(payload.peer)},
      });
      break;
    case LocalIpcEventPayload::Kind::kMessage: {
      flutter::EncodableValue raw(flutter::EncodableMap{
          {flutter::EncodableValue("event"), flutter::EncodableValue("localIpcMessage")},
          {flutter::EncodableValue("connectionId"), flutter::EncodableValue(payload.connection_id)},
          {flutter::EncodableValue("bytes"), flutter::EncodableValue(std::move(payload.bytes))},
      });
      SecureWipe(payload.bytes);
      EmitRawEvent(raw);
      if (auto* map = std::get_if<flutter::EncodableMap>(&raw)) {
        auto it = map->find(flutter::EncodableValue("bytes"));
        if (it != map->end()) {
          if (auto* vec = std::get_if<std::vector<uint8_t>>(&it->second)) {
            SecureWipe(*vec);
          }
        }
      }
      break;
    }
    case LocalIpcEventPayload::Kind::kDisconnected:
      EmitEventMap({
          {flutter::EncodableValue("event"), flutter::EncodableValue("localIpcDisconnected")},
          {flutter::EncodableValue("connectionId"), flutter::EncodableValue(payload.connection_id)},
      });
      break;
  }
}

void PlatformChannel::EmitWindowInsetsIfChanged() {
  if (host_ == nullptr) {
    return;
  }
  const WindowChromeInsets current = host_->GetWindowChromeInsets();
  if (last_insets_.has_value() && *last_insets_ == current) {
    return;
  }
  if (EmitEventMap({
          {flutter::EncodableValue("event"), flutter::EncodableValue("windowInsetsChanged")},
          {flutter::EncodableValue("insets"), flutter::EncodableValue(EncodeWindowInsets(current))},
          {flutter::EncodableValue("windowId"), flutter::EncodableValue("main")},
      })) {
    last_insets_ = current;
  }
}

void PlatformChannel::EmitSecondaryWindowInsets(
    const std::string& window_id, const WindowChromeInsets& insets) {
  EmitEventMap({
      {flutter::EncodableValue("event"), flutter::EncodableValue("windowInsetsChanged")},
      {flutter::EncodableValue("windowId"), flutter::EncodableValue(window_id)},
      {flutter::EncodableValue("insets"), flutter::EncodableValue(EncodeWindowInsets(insets))},
  });
}

void PlatformChannel::DeliverWindowArgument(std::string window_id, std::string argument) {
  if (!EmitEventMap({
          {flutter::EncodableValue("event"), flutter::EncodableValue("windowArgument")},
          {flutter::EncodableValue("windowId"), flutter::EncodableValue(window_id)},
          {flutter::EncodableValue("argument"), flutter::EncodableValue(argument)},
      })) {
    std::lock_guard<std::mutex> guard(sink_mutex_);
    pending_window_arguments_.emplace_back(std::move(window_id), std::move(argument));
  }
}

void PlatformChannel::ReceiveFileDrop(std::wstring path) {
  auto reg = drops_->RegisterDrop(std::move(path));
  if (!reg.ok()) {
    return;
  }
  const std::string handle = *reg.value;
  if (!EmitEventMap({
          {flutter::EncodableValue("event"), flutter::EncodableValue("fileDropped")},
          {flutter::EncodableValue("handle"), flutter::EncodableValue(handle)},
      })) {
    drops_->DiscardDrop(handle);
  }
}

void PlatformChannel::BeginCloseCoordination(
    std::string_view kind, const std::vector<std::string>& secondary_window_ids) {
  if (termination_draining_) {
    return;
  }
  if (!methods_) {
    PostApprovedClose(callback_state_);
    return;
  }
  flutter::EncodableList secondary_list;
  secondary_list.reserve(secondary_window_ids.size());
  for (const auto& id : secondary_window_ids) {
    secondary_list.emplace_back(id);
  }
  auto state = callback_state_;
  auto args = std::make_unique<flutter::EncodableValue>(flutter::EncodableMap{
      {flutter::EncodableValue("kind"), flutter::EncodableValue(std::string(kind))},
      {flutter::EncodableValue("secondaryWindowIds"),
       flutter::EncodableValue(std::move(secondary_list))},
  });
  auto reply_handler = std::make_unique<flutter::MethodResultFunctions<flutter::EncodableValue>>(
      [](const flutter::EncodableValue*) {},
      [](const std::string&, const std::string&, const flutter::EncodableValue*) {},
      []() {});
  methods_->InvokeMethod("coordinateTermination", std::move(args), std::move(reply_handler));
}

void PlatformChannel::InvokeRequestClose(
    const std::string& request_id,
    const std::string& scope,
    std::function<void(bool)> on_reply, std::optional<std::string> window_id) {
  if (!on_reply) {
    return;
  }
  if (!methods_) {
    on_reply(false);
    return;
  }
  auto state = callback_state_;
  auto shared_cb = std::make_shared<std::function<void(bool)>>(std::move(on_reply));
  flutter::EncodableMap fields{
      {flutter::EncodableValue("id"), flutter::EncodableValue(request_id)},
      {flutter::EncodableValue("scope"), flutter::EncodableValue(scope)},
  };
  if (window_id.has_value()) {
    fields.emplace(flutter::EncodableValue("windowId"), flutter::EncodableValue(*window_id));
  }
  auto req_args = std::make_unique<flutter::EncodableValue>(std::move(fields));
  auto reply_handler = std::make_unique<flutter::MethodResultFunctions<flutter::EncodableValue>>(
      [state, shared_cb](const flutter::EncodableValue* value) {
        {
          std::lock_guard<std::mutex> guard(state->mutex);
          if (!state->alive) {
            return;
          }
        }
        const bool approved =
            value != nullptr && std::holds_alternative<bool>(*value) && std::get<bool>(*value);
        if (*shared_cb) {
          (*shared_cb)(approved);
        }
      },
      [state, shared_cb](const std::string&, const std::string&, const flutter::EncodableValue*) {
        {
          std::lock_guard<std::mutex> guard(state->mutex);
          if (!state->alive) {
            return;
          }
        }
        if (*shared_cb) {
          (*shared_cb)(false);
        }
      },
      [state, shared_cb]() {
        {
          std::lock_guard<std::mutex> guard(state->mutex);
          if (!state->alive) {
            return;
          }
        }
        if (*shared_cb) {
          (*shared_cb)(false);
        }
      });
  methods_->InvokeMethod("requestClose", std::move(req_args), std::move(reply_handler));
}

void PlatformChannel::CancelSecondaryWindowDrain(const std::string& window_id) {
  auto found = secondary_drains_.find(window_id);
  if (found == secondary_drains_.end()) {
    return;
  }
  *found->second.settled = true;
  ::KillTimer(host_->GetWindowHandle(), found->second.timer);
  secondary_drains_.erase(found);
}

bool PlatformChannel::OnSecondaryWindowDrainTimeout(UINT_PTR timer) {
  for (const auto& [_, drain] : secondary_drains_) {
    if (drain.timer == timer) {
      auto complete = drain.complete;
      complete();
      return true;
    }
  }
  return false;
}

void PlatformChannel::BeginSecondaryWindowDrain(
    const std::string& window_id, int64_t view_id, std::function<void()> finish) {
  if (secondary_drains_.count(window_id) != 0) {
    return;
  }
  auto state = callback_state_;
  auto settled = std::make_shared<bool>(false);
  const UINT_PTR timer = ++next_secondary_timer_;
  auto complete = [this, state, settled, window_id, timer, finish = std::move(finish)]() mutable {
    {
      std::lock_guard<std::mutex> guard(state->mutex);
      if (!state->alive || *settled) {
        return;
      }
    }
    *settled = true;
    ::KillTimer(host_->GetWindowHandle(), timer);
    secondary_drains_.erase(window_id);
    if (finish) {
      finish();
    }
  };
  secondary_drains_.emplace(window_id, SecondaryDrain{timer, settled, complete});
  if (::SetTimer(host_->GetWindowHandle(), timer, 10000, nullptr) == 0 || !methods_) {
    complete();
    return;
  }
  auto args = std::make_unique<flutter::EncodableValue>(flutter::EncodableMap{
      {flutter::EncodableValue("windowId"), flutter::EncodableValue(window_id)},
      {flutter::EncodableValue("viewId"), flutter::EncodableValue(view_id)},
  });
  auto reply = std::make_unique<flutter::MethodResultFunctions<flutter::EncodableValue>>(
      [complete](const flutter::EncodableValue*) mutable { complete(); },
      [complete](const std::string&, const std::string&, const flutter::EncodableValue*) mutable {
        complete();
      },
      [complete]() mutable { complete(); });
  methods_->InvokeMethod("windowWillClose", std::move(args), std::move(reply));
}

void PlatformChannel::BeginWindowDrain(const char* method_name, std::function<void()> on_done) {
  auto settled = std::make_shared<bool>(false);
  auto state = callback_state_;
  auto complete_once = [state, settled, cb = std::move(on_done)]() mutable {
    if (*settled) {
      return;
    }
    *settled = true;
    HWND hwnd = nullptr;
    {
      std::lock_guard<std::mutex> guard(state->mutex);
      if (!state->alive) {
        return;
      }
      hwnd = state->hwnd;
    }
    if (hwnd != nullptr) {
      ::KillTimer(hwnd, kTerminationDrainTimerId);
    }
    if (cb) {
      cb();
    }
  };

  if (termination_draining_) {
    complete_once();
    return;
  }
  termination_draining_ = true;
  drain_timeout_callback_ = complete_once;

  HWND hwnd = host_ != nullptr ? host_->GetWindowHandle() : nullptr;
  if (hwnd != nullptr) {
    ::SetTimer(hwnd, kTerminationDrainTimerId, 10000, nullptr);
  }
  if (!methods_) {
    drain_timeout_callback_ = nullptr;
    complete_once();
    return;
  }
  auto reply_handler = std::make_unique<flutter::MethodResultFunctions<flutter::EncodableValue>>(
      [this, complete_once](const flutter::EncodableValue*) mutable {
        drain_timeout_callback_ = nullptr;
        complete_once();
      },
      [this, complete_once](
          const std::string&, const std::string&, const flutter::EncodableValue*) mutable {
        drain_timeout_callback_ = nullptr;
        complete_once();
      },
      [this, complete_once]() mutable {
        drain_timeout_callback_ = nullptr;
        complete_once();
      });
  methods_->InvokeMethod(method_name, nullptr, std::move(reply_handler));
}

void PlatformChannel::OnTerminationDrainTimeout() {
  if (!termination_draining_) {
    return;
  }
  if (drain_timeout_callback_) {
    auto cb = std::move(drain_timeout_callback_);
    drain_timeout_callback_ = nullptr;
    cb();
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
  auto target_window_id = GetStringArg(args, "windowId");
  if (args != nullptr) {
    const auto raw = args->find(flutter::EncodableValue("windowId"));
    if (raw != args->end() && !raw->second.IsNull() &&
        (!target_window_id.has_value() || target_window_id->empty())) {
      result->Error("invalidArgument");
      return;
    }
  }
  WindowManager* window_manager = host_ != nullptr ? host_->GetWindowManager() : nullptr;
  const bool secondary_target = target_window_id.has_value() && *target_window_id != "main";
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
    HandleCreateReferenceCall(args, drops_, async_runner, std::move(result));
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
    HandleClipboardReadImageCall(owner, args, async_runner, std::move(result));
  } else if (method == "openURL") {
    auto url = GetStringArg(args, "url");
    result->Success(flutter::EncodableValue(url.has_value() && OpenHttpOrHttpsUrl(*url)));
  } else if (method == "revealInFileManager") {
    auto ref = GetStringArg(args, "reference");
    if (!ref.has_value()) {
      result->Error("invalidReference");
      return;
    }
    std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> shared(std::move(result));
    RunAsync([shared, target = std::move(*ref)](auto post) {
      auto revealed = RevealReferenceInExplorer(target);
      post([shared, revealed = std::move(revealed)]() {
        if (!revealed.ok()) {
          ReplyFileOpError(shared.get(), *revealed.error);
        } else {
          shared->Success();
        }
      });
    });
  } else if (method == "biometricCapability") {
    std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> shared(std::move(result));
    auto store = secure_store_;
    RunAsync([shared, store](auto post) {
      std::string cap = store ? store->BiometricCapability() : std::string("unavailable");
      post([shared, cap = std::move(cap)]() {
        shared->Success(flutter::EncodableValue(cap));
      });
    });
  } else if (method == "keychainPut") {
    auto account = GetStringArg(args, "account");
    auto bytes = GetBytesArg(args, "bytes");
    auto policy = GetStringArg(args, "policy");
    auto prompt = GetStringArg(args, "prompt");
    if (!account.has_value() || !bytes.has_value() || !policy.has_value() ||
        !prompt.has_value()) {
      if (bytes.has_value()) {
        SecureWipe(*bytes);
      }
      result->Error("invalidArgument");
      return;
    }
    std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> shared(std::move(result));
    auto store = secure_store_;
    const std::optional<uint64_t> auth_gen =
        store ? std::optional<uint64_t>(store->CurrentAuthGeneration()) : std::nullopt;
    RunAsync([shared,
              store,
              owner,
              auth_gen,
              account = std::move(*account),
              payload = std::move(*bytes),
              policy = std::move(*policy),
              prompt = std::move(*prompt)](auto post) mutable {
      auto put_res = store
          ? store->Put(owner, account, payload, policy, prompt, auth_gen)
          : FileResult<bool>::Err("unavailable");
      SecureWipe(payload);
      post([shared, put_res = std::move(put_res)]() {
        if (!put_res.ok()) {
          ReplyFileOpError(shared.get(), *put_res.error);
        } else {
          shared->Success();
        }
      });
    });
  } else if (method == "keychainGet") {
    auto account = GetStringArg(args, "account");
    auto prompt = GetStringArg(args, "prompt");
    if (!account.has_value() || !prompt.has_value()) {
      result->Error("invalidArgument");
      return;
    }
    std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> shared(std::move(result));
    auto store = secure_store_;
    const std::optional<uint64_t> auth_gen =
        store ? std::optional<uint64_t>(store->CurrentAuthGeneration()) : std::nullopt;
    RunAsync([shared,
              store,
              owner,
              auth_gen,
              account = std::move(*account),
              prompt = std::move(*prompt)](auto post) mutable {
      auto get_res = store
          ? store->Get(owner, account, prompt, auth_gen)
          : FileResult<std::vector<uint8_t>>::Err("unavailable");
      post([shared, get_res = std::move(get_res)]() mutable {
        if (!get_res.ok()) {
          ReplyFileOpError(shared.get(), *get_res.error);
          return;
        }
        flutter::EncodableValue reply_value(std::move(*get_res.value));
        SecureWipe(*get_res.value);
        shared->Success(reply_value);
        if (auto* vec = std::get_if<std::vector<uint8_t>>(&reply_value)) {
          SecureWipe(*vec);
        }
      });
    });
  } else if (method == "keychainDelete") {
    auto account = GetStringArg(args, "account");
    if (!account.has_value()) {
      result->Error("invalidArgument");
      return;
    }
    std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> shared(std::move(result));
    auto store = secure_store_;
    RunAsync([shared, store, account = std::move(*account)](auto post) {
      auto del_res = store
          ? store->Delete(account)
          : FileResult<bool>::Err("unavailable");
      post([shared, del_res = std::move(del_res)]() {
        if (!del_res.ok()) {
          ReplyFileOpError(shared.get(), *del_res.error);
        } else {
          shared->Success();
        }
      });
    });
  } else if (method == "keychainList") {
    std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> shared(std::move(result));
    auto store = secure_store_;
    RunAsync([shared, store](auto post) {
      auto list_res = store
          ? store->List()
          : FileResult<std::vector<std::string>>::Err("unavailable");
      post([shared, list_res = std::move(list_res)]() {
        if (!list_res.ok()) {
          ReplyFileOpError(shared.get(), *list_res.error);
          return;
        }
        flutter::EncodableList list;
        list.reserve(list_res.value->size());
        for (const auto& account : *list_res.value) {
          list.emplace_back(account);
        }
        shared->Success(flutter::EncodableValue(std::move(list)));
      });
    });
  } else if (method == "captureScreenImage") {
    const std::vector<HWND> extra_windows =
        window_manager != nullptr ? window_manager->OpenSecondaryHandles() : std::vector<HWND>{};
    HandleCaptureScreenImageCall(owner, extra_windows, args, async_runner, std::move(result));
  } else if (method == "pickPhotoImage") {
    result->Error("unsupported");
  } else if (method == "captureCameraImage") {
    result->Error("unsupported");
  } else if (method == "openWebAuth") {
    if (host_ == nullptr) {
      result->Error("unsupported");
      return;
    }
    auto auth_url = GetStringArg(args, "authUrl");
    auto callback_scheme = GetStringArg(args, "callbackScheme");
    if (!auth_url.has_value() || !callback_scheme.has_value()) {
      if (auth_url.has_value()) {
        SecureWipe(*auth_url);
      }
      result->Error("invalidArgument");
      return;
    }
    std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> shared(std::move(result));
    host_->StartWebAuth(
        *auth_url,
        *callback_scheme,
        [shared](WebAuthOutcome outcome) mutable {
          if (outcome.ok) {
            flutter::EncodableValue reply_value(std::move(outcome.callback_url));
            SecureWipe(outcome.callback_url);
            shared->Success(reply_value);
            if (auto* text = std::get_if<std::string>(&reply_value)) {
              SecureWipe(*text);
            }
          } else {
            shared->Error(outcome.error_code);
          }
        });
    SecureWipe(*auth_url);
  } else if (method == "localIpcListen") {
    if (!local_ipc_) {
      result->Error("unsupported");
      return;
    }
    auto endpoint = GetStringArg(args, "endpoint");
    if (!endpoint.has_value()) {
      result->Error("io");
      return;
    }
    std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> shared(std::move(result));
    auto ipc = local_ipc_;
    RunAsync([shared, ipc, endpoint = std::move(*endpoint)](auto post) {
      auto res = ipc->Listen(endpoint);
      post([shared, res = std::move(res)]() {
        if (!res.ok()) {
          ReplyFileOpError(shared.get(), *res.error);
        } else {
          shared->Success();
        }
      });
    });
  } else if (method == "localIpcStop") {
    if (!local_ipc_) {
      result->Error("unsupported");
      return;
    }
    auto endpoint = GetStringArg(args, "endpoint");
    if (!endpoint.has_value()) {
      result->Error("io");
      return;
    }
    std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> shared(std::move(result));
    auto ipc = local_ipc_;
    RunAsync([shared, ipc, endpoint = std::move(*endpoint)](auto post) {
      auto res = ipc->Stop(endpoint);
      post([shared, res = std::move(res)]() {
        if (!res.ok()) {
          ReplyFileOpError(shared.get(), *res.error);
        } else {
          shared->Success();
        }
      });
    });
  } else if (method == "localIpcSend") {
    auto bytes = GetBytesArg(args, "bytes");
    auto connection_id = GetStringArg(args, "connectionId");
    if (!local_ipc_) {
      if (bytes.has_value()) {
        SecureWipe(*bytes);
      }
      result->Error("unsupported");
      return;
    }
    if (!connection_id.has_value() || !bytes.has_value()) {
      if (bytes.has_value()) {
        SecureWipe(*bytes);
      }
      result->Error("io");
      return;
    }
    std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> shared(std::move(result));
    auto ipc = local_ipc_;
    RunAsync([shared,
              ipc,
              connection_id = std::move(*connection_id),
              payload = std::move(*bytes)](auto post) mutable {
      auto res = ipc->Send(connection_id, payload);
      SecureWipe(payload);
      post([shared, res = std::move(res)]() {
        if (!res.ok()) {
          ReplyFileOpError(shared.get(), *res.error);
        } else {
          shared->Success();
        }
      });
    });
  } else if (method == "localIpcClose") {
    if (!local_ipc_) {
      result->Error("unsupported");
      return;
    }
    auto connection_id = GetStringArg(args, "connectionId");
    if (!connection_id.has_value()) {
      result->Error("io");
      return;
    }
    std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> shared(std::move(result));
    auto ipc = local_ipc_;
    RunAsync([shared, ipc, connection_id = std::move(*connection_id)](auto post) {
      auto res = ipc->Close(connection_id);
      post([shared, res = std::move(res)]() {
        if (!res.ok()) {
          ReplyFileOpError(shared.get(), *res.error);
        } else {
          shared->Success();
        }
      });
    });
  } else if (method == "setStatusItem") {
    if (host_ == nullptr) {
      result->Error("invalidArgument");
      return;
    }
    if (arguments == nullptr || arguments->IsNull()) {
      if (host_->SetStatusItem(std::nullopt)) {
        result->Success();
      } else {
        result->Error("invalidArgument");
      }
      return;
    }
    auto parsed = ParseTrayItemPresentation(arguments);
    if (!parsed.has_value() || !host_->SetStatusItem(std::move(*parsed))) {
      result->Error("invalidArgument");
      return;
    }
    result->Success();
  } else if (method == "activateWindow") {
    if (host_ != nullptr) {
      host_->ActivateMainWindow();
      result->Success();
    } else {
      result->Error("notFound");
    }
  } else if (method == "hideWindow") {
    if (host_ != nullptr) {
      host_->CancelActiveWebAuth();
      if (secure_store_) {
        secure_store_->CancelPendingAuth();
      }
      host_->HideMainWindow();
      result->Success();
    } else {
      result->Error("invalidArgument");
    }
  } else if (method == "requestApplicationTermination") {
    WindowManager* manager = host_ != nullptr ? host_->GetWindowManager() : nullptr;
    if (manager != nullptr) {
      manager->BeginMainCloseCoordination("termination");
    }
    result->Success();
  } else if (method == "stateChanged") {
    WindowManager* manager = host_ != nullptr ? host_->GetWindowManager() : nullptr;
    if (manager != nullptr) {
      manager->BroadcastStateChanged(this);
    }
    result->Success();
  } else if (method == "windowInsets") {
    if (secondary_target) {
      const auto insets = window_manager != nullptr
                              ? window_manager->GetSecondaryChromeInsets(*target_window_id) : std::nullopt;
      if (!insets.has_value()) {
        result->Error("notFound");
        return;
      }
      result->Success(flutter::EncodableValue(EncodeWindowInsets(*insets)));
      return;
    }
    const auto current = host_ != nullptr ? host_->GetWindowChromeInsets() : WindowChromeInsets{};
    last_insets_ = current;
    result->Success(flutter::EncodableValue(EncodeWindowInsets(current)));
  } else if (method == "startWindowDrag") {
    if (secondary_target) {
      if (window_manager == nullptr || !window_manager->StartSecondaryWindowDrag(*target_window_id)) {
        result->Error("notFound");
        return;
      }
    } else if (host_ != nullptr) {
      host_->StartWindowDrag();
    }
    result->Success();
  } else if (method == "performTitlebarDoubleClick") {
    if (secondary_target) {
      if (window_manager == nullptr || !window_manager->PerformSecondaryTitlebarDoubleClick(*target_window_id)) {
        result->Error("notFound");
        return;
      }
    } else if (host_ != nullptr) {
      host_->PerformTitlebarDoubleClick();
    }
    result->Success();
  } else if (method == "performWindowControl") {
    auto action = GetStringArg(args, "action");
    if (!action.has_value()) {
      result->Error("invalidArgument");
      return;
    }
    const bool performed = secondary_target
        ? window_manager != nullptr && window_manager->PerformSecondaryWindowControl(*target_window_id, *action)
        : host_ != nullptr && host_->PerformWindowControl(*action);
    if (!performed) {
      result->Error("invalidArgument");
      return;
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
    if (secondary_target) {
      if (window_manager == nullptr ||
          !window_manager->ApplySecondaryPresentation(*target_window_id, title_w, min_w, min_h, argb)) {
        result->Error("notFound");
        return;
      }
    } else if (host_ != nullptr) {
      host_->ApplyWindowPresentation(title_w, min_w, min_h, argb);
    }
    result->Success();
  } else if (method == "openWindow") {
    WindowManager* manager = host_ != nullptr ? host_->GetWindowManager() : nullptr;
    auto id = GetStringArg(args, "id");
    if (manager == nullptr || !id.has_value() || id->empty() || *id == "main") {
      result->Error("invalidArgument");
      return;
    }
    OpenWindowSpec spec;
    spec.id = std::move(*id);
    if (auto title = GetStringArg(args, "title")) {
      spec.title = Utf16FromUtf8(*title);
    }
    spec.argument = GetStringArg(args, "argument");
    spec.initial_width = GetDoubleArg(args, "initialWidth");
    spec.initial_height = GetDoubleArg(args, "initialHeight");
    spec.min_width = GetDoubleArg(args, "minWidth");
    spec.min_height = GetDoubleArg(args, "minHeight");
    if (auto raw_argb = GetIntArg(args, "backgroundArgb")) {
      spec.background_argb = static_cast<uint32_t>(*raw_argb);
    }
    std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> shared(std::move(result));
    manager->OpenSecondaryWindow(std::move(spec), [shared](std::optional<int64_t> view_id, std::optional<std::string> err) {
      if (err.has_value()) {
        shared->Error(*err);
      } else if (view_id.has_value()) {
        shared->Success(flutter::EncodableValue(*view_id));
      } else {
        shared->Error("failed");
      }
    });
  } else if (method == "closeWindow") {
    if (secondary_target) {
      if (window_manager == nullptr || !window_manager->GetSecondaryChromeInsets(*target_window_id).has_value()) {
        result->Error("notFound");
        return;
      }
      window_manager->RequestSecondaryClose(*target_window_id);
    } else if (host_ != nullptr) {
      host_->RequestSecondaryClose();
    }
    result->Success();
  } else if (method == "closeSecondaryWindows") {
    WindowManager* manager = host_ != nullptr ? host_->GetWindowManager() : nullptr;
    if (host_ == nullptr || manager == nullptr) {
      result->Error("unsupported");
      return;
    }
    manager->CloseAllSecondaryWindows();
    result->Success();
  } else if (method == "promptWindowClose") {
    WindowManager* manager = host_ != nullptr ? host_->GetWindowManager() : nullptr;
    if (host_ == nullptr || manager == nullptr) {
      result->Error("unsupported");
      return;
    }
    auto request_id = GetStringArg(args, "requestId");
    auto window_id = GetStringArg(args, "windowId");
    auto scope = GetStringArg(args, "scope");
    if (!request_id.has_value() || request_id->empty() ||
        !window_id.has_value() || window_id->empty() ||
        !scope.has_value() || scope->empty()) {
      result->Error("invalidArgument");
      return;
    }
    std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> shared(std::move(result));
    manager->PromptWindowClose(
        *request_id, *window_id, *scope,
        [shared](std::optional<bool> approved, std::optional<std::string> err) {
          if (err.has_value()) {
            shared->Error(*err);
          } else {
            shared->Success(flutter::EncodableValue(approved.value_or(false)));
          }
        });
  } else if (method == "hideSecondaryWindow") {
    WindowManager* manager = host_ != nullptr ? host_->GetWindowManager() : nullptr;
    if (host_ == nullptr || manager == nullptr) {
      result->Error("unsupported");
      return;
    }
    auto window_id = GetStringArg(args, "windowId");
    if (!window_id.has_value() || window_id->empty() || *window_id == "main") {
      result->Error("invalidArgument");
      return;
    }
    if (const auto err = manager->HideSecondaryWindow(*window_id)) {
      result->Error(*err);
    } else {
      result->Success();
    }
  } else if (method == "restoreSecondaryWindows") {
    WindowManager* manager = host_ != nullptr ? host_->GetWindowManager() : nullptr;
    if (host_ == nullptr || manager == nullptr) {
      result->Error("unsupported");
      return;
    }
    const auto window_ids = GetStringListArg(args, "windowIds");
    manager->RestoreSecondaryWindows(window_ids);
    result->Success();
  } else if (method == "completeTermination") {
    WindowManager* manager = host_ != nullptr ? host_->GetWindowManager() : nullptr;
    if (host_ == nullptr || manager == nullptr) {
      result->Error("unsupported");
      return;
    }
    const auto close_ids = GetStringListArg(args, "closeWindowIds");
    for (const auto& id : close_ids) {
      if (id.empty() || id == "main") {
        result->Error("invalidArgument");
        return;
      }
    }
    std::shared_ptr<flutter::MethodResult<flutter::EncodableValue>> shared(std::move(result));
    manager->CompleteTermination(close_ids, [shared](std::optional<std::string> err) {
      if (err.has_value()) {
        shared->Error(*err);
      } else {
        shared->Success();
      }
    });
  } else {
    result->NotImplemented();
  }
}

}  // namespace keeva::win
