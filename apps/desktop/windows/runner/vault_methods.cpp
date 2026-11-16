#include <windows.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <shlobj.h>
#include <shellapi.h>
#include <shobjidl.h>
#include <wrl/client.h>

#include <filesystem>
#include <fstream>
#include <functional>
#include <wtsapi32.h>
#include <ctime>
#include <cstring>
#include <cwchar>
#include <memory>
#include <map>

#include "utils.h"
#include "windows_hello.h"
#include "../../../../crates/vault_native/include/keeplune.h"

namespace {
using Value = flutter::EncodableValue;
using Result = flutter::MethodResult<Value>;
using Microsoft::WRL::ComPtr;

void ChooseFile(HWND owner, Result& result, const std::wstring* proposed = nullptr,
                std::string* picked = nullptr, bool vault = true, bool folder = false,
                const COMDLG_FILTERSPEC* extra_filter = nullptr) {
  ComPtr<IFileDialog> dialog;
  HRESULT status = CoCreateInstance(proposed ? CLSID_FileSaveDialog : CLSID_FileOpenDialog, nullptr,
      CLSCTX_INPROC_SERVER, IID_PPV_ARGS(dialog.GetAddressOf()));
  if (SUCCEEDED(status) && vault) {
    const COMDLG_FILTERSPEC filter = {L"KeePass (*.kdbx)", L"*.kdbx"};
    status = dialog->SetFileTypes(1, &filter);
  } else if (SUCCEEDED(status) && extra_filter) {
    status = dialog->SetFileTypes(1, extra_filter);
  }
  if (SUCCEEDED(status)) {
    status = dialog->SetOptions(FOS_FORCEFILESYSTEM | FOS_PATHMUSTEXIST |
        FOS_NOCHANGEDIR | (folder ? FOS_PICKFOLDERS : (proposed ? 0 : FOS_FILEMUSTEXIST)));
  }
  if (SUCCEEDED(status) && proposed && vault) status = dialog->SetDefaultExtension(L"kdbx");
  if (SUCCEEDED(status) && proposed) status = dialog->SetFileName(proposed->c_str());
  if (SUCCEEDED(status)) status = dialog->Show(owner);
  if (status == HRESULT_FROM_WIN32(ERROR_CANCELLED)) {
    result.Success();
    return;
  }
  ComPtr<IShellItem> item;
  if (SUCCEEDED(status)) status = dialog->GetResult(item.GetAddressOf());
  PWSTR path = nullptr;
  if (SUCCEEDED(status)) status = item->GetDisplayName(SIGDN_FILESYSPATH, &path);
  if (SUCCEEDED(status)) {
    auto selected = Utf8FromUtf16(path);
    CoTaskMemFree(path);
    if (selected.empty()) result.Error("file_access");
    else if (picked) *picked = std::move(selected);
    else result.Success(Value(selected));
  } else {
    result.Error("file_access");
  }
}

std::filesystem::path AppDirectory() {
#ifdef KEELUNE_HEADLESS_INTEGRATION
  wchar_t root[MAX_PATH]{};
  const auto length = GetEnvironmentVariableW(
      L"KEELUNE_SYNTHETIC_APP_DATA", root, MAX_PATH);
  if (length == 0 || length >= MAX_PATH) return {};
  const std::filesystem::path directory(root);
  return directory.is_absolute() ? directory : std::filesystem::path{};
#else
  PWSTR root = nullptr;
  if (FAILED(SHGetKnownFolderPath(FOLDERID_LocalAppData, KF_FLAG_CREATE,
                                 nullptr, &root))) {
    return {};
  }
  const auto directory = std::filesystem::path(root) / L"Keelune";
  CoTaskMemFree(root);
  return directory;
#endif
}

constexpr size_t kMaxQrImageBytes = 16 * 1024 * 1024;

void DecodeQrImage(const uint8_t* bytes, size_t size, Result& result) {
  const auto dll = GetModuleHandleW(L"vault_native.dll");
  const auto decode = dll ? reinterpret_cast<decltype(&kl_windows_decode_qr_image)>(
      GetProcAddress(dll, "kl_windows_decode_qr_image")) : nullptr;
  uint8_t output[4096]{};
  size_t written = 0;
  const bool ok = decode && decode(bytes, size, output, sizeof(output), &written) == KL_OK;
  if (ok) {
    result.Success(Value(std::string(reinterpret_cast<char*>(output), written)));
  } else {
    result.Error("qr_image");
  }
  SecureZeroMemory(output, sizeof(output));
}

void SelectQrImage(HWND owner, Result& result) {
  std::string path;
#ifdef KEELUNE_HEADLESS_INTEGRATION
  wchar_t synthetic[MAX_PATH]{};
  const auto synthetic_length = GetEnvironmentVariableW(L"KEELUNE_SYNTHETIC_QR", synthetic, MAX_PATH);
  if (!synthetic_length || synthetic_length >= MAX_PATH) {
    result.Success();
    return;
  }
  path = Utf8FromUtf16(synthetic);
#else
  const COMDLG_FILTERSPEC image_filter = {L"PNG / JPEG / BMP", L"*.png;*.jpg;*.jpeg;*.bmp"};
  ChooseFile(owner, result, nullptr, &path, false, false, &image_filter);
#endif
  if (path.empty()) return;
  std::ifstream stream(std::filesystem::u8path(path), std::ios::binary | std::ios::ate);
  const auto length = stream.tellg();
  if (length <= 0 || length > static_cast<std::streamoff>(kMaxQrImageBytes)) {
    result.Error("qr_image");
    return;
  }
  std::vector<uint8_t> bytes(static_cast<size_t>(length));
  stream.seekg(0);
  if (stream.read(reinterpret_cast<char*>(bytes.data()), bytes.size())) {
    DecodeQrImage(bytes.data(), bytes.size(), result);
  } else {
    result.Error("qr_image");
  }
  SecureZeroMemory(bytes.data(), bytes.size());
}

std::vector<uint8_t> ReadClipboardBitmap() {
  const auto image = static_cast<HBITMAP>(GetClipboardData(CF_BITMAP));
  BITMAP bitmap{};
  if (!image || !GetObjectW(image, sizeof(bitmap), &bitmap) ||
      bitmap.bmWidth <= 0 || bitmap.bmHeight <= 0 ||
      bitmap.bmWidth > 4096 || bitmap.bmHeight > 4096) return {};

  BITMAPINFO info{};
  info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  info.bmiHeader.biWidth = bitmap.bmWidth;
  info.bmiHeader.biHeight = bitmap.bmHeight;
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  info.bmiHeader.biCompression = BI_RGB;

  BITMAPFILEHEADER header{};
  header.bfType = 0x4d42;
  header.bfOffBits = sizeof(header) + sizeof(info.bmiHeader);
  header.bfSize = header.bfOffBits + bitmap.bmWidth * bitmap.bmHeight * 4;
  if (header.bfSize > kMaxQrImageBytes) return {};
  std::vector<uint8_t> bytes(header.bfSize);
  const auto dc = CreateCompatibleDC(nullptr);
  if (!dc) return {};
  const auto rows = GetDIBits(dc, image, 0, bitmap.bmHeight,
      bytes.data() + header.bfOffBits, &info, DIB_RGB_COLORS);
  DeleteDC(dc);
  if (rows != bitmap.bmHeight) {
    SecureZeroMemory(bytes.data(), bytes.size());
    return {};
  }
  std::memcpy(bytes.data(), &header, sizeof(header));
  std::memcpy(bytes.data() + sizeof(header), &info.bmiHeader, sizeof(info.bmiHeader));
  return bytes;
}

void PasteQrImage(HWND owner, Result& result) {
  const auto format = RegisterClipboardFormatW(L"PNG");
  if (!format || !OpenClipboard(owner)) {
    result.Error("qr_image");
    return;
  }
  std::vector<uint8_t> bytes;
  const auto data = GetClipboardData(format);
  if (data) {
    const auto length = GlobalSize(data);
    if (length && length <= kMaxQrImageBytes) {
      const auto* input = static_cast<const uint8_t*>(GlobalLock(data));
      if (input) {
        bytes.assign(input, input + length);
        GlobalUnlock(data);
      }
    }
  }
  if (bytes.empty()) bytes = ReadClipboardBitmap();
  CloseClipboard();
  if (bytes.empty()) {
    result.Error("qr_image");
    return;
  }
  DecodeQrImage(bytes.data(), bytes.size(), result);
  SecureZeroMemory(bytes.data(), bytes.size());
}

void BackupLocation(HWND owner, const std::string& method, Result& result,
                    const std::filesystem::path& root, const std::string* synthetic) {
  const auto dll = GetModuleHandleW(L"vault_native.dll");
  const auto read = dll ? reinterpret_cast<decltype(&kl_windows_backup_location_snapshot)>(
      GetProcAddress(dll, "kl_windows_backup_location_snapshot")) : nullptr;
  const auto select = dll ? reinterpret_cast<decltype(&kl_windows_backup_location_select)>(
      GetProcAddress(dll, "kl_windows_backup_location_select")) : nullptr;
  std::error_code error;
  if (root.empty() || !read || !select) {
    result.Error("file_access");
    return;
  }
  std::filesystem::create_directories(root, error);
  const auto directory = Utf8FromUtf16(root.c_str());
  if (error || directory.empty()) {
    result.Error("file_access");
    return;
  }
  const auto* directory_bytes = reinterpret_cast<const uint8_t*>(directory.data());
  std::string selected;
  if (method == "chooseBackupLocation") {
#ifdef KEELUNE_HEADLESS_INTEGRATION
    if (synthetic == nullptr || synthetic->empty()) {
      result.Success();
      return;
    }
    selected = *synthetic;
#else
    ChooseFile(owner, result, nullptr, &selected, false, true);
#endif
    if (selected.empty()) return;
  }

  std::string display_path(128 * 1024, '\0');
  size_t size = 0;
  uint8_t flags = 0;
  auto* output = reinterpret_cast<uint8_t*>(display_path.data());
  const auto status = method == "readBackupLocation"
      ? read(directory_bytes, directory.size(), output, display_path.size(), &size, &flags)
      : select(directory_bytes, directory.size(),
               reinterpret_cast<const uint8_t*>(selected.data()), selected.size(),
               output, display_path.size(), &size, &flags);
  if (status != KL_OK) {
    result.Error("file_access");
    return;
  }
  display_path.resize(size);
  result.Success(Value(flutter::EncodableMap{
      {Value("isDefault"), Value((flags & 1) != 0)},
      {Value("path"), Value(display_path)},
      {Value("available"), Value((flags & 2) != 0)},
      {Value("canChange"), Value(true)}}));
}

void MetadataDirectory(Result& result) {
  const auto directory = AppDirectory();
  std::error_code error;
  if (directory.empty()) {
    result.Error("metadata_unavailable");
    return;
  }
  std::filesystem::create_directories(directory, error);
  if (error) {
    result.Error("metadata_unavailable");
    return;
  }
  result.Success(Value(Utf8FromUtf16(directory.c_str())));
}

const Value* Argument(const Value* arguments, const char* name) {
  const auto* map = arguments ? std::get_if<flutter::EncodableMap>(arguments) : nullptr;
  if (!map) return nullptr;
  const auto found = map->find(Value(name));
  return found == map->end() ? nullptr : &found->second;
}

uint64_t ReadIntegerArgument(const Value* arguments, const char* name) {
  const auto* value = Argument(arguments, name);
  if (!value) return 0;
  if (const auto* large = std::get_if<int64_t>(value); large && *large > 0) return *large;
  if (const auto* narrow = std::get_if<int32_t>(value); narrow && *narrow > 0) return *narrow;
  return 0;
}

void RecoveryScope(const Value* arguments, bool prepare, bool cleanup, Result& result) {
  const auto dll = GetModuleHandleW(L"vault_native.dll");
  if (!dll) {
    result.Error("recovery_unavailable");
    return;
  }
  const auto host = ReadIntegerArgument(arguments, "host");
  if (!prepare) {
    const auto close = reinterpret_cast<decltype(&kl_recovery_read_scope_unregister)>(
        GetProcAddress(dll, "kl_recovery_read_scope_unregister"));
    const auto registration = ReadIntegerArgument(arguments, "registration");
    if (!close || !host || !registration) {
      result.Error("recovery_release_unconfirmed");
      return;
    }
    const auto status = close(host, registration);
    if (status == KL_OK || status == KL_INVALID_HANDLE) {
      result.Success(Value(status == KL_OK));
    } else {
      result.Error("recovery_release_unconfirmed");
    }
    return;
  }
  const auto open = reinterpret_cast<decltype(&kl_windows_recovery_read_scope_register)>(
      GetProcAddress(dll, cleanup ? "kl_windows_recovery_cleanup_scope_register"
                                  : "kl_windows_recovery_read_scope_register"));
  const auto root = AppDirectory();
  const auto source = ReadIntegerArgument(arguments, "source");
  const auto* selection = Argument(arguments, "id");
  const auto* selected = selection ? std::get_if<std::string>(selection) : nullptr;
  if (!open || root.empty() || !host || !source || !selected || selected->empty()) {
    result.Error("recovery_unavailable");
    return;
  }
  const auto directory = root / L"Recovery";
  std::error_code error;
  std::filesystem::create_directories(directory, error);
  const auto path = Utf8FromUtf16(directory.c_str());
  uint64_t registration = 0;
  if (error || path.empty() || open(host, source,
          reinterpret_cast<const uint8_t*>(path.data()), path.size(),
          reinterpret_cast<const uint8_t*>(selected->data()), selected->size(),
          &registration) != KL_OK) {
    result.Error("recovery_unavailable");
    return;
  }
  result.Success(Value(static_cast<int64_t>(registration)));
}
void SaveScope(const Value* arguments, bool refresh, Result& result) {
  const auto dll = GetModuleHandleW(L"vault_native.dll");
  const auto host = ReadIntegerArgument(arguments, "host");
  const auto session = ReadIntegerArgument(arguments, "handle");
  const auto epoch = ReadIntegerArgument(arguments, "epoch");
  if (!dll || !host || !session || !epoch) {
    result.Error("write_unavailable");
    return;
  }
  if (refresh) {
    const auto update = reinterpret_cast<decltype(&kl_windows_refresh_saved_location)>(
        GetProcAddress(dll, "kl_windows_refresh_saved_location"));
    const auto writer = ReadIntegerArgument(arguments, "writer");
    const auto revision = ReadIntegerArgument(arguments, "revision");
    if (update && writer && update(host, writer, session, epoch, revision) == KL_OK) {
      result.Success(Value(true));
      return;
    }
  } else {
    const auto lookup = reinterpret_cast<decltype(&kl_windows_save_scope_identity)>(
        GetProcAddress(dll, "kl_windows_save_scope_identity"));
    uint64_t writer = 0, registration = 0;
    if (lookup && lookup(host, session, epoch, &writer, &registration) == KL_OK) {
      result.Success(Value(flutter::EncodableMap{
          {Value("host"), Value(static_cast<int64_t>(host))},
          {Value("handle"), Value(static_cast<int64_t>(session))},
          {Value("epoch"), Value(static_cast<int64_t>(epoch))},
          {Value("writer"), Value(static_cast<int64_t>(writer))},
          {Value("registration"), Value(static_cast<int64_t>(registration))},
      }));
      return;
    }
  }
  result.Error("write_unavailable");
}

const std::string* StringArgument(const Value* arguments, const char* name) {
  const auto* value = Argument(arguments, name);
  return value ? std::get_if<std::string>(value) : nullptr;
}

void AttachmentScope(HWND owner, const Value* arguments, bool prepare, Result& result) {
  const auto dll = GetModuleHandleW(L"vault_native.dll");
  const auto host = ReadIntegerArgument(arguments, "host");
  if (!prepare) {
    const auto release = dll ? reinterpret_cast<decltype(&kl_windows_attachment_release)>(
        GetProcAddress(dll, "kl_windows_attachment_release")) : nullptr;
    const auto registration = ReadIntegerArgument(arguments, "registration");
    const auto status = release && host && registration
        ? release(host, registration) : KL_INVALID_ARGUMENT;
    if (status == KL_OK || status == KL_INVALID_HANDLE) {
      result.Success(Value(status == KL_OK));
    } else {
      result.Error("file_access");
    }
    return;
  }
  const auto open = dll ? reinterpret_cast<decltype(&kl_windows_attachment_register)>(
      GetProcAddress(dll, "kl_windows_attachment_register")) : nullptr;
  const auto session = ReadIntegerArgument(arguments, "handle");
  const auto epoch = ReadIntegerArgument(arguments, "epoch");
  const auto* suggestion = StringArgument(arguments, "suggestedName");
  if (!open || !host || !session || !epoch || !suggestion || suggestion->empty() ||
      suggestion->size() > 255 ||
      suggestion->find('\0') != std::string::npos) {
    result.Error("file_access");
    return;
  }
  wchar_t filename[256]{};
  const int length = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
      suggestion->data(), static_cast<int>(suggestion->size()), filename, 255);
  if (!length) {
    result.Error("file_access");
    return;
  }
  std::wstring proposed(filename, length);
  for (auto& character : proposed) {
    if (character < L' ' || std::wcschr(L"<>:\"/\\|?*", character)) {
      character = L'_';
    }
  }
  const auto last = proposed.find_last_not_of(L" .");
  if (last == std::wstring::npos) {
    proposed = L"attachment";
  } else {
    proposed.resize(last + 1);
  }
  std::string path;
#ifdef KEELUNE_HEADLESS_INTEGRATION
  const auto* synthetic = StringArgument(arguments, "syntheticTarget");
  if (!synthetic || synthetic->empty()) {
    result.Error("file_access");
    return;
  }
  path = *synthetic;
#else
  ChooseFile(owner, result, &proposed, &path, false);
#endif
  if (path.empty()) return;
  uint64_t registration = 0;
  if (open(host, session, epoch, reinterpret_cast<const uint8_t*>(path.data()),
           path.size(), &registration) != KL_OK) {
    result.Error("file_access");
    return;
  }
  result.Success(Value(flutter::EncodableMap{
      {Value("host"), Value(static_cast<int64_t>(host))},
      {Value("handle"), Value(static_cast<int64_t>(session))},
      {Value("epoch"), Value(static_cast<int64_t>(epoch))},
      {Value("registration"), Value(static_cast<int64_t>(registration))}}));
}

