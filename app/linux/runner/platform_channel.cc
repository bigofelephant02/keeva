#include "platform_channel.h"

#include <array>
#include <cstring>
#include <thread>
#include <utility>

#include "screen_capture.h"
#include "utils.h"
#include "window_manager.h"

namespace keeva::linux_host {

namespace {

constexpr std::array<const char*, 5> kSystemEvents = {
    "screenLocked",
    "willSleep",
    "didWake",
    "appActivated",
    "appDeactivated",
};

constexpr guint kDrainTimeoutMs = 1500;

struct MainLoopTask {
  std::shared_ptr<ChannelCallbackState> state;
  std::function<void()> fn;
};

gboolean RunMainLoopTask(gpointer user_data) {
  auto* task = static_cast<MainLoopTask*>(user_data);
  if (task != nullptr) {
    bool alive = false;
    {
      std::lock_guard<std::mutex> lock(task->state->mutex);
      alive = task->state->alive;
    }
    if (alive && task->fn) {
      task->fn();
    }
    delete task;
  }
  return G_SOURCE_REMOVE;
}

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

std::optional<bool> GetBoolArg(FlValue* map, const char* key) {
  FlValue* val = LookupArg(map, key);
  if (val != nullptr && fl_value_get_type(val) == FL_VALUE_TYPE_BOOL) {
    return fl_value_get_bool(val) == TRUE;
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

std::optional<std::vector<uint8_t>> GetBytesArg(FlValue* map, const char* key) {
  FlValue* val = LookupArg(map, key);
  if (val != nullptr && fl_value_get_type(val) == FL_VALUE_TYPE_UINT8_LIST) {
    const uint8_t* ptr = fl_value_get_uint8_list(val);
    const size_t len = fl_value_get_length(val);
    return std::vector<uint8_t>(ptr, ptr + len);
  }
  return std::nullopt;
}

std::vector<std::string> GetStringListArg(FlValue* map, const char* key) {
  std::vector<std::string> out;
  FlValue* val = LookupArg(map, key);
  if (val != nullptr && fl_value_get_type(val) == FL_VALUE_TYPE_LIST) {
    const size_t len = fl_value_get_length(val);
    out.reserve(len);
    for (size_t i = 0; i < len; ++i) {
      FlValue* item = fl_value_get_list_value(val, i);
      if (item != nullptr && fl_value_get_type(item) == FL_VALUE_TYPE_STRING) {
        out.emplace_back(fl_value_get_string(item));
      }
    }
  }
  return out;
}

FlValue* EncodeErrorDetails(const std::optional<SystemError>& system) {
  if (!system.has_value()) {
    return nullptr;
  }
  FlValue* map = fl_value_new_map();
  fl_value_set_string_take(map, "domain", fl_value_new_string(system->domain.c_str()));
  fl_value_set_string_take(map, "code", fl_value_new_int(system->code));
  return map;
}

FlValue* EncodeIdentity(const std::optional<FileIdentity>& identity) {
  if (!identity.has_value()) {
    return fl_value_new_null();
  }
  FlValue* map = fl_value_new_map();
  fl_value_set_string_take(map, "scope", fl_value_new_string(identity->scope.c_str()));
  fl_value_set_string_take(map, "value", fl_value_new_string(identity->value.c_str()));
  return map;
}

FlValue* EncodeReferenceMap(const FileReferenceInfo& info) {
  FlValue* map = fl_value_new_map();
  fl_value_set_string_take(map, "reference", fl_value_new_string(info.reference.c_str()));
  fl_value_set_string_take(map, "displayName", fl_value_new_string(info.display_name.c_str()));
  fl_value_set_string_take(map, "directory", fl_value_new_string(info.directory.c_str()));
  if (info.writable.has_value()) {
    fl_value_set_string_take(map, "writable", fl_value_new_bool(*info.writable));
  }
  return map;
}

FlValue* EncodeSaveGrantMap(const SaveGrantInfo& info) {
  FlValue* map = fl_value_new_map();
  fl_value_set_string_take(map, "token", fl_value_new_string(info.token.c_str()));
  fl_value_set_string_take(map, "displayName", fl_value_new_string(info.display_name.c_str()));
  fl_value_set_string_take(map, "directory", fl_value_new_string(info.directory.c_str()));
  if (info.destination_identity.has_value()) {
    fl_value_set_string_take(map, "destinationIdentity", EncodeIdentity(info.destination_identity));
  }
  return map;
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

const char* ClipboardClearStatusWire(ClipboardClearStatus status) {
  switch (status) {
    case ClipboardClearStatus::kCleared:
      return "cleared";
    case ClipboardClearStatus::kOwnerChanged:
      return "ownerChanged";
    case ClipboardClearStatus::kFailed:
      return "failed";
  }
  return "failed";
}

void WipeArgBytes(FlValue* map, const char* key) {
  FlValue* val = LookupArg(map, key);
  if (val != nullptr && fl_value_get_type(val) == FL_VALUE_TYPE_UINT8_LIST) {
    const size_t len = fl_value_get_length(val);
    auto* ptr = const_cast<uint8_t*>(fl_value_get_uint8_list(val));
    SecureWipeBytes(ptr, len);
  }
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

struct BoolReplyContext {
  std::function<void(bool)> on_reply;
};

void OnBoolMethodReply(GObject* source, GAsyncResult* res, gpointer user_data) {
  auto* ctx = static_cast<BoolReplyContext*>(user_data);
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
  if (ctx != nullptr) {
    if (ctx->on_reply) {
      ctx->on_reply(approved);
    }
    delete ctx;
  }
}

struct DrainReplyContext {
  std::shared_ptr<bool> settled;
  std::function<void()> on_done;
};

void OnDrainMethodReply(GObject* source, GAsyncResult* res, gpointer user_data) {
  auto* ctx = static_cast<DrainReplyContext*>(user_data);
  g_autoptr(GError) err = nullptr;
  g_autoptr(FlMethodResponse) response =
      fl_method_channel_invoke_method_finish(FL_METHOD_CHANNEL(source), res, &err);
  (void)response;
  if (ctx != nullptr) {
    if (!(*ctx->settled)) {
      *ctx->settled = true;
      if (ctx->on_done) {
        ctx->on_done();
      }
    }
    delete ctx;
  }
}

struct TerminationDrainTimerContext {
  PlatformChannel* owner = nullptr;
  guint* timer_slot = nullptr;
  std::shared_ptr<bool> settled;
  std::function<void()> on_done;
};

gboolean OnTerminationDrainTimeout(gpointer user_data) {
  auto* ctx = static_cast<TerminationDrainTimerContext*>(user_data);
  if (ctx != nullptr) {
    if (ctx->timer_slot != nullptr) {
      *ctx->timer_slot = 0;
    }
    if (!(*ctx->settled)) {
      *ctx->settled = true;
      if (ctx->on_done) {
        ctx->on_done();
      }
    }
    delete ctx;
  }
  return G_SOURCE_REMOVE;
}

struct SecondaryDrainTimerContext {
  PlatformChannel* owner = nullptr;
  std::string window_id;
  std::shared_ptr<bool> settled;
};

gboolean OnSecondaryDrainTimeout(gpointer user_data) {
  auto* ctx = static_cast<SecondaryDrainTimerContext*>(user_data);
  if (ctx != nullptr) {
    if (!(*ctx->settled) && ctx->owner != nullptr) {
      *ctx->settled = true;
      ctx->owner->CancelSecondaryWindowDrain(ctx->window_id);
    }
    delete ctx;
  }
  return G_SOURCE_REMOVE;
}

}  // namespace

PlatformChannel::PlatformChannel(FlBinaryMessenger* messenger, PlatformWindowHost* host)
    : host_(host),
      drops_(std::make_shared<DroppedFileHandles>()),
      grants_(std::make_shared<SaveGrantStore>()),
      secure_store_(LinuxSecureStore::CreateDefault()),
      clipboard_(std::make_unique<LinuxClipboardStore>()),
      callback_state_(std::make_shared<ChannelCallbackState>()) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  methods_ = fl_method_channel_new(messenger, "keeva/platform", FL_METHOD_CODEC(codec));
  events_ = fl_event_channel_new(messenger, "keeva/platform/events", FL_METHOD_CODEC(codec));

  fl_method_channel_set_method_call_handler(methods_, OnMethodCall, this, nullptr);
  fl_event_channel_set_stream_handlers(events_, OnEventListen, OnEventCancel, this, nullptr);

  auto state = callback_state_;
  local_ipc_ = std::make_shared<LocalIpcServer>(
      [this, state](LocalIpcEventPayload payload) mutable {
        auto shared = std::make_shared<LocalIpcEventPayload>(std::move(payload));
        PostToMain([this, shared]() {
          if (shared) {
            EmitLocalIpcEvent(std::move(*shared));
            SecureWipe(shared->bytes);
          }
        });
      });
}

PlatformChannel::~PlatformChannel() {
  Shutdown();
}

void PlatformChannel::Shutdown() {
  if (termination_timer_id_ != 0) {
    g_source_remove(termination_timer_id_);
    termination_timer_id_ = 0;
  }
  if (termination_settled_) {
    *termination_settled_ = true;
    termination_settled_.reset();
  }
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
    std::unique_lock<std::mutex> lock(callback_state_->mutex);
    callback_state_->alive = false;
    callback_state_->workers_cv.notify_all();
    callback_state_->workers_cv.wait(
        lock, [this]() { return callback_state_->active_workers == 0; });
  }
  if (local_ipc_) {
    local_ipc_->Shutdown();
    local_ipc_.reset();
  }
  if (clipboard_) {
    clipboard_->DetachCallbacks();
  }
  if (host_ != nullptr) {
    host_->CancelActiveWebAuth();
  }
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
  }
  return nullptr;
}

void PlatformChannel::PostToMain(std::function<void()> fn) {
  if (!fn) {
    return;
  }
  {
    std::lock_guard<std::mutex> lock(callback_state_->mutex);
    if (!callback_state_->alive) {
      return;
    }
  }
  auto* task = new MainLoopTask{callback_state_, std::move(fn)};
  g_idle_add_full(G_PRIORITY_DEFAULT_IDLE, RunMainLoopTask, task, nullptr);
}

bool PlatformChannel::PostToMainAndWait(std::function<void()> fn) {
  if (!fn) {
    return false;
  }
  auto state = callback_state_;
  bool done = false;
  {
    std::lock_guard<std::mutex> lock(state->mutex);
    if (!state->alive) {
      return false;
    }
  }
  auto* task = new MainLoopTask{
      state,
      [state, &done, fn = std::move(fn)]() mutable {
        fn();
        {
          std::lock_guard<std::mutex> lock(state->mutex);
          done = true;
        }
        state->workers_cv.notify_all();
      }};
  g_idle_add_full(G_PRIORITY_DEFAULT_IDLE, RunMainLoopTask, task, nullptr);
  std::unique_lock<std::mutex> lock(state->mutex);
  state->workers_cv.wait(lock, [&]() { return done || !state->alive; });
  return done;
}

void PlatformChannel::RunAsync(
    std::function<void(std::function<void(std::function<void()>)>)> task) {
  {
    std::lock_guard<std::mutex> lock(callback_state_->mutex);
    if (!callback_state_->alive) {
      return;
    }
    ++callback_state_->active_workers;
  }
  auto state = callback_state_;
  std::thread([this, state, task = std::move(task)]() mutable {
    auto post = [this](std::function<void()> fn) { PostToMain(std::move(fn)); };
    task(post);
    std::lock_guard<std::mutex> lock(state->mutex);
    --state->active_workers;
    if (state->active_workers == 0) {
      state->workers_cv.notify_all();
    }
  }).detach();
}

void PlatformChannel::RespondError(FlMethodCall* call, const FileOpError& error) {
  RespondErrorCode(call, error.code.c_str(), EncodeErrorDetails(error.system));
}

void PlatformChannel::FinishModalDialog() {
  if (modal_dialog_depth_ > 0) {
    --modal_dialog_depth_;
  }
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

bool PlatformChannel::EmitSystemEvent(std::string_view event_name) {
  for (const char* allowed : kSystemEvents) {
    if (event_name == allowed) {
      return EmitRawEvent(fl_value_new_string(allowed));
    }
  }
  return false;
}

void PlatformChannel::EmitPeerStateChanged() {
  EmitEventMap("stateChanged", fl_value_new_map());
}

void PlatformChannel::EmitMenuSelected(const std::string& reference) {
  FlValue* map = fl_value_new_map();
  fl_value_set_string_take(map, "item", fl_value_new_string(reference.c_str()));
  EmitEventMap("menuSelected", map);
}

void PlatformChannel::EmitLocalIpcEvent(LocalIpcEventPayload payload) {
  FlValue* map = fl_value_new_map();
  fl_value_set_string_take(map, "connectionId", fl_value_new_string(payload.connection_id.c_str()));
  switch (payload.kind) {
    case LocalIpcEventKind::kConnected:
      fl_value_set_string_take(map, "peer", fl_value_new_string(payload.peer.c_str()));
      EmitEventMap("localIpcConnected", map);
      break;
    case LocalIpcEventKind::kMessage:
      fl_value_set_string_take(
          map, "bytes", fl_value_new_uint8_list(payload.bytes.data(), payload.bytes.size()));
      SecureWipe(payload.bytes);
      EmitEventMap("localIpcMessage", map);
      break;
    case LocalIpcEventKind::kDisconnected:
      EmitEventMap("localIpcDisconnected", map);
      break;
  }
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

void PlatformChannel::ReceiveFileDrop(std::string path) {
  auto handle = drops_->RegisterDrop(std::move(path));
  if (!handle.ok()) {
    return;
  }
  FlValue* map = fl_value_new_map();
  fl_value_set_string_take(map, "handle", fl_value_new_string(handle.value->c_str()));
  EmitEventMap("fileDropped", map);
}

void PlatformChannel::BeginCloseCoordination(
    std::string_view kind, const std::vector<std::string>& secondary_window_ids) {
  if (methods_ == nullptr || termination_draining_) {
    return;
  }
  FlValue* args = fl_value_new_map();
  std::string kind_str(kind);
  fl_value_set_string_take(args, "kind", fl_value_new_string(kind_str.c_str()));
  FlValue* ids = fl_value_new_list();
  for (const auto& id : secondary_window_ids) {
    fl_value_append_take(ids, fl_value_new_string(id.c_str()));
  }
  fl_value_set_string_take(args, "secondaryWindowIds", ids);
  fl_method_channel_invoke_method(methods_, "coordinateTermination", args, nullptr, nullptr, nullptr);
  fl_value_unref(args);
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
  auto* ctx = new BoolReplyContext{std::move(on_reply)};
  fl_method_channel_invoke_method(
      methods_, "requestClose", args, nullptr, OnBoolMethodReply, ctx);
  fl_value_unref(args);
}

void PlatformChannel::BeginWindowDrain(const char* method_name, std::function<void()> on_done) {
  if (methods_ == nullptr) {
    if (on_done) on_done();
    return;
  }
  termination_draining_ = true;
  if (termination_timer_id_ != 0) {
    g_source_remove(termination_timer_id_);
    termination_timer_id_ = 0;
  }
  auto settled = std::make_shared<bool>(false);
  termination_settled_ = settled;
  auto finish = [this, settled, on_done = std::move(on_done)]() mutable {
    if (termination_timer_id_ != 0) {
      g_source_remove(termination_timer_id_);
      termination_timer_id_ = 0;
    }
    if (on_done) {
      on_done();
    }
  };
  auto* timer_ctx = new TerminationDrainTimerContext{this, &termination_timer_id_, settled, finish};
  termination_timer_id_ = g_timeout_add(kDrainTimeoutMs, OnTerminationDrainTimeout, timer_ctx);
  auto* ctx = new DrainReplyContext{settled, finish};
  fl_method_channel_invoke_method(methods_, method_name, nullptr, nullptr, OnDrainMethodReply, ctx);
}

void PlatformChannel::BeginSecondaryWindowDrain(
    const std::string& window_id, int64_t view_id, std::function<void()> finish) {
  CancelSecondaryWindowDrain(window_id);
  if (methods_ == nullptr) {
    if (finish) finish();
    return;
  }
  auto settled = std::make_shared<bool>(false);
  SecondaryDrain drain;
  drain.settled = settled;
  drain.complete = std::move(finish);
  auto* timer_ctx = new SecondaryDrainTimerContext{this, window_id, settled};
  drain.timer_id = g_timeout_add(kDrainTimeoutMs, OnSecondaryDrainTimeout, timer_ctx);
  secondary_drains_.emplace(window_id, std::move(drain));

  FlValue* args = fl_value_new_map();
  fl_value_set_string_take(args, "windowId", fl_value_new_string(window_id.c_str()));
  fl_value_set_string_take(args, "viewId", fl_value_new_int(view_id));
  auto* ctx = new DrainReplyContext{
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
  if (method == "applicationSupportDirectory") {
    auto dir = ApplicationSupportDirectory();
    if (!dir.ok()) {
      RespondError(call, *dir.error);
      return;
    }
    RespondSuccess(call, fl_value_new_string(dir.value->c_str()));
  } else if (method == "pickOpenFile") {
    if (modal_dialog_depth_ > 0) {
      RespondErrorCode(call, "io");
      return;
    }
    ++modal_dialog_depth_;
    auto exts = GetStringListArg(args, "allowedExtensions");
    auto res = PickOpenFileDialog(host_ ? host_->GetWindow() : nullptr, exts);
    FinishModalDialog();
    if (!res.ok()) {
      RespondError(call, *res.error);
      return;
    }
    if (!res.value->has_value()) {
      RespondSuccess(call, nullptr);
      return;
    }
    RespondSuccess(call, EncodeReferenceMap(*(*res.value)));
  } else if (method == "pickSaveFile") {
    if (modal_dialog_depth_ > 0) {
      RespondErrorCode(call, "io");
      return;
    }
    ++modal_dialog_depth_;
    auto suggested = GetStringArg(args, "suggestedName").value_or("");
    auto exts = GetStringListArg(args, "allowedExtensions");
    auto res = PickSaveFileDialog(host_ ? host_->GetWindow() : nullptr, *grants_, suggested, exts);
    FinishModalDialog();
    if (!res.ok()) {
      RespondError(call, *res.error);
      return;
    }
    if (!res.value->has_value()) {
      RespondSuccess(call, nullptr);
      return;
    }
    RespondSuccess(call, EncodeSaveGrantMap(*(*res.value)));
  } else if (method == "createReference") {
    auto handle = GetStringArg(args, "handle");
    if (!handle.has_value()) {
      RespondErrorCode(call, "invalidReference");
      return;
    }
    auto path = drops_->TakeDrop(*handle);
    if (!path.ok()) {
      RespondError(call, *path.error);
      return;
    }
    auto desc = DescribePathReference(*path.value);
    if (!desc.ok()) {
      RespondError(call, *desc.error);
      return;
    }
    RespondSuccess(call, EncodeReferenceMap(*desc.value));
  } else if (method == "releaseReference") {
    RespondSuccess(call, nullptr);
  } else if (method == "discardHandle") {
    if (auto handle = GetStringArg(args, "handle")) {
      drops_->DiscardDrop(*handle);
    }
    RespondSuccess(call, nullptr);
  } else if (method == "discardSaveGrant") {
    if (auto grant = GetStringArg(args, "grant")) {
      grants_->DiscardGrant(*grant);
    }
    RespondSuccess(call, nullptr);
  } else if (method == "readFile") {
    auto ref = GetStringArg(args, "reference");
    auto max_bytes = GetIntArg(args, "maxBytes");
    if (!ref.has_value()) {
      RespondErrorCode(call, "invalidReference");
      return;
    }
    if (!max_bytes.has_value() || *max_bytes < 0) {
      RespondErrorCode(call, "io");
      return;
    }
    g_object_ref(call);
    RunAsync([this, call, ref = std::move(*ref), limit = *max_bytes](auto post) {
      auto res = std::make_shared<FileResult<FileReadInfo>>(ReadBoundedFile(ref, limit));
      post([this, call, res]() {
        if (!res->ok()) {
          RespondError(call, *res->error);
        } else {
          FlValue* map = fl_value_new_map();
          fl_value_set_string_take(
              map, "bytes",
              fl_value_new_uint8_list(res->value->bytes.data(), res->value->bytes.size()));
          SecureWipe(res->value->bytes);
          if (res->value->identity.has_value()) {
            fl_value_set_string_take(map, "identity", EncodeIdentity(res->value->identity));
          }
          if (res->value->writable.has_value()) {
            fl_value_set_string_take(map, "writable", fl_value_new_bool(*res->value->writable));
          }
          RespondSuccess(call, map);
        }
        g_object_unref(call);
      });
    });
  } else if (method == "atomicReplace") {
    auto ref = GetStringArg(args, "reference");
    auto bytes = GetBytesArg(args, "bytes");
    WipeArgBytes(args, "bytes");
    if (!ref.has_value() || !bytes.has_value()) {
      if (bytes.has_value()) SecureWipe(*bytes);
      RespondErrorCode(call, "invalidReference");
      return;
    }
    g_object_ref(call);
    auto shared_bytes = std::make_shared<std::vector<uint8_t>>(std::move(*bytes));
    RunAsync([this, call, ref = std::move(*ref), shared_bytes](auto post) {
      auto res = std::make_shared<FileResult<FileIdentity>>(
          AtomicReplaceFile(ref, *shared_bytes));
      SecureWipe(*shared_bytes);
      post([this, call, res]() {
        if (!res->ok()) {
          RespondError(call, *res->error);
        } else {
          RespondSuccess(call, EncodeIdentity(*res->value));
        }
        g_object_unref(call);
      });
    });
  } else if (method == "writeNewFile") {
    auto grant = GetStringArg(args, "grant");
    auto bytes = GetBytesArg(args, "bytes");
    WipeArgBytes(args, "bytes");
    if (!grant.has_value() || !bytes.has_value()) {
      if (bytes.has_value()) SecureWipe(*bytes);
      RespondErrorCode(call, "invalidReference");
      return;
    }
    g_object_ref(call);
    auto shared_bytes = std::make_shared<std::vector<uint8_t>>(std::move(*bytes));
    auto grants = grants_;
    RunAsync([this, call, grants, grant = std::move(*grant), shared_bytes](auto post) {
      auto res = std::make_shared<FileResult<CreatedFileInfo>>(
          WriteExclusiveNewFile(*grants, grant, *shared_bytes));
      SecureWipe(*shared_bytes);
      post([this, call, res]() {
        if (!res->ok()) {
          RespondError(call, *res->error);
        } else {
          FlValue* map = EncodeReferenceMap(res->value->reference);
          if (res->value->identity.has_value()) {
            fl_value_set_string_take(map, "identity", EncodeIdentity(res->value->identity));
          }
          RespondSuccess(call, map);
        }
        g_object_unref(call);
      });
    });
  } else if (method == "revealInFileManager") {
    auto ref = GetStringArg(args, "reference");
    if (!ref.has_value()) {
      RespondErrorCode(call, "invalidReference");
      return;
    }
    auto res = RevealReferenceInFileManager(*ref);
    if (!res.ok()) {
      RespondError(call, *res.error);
      return;
    }
    RespondSuccess(call, nullptr);
  } else if (method == "openURL") {
    auto url = GetStringArg(args, "url");
    RespondSuccess(call, fl_value_new_bool(url.has_value() && OpenHttpOrHttpsUrl(*url)));
  } else if (method == "openWebAuth") {
    auto auth_url = GetStringArg(args, "authUrl");
    auto scheme = GetStringArg(args, "callbackScheme");
    if (!host_ || !auth_url.has_value() || !scheme.has_value()) {
      RespondErrorCode(call, "failed");
      return;
    }
    g_object_ref(call);
    host_->StartWebAuth(*auth_url, *scheme, [this, call](WebAuthOutcome outcome) {
      PostToMain([call, outcome = std::move(outcome)]() mutable {
        if (outcome.ok) {
          RespondSuccess(call, fl_value_new_string(outcome.callback_uri.c_str()));
          SecureWipe(outcome.callback_uri);
        } else {
          RespondErrorCode(call, outcome.error_code.empty() ? "failed" : outcome.error_code.c_str());
        }
        g_object_unref(call);
      });
    });
  } else if (method == "localIpcListen") {
    auto endpoint = GetStringArg(args, "endpoint");
    if (!endpoint.has_value() || !local_ipc_) {
      RespondErrorCode(call, "invalidReference");
      return;
    }
    auto res = local_ipc_->Listen(*endpoint);
    if (!res.ok()) {
      RespondError(call, *res.error);
      return;
    }
    RespondSuccess(call, nullptr);
  } else if (method == "localIpcStop") {
    auto endpoint = GetStringArg(args, "endpoint");
    if (!endpoint.has_value() || !local_ipc_) {
      RespondErrorCode(call, "invalidReference");
      return;
    }
    auto res = local_ipc_->Stop(*endpoint);
    if (!res.ok()) {
      RespondError(call, *res.error);
      return;
    }
    RespondSuccess(call, nullptr);
  } else if (method == "localIpcSend") {
    auto conn_id = GetStringArg(args, "connectionId");
    auto bytes = GetBytesArg(args, "bytes");
    WipeArgBytes(args, "bytes");
    if (!conn_id.has_value() || !bytes.has_value() || !local_ipc_) {
      if (bytes.has_value()) SecureWipe(*bytes);
      RespondErrorCode(call, "invalidReference");
      return;
    }
    auto res = local_ipc_->Send(*conn_id, *bytes);
    SecureWipe(*bytes);
    if (!res.ok()) {
      RespondError(call, *res.error);
      return;
    }
    RespondSuccess(call, nullptr);
  } else if (method == "localIpcClose") {
    auto conn_id = GetStringArg(args, "connectionId");
    if (!conn_id.has_value() || !local_ipc_) {
      RespondErrorCode(call, "invalidReference");
      return;
    }
    auto res = local_ipc_->Close(*conn_id);
    if (!res.ok()) {
      RespondError(call, *res.error);
      return;
    }
    RespondSuccess(call, nullptr);
  } else if (method == "keychainPut") {
    auto account = GetStringArg(args, "account");
    auto bytes = GetBytesArg(args, "bytes");
    auto policy = GetStringArg(args, "policy").value_or("whenUnlockedThisDeviceOnly");
    WipeArgBytes(args, "bytes");
    if (!account.has_value() || !bytes.has_value()) {
      if (bytes.has_value()) SecureWipe(*bytes);
      RespondErrorCode(call, "failed");
      return;
    }
    g_object_ref(call);
    auto shared_bytes = std::make_shared<std::vector<uint8_t>>(std::move(*bytes));
    auto store = secure_store_;
    RunAsync([this, call, store, account = std::move(*account), shared_bytes,
              policy = std::move(policy)](auto post) {
      auto res = std::make_shared<FileResult<bool>>(store->Put(account, *shared_bytes, policy));
      SecureWipe(*shared_bytes);
      post([this, call, res]() {
        if (!res->ok()) {
          RespondError(call, *res->error);
        } else {
          RespondSuccess(call, nullptr);
        }
        g_object_unref(call);
      });
    });
  } else if (method == "keychainGet") {
    auto account = GetStringArg(args, "account");
    if (!account.has_value()) {
      RespondErrorCode(call, "failed");
      return;
    }
    g_object_ref(call);
    auto store = secure_store_;
    RunAsync([this, call, store, account = std::move(*account)](auto post) {
      auto res = std::make_shared<FileResult<std::vector<uint8_t>>>(store->Get(account));
      post([this, call, res]() {
        if (!res->ok()) {
          RespondError(call, *res->error);
        } else {
          RespondSuccess(
              call, fl_value_new_uint8_list(res->value->data(), res->value->size()));
          SecureWipe(*res->value);
        }
        g_object_unref(call);
      });
    });
  } else if (method == "keychainDelete") {
    auto account = GetStringArg(args, "account");
    if (!account.has_value()) {
      RespondErrorCode(call, "failed");
      return;
    }
    g_object_ref(call);
    auto store = secure_store_;
    RunAsync([this, call, store, account = std::move(*account)](auto post) {
      auto res = std::make_shared<FileResult<bool>>(store->Delete(account));
      post([this, call, res]() {
        if (!res->ok()) {
          RespondError(call, *res->error);
        } else {
          RespondSuccess(call, nullptr);
        }
        g_object_unref(call);
      });
    });
  } else if (method == "keychainList") {
    g_object_ref(call);
    auto store = secure_store_;
    RunAsync([this, call, store](auto post) {
      auto res = std::make_shared<FileResult<std::vector<std::string>>>(store->List());
      post([this, call, res]() {
        if (!res->ok()) {
          RespondError(call, *res->error);
        } else {
          FlValue* list = fl_value_new_list();
          for (const auto& account : *res->value) {
            fl_value_append_take(list, fl_value_new_string(account.c_str()));
          }
          RespondSuccess(call, list);
        }
        g_object_unref(call);
      });
    });
  } else if (method == "biometricCapability") {
    const auto cap = secure_store_->BiometricCapability();
    RespondSuccess(call, fl_value_new_string(cap.c_str()));
  } else if (method == "clipboardWrite") {
    auto text = GetStringArg(args, "text");
    const bool concealed = GetBoolArg(args, "concealed").value_or(false);
    if (!text.has_value()) {
      RespondErrorCode(call, "io");
      return;
    }
    auto res = clipboard_->WriteText(std::move(*text), concealed);
    if (!res.ok()) {
      RespondError(call, *res.error);
      return;
    }
    RespondSuccess(call, fl_value_new_string(res.value->c_str()));
  } else if (method == "clipboardClearIfToken") {
    auto token = GetStringArg(args, "clipboardToken");
    if (!token.has_value()) {
      RespondSuccess(call, fl_value_new_string("failed"));
      return;
    }
    const auto status = clipboard_->ClearIfToken(*token);
    RespondSuccess(call, fl_value_new_string(ClipboardClearStatusWire(status)));
  } else if (method == "clipboardReadImage") {
    auto max_edge = GetIntArg(args, "maxEdgePx").value_or(2048);
    auto max_bytes = GetIntArg(args, "maxBytes").value_or(4LL * 1024LL * 1024LL);
    auto res = clipboard_->ReadImagePng(max_edge, max_bytes);
    if (!res.ok()) {
      RespondError(call, *res.error);
      return;
    }
    RespondSuccess(call, fl_value_new_uint8_list(res.value->data(), res.value->size()));
    SecureWipe(*res.value);
  } else if (method == "captureScreenImage") {
    const bool exclude_self = GetBoolArg(args, "excludeSelf").value_or(true);
    const auto max_edge = GetIntArg(args, "maxEdgePx").value_or(3072);
    const auto max_bytes = GetIntArg(args, "maxBytes").value_or(8LL * 1024LL * 1024LL);
    auto hide = host_ ? [this]() {
      PostToMainAndWait([this]() {
        if (host_) host_->HideAllWindowsForCapture();
      });
    } : std::function<void()>(nullptr);
    auto restore = host_ ? [this]() {
      PostToMain([this]() {
        if (host_) host_->RestoreWindowsAfterCapture();
      });
    } : std::function<void()>(nullptr);
    g_object_ref(call);
    RunAsync([this, call, exclude_self, max_edge, max_bytes, hide, restore](auto post) {
      auto res = std::make_shared<FileResult<std::vector<uint8_t>>>(
          CaptureScreenImagePortal(exclude_self, max_edge, max_bytes, hide, restore));
      post([this, call, res]() {
        if (!res->ok()) {
          RespondError(call, *res->error);
        } else {
          RespondSuccess(
              call, fl_value_new_uint8_list(res->value->data(), res->value->size()));
          SecureWipe(*res->value);
        }
        g_object_unref(call);
      });
    });
  } else if (method == "pickPhotoImage") {
    RespondErrorCode(call, "unsupported");
  } else if (method == "captureCameraImage") {
    RespondErrorCode(call, "unsupported");
  } else if (method == "setStatusItem") {
    if (host_ == nullptr) {
      RespondSuccess(call, nullptr);
      return;
    }
    if (args == nullptr || fl_value_get_type(args) == FL_VALUE_TYPE_NULL) {
      host_->SetStatusItem(std::nullopt);
      RespondSuccess(call, nullptr);
      return;
    }
    TrayItemPresentation pres;
    pres.header = GetStringArg(args, "header").value_or("");
    pres.primary_reference = GetStringArg(args, "primaryReference").value_or("");
    FlValue* actions_val = LookupArg(args, "actions");
    if (actions_val != nullptr && fl_value_get_type(actions_val) == FL_VALUE_TYPE_LIST) {
      const size_t n = fl_value_get_length(actions_val);
      for (size_t i = 0; i < n; ++i) {
        FlValue* item = fl_value_get_list_value(actions_val, i);
        if (item == nullptr || fl_value_get_type(item) != FL_VALUE_TYPE_MAP) continue;
        TrayAction action;
        action.id = GetStringArg(item, "id").value_or("");
        action.title = GetStringArg(item, "title").value_or("");
        action.enabled = GetBoolArg(item, "enabled").value_or(false);
        action.reference = GetStringArg(item, "reference").value_or("");
        action.separator_before = GetBoolArg(item, "separatorBefore").value_or(false);
        pres.actions.push_back(std::move(action));
      }
    }
    if (!host_->SetStatusItem(std::move(pres))) {
      RespondErrorCode(call, "failed");
      return;
    }
    RespondSuccess(call, nullptr);
  } else if (method == "activateWindow") {
    if (host_ != nullptr) host_->ActivateMainWindow();
    RespondSuccess(call, nullptr);
  } else if (method == "hideWindow") {
    if (host_ != nullptr) host_->HideMainWindow();
    RespondSuccess(call, nullptr);
  } else if (method == "requestApplicationTermination") {
    if (host_ != nullptr) {
      if (auto* wm = host_->GetWindowManager()) {
        wm->BeginMainCloseCoordination("termination");
      }
    }
    RespondSuccess(call, nullptr);
  } else if (method == "setMenuItems") {
    RespondErrorCode(call, "unsupported");
  } else if (method == "setSecureInputActive") {
    RespondErrorCode(call, "unsupported");
  } else if (method == "windowInsets") {
    auto window_id = GetStringArg(args, "windowId").value_or("main");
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
    auto window_id = GetStringArg(args, "windowId").value_or("main");
    if (window_id != "main" && host_ != nullptr && host_->GetWindowManager() != nullptr) {
      host_->GetWindowManager()->StartSecondaryWindowDrag(window_id);
    } else if (host_ != nullptr) {
      host_->StartWindowDrag();
    }
    RespondSuccess(call, nullptr);
  } else if (method == "performTitlebarDoubleClick") {
    auto window_id = GetStringArg(args, "windowId").value_or("main");
    if (window_id != "main" && host_ != nullptr && host_->GetWindowManager() != nullptr) {
      host_->GetWindowManager()->PerformSecondaryTitlebarDoubleClick(window_id);
    } else if (host_ != nullptr) {
      host_->PerformTitlebarDoubleClick();
    }
    RespondSuccess(call, nullptr);
  } else if (method == "performWindowControl") {
    auto window_id = GetStringArg(args, "windowId").value_or("main");
    auto action = GetStringArg(args, "action").value_or("");
    if (window_id != "main" && host_ != nullptr && host_->GetWindowManager() != nullptr) {
      host_->GetWindowManager()->PerformSecondaryWindowControl(window_id, action);
    } else if (host_ != nullptr) {
      host_->PerformWindowControl(action);
    }
    RespondSuccess(call, nullptr);
  } else if (method == "setWindowPresentation") {
    auto window_id = GetStringArg(args, "windowId").value_or("main");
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
  } else if (method == "openWindow") {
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
    auto window_id = GetStringArg(args, "windowId").value_or("main");
    auto* wm = host_ ? host_->GetWindowManager() : nullptr;
    if (wm != nullptr) {
      if (window_id == "main") {
        wm->BeginMainCloseCoordination("window");
      } else {
        wm->RequestSecondaryClose(window_id);
      }
    }
    RespondSuccess(call, nullptr);
  } else if (method == "stateChanged") {
    EmitPeerStateChanged();
    RespondSuccess(call, nullptr);
  } else if (method == "promptWindowClose") {
    auto* wm = host_ ? host_->GetWindowManager() : nullptr;
    auto req_id = GetStringArg(args, "requestId");
    auto window_id = GetStringArg(args, "windowId");
    auto scope = GetStringArg(args, "scope");
    if (wm == nullptr || !req_id.has_value() || !window_id.has_value() || !scope.has_value()) {
      RespondErrorCode(call, "failed");
      return;
    }
    g_object_ref(call);
    wm->PromptWindowClose(
        *req_id, *window_id, *scope,
        [call](std::optional<bool> approved, std::optional<std::string> err) {
          if (err.has_value()) {
            RespondErrorCode(call, err->c_str());
          } else {
            RespondSuccess(call, fl_value_new_bool(approved.value_or(false)));
          }
          g_object_unref(call);
        });
  } else if (method == "hideSecondaryWindow") {
    auto* wm = host_ ? host_->GetWindowManager() : nullptr;
    auto window_id = GetStringArg(args, "windowId");
    if (wm != nullptr && window_id.has_value()) {
      if (auto err = wm->HideSecondaryWindow(*window_id)) {
        RespondErrorCode(call, err->c_str());
        return;
      }
    }
    RespondSuccess(call, nullptr);
  } else if (method == "restoreSecondaryWindows") {
    auto* wm = host_ ? host_->GetWindowManager() : nullptr;
    if (wm != nullptr) {
      wm->RestoreSecondaryWindows(GetStringListArg(args, "windowIds"));
    }
    RespondSuccess(call, nullptr);
  } else if (method == "closeSecondaryWindows") {
    auto* wm = host_ ? host_->GetWindowManager() : nullptr;
    if (wm != nullptr) {
      wm->CloseAllSecondaryWindows();
    }
    RespondSuccess(call, nullptr);
  } else if (method == "completeTermination") {
    auto* wm = host_ ? host_->GetWindowManager() : nullptr;
    if (wm == nullptr) {
      RespondSuccess(call, nullptr);
      return;
    }
    g_object_ref(call);
    wm->CompleteTermination(
        GetStringListArg(args, "closeWindowIds"),
        [call](std::optional<std::string> err) {
          if (err.has_value()) {
            RespondErrorCode(call, err->c_str());
          } else {
            RespondSuccess(call, nullptr);
          }
          g_object_unref(call);
        });
  } else {
    g_autoptr(GError) err = nullptr;
    fl_method_call_respond_not_implemented(call, &err);
  }
}

}  // namespace keeva::linux_host
