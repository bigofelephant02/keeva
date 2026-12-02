import Foundation

enum SettingsWindowGeometry {
  static func fittedFrame(_ frame: NSRect, contentSize: NSSize, visible: NSRect, restoring: Bool) -> NSRect {
    // 旧设置窗口固定为 640×320。迁移尺寸时保留左上角。
    let wasFixedSize = restoring && contentSize == NSSize(width: 640, height: 320)
    let requested = wasFixedSize ? SettingsWindowTokens.initial : contentSize
    let minimum = SettingsWindowTokens.minimum
    let width = max(requested.width, minimum.width) + (frame.width - contentSize.width)
    let height = max(requested.height, minimum.height) + (frame.height - contentSize.height)
    let size = NSSize(width: min(width, visible.width), height: min(height, visible.height))
    let origin = NSPoint(
      x: min(max(frame.minX, visible.minX), visible.maxX - size.width),
      y: min(max(frame.maxY - size.height, visible.minY), visible.maxY - size.height))
    return NSRect(origin: origin, size: size)
  }
}
