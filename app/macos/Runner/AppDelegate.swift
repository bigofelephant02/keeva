import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate, NSMenuDelegate, NSMenuItemValidation {
  private enum Termination { case running, checking, draining, ready }
  private var termination = Termination.running
  private var closeRequests = AppCloseRequests()
  // FlutterAppDelegate exposes a weak nib outlet. Keep the resident engine while its window is hidden.
  private var residentWindow: MainFlutterWindow?
  private var statusItem: NSStatusItem?
  private var statusPresentation: StatusPresentation?
  private weak var trackingMenu: NSMenu?

  private struct StatusPresentation: Equatable {
    struct Action: Equatable {
      let id: String
      let title: String
      let enabled: Bool
    }
    let header: String
    let actions: [Action]
  }

  private final class Selection {
    weak var platform: PlatformChannel?
    let reference: String
    init(_ platform: PlatformChannel, _ reference: String) {
      self.platform = platform
      self.reference = reference
    }
  }

  private var mainPlatform: PlatformChannel? { residentWindow?.platform }

  override func applicationWillFinishLaunching(_ notification: Notification) {
    super.applicationWillFinishLaunching(notification)
    residentWindow = mainFlutterWindow as? MainFlutterWindow
    for menu in NSApp.mainMenu?.items.compactMap(\.submenu) ?? []
      where menu.items.contains(where: { $0.action == #selector(selectCommand(_:)) }) {
      menu.delegate = self
    }
    #if DEBUG
    if let menu = NSApp.windowsMenu ?? NSApp.mainMenu?.items.first?.submenu {
      menu.addItem(.separator())
      let item = menu.addItem(withTitle: "允许窗口共享（仅 Debug）",
                              action: #selector(toggleDebugWindowSharing(_:)), keyEquivalent: "")
      item.target = self
      item.state = MenuWindow.debugScreenCaptureAllowed ? .on : .off
    }
    #endif
  }

  #if DEBUG
  @objc private func toggleDebugWindowSharing(_ item: NSMenuItem) {
    MenuWindow.setDebugScreenCaptureAllowed(!MenuWindow.debugScreenCaptureAllowed)
    item.state = MenuWindow.debugScreenCaptureAllowed ? .on : .off
  }
  #endif

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
    if termination == .running { _ = activateMainWindow() }
    return false
  }

  func activateMainWindow() -> Bool {
    guard let window = residentWindow ?? mainFlutterWindow else { return false }
    window.activate()
    return true
  }

  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if termination == .ready { return .terminateNow }
    guard termination == .running, closeRequests.requestTermination(), !hasNativeModal else { return .terminateCancel }
    guard let channel = mainPlatform else { return .terminateNow }
    termination = .checking
    DispatchQueue.main.async {
      ChildWindows.approveTermination { approved in
        guard approved else { return self.cancelTermination() }
        if let main = self.residentWindow, main.isVisible || main.isMiniaturized { main.activate() }
        channel.requestClose(id: UUID().uuidString, scope: "process") { approved in
          if approved { self.drainAndTerminate(sender, channel) } else { self.cancelTermination() }
        }
      }
    }
    return .terminateCancel
  }

  private func cancelTermination() {
    ChildWindows.cancelTermination()
    termination = .running
  }

  func requestWindowClose(_ window: MainFlutterWindow) {
    guard termination == .running, !hasNativeModal, let channel = window.platform,
          let request = closeRequests.begin() else { return }
    DispatchQueue.main.async {
      channel.requestClose(id: request.uuidString, scope: "window") { approved in
        guard let terminate = self.closeRequests.finish(request) else { return }
        // An approved request already applied the Rust hideWindow effect.
        if approved && terminate { self.requestApplicationTermination(NSApp) }
      }
    }
  }

  func requestApplicationTermination(_ sender: NSApplication) {
    guard termination == .running, closeRequests.requestTermination() else { return }
    sender.terminate(nil)
  }

  private func drainAndTerminate(_ sender: NSApplication, _ channel: PlatformChannel) {
    termination = .draining
    let draining = DispatchGroup()
    draining.enter()
    channel.prepareToClose(windowOnly: false) { draining.leave() }
    draining.enter()
    ChildWindows.closeAll { draining.leave() }
    draining.notify(queue: .main) {
      self.removeStatusItem()
      self.termination = .ready
      sender.terminate(nil)
    }
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

  private var hasNativeModal: Bool {
    NSApp.modalWindow != nil || NSApp.windows.contains { $0.attachedSheet != nil }
  }

  private var foregroundPlatform: PlatformChannel? {
    guard !hasNativeModal, let window = NSApp.keyWindow, window.isVisible else { return nil }
    if let main = window as? MainFlutterWindow { return main.platform }
    return (window as? SettingsWindow)?.platform
  }

  private static let nativeTextActions = ["undo", "redo", "cut", "copy", "paste", "delete", "selectAll"]

  private func platform(for item: NSMenuItem) -> PlatformChannel? {
    guard termination == .running, !hasNativeModal, let id = item.identifier?.rawValue else { return nil }
    if item.menu === statusItem?.menu {
      let children = NSApp.windows.compactMap { $0 as? SettingsWindow }
      guard MenuWindow.permitsStatusAction(id, in: children),
            statusPresentation?.actions.first(where: { $0.id == id })?.enabled == true else { return nil }
      return mainPlatform
    }
    if id == "appSettings", NSApp.keyWindow == nil { return mainPlatform }
    return foregroundPlatform
  }

  private func bind(_ menu: NSMenu) {
    guard menu !== trackingMenu else { return }
    let status = statusItem?.menu === menu
    let foreground = foregroundPlatform
    for item in menu.items {
      guard let id = item.identifier?.rawValue,
            item.action == #selector(selectCommand(_:)) || Self.nativeTextActions.contains(id) else { continue }
      // Native panels retain the system responder chain for their own text fields.
      if !status, foreground == nil, NSApp.keyWindow != nil, Self.nativeTextActions.contains(id) {
        item.target = nil
        item.action = NSSelectorFromString(id + ":")
        item.representedObject = nil
        continue
      }
      var selection: Selection?
      if let platform = platform(for: item), let reference = platform.menuReferences[id] {
        selection = Selection(platform, reference)
      }
      item.target = self
      item.action = #selector(selectCommand(_:))
      item.representedObject = selection
      if status { item.isEnabled = selection != nil }
    }
  }

  func menuNeedsUpdate(_ menu: NSMenu) { bind(menu) }

  func menuWillOpen(_ menu: NSMenu) {
    // menuNeedsUpdate prepared the items. Freeze them for this tracking session.
    trackingMenu = menu
    // Refreshing the hidden window here can invalidate the frozen status commands.
    if menu !== statusItem?.menu {
      foregroundPlatform?.menuSelected("menuOpened")
    }
  }

  func menuDidClose(_ menu: NSMenu) {
    // AppKit can send the selected action after menuDidClose. Keep its target for this turn.
    DispatchQueue.main.async { [weak self] in
      guard let self, self.trackingMenu === menu else { return }
      self.trackingMenu = nil
      if self.statusItem?.menu === menu { self.refreshStatusMenu() }
      self.refreshMenus()
    }
  }

  func refreshMenus() {
    for item in NSApp.mainMenu?.items ?? [] {
      guard let menu = item.submenu, menu.delegate === self, menu !== trackingMenu else { continue }
      bind(menu)
      menu.update()
    }
    if let menu = statusItem?.menu { bind(menu) }
  }

  func validateMenuItem(_ item: NSMenuItem) -> Bool {
    #if DEBUG
    if item.action == #selector(toggleDebugWindowSharing(_:)) {
      item.state = MenuWindow.debugScreenCaptureAllowed ? .on : .off
      return true
    }
    #endif
    guard item.action == #selector(selectCommand(_:)) else { return true }
    guard let source = (item.representedObject as? Selection)?.platform else { return false }
    return source === platform(for: item)
  }

  @objc func selectCommand(_ item: NSMenuItem) {
    guard let selection = item.representedObject as? Selection, let source = selection.platform,
          source === platform(for: item) else { return }
    source.menuSelected(selection.reference)
  }

  func setStatusItem(_ arguments: Any?) -> Bool {
    guard let arguments, !(arguments is NSNull) else { removeStatusItem(); return true }
    guard let fields = arguments as? [String: Any], let header = fields["header"] as? String,
          let input = fields["actions"] as? [[String: Any]] else { return false }
    var actions: [StatusPresentation.Action] = []
    for fields in input {
      guard let id = fields["id"] as? String, let title = fields["title"] as? String,
            let enabled = fields["enabled"] as? Bool else { return false }
      actions.append(.init(id: id, title: title, enabled: enabled))
    }
    let presentation = StatusPresentation(header: header, actions: actions)
    guard presentation != statusPresentation else { return true }
    statusPresentation = presentation
    if statusItem == nil {
      let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
      item.button?.image = MenuWindow.statusBarIcon()
      item.button?.setAccessibilityLabel("Keelune")
      let menu = NSMenu(title: "Keelune")
      menu.delegate = self
      menu.autoenablesItems = false
      item.menu = menu
      statusItem = item
    }
    if statusItem?.menu !== trackingMenu { refreshStatusMenu() }
    return true
  }

  private func refreshStatusMenu() {
    guard let menu = statusItem?.menu, let presentation = statusPresentation else { return }
    menu.removeAllItems()
    menu.addItem(withTitle: presentation.header, action: nil, keyEquivalent: "").isEnabled = false
    menu.addItem(.separator())
    for action in presentation.actions {
      let item = menu.addItem(withTitle: action.title, action: #selector(selectCommand(_:)), keyEquivalent: "")
      item.identifier = .init(action.id)
    }
    bind(menu)
  }

  private func removeStatusItem() {
    if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
    statusItem = nil
    statusPresentation = nil
  }
}
