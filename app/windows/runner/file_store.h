#ifndef RUNNER_FILE_STORE_H_
#define RUNNER_FILE_STORE_H_

#include <windows.h>

#include <cstdint>
#include <mutex>
#include <optional>
#include <string>
#include <string_view>
#include <unordered_map>
#include <vector>

#include "win_com.h"

namespace keelune::win {

struct FileOpError {
  std::string code;
  std::optional<SystemError> system;
};

template <typename T>
struct FileResult {
  std::optional<T> value;
  std::optional<FileOpError> error;

  bool ok() const { return value.has_value() && !error.has_value(); }
  static FileResult<T> Ok(T v) { return FileResult<T>{std::move(v), std::nullopt}; }
  static FileResult<T> Err(std::string code, std::optional<SystemError> sys = std::nullopt) {
    return FileResult<T>{std::nullopt, FileOpError{std::move(code), std::move(sys)}};
  }
};

struct FileIdentity {
  std::string scope;
  std::string value;
};

struct FileReferenceInfo {
  std::string reference;
  std::string display_name;
  std::string directory;
  std::optional<bool> writable;
};

struct SaveGrantInfo {
  std::string token;
  std::string display_name;
  std::string directory;
  std::optional<FileIdentity> destination_identity;
};

struct FileReadInfo {
  std::vector<uint8_t> bytes;
  std::optional<FileIdentity> identity;
  std::optional<bool> writable;
};

struct CreatedFileInfo {
  FileReferenceInfo reference;
  std::optional<FileIdentity> identity;
};

class DroppedFileHandles {
 public:
  FileResult<std::string> RegisterDrop(std::wstring path);
  FileResult<std::wstring> TakeDrop(std::string_view handle);
  void DiscardDrop(std::string_view handle);

 private:
  std::mutex mutex_;
  uint64_t next_id_ = 1;
  std::unordered_map<std::string, std::wstring> pending_;
};

class SaveGrantStore {
 public:
  FileResult<SaveGrantInfo> CreateGrant(std::wstring target_path);
  FileResult<std::wstring> TakeGrant(std::string_view token);
  void DiscardGrant(std::string_view token);

 private:
  std::mutex mutex_;
  uint64_t next_id_ = 1;
  std::unordered_map<std::string, std::wstring> grants_;
};

FileResult<std::string> ApplicationSupportDirectory();

FileResult<std::string> EncodePathReference(std::wstring_view path);
FileResult<std::wstring> DecodePathReference(std::string_view reference);

FileResult<FileReferenceInfo> DescribePathReference(std::wstring_view path);
FileResult<FileReadInfo> ReadBoundedFile(std::string_view reference, int64_t max_bytes);
FileResult<FileIdentity> AtomicReplaceFile(
    std::string_view reference, const std::vector<uint8_t>& bytes);
FileResult<CreatedFileInfo> WriteExclusiveNewFile(
    SaveGrantStore& grants, std::string_view token, const std::vector<uint8_t>& bytes);

FileResult<std::optional<FileReferenceInfo>> PickOpenFileDialog(
    HWND owner, const std::vector<std::string>& allowed_extensions);
FileResult<std::optional<SaveGrantInfo>> PickSaveFileDialog(
    HWND owner, SaveGrantStore& grants, std::string_view suggested_name,
    const std::vector<std::string>& allowed_extensions);

FileResult<bool> RevealReferenceInExplorer(std::string_view reference);
bool OpenHttpOrHttpsUrl(std::string_view url);

}  // namespace keelune::win

#endif  // RUNNER_FILE_STORE_H_
