import Cocoa
import FlutterMacOS

class MainFlutterWindow: MenuWindow, NSWindowDelegate, WindowPresentationConfigurable {
  private(set) var platform: PlatformChannel?
  private(set) var engine: FlutterEngine?
  private(set) var controller: FlutterViewController?
  private var didStartEngine = false
  private var didShutDownEngine = false
  private let presentationController = WindowPresentationController()
  private var startupReveal: StartupWindowRevealController?

  override func awakeFromNib() {
    styleMask.insert(.fullSizeContentView)
    titlebarAppearsTransparent = true
    titleVisibility = .hidden
    isMovableByWindowBackground = false
    isReleasedWhenClosed = false
    backgroundColor = WindowPresentation.defaultCanvasColor
    alphaValue = 0
    super.awakeFromNib()
  }

  @discardableResult
  func attachInitialEngine() -> Bool {
    guard !didStartEngine, engine == nil else { return didStartEngine }
    return startHost(preserveNibFrame: true)
  }

  static func makeProgrammatic() -> MainFlutterWindow? {
    let window = MainFlutterWindow(
      contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered,
      defer: false
    )
    window.title = "Keeva"
    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden
    window.isMovableByWindowBackground = false
    window.isReleasedWhenClosed = false
    window.allowsToolTipsWhenApplicationIsInactive = false
    window.autorecalculatesKeyViewLoop = false
    return window.startHost(preserveNibFrame: false) ? window : nil
  }

  private func startHost(preserveNibFrame: Bool) -> Bool {
    let project = FlutterDartProject()
    let engine = FlutterEngine(name: "keeva.main", project: project, allowHeadlessExecution: true)
    self.engine = engine
    didShutDownEngine = false

    let surface = WindowPresentation.defaultCanvasColor
    self.backgroundColor = surface
    presentationController.configure(
      window: self,
      autosaveName: "KeevaMainWindow",
      forceAutosave: !preserveNibFrame
    ) { [weak self] color in
      self?.controller?.backgroundColor = color
    }
    delegate = self
    registerForDraggedTypes([.fileURL])

    self.alphaValue = 0
    let reveal = StartupWindowRevealController { [weak self] in
      CATransaction.flush()
      self?.alphaValue = 1
    }
    startupReveal = reveal
    reveal.beginWaiting()

    RegisterGeneratedPlugins(registry: engine)
    let channel = PlatformChannel(messenger: engine.binaryMessenger, window: self, windowId: "main")
    platform = channel

    guard engine.run(withEntrypoint: nil) else {
      NSLog("Failed to start %@ main FlutterEngine", preserveNibFrame ? "initial" : "recreated")
      cancelStartupRevealForHide()
      channel.detachForShutdown()
      delegate = nil
      unregisterDraggedTypes()
      _ = takeEngineForTeardown()
      engine.viewController = nil
      engine.shutDownEngine()
      return false
    }
    didStartEngine = true

    let controller = FlutterViewController(engine: engine, nibName: nil, bundle: nil)
    self.controller = controller
    controller.backgroundColor = self.backgroundColor
    let windowFrame = self.frame
    self.contentViewController = controller
    if preserveNibFrame {
      self.setFrame(windowFrame, display: true)
    }
    return true
  }

  func takeEngineForTeardown() -> FlutterEngine? {
    let taken = didShutDownEngine ? nil : engine
    didStartEngine = false
    didShutDownEngine = true
    engine = nil
    controller = nil
    platform = nil
    startupReveal = nil
    return taken
  }

  func applyWindowPresentation(_ presentation: WindowPresentation) -> Bool {
    let applied = presentationController.apply(presentation)
    if applied {
      startupReveal?.markPresentationApplied()
    }
    return applied
  }

  func revealForActivation() {
    startupReveal?.revealNow()
    if alphaValue < 1 {
      alphaValue = 1
    }
  }

  func cancelStartupRevealForHide() {
    startupReveal?.cancel()
    alphaValue = 1
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    guard platform != nil, let app = NSApp.delegate as? AppDelegate else { return true }
    app.requestWindowClose(self)
    return false
  }

  func windowWillClose(_ notification: Notification) {
    startupReveal?.cancel()
    guard !didShutDownEngine else { return }
    KeevaHostBridge.shared.setUIAttached(windowId: "main", attached: false)
    KeevaHostBridge.shared.cancelWindowOperations(closingStore: false)
  }

