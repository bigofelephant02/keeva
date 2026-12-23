import AppKit
import Foundation

struct WindowPresentation: Equatable {
  let title: String?
  let initialSize: NSSize?
  let minimumSize: NSSize?
  let backgroundArgb: UInt32?

  var isEmpty: Bool {
    title == nil && initialSize == nil && minimumSize == nil && backgroundArgb == nil
  }

  var backgroundColor: NSColor? {
    backgroundArgb.map(Self.color(fromArgb32:))
  }

  static let defaultCanvasColor = NSColor(name: nil) { appearance in
    let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    return color(fromArgb32: isDark ? 0xFF0D1320 : 0xFFEEF4FC)
  }

  static func color(fromArgb32 argb: UInt32) -> NSColor {
    let alpha = CGFloat((argb >> 24) & 0xFF) / 255.0
    let red = CGFloat((argb >> 16) & 0xFF) / 255.0
    let green = CGFloat((argb >> 8) & 0xFF) / 255.0
    let blue = CGFloat(argb & 0xFF) / 255.0
    return NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
  }

  static func parse(_ arguments: [String: Any], allowEmpty: Bool = false) -> WindowPresentation? {
    let title: String?
    if let rawTitle = arguments["title"], !(rawTitle is NSNull) {
      guard let parsed = rawTitle as? String else { return nil }
      title = parsed
    } else {
      title = nil
    }

    guard let initialSize = parseSizePair(
      widthValue: arguments["initialWidth"],
      heightValue: arguments["initialHeight"]
    ) else { return nil }

    guard let minimumSize = parseSizePair(
      widthValue: arguments["minWidth"],
      heightValue: arguments["minHeight"]
    ) else { return nil }

    let backgroundArgb: UInt32?
    if let rawColor = arguments["backgroundArgb"], !(rawColor is NSNull) {
      guard let parsed = PlatformChannelArguments.argb32(rawColor) else { return nil }
      backgroundArgb = parsed
    } else {
      backgroundArgb = nil
    }

    let presentation = WindowPresentation(
      title: title,
      initialSize: initialSize,
      minimumSize: minimumSize,
      backgroundArgb: backgroundArgb
    )
    if !allowEmpty && presentation.isEmpty {
      return nil
    }
    return presentation
  }

  private static func parseSizePair(widthValue: Any?, heightValue: Any?) -> NSSize?? {
    let hasWidth = widthValue != nil && !(widthValue is NSNull)
    let hasHeight = heightValue != nil && !(heightValue is NSNull)
    guard hasWidth == hasHeight else { return nil }
    guard hasWidth else { return .some(nil) }
    guard let width = PlatformChannelArguments.finiteDouble(widthValue),
          let height = PlatformChannelArguments.finiteDouble(heightValue),
          width > 0,
          height > 0
    else { return nil }
    return .some(NSSize(width: width, height: height))
  }
}

enum WindowGeometry {
  struct PresentationOutcome: Equatable {
    let targetContentSize: NSSize?
    let shouldCenter: Bool
    let minimumContentSize: NSSize?
  }

  struct PresentationState {
    var hasRestoredFrame: Bool
    var hasAppliedInitialPresentation: Bool
    var minimumContentSize: NSSize?

    init(
      hasRestoredFrame: Bool,
      hasAppliedInitialPresentation: Bool = false,
      minimumContentSize: NSSize? = nil
    ) {
      self.hasRestoredFrame = hasRestoredFrame
      self.hasAppliedInitialPresentation = hasAppliedInitialPresentation
      self.minimumContentSize = minimumContentSize
    }

    mutating func resolvePresentationChange(
      _ presentation: WindowPresentation,
      currentContentSize: NSSize,
      visibleContentSize: NSSize?
    ) -> PresentationOutcome {
      if let minimum = presentation.minimumSize {
        minimumContentSize = minimum
      }
      let effectiveMin = minimumContentSize ?? .zero
      var targetContentSize: NSSize?
      var shouldCenter = false

      if !hasAppliedInitialPresentation, let initial = presentation.initialSize {
        hasAppliedInitialPresentation = true
        let belowMin = currentContentSize.width < effectiveMin.width
          || currentContentSize.height < effectiveMin.height
        if !hasRestoredFrame || belowMin {
          var desired = NSSize(
            width: max(initial.width, effectiveMin.width),
            height: max(initial.height, effectiveMin.height)
          )
          if let visibleContentSize, visibleContentSize.width > 0, visibleContentSize.height > 0 {
            desired.width = min(desired.width, visibleContentSize.width)
            desired.height = min(desired.height, visibleContentSize.height)
          }
          targetContentSize = desired
          shouldCenter = !hasRestoredFrame
        }
      }

      return PresentationOutcome(
        targetContentSize: targetContentSize,
        shouldCenter: shouldCenter,
        minimumContentSize: minimumContentSize
      )
    }
  }

  static func fittedFrame(
    _ frame: NSRect,
    contentSize: NSSize,
    visible: NSRect,
    minimum: NSSize
  ) -> NSRect {
    let width = max(contentSize.width, minimum.width) + (frame.width - contentSize.width)
    let height = max(contentSize.height, minimum.height) + (frame.height - contentSize.height)
    let size = NSSize(width: min(width, visible.width), height: min(height, visible.height))
    let origin = NSPoint(
      x: min(max(frame.minX, visible.minX), visible.maxX - size.width),
      y: min(max(frame.maxY - size.height, visible.minY), visible.maxY - size.height)
    )
    return NSRect(origin: origin, size: size)
  }

  static func fallbackContentSize(visible: NSRect?) -> NSSize {
    guard let visible, visible.width > 0, visible.height > 0 else {
      return NSSize(width: 480, height: 360)
    }
    return NSSize(
      width: max(1, floor(visible.width * 0.5)),
      height: max(1, floor(visible.height * 0.5))
    )
  }
}

