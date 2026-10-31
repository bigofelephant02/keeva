import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate, NSMenuItemValidation {
  private var vaultWindow: MainFlutterWindow? { NSApp.windows.compactMap { $0 as? MainFlutterWindow }.first }
  private var settingsHost: SettingsWindowHost?
  override func applicationWillFinishLaunching(_ notification: Notification) {
    super.applicationWillFinishLaunching(notification)
    // AppKit uses NSBackspaceCharacter for this menu equivalent (not the
    // character emitted by keyDown). XML 1.0 cannot encode that control value.
    func configureEntryKeys(_ menu: NSMenu?) {
      for item in menu?.items ?? [] {
        if item.action == #selector(recycleSelection(_:)) {
          item.keyEquivalent = "\u{8}"
          item.keyEquivalentModifierMask = [.command]
        }
        configureEntryKeys(item.submenu)
      }
    }
    configureEntryKeys(NSApp.mainMenu)
    // Register both Flutter engines before AppKit enables accessibility for the
    // application. A lazily created engine misses that initial activation.
    if let vaultWindow { settingsHost = SettingsWindowHost(vaultWindow: vaultWindow) }
  }
  @objc func showPreferences(_ sender: Any?) { vaultWindow?.requestAction("settingsRequested") }
  func presentPreferences(_ sender: Any?) {
    if let settingsHost { settingsHost.show(sender); return }
    guard let vaultWindow, let host = SettingsWindowHost(vaultWindow: vaultWindow) else { NSSound.beep(); return }
    settingsHost = host
    host.show(sender)
  }
  @objc private func showHelp(_ sender: Any?) { vaultWindow?.requestAction("helpRequested") }
  @objc private func findVault(_ sender: Any?) { vaultWindow?.requestAction("findRequested") }
  @objc private func toggleSidebar(_ sender: Any?) { vaultWindow?.requestAction("toggleSidebarRequested") }
  private func entryCommandWindow() -> MainFlutterWindow? {
    guard let window = NSApp.keyWindow as? MainFlutterWindow,
          NSApp.modalWindow == nil, window.attachedSheet == nil,
          window.secureInputEditor == nil, window.searchInputEditor == nil,
          !(window.firstResponder is NSTextView) else { return nil }
    return window
  }
  @objc private func editSelectedEntry(_ sender: Any?) { entryCommandWindow()?.requestEntryCommand(recycle: false) }
  @objc private func recycleSelection(_ sender: Any?) { entryCommandWindow()?.requestEntryCommand(recycle: true) }
  @objc private func newVault(_ sender: Any?) { vaultWindow?.requestAction("newRequested") }
  @objc private func newEntry(_ sender: Any?) { vaultWindow?.requestAction("newEntryRequested") }
  @objc private func recoverDrafts(_ sender: Any?) { vaultWindow?.requestAction("recoveryRequested") }
  @objc private func openRecentVault(_ sender: Any?) { vaultWindow?.requestAction("openRecentRequested") }
  @objc private func openVault(_ sender: Any?) { vaultWindow?.requestAction("openRequested") }
  @objc private func browseVaultBackups(_ sender: Any?) { vaultWindow?.requestAction("backupListRequested") }
  @objc private func showVaultSettings(_ sender: Any?) { vaultWindow?.requestAction("vaultSettingsRequested") }
  @objc private func manualBackup(_ sender: Any?) { vaultWindow?.requestAction("manualBackupRequested") }
  @objc private func saveAsVault(_ sender: Any?) { vaultWindow?.requestAction("saveAsRequested") }
  @objc private func saveVault(_ sender: Any?) { vaultWindow?.requestAction("saveRequested") }
  @objc private func lockVault(_ sender: Any?) { vaultWindow?.requestAction("lockRequested") }
  @objc private func closeVault(_ sender: Any?) { editingWindow?.performClose(sender) }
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
      if let editor = window.searchInputEditor { NSApp.sendAction(native, to: editor, from: sender); return }
      window.requestEditingCommand(name)
    } else { NSApp.sendAction(native, to: nil, from: sender) }
  }
  @objc private func copySelection(_ sender: Any?) { routeEditing("copy", native: NSSelectorFromString("copy:"), sender: sender) }
  @objc private func cutSelection(_ sender: Any?) { routeEditing("cut", native: NSSelectorFromString("cut:"), sender: sender) }
  @objc private func selectAllText(_ sender: Any?) { routeEditing("selectAll", native: NSSelectorFromString("selectAll:"), sender: sender) }
  private func nativeHistoryEnabled(_ editor: NSTextView, redo: Bool) -> Bool {
    editor.allowsUndo && (redo ? editor.undoManager?.canRedo == true : editor.undoManager?.canUndo == true)
  }
  private func routeHistory(redo: Bool, sender: Any?) {
    let selector = NSSelectorFromString(redo ? "redo:" : "undo:")
    if let window = editingWindow as? MainFlutterWindow {
      // A disabled secure editor must never fall through to a vault command.
      if window.secureInputEditor != nil { return }
      if let editor = window.searchInputEditor ?? (window.firstResponder as? NSTextView) {
        if nativeHistoryEnabled(editor, redo: redo) { NSApp.sendAction(selector, to: editor, from: sender) }
        return
      }
      window.requestHistoryCommand(redo: redo)
    } else { NSApp.sendAction(selector, to: nil, from: sender) }
  }
  @objc private func undoEditing(_ sender: Any?) { routeHistory(redo: false, sender: sender) }
  @objc private func redoEditing(_ sender: Any?) { routeHistory(redo: true, sender: sender) }
  func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
    if menuItem.action == #selector(editSelectedEntry(_:)) || menuItem.action == #selector(recycleSelection(_:)) {
      return entryCommandWindow()?.entryMenuEnabled(recycle: menuItem.action == #selector(recycleSelection(_:))) == true
    }
    if menuItem.action == #selector(undoEditing(_:)) || menuItem.action == #selector(redoEditing(_:)) {
      let redo = menuItem.action == #selector(redoEditing(_:))
      menuItem.title = redo ? "重做" : "撤销"
      if let window = editingWindow as? MainFlutterWindow {
        if window.secureInputEditor != nil { return false }
        if let editor = window.searchInputEditor ?? (window.firstResponder as? NSTextView) {
          return nativeHistoryEnabled(editor, redo: redo)
        }
        menuItem.title = window.historyMenuTitle(redo: redo)
        return window.historyMenuEnabled(redo: redo)
      }
      let selector = NSSelectorFromString(redo ? "redo:" : "undo:")
      guard let target = NSApp.target(forAction: selector) else { return false }
      let original = NSMenuItem(title: menuItem.title, action: selector, keyEquivalent: menuItem.keyEquivalent)
      return (target as? NSMenuItemValidation)?.validateMenuItem(original) ?? true
    }
    if menuItem.action == #selector(closeVault(_:)) {
      return editingWindow?.styleMask.contains(.closable) == true
    }
    if let selector = editingSelector(menuItem.action) {
      if let window = editingWindow as? MainFlutterWindow {
        if window.secureInputEditor != nil { return selector == NSSelectorFromString("selectAll:") }
        if let editor = window.searchInputEditor {
          return selector == NSSelectorFromString("selectAll:") || editor.selectedRange().length > 0
        }
        if selector == NSSelectorFromString("selectAll:"), window.canSearch { return true }
        guard let editor = window.firstResponder as? NSTextView else { return false }
        return selector == NSSelectorFromString("selectAll:") || editor.selectedRange().length > 0
      }
      guard let target = NSApp.target(forAction: selector) else { return false }
      let original = NSMenuItem(title: menuItem.title, action: selector, keyEquivalent: menuItem.keyEquivalent)
      return (target as? NSMenuItemValidation)?.validateMenuItem(original) ?? true
    }
    let messages: [Selector: String] = [
      #selector(showHelp(_:)): "helpRequested", #selector(showPreferences(_:)): "settingsRequested",
      #selector(findVault(_:)): "findRequested", #selector(toggleSidebar(_:)): "toggleSidebarRequested",
      #selector(newVault(_:)): "newRequested", #selector(newEntry(_:)): "newEntryRequested",
      #selector(recoverDrafts(_:)): "recoveryRequested", #selector(openRecentVault(_:)): "openRecentRequested",
      #selector(openVault(_:)): "openRequested", #selector(browseVaultBackups(_:)): "backupListRequested",
      #selector(showVaultSettings(_:)): "vaultSettingsRequested", #selector(manualBackup(_:)): "manualBackupRequested",
      #selector(saveAsVault(_:)): "saveAsRequested", #selector(saveVault(_:)): "saveRequested",
      #selector(lockVault(_:)): "lockRequested"
    ]
    guard let selector = menuItem.action, let name = messages[selector],
          NSApp.modalWindow == nil, let window = vaultWindow else { return false }
    let global: Set<String> = ["settingsRequested", "helpRequested", "openRequested", "newRequested", "openRecentRequested", "recoveryRequested"]
    guard global.contains(name) || (editingWindow === window && window.attachedSheet == nil) else { return false }
    return window.commandIsEnabled(name)
  }

  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard let window = sender.windows.compactMap({ $0 as? MainFlutterWindow }).first else { return .terminateNow }
    window.requestTermination { [weak self] allowed in DispatchQueue.main.async {
      guard allowed else { sender.reply(toApplicationShouldTerminate: false); return }
      if let settings = self?.settingsHost {
        settings.flush { sender.reply(toApplicationShouldTerminate: true) }
      } else { sender.reply(toApplicationShouldTerminate: true) }
    } }
    return .terminateLater
  }
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
