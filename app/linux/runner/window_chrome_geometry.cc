#include "window_chrome_geometry.h"

#include <algorithm>

namespace keeva::linux_host {

WindowChromeInsets ComputeImmersiveInsets(double logical_width, bool is_maximized) {
  WindowChromeInsets insets;
  insets.top_inset = kImmersiveTitlebarHeight;
  insets.extends_into_titlebar = true;
  insets.is_maximized = is_maximized;
  const double safe_width = std::max(0.0, logical_width);
  insets.control_y = 0.0;
  insets.control_height = kImmersiveTitlebarHeight;
  insets.control_width = std::min(kImmersiveControlsWidth, safe_width);
  insets.control_x = std::max(0.0, safe_width - insets.control_width);
  return insets;
}

std::optional<ResizeEdge> HitTestResizeEdge(
    double x,
    double y,
    double width,
    double height,
    bool is_maximized,
    const WindowChromeInsets& insets) {
  if (is_maximized || width <= 0.0 || height <= 0.0) {
    return std::nullopt;
  }
  if (x < 0.0 || y < 0.0 || x >= width || y >= height) {
    return std::nullopt;
  }
  if (insets.control_width > 0.0 && insets.control_height > 0.0 &&
      x >= insets.control_x && x < insets.control_x + insets.control_width &&
      y >= insets.control_y && y < insets.control_y + insets.control_height) {
    return std::nullopt;
  }

  const bool left = x < kResizeBorderPx;
  const bool right = x >= width - kResizeBorderPx;
  const bool top = y < kTopResizeBorderPx;
  const bool bottom = y >= height - kResizeBorderPx;

  if (top && left) return ResizeEdge::kNorthWest;
  if (top && right) return ResizeEdge::kNorthEast;
  if (bottom && left) return ResizeEdge::kSouthWest;
  if (bottom && right) return ResizeEdge::kSouthEast;
  if (top) return ResizeEdge::kNorth;
  if (bottom) return ResizeEdge::kSouth;
  if (left) return ResizeEdge::kWest;
  if (right) return ResizeEdge::kEast;
  return std::nullopt;
}

}  // namespace keeva::linux_host
