#ifndef RUNNER_FILE_STORE_H_
#define RUNNER_FILE_STORE_H_

#include <cstdint>
#include <mutex>
#include <optional>
#include <string>
#include <string_view>
#include <unordered_map>
#include <vector>

#include "utils.h"

typedef struct _GtkWindow GtkWindow;

namespace keeva::linux_host {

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
  FileResult<std::string> RegisterDrop(std::string path);
  FileResult<std::string> TakeDrop(std::string_view handle);
  void DiscardDrop(std::string_view handle);

 private:
  std::mutex mutex_;
  uint64_t next_id_ = 1;
  std::unordered_map<std::string, std::string> pending_;
};

class SaveGrantStore {
 public:
  FileResult<SaveGrantInfo> CreateGrant(std::string target_path);
  FileResult<std::string> TakeGrant(std::string_view token);
  void DiscardGrant(std::string_view token);

 private:
  std::mutex mutex_;
  uint64_t next_id_ = 1;
  std::unordered_map<std::string, std::string> grants_;
};

FileResult<std::string> ApplicationSupportDirectory();

FileResult<std::string> EncodePathReference(std::string_view path);
FileResult<std::string> DecodePathReference(std::string_view reference);

FileResult<FileReferenceInfo> DescribePathReference(std::string_view path);
FileResult<FileReadInfo> ReadBoundedFile(std::string_view reference, int64_t max_bytes);
FileResult<FileIdentity> AtomicReplaceFile(
    std::string_view reference, const std::vector<uint8_t>& bytes);
FileResult<CreatedFileInfo> WriteExclusiveNewFile(
    SaveGrantStore& grants, std::string_view token, const std::vector<uint8_t>& bytes);

FileResult<std::optional<FileReferenceInfo>> PickOpenFileDialog(
    GtkWindow* owner, const std::vector<std::string>& allowed_extensions);
FileResult<std::optional<SaveGrantInfo>> PickSaveFileDialog(
    GtkWindow* owner, SaveGrantStore& grants, std::string_view suggested_name,
    const std::vector<std::string>& allowed_extensions);

FileResult<bool> RevealReferenceInFileManager(std::string_view reference);
bool OpenHttpOrHttpsUrl(std::string_view url);

std::optional<std::string> FirstDroppedRegularFile(const std::vector<std::string>& paths);

}  // namespace keeva::linux_host

#endif  // RUNNER_FILE_STORE_H_
