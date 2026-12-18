#include "file_store.h"

#include <knownfolders.h>
#include <shellapi.h>
#include <shlobj.h>
#include <shlwapi.h>
#include <shobjidl.h>
#include <wincrypt.h>

#include <algorithm>
#include <atomic>
#include <cstdio>
#include <functional>

#include "utils.h"

namespace keeva::win {

namespace {

std::atomic<uint64_t> g_temp_counter{1};

struct UniqueHandle {
  HANDLE handle = INVALID_HANDLE_VALUE;
  ~UniqueHandle() { Close(); }
  UniqueHandle() = default;
  explicit UniqueHandle(HANDLE h) : handle(h) {}
  UniqueHandle(const UniqueHandle&) = delete;
  UniqueHandle& operator=(const UniqueHandle&) = delete;
  bool valid() const { return handle != INVALID_HANDLE_VALUE && handle != nullptr; }
  void Close() {
    if (valid()) {
      ::CloseHandle(handle);
      handle = INVALID_HANDLE_VALUE;
    }
  }
};

std::string MapWin32FileCode(DWORD err) {
  switch (err) {
    case ERROR_FILE_NOT_FOUND:
    case ERROR_PATH_NOT_FOUND:
    case ERROR_INVALID_DRIVE:
    case ERROR_BAD_NETPATH:
      return "notFound";
    case ERROR_ACCESS_DENIED:
    case ERROR_SHARING_VIOLATION:
    case ERROR_LOCK_VIOLATION:
    case ERROR_WRITE_PROTECT:
      return "permissionDenied";
    case ERROR_FILE_EXISTS:
    case ERROR_ALREADY_EXISTS:
      return "alreadyExists";
    case ERROR_FILENAME_EXCED_RANGE:
    case ERROR_INVALID_NAME:
      return "invalidReference";
    default:
      return "io";
  }
}

std::wstring ParentDirectory(std::wstring_view path) {
  const size_t slash = path.find_last_of(L"\\/");
  if (slash == std::wstring_view::npos) {
    return L"";
  }
  if (slash == 2 && path.size() >= 3 && path[1] == L':') {
    return std::wstring(path.substr(0, 3));
  }
  return std::wstring(path.substr(0, slash));
}

std::wstring FileNamePart(std::wstring_view path) {
  const size_t slash = path.find_last_of(L"\\/");
  if (slash == std::wstring_view::npos) {
    return std::wstring(path);
  }
  return std::wstring(path.substr(slash + 1));
}

std::string HexBytes(const uint8_t* data, size_t len) {
  static constexpr char kHex[] = "0123456789abcdef";
  std::string out;
  out.reserve(len * 2);
  for (size_t i = 0; i < len; ++i) {
    out.push_back(kHex[(data[i] >> 4) & 0x0F]);
    out.push_back(kHex[data[i] & 0x0F]);
  }
  return out;
}

std::optional<FileIdentity> QueryHandleFileIdentity(HANDLE handle) {
  FILE_ID_INFO id_info{};
  if (!::GetFileInformationByHandleEx(handle, FileIdInfo, &id_info, sizeof(id_info))) {
    return std::nullopt;
  }
  char vol_buf[17]{};
  std::snprintf(vol_buf, sizeof(vol_buf), "%016llx",
                static_cast<unsigned long long>(id_info.VolumeSerialNumber));
  const std::string file_hex = HexBytes(id_info.FileId.Identifier, sizeof(id_info.FileId.Identifier));
  return FileIdentity{"win32-file-id", std::string(vol_buf) + "-" + file_hex};
}

std::optional<bool> ProbeWritable(std::wstring_view path, DWORD attrs) {
  if ((attrs & FILE_ATTRIBUTE_READONLY) != 0) {
    return false;
  }
  std::wstring owned(path);
  UniqueHandle probe(::CreateFileW(
      owned.c_str(), FILE_WRITE_DATA,
      FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING,
      FILE_ATTRIBUTE_NORMAL, nullptr));
  if (probe.valid()) {
    return true;
  }
  const DWORD err = ::GetLastError();
  if (err == ERROR_ACCESS_DENIED || err == ERROR_WRITE_PROTECT) {
    return false;
  }
  return std::nullopt;
}

bool WriteAllToHandle(HANDLE handle, const std::vector<uint8_t>& bytes, DWORD* out_err) {
  size_t offset = 0;
  while (offset < bytes.size()) {
    const size_t remaining = bytes.size() - offset;
    const DWORD chunk = static_cast<DWORD>(remaining > 0x100000 ? 0x100000 : remaining);
    DWORD written = 0;
    if (!::WriteFile(handle, bytes.data() + offset, chunk, &written, nullptr) || written == 0) {
      *out_err = ::GetLastError();
      return false;
    }
    offset += written;
  }
  if (!::FlushFileBuffers(handle)) {
    *out_err = ::GetLastError();
    return false;
  }
  return true;
}

std::wstring LowercaseWide(std::wstring text) {
  if (!text.empty()) {
    ::CharLowerBuffW(text.data(), static_cast<DWORD>(text.size()));
  }
  return text;
}

std::optional<FileIdentity> ComputeDestinationIdentity(std::wstring_view target) {
  const std::wstring parent = ParentDirectory(target);
  const std::wstring name = LowercaseWide(FileNamePart(target));
  if (parent.empty() || name.empty()) {
    return std::nullopt;
  }
  auto name_utf8 = Utf8FromUtf16(name);
  if (!name_utf8) {
    return std::nullopt;
  }
  UniqueHandle dir(::CreateFileW(
      parent.c_str(), 0, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr,
      OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, nullptr));
  if (!dir.valid()) {
    return std::nullopt;
  }
  FILE_ID_INFO id_info{};
  if (!::GetFileInformationByHandleEx(dir.handle, FileIdInfo, &id_info, sizeof(id_info))) {
    return std::nullopt;
  }
  const std::string dir_hex = HexBytes(id_info.FileId.Identifier, sizeof(id_info.FileId.Identifier));
  char vol_buf[17]{};
  std::snprintf(vol_buf, sizeof(vol_buf), "%016llx",
                static_cast<unsigned long long>(id_info.VolumeSerialNumber));
  return FileIdentity{
      "win32-dest",
      std::string(vol_buf) + ":" + dir_hex + ":" + *name_utf8,
  };
}

std::vector<std::wstring> BuildExtensionPatterns(const std::vector<std::string>& extensions) {
  std::vector<std::wstring> out;
  for (const auto& ext : extensions) {
    if (ext.empty()) {
      continue;
    }
    auto wide = Utf16FromUtf8(ext);
    if (!wide || wide->empty()) {
      continue;
    }
    if ((*wide)[0] == L'.') {
      out.push_back(L"*" + *wide);
    } else {
      out.push_back(L"*." + *wide);
    }
  }
  return out;
}

std::wstring JoinPatterns(const std::vector<std::wstring>& patterns) {
  std::wstring joined;
  for (size_t i = 0; i < patterns.size(); ++i) {
    if (i > 0) {
      joined += L";";
    }
    joined += patterns[i];
  }
  return joined;
}

void ApplyDialogFilters(IFileDialog* dialog, const std::vector<std::string>& extensions) {
  const auto patterns = BuildExtensionPatterns(extensions);
  if (patterns.empty()) {
    return;
  }
  const std::wstring joined = JoinPatterns(patterns);
  const COMDLG_FILTERSPEC specs[2] = {
      {L"KeePass / Key Files", joined.c_str()},
      {L"All Files", L"*.*"},
  };
  dialog->SetFileTypes(2, specs);
  dialog->SetFileTypeIndex(1);
}

}  // namespace

FileResult<std::string> ApplicationSupportDirectory() {
  PWSTR raw_path = nullptr;
  const HRESULT hr = ::SHGetKnownFolderPath(FOLDERID_LocalAppData, KF_FLAG_CREATE, nullptr, &raw_path);
  CoTaskMemGuard releaser{raw_path};
  if (FAILED(hr) || raw_path == nullptr) {
    return FileResult<std::string>::Err("io", HResultError(hr));
  }
  std::wstring dir(raw_path);
  if (!dir.empty() && dir.back() != L'\\') {
    dir.push_back(L'\\');
  }
  dir += L"Keeva";
  if (!::CreateDirectoryW(dir.c_str(), nullptr)) {
    const DWORD err = ::GetLastError();
    if (err != ERROR_ALREADY_EXISTS) {
      return FileResult<std::string>::Err(MapWin32FileCode(err), Win32Error(err));
    }
  }
  const DWORD attrs = ::GetFileAttributesW(dir.c_str());
  if (attrs == INVALID_FILE_ATTRIBUTES || (attrs & FILE_ATTRIBUTE_DIRECTORY) == 0) {
    return FileResult<std::string>::Err("io", Win32Error(::GetLastError()));
  }
  auto utf8 = Utf8FromUtf16(dir);
  if (!utf8) {
    return FileResult<std::string>::Err("io");
  }
  return FileResult<std::string>::Ok(std::move(*utf8));
}

FileResult<std::string> EncodePathReference(std::wstring_view path) {
  if (path.empty() || path.find(L'\0') != std::wstring_view::npos) {
    return FileResult<std::string>::Err("invalidReference");
  }
  auto utf8 = Utf8FromUtf16(path);
  if (!utf8 || utf8->empty()) {
    return FileResult<std::string>::Err("invalidReference");
  }
  DWORD chars = 0;
  const DWORD flags = CRYPT_STRING_BASE64 | CRYPT_STRING_NOCRLF;
  if (!::CryptBinaryToStringA(
          reinterpret_cast<const BYTE*>(utf8->data()), static_cast<DWORD>(utf8->size()), flags,
          nullptr, &chars) ||
      chars == 0) {
    return FileResult<std::string>::Err("io", Win32Error(::GetLastError()));
  }
  std::string encoded(chars, '\0');
  if (!::CryptBinaryToStringA(
          reinterpret_cast<const BYTE*>(utf8->data()), static_cast<DWORD>(utf8->size()), flags,
          encoded.data(), &chars)) {
    return FileResult<std::string>::Err("io", Win32Error(::GetLastError()));
  }
  while (!encoded.empty() && encoded.back() == '\0') {
    encoded.pop_back();
  }
  return FileResult<std::string>::Ok(std::move(encoded));
}

FileResult<std::wstring> DecodePathReference(std::string_view reference) {
  if (reference.empty() || reference.size() > static_cast<size_t>(INT_MAX)) {
    return FileResult<std::wstring>::Err("invalidReference");
  }
  DWORD byte_count = 0;
  if (!::CryptStringToBinaryA(
          reference.data(), static_cast<DWORD>(reference.size()), CRYPT_STRING_BASE64, nullptr,
          &byte_count, nullptr, nullptr) ||
      byte_count == 0) {
    return FileResult<std::wstring>::Err("invalidReference");
  }
  std::string utf8(byte_count, '\0');
  if (!::CryptStringToBinaryA(
          reference.data(), static_cast<DWORD>(reference.size()), CRYPT_STRING_BASE64,
          reinterpret_cast<BYTE*>(utf8.data()), &byte_count, nullptr, nullptr)) {
    return FileResult<std::wstring>::Err("invalidReference");
  }
  utf8.resize(byte_count);
  auto wide = Utf16FromUtf8(utf8);
  SecureWipe(utf8);
  if (!wide || wide->empty() || wide->find(L'\0') != std::wstring::npos) {
    return FileResult<std::wstring>::Err("invalidReference");
  }
  return FileResult<std::wstring>::Ok(std::move(*wide));
}

FileResult<FileReferenceInfo> DescribePathReference(std::wstring_view path) {
  auto encoded = EncodePathReference(path);
  if (!encoded.ok()) {
    return FileResult<FileReferenceInfo>::Err(encoded.error->code, encoded.error->system);
  }
  const std::wstring name_w = FileNamePart(path);
  const std::wstring dir_w = ParentDirectory(path);
  auto name_utf8 = Utf8FromUtf16(name_w);
  auto dir_utf8 = Utf8FromUtf16(dir_w);
  if (!name_utf8 || !dir_utf8) {
    return FileResult<FileReferenceInfo>::Err("invalidReference");
  }
  std::wstring owned(path);
  const DWORD attrs = ::GetFileAttributesW(owned.c_str());
  std::optional<bool> writable;
  if (attrs != INVALID_FILE_ATTRIBUTES && (attrs & FILE_ATTRIBUTE_DIRECTORY) == 0) {
    writable = ProbeWritable(path, attrs);
  }
  return FileResult<FileReferenceInfo>::Ok(FileReferenceInfo{
      std::move(*encoded.value),
      std::move(*name_utf8),
      std::move(*dir_utf8),
      writable,
  });
}

FileResult<std::string> DroppedFileHandles::RegisterDrop(std::wstring path) {
  if (path.empty()) {
    return FileResult<std::string>::Err("invalidReference");
  }
  const DWORD attrs = ::GetFileAttributesW(path.c_str());
  if (attrs == INVALID_FILE_ATTRIBUTES) {
    const DWORD err = ::GetLastError();
    return FileResult<std::string>::Err(MapWin32FileCode(err), Win32Error(err));
  }
  if ((attrs & FILE_ATTRIBUTE_DIRECTORY) != 0) {
    return FileResult<std::string>::Err("permissionDenied");
  }
  std::lock_guard<std::mutex> guard(mutex_);
  const std::string id = "drop-" + std::to_string(next_id_++);
  pending_.emplace(id, std::move(path));
  return FileResult<std::string>::Ok(id);
}

FileResult<std::wstring> DroppedFileHandles::TakeDrop(std::string_view handle) {
  std::lock_guard<std::mutex> guard(mutex_);
  auto it = pending_.find(std::string(handle));
  if (it == pending_.end()) {
    return FileResult<std::wstring>::Err("notFound");
  }
  std::wstring path = std::move(it->second);
  pending_.erase(it);
  return FileResult<std::wstring>::Ok(std::move(path));
}

void DroppedFileHandles::DiscardDrop(std::string_view handle) {
  std::lock_guard<std::mutex> guard(mutex_);
  pending_.erase(std::string(handle));
}

FileResult<SaveGrantInfo> SaveGrantStore::CreateGrant(std::wstring target_path) {
  if (target_path.empty()) {
    return FileResult<SaveGrantInfo>::Err("invalidReference");
  }
  const DWORD attrs = ::GetFileAttributesW(target_path.c_str());
  if (attrs != INVALID_FILE_ATTRIBUTES) {
    return FileResult<SaveGrantInfo>::Err("alreadyExists");
  }
  const DWORD err = ::GetLastError();
  if (err != ERROR_FILE_NOT_FOUND) {
    return FileResult<SaveGrantInfo>::Err(MapWin32FileCode(err), Win32Error(err));
  }
  const std::wstring name_w = FileNamePart(target_path);
  const std::wstring dir_w = ParentDirectory(target_path);
  auto name_utf8 = Utf8FromUtf16(name_w);
  auto dir_utf8 = Utf8FromUtf16(dir_w);
  if (!name_utf8 || !dir_utf8) {
    return FileResult<SaveGrantInfo>::Err("invalidReference");
  }
  auto dest_id = ComputeDestinationIdentity(target_path);
  std::lock_guard<std::mutex> guard(mutex_);
  const std::string token = "grant-" + std::to_string(next_id_++);
  grants_.emplace(token, std::move(target_path));
  return FileResult<SaveGrantInfo>::Ok(SaveGrantInfo{
      token,
      std::move(*name_utf8),
      std::move(*dir_utf8),
      std::move(dest_id),
  });
}

FileResult<std::wstring> SaveGrantStore::TakeGrant(std::string_view token) {
  std::lock_guard<std::mutex> guard(mutex_);
  auto it = grants_.find(std::string(token));
  if (it == grants_.end()) {
    return FileResult<std::wstring>::Err("notFound");
  }
  std::wstring target = std::move(it->second);
  grants_.erase(it);
  return FileResult<std::wstring>::Ok(std::move(target));
}

void SaveGrantStore::DiscardGrant(std::string_view token) {
  std::lock_guard<std::mutex> guard(mutex_);
  grants_.erase(std::string(token));
}

FileResult<FileReadInfo> ReadBoundedFile(std::string_view reference, int64_t max_bytes) {
  if (max_bytes < 0) {
    return FileResult<FileReadInfo>::Err("io");
  }
  auto decoded = DecodePathReference(reference);
  if (!decoded.ok()) {
    return FileResult<FileReadInfo>::Err(decoded.error->code, decoded.error->system);
  }
  const std::wstring& path = *decoded.value;
  UniqueHandle handle(::CreateFileW(
      path.c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
      nullptr, OPEN_EXISTING, FILE_FLAG_SEQUENTIAL_SCAN, nullptr));
  if (!handle.valid()) {
    const DWORD err = ::GetLastError();
    return FileResult<FileReadInfo>::Err(MapWin32FileCode(err), Win32Error(err));
  }
  BY_HANDLE_FILE_INFORMATION info{};
  if (!::GetFileInformationByHandle(handle.handle, &info)) {
    const DWORD err = ::GetLastError();
    return FileResult<FileReadInfo>::Err(MapWin32FileCode(err), Win32Error(err));
  }
  if ((info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) {
    return FileResult<FileReadInfo>::Err("permissionDenied");
  }
  LARGE_INTEGER size{};
  if (!::GetFileSizeEx(handle.handle, &size)) {
    const DWORD err = ::GetLastError();
    return FileResult<FileReadInfo>::Err(MapWin32FileCode(err), Win32Error(err));
  }
  if (size.QuadPart < 0 || size.QuadPart > max_bytes) {
    return FileResult<FileReadInfo>::Err("tooLarge");
  }
  auto identity = QueryHandleFileIdentity(handle.handle);
  auto writable = ProbeWritable(path, info.dwFileAttributes);

  std::vector<uint8_t> bytes;
  const uint64_t initial_reserve =
      std::min<uint64_t>(static_cast<uint64_t>(size.QuadPart), 1024ULL * 1024ULL);
  bytes.reserve(static_cast<size_t>(initial_reserve));
  std::vector<uint8_t> chunk(64 * 1024);
  const uint64_t limit_u64 = static_cast<uint64_t>(max_bytes);
  for (;;) {
    const uint64_t remaining = limit_u64 - static_cast<uint64_t>(bytes.size());
    const DWORD to_read =
        remaining < chunk.size() ? static_cast<DWORD>(remaining + 1) : static_cast<DWORD>(chunk.size());
    DWORD read_count = 0;
    if (!::ReadFile(handle.handle, chunk.data(), to_read, &read_count, nullptr)) {
      const DWORD err = ::GetLastError();
      SecureWipe(chunk);
      SecureWipe(bytes);
      return FileResult<FileReadInfo>::Err(MapWin32FileCode(err), Win32Error(err));
    }
    if (read_count == 0) {
      break;
    }
    if (static_cast<uint64_t>(read_count) > remaining) {
      SecureWipe(chunk);
      SecureWipe(bytes);
      return FileResult<FileReadInfo>::Err("tooLarge");
    }
    bytes.insert(bytes.end(), chunk.begin(), chunk.begin() + read_count);
  }
  SecureWipe(chunk);
  return FileResult<FileReadInfo>::Ok(FileReadInfo{
      std::move(bytes),
      std::move(identity),
      writable,
  });
}

FileResult<CreatedFileInfo> WriteExclusiveNewFile(
    SaveGrantStore& grants, std::string_view token, const std::vector<uint8_t>& bytes) {
  auto target = grants.TakeGrant(token);
  if (!target.ok()) {
    return FileResult<CreatedFileInfo>::Err(target.error->code, target.error->system);
  }
  UniqueHandle handle(::CreateFileW(
      target.value->c_str(), GENERIC_WRITE | GENERIC_READ, 0, nullptr, CREATE_NEW,
      FILE_ATTRIBUTE_NORMAL, nullptr));
  if (!handle.valid()) {
    const DWORD err = ::GetLastError();
    return FileResult<CreatedFileInfo>::Err(MapWin32FileCode(err), Win32Error(err));
  }
  DWORD write_err = 0;
  if (!WriteAllToHandle(handle.handle, bytes, &write_err)) {
    return FileResult<CreatedFileInfo>::Err("outcomeUncertain", Win32Error(write_err));
  }
  auto identity = QueryHandleFileIdentity(handle.handle);
  handle.Close();
  if (!identity) {
    return FileResult<CreatedFileInfo>::Err("outcomeUncertain", Win32Error(::GetLastError()));
  }
  auto ref_info = DescribePathReference(*target.value);
  if (!ref_info.ok()) {
    return FileResult<CreatedFileInfo>::Err("outcomeUncertain");
  }
  return FileResult<CreatedFileInfo>::Ok(CreatedFileInfo{
      std::move(*ref_info.value),
      std::move(identity),
  });
}

FileResult<FileIdentity> AtomicReplaceFile(
    std::string_view reference, const std::vector<uint8_t>& bytes) {
  auto decoded = DecodePathReference(reference);
  if (!decoded.ok()) {
    return FileResult<FileIdentity>::Err(decoded.error->code, decoded.error->system);
  }
  const std::wstring& target = *decoded.value;
  const DWORD attrs = ::GetFileAttributesW(target.c_str());
  if (attrs == INVALID_FILE_ATTRIBUTES) {
    const DWORD err = ::GetLastError();
    return FileResult<FileIdentity>::Err(MapWin32FileCode(err), Win32Error(err));
  }
  if ((attrs & FILE_ATTRIBUTE_DIRECTORY) != 0 ||
      (attrs & FILE_ATTRIBUTE_READONLY) != 0 ||
      (attrs & FILE_ATTRIBUTE_REPARSE_POINT) != 0) {
    return FileResult<FileIdentity>::Err("permissionDenied");
  }

  const uint64_t seq = g_temp_counter.fetch_add(1, std::memory_order_relaxed);
  const std::wstring temp = target + L".keeva-tmp-" + std::to_wstring(::GetCurrentProcessId()) +
                            L"-" + std::to_wstring(seq);
  {
    UniqueHandle temp_handle(::CreateFileW(
        temp.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_NEW,
        FILE_ATTRIBUTE_NORMAL, nullptr));
    if (!temp_handle.valid()) {
      const DWORD err = ::GetLastError();
      return FileResult<FileIdentity>::Err(MapWin32FileCode(err), Win32Error(err));
    }
    DWORD write_err = 0;
    if (!WriteAllToHandle(temp_handle.handle, bytes, &write_err)) {
      temp_handle.Close();
      ::DeleteFileW(temp.c_str());
      return FileResult<FileIdentity>::Err(MapWin32FileCode(write_err), Win32Error(write_err));
    }
  }

  if (!::ReplaceFileW(
          target.c_str(), temp.c_str(), nullptr, REPLACEFILE_IGNORE_MERGE_ERRORS, nullptr,
          nullptr)) {
    const DWORD err = ::GetLastError();
    const DWORD temp_attrs = ::GetFileAttributesW(temp.c_str());
    const bool temp_still_present = (temp_attrs != INVALID_FILE_ATTRIBUTES);
    if (!temp_still_present ||
        err == ERROR_UNABLE_TO_REMOVE_REPLACED ||
        err == ERROR_UNABLE_TO_MOVE_REPLACEMENT ||
        err == ERROR_UNABLE_TO_MOVE_REPLACEMENT_2 ||
        err == ERROR_SHARING_VIOLATION) {
      return FileResult<FileIdentity>::Err("outcomeUncertain", Win32Error(err));
    }
    ::DeleteFileW(temp.c_str());
    return FileResult<FileIdentity>::Err(MapWin32FileCode(err), Win32Error(err));
  }

  UniqueHandle reopened(::CreateFileW(
      target.c_str(), GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
      nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr));
  if (!reopened.valid()) {
    return FileResult<FileIdentity>::Err("outcomeUncertain", Win32Error(::GetLastError()));
  }
  auto identity = QueryHandleFileIdentity(reopened.handle);
  if (!identity) {
    return FileResult<FileIdentity>::Err("outcomeUncertain", Win32Error(::GetLastError()));
  }
  return FileResult<FileIdentity>::Ok(std::move(*identity));
}

template <typename DialogInterface>
FileResult<std::optional<std::wstring>> RunFileDialog(
    HWND owner, REFCLSID clsid, DWORD extra_options,
    const std::vector<std::string>& allowed_extensions,
    const std::function<void(DialogInterface*)>& configure) {
  ComScope com;
  if (!com.ok()) {
    return FileResult<std::optional<std::wstring>>::Err("io", HResultError(com.hr));
  }
  ComPtr<DialogInterface> dialog;
  HRESULT hr = ::CoCreateInstance(
      clsid, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&dialog.ptr));
  if (FAILED(hr) || dialog.ptr == nullptr) {
    return FileResult<std::optional<std::wstring>>::Err("io", HResultError(hr));
  }
  DWORD options = 0;
  if (SUCCEEDED(dialog.ptr->GetOptions(&options))) {
    dialog.ptr->SetOptions(options | FOS_FORCEFILESYSTEM | FOS_NOCHANGEDIR | extra_options);
  }
  ApplyDialogFilters(dialog.ptr, allowed_extensions);
  if (configure) {
    configure(dialog.ptr);
  }

  hr = dialog.ptr->Show(owner);
  if (hr == HRESULT_FROM_WIN32(ERROR_CANCELLED)) {
    return FileResult<std::optional<std::wstring>>::Ok(std::nullopt);
  }
  if (FAILED(hr)) {
    return FileResult<std::optional<std::wstring>>::Err("io", HResultError(hr));
  }

  ComPtr<IShellItem> item;
  hr = dialog.ptr->GetResult(&item.ptr);
  if (FAILED(hr) || item.ptr == nullptr) {
    return FileResult<std::optional<std::wstring>>::Err("io", HResultError(hr));
  }
  PWSTR raw_path = nullptr;
  hr = item.ptr->GetDisplayName(SIGDN_FILESYSPATH, &raw_path);
  CoTaskMemGuard path_guard{raw_path};
  if (FAILED(hr) || raw_path == nullptr) {
    return FileResult<std::optional<std::wstring>>::Err("io", HResultError(hr));
  }
  return FileResult<std::optional<std::wstring>>::Ok(std::wstring(raw_path));
}

FileResult<std::optional<FileReferenceInfo>> PickOpenFileDialog(
    HWND owner, const std::vector<std::string>& allowed_extensions) {
  auto picked = RunFileDialog<IFileOpenDialog>(
      owner, CLSID_FileOpenDialog, FOS_FILEMUSTEXIST, allowed_extensions, {});
  if (!picked.ok()) {
    return FileResult<std::optional<FileReferenceInfo>>::Err(
        picked.error->code, picked.error->system);
  }
  if (!picked.value->has_value()) {
    return FileResult<std::optional<FileReferenceInfo>>::Ok(std::nullopt);
  }
  auto info = DescribePathReference(**picked.value);
  if (!info.ok()) {
    return FileResult<std::optional<FileReferenceInfo>>::Err(info.error->code, info.error->system);
  }
  return FileResult<std::optional<FileReferenceInfo>>::Ok(std::move(info.value));
}

FileResult<std::optional<SaveGrantInfo>> PickSaveFileDialog(
    HWND owner, SaveGrantStore& grants, std::string_view suggested_name,
    const std::vector<std::string>& allowed_extensions) {
  auto picked = RunFileDialog<IFileSaveDialog>(
      owner, CLSID_FileSaveDialog, FOS_OVERWRITEPROMPT, allowed_extensions,
      [suggested_name, &allowed_extensions](IFileSaveDialog* dialog) {
        if (!suggested_name.empty()) {
          if (auto suggested_w = Utf16FromUtf8(suggested_name)) {
            dialog->SetFileName(suggested_w->c_str());
          }
        }
        if (!allowed_extensions.empty() && !allowed_extensions[0].empty()) {
          std::string ext = allowed_extensions[0];
          if (ext[0] == '.') {
            ext.erase(0, 1);
          }
          if (auto ext_w = Utf16FromUtf8(ext)) {
            dialog->SetDefaultExtension(ext_w->c_str());
          }
        }
      });
  if (!picked.ok()) {
    return FileResult<std::optional<SaveGrantInfo>>::Err(picked.error->code, picked.error->system);
  }
  if (!picked.value->has_value()) {
    return FileResult<std::optional<SaveGrantInfo>>::Ok(std::nullopt);
  }
  auto grant = grants.CreateGrant(std::move(**picked.value));
  if (!grant.ok()) {
    return FileResult<std::optional<SaveGrantInfo>>::Err(grant.error->code, grant.error->system);
  }
  return FileResult<std::optional<SaveGrantInfo>>::Ok(std::move(grant.value));
}

FileResult<bool> RevealReferenceInExplorer(std::string_view reference) {
  auto decoded = DecodePathReference(reference);
  if (!decoded.ok()) {
    return FileResult<bool>::Err(decoded.error->code, decoded.error->system);
  }
  const std::wstring& path = *decoded.value;
  const DWORD attrs = ::GetFileAttributesW(path.c_str());
  if (attrs == INVALID_FILE_ATTRIBUTES) {
    const DWORD err = ::GetLastError();
    return FileResult<bool>::Err(MapWin32FileCode(err), Win32Error(err));
  }
  ComScope com;
  if (!com.ok()) {
    return FileResult<bool>::Err("io", HResultError(com.hr));
  }
  PIDLIST_ABSOLUTE pidl = nullptr;
  const HRESULT parse_hr = ::SHParseDisplayName(path.c_str(), nullptr, &pidl, 0, nullptr);
  if (FAILED(parse_hr) || pidl == nullptr) {
    return FileResult<bool>::Err("io", HResultError(parse_hr));
  }
  const HRESULT open_hr = ::SHOpenFolderAndSelectItems(pidl, 0, nullptr, 0);
  ::ILFree(pidl);
  if (FAILED(open_hr)) {
    return FileResult<bool>::Err("io", HResultError(open_hr));
  }
  return FileResult<bool>::Ok(true);
}

bool OpenHttpOrHttpsUrl(std::string_view url) {
  if (url.empty()) {
    return false;
  }
  for (const unsigned char ch : url) {
    if (ch < 0x20 || ch == 0x7F) {
      return false;
    }
  }
  auto starts_with_ci = [url](std::string_view prefix) {
    if (url.size() <= prefix.size()) {
      return false;
    }
    for (size_t i = 0; i < prefix.size(); ++i) {
      const char a = static_cast<char>(
          (url[i] >= 'A' && url[i] <= 'Z') ? (url[i] - 'A' + 'a') : url[i]);
      if (a != prefix[i]) {
        return false;
      }
    }
    return true;
  };
  if (!starts_with_ci("http://") && !starts_with_ci("https://")) {
    return false;
  }
  auto wide = Utf16FromUtf8(url);
  if (!wide) {
    return false;
  }
  const HINSTANCE res = ::ShellExecuteW(nullptr, L"open", wide->c_str(), nullptr, nullptr, SW_SHOWNORMAL);
  return reinterpret_cast<intptr_t>(res) > 32;
}

}  // namespace keeva::win