struct CreationTarget {
  uint64_t host;
  uint64_t registration;
  std::string path;
  Value selection;
};

Value CreationScope(const CreationTarget& target, const std::string& attempt) {
  return Value(flutter::EncodableMap{
      {Value("host"), Value(static_cast<int64_t>(target.host))},
      {Value("registration"), Value(static_cast<int64_t>(target.registration))},
      {Value("selection"), target.selection},
      {Value("ticket"), Value(attempt)}});
}

struct WebsiteLaunch {
  HWND owner;
  uint64_t host;
  KlSessionToken token;
  decltype(&kl_session_revision) revision;
};

uint32_t LaunchWebsite(void* raw, const uint8_t* bytes, size_t size, uint64_t revision) noexcept {
  if (!bytes || !size || size > KL_FIELD_VALUE_MAX_UTF8_BYTES ||
      std::memchr(bytes, 0, size)) return KL_INVALID_ARGUMENT;
  auto& request = *static_cast<WebsiteLaunch*>(raw);
  const auto* text = reinterpret_cast<const char*>(bytes);
  if (!(size > 7 && std::memcmp(text, "http://", 7) == 0) &&
      !(size > 8 && std::memcmp(text, "https://", 8) == 0)) return KL_INVALID_ARGUMENT;
  wchar_t url[KL_FIELD_VALUE_MAX_UTF8_BYTES + 1]{};
  const int length = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text,
      static_cast<int>(size), url, KL_FIELD_VALUE_MAX_UTF8_BYTES);
  if (!length) return KL_INVALID_ARGUMENT;
  uint64_t current = 0;
  auto status = request.revision(request.host, request.token, &current);
  if (status == KL_OK) {
    if (current != revision) {
      status = KL_CONFLICT;
    } else if (reinterpret_cast<INT_PTR>(ShellExecuteW(
        request.owner, L"open", url, nullptr, nullptr, SW_SHOWNORMAL)) <= 32) {
      status = KL_STORAGE_UNAVAILABLE;
    }
  }
  SecureZeroMemory(url, sizeof(url));
  return status;
}

