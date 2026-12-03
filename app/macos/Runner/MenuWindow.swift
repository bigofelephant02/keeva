import Cocoa

/// Give the application menu its Command shortcuts before Flutter's text input system.
class MenuWindow: NSWindow {
  var menuReferences: [String: String] = [:]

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
