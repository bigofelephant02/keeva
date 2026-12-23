#include "platform_channel.h"

#include <utility>

#include "../../../crates/keeva_facade/include/keeva_host.h"
#include "window_manager.h"

namespace keeva::linux_host {

namespace {

constexpr guint kDrainTimeoutMs = 1500;

FlValue* LookupArg(FlValue* map, const char* key) {
  if (map == nullptr || fl_value_get_type(map) != FL_VALUE_TYPE_MAP) {
    return nullptr;
  }
  return fl_value_lookup_string(map, key);
}

std::optional<std::string> GetStringArg(FlValue* map, const char* key) {
  FlValue* val = LookupArg(map, key);
  if (val != nullptr && fl_value_get_type(val) == FL_VALUE_TYPE_STRING) {
    return std::string(fl_value_get_string(val));
  }
  return std::nullopt;
}

std::optional<int64_t> GetIntArg(FlValue* map, const char* key) {
  FlValue* val = LookupArg(map, key);
  if (val != nullptr && fl_value_get_type(val) == FL_VALUE_TYPE_INT) {
    return fl_value_get_int(val);
  }
  return std::nullopt;
}

std::optional<double> GetDoubleArg(FlValue* map, const char* key) {
  FlValue* val = LookupArg(map, key);
  if (val == nullptr) {
    return std::nullopt;
  }
  const auto type = fl_value_get_type(val);
  if (type == FL_VALUE_TYPE_FLOAT) {
    return fl_value_get_float(val);
  }
  if (type == FL_VALUE_TYPE_INT) {
    return static_cast<double>(fl_value_get_int(val));
  }
  return std::nullopt;
}

FlValue* EncodeWindowInsets(const WindowChromeInsets& insets) {
  FlValue* map = fl_value_new_map();
  FlValue* control_rects = fl_value_new_list();
  if (insets.control_width > 0.0 && insets.control_height > 0.0) {
    FlValue* rect = fl_value_new_map();
    fl_value_set_string_take(rect, "x", fl_value_new_float(insets.control_x));
    fl_value_set_string_take(rect, "y", fl_value_new_float(insets.control_y));
    fl_value_set_string_take(rect, "width", fl_value_new_float(insets.control_width));
    fl_value_set_string_take(rect, "height", fl_value_new_float(insets.control_height));
    fl_value_append_take(control_rects, rect);
  }
  fl_value_set_string_take(map, "topInset", fl_value_new_float(insets.top_inset));
  fl_value_set_string_take(
      map, "extendsIntoTitlebar", fl_value_new_bool(insets.extends_into_titlebar));
  fl_value_set_string_take(map, "isMaximized", fl_value_new_bool(insets.is_maximized));
  fl_value_set_string_take(map, "controlRects", control_rects);
  return map;
}

void RespondSuccess(FlMethodCall* call, FlValue* result) {
  g_autoptr(GError) err = nullptr;
  fl_method_call_respond_success(call, result, &err);
  if (result != nullptr) {
    fl_value_unref(result);
  }
}

void RespondErrorCode(FlMethodCall* call, const char* code, FlValue* details = nullptr) {
  g_autoptr(GError) err = nullptr;
  fl_method_call_respond_error(call, code, "", details, &err);
  if (details != nullptr) {
    fl_value_unref(details);
  }
}

bool IsCallbackAlive(const std::shared_ptr<ChannelCallbackState>& state) {
  if (!state) {
    return false;
  }
  std::lock_guard<std::mutex> lock(state->mutex);
  return state->alive;
}

struct BoolReplyContext {
  std::shared_ptr<ChannelCallbackState> state;
  std::function<void(bool)> on_reply;
};

void OnBoolMethodReply(GObject* source, GAsyncResult* res, gpointer user_data) {
  std::unique_ptr<BoolReplyContext> ctx(static_cast<BoolReplyContext*>(user_data));
  g_autoptr(GError) err = nullptr;
  g_autoptr(FlMethodResponse) response =
      fl_method_channel_invoke_method_finish(FL_METHOD_CHANNEL(source), res, &err);
  bool approved = false;
  if (response != nullptr && err == nullptr) {
    FlValue* value = fl_method_response_get_result(response, &err);
    if (value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_BOOL) {
      approved = fl_value_get_bool(value) == TRUE;
    }
  }
  if (ctx && ctx->on_reply && IsCallbackAlive(ctx->state)) {
    ctx->on_reply(approved);
  }
}

struct DrainReplyContext {
  std::shared_ptr<ChannelCallbackState> state;
  std::shared_ptr<bool> settled;
  std::function<void()> on_done;
};

void OnDrainMethodReply(GObject* source, GAsyncResult* res, gpointer user_data) {
  std::unique_ptr<DrainReplyContext> ctx(static_cast<DrainReplyContext*>(user_data));
  g_autoptr(GError) err = nullptr;
  g_autoptr(FlMethodResponse) response =
      fl_method_channel_invoke_method_finish(FL_METHOD_CHANNEL(source), res, &err);
  (void)response;
  if (ctx && ctx->settled && !(*ctx->settled) && IsCallbackAlive(ctx->state)) {
    *ctx->settled = true;
    if (ctx->on_done) {
      ctx->on_done();
    }
  }
}

struct SecondaryDrainTimerContext {
  std::shared_ptr<ChannelCallbackState> state;
  PlatformChannel* owner = nullptr;
  std::string window_id;
  std::shared_ptr<bool> settled;
};

gboolean OnSecondaryDrainTimeout(gpointer user_data) {
  auto* ctx = static_cast<SecondaryDrainTimerContext*>(user_data);
  if (ctx != nullptr && ctx->settled && !(*ctx->settled) && IsCallbackAlive(ctx->state) &&
      ctx->owner != nullptr) {
    *ctx->settled = true;
    ctx->owner->CancelSecondaryWindowDrain(ctx->window_id);
  }
  return G_SOURCE_REMOVE;
}

void DestroySecondaryDrainTimer(gpointer user_data) {
  delete static_cast<SecondaryDrainTimerContext*>(user_data);
}

}  // namespace

PlatformChannel::PlatformChannel(
    FlBinaryMessenger* messenger,
    PlatformWindowHost* host,
    std::string default_window_id,
    UiAttachedCallback on_ui_attached)
    : host_(host),
      default_window_id_(std::move(default_window_id)),
      on_ui_attached_(std::move(on_ui_attached)),
      callback_state_(std::make_shared<ChannelCallbackState>()) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  methods_ = fl_method_channel_new(messenger, "keeva/ui", FL_METHOD_CODEC(codec));
  events_ = fl_event_channel_new(messenger, "keeva/ui/events", FL_METHOD_CODEC(codec));