bool OpenWebsite(HWND owner, const Value* arguments) {
  const auto* parameters = arguments ? std::get_if<flutter::EncodableMap>(arguments) : nullptr;
  if (!parameters || parameters->size() != 4) return false;
  const auto host = ReadIntegerArgument(arguments, "host");
  const KlSessionToken token{ReadIntegerArgument(arguments, "handle"),
                             ReadIntegerArgument(arguments, "epoch")};
  const auto ticket = ReadIntegerArgument(arguments, "ticket");
  if (!host || !token.handle || !token.epoch || !ticket) return false;
  const auto dll = GetModuleHandleW(L"vault_native.dll");
  if (!dll) return false;
  const auto consume = reinterpret_cast<decltype(&kl_website_consume)>(
      GetProcAddress(dll, "kl_website_consume"));
  const auto revision = reinterpret_cast<decltype(&kl_session_revision)>(
      GetProcAddress(dll, "kl_session_revision"));
  WebsiteLaunch request{owner, host, token, revision};
  return consume && revision &&
      consume(host, token, ticket, LaunchWebsite, &request) == KL_OK;
}

struct Clipboard {
  static constexpr UINT_PTR kTimer = 0x4b4c;
  DWORD sequence = 0;
  uint64_t copied_at = 0;
  uint64_t lifetime = 0;

