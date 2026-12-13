#ifndef RUNNER_CLIPBOARD_STORE_H_
#define RUNNER_CLIPBOARD_STORE_H_

#include <windows.h>

#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

#include "file_store.h"

namespace keelune::win {

enum class ClipboardClearStatus {
  kCleared,
  kOwnerChanged,
  kFailed,
};

struct ClipboardClearResult {
  ClipboardClearStatus status = ClipboardClearStatus::kFailed;
};

FileResult<std::string> WriteClipboardText(
    HWND owner, std::string_view text_utf8, bool concealed);

ClipboardClearResult ClearClipboardIfToken(HWND owner, std::string_view token);

FileResult<std::vector<uint8_t>> ProcessClipboardImageBytes(
    const std::optional<std::vector<uint8_t>>& png_bytes,
    const std::optional<std::vector<uint8_t>>& dib_bytes,
    int64_t max_edge_px, int64_t max_bytes);

FileResult<std::vector<uint8_t>> ReadClipboardImage(
    HWND owner, int64_t max_edge_px, int64_t max_bytes);

}  // namespace keelune::win

#endif  // RUNNER_CLIPBOARD_STORE_H_
