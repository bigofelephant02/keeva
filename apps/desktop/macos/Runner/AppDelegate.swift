import Cocoa
import FlutterMacOS

enum NativeApplicationAppearance: String {
  case light, dark
}

protocol NativeApplicationWindowAccess {
  func showSettings() -> Bool
  func applyAppearance(_ appearance: NativeApplicationAppearance?)
  // False means the host cannot receive termination requests.
  func requestTermination(_ completion: @escaping (Bool) -> Void) -> Bool
}

struct AppKitApplicationWindowAccess: NativeApplicationWindowAccess {
  func showSettings() -> Bool {
    (NSApp.delegate as? AppDelegate)?.presentPreferences(nil) == true
  }

  func applyAppearance(_ appearance: NativeApplicationAppearance?) {
    switch appearance {
    case .light: NSApp?.appearance = NSAppearance(named: .aqua)
    case .dark: NSApp?.appearance = NSAppearance(named: .darkAqua)
    case nil: NSApp?.appearance = nil
    }
  }

  func requestTermination(_ completion: @escaping (Bool) -> Void) -> Bool {
    guard let delegate = NSApp.delegate as? AppDelegate else { return false }
    delegate.requestApplicationTermination(completion)
    return true
  }
}

enum NativeApplicationEvent {
  case systemLock
  case termination
  case inputActivity(uptime: TimeInterval)
  case sessionStatusTick
}

protocol NativeApplicationEvents {
  func subscribe(_ receive: @escaping @Sendable (NativeApplicationEvent) -> Void) -> () -> Void
}

struct AppKitApplicationEvents: NativeApplicationEvents {
  func subscribe(_ receive: @escaping @Sendable (NativeApplicationEvent) -> Void) -> () -> Void {
    let distributed = DistributedNotificationCenter.default()
    let workspace = NSWorkspace.shared.notificationCenter
    let application = NotificationCenter.default
    let registrations: [(NotificationCenter, NSObjectProtocol)] = [
      (distributed, NativeSystemLockEvents.observe(
        center: distributed, name: NSNotification.Name("com.apple.screenIsLocked")
      ) { receive(.systemLock) }),
      (workspace, NativeSystemLockEvents.observe(
        center: workspace, name: NSWorkspace.sessionDidResignActiveNotification
      ) { receive(.systemLock) }),
      (workspace, NativeSystemLockEvents.observe(
        center: workspace, name: NSWorkspace.willSleepNotification
      ) { receive(.systemLock) }),
      (application, NativeSystemLockEvents.observe(
        center: application, name: NSApplication.willTerminateNotification
      ) { receive(.termination) }),
    ]
    let monitor = NSEvent.addLocalMonitorForEvents(matching: [
      .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel,
      .mouseMoved, .leftMouseDragged, .rightMouseDragged,
    ]) { event in
      receive(.inputActivity(uptime: ProcessInfo.processInfo.systemUptime))
      return event
    }
    let statusTimer = Timer(timeInterval: 1, repeats: true) { _ in receive(.sessionStatusTick) }
    RunLoop.main.add(statusTimer, forMode: .common)
    return {
      statusTimer.invalidate()
      if let monitor { NSEvent.removeMonitor(monitor) }
      for (center, observer) in registrations { center.removeObserver(observer) }
    }
  }
}

@main
class AppDelegate: FlutterAppDelegate, NSMenuItemValidation {
  private var vaultWindow: MainFlutterWindow? { NSApp.windows.compactMap { $0 as? MainFlutterWindow }.first }
  private var settingsHost: SettingsWindowHost?
  private var terminationPending = false
  private var requestedExit: ((Bool) -> Void)?

  func requestApplicationTermination(_ result: @escaping (Bool) -> Void) {
    guard requestedExit == nil, !terminationPending else { result(false); return }
    requestedExit = result
    DispatchQueue.main.async { [weak self] in
      guard self?.requestedExit != nil, self?.terminationPending == false else { return }
      NSApp.terminate(nil)
    }
  }