  @objc func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    droppedURL(sender) == nil ? [] : .copy
  }

  @objc func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    guard let url = droppedURL(sender),
          let handle = try? KeevaHostBridge.shared.drops.receive(url) else { return false }
    if platform?.fileDropped(handle: handle) == true {
      return true
    }
    KeevaHostBridge.shared.fileDropped(handle: handle)
    return true
  }

  private func droppedURL(_ sender: NSDraggingInfo) -> URL? {
    guard let urls = sender.draggingPasteboard.readObjects(
      forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
    else { return nil }
    return ScopedFiles.firstDroppedRegularFile(in: urls)
  }
}

final class SettingsWindow: MenuWindow, NSWindowDelegate, WindowPresentationConfigurable {
  weak var platform: PlatformChannel?
  private var closeRequest: UUID?
  private let presentationController = WindowPresentationController()

  func applyWindowPresentation(_ presentation: WindowPresentation) -> Bool {
    presentationController.apply(presentation)
  }

  func configureGeometry(
    using name: NSWindow.FrameAutosaveName,
    presentation: WindowPresentation,
    fallbackContentSize: NSSize,
    controller: FlutterViewController
  ) {
    presentationController.configure(
      window: self,
      autosaveName: name,
      forceAutosave: true,
      initialPresentation: presentation,
      fallbackContentSize: fallbackContentSize
    ) { [weak controller] color in
      controller?.backgroundColor = color
    }
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    guard ChildWindows.allowsWindowClose else { return false }
    requestLeave { [weak self] approved in
      if approved { self?.close() }
    }
    return false
  }

  func requestLeave(_ completion: @escaping (Bool) -> Void) {
    guard let platform, closeRequest == nil, attachedSheet == nil else { return completion(false) }
    let request = UUID()
    closeRequest = request
    DispatchQueue.main.async {
      platform.requestClose(id: request.uuidString, scope: "window") { outcome in
        guard self.closeRequest == request else { return completion(false) }
        self.closeRequest = nil
        switch outcome {
        case .success(let approved):
          completion(approved)
        case .failure(let error):
          NSLog("Secondary window requestClose failed without fallback: %@", error.code)
          completion(false)
        }
      }
    }
  }

  func windowWillClose(_ notification: Notification) {
    closeRequest = nil
    if let windowId = platform?.windowId {
      KeevaHostBridge.shared.setUIAttached(windowId: windowId, attached: false)
    }
  }
}

/// 由 Dart 入口函数驱动的附加窗口：每个窗口一个 FlutterEngine，同一 id 只开一个。
/// 同进程，静态链接的 Rust 只有一份。窗口关闭后等待引擎归还在途回执。
enum ChildWindows {
  private static var open: [String: SettingsWindow] = [:]
  private static var observers: [String: NSObjectProtocol] = [:]

  private static var draining: [String: DispatchGroup] = [:]
  private static var pendingOpens: [UUID: FlutterResult] = [:]
  private static let closing = DispatchGroup()
  private static var terminationDraining = false
  private static var held = HeldSecondaryWindows()

  static var allowsWindowClose: Bool { !terminationDraining }

  static func beginTerminationDraining() {
    terminationDraining = true
  }

  static func orderedOpenIds() -> [String] {
    HeldSecondaryWindows.orderedIds(open: open, orderedWindows: NSApp.orderedWindows)
  }

  static func window(for id: String) -> SettingsWindow? {
    open[id]
  }

  static func beginPrompt(requestId: String, id: String, window: SettingsWindow) {
    held.beginPrompt(requestId: requestId, id: id, window: window) { $0.activate() }
  }

  static func finishPrompt(requestId: String, id: String, approved: Bool) {
    held.finishPrompt(requestId: requestId, id: id, approved: approved)
  }

  static func hideSecondaryWindow(id: String) -> Bool {
    guard let window = open[id] else { return false }
    held.hide(id: id, window: window)
    return true
  }

  static func restoreSecondaryWindows(ids: [String]) {
    held.restore(ids: ids, windowForId: { open[$0] })
  }

  static func closeAllOpenWindows() {
    let pending = pendingOpens
    pendingOpens.removeAll()
    for result in pending.values {
      result(FlutterError(code: "closing", message: nil, details: nil))
    }
    closeWindows(ids: orderedOpenIds()) {}
  }

