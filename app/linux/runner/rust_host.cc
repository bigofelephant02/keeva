#include "rust_host.h"

#include <dlfcn.h>
#include <glib.h>

#include <algorithm>
#include <cctype>
#include <cstdio>
#include <cstring>
#include <limits>
#include <utility>

#include "clipboard_store.h"
#include "file_store.h"
#include "platform_channel.h"
#include "screen_capture.h"
#include "secure_store.h"
#include "tray_icon.h"
#include "utils.h"
#include "web_auth.h"
#include "window_manager.h"

namespace keeva::linux_host {

namespace {

struct IdleTask {
  std::shared_ptr<HostCallbackState> state;
  std::function<void()> fn;
};

gboolean RunIdleTask(gpointer user_data) {
  auto* task = static_cast<IdleTask*>(user_data);
  if (task != nullptr) {
    bool alive = false;
    {
      std::lock_guard<std::mutex> lock(task->state->mutex);
      alive = task->state->alive;
    }
    if (alive && task->fn) {
      task->fn();
    }
  }
  return G_SOURCE_REMOVE;
}

void DestroyIdleTask(gpointer user_data) {
  delete static_cast<IdleTask*>(user_data);
}

template <typename Fn>
bool LoadSymbol(void* handle, const char* name, Fn* out) {
  void* sym = ::dlsym(handle, name);
  if (sym == nullptr) {
    return false;
  }
  *out = reinterpret_cast<Fn>(sym);
  return true;
}

std::string CopyCStr(const char* s) {
  return s != nullptr ? std::string(s) : std::string();
}

std::vector<uint8_t> CopyBytes(const uint8_t* ptr, size_t len) {
  if (ptr == nullptr || len == 0) {
    return {};
  }
  return std::vector<uint8_t>(ptr, ptr + len);
}

uint32_t MapErrorCode(std::string_view code) {
  if (code == "notFound") return KEEVA_OP_ERR_NOT_FOUND;
  if (code == "permissionDenied") return KEEVA_OP_ERR_PERMISSION_DENIED;
  if (code == "alreadyExists") return KEEVA_OP_ERR_ALREADY_EXISTS;
  if (code == "tooLarge") return KEEVA_OP_ERR_TOO_LARGE;
  if (code == "invalidReference") return KEEVA_OP_ERR_INVALID_REFERENCE;
  if (code == "unsupported") return KEEVA_OP_ERR_UNSUPPORTED;
  if (code == "io") return KEEVA_OP_ERR_IO;
  if (code == "outcomeUncertain") return KEEVA_OP_ERR_OUTCOME_UNCERTAIN;
  if (code == "unexpected") return KEEVA_OP_ERR_UNEXPECTED;
  if (code == "cancelled") return KEEVA_OP_ERR_CANCELLED;
  if (code == "unavailable") return KEEVA_OP_ERR_UNAVAILABLE;
  if (code == "empty") return KEEVA_OP_ERR_EMPTY;
  return KEEVA_OP_ERR_FAILED;
}

std::string_view MapKeychainPolicy(uint32_t policy) {
  switch (policy) {
    case KEEVA_KEYCHAIN_POLICY_BIOMETRY_CURRENT_SET:
      return "biometryCurrentSet";
    case KEEVA_KEYCHAIN_POLICY_WHEN_UNLOCKED_THIS_DEVICE_ONLY:
      return "whenUnlockedThisDeviceOnly";
    case KEEVA_KEYCHAIN_POLICY_WINDOWS_HELLO:
      return "windowsHello";
    default:
      return "";
  }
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

void AppendJsonEscaped(std::string* out, std::string_view text) {
  out->push_back('"');
  for (unsigned char ch : text) {
    switch (ch) {
      case '"':
        out->append("\\\"");
        break;
      case '\\':
        out->append("\\\\");
        break;
      case '\b':
        out->append("\\b");
        break;
      case '\f':
        out->append("\\f");
        break;
      case '\n':
        out->append("\\n");
        break;
      case '\r':
        out->append("\\r");
        break;
      case '\t':
        out->append("\\t");
        break;
      default:
        if (ch < 0x20) {
          char buf[8];
          std::snprintf(buf, sizeof(buf), "\\u%04x", ch);
          out->append(buf);
        } else {
          out->push_back(static_cast<char>(ch));
        }
        break;
    }
  }
  out->push_back('"');
}

void AppendJsonFieldString(std::string* out, bool* first, const char* key, std::string_view val) {
  if (!*first) {
    out->push_back(',');
  }
  *first = false;
  AppendJsonEscaped(out, key);
  out->push_back(':');
  AppendJsonEscaped(out, val);
}

void AppendJsonFieldBool(std::string* out, bool* first, const char* key, bool val) {
  if (!*first) {
    out->push_back(',');
  }
  *first = false;
  AppendJsonEscaped(out, key);
  out->push_back(':');
  out->append(val ? "true" : "false");
}

std::string EncodeIdentityJson(const FileIdentity& id) {
  std::string out = "{";
  bool first = true;
  AppendJsonFieldString(&out, &first, "scope", id.scope);
  AppendJsonFieldString(&out, &first, "value", id.value);
  out.push_back('}');
  return out;
}

void AppendJsonFieldRaw(std::string* out, bool* first, const char* key, std::string_view raw) {
  if (!*first) {
    out->push_back(',');
  }
  *first = false;
  AppendJsonEscaped(out, key);
  out->push_back(':');
  out->append(raw);
}

std::string EncodeFileSelectionJson(const FileReferenceInfo& info) {
  std::string out = "{";
  bool first = true;
  AppendJsonFieldString(&out, &first, "reference", info.reference);
  AppendJsonFieldString(&out, &first, "display_name", info.display_name);
  AppendJsonFieldString(&out, &first, "directory", info.directory);
  if (info.writable.has_value()) {
    AppendJsonFieldBool(&out, &first, "writable", *info.writable);
  }
  out.push_back('}');
  return out;
}

std::string EncodeSaveGrantJson(const SaveGrantInfo& info) {
  std::string out = "{";
  bool first = true;
  AppendJsonFieldString(&out, &first, "token", info.token);
  AppendJsonFieldString(&out, &first, "display_name", info.display_name);
  AppendJsonFieldString(&out, &first, "directory", info.directory);
  if (info.destination_identity.has_value()) {
    AppendJsonFieldRaw(
        &out, &first, "destination_identity", EncodeIdentityJson(*info.destination_identity));
  }
  out.push_back('}');
  return out;
}

std::string EncodeCreatedFileJson(const CreatedFileInfo& info) {
  std::string out = "{";
  bool first = true;
  AppendJsonFieldString(&out, &first, "reference", info.reference.reference);
  AppendJsonFieldString(&out, &first, "display_name", info.reference.display_name);
  AppendJsonFieldString(&out, &first, "directory", info.reference.directory);
  if (info.identity.has_value()) {
    AppendJsonFieldRaw(&out, &first, "identity", EncodeIdentityJson(*info.identity));
  }
  out.push_back('}');
  return out;
}

std::string EncodeReadFileMetaJson(const FileReadInfo& info) {
  std::string out = "{";
  bool first = true;
  if (info.identity.has_value()) {
    AppendJsonFieldRaw(&out, &first, "identity", EncodeIdentityJson(*info.identity));
  }
  if (info.writable.has_value()) {
    AppendJsonFieldBool(&out, &first, "writable", *info.writable);
  }
  out.push_back('}');
  return out;
}

std::string EncodeJsonStringArray(const std::vector<std::string>& items) {
  std::string out = "[";
  for (size_t i = 0; i < items.size(); ++i) {
    if (i > 0) out.push_back(',');
    AppendJsonEscaped(&out, items[i]);
  }
  out.push_back(']');
  return out;
}

void AppendUtf8Codepoint(std::string* out, uint32_t cp) {
  if (cp <= 0x7F) {
    out->push_back(static_cast<char>(cp));
  } else if (cp <= 0x7FF) {
    out->push_back(static_cast<char>(0xC0 | (cp >> 6)));
    out->push_back(static_cast<char>(0x80 | (cp & 0x3F)));
  } else if (cp <= 0xFFFF) {
    out->push_back(static_cast<char>(0xE0 | (cp >> 12)));
    out->push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
    out->push_back(static_cast<char>(0x80 | (cp & 0x3F)));
  } else if (cp <= 0x10FFFF) {
    out->push_back(static_cast<char>(0xF0 | (cp >> 18)));
    out->push_back(static_cast<char>(0x80 | ((cp >> 12) & 0x3F)));
    out->push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
    out->push_back(static_cast<char>(0x80 | (cp & 0x3F)));
  }
}

class JsonReader {
 public:
  explicit JsonReader(std::string_view input) : input_(input) {}

  void SkipWs() {
    while (pos_ < input_.size()) {
      const char ch = input_[pos_];
      if (ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n') {
        ++pos_;
      } else {
        break;
      }
    }
  }

  bool AtEnd() {
    SkipWs();
    return pos_ >= input_.size();
  }

  bool ConsumeChar(char expected) {
    SkipWs();
    if (pos_ < input_.size() && input_[pos_] == expected) {
      ++pos_;
      return true;
    }
    return false;
  }

  bool PeekChar(char* out) {
    SkipWs();
    if (pos_ >= input_.size()) {
      return false;
    }
    *out = input_[pos_];
    return true;
  }

  bool ParseLiteral(std::string_view lit) {
    SkipWs();
    if (input_.substr(pos_, lit.size()) == lit) {
      pos_ += lit.size();
      return true;
    }
    return false;
  }

  bool ParseBool(bool* out) {
    if (ParseLiteral("true")) {
      *out = true;
      return true;
    }
    if (ParseLiteral("false")) {
      *out = false;
      return true;
    }
    return false;
  }

  bool ParseString(std::string* out) {
    SkipWs();
    if (pos_ >= input_.size() || input_[pos_] != '"') {
      return false;
    }
    ++pos_;
    out->clear();
    while (pos_ < input_.size()) {
      const char ch = input_[pos_++];
      if (ch == '"') {
        return true;
      }
      if (static_cast<unsigned char>(ch) < 0x20) {
        return false;
      }
      if (ch != '\\') {
        out->push_back(ch);
        continue;
      }
      if (pos_ >= input_.size()) {
        return false;
      }
      const char esc = input_[pos_++];
      switch (esc) {
        case '"': out->push_back('"'); break;
        case '\\': out->push_back('\\'); break;
        case '/': out->push_back('/'); break;
        case 'b': out->push_back('\b'); break;
        case 'f': out->push_back('\f'); break;
        case 'n': out->push_back('\n'); break;
        case 'r': out->push_back('\r'); break;
        case 't': out->push_back('\t'); break;
        case 'u': {
          uint32_t hi = 0;
          if (!ParseHex4(&hi)) return false;
          if (hi >= 0xD800 && hi <= 0xDBFF) {
            if (pos_ + 2 > input_.size() || input_[pos_] != '\\' || input_[pos_ + 1] != 'u') {
              return false;
            }
            pos_ += 2;
            uint32_t lo = 0;
            if (!ParseHex4(&lo) || lo < 0xDC00 || lo > 0xDFFF) {
              return false;
            }
            const uint32_t cp = 0x10000 + (((hi - 0xD800) << 10) | (lo - 0xDC00));
            AppendUtf8Codepoint(out, cp);
          } else if (hi >= 0xDC00 && hi <= 0xDFFF) {
            return false;
          } else {
            AppendUtf8Codepoint(out, hi);
          }
          break;
        }
        default:
          return false;
      }
    }
    return false;
  }

  bool SkipValue(int depth = 0) {
    if (depth > 32) {
      return false;
    }
    char ch = 0;
    if (!PeekChar(&ch)) {
      return false;
    }
    if (ch == '"') {
      std::string dummy;
      return ParseString(&dummy);
    }
    if (ch == 't') return ParseLiteral("true");
    if (ch == 'f') return ParseLiteral("false");
    if (ch == 'n') return ParseLiteral("null");
    if (ch == '[') {
      ++pos_;
      if (ConsumeChar(']')) return true;
      while (true) {
        if (!SkipValue(depth + 1)) return false;
        if (ConsumeChar(']')) return true;
        if (!ConsumeChar(',')) return false;
      }
    }
    if (ch == '{') {
      ++pos_;
      if (ConsumeChar('}')) return true;
      std::string key;
      while (true) {
        if (!ParseString(&key) || !ConsumeChar(':') || !SkipValue(depth + 1)) return false;
        if (ConsumeChar('}')) return true;
        if (!ConsumeChar(',')) return false;
      }
    }
    if (ch == '-' || (ch >= '0' && ch <= '9')) {
      if (input_[pos_] == '-') ++pos_;
      bool has_digit = false;
      while (pos_ < input_.size() && input_[pos_] >= '0' && input_[pos_] <= '9') {
        has_digit = true;
        ++pos_;
      }
      if (!has_digit) return false;
      if (pos_ < input_.size() && input_[pos_] == '.') {
        ++pos_;
        bool has_frac = false;
        while (pos_ < input_.size() && input_[pos_] >= '0' && input_[pos_] <= '9') {
          has_frac = true;
          ++pos_;
        }
        if (!has_frac) return false;
      }
      if (pos_ < input_.size() && (input_[pos_] == 'e' || input_[pos_] == 'E')) {
        ++pos_;
        if (pos_ < input_.size() && (input_[pos_] == '+' || input_[pos_] == '-')) ++pos_;
        bool has_exp = false;
        while (pos_ < input_.size() && input_[pos_] >= '0' && input_[pos_] <= '9') {
          has_exp = true;
          ++pos_;
        }
        if (!has_exp) return false;
      }
      return true;
    }
    return false;
  }

 private:
  bool ParseHex4(uint32_t* out) {
    if (pos_ + 4 > input_.size()) {
      return false;
    }
    uint32_t acc = 0;
    for (int i = 0; i < 4; ++i) {
      const char c = input_[pos_++];
      acc <<= 4;
      if (c >= '0' && c <= '9') acc |= static_cast<uint32_t>(c - '0');
      else if (c >= 'a' && c <= 'f') acc |= static_cast<uint32_t>(c - 'a' + 10);
      else if (c >= 'A' && c <= 'F') acc |= static_cast<uint32_t>(c - 'A' + 10);
      else return false;
    }
    *out = acc;
    return true;
  }

  std::string_view input_;
  size_t pos_ = 0;
};

std::vector<std::string> ParseJsonStringArray(std::string_view json) {
  std::vector<std::string> out;
  JsonReader r(json);
  if (!r.ConsumeChar('[')) {
    return out;
  }
  if (r.ConsumeChar(']')) {
    return out;
  }
  while (true) {
    std::string item;
    if (!r.ParseString(&item)) {
      return {};
    }
    out.push_back(std::move(item));
    if (r.ConsumeChar(']')) {
      break;
    }
    if (!r.ConsumeChar(',')) {
      return {};
    }
  }
  return r.AtEnd() ? out : std::vector<std::string>{};
}

bool ParseTrayActionObject(JsonReader* r, TrayAction* action) {
  if (!r->ConsumeChar('{')) {
    return false;
  }
  if (r->ConsumeChar('}')) {
    return true;
  }
  while (true) {
    std::string key;
    if (!r->ParseString(&key) || !r->ConsumeChar(':')) {
      return false;
    }
    if (key == "id") {
      if (!r->ParseString(&action->id)) return false;
    } else if (key == "title") {
      if (!r->ParseString(&action->title)) return false;
    } else if (key == "reference") {
      if (!r->ParseString(&action->reference)) return false;
    } else if (key == "enabled") {
      if (!r->ParseBool(&action->enabled)) return false;
    } else if (key == "separatorBefore") {
      if (!r->ParseBool(&action->separator_before)) return false;
    } else {
      if (!r->SkipValue()) return false;
    }
    if (r->ConsumeChar('}')) {
      return true;
    }
    if (!r->ConsumeChar(',')) {
      return false;
    }
  }
}

bool ParseStatusItemJson(std::string_view json, std::optional<TrayItemPresentation>* out) {
  JsonReader r(json);
  if (r.ParseLiteral("null")) {
    if (!r.AtEnd()) return false;
    *out = std::nullopt;
    return true;
  }
  if (!r.ConsumeChar('{')) {
    return false;
  }
  TrayItemPresentation pres;
  if (!r.ConsumeChar('}')) {
    while (true) {
      std::string key;
      if (!r.ParseString(&key) || !r.ConsumeChar(':')) {
        return false;
      }
      if (key == "header") {
        if (!r.ParseString(&pres.header)) return false;
      } else if (key == "primaryReference") {
        if (!r.ParseString(&pres.primary_reference)) return false;
      } else if (key == "actions") {
        if (!r.ConsumeChar('[')) return false;
        if (!r.ConsumeChar(']')) {
          while (true) {
            TrayAction action;
            if (!ParseTrayActionObject(&r, &action)) return false;
            pres.actions.push_back(std::move(action));
            if (r.ConsumeChar(']')) break;
            if (!r.ConsumeChar(',')) return false;
          }
        }
      } else {
        if (!r.SkipValue()) return false;
      }
      if (r.ConsumeChar('}')) break;
      if (!r.ConsumeChar(',')) return false;
    }
  }
  if (!r.AtEnd()) {
    return false;
  }
  *out = std::move(pres);
  return true;
}

std::optional<uint32_t> SystemEventNameToCode(std::string_view name) {
  if (name == "screenLocked") return KEEVA_SYS_EVENT_SCREEN_LOCKED;
  if (name == "willSleep") return KEEVA_SYS_EVENT_WILL_SLEEP;
  if (name == "didWake") return KEEVA_SYS_EVENT_DID_WAKE;
  if (name == "appActivated") return KEEVA_SYS_EVENT_APP_ACTIVATED;
  if (name == "appDeactivated") return KEEVA_SYS_EVENT_APP_DEACTIVATED;
  return std::nullopt;
}

}  // namespace

RustHost::RustHost()
    : state_(std::make_shared<HostCallbackState>()),
      main_thread_id_(std::this_thread::get_id()) {}

RustHost::~RustHost() {
  Shutdown();
}

bool RustHost::LoadLibrary() {
  if (dl_handle_ != nullptr) {
    return loaded_;
  }
  if (auto exe = QueryCurrentProcessExecutablePath()) {
    const size_t slash = exe->find_last_of('/');
    if (slash != std::string::npos) {
      const std::string bundled = exe->substr(0, slash + 1) + "lib/libkeeva_facade.so";
      dl_handle_ = ::dlopen(bundled.c_str(), RTLD_NOW | RTLD_GLOBAL);
    }
  }
  if (dl_handle_ == nullptr) {
    dl_handle_ = ::dlopen("libkeeva_facade.so", RTLD_NOW | RTLD_GLOBAL);
  }
  if (dl_handle_ == nullptr) {
    return false;
  }
  const bool ok =
      LoadSymbol(dl_handle_, "keeva_host_init", &symbols_.init) &&
      LoadSymbol(dl_handle_, "keeva_host_shutdown", &symbols_.shutdown) &&
      LoadSymbol(dl_handle_, "keeva_host_set_locale", &symbols_.set_locale) &&
      LoadSymbol(dl_handle_, "keeva_host_report_system_event", &symbols_.report_system_event) &&
      LoadSymbol(dl_handle_, "keeva_host_execute_status_action", &symbols_.execute_status_action) &&
      LoadSymbol(dl_handle_, "keeva_host_file_dropped", &symbols_.file_dropped) &&
      LoadSymbol(dl_handle_, "keeva_host_set_ui_attached", &symbols_.set_ui_attached) &&
      LoadSymbol(
          dl_handle_, "keeva_host_begin_close_coordination", &symbols_.begin_close_coordination) &&
      LoadSymbol(
          dl_handle_,
          "keeva_host_report_window_close_result",
          &symbols_.report_window_close_result) &&
      LoadSymbol(dl_handle_, "keeva_host_wake_now", &symbols_.wake_now) &&
      LoadSymbol(dl_handle_, "keeva_host_complete_op", &symbols_.complete_op);
  loaded_ = ok;
  return ok;
}

KeevaPlatformVTable RustHost::BuildVTable() {
  KeevaPlatformVTable t{};
  t.abi_version = KEEVA_HOST_ABI_VERSION;
  t.user_data = this;

  t.pick_open_file = &RustHost::CbPickOpenFile;
  t.pick_save_file = &RustHost::CbPickSaveFile;
  t.application_support_directory = &RustHost::CbApplicationSupportDirectory;
  t.create_reference = &RustHost::CbCreateReference;
  t.read_file = &RustHost::CbReadFile;
  t.atomic_replace = &RustHost::CbAtomicReplace;
  t.write_new_file = &RustHost::CbWriteNewFile;

  t.keychain_put = &RustHost::CbKeychainPut;
  t.keychain_get = &RustHost::CbKeychainGet;
  t.keychain_delete = &RustHost::CbKeychainDelete;
  t.keychain_list = &RustHost::CbKeychainList;
  t.biometric_capability = &RustHost::CbBiometricCapability;

  t.clipboard_write = &RustHost::CbClipboardWrite;
  t.clipboard_clear_if_token = &RustHost::CbClipboardClearIfToken;
  t.clipboard_read_image = &RustHost::CbClipboardReadImage;
  t.capture_screen_image = &RustHost::CbCaptureScreenImage;
  t.pick_photo_image = &RustHost::CbPickPhotoImage;
  t.capture_camera_image = &RustHost::CbCaptureCameraImage;

  t.open_url = &RustHost::CbOpenUrl;
  t.open_web_auth = &RustHost::CbOpenWebAuth;

  t.release_reference = &RustHost::CbReleaseReference;
  t.discard_handle = &RustHost::CbDiscardHandle;
  t.discard_save_grant = &RustHost::CbDiscardSaveGrant;
  t.reveal_in_file_manager = &RustHost::CbRevealInFileManager;
  t.set_status_item = &RustHost::CbSetStatusItem;
  t.activate_window = &RustHost::CbActivateWindow;
  t.hide_window = &RustHost::CbHideWindow;
  t.open_settings_window = &RustHost::CbOpenSettingsWindow;
  t.close_secondary_windows = &RustHost::CbCloseSecondaryWindows;
  t.request_application_termination = &RustHost::CbRequestApplicationTermination;

  t.prompt_window_close = &RustHost::CbPromptWindowClose;
  t.hide_secondary_window = &RustHost::CbHideSecondaryWindow;
  t.restore_secondary_windows = &RustHost::CbRestoreSecondaryWindows;
  t.complete_termination = &RustHost::CbCompleteTermination;
  return t;
}

bool RustHost::LoadAndInit(
    const RustHostServices& services,
    const std::string& support_dir,
    const std::string& locale) {
  if (initialized_) {
    return true;
  }
  services_ = services;
  if (!LoadLibrary()) {
    return false;
  }
  vtable_ = BuildVTable();
  const bool ok = symbols_.init(&vtable_, support_dir.c_str(), locale.c_str());
  if (ok) {
    initialized_ = true;
  }
  return ok;
}

void RustHost::Shutdown() {
  if (shutting_down_) {
    return;
  }
  shutting_down_ = true;

  if (initialized_ && symbols_.shutdown != nullptr) {
    symbols_.shutdown();
  }
  initialized_ = false;

  {
    std::unique_lock<std::mutex> lock(state_->mutex);
    state_->alive = false;
    state_->cv.notify_all();
    state_->cv.wait(lock, [this]() { return state_->active_workers == 0; });
  }

  if (services_.clipboard != nullptr) {
    services_.clipboard->DetachCallbacks();
  }
  services_ = {};
}

bool RustHost::IsMainThread() const {
  return std::this_thread::get_id() == main_thread_id_;
}

void RustHost::PostToMain(std::function<void()> fn) {
  if (!fn) {
    return;
  }
  {
    std::lock_guard<std::mutex> lock(state_->mutex);
    if (!state_->alive) {
      return;
    }
  }
  if (IsMainThread()) {
    fn();
    return;
  }
  auto* task = new IdleTask{state_, std::move(fn)};
  g_idle_add_full(G_PRIORITY_DEFAULT_IDLE, RunIdleTask, task, DestroyIdleTask);
}

bool RustHost::PostToMainAndWait(std::function<void()> fn) {
  if (!fn) {
    return false;
  }
  if (IsMainThread()) {
    std::lock_guard<std::mutex> lock(state_->mutex);
    if (!state_->alive) {
      return false;
    }
    fn();
    return true;
  }
  auto state = state_;
  bool done = false;
  {
    std::lock_guard<std::mutex> lock(state->mutex);
    if (!state->alive) {
      return false;
    }
  }
  auto* task = new IdleTask{
      state,
      [state, &done, fn = std::move(fn)]() mutable {
        fn();
        {
          std::lock_guard<std::mutex> lock(state->mutex);
          done = true;
        }
        state->cv.notify_all();
      }};
  g_idle_add_full(G_PRIORITY_DEFAULT_IDLE, RunIdleTask, task, DestroyIdleTask);
  std::unique_lock<std::mutex> lock(state->mutex);
  state->cv.wait(lock, [&]() { return done || !state->alive; });
  return done;
}

void RustHost::RunAsync(std::function<void()> task) {
  auto state = state_;
  {
    std::lock_guard<std::mutex> lock(state->mutex);
    if (!state->alive) {
      return;
    }
    ++state->active_workers;
  }
  std::thread([state, task = std::move(task)]() mutable {
    task();
    std::lock_guard<std::mutex> lock(state->mutex);
    --state->active_workers;
    if (state->active_workers == 0) {
      state->cv.notify_all();
    }
  }).detach();
}

void RustHost::CompleteOp(
    uint64_t op_id,
    uint32_t status,
    const uint8_t* payload,
    size_t payload_len,
    const char* sys_domain,
    int32_t sys_code) {
  if (symbols_.complete_op != nullptr) {
    symbols_.complete_op(op_id, status, payload, payload_len, sys_domain, sys_code);
  }
}

void RustHost::CompleteEmpty(
    uint64_t op_id, uint32_t status, const char* sys_domain, int32_t sys_code) {
  CompleteOp(op_id, status, nullptr, 0, sys_domain, sys_code);
}

void RustHost::CompleteUtf8(uint64_t op_id, uint32_t status, const std::string& text) {
  CompleteOp(
      op_id,
      status,
      reinterpret_cast<const uint8_t*>(text.data()),
      text.size(),
      nullptr,
      0);
}

void RustHost::CompleteError(uint64_t op_id, const FileOpError& error) {
  const uint32_t status = MapErrorCode(error.code);
  if (error.system.has_value()) {
    CompleteEmpty(op_id, status, error.system->domain.c_str(), error.system->code);
  } else {
    CompleteEmpty(op_id, status);
  }
}

void RustHost::SetLocale(const std::string& locale) {
  if (initialized_ && symbols_.set_locale != nullptr) {
    symbols_.set_locale(locale.c_str());
  }
}

void RustHost::ReportSystemEvent(std::string_view event_name) {
  if (auto code = SystemEventNameToCode(event_name)) {
    ReportSystemEventCode(*code);
  }
}

void RustHost::ReportSystemEventCode(uint32_t event_code) {
  if (initialized_ && symbols_.report_system_event != nullptr) {
    symbols_.report_system_event(event_code);
  }
}

void RustHost::ExecuteStatusAction(const std::string& reference) {
  if (initialized_ && symbols_.execute_status_action != nullptr) {
    symbols_.execute_status_action(reference.c_str());
  }
}

void RustHost::FileDropped(const std::string& handle) {
  if (initialized_ && symbols_.file_dropped != nullptr) {
    symbols_.file_dropped(handle.c_str());
  }
}

void RustHost::SetUiAttached(const std::string& window_id, bool attached) {
  if (initialized_ && symbols_.set_ui_attached != nullptr) {
    symbols_.set_ui_attached(window_id.c_str(), attached);
  }
}

void RustHost::BeginCloseCoordination(
    uint32_t kind, const std::vector<std::string>& secondary_ids) {
  if (initialized_ && symbols_.begin_close_coordination != nullptr) {
    const std::string json = EncodeJsonStringArray(secondary_ids);
    symbols_.begin_close_coordination(kind, json.c_str());
  }
}

void RustHost::ReportWindowCloseResult(const std::string& request_id, bool approved) {
  if (initialized_ && symbols_.report_window_close_result != nullptr) {
    symbols_.report_window_close_result(request_id.c_str(), approved);
  }
}

void RustHost::WakeNow() {
  if (initialized_ && symbols_.wake_now != nullptr) {
    symbols_.wake_now();
  }
}

void RustHost::CbPickOpenFile(void* user_data, uint64_t op_id, const char* extensions_json) {
  auto* self = static_cast<RustHost*>(user_data);
  if (self == nullptr) return;
  auto exts = ParseJsonStringArray(CopyCStr(extensions_json));
  self->PostToMain([self, op_id, exts = std::move(exts)]() {
    if (self->modal_dialog_depth_ > 0) {
      self->CompleteEmpty(op_id, KEEVA_OP_ERR_IO);
      return;
    }
    ++self->modal_dialog_depth_;
    GtkWindow* owner = self->services_.window_host ? self->services_.window_host->GetWindow() : nullptr;
    auto res = PickOpenFileDialog(owner, exts);
    --self->modal_dialog_depth_;
    if (!res.ok()) {
      self->CompleteError(op_id, *res.error);
      return;
    }
    if (!res.value->has_value()) {
      self->CompleteEmpty(op_id, KEEVA_OP_OK);
      return;
    }
    self->CompleteUtf8(op_id, KEEVA_OP_OK, EncodeFileSelectionJson(*(*res.value)));
  });
}

void RustHost::CbPickSaveFile(
    void* user_data, uint64_t op_id, const char* suggested_name, const char* extensions_json) {
  auto* self = static_cast<RustHost*>(user_data);
  if (self == nullptr) return;
  auto suggested = CopyCStr(suggested_name);
  auto exts = ParseJsonStringArray(CopyCStr(extensions_json));
  self->PostToMain([self, op_id, suggested = std::move(suggested), exts = std::move(exts)]() {
    if (self->modal_dialog_depth_ > 0) {
      self->CompleteEmpty(op_id, KEEVA_OP_ERR_IO);
      return;
    }
    if (!self->services_.grants) {
      self->CompleteEmpty(op_id, KEEVA_OP_ERR_UNAVAILABLE);
      return;
    }
    ++self->modal_dialog_depth_;
    GtkWindow* owner = self->services_.window_host ? self->services_.window_host->GetWindow() : nullptr;
    auto res = PickSaveFileDialog(owner, *self->services_.grants, suggested, exts);
    --self->modal_dialog_depth_;
    if (!res.ok()) {
      self->CompleteError(op_id, *res.error);
      return;
    }
    if (!res.value->has_value()) {
      self->CompleteEmpty(op_id, KEEVA_OP_OK);
      return;
    }
    self->CompleteUtf8(op_id, KEEVA_OP_OK, EncodeSaveGrantJson(*(*res.value)));
  });
}

void RustHost::CbApplicationSupportDirectory(void* user_data, uint64_t op_id) {
  auto* self = static_cast<RustHost*>(user_data);
  if (self == nullptr) return;
  self->RunAsync([self, op_id]() {
    auto dir = ApplicationSupportDirectory();
    if (!dir.ok()) {
      self->CompleteError(op_id, *dir.error);
      return;
    }
    self->CompleteUtf8(op_id, KEEVA_OP_OK, *dir.value);
  });
}

void RustHost::CbCreateReference(void* user_data, uint64_t op_id, const char* handle) {
  auto* self = static_cast<RustHost*>(user_data);
  if (self == nullptr) return;
  auto h = CopyCStr(handle);
  auto drops = self->services_.drops;
  self->RunAsync([self, op_id, drops, h = std::move(h)]() {
    if (!drops) {
      self->CompleteEmpty(op_id, KEEVA_OP_ERR_INVALID_REFERENCE);
      return;
    }
    auto path = drops->TakeDrop(h);
    if (!path.ok()) {
      self->CompleteError(op_id, *path.error);
      return;
    }
    auto desc = DescribePathReference(*path.value);
    if (!desc.ok()) {
      self->CompleteError(op_id, *desc.error);
      return;
    }
    self->CompleteUtf8(op_id, KEEVA_OP_OK, EncodeFileSelectionJson(*desc.value));
  });
}

void RustHost::CbReadFile(
    void* user_data, uint64_t op_id, const char* reference, uint64_t max_bytes) {
  auto* self = static_cast<RustHost*>(user_data);
  if (self == nullptr) return;
  auto ref = CopyCStr(reference);
  const int64_t limit = max_bytes > static_cast<uint64_t>(std::numeric_limits<int64_t>::max())
                            ? std::numeric_limits<int64_t>::max()
                            : static_cast<int64_t>(max_bytes);
  self->RunAsync([self, op_id, ref = std::move(ref), limit]() {
    auto res = ReadBoundedFile(ref, limit);
    if (!res.ok()) {
      self->CompleteError(op_id, *res.error);
      return;
    }
    const std::string meta_json = EncodeReadFileMetaJson(*res.value);
    if (meta_json.size() > std::numeric_limits<uint32_t>::max()) {
      SecureWipe(res.value->bytes);
      self->CompleteEmpty(op_id, KEEVA_OP_ERR_UNEXPECTED);
      return;
    }
    const uint32_t meta_len = static_cast<uint32_t>(meta_json.size());
    std::vector<uint8_t> payload;
    payload.reserve(4 + meta_json.size() + res.value->bytes.size());
    payload.push_back(static_cast<uint8_t>(meta_len & 0xFF));
    payload.push_back(static_cast<uint8_t>((meta_len >> 8) & 0xFF));
    payload.push_back(static_cast<uint8_t>((meta_len >> 16) & 0xFF));
    payload.push_back(static_cast<uint8_t>((meta_len >> 24) & 0xFF));
    payload.insert(payload.end(), meta_json.begin(), meta_json.end());
    payload.insert(payload.end(), res.value->bytes.begin(), res.value->bytes.end());
    SecureWipe(res.value->bytes);
    self->CompleteOp(op_id, KEEVA_OP_OK, payload.data(), payload.size(), nullptr, 0);
    SecureWipe(payload);
  });
}

void RustHost::CbAtomicReplace(
    void* user_data, uint64_t op_id, const char* reference, const uint8_t* bytes, size_t len) {
  auto* self = static_cast<RustHost*>(user_data);
  if (self == nullptr) return;
  auto ref = CopyCStr(reference);
  auto buf = std::make_shared<std::vector<uint8_t>>(CopyBytes(bytes, len));
  self->RunAsync([self, op_id, ref = std::move(ref), buf]() {
    auto res = AtomicReplaceFile(ref, *buf);
    SecureWipe(*buf);
    if (!res.ok()) {
      self->CompleteError(op_id, *res.error);
      return;
    }
    self->CompleteUtf8(op_id, KEEVA_OP_OK, EncodeIdentityJson(*res.value));
  });
}

void RustHost::CbWriteNewFile(
    void* user_data, uint64_t op_id, const char* grant, const uint8_t* bytes, size_t len) {
  auto* self = static_cast<RustHost*>(user_data);
  if (self == nullptr) return;
  auto g = CopyCStr(grant);
  auto buf = std::make_shared<std::vector<uint8_t>>(CopyBytes(bytes, len));
  auto grants = self->services_.grants;
  self->RunAsync([self, op_id, grants, g = std::move(g), buf]() {
    if (!grants) {
      SecureWipe(*buf);
      self->CompleteEmpty(op_id, KEEVA_OP_ERR_NOT_FOUND);
      return;
    }
    auto res = WriteExclusiveNewFile(*grants, g, *buf);
    SecureWipe(*buf);
    if (!res.ok()) {
      self->CompleteError(op_id, *res.error);
      return;
    }
    self->CompleteUtf8(op_id, KEEVA_OP_OK, EncodeCreatedFileJson(*res.value));
  });
}

void RustHost::CbKeychainPut(
    void* user_data,
    uint64_t op_id,
    const char* account,
    const uint8_t* bytes,
    size_t len,
    uint32_t policy,
    const char*) {
  auto* self = static_cast<RustHost*>(user_data);
  if (self == nullptr) return;
  auto acc = CopyCStr(account);
  auto buf = std::make_shared<std::vector<uint8_t>>(CopyBytes(bytes, len));
  auto policy_str = std::string(MapKeychainPolicy(policy));
  auto store = self->services_.secure_store;
  self->RunAsync([self, op_id, store, acc = std::move(acc), buf, policy_str = std::move(policy_str)]() {
    if (!store) {
      SecureWipe(*buf);
      self->CompleteEmpty(op_id, KEEVA_OP_ERR_UNAVAILABLE);
      return;
    }
    auto res = store->Put(acc, *buf, policy_str);
    SecureWipe(*buf);
    if (!res.ok()) {
      self->CompleteError(op_id, *res.error);
      return;
    }
    self->CompleteEmpty(op_id, KEEVA_OP_OK);
  });
}

void RustHost::CbKeychainGet(
    void* user_data, uint64_t op_id, const char* account, bool, const char*) {
  auto* self = static_cast<RustHost*>(user_data);
  if (self == nullptr) return;
  auto acc = CopyCStr(account);
  auto store = self->services_.secure_store;
  self->RunAsync([self, op_id, store, acc = std::move(acc)]() {
    if (!store) {
      self->CompleteEmpty(op_id, KEEVA_OP_ERR_UNAVAILABLE);
      return;
    }
    auto res = store->Get(acc);
    if (!res.ok()) {
      self->CompleteError(op_id, *res.error);
      return;
    }
    self->CompleteOp(op_id, KEEVA_OP_OK, res.value->data(), res.value->size(), nullptr, 0);
    SecureWipe(*res.value);
  });
}

void RustHost::CbKeychainDelete(void* user_data, uint64_t op_id, const char* account) {
  auto* self = static_cast<RustHost*>(user_data);
  if (self == nullptr) return;
  auto acc = CopyCStr(account);
  auto store = self->services_.secure_store;
  self->RunAsync([self, op_id, store, acc = std::move(acc)]() {
    if (!store) {
      self->CompleteEmpty(op_id, KEEVA_OP_ERR_UNAVAILABLE);
      return;
    }
    auto res = store->Delete(acc);
    if (!res.ok()) {
      self->CompleteError(op_id, *res.error);
      return;
    }
    self->CompleteEmpty(op_id, KEEVA_OP_OK);
  });
}

void RustHost::CbKeychainList(void* user_data, uint64_t op_id) {
  auto* self = static_cast<RustHost*>(user_data);
  if (self == nullptr) return;
  auto store = self->services_.secure_store;
  self->RunAsync([self, op_id, store]() {
    if (!store) {
      self->CompleteEmpty(op_id, KEEVA_OP_ERR_UNAVAILABLE);
      return;
    }
    auto res = store->List();
    if (!res.ok()) {
      self->CompleteError(op_id, *res.error);
      return;
    }
    self->CompleteUtf8(op_id, KEEVA_OP_OK, EncodeJsonStringArray(*res.value));
  });
}

void RustHost::CbBiometricCapability(void* user_data, uint64_t op_id) {
  auto* self = static_cast<RustHost*>(user_data);
  if (self == nullptr) return;
  const std::string cap =
      self->services_.secure_store ? self->services_.secure_store->BiometricCapability() : "unavailable";
  if (cap.empty() || cap == "unavailable") {
    self->CompleteEmpty(op_id, KEEVA_OP_OK);
  } else {
    self->CompleteUtf8(op_id, KEEVA_OP_OK, cap);
  }
}

void RustHost::CbClipboardWrite(
    void* user_data, uint64_t op_id, const char* text, bool concealed) {
  auto* self = static_cast<RustHost*>(user_data);
  if (self == nullptr) return;
  auto owned = std::make_shared<std::string>(CopyCStr(text));
  self->PostToMain([self, op_id, owned, concealed]() {
    if (!self->services_.clipboard) {
      SecureWipe(*owned);
      self->CompleteEmpty(op_id, KEEVA_OP_ERR_UNAVAILABLE);
      return;
    }
    std::string moved = std::move(*owned);
    auto res = self->services_.clipboard->WriteText(std::move(moved), concealed);
    SecureWipe(*owned);
    if (!res.ok()) {
      self->CompleteError(op_id, *res.error);
      return;
    }
    self->CompleteUtf8(op_id, KEEVA_OP_OK, *res.value);
  });
}

void RustHost::CbClipboardClearIfToken(
    void* user_data, uint64_t op_id, const char* clipboard_token) {
  auto* self = static_cast<RustHost*>(user_data);
  if (self == nullptr) return;
  auto token = CopyCStr(clipboard_token);
  self->PostToMain([self, op_id, token = std::move(token)]() {
    if (!self->services_.clipboard) {
      self->CompleteUtf8(op_id, KEEVA_OP_OK, "failed");
      return;
    }
    const auto status = self->services_.clipboard->ClearIfToken(token);
    const char* wire = ClipboardClearStatusWire(status);
    self->CompleteOp(
        op_id, KEEVA_OP_OK, reinterpret_cast<const uint8_t*>(wire), std::strlen(wire), nullptr, 0);
  });
}

void RustHost::CbClipboardReadImage(
    void* user_data, uint64_t op_id, uint32_t max_edge_px, uint64_t max_bytes) {
  auto* self = static_cast<RustHost*>(user_data);
  if (self == nullptr) return;
  const int64_t max_b = max_bytes > static_cast<uint64_t>(std::numeric_limits<int64_t>::max())
                            ? std::numeric_limits<int64_t>::max()
                            : static_cast<int64_t>(max_bytes);
  self->PostToMain([self, op_id, max_edge_px, max_b]() {
    if (!self->services_.clipboard) {
      self->CompleteEmpty(op_id, KEEVA_OP_ERR_UNAVAILABLE);
      return;
    }
    auto res = self->services_.clipboard->ReadImagePng(static_cast<int64_t>(max_edge_px), max_b);
    if (!res.ok()) {
      self->CompleteError(op_id, *res.error);
      return;
    }
    self->CompleteOp(op_id, KEEVA_OP_OK, res.value->data(), res.value->size(), nullptr, 0);
    SecureWipe(*res.value);
  });
}

void RustHost::CbCaptureScreenImage(
    void* user_data,
    uint64_t op_id,
    bool,
    uint32_t,
    bool exclude_self,
    uint32_t max_edge_px,
    uint64_t max_bytes) {
  auto* self = static_cast<RustHost*>(user_data);
  if (self == nullptr) return;
  const int64_t max_b = max_bytes > static_cast<uint64_t>(std::numeric_limits<int64_t>::max())
                            ? std::numeric_limits<int64_t>::max()
                            : static_cast<int64_t>(max_bytes);
  self->RunAsync([self, op_id, exclude_self, max_edge_px, max_b]() {
    auto hide = [self]() {
      self->PostToMainAndWait([self]() {
        if (self->services_.window_host != nullptr) {
          self->services_.window_host->HideAllWindowsForCapture();
        }
      });
    };
    auto restore = [self]() {
      self->PostToMain([self]() {
        if (self->services_.window_host != nullptr) {
          self->services_.window_host->RestoreWindowsAfterCapture();
        }
      });
    };
    auto res = CaptureScreenImagePortal(
        exclude_self, static_cast<int64_t>(max_edge_px), max_b, hide, restore);
    if (!res.ok()) {
      self->CompleteError(op_id, *res.error);
      return;
    }
    self->CompleteOp(op_id, KEEVA_OP_OK, res.value->data(), res.value->size(), nullptr, 0);
    SecureWipe(*res.value);
  });
}

void RustHost::CbPickPhotoImage(void* user_data, uint64_t op_id, uint32_t, uint64_t) {
  auto* self = static_cast<RustHost*>(user_data);
  if (self == nullptr) return;
  self->CompleteEmpty(op_id, KEEVA_OP_ERR_UNSUPPORTED);
}

void RustHost::CbCaptureCameraImage(void* user_data, uint64_t op_id, uint32_t, uint64_t) {
  auto* self = static_cast<RustHost*>(user_data);
  if (self == nullptr) return;
  self->CompleteEmpty(op_id, KEEVA_OP_ERR_UNSUPPORTED);
}

void RustHost::CbOpenUrl(void* user_data, uint64_t op_id, const char* url) {
  auto* self = static_cast<RustHost*>(user_data);
  if (self == nullptr) return;
  auto owned = std::make_shared<std::string>(CopyCStr(url));
  self->RunAsync([self, op_id, owned]() {
    const uint8_t ok = OpenHttpOrHttpsUrl(*owned) ? 1 : 0;
    SecureWipe(*owned);
    self->CompleteOp(op_id, KEEVA_OP_OK, &ok, 1, nullptr, 0);
  });
}

void RustHost::CbOpenWebAuth(
    void* user_data, uint64_t op_id, const char* auth_url, const char* callback_scheme) {
  auto* self = static_cast<RustHost*>(user_data);
  if (self == nullptr) return;
  auto url = std::make_shared<std::string>(CopyCStr(auth_url));
  auto scheme = CopyCStr(callback_scheme);
  self->PostToMain([self, op_id, url, scheme = std::move(scheme)]() {
    if (self->services_.web_auth == nullptr) {
      SecureWipe(*url);
      self->CompleteEmpty(op_id, KEEVA_OP_ERR_FAILED);
      return;
    }
    std::string auth = std::move(*url);
    SecureWipe(*url);
    self->services_.web_auth->Start(
        auth, scheme, [self, op_id](WebAuthOutcome outcome) {
          if (outcome.ok) {
            self->CompleteUtf8(op_id, KEEVA_OP_OK, outcome.callback_uri);
            SecureWipe(outcome.callback_uri);
          } else {
            const uint32_t err =
                outcome.error_code == "cancelled" ? KEEVA_OP_ERR_CANCELLED : KEEVA_OP_ERR_FAILED;
            self->CompleteEmpty(op_id, err);
          }
        });
    SecureWipe(auth);
  });
}

void RustHost::CbReleaseReference(void*, const char*) {}

void RustHost::CbDiscardHandle(void* user_data, const char* handle) {
  auto* self = static_cast<RustHost*>(user_data);
  if (self == nullptr || !self->services_.drops || handle == nullptr) return;
  self->services_.drops->DiscardDrop(handle);
}

void RustHost::CbDiscardSaveGrant(void* user_data, const char* grant) {
  auto* self = static_cast<RustHost*>(user_data);
  if (self == nullptr || !self->services_.grants || grant == nullptr) return;
  self->services_.grants->DiscardGrant(grant);
}

void RustHost::CbRevealInFileManager(void* user_data, const char* reference) {
  auto* self = static_cast<RustHost*>(user_data);
  if (self == nullptr || reference == nullptr) return;
  auto ref = CopyCStr(reference);
  self->RunAsync([ref = std::move(ref)]() {
    (void)RevealReferenceInFileManager(ref);
  });
}

void RustHost::CbSetStatusItem(void* user_data, const char* status_item_json) {
  auto* self = static_cast<RustHost*>(user_data);
  if (self == nullptr) return;
  const bool is_null = (status_item_json == nullptr);
  auto json = is_null ? std::string() : std::string(status_item_json);
  self->PostToMain([self, is_null, json = std::move(json)]() {
    if (self->services_.tray == nullptr) {
      return;
    }
    if (is_null) {
      self->services_.tray->SetPresentation(std::nullopt);
      return;
    }
    std::optional<TrayItemPresentation> parsed;
    if (ParseStatusItemJson(json, &parsed)) {
      self->services_.tray->SetPresentation(std::move(parsed));
    }
  });
}

void RustHost::CbActivateWindow(void* user_data) {
  auto* self = static_cast<RustHost*>(user_data);
  if (self == nullptr) return;
  self->PostToMain([self]() {
    if (self->services_.window_host != nullptr) {
      self->services_.window_host->ActivateMainWindow();
    }
  });
}

void RustHost::CbHideWindow(void* user_data) {
  auto* self = static_cast<RustHost*>(user_data);
  if (self == nullptr) return;
  self->PostToMain([self]() {
    if (self->services_.window_host != nullptr) {
      self->services_.window_host->HideMainWindow();
    }
  });
}

void RustHost::CbOpenSettingsWindow(void* user_data, const char* argument) {
  auto* self = static_cast<RustHost*>(user_data);
  if (self == nullptr) return;
  std::optional<std::string> arg =
      argument != nullptr ? std::optional<std::string>(argument) : std::nullopt;
  self->PostToMain([self, arg = std::move(arg)]() mutable {
    if (self->services_.window_manager != nullptr) {
      self->services_.window_manager->OpenSettingsWindow(std::move(arg));
    }
  });
}

void RustHost::CbCloseSecondaryWindows(void* user_data) {
  auto* self = static_cast<RustHost*>(user_data);
  if (self == nullptr) return;
  self->PostToMain([self]() {
    if (self->services_.window_manager != nullptr) {
      self->services_.window_manager->CloseAllSecondaryWindows();
    }
  });
}

void RustHost::CbRequestApplicationTermination(void* user_data) {
  auto* self = static_cast<RustHost*>(user_data);
  if (self == nullptr) return;
  self->PostToMain([self]() {
    if (self->services_.window_manager != nullptr) {
      self->services_.window_manager->BeginMainCloseCoordination(KEEVA_CLOSE_KIND_TERMINATION);
    }
  });
}

void RustHost::CbPromptWindowClose(
    void* user_data, const char* request_id, const char* window_id, uint32_t scope) {
  auto* self = static_cast<RustHost*>(user_data);
  if (self == nullptr) return;
  auto req_id = CopyCStr(request_id);
  auto win_id = CopyCStr(window_id);
  self->PostToMain([self, req_id = std::move(req_id), win_id = std::move(win_id), scope]() {
    if (self->services_.window_manager == nullptr) {
      self->ReportWindowCloseResult(req_id, true);
      return;
    }
    self->services_.window_manager->PromptWindowClose(req_id, win_id, scope);
  });
}

void RustHost::CbHideSecondaryWindow(void* user_data, const char* window_id) {
  auto* self = static_cast<RustHost*>(user_data);
  if (self == nullptr) return;
  auto win_id = CopyCStr(window_id);
  self->PostToMain([self, win_id = std::move(win_id)]() {
    if (self->services_.window_manager != nullptr) {
      self->services_.window_manager->HideSecondaryWindow(win_id);
    }
  });
}

void RustHost::CbRestoreSecondaryWindows(void* user_data, const char* window_ids_json) {
  auto* self = static_cast<RustHost*>(user_data);
  if (self == nullptr) return;
  auto ids = ParseJsonStringArray(CopyCStr(window_ids_json));
  self->PostToMain([self, ids = std::move(ids)]() {
    if (self->services_.window_manager != nullptr) {
      self->services_.window_manager->RestoreSecondaryWindows(ids);
    }
  });
}

void RustHost::CbCompleteTermination(void* user_data, const char* close_window_ids_json) {
  auto* self = static_cast<RustHost*>(user_data);
  if (self == nullptr) return;
  auto ids = ParseJsonStringArray(CopyCStr(close_window_ids_json));
  self->PostToMain([self, ids = std::move(ids)]() {
    if (self->services_.window_manager != nullptr) {
      self->services_.window_manager->CompleteTermination(ids);
    } else if (self->services_.window_host != nullptr) {
      self->services_.window_host->CompleteApprovedClose();
    }
  });
}

}  // namespace keeva::linux_host