  fl_method_channel_set_method_call_handler(methods_, OnMethodCall, this, nullptr);
  fl_event_channel_set_stream_handlers(events_, OnEventListen, OnEventCancel, this, nullptr);
}

PlatformChannel::~PlatformChannel() {
  Shutdown();
}

void PlatformChannel::Shutdown() {
  for (auto& [_, drain] : secondary_drains_) {
    if (drain.timer_id != 0) {
      g_source_remove(drain.timer_id);
    }
    if (drain.settled) {
      *drain.settled = true;
    }
  }
  secondary_drains_.clear();

  {
    std::lock_guard<std::mutex> lock(callback_state_->mutex);
    callback_state_->alive = false;
  }

  NotifyUiAttached(false);

  if (methods_ != nullptr) {
    fl_method_channel_set_method_call_handler(methods_, nullptr, nullptr, nullptr);
    g_object_unref(methods_);
    methods_ = nullptr;
  }
  if (events_ != nullptr) {
    fl_event_channel_set_stream_handlers(events_, nullptr, nullptr, nullptr, nullptr);
    g_object_unref(events_);
    events_ = nullptr;
  }
  event_listening_ = false;
}

void PlatformChannel::NotifyUiAttached(bool attached) {
  if (attached == ui_attached_reported_) {
    return;
  }
  ui_attached_reported_ = attached;
  if (on_ui_attached_) {
    on_ui_attached_(default_window_id_, attached);
  }
}

