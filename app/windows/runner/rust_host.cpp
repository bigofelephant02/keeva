#include "rust_host.h"

#include <wtsapi32.h>

#include <cstdio>
#include <cstring>
#include <limits>
#include <thread>
#include <utility>

#include "clipboard_store.h"
#include "flutter_window.h"
#include "flutter_window.h"
#include "platform_channel.h"
#include "screen_capture.h"
#include "single_instance.h"
#include "utils.h"

namespace keeva::win {

namespace {

std::wstring ExecutableSiblingDllPath(const wchar_t* dll_name) {
  std::wstring buffer(MAX_PATH, L'\0');
  for (;;) {
    const DWORD len =
        ::GetModuleFileNameW(nullptr, buffer.data(), static_cast<DWORD>(buffer.size()));
    if (len == 0) {
      return dll_name;
    }
    if (len < buffer.size()) {
      buffer.resize(len);
      break;
    }
    if (buffer.size() >= 32768) {
      return dll_name;
    }
    buffer.resize(buffer.size() * 2, L'\0');
  }
  const size_t slash = buffer.find_last_of(L"\\/");
  if (slash == std::wstring::npos) {
    return dll_name;
  }
  return buffer.substr(0, slash + 1) + dll_name;
}

template <typename Fn>
bool LoadSymbol(HMODULE module, const char* name, Fn* out) {
  FARPROC proc = ::GetProcAddress(module, name);
  if (proc == nullptr) {
    return false;
  }
  *out = reinterpret_cast<Fn>(proc);
  return true;
}

std::string SafeCString(const char* ptr) {
  return ptr != nullptr ? std::string(ptr) : std::string();
}

std::vector<uint8_t> CopyBytes(const uint8_t* data, size_t len) {
  if (data == nullptr || len == 0) {
    return {};
  }
  return std::vector<uint8_t>(data, data + len);
}

void AppendJsonUtf8String(std::string& out, std::string_view value) {
  out.push_back('"');
  out.append(JsonEscape(value));
  out.push_back('"');
}

void AppendUtf8FromCodePoint(std::string& out, uint32_t cp) {
  if (cp <= 0x7F) {
    out.push_back(static_cast<char>(cp));
  } else if (cp <= 0x7FF) {
    out.push_back(static_cast<char>(0xC0 | ((cp >> 6) & 0x1F)));
    out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
  } else if (cp <= 0xFFFF) {
    out.push_back(static_cast<char>(0xE0 | ((cp >> 12) & 0x0F)));
    out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
    out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
  } else if (cp <= 0x10FFFF) {
    out.push_back(static_cast<char>(0xF0 | ((cp >> 18) & 0x07)));
    out.push_back(static_cast<char>(0x80 | ((cp >> 12) & 0x3F)));
    out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
    out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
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

  char Peek() {
    SkipWs();
    return pos_ < input_.size() ? input_[pos_] : '\0';
  }

  bool Consume(char expected) {
    SkipWs();
    if (pos_ < input_.size() && input_[pos_] == expected) {
      ++pos_;
      return true;
    }
    return false;
  }

  bool ConsumeLiteral(std::string_view literal) {
    SkipWs();
    if (input_.substr(pos_, literal.size()) == literal) {
      pos_ += literal.size();
      return true;
    }
    return false;
  }

  std::optional<std::string> ParseString() {
    SkipWs();
    if (pos_ >= input_.size() || input_[pos_] != '"') {
      return std::nullopt;
    }
    ++pos_;
    std::string out;
    while (pos_ < input_.size()) {
      const char ch = input_[pos_++];
      if (ch == '"') {
        return out;
      }
      if (ch == '\\') {
        if (pos_ >= input_.size()) {
          return std::nullopt;
        }
        const char esc = input_[pos_++];
        switch (esc) {
          case '"':
            out.push_back('"');
            break;
          case '\\':
            out.push_back('\\');
            break;
          case '/':
            out.push_back('/');
            break;
          case 'b':
            out.push_back('\b');
            break;
          case 'f':
            out.push_back('\f');
            break;
          case 'n':
            out.push_back('\n');
            break;
          case 'r':
            out.push_back('\r');
            break;
          case 't':
            out.push_back('\t');
            break;
          case 'u': {
            uint32_t code = 0;
            if (!ParseHex4(&code)) {
              return std::nullopt;
            }
            if (code >= 0xD800 && code <= 0xDBFF) {
              if (pos_ + 2 > input_.size() || input_[pos_] != '\\' || input_[pos_ + 1] != 'u') {
                return std::nullopt;
              }
              pos_ += 2;
              uint32_t low = 0;
              if (!ParseHex4(&low) || low < 0xDC00 || low > 0xDFFF) {
                return std::nullopt;
              }
              code = 0x10000 + (((code - 0xD800) << 10) | (low - 0xDC00));
            } else if (code >= 0xDC00 && code <= 0xDFFF) {
              return std::nullopt;
            }
            AppendUtf8FromCodePoint(out, code);
            break;
          }
          default:
            return std::nullopt;
        }
      } else if (static_cast<unsigned char>(ch) < 0x20) {
        return std::nullopt;
      } else {
        out.push_back(ch);
      }
    }
    return std::nullopt;
  }

  std::optional<bool> ParseBool() {
    if (ConsumeLiteral("true")) {
      return true;
    }
    if (ConsumeLiteral("false")) {
      return false;
    }
    return std::nullopt;
  }

  bool SkipValue() {
    SkipWs();
    if (pos_ >= input_.size()) {
      return false;
    }
    const char ch = input_[pos_];
    if (ch == '"') {
      return ParseString().has_value();
    }
    if (ch == 't') {
      return ConsumeLiteral("true");
    }
    if (ch == 'f') {
      return ConsumeLiteral("false");
    }
    if (ch == 'n') {
      return ConsumeLiteral("null");
    }
    if (ch == '[') {
      ++pos_;
      if (Consume(']')) {
        return true;
      }
      for (;;) {
        if (!SkipValue()) {
          return false;
        }
        if (Consume(']')) {
          return true;
        }
        if (!Consume(',')) {
          return false;
        }
      }
    }
    if (ch == '{') {
      ++pos_;
      if (Consume('}')) {
        return true;
      }
      for (;;) {
        if (!ParseString().has_value() || !Consume(':') || !SkipValue()) {
          return false;
        }
        if (Consume('}')) {
          return true;
        }
        if (!Consume(',')) {
          return false;
        }
      }
    }
    if (ch == '-' || (ch >= '0' && ch <= '9')) {
      ++pos_;
      while (pos_ < input_.size()) {
        const char c = input_[pos_];
        if ((c >= '0' && c <= '9') || c == '.' || c == 'e' || c == 'E' || c == '+' || c == '-') {
          ++pos_;
        } else {
          break;
        }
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
    uint32_t val = 0;
    for (int i = 0; i < 4; ++i) {
      const char c = input_[pos_++];
      val <<= 4;
      if (c >= '0' && c <= '9') {
        val |= static_cast<uint32_t>(c - '0');
      } else if (c >= 'a' && c <= 'f') {
        val |= static_cast<uint32_t>(10 + (c - 'a'));
      } else if (c >= 'A' && c <= 'F') {
        val |= static_cast<uint32_t>(10 + (c - 'A'));
      } else {
        return false;
      }
    }
    *out = val;
    return true;
  }

  std::string_view input_;
  size_t pos_ = 0;
};

std::optional<TrayAction> ParseStatusActionObject(JsonReader& reader) {
  if (!reader.Consume('{')) {
    return std::nullopt;
  }
  TrayAction action;
  bool has_id = false;
  bool has_title = false;
  bool has_enabled = false;
  bool has_reference = false;
  if (reader.Consume('}')) {
    return std::nullopt;
  }
  for (;;) {
    auto key = reader.ParseString();
    if (!key.has_value() || !reader.Consume(':')) {
      return std::nullopt;
    }
    if (*key == "id") {
      auto val = reader.ParseString();
      if (!val.has_value()) {
        return std::nullopt;
      }
      action.id = std::move(*val);
      has_id = true;
    } else if (*key == "title") {
      auto val = reader.ParseString();
      if (!val.has_value()) {
        return std::nullopt;
      }
      action.title = std::move(*val);
      has_title = true;
    } else if (*key == "enabled") {
      auto val = reader.ParseBool();
      if (!val.has_value()) {
        return std::nullopt;
      }
      action.enabled = *val;
      has_enabled = true;
    } else if (*key == "reference") {
      auto val = reader.ParseString();
      if (!val.has_value()) {
        return std::nullopt;
      }
      action.reference = std::move(*val);
      has_reference = true;
    } else if (*key == "separatorBefore") {
      if (reader.ConsumeLiteral("null")) {
        action.separator_before = false;
      } else {
        auto val = reader.ParseBool();
        if (!val.has_value()) {
          return std::nullopt;
        }
        action.separator_before = *val;
      }
    } else if (!reader.SkipValue()) {
      return std::nullopt;
    }
    if (reader.Consume('}')) {
      break;
    }
    if (!reader.Consume(',')) {
      return std::nullopt;
    }
  }
  if (!has_id || !has_title || !has_enabled || !has_reference) {
    return std::nullopt;
  }
  if (action.enabled && action.reference.empty()) {
    return std::nullopt;
  }
  return action;
}

std::string MapPolicyCode(uint32_t policy) {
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

uint32_t MapCloseScopeCode(uint32_t scope_code, std::string* out_scope) {
  switch (scope_code) {
    case KEEVA_CLOSE_SCOPE_WINDOW:
      *out_scope = "window";
      return 1;
    case KEEVA_CLOSE_SCOPE_PROCESS:
      *out_scope = "process";
      return 1;
    case KEEVA_CLOSE_SCOPE_SECONDARY_WINDOW:
      *out_scope = "secondaryWindow";
      return 1;
    default:
      return 0;
  }
}

}  // namespace

uint32_t MapErrorCodeToOpStatus(std::string_view code) {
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
  if (code == "failed") return KEEVA_OP_ERR_FAILED;
  if (code == "empty") return KEEVA_OP_ERR_EMPTY;
  return KEEVA_OP_ERR_UNEXPECTED;
}

std::string JsonEscape(std::string_view text) {
  std::string out;
  out.reserve(text.size() + 8);
  for (const unsigned char ch : text) {
    switch (ch) {
      case '"':
        out.append("\\\"");
        break;
      case '\\':
        out.append("\\\\");
        break;
      case '\b':
        out.append("\\b");
        break;
      case '\f':
        out.append("\\f");
        break;
      case '\n':
        out.append("\\n");
        break;
      case '\r':
        out.append("\\r");
        break;
      case '\t':
        out.append("\\t");
        break;
      default:
        if (ch < 0x20) {
          char buf[7]{};
          std::snprintf(buf, sizeof(buf), "\\u%04x", static_cast<unsigned int>(ch));
          out.append(buf);
        } else {
          out.push_back(static_cast<char>(ch));
        }
        break;
    }
  }
  return out;
}

std::string JsonEncodeStringArray(const std::vector<std::string>& items) {
  std::string out;
  out.push_back('[');
  for (size_t i = 0; i < items.size(); ++i) {
    if (i > 0) {
      out.push_back(',');
    }
    AppendJsonUtf8String(out, items[i]);
  }
  out.push_back(']');
  return out;
}

std::optional<std::vector<std::string>> JsonParseStringArray(std::string_view json) {
  JsonReader reader(json);
  if (!reader.Consume('[')) {
    return std::nullopt;
  }
  std::vector<std::string> items;
  if (reader.Consume(']')) {
    return reader.AtEnd() ? std::optional<std::vector<std::string>>(std::move(items))
                          : std::nullopt;
  }
  for (;;) {
    auto item = reader.ParseString();
    if (!item.has_value()) {
      return std::nullopt;
    }
    items.push_back(std::move(*item));
    if (reader.Consume(']')) {
      break;
    }
    if (!reader.Consume(',')) {
      return std::nullopt;
    }
  }
  if (!reader.AtEnd()) {
    return std::nullopt;
  }
  return items;
}

std::optional<TrayItemPresentation> JsonParseStatusItem(std::string_view json) {
  JsonReader reader(json);
  if (reader.ConsumeLiteral("null")) {
    return std::nullopt;
  }
  if (!reader.Consume('{')) {
    return std::nullopt;
  }
  TrayItemPresentation presentation;
  bool has_header = false;
  bool has_actions = false;
  if (reader.Consume('}')) {
    return std::nullopt;
  }
  for (;;) {
    auto key = reader.ParseString();
    if (!key.has_value() || !reader.Consume(':')) {
      return std::nullopt;
    }
    if (*key == "header") {
      auto val = reader.ParseString();
      if (!val.has_value()) {
        return std::nullopt;
      }
      presentation.header = std::move(*val);
      has_header = true;
    } else if (*key == "primaryReference") {
      if (reader.ConsumeLiteral("null")) {
        presentation.primary_reference.clear();
      } else {
        auto val = reader.ParseString();
        if (!val.has_value()) {
          return std::nullopt;
        }
        presentation.primary_reference = std::move(*val);
      }
    } else if (*key == "actions") {
      if (!reader.Consume('[')) {
        return std::nullopt;
      }
      if (!reader.Consume(']')) {
        for (;;) {
          auto action = ParseStatusActionObject(reader);
          if (!action.has_value()) {
            return std::nullopt;
          }
          presentation.actions.push_back(std::move(*action));
          if (reader.Consume(']')) {
            break;
          }
          if (!reader.Consume(',')) {
            return std::nullopt;
          }
        }
      }
      has_actions = true;
    } else if (!reader.SkipValue()) {
      return std::nullopt;
    }
    if (reader.Consume('}')) {
      break;
    }
    if (!reader.Consume(',')) {
      return std::nullopt;
    }
  }
  if (!reader.AtEnd() || !has_header || !has_actions || !presentation.IsValid()) {
    return std::nullopt;
  }
  return presentation;
}

std::string EncodeFileIdentityJson(const FileIdentity& identity) {
  std::string out = "{\"scope\":";
  AppendJsonUtf8String(out, identity.scope);
  out.append(",\"value\":");
  AppendJsonUtf8String(out, identity.value);
  out.push_back('}');
  return out;
}

std::string EncodeFileSelectionJson(const FileReferenceInfo& info) {
  std::string out = "{\"reference\":";
  AppendJsonUtf8String(out, info.reference);
  out.append(",\"display_name\":");
  AppendJsonUtf8String(out, info.display_name);
  out.append(",\"directory\":");
  AppendJsonUtf8String(out, info.directory);
  if (info.writable.has_value()) {
    out.append(",\"writable\":");
    out.append(*info.writable ? "true" : "false");
  }
  out.push_back('}');
  return out;
}

std::string EncodeSaveGrantJson(const SaveGrantInfo& info) {
  std::string out = "{\"token\":";
  AppendJsonUtf8String(out, info.token);
  out.append(",\"display_name\":");
  AppendJsonUtf8String(out, info.display_name);
  out.append(",\"directory\":");
  AppendJsonUtf8String(out, info.directory);
  if (info.destination_identity.has_value()) {
    out.append(",\"destination_identity\":");
    out.append(EncodeFileIdentityJson(*info.destination_identity));
  }
  out.push_back('}');
  return out;
}

std::string EncodeCreatedFileJson(const CreatedFileInfo& info) {
  std::string out = "{\"reference\":";
  AppendJsonUtf8String(out, info.reference.reference);
  out.append(",\"display_name\":");
  AppendJsonUtf8String(out, info.reference.display_name);
  out.append(",\"directory\":");
  AppendJsonUtf8String(out, info.reference.directory);
  if (info.identity.has_value()) {
    out.append(",\"identity\":");
    out.append(EncodeFileIdentityJson(*info.identity));
  }
  out.push_back('}');
  return out;
}

std::vector<uint8_t> EncodeReadFilePayload(const FileReadInfo& info) {
  std::string meta = "{";
  bool first = true;
  if (info.identity.has_value()) {
    meta.append("\"identity\":");
    meta.append(EncodeFileIdentityJson(*info.identity));
    first = false;
  }
  if (info.writable.has_value()) {
    if (!first) {
      meta.push_back(',');
    }
    meta.append("\"writable\":");
    meta.append(*info.writable ? "true" : "false");
  }
  meta.push_back('}');

  const uint32_t meta_len = static_cast<uint32_t>(meta.size());
  std::vector<uint8_t> payload;
  payload.reserve(4 + meta.size() + info.bytes.size());
  payload.push_back(static_cast<uint8_t>(meta_len & 0xFF));
  payload.push_back(static_cast<uint8_t>((meta_len >> 8) & 0xFF));
  payload.push_back(static_cast<uint8_t>((meta_len >> 16) & 0xFF));
  payload.push_back(static_cast<uint8_t>((meta_len >> 24) & 0xFF));
  payload.insert(payload.end(), meta.begin(), meta.end());
  payload.insert(payload.end(), info.bytes.begin(), info.bytes.end());
  return payload;
}

std::string DetectOsLocale() {
  wchar_t locale_w[LOCALE_NAME_MAX_LENGTH]{};
  if (::GetUserDefaultLocaleName(locale_w, LOCALE_NAME_MAX_LENGTH) > 0) {
    if (auto utf8 = Utf8FromUtf16(locale_w); utf8.has_value() && !utf8->empty()) {
      return *utf8;
    }
  }
  return "en-US";
}

RustHost::~RustHost() {
  Unload();
}

bool RustHost::Load() {
  if (loaded_) {
    return true;
  }
  const std::wstring dll_path = ExecutableSiblingDllPath(L"keeva_facade.dll");
  module_ = ::LoadLibraryW(dll_path.c_str());
  if (module_ == nullptr) {
    module_ = ::LoadLibraryW(L"keeva_facade.dll");
  }
  if (module_ == nullptr) {
    return false;
  }

  const bool ok =
      LoadSymbol(module_, "keeva_host_init", &init_fn_) &&
      LoadSymbol(module_, "keeva_host_shutdown", &shutdown_fn_) &&
      LoadSymbol(module_, "keeva_host_set_locale", &set_locale_fn_) &&
      LoadSymbol(module_, "keeva_host_report_system_event", &report_system_event_fn_) &&
      LoadSymbol(module_, "keeva_host_execute_status_action", &execute_status_action_fn_) &&
      LoadSymbol(module_, "keeva_host_file_dropped", &file_dropped_fn_) &&
      LoadSymbol(module_, "keeva_host_set_ui_attached", &set_ui_attached_fn_) &&
      LoadSymbol(module_, "keeva_host_begin_close_coordination",
                 &begin_close_coordination_fn_) &&
      LoadSymbol(module_, "keeva_host_report_window_close_result",
                 &report_window_close_result_fn_) &&
      LoadSymbol(module_, "keeva_host_wake_now", &wake_now_fn_) &&
      LoadSymbol(module_, "keeva_host_complete_op", &complete_op_fn_);

  if (!ok) {
    Unload();
    return false;
  }
  loaded_ = true;
  return true;
}

void RustHost::Unload() {
  loaded_ = false;
  init_fn_ = nullptr;
  shutdown_fn_ = nullptr;
  set_locale_fn_ = nullptr;
  report_system_event_fn_ = nullptr;
  execute_status_action_fn_ = nullptr;
  file_dropped_fn_ = nullptr;
  set_ui_attached_fn_ = nullptr;
  begin_close_coordination_fn_ = nullptr;
  report_window_close_result_fn_ = nullptr;
  wake_now_fn_ = nullptr;
  complete_op_fn_ = nullptr;
  if (module_ != nullptr) {
    ::FreeLibrary(module_);
    module_ = nullptr;
  }
}

bool RustHost::Init(const KeevaPlatformVTable& vtable, const std::string& support_dir,
                    const std::string& locale) {
  return init_fn_ != nullptr && init_fn_(&vtable, support_dir.c_str(), locale.c_str());
}

void RustHost::Shutdown() {
  if (shutdown_fn_ != nullptr) {
    shutdown_fn_();
  }
}

void RustHost::SetLocale(const std::string& locale) {
  if (set_locale_fn_ != nullptr) {
    set_locale_fn_(locale.c_str());
  }
}

void RustHost::ReportSystemEvent(uint32_t event_code) {
  if (report_system_event_fn_ != nullptr) {
    report_system_event_fn_(event_code);
  }
}

void RustHost::ExecuteStatusAction(const std::string& reference) {
  if (execute_status_action_fn_ != nullptr) {
    execute_status_action_fn_(reference.c_str());
  }
}

void RustHost::FileDropped(const std::string& handle) {
  if (file_dropped_fn_ != nullptr) {
    file_dropped_fn_(handle.c_str());
  }
}

void RustHost::SetUiAttached(const std::string& window_id, bool attached) {
  if (set_ui_attached_fn_ != nullptr) {
    set_ui_attached_fn_(window_id.c_str(), attached);
  }
}

void RustHost::BeginCloseCoordination(uint32_t kind, const std::string& secondary_ids_json) {
  if (begin_close_coordination_fn_ != nullptr) {
    begin_close_coordination_fn_(kind, secondary_ids_json.c_str());
  }
}

void RustHost::ReportWindowCloseResult(const std::string& request_id, bool approved) {
  if (report_window_close_result_fn_ != nullptr) {
    report_window_close_result_fn_(request_id.c_str(), approved);
  }
}

void RustHost::WakeNow() {
  if (wake_now_fn_ != nullptr) {
    wake_now_fn_();
  }
}

void RustHost::CompleteOp(uint64_t op_id, uint32_t status, const uint8_t* payload,
                          size_t payload_len, const char* sys_domain, int32_t sys_code) {
  if (complete_op_fn_ != nullptr) {
    complete_op_fn_(op_id, status, payload, payload_len, sys_domain, sys_code);
  }
}

AppHost::AppHost(std::wstring data_dir)
    : data_dir_(std::move(data_dir)),
      drops_(std::make_shared<DroppedFileHandles>()),
      grants_(std::make_shared<SaveGrantStore>()),
      secure_store_(WindowsSecureStore::CreateDefault()) {}

AppHost::~AppHost() {
  Shutdown();
}

bool AppHost::CreateHostWindow() {
  WNDCLASSEXW wc{};
  wc.cbSize = sizeof(wc);
  wc.lpfnWndProc = &AppHost::HostWndProc;
  wc.hInstance = ::GetModuleHandleW(nullptr);
  wc.lpszClassName = kHostWindowClassName;
  if (::RegisterClassExW(&wc) == 0 && ::GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
    return false;
  }
  class_registered_ = true;

  // Top-level hidden window (NOT HWND_MESSAGE) so broadcasts like WM_POWERBROADCAST,
  // WM_WTSSESSION_CHANGE, WM_QUERYENDSESSION, TaskbarCreated, and FindWindowW work.
  host_hwnd_ = ::CreateWindowExW(
      0, kHostWindowClassName, L"Keeva Host", WS_OVERLAPPED,
      0, 0, 0, 0, nullptr, nullptr, ::GetModuleHandleW(nullptr), this);
  return host_hwnd_ != nullptr;
}

void AppHost::DestroyHostWindow() {
  if (host_hwnd_ != nullptr) {
    ::KillTimer(host_hwnd_, kWebAuthTimeoutTimerId);
    if (wts_registered_) {
      ::WTSUnRegisterSessionNotification(host_hwnd_);
      wts_registered_ = false;
    }
    ::DestroyWindow(host_hwnd_);
    host_hwnd_ = nullptr;
  }
  if (class_registered_) {
    ::UnregisterClassW(kHostWindowClassName, ::GetModuleHandleW(nullptr));
    class_registered_ = false;
  }
}

bool AppHost::Start() {
  if (!rust_.Load()) {
    return false;
  }
  if (!CreateHostWindow()) {
    rust_.Unload();
    return false;
  }
  wts_registered_ = ::WTSRegisterSessionNotification(host_hwnd_, NOTIFY_FOR_THIS_SESSION) != FALSE;

  tray_icon_.Attach(
      host_hwnd_,
      kWmTrayIcon,
      [this](const std::string& reference) { rust_.ExecuteStatusAction(reference); },
      [this]() { return IsUiBlockedForTray(); });

  const HWND hwnd = host_hwnd_;
  web_auth_.AttachTimers(
      [hwnd](UINT timeout_ms) { ::SetTimer(hwnd, kWebAuthTimeoutTimerId, timeout_ms, nullptr); },
      [hwnd]() { ::KillTimer(hwnd, kWebAuthTimeoutTimerId); });

  window_manager_.Initialize(data_dir_, host_hwnd_, this);

  auto support_res = ApplicationSupportDirectory();
  const std::string support_dir = support_res.ok() ? *support_res.value : std::string();
  const std::string locale = DetectOsLocale();
  const KeevaPlatformVTable vtable = BuildVTable();
  if (!rust_.Init(vtable, support_dir, locale)) {
    DestroyHostWindow();
    rust_.Unload();
    return false;
  }
  rust_initialized_ = true;
  return true;
}

void AppHost::Shutdown() {
  if (shutdown_done_) {
    return;
  }
  shutdown_done_ = true;
  pending_main_activate_ = false;
  web_auth_.CancelActive();
  if (secure_store_) {
    secure_store_->CancelPendingAuth();
  }
  tray_icon_.Remove();
  if (owned_main_window_) {
    owned_main_window_->CompleteApprovedClose();
    owned_main_window_.reset();
    main_window_ = nullptr;
    main_hwnd_.store(nullptr);
  }
  main_engine_state_ = MainEngineState::kHeadless;
  if (rust_initialized_) {
    rust_.Shutdown();
    rust_initialized_ = false;
  }
  {
    std::unique_lock<std::mutex> lock(work_mutex_);
    alive_ = false;
    while (!work_queue_.empty()) {
      work_queue_.pop();
    }
    workers_cv_.wait(lock, [this]() { return active_workers_ == 0; });
  }
  window_manager_.Shutdown();
  DestroyHostWindow();
  rust_.Unload();
}

void AppHost::SetMainWindow(FlutterWindow* main_window) {
  main_window_ = main_window;
  main_hwnd_.store(main_window != nullptr ? main_window->GetHandle() : nullptr);
  window_manager_.SetMainWindow(main_window);
}

void AppHost::OnMainWindowDestroyed(FlutterWindow* main_window) {
  if (main_window_ == main_window) {
    main_window_ = nullptr;
    main_hwnd_.store(nullptr);
  }
  window_manager_.OnMainWindowDestroyed(main_window);
}

void AppHost::OnDpiChanged() {
  tray_icon_.OnDpiChanged();
}

void AppHost::ReportSystemEvent(uint32_t event_code) {
  if (rust_initialized_) {
    rust_.ReportSystemEvent(event_code);
  }
}

void AppHost::SetUiAttached(const std::string& window_id, bool attached) {
  if (rust_initialized_) {
    rust_.SetUiAttached(window_id, attached);
  }
}

void AppHost::HandleFileDrop(std::wstring path, PlatformChannel* active_channel) {
  auto reg = drops_->RegisterDrop(std::move(path));
  if (!reg.ok()) {
    return;
  }
  const std::string handle = *reg.value;
  if (active_channel != nullptr && active_channel->EmitFileDrop(handle)) {
    return;
  }
  if (rust_initialized_) {
    rust_.FileDropped(handle);
  } else {
    drops_->DiscardDrop(handle);
  }
}

void AppHost::BeginCloseCoordination(uint32_t kind) {
  if (termination_draining_ || !rust_initialized_) {
    return;
  }
  const std::vector<std::string> secondary_ids =
      kind == KEEVA_CLOSE_KIND_TERMINATION ? window_manager_.OrderedSecondaryIds()
                                           : std::vector<std::string>{};
  rust_.BeginCloseCoordination(kind, JsonEncodeStringArray(secondary_ids));
}

void AppHost::HandleQueryEndSession() {
  ReportSystemEvent(KEEVA_SYS_EVENT_WILL_SLEEP);
  if (!termination_draining_) {
    BeginCloseCoordination(KEEVA_CLOSE_KIND_TERMINATION);
  }
}

void AppHost::ReportWindowCloseResult(const std::string& request_id, bool approved) {
  if (rust_initialized_) {
    rust_.ReportWindowCloseResult(request_id, approved);
  }
}

void AppHost::PostToHostThread(std::function<void()> task) {
  if (!task) {
    return;
  }
  HWND hwnd = nullptr;
  {
    std::lock_guard<std::mutex> lock(work_mutex_);
    if (!alive_ || host_hwnd_ == nullptr) {
      return;
    }
    hwnd = host_hwnd_;
    work_queue_.push(std::move(task));
  }
  ::PostMessageW(hwnd, kWmHostWork, 0, 0);
}

void AppHost::DrainHostWork() {
  std::queue<std::function<void()>> local;
  {
    std::lock_guard<std::mutex> lock(work_mutex_);
    std::swap(local, work_queue_);
  }
  while (!local.empty()) {
    auto task = std::move(local.front());
    local.pop();
    if (task) {
      task();
    }
  }
}

void AppHost::RunWorker(std::function<void()> task) {
  if (!task) {
    return;
  }
  {
    std::lock_guard<std::mutex> lock(work_mutex_);
    if (!alive_) {
      return;
    }
    ++active_workers_;
  }
  std::thread([this, task = std::move(task)]() mutable {
    task();
    {
      std::lock_guard<std::mutex> lock(work_mutex_);
      --active_workers_;
    }
    workers_cv_.notify_all();
  }).detach();
}

void AppHost::CompleteOpResult(uint64_t op_id, uint32_t status,
                               const std::vector<uint8_t>& payload,
                               const std::optional<SystemError>& system_error) {
  const char* dom = system_error.has_value() ? system_error->domain.c_str() : nullptr;
  const int32_t code = system_error.has_value() ? system_error->code : 0;
  rust_.CompleteOp(op_id, status, payload.empty() ? nullptr : payload.data(), payload.size(), dom,
                   code);
}

void AppHost::CompleteOpError(uint64_t op_id, const FileOpError& error) {
  const uint32_t status = MapErrorCodeToOpStatus(error.code);
  const char* dom = error.system.has_value() ? error.system->domain.c_str() : nullptr;
  const int32_t code = error.system.has_value() ? error.system->code : 0;
  rust_.CompleteOp(op_id, status, nullptr, 0, dom, code);
}

void AppHost::CompleteOpOkEmpty(uint64_t op_id) {
  rust_.CompleteOp(op_id, KEEVA_OP_OK, nullptr, 0, nullptr, 0);
}

void AppHost::CompleteOpOkBytes(uint64_t op_id, const uint8_t* data, size_t len) {
  rust_.CompleteOp(op_id, KEEVA_OP_OK, data, len, nullptr, 0);
}

void AppHost::CompleteOpOkString(uint64_t op_id, std::string_view text) {
  rust_.CompleteOp(op_id, KEEVA_OP_OK,
                   text.empty() ? nullptr : reinterpret_cast<const uint8_t*>(text.data()),
                   text.size(), nullptr, 0);
}

void AppHost::SetMainDartArguments(std::vector<std::string> dart_args) {
  main_dart_args_ = std::move(dart_args);
}

bool AppHost::ActivateMainWindow() {
  if (termination_draining_ || shutdown_done_) {
    return false;
  }
  if (main_engine_state_ == MainEngineState::kRunning && main_window_ != nullptr) {
    main_window_->ActivateWindow();
    return true;
  }
  if (main_engine_state_ == MainEngineState::kDraining) {
    pending_main_activate_ = true;
    return true;
  }

  flutter::DartProject project(data_dir_);
  project.set_dart_entrypoint_arguments(main_dart_args_);
  project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);

  auto window = std::make_unique<FlutterWindow>(project, data_dir_, this);
  window->SetPersistenceKey("main");
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1120, 760);
  if (!window->Create(L"Keeva", origin, size)) {
    return false;
  }
  window->SetQuitOnClose(false);
  owned_main_window_ = std::move(window);
  ++main_engine_generation_;
  main_engine_state_ = MainEngineState::kRunning;
  pending_main_activate_ = false;
  return true;
}

void AppHost::HideMainWindow() {
  if (main_engine_state_ != MainEngineState::kRunning || !owned_main_window_) {
    pending_main_activate_ = false;
    return;
  }
  pending_main_activate_ = false;
  main_engine_state_ = MainEngineState::kDraining;
  const uint64_t closing_gen = main_engine_generation_;
  FlutterWindow* closing_win = owned_main_window_.get();
  closing_win->SuppressNextFrameShow();
  closing_win->HideWindow();
  window_manager_.SetMainWindow(nullptr);
  SetUiAttached("main", false);

  auto finish_drain = [this, closing_gen]() {
    PostToHostThread([this, closing_gen]() {
      if (main_engine_state_ != MainEngineState::kDraining ||
          main_engine_generation_ != closing_gen) {
        return;
      }
      if (owned_main_window_) {
        owned_main_window_->CompleteApprovedClose();
        owned_main_window_.reset();
      }
      main_window_ = nullptr;
      main_hwnd_.store(nullptr);
      window_manager_.OnMainWindowDestroyed(nullptr);
      main_engine_state_ = MainEngineState::kHeadless;
      if (pending_main_activate_ && !termination_draining_ && !shutdown_done_) {
        pending_main_activate_ = false;
        ActivateMainWindow();
      }
    });
  };
  if (closing_win->channel() != nullptr) {
    closing_win->channel()->BeginWindowWillCloseDrain(finish_drain);
  } else {
    finish_drain();
  }
}

HWND AppHost::DialogOwnerHwnd() const {
  if (main_window_ != nullptr && main_window_->IsVisible()) {
    return main_window_->GetHandle();
  }
  return nullptr;
}

HWND AppHost::AuthOwnerHwnd() const {
  const HWND main = main_hwnd_.load();
  return main != nullptr ? main : host_hwnd_;
}

void AppHost::BeginModalDialog() {
  modal_dialog_depth_.fetch_add(1);
}

void AppHost::EndModalDialog() {
  const int prev = modal_dialog_depth_.fetch_sub(1);
  if (prev == 1 && pending_quit_after_modal_) {
    pending_quit_after_modal_ = false;
    if (host_hwnd_ != nullptr) {
      ::PostMessageW(host_hwnd_, kWmHostQuit, 0, 0);
    }
  }
}

void AppHost::FinishProcessExit() {
  if (modal_dialog_depth_.load() > 0) {
    pending_quit_after_modal_ = true;
    return;
  }
  if (host_hwnd_ != nullptr) {
    ::PostMessageW(host_hwnd_, kWmHostQuit, 0, 0);
  }
}

void AppHost::CompleteShutdownAndQuit() {
  pending_main_activate_ = false;
  if (owned_main_window_) {
    owned_main_window_->CompleteApprovedClose();
    owned_main_window_.reset();
  } else if (main_window_ != nullptr) {
    main_window_->CompleteApprovedClose();
  }
  main_engine_state_ = MainEngineState::kHeadless;
  Shutdown();
  ::PostQuitMessage(0);
}

LRESULT CALLBACK AppHost::HostWndProc(HWND hwnd, UINT message, WPARAM wparam,
                                      LPARAM lparam) noexcept {
  if (message == WM_NCCREATE) {
    const auto* cs = reinterpret_cast<const CREATESTRUCTW*>(lparam);
    auto* self = static_cast<AppHost*>(cs->lpCreateParams);
    ::SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
    self->host_hwnd_ = hwnd;
    return ::DefWindowProcW(hwnd, message, wparam, lparam);
  }
  auto* self = reinterpret_cast<AppHost*>(::GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  if (self != nullptr) {
    return self->HandleHostMessage(hwnd, message, wparam, lparam);
  }
  return ::DefWindowProcW(hwnd, message, wparam, lparam);
}

LRESULT AppHost::HandleHostMessage(HWND hwnd, UINT message, WPARAM wparam,
                                   LPARAM lparam) noexcept {
  const UINT activate_msg = ActivateExistingInstanceMessage();
  if (activate_msg != 0 && message == activate_msg) {
    ActivateMainWindow();
    return 0;
  }
  const UINT taskbar_msg = tray_icon_.taskbar_created_message();
  if (taskbar_msg != 0 && message == taskbar_msg) {
    tray_icon_.OnTaskbarCreated();
    return 0;
  }

  switch (message) {
    case kWmHostWork:
      DrainHostWork();
      return 0;

    case kWmHostQuit:
      CompleteShutdownAndQuit();
      return 0;

    case kWmRetireWindows:
      window_manager_.FlushRetiredWindows();
      return 0;

    case kWmManagerWork:
      window_manager_.FlushDeferredTasks();
      return 0;

    case kWmTrayIcon:
      tray_icon_.HandleTrayMessage(lparam);
      return 0;

    case WM_TIMER:
      if (wparam == kWebAuthTimeoutTimerId) {
        web_auth_.OnTimeout();
        return 0;
      }
      break;

    case WM_COPYDATA: {
      std::string uri;
      if (ParseWebAuthCopyData(reinterpret_cast<const COPYDATASTRUCT*>(lparam), &uri)) {
        web_auth_.HandleCallbackUri(std::move(uri));
        SecureWipe(uri);
        return TRUE;
      }
      break;
    }

    case WM_QUERYENDSESSION:
      HandleQueryEndSession();
      return TRUE;

    case WM_ENDSESSION:
      if (wparam != FALSE) {
        web_auth_.CancelActive();
        if (secure_store_) {
          secure_store_->CancelPendingAuth();
        }
        Shutdown();
      }
      return 0;

    case WM_WTSSESSION_CHANGE:
      if (wparam == WTS_SESSION_LOCK) {
        ReportSystemEvent(KEEVA_SYS_EVENT_SCREEN_LOCKED);
      }
      return 0;

    case WM_POWERBROADCAST:
      if (wparam == PBT_APMSUSPEND) {
        ReportSystemEvent(KEEVA_SYS_EVENT_WILL_SLEEP);
      } else if (wparam == PBT_APMRESUMEAUTOMATIC || wparam == PBT_APMRESUMESUSPEND) {
        ReportSystemEvent(KEEVA_SYS_EVENT_DID_WAKE);
      }
      return TRUE;
  }
  return ::DefWindowProcW(hwnd, message, wparam, lparam);
}

KeevaPlatformVTable AppHost::BuildVTable() {
  KeevaPlatformVTable vt{};
  vt.abi_version = KEEVA_HOST_ABI_VERSION;
  vt.user_data = this;

  vt.pick_open_file = &AppHost::CbPickOpenFile;
  vt.pick_save_file = &AppHost::CbPickSaveFile;
  vt.application_support_directory = &AppHost::CbApplicationSupportDirectory;
  vt.create_reference = &AppHost::CbCreateReference;
  vt.read_file = &AppHost::CbReadFile;
  vt.atomic_replace = &AppHost::CbAtomicReplace;
  vt.write_new_file = &AppHost::CbWriteNewFile;

  vt.keychain_put = &AppHost::CbKeychainPut;
  vt.keychain_get = &AppHost::CbKeychainGet;
  vt.keychain_delete = &AppHost::CbKeychainDelete;
  vt.keychain_list = &AppHost::CbKeychainList;
  vt.biometric_capability = &AppHost::CbBiometricCapability;

  vt.clipboard_write = &AppHost::CbClipboardWrite;
  vt.clipboard_clear_if_token = &AppHost::CbClipboardClearIfToken;
  vt.clipboard_read_image = &AppHost::CbClipboardReadImage;
  vt.capture_screen_image = &AppHost::CbCaptureScreenImage;
  vt.pick_photo_image = &AppHost::CbPickPhotoImage;
  vt.capture_camera_image = &AppHost::CbCaptureCameraImage;

  vt.open_url = &AppHost::CbOpenUrl;
  vt.open_web_auth = &AppHost::CbOpenWebAuth;

  vt.release_reference = &AppHost::CbReleaseReference;
  vt.discard_handle = &AppHost::CbDiscardHandle;
  vt.discard_save_grant = &AppHost::CbDiscardSaveGrant;
  vt.reveal_in_file_manager = &AppHost::CbRevealInFileManager;
  vt.set_status_item = &AppHost::CbSetStatusItem;
  vt.activate_window = &AppHost::CbActivateWindow;
  vt.hide_window = &AppHost::CbHideWindow;
  vt.open_settings_window = &AppHost::CbOpenSettingsWindow;
  vt.close_secondary_windows = &AppHost::CbCloseSecondaryWindows;
  vt.request_application_termination = &AppHost::CbRequestApplicationTermination;

  vt.prompt_window_close = &AppHost::CbPromptWindowClose;
  vt.hide_secondary_window = &AppHost::CbHideSecondaryWindow;
  vt.restore_secondary_windows = &AppHost::CbRestoreSecondaryWindows;
  vt.complete_termination = &AppHost::CbCompleteTermination;
  return vt;
}

void AppHost::CbPickOpenFile(void* user_data, uint64_t op_id, const char* extensions_json) {
  auto* self = static_cast<AppHost*>(user_data);
  const std::string ext_json = SafeCString(extensions_json);
  self->PostToHostThread([self, op_id, ext_json]() {
    const std::vector<std::string> exts =
        JsonParseStringArray(ext_json).value_or(std::vector<std::string>{});
    self->BeginModalDialog();
    auto picked = PickOpenFileDialog(self->DialogOwnerHwnd(), exts);
    self->EndModalDialog();
    if (!picked.ok()) {
      self->CompleteOpError(op_id, *picked.error);
    } else if (!picked.value->has_value()) {
      self->CompleteOpOkEmpty(op_id);
    } else {
      self->CompleteOpOkString(op_id, EncodeFileSelectionJson(**picked.value));
    }
  });
}

void AppHost::CbPickSaveFile(void* user_data, uint64_t op_id, const char* suggested_name,
                             const char* extensions_json) {
  auto* self = static_cast<AppHost*>(user_data);
  const std::string suggested = SafeCString(suggested_name);
  const std::string ext_json = SafeCString(extensions_json);
  self->PostToHostThread([self, op_id, suggested, ext_json]() {
    const std::vector<std::string> exts =
        JsonParseStringArray(ext_json).value_or(std::vector<std::string>{});
    self->BeginModalDialog();
    auto picked = PickSaveFileDialog(self->DialogOwnerHwnd(), *self->grants_, suggested, exts);
    self->EndModalDialog();
    if (!picked.ok()) {
      self->CompleteOpError(op_id, *picked.error);
    } else if (!picked.value->has_value()) {
      self->CompleteOpOkEmpty(op_id);
    } else {
      self->CompleteOpOkString(op_id, EncodeSaveGrantJson(**picked.value));
    }
  });
}

void AppHost::CbApplicationSupportDirectory(void* user_data, uint64_t op_id) {
  auto* self = static_cast<AppHost*>(user_data);
  self->RunWorker([self, op_id]() {
    auto dir = ApplicationSupportDirectory();
    if (!dir.ok()) {
      self->CompleteOpError(op_id, *dir.error);
    } else {
      self->CompleteOpOkString(op_id, *dir.value);
    }
  });
}

void AppHost::CbCreateReference(void* user_data, uint64_t op_id, const char* handle) {
  auto* self = static_cast<AppHost*>(user_data);
  const std::string handle_copy = SafeCString(handle);
  auto drops = self->drops_;
  self->RunWorker([self, op_id, drops, handle_copy]() {
    auto path = drops->TakeDrop(handle_copy);
    if (!path.ok()) {
      self->CompleteOpError(op_id, *path.error);
      return;
    }
    auto info = DescribePathReference(*path.value);
    if (!info.ok()) {
      self->CompleteOpError(op_id, *info.error);
    } else {
      self->CompleteOpOkString(op_id, EncodeFileSelectionJson(*info.value));
    }
  });
}

void AppHost::CbReadFile(void* user_data, uint64_t op_id, const char* reference,
                         uint64_t max_bytes) {
  auto* self = static_cast<AppHost*>(user_data);
  const std::string ref_copy = SafeCString(reference);
  const int64_t limit = max_bytes > static_cast<uint64_t>(std::numeric_limits<int64_t>::max())
                            ? std::numeric_limits<int64_t>::max()
                            : static_cast<int64_t>(max_bytes);
  self->RunWorker([self, op_id, ref_copy, limit]() {
    auto read = ReadBoundedFile(ref_copy, limit);
    if (!read.ok()) {
      self->CompleteOpError(op_id, *read.error);
      return;
    }
    std::vector<uint8_t> payload = EncodeReadFilePayload(*read.value);
    SecureWipe(read.value->bytes);
    self->CompleteOpOkBytes(op_id, payload.empty() ? nullptr : payload.data(), payload.size());
    SecureWipe(payload);
  });
}

void AppHost::CbAtomicReplace(void* user_data, uint64_t op_id, const char* reference,
                              const uint8_t* bytes, size_t len) {
  auto* self = static_cast<AppHost*>(user_data);
  const std::string ref_copy = SafeCString(reference);
  std::vector<uint8_t> payload = CopyBytes(bytes, len);
  self->RunWorker([self, op_id, ref_copy, payload = std::move(payload)]() mutable {
    auto replaced = AtomicReplaceFile(ref_copy, payload);
    SecureWipe(payload);
    if (!replaced.ok()) {
      self->CompleteOpError(op_id, *replaced.error);
    } else {
      self->CompleteOpOkString(op_id, EncodeFileIdentityJson(*replaced.value));
    }
  });
}

void AppHost::CbWriteNewFile(void* user_data, uint64_t op_id, const char* grant,
                             const uint8_t* bytes, size_t len) {
  auto* self = static_cast<AppHost*>(user_data);
  const std::string grant_copy = SafeCString(grant);
  std::vector<uint8_t> payload = CopyBytes(bytes, len);
  auto grants = self->grants_;
  self->RunWorker([self, op_id, grants, grant_copy, payload = std::move(payload)]() mutable {
    auto created = WriteExclusiveNewFile(*grants, grant_copy, payload);
    SecureWipe(payload);
    if (!created.ok()) {
      self->CompleteOpError(op_id, *created.error);
    } else {
      self->CompleteOpOkString(op_id, EncodeCreatedFileJson(*created.value));
    }
  });
}

void AppHost::CbKeychainPut(void* user_data, uint64_t op_id, const char* account,
                            const uint8_t* bytes, size_t len, uint32_t policy,
                            const char* prompt) {
  auto* self = static_cast<AppHost*>(user_data);
  const std::string acc_copy = SafeCString(account);
  std::vector<uint8_t> secret = CopyBytes(bytes, len);
  const std::string policy_str = MapPolicyCode(policy);
  const std::string prompt_copy = SafeCString(prompt);
  if (policy_str.empty()) {
    SecureWipe(secret);
    self->rust_.CompleteOp(op_id, KEEVA_OP_ERR_UNAVAILABLE, nullptr, 0, nullptr, 0);
    return;
  }
  auto store = self->secure_store_;
  const HWND owner = self->AuthOwnerHwnd();
  const std::optional<uint64_t> auth_gen =
      store ? std::optional<uint64_t>(store->CurrentAuthGeneration()) : std::nullopt;
  self->RunWorker([self, op_id, store, owner, auth_gen, acc_copy, policy_str, prompt_copy,
                   secret = std::move(secret)]() mutable {
    auto res = store ? store->Put(owner, acc_copy, secret, policy_str, prompt_copy, auth_gen)
                     : FileResult<bool>::Err("unavailable");
    SecureWipe(secret);
    if (!res.ok()) {
      self->CompleteOpError(op_id, *res.error);
    } else {
      self->CompleteOpOkEmpty(op_id);
    }
  });
}

void AppHost::CbKeychainGet(void* user_data, uint64_t op_id, const char* account,
                            bool interactive, const char* prompt) {
  auto* self = static_cast<AppHost*>(user_data);
  const std::string acc_copy = SafeCString(account);
  const std::string prompt_copy = interactive ? SafeCString(prompt) : std::string();
  auto store = self->secure_store_;
  const HWND owner = self->AuthOwnerHwnd();
  const std::optional<uint64_t> auth_gen =
      store ? std::optional<uint64_t>(store->CurrentAuthGeneration()) : std::nullopt;
  self->RunWorker([self, op_id, store, owner, auth_gen, acc_copy, prompt_copy]() {
    auto res = store ? store->Get(owner, acc_copy, prompt_copy, auth_gen)
                     : FileResult<std::vector<uint8_t>>::Err("unavailable");
    if (!res.ok()) {
      self->CompleteOpError(op_id, *res.error);
      return;
    }
    self->CompleteOpOkBytes(op_id, res.value->empty() ? nullptr : res.value->data(),
                            res.value->size());
    SecureWipe(*res.value);
  });
}

void AppHost::CbKeychainDelete(void* user_data, uint64_t op_id, const char* account) {
  auto* self = static_cast<AppHost*>(user_data);
  const std::string acc_copy = SafeCString(account);
  auto store = self->secure_store_;
  self->RunWorker([self, op_id, store, acc_copy]() {
    auto res = store ? store->Delete(acc_copy) : FileResult<bool>::Err("unavailable");
    if (!res.ok()) {
      self->CompleteOpError(op_id, *res.error);
    } else {
      self->CompleteOpOkEmpty(op_id);
    }
  });
}

void AppHost::CbKeychainList(void* user_data, uint64_t op_id) {
  auto* self = static_cast<AppHost*>(user_data);
  auto store = self->secure_store_;
  self->RunWorker([self, op_id, store]() {
    auto res =
        store ? store->List() : FileResult<std::vector<std::string>>::Err("unavailable");
    if (!res.ok()) {
      self->CompleteOpError(op_id, *res.error);
    } else {
      self->CompleteOpOkString(op_id, JsonEncodeStringArray(*res.value));
    }
  });
}

void AppHost::CbBiometricCapability(void* user_data, uint64_t op_id) {
  auto* self = static_cast<AppHost*>(user_data);
  auto store = self->secure_store_;
  self->RunWorker([self, op_id, store]() {
    const std::string cap = store ? store->BiometricCapability() : std::string("unavailable");
    if (cap.empty() || cap == "unavailable") {
      self->CompleteOpOkEmpty(op_id);
    } else {
      self->CompleteOpOkString(op_id, cap);
    }
  });
}

void AppHost::CbClipboardWrite(void* user_data, uint64_t op_id, const char* text,
                               bool concealed) {
  auto* self = static_cast<AppHost*>(user_data);
  std::string text_copy = SafeCString(text);
  self->PostToHostThread([self, op_id, concealed, text_copy = std::move(text_copy)]() mutable {
    auto res = WriteClipboardText(self->host_hwnd_, text_copy, concealed);
    SecureWipe(text_copy);
    if (!res.ok()) {
      self->CompleteOpError(op_id, *res.error);
    } else {
      self->CompleteOpOkString(op_id, *res.value);
    }
  });
}

void AppHost::CbClipboardClearIfToken(void* user_data, uint64_t op_id,
                                      const char* clipboard_token) {
  auto* self = static_cast<AppHost*>(user_data);
  const std::string token_copy = SafeCString(clipboard_token);
  self->PostToHostThread([self, op_id, token_copy]() {
    const auto cleared = ClearClipboardIfToken(self->host_hwnd_, token_copy);
    const char* wire = "failed";
    switch (cleared.status) {
      case ClipboardClearStatus::kCleared:
        wire = "cleared";
        break;
      case ClipboardClearStatus::kOwnerChanged:
        wire = "ownerChanged";
        break;
      case ClipboardClearStatus::kFailed:
        wire = "failed";
        break;
    }
    self->CompleteOpOkString(op_id, wire);
  });
}

void AppHost::CbClipboardReadImage(void* user_data, uint64_t op_id, uint32_t max_edge_px,
                                   uint64_t max_bytes) {
  auto* self = static_cast<AppHost*>(user_data);
  const int64_t edge_limit = static_cast<int64_t>(max_edge_px);
  const int64_t byte_limit =
      max_bytes > static_cast<uint64_t>(std::numeric_limits<int64_t>::max())
          ? std::numeric_limits<int64_t>::max()
          : static_cast<int64_t>(max_bytes);
  self->RunWorker([self, op_id, edge_limit, byte_limit]() {
    auto image = ReadClipboardImage(nullptr, edge_limit, byte_limit);
    if (!image.ok()) {
      self->CompleteOpError(op_id, *image.error);
      return;
    }
    self->CompleteOpOkBytes(op_id, image.value->empty() ? nullptr : image.value->data(),
                            image.value->size());
    SecureWipe(*image.value);
  });
}

void AppHost::CbCaptureScreenImage(void* user_data, uint64_t op_id, bool has_display_id,
                                   uint32_t display_id, bool exclude_self, uint32_t max_edge_px,
                                   uint64_t max_bytes) {
  auto* self = static_cast<AppHost*>(user_data);
  const std::optional<uint32_t> display_opt =
      has_display_id ? std::optional<uint32_t>(display_id) : std::nullopt;
  const int64_t edge_limit = static_cast<int64_t>(max_edge_px);
  const int64_t byte_limit =
      max_bytes > static_cast<uint64_t>(std::numeric_limits<int64_t>::max())
          ? std::numeric_limits<int64_t>::max()
          : static_cast<int64_t>(max_bytes);
  if (edge_limit <= 0 || byte_limit <= 0) {
    self->rust_.CompleteOp(op_id, KEEVA_OP_ERR_FAILED, nullptr, 0, nullptr, 0);
    return;
  }
  self->PostToHostThread([self, op_id, display_opt, exclude_self, edge_limit, byte_limit]() {
    const HWND owner =
        self->main_window_ != nullptr ? self->main_window_->GetHandle() : self->host_hwnd_;
    const std::vector<HWND> extra = self->window_manager_.OpenSecondaryHandles();
    const ScreenCaptureContext context = SnapshotScreenCaptureContext(owner, exclude_self, extra);
    self->RunWorker([self, op_id, context, display_opt, exclude_self, edge_limit, byte_limit]() {
      auto captured =
          CaptureScreenImagePng(context, display_opt, exclude_self, edge_limit, byte_limit);
      if (!captured.ok()) {
        self->CompleteOpError(op_id, *captured.error);
        return;
      }
      self->CompleteOpOkBytes(op_id, captured.value->empty() ? nullptr : captured.value->data(),
                              captured.value->size());
      SecureWipe(*captured.value);
    });
  });
}

void AppHost::CbPickPhotoImage(void* user_data, uint64_t op_id, uint32_t max_edge_px,
                               uint64_t max_bytes) {
  auto* self = static_cast<AppHost*>(user_data);
  self->rust_.CompleteOp(op_id, KEEVA_OP_ERR_UNSUPPORTED, nullptr, 0, nullptr, 0);
}

void AppHost::CbCaptureCameraImage(void* user_data, uint64_t op_id, uint32_t max_edge_px,
                                   uint64_t max_bytes) {
  auto* self = static_cast<AppHost*>(user_data);
  self->rust_.CompleteOp(op_id, KEEVA_OP_ERR_UNSUPPORTED, nullptr, 0, nullptr, 0);
}

void AppHost::CbOpenUrl(void* user_data, uint64_t op_id, const char* url) {
  auto* self = static_cast<AppHost*>(user_data);
  const std::string url_copy = SafeCString(url);
  self->RunWorker([self, op_id, url_copy]() {
    const uint8_t ok = OpenHttpOrHttpsUrl(url_copy) ? 1u : 0u;
    self->CompleteOpOkBytes(op_id, &ok, 1);
  });
}

void AppHost::CbOpenWebAuth(void* user_data, uint64_t op_id, const char* auth_url,
                            const char* callback_scheme) {
  auto* self = static_cast<AppHost*>(user_data);
  std::string url_copy = SafeCString(auth_url);
  std::string scheme_copy = SafeCString(callback_scheme);
  self->PostToHostThread([self, op_id, url_copy = std::move(url_copy),
                          scheme_copy = std::move(scheme_copy)]() mutable {
    self->web_auth_.Start(url_copy, scheme_copy, [self, op_id](WebAuthOutcome outcome) mutable {
      if (outcome.ok) {
        self->CompleteOpOkString(op_id, outcome.callback_url);
        SecureWipe(outcome.callback_url);
      } else {
        const uint32_t status = outcome.error_code == "cancelled"
                                    ? KEEVA_OP_ERR_CANCELLED
                                    : (outcome.error_code == "unsupported"
                                           ? KEEVA_OP_ERR_UNSUPPORTED
                                           : KEEVA_OP_ERR_FAILED);
        self->rust_.CompleteOp(op_id, status, nullptr, 0, nullptr, 0);
      }
    });
    SecureWipe(url_copy);
  });
}

void AppHost::CbReleaseReference(void* user_data, const char* reference) {}

void AppHost::CbDiscardHandle(void* user_data, const char* handle) {
  auto* self = static_cast<AppHost*>(user_data);
  if (handle != nullptr && self->drops_) {
    self->drops_->DiscardDrop(handle);
  }
}

void AppHost::CbDiscardSaveGrant(void* user_data, const char* grant) {
  auto* self = static_cast<AppHost*>(user_data);
  if (grant != nullptr && self->grants_) {
    self->grants_->DiscardGrant(grant);
  }
}

void AppHost::CbRevealInFileManager(void* user_data, const char* reference) {
  auto* self = static_cast<AppHost*>(user_data);
  const std::string ref_copy = SafeCString(reference);
  self->RunWorker([ref_copy]() { (void)RevealReferenceInExplorer(ref_copy); });
}

void AppHost::CbSetStatusItem(void* user_data, const char* status_item_json) {
  auto* self = static_cast<AppHost*>(user_data);
  const std::optional<std::string> json_copy =
      status_item_json != nullptr ? std::optional<std::string>(status_item_json) : std::nullopt;
  self->PostToHostThread([self, json_copy]() {
    if (!json_copy.has_value()) {
      self->tray_icon_.Remove();
      return;
    }
    auto parsed = JsonParseStatusItem(*json_copy);
    if (!parsed.has_value()) {
      self->tray_icon_.Remove();
      return;
    }
    self->tray_icon_.SetPresentation(std::move(*parsed));
  });
}

void AppHost::CbActivateWindow(void* user_data) {
  auto* self = static_cast<AppHost*>(user_data);
  self->PostToHostThread([self]() { self->ActivateMainWindow(); });
}

void AppHost::CbHideWindow(void* user_data) {
  auto* self = static_cast<AppHost*>(user_data);
  self->PostToHostThread([self]() {
    self->web_auth_.CancelActive();
    if (self->secure_store_) {
      self->secure_store_->CancelPendingAuth();
    }
    self->HideMainWindow();
  });
}

void AppHost::CbOpenSettingsWindow(void* user_data, const char* argument) {
  auto* self = static_cast<AppHost*>(user_data);
  const std::optional<std::string> arg_copy =
      argument != nullptr ? std::optional<std::string>(argument) : std::nullopt;
  self->PostToHostThread([self, arg_copy]() {
    OpenWindowSpec spec;
    spec.id = "settings";
    spec.entrypoint = "settingsMain";
    spec.argument = arg_copy;
    self->window_manager_.OpenSecondaryWindow(std::move(spec), nullptr);
  });
}

void AppHost::CbCloseSecondaryWindows(void* user_data) {
  auto* self = static_cast<AppHost*>(user_data);
  self->PostToHostThread([self]() { self->window_manager_.CloseAllSecondaryWindows(); });
}

void AppHost::CbRequestApplicationTermination(void* user_data) {
  auto* self = static_cast<AppHost*>(user_data);
  self->PostToHostThread([self]() { self->BeginCloseCoordination(KEEVA_CLOSE_KIND_TERMINATION); });
}

void AppHost::CbPromptWindowClose(void* user_data, const char* request_id, const char* window_id,
                                  uint32_t scope) {
  auto* self = static_cast<AppHost*>(user_data);
  const std::string req_copy = SafeCString(request_id);
  const std::string win_copy = SafeCString(window_id);
  self->PostToHostThread([self, req_copy, win_copy, scope]() {
    std::string scope_str;
    if (!MapCloseScopeCode(scope, &scope_str)) {
      self->ReportWindowCloseResult(req_copy, false);
      return;
    }
    self->window_manager_.PromptWindowClose(
        req_copy, win_copy, scope_str,
        [self, req_copy](std::optional<bool> approved, std::optional<std::string>) {
          self->ReportWindowCloseResult(req_copy, approved.value_or(false));
        });
  });
}

void AppHost::CbHideSecondaryWindow(void* user_data, const char* window_id) {
  auto* self = static_cast<AppHost*>(user_data);
  const std::string win_copy = SafeCString(window_id);
  self->PostToHostThread([self, win_copy]() { (void)self->window_manager_.HideSecondaryWindow(win_copy); });
}

void AppHost::CbRestoreSecondaryWindows(void* user_data, const char* window_ids_json) {
  auto* self = static_cast<AppHost*>(user_data);
  const std::string json_copy = SafeCString(window_ids_json);
  self->PostToHostThread([self, json_copy]() {
    const auto ids = JsonParseStringArray(json_copy).value_or(std::vector<std::string>{});
    self->window_manager_.RestoreSecondaryWindows(ids);
  });
}

void AppHost::CbCompleteTermination(void* user_data, const char* close_window_ids_json) {
  auto* self = static_cast<AppHost*>(user_data);
  const std::string json_copy = SafeCString(close_window_ids_json);
  self->PostToHostThread([self, json_copy]() {
    self->termination_draining_ = true;
    self->tray_icon_.Remove();
    const auto ids = JsonParseStringArray(json_copy).value_or(std::vector<std::string>{});
    self->window_manager_.CompleteTermination(
        ids, [self](std::optional<std::string>) { self->FinishProcessExit(); });
  });
}

}  // namespace keeva::win
