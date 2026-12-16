import Cocoa

/// Give the application menu its Command shortcuts before Flutter's text input system.
class MenuWindow: NSWindow {
  var menuReferences: [String: String] = [:]
  var hiddenMenuIds: Set<String> = []

  #if DEBUG
  private(set) static var debugScreenCaptureAllowed = ProcessInfo.processInfo.environment["KEEVA_ALLOW_SCREEN_CAPTURE"] == "1"

  static func setDebugScreenCaptureAllowed(_ allowed: Bool, in windows: [NSWindow] = NSApp?.windows ?? []) {
    debugScreenCaptureAllowed = allowed
    for case let window as MenuWindow in windows { window.applyScreenCaptureProtection() }
  }
  #endif

  private static var windowSharingType: NSWindow.SharingType {
    #if DEBUG
    if debugScreenCaptureAllowed { return .readOnly }
    #endif
    return .none
  }

  private func applyScreenCaptureProtection() {
    sharingType = Self.windowSharingType
  }

  override init(contentRect: NSRect, styleMask: NSWindow.StyleMask, backing: NSWindow.BackingStoreType, defer flag: Bool) {
    super.init(contentRect: contentRect, styleMask: styleMask, backing: backing, defer: flag)
    applyScreenCaptureProtection()
  }

  override func awakeFromNib() {
    super.awakeFromNib()
    applyScreenCaptureProtection()
  }

  override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
    let changed = super.makeFirstResponder(responder)
    if changed {
      SecureKeyboardGuard.shared.firstResponderDidChange(in: self)
    }
    return changed
  }

  static func statusBarIcon() -> NSImage {
    let image = NSImage(size: NSSize(width: 20, height: 20), flipped: false) { _ in
      guard let context = NSGraphicsContext.current?.cgContext else { return false }
      context.beginTransparencyLayer(auxiliaryInfo: nil)
      context.setFillColor(NSColor.black.cgColor)
      let tile = CGRect(x: 1, y: 1, width: 18, height: 18)
      context.addPath(CGPath(roundedRect: tile, cornerWidth: 4.5, cornerHeight: 4.5, transform: nil))
      context.fillPath()

      context.setBlendMode(.destinationOut)
      context.setStrokeColor(NSColor.black.cgColor)
      context.setLineWidth(2.5)
      context.setLineCap(.round)
      context.setLineJoin(.round)
      context.move(to: CGPoint(x: 8.3125, y: 15.0625))
      context.addLine(to: CGPoint(x: 6.0625, y: 4.9375))
      context.move(to: CGPoint(x: 13.9375, y: 13.9375))
      context.addLine(to: CGPoint(x: 7.75, y: 10))
      context.addLine(to: CGPoint(x: 13.375, y: 4.9375))
      context.strokePath()
      context.endTransparencyLayer()
      return true
    }
    image.isTemplate = true
    return image
  }

  static func collapseSeparators(in menu: NSMenu) {
    var hasVisibleItem = false
    var pendingSeparator: NSMenuItem?
    for item in menu.items {
      if item.isSeparatorItem {
        item.isHidden = true
        if hasVisibleItem, pendingSeparator == nil { pendingSeparator = item }
      } else if !item.isHidden {
        pendingSeparator?.isHidden = false
        pendingSeparator = nil
        hasVisibleItem = true
      }
    }
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    guard attachedSheet == nil, event.modifierFlags.contains(.command), let menu = NSApp.mainMenu else {
      return super.performKeyEquivalent(with: event)
    }
    for item in menu.items {
      guard let submenu = item.submenu else { continue }
      submenu.delegate?.menuNeedsUpdate?(submenu)
      submenu.update()
    }
    let characters = event.charactersIgnoringModifiers
    let matchesMenuItem: ((NSMenuItem) -> Bool) -> Bool = { predicate in
      guard let characters else { return false }
      return menu.items.contains { parent in
        parent.submenu?.items.contains { item in
          predicate(item) && item.identifier != nil && Self.matches(item, characters, event.modifierFlags)
        } == true
      }
    }
    if matchesMenuItem({ $0.isHidden }) { return true }
    if menu.performKeyEquivalent(with: event) { return true }
    // AppKit returns false for a disabled item. Its key must not reach a Flutter shortcut.
    if matchesMenuItem({ !$0.isEnabled }) { return true }
    return super.performKeyEquivalent(with: event)
  }

  private static func matches(_ item: NSMenuItem, _ characters: String, _ flags: NSEvent.ModifierFlags) -> Bool {
    let key = item.keyEquivalent
    guard !key.isEmpty else { return false }
    var modifiers = item.keyEquivalentModifierMask
    if key != key.lowercased() { modifiers.insert(.shift) }
    let eventKey = characters == "\u{7f}" ? "\u{8}" : characters.lowercased()
    return eventKey == key.lowercased() && flags.intersection([.command, .option, .shift, .control]) == modifiers
  }
}

struct StatusItemPresentation: Equatable {
  struct Action: Equatable {
    let id: String
    let title: String
    let enabled: Bool
    let reference: String
    let separatorBefore: Bool
  }

  let header: String
  let actions: [Action]

  init?(arguments: Any?) {
    guard let fields = arguments as? [String: Any],
          let header = fields["header"] as? String,
          let input = fields["actions"] as? [[String: Any]] else { return nil }
    var parsed: [Action] = []
    for entry in input {
      guard let id = entry["id"] as? String,
            let title = entry["title"] as? String,
            let enabled = PlatformChannelArguments.strictBool(entry["enabled"]),
            let reference = entry["reference"] as? String,
            !enabled || !reference.isEmpty else { return nil }
      let separatorBefore: Bool
      if let value = entry["separatorBefore"] {
        guard let parsed = PlatformChannelArguments.strictBool(value) else { return nil }
        separatorBefore = parsed
      } else {
        separatorBefore = false
      }
      parsed.append(Action(id: id, title: title, enabled: enabled, reference: reference, separatorBefore: separatorBefore))
    }
    self.header = header
    self.actions = parsed
  }

  func action(_ id: String) -> Action? {
    actions.first(where: { $0.id == id })
  }

  func isActionEnabled(_ id: String) -> Bool {
    action(id)?.enabled == true
  }
}

enum MenuCommandRouting {
  static func target<Channel>(
    itemId: String,
    isStatusMenu: Bool,
    isRunning: Bool,
    hasNativeModal: Bool,
    statusPresentation: StatusItemPresentation?,
    mainChannel: Channel?,
    foregroundChannel: Channel?
  ) -> Channel? {
    guard isRunning, !hasNativeModal else { return nil }
    if isStatusMenu {
      guard statusPresentation?.isActionEnabled(itemId) == true else { return nil }
      return mainChannel
    }
    return foregroundChannel
  }
}