  uint64_t Remaining() const {
    const auto elapsed = (GetTickCount64() - copied_at) / 1000;
    return lifetime > elapsed ? lifetime - elapsed : 0;
  }

  Value Notice() const {
    if (!sequence || GetClipboardSequenceNumber() != sequence) return Value();
    return Value(static_cast<int64_t>(Remaining()));
  }

  bool Clear(HWND owner) {
    if (sequence && GetClipboardSequenceNumber() == sequence) {
      // Once withdrawn, a busy clipboard must be retried at the next tick.
      lifetime = 0;
      if (!OpenClipboard(owner)) return false;
      const bool cleared = GetClipboardSequenceNumber() != sequence || EmptyClipboard();
      CloseClipboard();
      if (!cleared) return false;
    }
    sequence = 0;
    KillTimer(owner, kTimer);
    return true;
  }

  bool HandleWindowEvent(HWND owner, UINT message, WPARAM event) {
    if (message == WM_TIMER && event == kTimer) {
      if (!Remaining() || GetClipboardSequenceNumber() != sequence) Clear(owner);
      return true;
    }
    if ((message == WM_WTSSESSION_CHANGE &&
         (event == WTS_SESSION_LOCK || event == WTS_CONSOLE_DISCONNECT ||
          event == WTS_REMOTE_DISCONNECT || event == WTS_SESSION_LOGOFF)) ||
        (message == WM_POWERBROADCAST && event == PBT_APMSUSPEND) ||
        (message == WM_ENDSESSION && event != FALSE) || message == WM_DESTROY) {
      Clear(owner);
    }
    return false;
  }

