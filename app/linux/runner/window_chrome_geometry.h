#ifndef RUNNER_WINDOW_CHROME_GEOMETRY_H_
#define RUNNER_WINDOW_CHROME_GEOMETRY_H_

#include <optional>

namespace keeva::linux_host {

inline constexpr double kImmersiveTitlebarHeight = 38.0;
inline constexpr double kImmersiveControlsWidth = 118.0;
inline constexpr double kResizeBorderPx = 6.0;
inline constexpr double kTopResizeBorderPx = 4.0;

// Matches GdkWindowEdge enum ordering (0..7).
enum class ResizeEdge {
  kNorthWest = 0,
  kNorth = 1,
  kNorthEast = 2,
  kWest = 3,
  kEast = 4,
  kSouthWest = 5,
  kSouth = 6,
  kSouthEast = 7,
};

struct WindowChromeInsets {
  double top_inset = kImmersiveTitlebarHeight;
  bool extends_into_titlebar = true;
  bool is_maximized = false;
  double control_x = 0.0;
  double control_y = 0.0;
  double control_width = kImmersiveControlsWidth;
  double control_height = kImmersiveTitlebarHeight;

  bool operator==(const WindowChromeInsets& other) const {
    return top_inset == other.top_inset &&
           extends_into_titlebar == other.extends_into_titlebar &&
           is_maximized == other.is_maximized &&
           control_x == other.control_x &&
           control_y == other.control_y &&
           control_width == other.control_width &&
           control_height == other.control_height;
  }
};

WindowChromeInsets ComputeImmersiveInsets(double logical_width, bool is_maximized);

std::optional<ResizeEdge> HitTestResizeEdge(
    double x,
    double y,
    double width,
    double height,
    bool is_maximized,
    const WindowChromeInsets& insets);

}  // namespace keeva::linux_host

#endif  // RUNNER_WINDOW_CHROME_GEOMETRY_H_
