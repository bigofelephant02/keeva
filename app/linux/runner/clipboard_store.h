#ifndef RUNNER_CLIPBOARD_STORE_H_
#define RUNNER_CLIPBOARD_STORE_H_

#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

#include "utils.h"

namespace keeva::linux_host {

enum class ClipboardClearStatus {
  kCleared,
  kOwnerChanged,
  kFailed,
};

class ClipboardOwnershipTracker {
 public:
  ~ClipboardOwnershipTracker();

  std::string RecordWrite(std::string text, bool concealed);
  void OnExternalClear(uint64_t generation);
  ClipboardClearStatus CheckAndClearToken(std::string_view token, bool* should_clear_os);

  std::optional<std::string> ReadOwnedText(uint64_t generation) const;
  bool IsOwnedConcealed(uint64_t generation) const;
  uint64_t current_generation() const { return current_generation_; }

 private:
  void WipeOwned();

  uint64_t current_generation_ = 0;
  bool owns_clipboard_ = false;
  bool concealed_ = false;
  std::string text_;
};

class LinuxClipboardStore {
 public:
  LinuxClipboardStore() = default;
  ~LinuxClipboardStore();

  LinuxClipboardStore(const LinuxClipboardStore&) = delete;
  LinuxClipboardStore& operator=(const LinuxClipboardStore&) = delete;

  FileResult<std::string> WriteText(std::string text, bool concealed);
  ClipboardClearStatus ClearIfToken(std::string_view token);
  FileResult<std::vector<uint8_t>> ReadImagePng(int64_t max_edge_px, int64_t max_bytes);

  void DetachCallbacks();

 private:
  ClipboardOwnershipTracker tracker_;
  bool detached_ = false;
};

FileResult<std::vector<uint8_t>> EncodeBoundedPng(
    const uint8_t* pixels,
    int width,
    int height,
    int stride_bytes,
    bool has_alpha,
    bool grayscale,
    int64_t max_edge_px,
    int64_t max_bytes);

FileResult<std::vector<uint8_t>> ProcessClipboardImageBytes(
    const std::vector<uint8_t>& raw_bytes,
    int64_t max_edge_px,
    int64_t max_bytes);

}  // namespace keeva::linux_host

#endif  // RUNNER_CLIPBOARD_STORE_H_