  static func closeWindows(ids: [String], completion: @escaping () -> Void) {
    held.removeAll()
    for id in ids {
      open[id]?.close()
    }
    closing.notify(queue: .main, execute: completion)
  }

  static func open(
    main: String,
    id: String,
    title: String,
    argument: String?,
    presentation: WindowPresentation = WindowPresentation(title: nil, initialSize: nil, minimumSize: nil, backgroundArgb: nil),
    result: @escaping FlutterResult
  ) {
    guard !terminationDraining else { return result(FlutterError(code: "closing", message: nil, details: nil)) }
    if let pending = draining[id] {
      let requestId = UUID()
      pendingOpens[requestId] = result
      pending.notify(queue: .main) {
        guard let result = pendingOpens.removeValue(forKey: requestId) else { return }
        open(main: main, id: id, title: title, argument: argument, presentation: presentation, result: result)
      }
      return
    }
    if let w = open[id] {
      _ = w.applyWindowPresentation(presentation)
      if let argument { w.platform?.windowArgument(argument) }
      w.activate()
      return result(nil)
    }
    let project = FlutterDartProject()
    let engine = FlutterEngine(name: "keeva.\(id)", project: project, allowHeadlessExecution: true)
    let surface = presentation.backgroundColor ?? WindowPresentation.defaultCanvasColor
    let visible = NSScreen.main?.visibleFrame
    let initialSize = presentation.initialSize ?? WindowGeometry.fallbackContentSize(visible: visible)
    let window = SettingsWindow(
      contentRect: NSRect(origin: .zero, size: initialSize),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered, defer: false)
    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden
    window.isMovableByWindowBackground = false
    window.isReleasedWhenClosed = false
    window.backgroundColor = surface
    window.collectionBehavior = [.fullScreenNone]
    window.title = presentation.title ?? title
    RegisterGeneratedPlugins(registry: engine)
    let channel = PlatformChannel(messenger: engine.binaryMessenger, window: window, windowId: id)
    if let argument { channel.windowArgument(argument) }
    window.platform = channel
    window.delegate = window
    guard engine.run(withEntrypoint: main) else {
      channel.detachForShutdown()
      window.delegate = nil
      window.platform = nil
      engine.viewController = nil
      engine.shutDownEngine()
      return result(FlutterError(code: "failed", message: nil, details: nil))
    }
    let controller = FlutterViewController(engine: engine, nibName: nil, bundle: nil)
    controller.backgroundColor = surface
    window.contentViewController = controller
    window.setContentSize(initialSize)
    window.configureGeometry(
      using: "Keeva-\(id)",
      presentation: presentation,
      fallbackContentSize: initialSize,
      controller: controller
    )
    observeClose(id: id, window: window, engine: engine, channel: channel)
    open[id] = window
    window.activate()
    result(nil)
  }

  private static func observeClose(
    id: String,
    window: SettingsWindow,
    engine: FlutterEngine,
    channel: PlatformChannel
  ) {
    observers[id] = NotificationCenter.default.addObserver(
      forName: NSWindow.willCloseNotification, object: window, queue: .main
    ) { _ in
      if let o = observers.removeValue(forKey: id) { NotificationCenter.default.removeObserver(o) }
      window.saveFrame(usingName: window.frameAutosaveName)
      window.setFrameAutosaveName("")
      open.removeValue(forKey: id)
      held.remove(id: id)
      window.orderOut(nil)
      window.contentViewController = nil
      window.delegate = nil
      KeevaHostBridge.shared.setUIAttached(windowId: id, attached: false)
      let pending = DispatchGroup()
      pending.enter()
      draining[id] = pending
      closing.enter()
      channel.prepareToClose {
        DispatchQueue.main.async {
          engine.viewController = nil
          engine.shutDownEngine()
          draining.removeValue(forKey: id)
          pending.leave()
          closing.leave()
        }
      }
    }
  }
}

extension NSWindow {
  func activate() {
    if isMiniaturized { deminiaturize(nil) }
    NSApp.unhide(nil)
    NSApp.activate(ignoringOtherApps: true)
    orderFrontRegardless()
    makeKeyAndOrderFront(nil)
  }
}
