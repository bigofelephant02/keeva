import Foundation

struct WindowChromeMetrics: Equatable {
  let topInset: Double
  let extendsIntoTitlebar: Bool
  let controlRects: [NSRect]

  static let empty = WindowChromeMetrics(topInset: 0, extendsIntoTitlebar: false, controlRects: [])

  /// 将 AppKit 窗口左下角原点坐标系换算为内容视图左上角原点逻辑坐标。
  static func measure(
    contentFrameInWindow: NSRect,
    contentLayoutRect: NSRect,
    controlFramesInWindow: [NSRect],
    fullSizeContentView: Bool,
    fullScreen: Bool
  ) -> WindowChromeMetrics {
    guard fullSizeContentView, !fullScreen else { return .empty }
    let converted = controlFramesInWindow.compactMap { rect -> NSRect? in
      guard rect.width > 0, rect.height > 0 else { return nil }
      return NSRect(
        x: rect.minX - contentFrameInWindow.minX,
        y: contentFrameInWindow.maxY - rect.maxY,
        width: rect.width,
        height: rect.height)
    }
    let layoutTopInset = max(0, Double(contentFrameInWindow.maxY - contentLayoutRect.maxY))
    let controlsBottom = converted.map { Double($0.maxY) }.max() ?? 0
    return WindowChromeMetrics(
      topInset: max(layoutTopInset, controlsBottom),
      extendsIntoTitlebar: true,
      controlRects: converted)
  }

  var payload: [String: Any] {
    [
      "topInset": topInset,
      "extendsIntoTitlebar": extendsIntoTitlebar,
      "controlRects": controlRects.map {
        [
          "x": Double($0.minX),
          "y": Double($0.minY),
          "width": Double($0.width),
          "height": Double($0.height),
        ]
      },
    ]
  }
}

enum TitlebarDoubleClickAction: Equatable {
  case minimize
  case maximize
  case none

  static func resolve(preference: String?, fullScreen: Bool) -> TitlebarDoubleClickAction {
    guard !fullScreen else { return .none }
    switch preference {
    case "Minimize": return .minimize
    case "None": return .none
    default: return .maximize
    }
  }
}

enum SettingsWindowGeometry {
  static func fittedFrame(_ frame: NSRect, contentSize: NSSize, visible: NSRect) -> NSRect {
    WindowGeometry.fittedFrame(
      frame,
      contentSize: contentSize,
      visible: visible,
      minimum: SettingsWindowTokens.minimum
    )
  }
}
