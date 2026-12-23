#include "platform_channel.h"

#include <flutter/event_stream_handler_functions.h>
#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>

#include <utility>

#include "utils.h"
#include "window_manager.h"

namespace keeva::win {

namespace {

const flutter::EncodableMap* AsArgMap(const flutter::EncodableValue* value) {
  if (value == nullptr) {
    return nullptr;
  }
  return std::get_if<flutter::EncodableMap>(value);
}

const flutter::EncodableValue* FindArg(const flutter::EncodableMap* map, const char* key) {
  if (map == nullptr) {
    return nullptr;
  }
  auto it = map->find(flutter::EncodableValue(key));
  if (it == map->end()) {
    return nullptr;
  }
  return &it->second;
}

std::optional<std::string> GetStringArg(const flutter::EncodableMap* map, const char* key) {
  const auto* val = FindArg(map, key);
  if (val == nullptr) {
    return std::nullopt;
  }
  if (const auto* s = std::get_if<std::string>(val)) {
    return *s;
  }
  return std::nullopt;
}

std::optional<int64_t> GetIntArg(const flutter::EncodableMap* map, const char* key) {
  const auto* val = FindArg(map, key);
  if (val == nullptr) {
    return std::nullopt;
  }
  if (const auto* i32 = std::get_if<int32_t>(val)) {
    return static_cast<int64_t>(*i32);
  }
  if (const auto* i64 = std::get_if<int64_t>(val)) {
    return *i64;
  }
  return std::nullopt;
}

std::optional<double> GetDoubleArg(const flutter::EncodableMap* map, const char* key) {
  const auto* val = FindArg(map, key);
  if (val == nullptr) {
    return std::nullopt;
  }
  if (const auto* d = std::get_if<double>(val)) {
    return *d;
  }
  if (const auto* i32 = std::get_if<int32_t>(val)) {
    return static_cast<double>(*i32);
  }
  if (const auto* i64 = std::get_if<int64_t>(val)) {
    return static_cast<double>(*i64);
  }
  return std::nullopt;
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

PlatformChannel::PlatformChannel(flutter::BinaryMessenger* messenger, std::string window_id,
                                 PlatformWindowHost* host)
    : window_id_(std::move(window_id)),
      host_(host),
      callback_state_(std::make_shared<ChannelCallbackState>()) {
  callback_state_->hwnd = host_ != nullptr ? host_->GetWindowHandle() : nullptr;

  methods_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "keeva/ui", &flutter::StandardMethodCodec::GetInstance());
  events_ = std::make_unique<flutter::EventChannel<flutter::EncodableValue>>(
      messenger, "keeva/ui/events", &flutter::StandardMethodCodec::GetInstance());

  methods_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        DispatchMethod(call.method_name(), call.arguments(), std::move(result));
      });