void PlatformChannel::OnMethodCall(FlMethodChannel*, FlMethodCall* call, gpointer user_data) {
  auto* self = static_cast<PlatformChannel*>(user_data);
  if (self == nullptr) {
    return;
  }
  const char* name = fl_method_call_get_name(call);
  FlValue* args = fl_method_call_get_args(call);
  self->DispatchMethod(name != nullptr ? std::string(name) : std::string(), args, call);
}

FlMethodErrorResponse* PlatformChannel::OnEventListen(
    FlEventChannel*, FlValue*, gpointer user_data) {
  auto* self = static_cast<PlatformChannel*>(user_data);
  if (self == nullptr) {
    return nullptr;
  }
  self->event_listening_ = true;
  self->NotifyUiAttached(true);
  std::vector<std::pair<std::string, std::string>> pending;
  pending.swap(self->pending_window_arguments_);
  for (const auto& [window_id, argument] : pending) {
    self->DeliverWindowArgument(window_id, argument);
  }
  return nullptr;
}

FlMethodErrorResponse* PlatformChannel::OnEventCancel(
    FlEventChannel*, FlValue*, gpointer user_data) {
  auto* self = static_cast<PlatformChannel*>(user_data);
  if (self != nullptr) {
    self->event_listening_ = false;
    self->NotifyUiAttached(false);
  }
  return nullptr;
}

bool PlatformChannel::EmitRawEvent(FlValue* value) {
  if (!event_listening_ || events_ == nullptr || value == nullptr) {
    if (value != nullptr) {
      fl_value_unref(value);
    }
    return false;
  }
  g_autoptr(GError) err = nullptr;
  const gboolean ok = fl_event_channel_send(events_, value, nullptr, &err);
  fl_value_unref(value);
  return ok == TRUE;
}

bool PlatformChannel::EmitEventMap(const char* event_name, FlValue* map) {
  if (map == nullptr) {
    map = fl_value_new_map();
  }
  fl_value_set_string_take(map, "event", fl_value_new_string(event_name));
  return EmitRawEvent(map);
}

void PlatformChannel::EmitWindowInsetsChanged(
    const std::string& window_id, const WindowChromeInsets& insets) {
  FlValue* map = fl_value_new_map();
  fl_value_set_string_take(map, "windowId", fl_value_new_string(window_id.c_str()));
  fl_value_set_string_take(map, "insets", EncodeWindowInsets(insets));
  EmitEventMap("windowInsetsChanged", map);
}

void PlatformChannel::DeliverWindowArgument(std::string window_id, std::string argument) {
  if (!event_listening_) {
    pending_window_arguments_.emplace_back(std::move(window_id), std::move(argument));
    return;
  }
  FlValue* map = fl_value_new_map();
  fl_value_set_string_take(map, "windowId", fl_value_new_string(window_id.c_str()));
  fl_value_set_string_take(map, "argument", fl_value_new_string(argument.c_str()));
  EmitEventMap("windowArgument", map);
}

void PlatformChannel::EmitFileDropped(const std::string& handle) {
  FlValue* map = fl_value_new_map();
  fl_value_set_string_take(map, "handle", fl_value_new_string(handle.c_str()));
  EmitEventMap("fileDropped", map);
}

