import Foundation
import CoreGraphics

/// Keep the whole restored/expanded frame inside the current display's usable
/// area, including displays with negative origins and menu-bar/Dock insets.
func fittedWindowFrame(_ frame: CGRect, in visibleFrame: CGRect) -> CGRect {
  let width = min(frame.width, visibleFrame.width)
  let height = min(frame.height, visibleFrame.height)
  return CGRect(
    x: min(max(frame.minX, visibleFrame.minX), visibleFrame.maxX - width),
    y: min(max(frame.minY, visibleFrame.minY), visibleFrame.maxY - height),
    width: width, height: height
  )
}