protocol WindowPresentationConfigurable: AnyObject {
  func applyWindowPresentation(_ presentation: WindowPresentation) -> Bool
}

final class WindowPresentationController: NSObject {
  private weak var window: NSWindow?
  private var setControllerBackground: ((NSColor) -> Void)?
  private var state = WindowGeometry.PresentationState(hasRestoredFrame: false)
  private var observers: [NSObjectProtocol] = []

  deinit {
    removeObservers()
  }

  func configure(
    window: NSWindow,
    autosaveName: NSWindow.FrameAutosaveName,
    forceAutosave: Bool,
    initialPresentation: WindowPresentation? = nil,
    fallbackContentSize: NSSize? = nil,
    setControllerBackground: @escaping (NSColor) -> Void
  ) {
    self.window = window
    self.setControllerBackground = setControllerBackground
    let restored = window.setFrameUsingName(autosaveName, force: forceAutosave)
    state = WindowGeometry.PresentationState(
      hasRestoredFrame: restored,
      hasAppliedInitialPresentation: initialPresentation?.initialSize != nil,
      minimumContentSize: initialPresentation?.minimumSize
    )
    if !restored {
      if let fallbackContentSize {
        window.setContentSize(fallbackContentSize)
      }
      window.center()
    }
    window.setFrameAutosaveName(autosaveName)
    fitToScreen(keepVisible: true)
    installObservers(for: window)
  }

  func apply(_ presentation: WindowPresentation) -> Bool {
    guard let window else { return false }
    if let title = presentation.title {
      window.title = title
    }
    if let color = presentation.backgroundColor {
      window.backgroundColor = color
      setControllerBackground?(color)
    }
    let visible = (window.screen ?? NSScreen.main)?.visibleFrame
    let visibleContentSize = visible.map { window.contentRect(forFrameRect: $0).size }
    let currentContentSize = window.contentRect(forFrameRect: window.frame).size
    let outcome = state.resolvePresentationChange(
      presentation,
      currentContentSize: currentContentSize,
      visibleContentSize: visibleContentSize
    )
    if let targetContentSize = outcome.targetContentSize {
      window.setContentSize(targetContentSize)
      if outcome.shouldCenter {
        window.center()
      }
    }
    fitToScreen(keepVisible: true)
    return true
  }

  func fitToScreen(keepVisible: Bool) {
    guard let window, let visible = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
    let current = window.frame
    let currentContentSize = window.contentRect(forFrameRect: current).size
    let target = WindowGeometry.fittedFrame(
      current,
      contentSize: currentContentSize,
      visible: visible,
      minimum: state.minimumContentSize ?? .zero
    )
    if let minimum = state.minimumContentSize {
      let available = window.contentRect(forFrameRect: visible).size
      window.contentMinSize = NSSize(
        width: min(minimum.width, available.width),
        height: min(minimum.height, available.height)
      )
    }
    if target != current && (keepVisible || target.size != current.size) {
      window.setFrame(target, display: window.isVisible)
    }
  }

  private func installObservers(for window: NSWindow) {
    removeObservers()
    let center = NotificationCenter.default
    observers.append(center.addObserver(
      forName: NSWindow.didChangeScreenNotification,
      object: window,
      queue: .main
    ) { [weak self] _ in
      self?.fitToScreen(keepVisible: false)
    })
    observers.append(center.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification,
      object: NSApp,
      queue: .main
    ) { [weak self] _ in
      self?.fitToScreen(keepVisible: true)
    })
  }

  private func removeObservers() {
    let center = NotificationCenter.default
    for token in observers {
      center.removeObserver(token)
    }
    observers.removeAll()
  }
}

final class StartupWindowRevealController {
  enum State: Equatable {
    case idle
    case waiting
    case flushing
    case revealed
    case cancelled
  }

  private(set) var state: State = .idle
  private let scheduleFlush: (@escaping () -> Void) -> Void
  private let scheduleTimeout: (TimeInterval, @escaping () -> Void) -> (() -> Void)
  private let onReveal: () -> Void
  private var cancelTimeout: (() -> Void)?

  init(
    scheduleFlush: @escaping (@escaping () -> Void) -> Void = { block in
      DispatchQueue.main.async(execute: block)
    },
    scheduleTimeout: @escaping (TimeInterval, @escaping () -> Void) -> (() -> Void) = { delay, block in
      let item = DispatchWorkItem(block: block)
      DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
      return { item.cancel() }
    },
    onReveal: @escaping () -> Void
  ) {
    self.scheduleFlush = scheduleFlush
    self.scheduleTimeout = scheduleTimeout
    self.onReveal = onReveal
  }

  deinit {
    cancelTimeout?()
  }

  func beginWaiting(timeout: TimeInterval = 1.5) {
    guard state == .idle else { return }
    state = .waiting
    cancelTimeout = scheduleTimeout(timeout) { [weak self] in
      guard let self, self.state == .waiting else { return }
      self.revealNow()
    }
  }

  func markPresentationApplied() {
    guard state == .waiting else { return }
    cancelTimeout?()
    cancelTimeout = nil
    state = .flushing
    scheduleFlush { [weak self] in
      guard let self, self.state == .flushing else { return }
      self.state = .revealed
      self.onReveal()
    }
  }

  func revealNow() {
    cancelTimeout?()
    cancelTimeout = nil
    guard state != .revealed else { return }
    state = .revealed
    onReveal()
  }

  func cancel() {
    cancelTimeout?()
    cancelTimeout = nil
    if state != .revealed {
      state = .cancelled
    }
  }
}