void PlatformChannel::InvokeRequestClose(
    const std::string& request_id,
    const std::string& scope,
    std::function<void(bool)> on_reply,
    std::optional<std::string> window_id) {
  if (methods_ == nullptr) {
    if (on_reply) on_reply(false);
    return;
  }
  FlValue* args = fl_value_new_map();
  fl_value_set_string_take(args, "id", fl_value_new_string(request_id.c_str()));
  fl_value_set_string_take(args, "scope", fl_value_new_string(scope.c_str()));
  if (window_id.has_value()) {
    fl_value_set_string_take(args, "windowId", fl_value_new_string(window_id->c_str()));
  }
  auto* ctx = new BoolReplyContext{callback_state_, std::move(on_reply)};
  fl_method_channel_invoke_method(
      methods_, "requestClose", args, nullptr, OnBoolMethodReply, ctx);
  fl_value_unref(args);
}

void PlatformChannel::BeginSecondaryWindowDrain(
    const std::string& window_id, std::function<void()> finish) {
  CancelSecondaryWindowDrain(window_id);
  if (methods_ == nullptr) {
    if (finish) finish();
    return;
  }
  auto settled = std::make_shared<bool>(false);
  SecondaryDrain drain;
  drain.settled = settled;
  drain.complete = std::move(finish);
  auto* timer_ctx = new SecondaryDrainTimerContext{callback_state_, this, window_id, settled};
  drain.timer_id = g_timeout_add_full(
      G_PRIORITY_DEFAULT, kDrainTimeoutMs, OnSecondaryDrainTimeout, timer_ctx, DestroySecondaryDrainTimer);
  secondary_drains_.emplace(window_id, std::move(drain));

  FlValue* args = fl_value_new_map();
  fl_value_set_string_take(args, "windowId", fl_value_new_string(window_id.c_str()));
  auto* ctx = new DrainReplyContext{
      callback_state_,
      settled,
      [this, window_id]() { CancelSecondaryWindowDrain(window_id); }};
  fl_method_channel_invoke_method(
      methods_, "windowWillClose", args, nullptr, OnDrainMethodReply, ctx);
  fl_value_unref(args);
}

void PlatformChannel::CancelSecondaryWindowDrain(const std::string& window_id) {
  auto it = secondary_drains_.find(window_id);
  if (it == secondary_drains_.end()) {
    return;
  }
  SecondaryDrain drain = std::move(it->second);
  secondary_drains_.erase(it);
  if (drain.timer_id != 0) {
    g_source_remove(drain.timer_id);
  }
  if (drain.settled) {
    *drain.settled = true;
  }
  if (drain.complete) {
    drain.complete();
  }
}