  private func completeRequestedExit(_ allowed: Bool) {
    let result = requestedExit
    requestedExit = nil
    result?(allowed)
  }
  override func applicationWillFinishLaunching(_ notification: Notification) {
    super.applicationWillFinishLaunching(notification)
    // AppKit uses NSBackspaceCharacter for this menu equivalent (not the
    // character emitted by keyDown). XML 1.0 cannot encode that control value.
    func configureDeleteKeys(_ menu: NSMenu?) {
      for item in menu?.items ?? [] {
        if item.action == #selector(recycleSelection(_:)) {
          item.keyEquivalent = "\u{8}"
          item.keyEquivalentModifierMask = [.command]
        }
        configureDeleteKeys(item.submenu)
      }
    }
    configureDeleteKeys(NSApp.mainMenu)
  }
  private static let menuCommands: [Selector: (name: String, global: Bool)] = [
    #selector(showPreferences(_:)): ("settingsRequested", true),
    #selector(findVault(_:)): ("findRequested", false),
    #selector(toggleSidebar(_:)): ("toggleSidebarRequested", false),
    #selector(newVault(_:)): ("newRequested", true),
    #selector(newEntry(_:)): ("newEntryRequested", false),
    #selector(openVault(_:)): ("openRequested", true),
    #selector(showVaultSettings(_:)): ("vaultSettingsRequested", false),
    #selector(lockVault(_:)): ("lockRequested", false),
  ]

  private func menuTarget(_ selector: Selector) -> (window: MainFlutterWindow, name: String)? {
    guard let command = Self.menuCommands[selector],
          NSApp.modalWindow == nil, let window = vaultWindow,
          command.global || (editingWindow === window && window.attachedSheet == nil)
    else { return nil }
    return (window, command.name)
  }

  private func dispatchMenuCommand(_ selector: Selector) {
    guard let target = menuTarget(selector) else { return }
    target.window.requestAction(target.name)
  }

  @objc func showPreferences(_ sender: Any?) { dispatchMenuCommand(#selector(showPreferences(_:))) }
  func presentPreferences(_ sender: Any?) -> Bool {
    if let settingsHost { settingsHost.show(sender); return true }
    guard let vaultWindow, let host = SettingsWindowHost(
      vaultWindow: vaultWindow, backupDirectoryPicker: AppKitBackupDirectoryPicker(),
      backupLocation: NativeBackupDirectory.self, biometricCapabilities: vaultWindow.biometricCapabilities
    ) else { return false }
    settingsHost = host
    host.show(sender)
    return true
  }
  @objc private func findVault(_ sender: Any?) { dispatchMenuCommand(#selector(findVault(_:))) }
  @objc private func toggleSidebar(_ sender: Any?) { dispatchMenuCommand(#selector(toggleSidebar(_:))) }
  private func focusedCommandWindow() -> MainFlutterWindow? {
    guard let window = NSApp.keyWindow as? MainFlutterWindow,
          NSApp.modalWindow == nil, window.attachedSheet == nil,
          window.secureInputEditor == nil,
          !(window.firstResponder is NSTextView) else { return nil }
    return window
  }
  @objc private func editSelectedEntry(_ sender: Any?) { focusedCommandWindow()?.requestEntryCommand(recycle: false) }
  @objc private func recycleSelection(_ sender: Any?) { focusedCommandWindow()?.requestEntryCommand(recycle: true) }
  @objc private func newVault(_ sender: Any?) { dispatchMenuCommand(#selector(newVault(_:))) }
  @objc private func newEntry(_ sender: Any?) { dispatchMenuCommand(#selector(newEntry(_:))) }
  @objc private func openVault(_ sender: Any?) { dispatchMenuCommand(#selector(openVault(_:))) }
  @objc private func showVaultSettings(_ sender: Any?) { dispatchMenuCommand(#selector(showVaultSettings(_:))) }
  @objc private func lockVault(_ sender: Any?) { dispatchMenuCommand(#selector(lockVault(_:))) }
  @objc private func closeWindow(_ sender: Any?) { editingWindow?.performClose(sender) }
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
  private func nativeHistoryEnabled(_ editor: NSTextView, redo: Bool) -> Bool {
    editor.allowsUndo && (redo ? editor.undoManager?.canRedo == true : editor.undoManager?.canUndo == true)
  }
  private func routeHistory(redo: Bool, sender: Any?) {
    let selector = NSSelectorFromString(redo ? "redo:" : "undo:")
    if let window = editingWindow as? MainFlutterWindow {
      // A disabled secure editor must never fall through to a vault command.
      if window.secureInputEditor != nil { return }
      if let editor = window.firstResponder as? NSTextView {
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
      return focusedCommandWindow()?.entryMenuEnabled(recycle: menuItem.action == #selector(recycleSelection(_:))) == true
    }
    if menuItem.action == #selector(undoEditing(_:)) || menuItem.action == #selector(redoEditing(_:)) {
      let redo = menuItem.action == #selector(redoEditing(_:))
      menuItem.title = redo ? "重做" : "撤销"
      if let window = editingWindow as? MainFlutterWindow {
        if window.secureInputEditor != nil { return false }
        if let editor = window.firstResponder as? NSTextView {
          return nativeHistoryEnabled(editor, redo: redo)
        }
        if let title = window.historyMenuTitle(redo: redo) { menuItem.title = title }
        return window.historyMenuEnabled(redo: redo)
      }
      let selector = NSSelectorFromString(redo ? "redo:" : "undo:")
      guard let target = NSApp.target(forAction: selector) else { return false }
      let original = NSMenuItem(title: menuItem.title, action: selector, keyEquivalent: menuItem.keyEquivalent)
      return (target as? NSMenuItemValidation)?.validateMenuItem(original) ?? true
    }
    if menuItem.action == #selector(closeWindow(_:)) {
      return editingWindow?.styleMask.contains(.closable) == true
    }
    if let selector = editingSelector(menuItem.action) {
      if let window = editingWindow as? MainFlutterWindow {
        if window.secureInputEditor != nil { return selector == NSSelectorFromString("selectAll:") }
        if selector == NSSelectorFromString("selectAll:"), window.canSearch { return true }
        guard let editor = window.firstResponder as? NSTextView else { return false }
        return selector == NSSelectorFromString("selectAll:") || editor.selectedRange().length > 0
      }
      guard let target = NSApp.target(forAction: selector) else { return false }
      let original = NSMenuItem(title: menuItem.title, action: selector, keyEquivalent: menuItem.keyEquivalent)
      return (target as? NSMenuItemValidation)?.validateMenuItem(original) ?? true
    }
    guard let selector = menuItem.action, let target = menuTarget(selector) else { return false }
    return target.window.commandIsEnabled(target.name)
  }

  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    let window = vaultWindow
    guard window != nil || settingsHost != nil else {
      completeRequestedExit(true)
      return .terminateNow
    }
    terminationPending = true
    let conflictExit = requestedExit != nil
    func finish(_ allowed: Bool) {
      DispatchQueue.main.async {
        self.terminationPending = false
        self.completeRequestedExit(allowed)
        sender.reply(toApplicationShouldTerminate: allowed)
      }
    }
    func closeVault(_ settingsReady: Bool) {
      guard settingsReady, let window else { finish(settingsReady); return }
      window.requestTermination(conflictExit: conflictExit, finish)
    }
    if let settingsHost {
      settingsHost.flush(closeVault)
    } else {
      closeVault(true)
    }
    return .terminateLater
  }
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