  static bool Publish(UINT format, const void* data, size_t size) {
    if (!format) return false;
    HGLOBAL memory = GlobalAlloc(GMEM_MOVEABLE, size);
    if (!memory) return false;
    void* target = GlobalLock(memory);
    if (target) {
      std::memcpy(target, data, size);
      GlobalUnlock(memory);
      if (SetClipboardData(format, memory)) return true;
      if (void* wipe = GlobalLock(memory)) {
        SecureZeroMemory(wipe, size);
        GlobalUnlock(memory);
      }
    }
    GlobalFree(memory);
    return false;
  }

  bool Copy(HWND owner, const Value* arguments) {
    const auto* value = Argument(arguments, "text");
    const auto* text = value ? std::get_if<std::string>(value) : nullptr;
    if (!text || text->empty() || text->size() > INT_MAX ||
        text->find('\0') != std::string::npos) return false;
    const int count = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
        text->data(), static_cast<int>(text->size()), nullptr, 0);
    if (!count) return false;
    std::wstring wide(static_cast<size_t>(count), L'\0');
    MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text->data(),
        static_cast<int>(text->size()), wide.data(), count);
    bool copied = false;
    if (OpenClipboard(owner)) {
      const auto now = static_cast<uint64_t>(std::time(nullptr));
      const auto start = ReadIntegerArgument(arguments, "notBeforeUnixSeconds");
      const auto end = ReadIntegerArgument(arguments, "notAfterUnixSeconds");
      if ((!start || now >= start) && now < end &&
          SetTimer(owner, kTimer, 250, nullptr)) {
        if (EmptyClipboard()) {
          const DWORD disabled = 0;
          copied = Publish(RegisterClipboardFormatW(L"CanIncludeInClipboardHistory"),
                           &disabled, sizeof(disabled)) &&
              Publish(RegisterClipboardFormatW(L"CanUploadToCloudClipboard"),
                      &disabled, sizeof(disabled)) &&
              Publish(CF_UNICODETEXT, wide.c_str(), (wide.size() + 1) * sizeof(wchar_t));
          if (!copied) EmptyClipboard();
          sequence = copied ? GetClipboardSequenceNumber() : 0;
          copied_at = GetTickCount64();
          lifetime = end - now;
        }
        if (!sequence) KillTimer(owner, kTimer);
      }
      CloseClipboard();
    }
    SecureZeroMemory(wide.data(), wide.size() * sizeof(wchar_t));
    return copied;
  }
};
}  // namespace

