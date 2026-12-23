import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate, NSMenuDelegate, NSMenuItemValidation {
  private enum Termination { case running, draining, ready }
  private var termination = Termination.running
  private var engineLifecycle = MainEngineLifecycle()
  private var mainTeardownGroup: DispatchGroup?
  // Hold the active main window while attached; cleared during headless Option C teardown.
  private var residentWindow: MainFlutterWindow?
  private var statusItem: NSStatusItem?
  private var statusPresentation: StatusItemPresentation?
  private weak var trackingMenu: NSMenu?
  private var systemObservers: [(NotificationCenter, NSObjectProtocol)] = []

  private final class Selection {
    weak var platform: PlatformChannel?
    let reference: String
    let isStatusItem: Bool
    init(platform: PlatformChannel?, reference: String, isStatusItem: Bool) {
      self.platform = platform
      self.reference = reference
      self.isStatusItem = isStatusItem
    }
  }

  private var mainPlatform: PlatformChannel? { residentWindow?.platform }

  override func applicationWillFinishLaunching(_ notification: Notification) {
    super.applicationWillFinishLaunching(notification)
    residentWindow = mainFlutterWindow as? MainFlutterWindow
    KeevaHostBridge.shared.start(appDelegate: self)
    if residentWindow?.attachInitialEngine() == true {
      _ = engineLifecycle.adoptRunningEngine()
    }
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(windowDidBecomeKey(_:)),
      name: NSWindow.didBecomeKeyNotification,
      object: nil
    )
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

  override func applicationDidFinishLaunching(_ notification: Notification) {
    super.applicationDidFinishLaunching(notification)
    KeevaHostBridge.shared.start(appDelegate: self)
    installSystemEventObservers()
  }

  override func applicationWillTerminate(_ notification: Notification) {
    removeSystemEventObservers()
    KeevaHostBridge.shared.shutdown()
    super.applicationWillTerminate(notification)
  }

  private func installSystemEventObservers() {
    removeSystemEventObservers()
    observeSystemEvent(
      DistributedNotificationCenter.default(),
      Notification.Name("com.apple.screenIsLocked"),
      .screenLocked
    )
    observeSystemEvent(
      NSWorkspace.shared.notificationCenter,
      NSWorkspace.willSleepNotification,
      .willSleep
    )
    observeSystemEvent(
      NSWorkspace.shared.notificationCenter,
      NSWorkspace.didWakeNotification,
      .didWake
    )
    observeSystemEvent(
      NotificationCenter.default,
      NSApplication.didBecomeActiveNotification,
      .appActivated
    )
    observeSystemEvent(
      NotificationCenter.default,
      NSApplication.didResignActiveNotification,
      .appDeactivated
    )
  }

  private func observeSystemEvent(
    _ center: NotificationCenter,
    _ name: Notification.Name,
    _ event: KeevaHostSystemEvent
  ) {
    let token = center.addObserver(forName: name, object: nil, queue: .main) { _ in
      KeevaHostBridge.shared.reportSystemEvent(event)
    }
    systemObservers.append((center, token))
  }

  private func removeSystemEventObservers() {
    for (center, token) in systemObservers {
      center.removeObserver(token)
    }
    systemObservers.removeAll()
  }

  func activePresentationWindow() -> NSWindow? {
    if let key = NSApp.keyWindow, key.isVisible { return key }
    if let main = residentWindow, main.isVisible { return main }
    return NSApp.windows.first { $0.isVisible && $0 is MenuWindow }
  }

  @objc private func windowDidBecomeKey(_ notification: Notification) {
    refreshMenus()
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
    guard termination == .running else { return false }
    switch engineLifecycle.requestStart() {
    case .start(let generation):
      return startMainWindow(generation: generation)
    case .revealExisting:
      guard let window = residentWindow else { return false }
      window.revealForActivation()
      window.activate()
      return true
    case .queuedBehindTeardown:
      return true
    case .ignoredTerminating:
      return false
    }
  }

  private func startMainWindow(generation: UInt64) -> Bool {
    guard let window = MainFlutterWindow.makeProgrammatic() else {
      handleTeardownCompletion(engineLifecycle.abortStart(generation: generation))
      return false
    }
    residentWindow = window
    _ = engineLifecycle.markRunning(generation: generation)
    window.activate()
    refreshMenus()
    return true
  }

  func hideMainWindow() -> Bool {
    switch engineLifecycle.requestTeardown() {
    case .alreadyHeadless, .alreadyDraining:
      return true
    case .begin(let generation):
      guard let main = residentWindow else {
        handleTeardownCompletion(engineLifecycle.finishTeardown(generation: generation))
        return true
      }
      // Step 1: cancel pending reveal and window-scoped operations while keeping Touch ID memory.
      main.cancelStartupRevealForHide()
      KeevaHostBridge.shared.cancelWindowOperations(closingStore: false)
      // Step 2: persist frame and detach SecureKeyboardGuard before dropping window reference.
      main.saveFrame(usingName: main.frameAutosaveName)
      main.setFrameAutosaveName("")
      SecureKeyboardGuard.shared.detach(main)
      // Steps 3-4: hide immediately and detach FlutterView to stop CVDisplayLink before engine shutdown.
      main.orderOut(nil)
      main.contentViewController = nil
      main.delegate = nil
      main.unregisterDraggedTypes()
      main.close()
      if mainFlutterWindow === main {
        mainFlutterWindow = nil
      }
      let platform = main.platform
      let engine = main.takeEngineForTeardown()
      if residentWindow === main {
        residentWindow = nil
      }
      refreshMenus()

      let group = DispatchGroup()
      group.enter()
      mainTeardownGroup = group
      let finalize: () -> Void = { [weak self] in
        // Step 6: clear viewController and shut down engine once on the next main run-loop turn.
        DispatchQueue.main.async {
          if let engine {
            engine.viewController = nil
            engine.shutDownEngine()
          }
          guard let self else {
            group.leave()
            return
          }
          if self.mainTeardownGroup === group {
            self.mainTeardownGroup = nil
          }
          let completion = self.engineLifecycle.finishTeardown(generation: generation)
          group.leave()
          self.handleTeardownCompletion(completion)
        }
      }
      if let platform {
        // Steps 2-3: synchronous Dart unmount + drain, detach security/handlers, setUIAttached(false).
        platform.prepareToClose(completion: finalize)
      } else {
        KeevaHostBridge.shared.setUIAttached(windowId: "main", attached: false)
        finalize()
      }
      return true
    }
  }

  private func handleTeardownCompletion(_ completion: MainEngineLifecycle.TeardownCompletion) {
    switch completion {
    case .idle, .ignoredStale:
      break
    case .restart(let generation):
      guard termination == .running else { return }
      _ = startMainWindow(generation: generation)
    case .terminate:
      break
    }
  }

  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if termination == .ready { return .terminateNow }
    guard termination != .draining, !hasNativeModal else { return .terminateCancel }
    guard KeevaHostBridge.shared.isInitialized else { return .terminateNow }
    let secondaryIds = ChildWindows.orderedOpenIds()
    DispatchQueue.main.async {
      KeevaHostBridge.shared.beginCloseCoordination(kind: .termination, secondaryIds: secondaryIds)
    }
    return .terminateCancel
  }

  func requestWindowClose(_ window: MainFlutterWindow) {
    guard termination == .running, !hasNativeModal else { return }
    DispatchQueue.main.async {
      KeevaHostBridge.shared.beginCloseCoordination(kind: .window, secondaryIds: [])
    }
  }

  func requestApplicationTermination(_ sender: NSApplication) {
    guard termination == .running else { return }
    sender.terminate(nil)
  }

  func promptWindowClose(
    requestId: String,
    windowId: String,
    scope: String,
    completion: @escaping (Bool) -> Void
  ) {
    guard termination == .running else {
      completion(false)
      return
    }
    if windowId == "main" {
      if engineLifecycle.isHeadless || engineLifecycle.isDraining {
        completion(true)
        return
      }
      guard let main = residentWindow, let channel = main.platform else {
        completion(true)
        return
      }
      channel.requestClose(id: requestId, scope: scope) { outcome in
        completion((try? outcome.get()) == true)
      }
      return
    }
    guard let window = ChildWindows.window(for: windowId), let channel = window.platform else {
      completion(false)
      return
    }
    ChildWindows.beginPrompt(requestId: requestId, id: windowId, window: window)
    channel.requestClose(id: requestId, scope: scope) { outcome in
      let approved = (try? outcome.get()) == true
      ChildWindows.finishPrompt(requestId: requestId, id: windowId, approved: approved)
      completion(approved)
    }
  }

  func hideSecondaryWindow(_ windowId: String) {
    guard termination == .running else { return }
    _ = ChildWindows.hideSecondaryWindow(id: windowId)
  }

  func restoreSecondaryWindows(_ windowIds: [String]) {
    guard termination == .running else { return }
    ChildWindows.restoreSecondaryWindows(ids: windowIds)
  }

  func completeTermination(closeWindowIds: [String]) {
    guard termination == .running else { return }
    termination = .draining
    _ = engineLifecycle.requestTermination()
    ChildWindows.beginTerminationDraining()
    KeevaHostBridge.shared.cancelWindowOperations(closingStore: true)

    let draining = DispatchGroup()
    if let pendingMain = mainTeardownGroup {
      draining.enter()
      pendingMain.notify(queue: .main) { draining.leave() }
    } else if let main = residentWindow {
      let closingGen: UInt64?
      if case .begin(let gen) = engineLifecycle.requestTeardown() {
        closingGen = gen
      } else {
        closingGen = nil
      }
      main.cancelStartupRevealForHide()
      main.saveFrame(usingName: main.frameAutosaveName)
      main.setFrameAutosaveName("")
      main.platform?.detachForShutdown()
      main.orderOut(nil)
      main.contentViewController = nil
      main.delegate = nil
      main.unregisterDraggedTypes()
      main.close()
      if mainFlutterWindow === main {
        mainFlutterWindow = nil
      }
      let engine = main.takeEngineForTeardown()
      residentWindow = nil
      draining.enter()
      DispatchQueue.main.async {
        if let engine {
          engine.viewController = nil
          engine.shutDownEngine()
        }
        if let closingGen {
          _ = self.engineLifecycle.finishTeardown(generation: closingGen)
        }
        draining.leave()
      }
    }

    draining.enter()
    ChildWindows.closeWindows(ids: closeWindowIds) { draining.leave() }
    draining.notify(queue: .main) {
      self.removeStatusItem()
      self.termination = .ready
      KeevaHostBridge.shared.shutdown()
      DispatchQueue.main.async { NSApp.terminate(nil) }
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
    guard let id = item.identifier?.rawValue else { return nil }
    return MenuCommandRouting.target(
      itemId: id,
      isStatusMenu: item.menu === statusItem?.menu,
      isRunning: termination == .running,
      hasNativeModal: hasNativeModal,
      statusPresentation: statusPresentation,
      mainChannel: mainPlatform,
      foregroundChannel: foregroundPlatform
    )
  }

  private func bind(_ menu: NSMenu) {
    guard menu !== trackingMenu else { return }
    let status = statusItem?.menu === menu
    let foreground = foregroundPlatform
    let hiddenIds = (foreground ?? mainPlatform)?.hiddenMenuIds ?? []
    for item in menu.items {
      guard let id = item.identifier?.rawValue,
            item.action == #selector(selectCommand(_:)) || Self.nativeTextActions.contains(id) else { continue }
      // Native panels retain the system responder chain for their own text fields.
      if !status, foreground == nil, NSApp.keyWindow != nil, Self.nativeTextActions.contains(id) {
        item.isHidden = false
        item.target = nil
        item.action = NSSelectorFromString(id + ":")
        item.representedObject = nil
        continue
      }
      if !status { item.isHidden = hiddenIds.contains(id) }
      var selection: Selection?
      if status, termination == .running, !hasNativeModal,
         let action = statusPresentation?.action(id), action.enabled, !action.reference.isEmpty {
        selection = Selection(platform: nil, reference: action.reference, isStatusItem: true)
      } else if !status, !item.isHidden, let platform = platform(for: item), let reference = platform.menuReferences[id] {
        selection = Selection(platform: platform, reference: reference, isStatusItem: false)
      }
      item.target = self
      item.action = #selector(selectCommand(_:))
      item.representedObject = selection
      if status { item.isEnabled = selection != nil }
    }
    MenuWindow.collapseSeparators(in: menu)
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
      if self.statusItem?.menu === menu {
        if self.statusPresentation == nil { self.removeStatusItem() } else { self.refreshStatusMenu() }
      }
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
    guard !item.isHidden, let selection = item.representedObject as? Selection else { return false }
    if selection.isStatusItem {
      guard let id = item.identifier?.rawValue else { return false }
      return termination == .running && !hasNativeModal && statusPresentation?.isActionEnabled(id) == true
    }
    guard let source = selection.platform else { return false }
    return source === platform(for: item)
  }

  @objc func selectCommand(_ item: NSMenuItem) {
    guard let selection = item.representedObject as? Selection else { return }
    if selection.isStatusItem {
      guard let id = item.identifier?.rawValue,
            termination == .running,
            !hasNativeModal,
            statusPresentation?.isActionEnabled(id) == true else { return }
      KeevaHostBridge.shared.executeStatusAction(selection.reference)
      return
    }
    guard let source = selection.platform, source === platform(for: item) else { return }
    source.menuSelected(selection.reference)
  }

  func setStatusItem(_ arguments: Any?) -> Bool {
    guard let arguments, !(arguments is NSNull) else {
      statusPresentation = nil
      if statusItem?.menu !== trackingMenu { removeStatusItem() }
      return true
    }
    guard let presentation = StatusItemPresentation(arguments: arguments) else { return false }
    guard presentation != statusPresentation else { return true }
    statusPresentation = presentation
    if statusItem == nil {
      let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
      item.button?.image = MenuWindow.statusBarIcon()
      item.button?.setAccessibilityLabel("Keeva")
      let menu = NSMenu(title: "Keeva")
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
      if action.separatorBefore { menu.addItem(.separator()) }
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
