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

/// Acknowledgements are scoped to one transition and to the actual native
/// viewport. An old Flutter resize frame must never uncover a newer transition.
struct WindowPresentationGate {
  private(set) var id: String?
  private var compact: Bool?

  mutating func begin(compact target: Bool, currentCompact: Bool?) -> String? {
    guard target != currentCompact || id != nil else { return nil }
    if compact != target || id == nil {
      id = UUID().uuidString
      compact = target
    }
    return id
  }

  mutating func accept(id candidate: String, compact target: Bool,
                       rendered: CGSize, current: CGSize) -> Bool {
    guard candidate == id, target == compact,
          rendered.width.isFinite, rendered.height.isFinite,
          rendered.width > 0, rendered.height > 0,
          abs(rendered.width - current.width) < 1,
          abs(rendered.height - current.height) < 1 else { return false }
    id = nil
    compact = nil
    return true
  }
}