std::function<bool(UINT, WPARAM)> RegisterWindowsVaultMethods(
    flutter::BinaryMessenger* messenger, HWND owner) {
  flutter::MethodChannel<Value> channel(
      messenger, "dev.keeplune/windows", &flutter::StandardMethodCodec::GetInstance());
  flutter::MethodChannel<Value> content(
      messenger, "dev.keeplune/content", &flutter::StandardMethodCodec::GetInstance());
  auto clipboard = std::make_shared<Clipboard>();
  content.SetMethodCallHandler(
      [owner, clipboard](const auto& call, auto result) {
        if (call.method_name() == "copySensitiveText") {
          result->Success(Value(clipboard->Copy(owner, call.arguments())));
        } else if (call.method_name() == "clearSensitiveClipboard") {
          result->Success(Value(clipboard->Clear(owner)));
        } else if (call.method_name() == "clipboardNoticeSeconds") {
          result->Success(clipboard->Notice());
        } else if (call.method_name() == "selectTotpQrImage") {
          SelectQrImage(owner, *result);
        } else if (call.method_name() == "pasteTotpQrImage") {
#ifdef KEELUNE_HEADLESS_INTEGRATION
          result->Error("qr_image");
#else
          PasteQrImage(owner, *result);
#endif
        } else if (call.method_name() == "openPreparedWebsite") {
          result->Success(Value(OpenWebsite(owner, call.arguments())));
        } else {
          result->NotImplemented();
        }
      });
  channel.SetMethodCallHandler([owner, targets = std::make_shared<std::map<std::string, CreationTarget>>()](const auto& call, auto result) {
    if (call.method_name() == "chooseVault") {
      ChooseFile(owner, *result);
    } else if (call.method_name() == "readBackupLocation" ||
               call.method_name() == "chooseBackupLocation" ||
               call.method_name() == "useDefaultBackupLocation") {
#ifdef KEELUNE_HEADLESS_INTEGRATION
      const auto* test_root = StringArgument(call.arguments(), "syntheticRoot");
      if (!test_root || test_root->empty()) {
        result->Error("file_access");
        return;
      }
      BackupLocation(owner, call.method_name(), *result, std::filesystem::u8path(*test_root),
                     StringArgument(call.arguments(), "syntheticTarget"));
#else
      BackupLocation(owner, call.method_name(), *result, AppDirectory(), nullptr);
#endif
    } else if (call.method_name() == "prepareAttachmentExportScope" ||
               call.method_name() == "closeAttachmentExportScope") {
      AttachmentScope(owner, call.arguments(),
                      call.method_name() == "prepareAttachmentExportScope", *result);
    } else if (call.method_name() == "prepareCreationScope") {
      const auto* value = Argument(call.arguments(), "filename");
      const auto* name = value ? std::get_if<std::string>(value) : nullptr;
      if (!name || name->empty() || name->size() > 255 ||
          name->find_first_of("/\\:") != std::string::npos ||
          name->find('\0') != std::string::npos) {
        result->Error("file_access");
        return;
      }
      wchar_t proposed[256]{};
      const int length = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
          name->data(), static_cast<int>(name->size()), proposed, 255);
      if (!length) {
        result->Error("file_access");
        return;
      }
      const std::wstring filename(proposed, length);
      const auto host = ReadIntegerArgument(call.arguments(), "host");
      const auto* attempt = StringArgument(call.arguments(), "attempt");
      if (!host || !attempt || attempt->empty() || targets->count(*attempt)) {
        result->Error("file_access");
        return;
      }
      std::string path;
#ifdef KEELUNE_HEADLESS_INTEGRATION
      const auto* synthetic = StringArgument(call.arguments(), "syntheticTarget");
      if (!synthetic || synthetic->empty()) {
        result->Error("file_access");
        return;
      }
      path = *synthetic;
#else
      ChooseFile(owner, *result, &filename, &path);
#endif
      if (path.empty()) return;
      const auto dll = GetModuleHandleW(L"vault_native.dll");
      const auto open = dll ? reinterpret_cast<decltype(&kl_windows_creation_register)>(
          GetProcAddress(dll, "kl_windows_creation_register")) : nullptr;
      uint64_t registration = 0;
      if (!open || open(host, reinterpret_cast<const uint8_t*>(path.data()),
                       path.size(), &registration) != KL_OK) {
        result->Error("file_access");
        return;
      }
      const auto* selection = StringArgument(call.arguments(), "selection");
      auto inserted = targets->emplace(*attempt, CreationTarget{
          host, registration, std::move(path), selection ? Value(*selection) : Value()});
      result->Success(CreationScope(inserted.first->second, *attempt));
    } else if (call.method_name() == "renewCreationScope" ||
               call.method_name() == "activateCreatedVault" ||
               call.method_name() == "endCreationScope") {
      const auto* attempt = StringArgument(call.arguments(), "attempt");
      auto target = attempt ? targets->find(*attempt) : targets->end();
      const auto dll = GetModuleHandleW(L"vault_native.dll");
      if (call.method_name() == "endCreationScope") {
        if (target == targets->end()) {
          result->Success(Value(false));
          return;
        }
        const auto close = dll ? reinterpret_cast<decltype(&kl_windows_creation_release)>(
            GetProcAddress(dll, "kl_windows_creation_release")) : nullptr;
        const auto status = close ? close(target->second.host, target->second.registration)
                                  : KL_STORAGE_UNAVAILABLE;
        if (status == KL_OK || status == KL_INVALID_HANDLE) {
          targets->erase(target);
          result->Success(Value(status == KL_OK));
          return;
        }
      } else if (target != targets->end()) {
        const auto& selected = target->second;
        const auto host = ReadIntegerArgument(call.arguments(), "host");
        const auto request = ReadIntegerArgument(call.arguments(), "request");
        if (host == selected.host && request == selected.registration) {
          if (call.method_name() == "renewCreationScope") {
            result->Success(CreationScope(selected, *attempt));
            return;
          }
          const auto verify = dll ? reinterpret_cast<decltype(&kl_windows_creation_verify)>(
              GetProcAddress(dll, "kl_windows_creation_verify")) : nullptr;
          const auto registration = ReadIntegerArgument(call.arguments(), "registration");
          uint8_t verified = 0;
          if (verify && registration == selected.registration &&
              verify(host, request, registration, &verified) == KL_OK && verified == 1) {
            const auto basename = std::filesystem::u8path(selected.path).filename();
            result->Success(Value(flutter::EncodableMap{
                {Value("selection"), Value(selected.path)},
                {Value("name"), Value(Utf8FromUtf16(basename.c_str()))}}));
            return;
          }
        }
      }
      result->Error("file_access");
    } else if (call.method_name() == "prepareQuickUnlockContext") {
#ifdef KEELUNE_HEADLESS_INTEGRATION
      result->Success(Value(false));
#else
      const auto host = ReadIntegerArgument(call.arguments(), "host");
      const auto source = ReadIntegerArgument(call.arguments(), "source");
      const auto* selection = StringArgument(call.arguments(), "id");
      const auto root = AppDirectory();
      const auto dll = GetModuleHandleW(L"vault_native.dll");
      if (!host || !source || !selection || selection->empty() || root.empty() || !dll) {
        result->Error("file_access");
        return;
      }
      const auto attach = reinterpret_cast<decltype(&kl_windows_quick_source_attach)>(
          GetProcAddress(dll, "kl_windows_quick_source_attach"));
      KlProtectedKeychainCallbacks callbacks{};
      if (!attach || !CreateWindowsHelloCallbacks(owner, &callbacks)) {
        result->Error("quick_unlock");
        return;
      }
      const auto directory = root / L"QuickUnlock";
      const auto private_directory = [](const std::filesystem::path& path) {
        std::error_code error;
        std::filesystem::create_directory(path, error);
        if (error) return false;
        const auto flags = GetFileAttributesW(path.c_str());
        return flags != INVALID_FILE_ATTRIBUTES && (flags & FILE_ATTRIBUTE_DIRECTORY) &&
            !(flags & FILE_ATTRIBUTE_REPARSE_POINT);
      };
      const bool prepared = private_directory(root) &&
          private_directory(directory) &&
          private_directory(directory / L"Journal") &&
          private_directory(directory / L"Configuration");
      const auto path = Utf8FromUtf16(directory.c_str());
      const auto status = !prepared || path.empty() ? KL_STORAGE_UNAVAILABLE
          : attach(host, source, reinterpret_cast<const uint8_t*>(selection->data()),
                   selection->size(), reinterpret_cast<const uint8_t*>(path.data()),
                   path.size(), &callbacks);
      callbacks.release(callbacks.context);
      if (status == KL_OK) {
        result->Success(Value(WindowsHelloAvailable()));
      } else {
        result->Error(status == KL_STALE_EPOCH ? "core_4" : "quick_unlock");
      }
#endif
    } else if (call.method_name() == "documentEditingIdentity") {
      const auto* selection = StringArgument(call.arguments(), "id");
      const auto dll = GetModuleHandleW(L"vault_native.dll");
      const auto read = dll
          ? reinterpret_cast<decltype(&kl_windows_document_editing_identity)>(
              GetProcAddress(dll, "kl_windows_document_editing_identity"))
          : nullptr;
      KlWindowsEditingIdentity identity{};
      const auto status = read && selection
          ? read(ReadIntegerArgument(call.arguments(), "host"),
                 ReadIntegerArgument(call.arguments(), "handle"),
                 ReadIntegerArgument(call.arguments(), "epoch"),
                 reinterpret_cast<const uint8_t*>(selection->data()), selection->size(),
                 &identity)
          : KL_STORAGE_UNAVAILABLE;
      if (status != KL_OK) {
        result->Error(status == KL_CONFLICT ? "core_10" : "file_access");
        return;
      }
      result->Success(Value(flutter::EncodableMap{
          {Value("source"), Value(static_cast<int64_t>(identity.source))},
          {Value("writer"), Value(static_cast<int64_t>(identity.writer))},
          {Value("authority"), Value(static_cast<int64_t>(identity.authority))},
      }));
    } else if (call.method_name() == "restoreDisplacedDocument") {
      const auto* selection = StringArgument(call.arguments(), "id");
      const auto dll = GetModuleHandleW(L"vault_native.dll");
      const auto restore = dll
          ? reinterpret_cast<decltype(&kl_windows_restore_displaced_document)>(
              GetProcAddress(dll, "kl_windows_restore_displaced_document"))
          : nullptr;
      if (!restore || !selection) {
        result->NotImplemented();
        return;
      }
      const auto status = restore(reinterpret_cast<const uint8_t*>(selection->data()),
                                  selection->size());
      result->Success(Value(status == KL_OK));
    } else if (call.method_name() == "documentWriteAvailable") {
      const auto* selection = StringArgument(call.arguments(), "id");
      const auto dll = GetModuleHandleW(L"vault_native.dll");
      const auto check = dll
          ? reinterpret_cast<decltype(&kl_windows_document_write_available)>(
              GetProcAddress(dll, "kl_windows_document_write_available"))
          : nullptr;
      uint8_t available = 0;
      if (check && selection) {
        check(reinterpret_cast<const uint8_t*>(selection->data()),
              selection->size(), &available);
      }
      result->Success(Value(available == 1));
    } else if (call.method_name() == "entryMetadataDirectory") {
      MetadataDirectory(*result);
    } else if (call.method_name() == "prepareDocumentRecoveryReadScope" ||
               call.method_name() == "prepareDocumentRecoveryCleanupScope" ||
               call.method_name() == "closeDocumentRecoveryReadScope") {
      RecoveryScope(call.arguments(),
          call.method_name() != "closeDocumentRecoveryReadScope",
          call.method_name() == "prepareDocumentRecoveryCleanupScope", *result);
    } else if (call.method_name() == "stageAttachment") {
      const auto dll = GetModuleHandleW(L"vault_native.dll");
      const auto stage = dll ? reinterpret_cast<decltype(&kl_windows_stage_attachment)>(
          GetProcAddress(dll, "kl_windows_stage_attachment")) : nullptr;
      if (!stage) {
        result->Error("attachment_unavailable");
        return;
      }
      std::string target;
#ifdef KEELUNE_HEADLESS_INTEGRATION
      const auto* synthetic = StringArgument(call.arguments(), "syntheticTarget");
      if (!synthetic || synthetic->empty()) {
        result->Error("attachment_unavailable");
        return;
      }
      target = *synthetic;
#else
      ChooseFile(owner, *result, nullptr, &target, false);
#endif
      if (target.empty()) return;
      uint8_t token[65]{};
      size_t bytes = 0;
      const auto status = stage(
          ReadIntegerArgument(call.arguments(), "host"),
          ReadIntegerArgument(call.arguments(), "writer"),
          ReadIntegerArgument(call.arguments(), "handle"),
          ReadIntegerArgument(call.arguments(), "epoch"),
          ReadIntegerArgument(call.arguments(), "registration"),
          reinterpret_cast<const uint8_t*>(target.data()), target.size(),
          token, sizeof(token), &bytes);
      if (status != KL_OK) {
        result->Error(status == KL_RESOURCE_LIMIT ? "core_9" : "attachment_unavailable");
        return;
      }
      const auto name = std::filesystem::u8path(target).filename();
      result->Success(Value(flutter::EncodableMap{
          {Value("name"), Value(Utf8FromUtf16(name.c_str()))},
          {Value("token"), Value(std::string(reinterpret_cast<const char*>(token)))},
          {Value("bytes"), Value(static_cast<int64_t>(bytes))},
      }));
    } else if (call.method_name() == "prepareDocumentRestoreScope") {
      const auto dll = GetModuleHandleW(L"vault_native.dll");
      const auto host = ReadIntegerArgument(call.arguments(), "host");
      const auto source = ReadIntegerArgument(call.arguments(), "source");
      const auto* selection = StringArgument(call.arguments(), "id");
      if (!dll || !host || !source || !selection || selection->empty()) {
        result->Error("write_unavailable");
        return;
      }
      const auto* path = reinterpret_cast<const uint8_t*>(selection->data());
      uint64_t registration = 0;
      uint32_t status = KL_STORAGE_UNAVAILABLE;
#ifdef KEELUNE_HEADLESS_INTEGRATION
      const auto prepare = reinterpret_cast<decltype(&kl_windows_acceptance_prepare_restore)>(
          GetProcAddress(dll, "kl_windows_acceptance_prepare_restore"));
      if (prepare) status = prepare(host, source, path, selection->size(), &registration);
#else
      const auto prepare = reinterpret_cast<decltype(&kl_windows_prepare_restore)>(
          GetProcAddress(dll, "kl_windows_prepare_restore"));
      const auto root = AppDirectory();
      if (prepare && !root.empty()) {
        std::error_code error;
        std::filesystem::create_directories(root / L"Recovery", error);
        const auto root_path = Utf8FromUtf16(root.c_str());
        if (!error && !root_path.empty()) {
          status = prepare(host, source, path, selection->size(),
              reinterpret_cast<const uint8_t*>(root_path.data()), root_path.size(),
              &registration);
        }
      }
#endif
      if (status == KL_OK) {
        result->Success(Value(static_cast<int64_t>(registration)));
      } else {
        result->Error(status == KL_CONFLICT ? "core_10" : "write_unavailable");
      }
    } else if (call.method_name() == "closeDocumentRestoreScope") {
      const auto dll = GetModuleHandleW(L"vault_native.dll");
      const auto close = dll ? reinterpret_cast<decltype(&kl_windows_close_restore)>(
          GetProcAddress(dll, "kl_windows_close_restore")) : nullptr;
      const auto host = ReadIntegerArgument(call.arguments(), "host");
      const auto registration = ReadIntegerArgument(call.arguments(), "registration");
      const auto status = close ? close(host, registration) : KL_STORAGE_UNAVAILABLE;
      if (status == KL_OK || status == KL_INVALID_HANDLE) {
        result->Success(Value(status == KL_OK));
      } else {
        result->Error("write_unavailable");
      }
    } else if (call.method_name() == "readPreferences") {
      // Windows has no legacy preference store.
      result->Success();
    } else if (call.method_name() == "saveScopeIdentity" ||
               call.method_name() == "refreshSavedLocation") {
      SaveScope(call.arguments(), call.method_name() == "refreshSavedLocation", *result);
    } else {
      result->NotImplemented();
    }
  });
  return [owner, clipboard](UINT message, WPARAM event) {
    return clipboard->HandleWindowEvent(owner, message, event);
  };
}
