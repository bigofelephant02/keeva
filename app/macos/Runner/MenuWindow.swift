import Cocoa

/// Give the application menu its Command shortcuts before Flutter's text input system.
class MenuWindow: NSWindow {
  var menuReferences: [String: String] = [:]

  #if DEBUG
  private(set) static var debugScreenCaptureAllowed = ProcessInfo.processInfo.environment["KEELUNE_ALLOW_SCREEN_CAPTURE"] == "1"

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

  static func permitsStatusAction(_ id: String, in windows: [MenuWindow]) -> Bool {
    windows.allSatisfy { !$0.isVisible || $0.menuReferences[id] != nil }
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    guard attachedSheet == nil, event.modifierFlags.contains(.command), let menu = NSApp.mainMenu else {
      return super.performKeyEquivalent(with: event)
    }
    if menu.performKeyEquivalent(with: event) { return true }
    // AppKit returns false for a disabled item. Its key must not reach a Flutter shortcut.
    if let characters = event.charactersIgnoringModifiers,
       menu.items.contains(where: { parent in
         parent.submenu?.items.contains(where: { item in
           !item.isEnabled && item.identifier != nil && Self.matches(item, characters, event.modifierFlags)
         }) == true
       }) { return true }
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
