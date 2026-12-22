#ifndef RUNNER_SCREEN_CAPTURE_H_
#define RUNNER_SCREEN_CAPTURE_H_

#include <cstdint>
#include <functional>
#include <optional>
#include <utility>
#include <vector>

#include "utils.h"

namespace keeva::linux_host {

std::optional<std::pair<int, int>> ComputeBoundedDimensions(
    int width, int height, int64_t max_edge_px);

FileResult<std::vector<uint8_t>> EncodeBoundedGrayscalePng(
    const uint8_t* rgba_or_rgb_pixels,
    int width,
    int height,
    int stride_bytes,
    bool has_alpha,
    int64_t max_edge_px,
    int64_t max_bytes);

FileResult<std::vector<uint8_t>> CaptureScreenImagePortal(
    bool exclude_self,
    int64_t max_edge_px,
    int64_t max_bytes,
    std::function<void()> hide_windows = nullptr,
    std::function<void()> restore_windows = nullptr);

}  // namespace keeva::linux_host

#endif  // RUNNER_SCREEN_CAPTURE_H_