void PlatformChannel::DispatchMethod(
    const std::string& method, FlValue* args, FlMethodCall* call) {
  if (method == "openWindow") {
    auto* wm = host_ ? host_->GetWindowManager() : nullptr;
    auto id = GetStringArg(args, "id");
    if (wm == nullptr || !id.has_value() || id->empty()) {
      RespondErrorCode(call, "unsupported");
      return;
    }
    OpenWindowSpec spec;
    spec.id = *id;
    spec.title = GetStringArg(args, "title");
    spec.argument = GetStringArg(args, "argument");
    spec.initial_width = GetDoubleArg(args, "initialWidth");
    spec.initial_height = GetDoubleArg(args, "initialHeight");
    spec.min_width = GetDoubleArg(args, "minWidth");
    spec.min_height = GetDoubleArg(args, "minHeight");
    if (auto bg = GetIntArg(args, "backgroundArgb")) {
      spec.background_argb = static_cast<uint32_t>(*bg);
    }
    g_object_ref(call);
    wm->OpenSecondaryWindow(
        std::move(spec),
        [call](std::optional<int64_t> view_id, std::optional<std::string> err) {
          if (err.has_value() || !view_id.has_value()) {
            RespondErrorCode(call, err.value_or("failed").c_str());
          } else {
            RespondSuccess(call, fl_value_new_int(*view_id));
          }
          g_object_unref(call);
        });
  } else if (method == "closeWindow") {
    auto window_id = GetStringArg(args, "windowId").value_or(default_window_id_);
    auto* wm = host_ ? host_->GetWindowManager() : nullptr;
    if (wm != nullptr) {
      if (window_id == "main") {
        wm->BeginMainCloseCoordination(KEEVA_CLOSE_KIND_WINDOW);
      } else {
        wm->RequestSecondaryClose(window_id);
      }
    }
    RespondSuccess(call, nullptr);
  } else if (method == "activateWindow") {
    if (host_ != nullptr) host_->ActivateMainWindow();
    RespondSuccess(call, nullptr);
  } else if (method == "windowInsets") {
    auto window_id = GetStringArg(args, "windowId").value_or(default_window_id_);
    WindowChromeInsets insets;
    if (window_id != "main" && host_ != nullptr && host_->GetWindowManager() != nullptr) {
      if (auto sec = host_->GetWindowManager()->GetSecondaryChromeInsets(window_id)) {
        insets = *sec;
      }
    } else if (host_ != nullptr) {
      insets = host_->GetWindowChromeInsets();
    }
    RespondSuccess(call, EncodeWindowInsets(insets));
  } else if (method == "startWindowDrag") {
    auto window_id = GetStringArg(args, "windowId").value_or(default_window_id_);
    if (window_id != "main" && host_ != nullptr && host_->GetWindowManager() != nullptr) {
      host_->GetWindowManager()->StartSecondaryWindowDrag(window_id);
    } else if (host_ != nullptr) {
      host_->StartWindowDrag();
    }
    RespondSuccess(call, nullptr);
  } else if (method == "performTitlebarDoubleClick") {
    auto window_id = GetStringArg(args, "windowId").value_or(default_window_id_);
    if (window_id != "main" && host_ != nullptr && host_->GetWindowManager() != nullptr) {
      host_->GetWindowManager()->PerformSecondaryTitlebarDoubleClick(window_id);
    } else if (host_ != nullptr) {
      host_->PerformTitlebarDoubleClick();
    }
    RespondSuccess(call, nullptr);
  } else if (method == "performWindowControl") {
    auto window_id = GetStringArg(args, "windowId").value_or(default_window_id_);
    auto action = GetStringArg(args, "action").value_or("");
    if (window_id != "main" && host_ != nullptr && host_->GetWindowManager() != nullptr) {
      host_->GetWindowManager()->PerformSecondaryWindowControl(window_id, action);
    } else if (host_ != nullptr) {
      host_->PerformWindowControl(action);
    }
    RespondSuccess(call, nullptr);
  } else if (method == "setSecureInputActive") {
    RespondErrorCode(call, "unsupported");
  } else if (method == "setMenuItems") {
    RespondErrorCode(call, "unsupported");
  } else if (method == "setWindowPresentation") {
    auto window_id = GetStringArg(args, "windowId").value_or(default_window_id_);
    auto title = GetStringArg(args, "title");
    auto min_w = GetDoubleArg(args, "minWidth");
    auto min_h = GetDoubleArg(args, "minHeight");
    auto bg_raw = GetIntArg(args, "backgroundArgb");
    std::optional<uint32_t> bg =
        bg_raw.has_value() ? std::optional<uint32_t>(static_cast<uint32_t>(*bg_raw)) : std::nullopt;
    if (window_id != "main" && host_ != nullptr && host_->GetWindowManager() != nullptr) {
      host_->GetWindowManager()->ApplySecondaryPresentation(window_id, title, min_w, min_h, bg);
    } else if (host_ != nullptr) {
      host_->ApplyWindowPresentation(title, min_w, min_h, bg);
    }
    RespondSuccess(call, nullptr);
  } else {
    g_autoptr(GError) err = nullptr;
    fl_method_call_respond_not_implemented(call, &err);
  }
}

}  // namespace keeva::linux_host
