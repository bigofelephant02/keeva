import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate, NSMenuItemValidation {
  private var vaultWindow: MainFlutterWindow? { NSApp.windows.compactMap { $0 as? MainFlutterWindow }.first }
  @objc private func showPreferences(_ sender: Any?) { vaultWindow?.requestAction("settingsRequested") }
  @objc private func showHelp(_ sender: Any?) { vaultWindow?.requestAction("helpRequested") }
  @objc private func findVault(_ sender: Any?) { vaultWindow?.requestAction("findRequested") }
  @objc private func newVault(_ sender: Any?) { vaultWindow?.requestAction("newRequested") }
  @objc private func newEntry(_ sender: Any?) { vaultWindow?.requestAction("newEntryRequested") }
  @objc private func recoverDrafts(_ sender: Any?) { vaultWindow?.requestAction("recoveryRequested") }
  @objc private func openVault(_ sender: Any?) { vaultWindow?.requestAction("openRequested") }
  @objc private func saveAsVault(_ sender: Any?) { vaultWindow?.requestAction("saveAsRequested") }
  @objc private func saveVault(_ sender: Any?) { vaultWindow?.requestAction("saveRequested") }
  @objc private func lockVault(_ sender: Any?) { vaultWindow?.lockVault() }
  @objc private func closeVault(_ sender: Any?) { vaultWindow?.performClose(sender) }
  private func editingSelector(_ action: Selector?) -> Selector? {
    if action == #selector(copySelection(_:)) { return NSSelectorFromString("copy:") }
    if action == #selector(cutSelection(_:)) { return NSSelectorFromString("cut:") }
    if action == #selector(selectAllText(_:)) { return NSSelectorFromString("selectAll:") }
    return nil
  }
  private var editingWindow: NSWindow? { NSApp.modalWindow ?? NSApp.keyWindow ?? NSApp.mainWindow ?? vaultWindow }
  private func routeEditing(_ name: String, native: Selector, sender: Any?) {
    if let window = editingWindow as? MainFlutterWindow {
      if let editor = window.secureInputEditor {
        if name == "selectAll" { NSApp.sendAction(native, to: editor, from: sender) }
        return
      }
      window.requestEditingCommand(name)
    } else { NSApp.sendAction(native, to: nil, from: sender) }
  }
  @objc private func copySelection(_ sender: Any?) { routeEditing("copy", native: NSSelectorFromString("copy:"), sender: sender) }
  @objc private func cutSelection(_ sender: Any?) { routeEditing("cut", native: NSSelectorFromString("cut:"), sender: sender) }
  @objc private func selectAllText(_ sender: Any?) { routeEditing("selectAll", native: NSSelectorFromString("selectAll:"), sender: sender) }
  func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
    if let selector = editingSelector(menuItem.action) {
      if let window = editingWindow as? MainFlutterWindow {
        if window.secureInputEditor != nil { return selector == NSSelectorFromString("selectAll:") }
        guard let editor = window.firstResponder as? NSTextView else { return false }
        return selector == NSSelectorFromString("selectAll:") || editor.selectedRange().length > 0
      }
      guard let target = NSApp.target(forAction: selector) else { return false }
      let original = NSMenuItem(title: menuItem.title, action: selector, keyEquivalent: menuItem.keyEquivalent)
      return (target as? NSMenuItemValidation)?.validateMenuItem(original) ?? true
    }
    if menuItem.action == #selector(lockVault(_:)) { return vaultWindow != nil }
    guard vaultWindow?.canUseCommands == true else { return false }
    if menuItem.action == #selector(findVault(_:)) { return vaultWindow?.canSearch == true }
    if menuItem.action == #selector(newEntry(_:)) { return vaultWindow?.canCreateEntry == true }
    if menuItem.action == #selector(saveAsVault(_:)) { return vaultWindow?.canSaveAs == true }
    if menuItem.action == #selector(saveVault(_:)) { return vaultWindow?.hasDirtyEdits == true && vaultWindow?.canSaveAs == true }
    return vaultWindow != nil
  }

  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard let window = sender.windows.compactMap({ $0 as? MainFlutterWindow }).first else { return .terminateNow }
    window.requestTermination { allowed in DispatchQueue.main.async { sender.reply(toApplicationShouldTerminate: allowed) } }
    return .terminateLater
  }
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
