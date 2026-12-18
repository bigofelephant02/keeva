#ifndef RUNNER_SCREEN_CAPTURE_H_
#define RUNNER_SCREEN_CAPTURE_H_

#include <windows.h>

#include <cstdint>
#include <optional>
#include <utility>
#include <vector>

#include "file_store.h"

namespace keeva::win {

struct DisplayMonitorInfo {
  uint32_t id = 0;
  HMONITOR handle = nullptr;
  RECT rect{};
  bool is_primary = false;
};

struct ScreenCaptureContext {
  HMONITOR owner_monitor = nullptr;
  bool self_exclusion_verified = false;
};

std::optional<std::pair<int, int>> ComputeBoundedDimensions(
    int width, int height, int64_t max_edge_px);

std::optional<DisplayMonitorInfo> SelectCaptureDisplay(
    const std::vector<DisplayMonitorInfo>& monitors,
    std::optional<uint32_t> requested_id,
    HMONITOR preferred_monitor);

FileResult<std::vector<uint8_t>> EncodeBoundedGrayscalePng(
    const uint8_t* bgra_pixels,
    int width,
    int height,
    int stride_bytes,
    int64_t max_edge_px,
    int64_t max_bytes);

ScreenCaptureContext SnapshotScreenCaptureContext(
    HWND owner, bool exclude_self, const std::vector<HWND>& extra_windows = {});

FileResult<std::vector<uint8_t>> CaptureScreenImagePng(
    const ScreenCaptureContext& context,
    std::optional<uint32_t> display_id,
    bool exclude_self,
    int64_t max_edge_px,
    int64_t max_bytes);

}  // namespace keeva::win

#endif  // RUNNER_SCREEN_CAPTURE_H_