  auto stream_handler = std::make_unique<flutter::StreamHandlerFunctions<flutter::EncodableValue>>(
      [this](const flutter::EncodableValue*,
             std::unique_ptr<flutter::EventSink<flutter::EncodableValue>>&& sink)
          -> std::unique_ptr<flutter::StreamHandlerError<flutter::EncodableValue>> {
        std::optional<std::string> pending;
        {
          std::lock_guard<std::mutex> guard(sink_mutex_);
          event_sink_ = std::move(sink);
          pending = std::move(pending_argument_);
          pending_argument_.reset();
        }
        if (pending.has_value()) {
          EmitEventMap({
              {flutter::EncodableValue("event"), flutter::EncodableValue("windowArgument")},
              {flutter::EncodableValue("windowId"), flutter::EncodableValue(window_id_)},
              {flutter::EncodableValue("argument"), flutter::EncodableValue(*pending)},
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

  if (host_ != nullptr) {
    host_->NotifyUiAttached(window_id_, true);
    ui_attached_notified_ = true;
  }
}

PlatformChannel::~PlatformChannel() {
  Shutdown();
}

void PlatformChannel::Shutdown() {
  CancelWindowWillCloseDrain();
  HWND hwnd = nullptr;
  {
    std::lock_guard<std::mutex> lock(callback_state_->mutex);
    hwnd = callback_state_->hwnd;
    callback_state_->alive = false;
    callback_state_->hwnd = nullptr;
    while (!callback_state_->queue.empty()) {
      callback_state_->queue.pop();
    }
  }
  if (hwnd != nullptr) {
    ::KillTimer(hwnd, kWindowDrainTimerId);
  }
  {
    std::lock_guard<std::mutex> guard(sink_mutex_);
    event_sink_.reset();
    pending_argument_.reset();
  }
  if (methods_) {
    methods_->SetMethodCallHandler(nullptr);
  }
  if (events_) {
    events_->SetStreamHandler(nullptr);
  }
  if (ui_attached_notified_ && host_ != nullptr) {
    ui_attached_notified_ = false;
    host_->NotifyUiAttached(window_id_, false);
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

bool PlatformChannel::EmitEventMap(flutter::EncodableMap payload) {
  std::lock_guard<std::mutex> guard(sink_mutex_);
  if (!event_sink_) {
    return false;
  }
  event_sink_->Success(flutter::EncodableValue(std::move(payload)));
  return true;
}

bool PlatformChannel::MatchesThisWindow(const flutter::EncodableMap* args) const {
  const auto* raw = FindArg(args, "windowId");
  if (raw == nullptr || raw->IsNull()) {
    return true;
  }
  const auto* target = std::get_if<std::string>(raw);
  return target != nullptr && *target == window_id_;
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
          {flutter::EncodableValue("windowId"), flutter::EncodableValue(window_id_)},
          {flutter::EncodableValue("insets"), flutter::EncodableValue(EncodeWindowInsets(current))},
      })) {
    last_insets_ = current;
  }
}

void PlatformChannel::DeliverWindowArgument(std::string argument) {
  if (!EmitEventMap({
          {flutter::EncodableValue("event"), flutter::EncodableValue("windowArgument")},
          {flutter::EncodableValue("windowId"), flutter::EncodableValue(window_id_)},
          {flutter::EncodableValue("argument"), flutter::EncodableValue(argument)},
      })) {
    std::lock_guard<std::mutex> guard(sink_mutex_);
    pending_argument_ = std::move(argument);
  }
}

bool PlatformChannel::EmitFileDrop(const std::string& handle) {
  return EmitEventMap({
      {flutter::EncodableValue("event"), flutter::EncodableValue("fileDropped")},
      {flutter::EncodableValue("handle"), flutter::EncodableValue(handle)},
  });
}

void PlatformChannel::InvokeRequestClose(
    const std::string& request_id,
    const std::string& scope,
    std::function<void(bool)> on_reply) {
  if (!on_reply) {
    return;
  }
  if (!methods_) {
    on_reply(false);
    return;
  }
  auto state = callback_state_;
  auto shared_cb = std::make_shared<std::function<void(bool)>>(std::move(on_reply));
  auto req_args = std::make_unique<flutter::EncodableValue>(flutter::EncodableMap{
      {flutter::EncodableValue("id"), flutter::EncodableValue(request_id)},
      {flutter::EncodableValue("scope"), flutter::EncodableValue(scope)},
  });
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

void PlatformChannel::BeginWindowWillCloseDrain(std::function<void()> on_done) {
  if (drain_active_) {
    if (on_done) {
      auto prev = std::move(drain_complete_);
      drain_complete_ = [prev = std::move(prev), next = std::move(on_done)]() mutable {
        if (prev) {
          prev();
        }
        next();
      };
    }
    return;
  }
  drain_active_ = true;
  drain_settled_ = std::make_shared<bool>(false);
  drain_complete_ = std::move(on_done);
  auto settled = drain_settled_;
  auto state = callback_state_;

  auto finish = [this, state, settled]() mutable {
    {
      std::lock_guard<std::mutex> guard(state->mutex);
      if (!state->alive || *settled) {
        return;
      }
      *settled = true;
      if (state->hwnd != nullptr) {
        ::KillTimer(state->hwnd, kWindowDrainTimerId);
      }
    }
    drain_active_ = false;
    auto cb = std::move(drain_complete_);
    drain_complete_ = nullptr;
    drain_settled_.reset();
    if (cb) {
      cb();
    }
  };

  HWND hwnd = host_ != nullptr ? host_->GetWindowHandle() : nullptr;
  if (hwnd == nullptr || ::SetTimer(hwnd, kWindowDrainTimerId, 10000, nullptr) == 0 || !methods_) {
    finish();
    return;
  }
  auto args = std::make_unique<flutter::EncodableValue>(flutter::EncodableMap{
      {flutter::EncodableValue("windowId"), flutter::EncodableValue(window_id_)},
  });
  auto reply = std::make_unique<flutter::MethodResultFunctions<flutter::EncodableValue>>(
      [finish](const flutter::EncodableValue*) mutable { finish(); },
      [finish](const std::string&, const std::string&, const flutter::EncodableValue*) mutable {
        finish();
      },
      [finish]() mutable { finish(); });
  methods_->InvokeMethod("windowWillClose", std::move(args), std::move(reply));
}

void PlatformChannel::CancelWindowWillCloseDrain() {
  if (drain_settled_) {
    *drain_settled_ = true;
  }
  drain_active_ = false;
  drain_complete_ = nullptr;
  drain_settled_.reset();
  if (host_ != nullptr && host_->GetWindowHandle() != nullptr) {
    ::KillTimer(host_->GetWindowHandle(), kWindowDrainTimerId);
  }
}

void PlatformChannel::OnDrainTimeout() {
  if (!drain_active_) {
    return;
  }
  if (drain_settled_) {
    *drain_settled_ = true;
  }
  drain_active_ = false;
  if (host_ != nullptr && host_->GetWindowHandle() != nullptr) {
    ::KillTimer(host_->GetWindowHandle(), kWindowDrainTimerId);
  }
  auto cb = std::move(drain_complete_);
  drain_complete_ = nullptr;
  drain_settled_.reset();
  if (cb) {
    cb();
  }
}

void PlatformChannel::DispatchMethod(
    const std::string& method,
    const flutter::EncodableValue* arguments,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto* args = AsArgMap(arguments);
  if (args != nullptr) {
    const auto* raw_id = FindArg(args, "windowId");
    if (raw_id != nullptr && !raw_id->IsNull()) {
      const auto* id_str = std::get_if<std::string>(raw_id);
      if (id_str == nullptr || id_str->empty()) {
        result->Error("invalidArgument");
        return;
      }
    }
  }

  if (method == "openWindow") {
    WindowManager* manager = host_ != nullptr ? host_->GetWindowManager() : nullptr;
    auto id = GetStringArg(args, "id");
    auto entrypoint = GetStringArg(args, "main");
    if (manager == nullptr || !id.has_value() || id->empty() || *id == "main") {
      result->Error("invalidArgument");
      return;
    }
    OpenWindowSpec spec;
    spec.id = std::move(*id);
    spec.entrypoint = (entrypoint.has_value() && !entrypoint->empty()) ? std::move(*entrypoint)
                                                                       : std::string("settingsMain");
    if (spec.entrypoint != "settingsMain") {
      result->Error("invalidArgument");
      return;
    }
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
    manager->OpenSecondaryWindow(std::move(spec), [shared](std::optional<std::string> err) {
      if (err.has_value()) {
        shared->Error(*err);
      } else {
        shared->Success();
      }
    });
  } else if (method == "closeWindow") {
    if (!MatchesThisWindow(args)) {
      result->Error("notFound");
      return;
    }
    if (host_ != nullptr) {
      host_->RequestClose();
    }
    result->Success();
  } else if (method == "activateWindow") {
    if (!MatchesThisWindow(args)) {
      result->Error("notFound");
      return;
    }
    if (host_ != nullptr) {
      host_->ActivateWindow();
      result->Success();
    } else {
      result->Error("notFound");
    }
  } else if (method == "windowInsets") {
    if (!MatchesThisWindow(args)) {
      result->Error("notFound");
      return;
    }
    const auto current = host_ != nullptr ? host_->GetWindowChromeInsets() : WindowChromeInsets{};
    last_insets_ = current;
    result->Success(flutter::EncodableValue(EncodeWindowInsets(current)));
  } else if (method == "startWindowDrag") {
    if (!MatchesThisWindow(args)) {
      result->Error("notFound");
      return;
    }
    if (host_ != nullptr) {
      host_->StartWindowDrag();
    }
    result->Success();
  } else if (method == "performTitlebarDoubleClick") {
    if (!MatchesThisWindow(args)) {
      result->Error("notFound");
      return;
    }
    if (host_ != nullptr) {
      host_->PerformTitlebarDoubleClick();
    }
    result->Success();
  } else if (method == "performWindowControl") {
    if (!MatchesThisWindow(args)) {
      result->Error("notFound");
      return;
    }
    auto action = GetStringArg(args, "action");
    if (!action.has_value()) {
      result->Error("invalidArgument");
      return;
    }
    if (host_ == nullptr || !host_->PerformWindowControl(*action)) {
      result->Error("invalidArgument");
      return;
    }
    result->Success();
  } else if (method == "setSecureInputActive") {
    result->Error("unsupported");
  } else if (method == "setMenuItems") {
    result->Error("unsupported");
  } else if (method == "setWindowPresentation") {
    if (!MatchesThisWindow(args)) {
      result->Error("notFound");
      return;
    }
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
  } else {
    result->NotImplemented();
  }
}

}  // namespace keeva::win
