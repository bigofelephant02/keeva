import Cocoa
import FlutterMacOS
import UniformTypeIdentifiers

private final class NativeFilePanelPresenter: FilePanelPresenting {
  private weak var window: MenuWindow?
  private var panels: [ObjectIdentifier: NSSavePanel] = [:]

  init(window: MenuWindow) {
    self.window = window
  }

  func pickOpenFile(allowedExtensions: [String], completion: @escaping (URL?) -> Void) {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    if !allowedExtensions.isEmpty {
      panel.allowedContentTypes = allowedExtensions.compactMap { UTType(filenameExtension: $0) }
    }
    present(panel) { response in
      completion(response == .OK ? panel.url : nil)
    }
  }

  func pickSaveFile(suggestedName: String, allowedExtensions: [String], completion: @escaping (URL?) -> Void) {
    let panel = NSSavePanel()
    if !allowedExtensions.isEmpty {
      panel.allowedContentTypes = allowedExtensions.compactMap { UTType(filenameExtension: $0) }
    }
    panel.nameFieldStringValue = suggestedName
    panel.canCreateDirectories = true
    present(panel) { response in
      completion(response == .OK ? panel.url : nil)
    }
  }

  func cancelAll() {
    for panel in Array(panels.values) {
      panel.cancel(nil)
    }
  }

  private func present(_ panel: NSSavePanel, completion: @escaping (NSApplication.ModalResponse) -> Void) {
    let id = ObjectIdentifier(panel)
    panels[id] = panel
    let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
      self?.panels.removeValue(forKey: id)
      completion(response)
    }
    if let window {
      panel.beginSheetModal(for: window, completionHandler: finish)
    } else {
      panel.begin(completionHandler: finish)
    }
  }
}

final class PlatformChannel: NSObject, FlutterStreamHandler, WindowChannelHost {
  private static let sharedFiles = ScopedFiles()
  private static let sharedDrops = DroppedFileHandles()
  private static let stateChangedNotification = Notification.Name("KeeluneStateChanged")

  private let methods: FlutterMethodChannel
  private let events: FlutterEventChannel
  private weak var window: MenuWindow?
  private var sink: FlutterEventSink?
  private var ipcSinkToken: UUID?
  private let closePrepare = ClosePrepareCoordinator()
  private var observers: [(NotificationCenter, NSObjectProtocol)] = []

  private let panelPresenter: NativeFilePanelPresenter
  private let fileHandler: FileChannelHandler
  private let clipboardHandler: ClipboardChannelHandler
  private let imageCaptureHandler: ImageCaptureChannelHandler
  private let secureStoreHandler: SecureStoreChannelHandler
  private let externalAuthHandler: ExternalAuthChannelHandler
  private let localIPCHandler: LocalIPCChannelHandler
  private lazy var windowHandler = WindowChannelHandler(host: self)
  private lazy var router = PlatformMethodRouter(handlers: [
    windowHandler,
    fileHandler,
    clipboardHandler,
    imageCaptureHandler,
    secureStoreHandler,
    externalAuthHandler,
    localIPCHandler,
  ])

  var menuReferences: [String: String] { window?.menuReferences ?? [:] }
  var hiddenMenuIds: Set<String> { window?.hiddenMenuIds ?? [] }
  var isMainWindow: Bool { window is MainFlutterWindow }

  init(messenger: FlutterBinaryMessenger, window: MenuWindow) {
    guard let bundleID = Bundle.main.bundleIdentifier else {
      preconditionFailure("Missing CFBundleIdentifier")
    }
    let store = SecureStore(service: bundleID + ".secure-store")
    let webAuth = WebAuthenticator(presentationAnchor: { [weak window] in window })
    let presenter = NativeFilePanelPresenter(window: window)
    self.panelPresenter = presenter
    self.fileHandler = FileChannelHandler(
      files: Self.sharedFiles,
      drops: Self.sharedDrops,
      panels: presenter
    )
    self.clipboardHandler = ClipboardChannelHandler()
    self.imageCaptureHandler = ImageCaptureChannelHandler()
    self.secureStoreHandler = SecureStoreChannelHandler(store: store)
    self.externalAuthHandler = ExternalAuthChannelHandler(webAuthenticator: webAuth)
    self.localIPCHandler = LocalIPCChannelHandler(controller: .shared)
    self.methods = FlutterMethodChannel(name: "keelune/platform", binaryMessenger: messenger)
    self.events = FlutterEventChannel(name: "keelune/platform/events", binaryMessenger: messenger)
    self.window = window
    super.init()

    let emitEvent: ([String: Any]) -> Bool = { [weak self] payload in
      guard let self, let sink = self.sink else { return false }
      sink(Self.encodeValue(payload))
      return true
    }
    self.fileHandler.emitEvent = emitEvent
    self.windowHandler.emitEvent = emitEvent

    SecureKeyboardGuard.shared.attach(window)
    methods.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(FlutterMethodNotImplemented) }
      self.router.dispatch(method: call.method, arguments: Self.decodeArguments(call.arguments)) { outcome in
        switch outcome {
        case .success(let value):
          result(Self.encodeValue(value))
        case .failure(let error):
          result(FlutterError(code: error.code, message: nil, details: error.details?.foundationValue))
        case .notImplemented:
          result(FlutterMethodNotImplemented)
        }
      }
    }
    events.setStreamHandler(self)
  }

  func coordinateTermination(
    kind: String,
    secondaryWindowIds: [String],
    completion: ((Result<Void, PlatformChannelError>) -> Void)? = nil
  ) {
    methods.invokeMethod(
      "coordinateTermination",
      arguments: [
        "kind": kind,
        "secondaryWindowIds": secondaryWindowIds,
      ]
    ) { response in
      let outcome: Result<Void, PlatformChannelError>
      if let error = response as? FlutterError {
        outcome = .failure(PlatformChannelError(code: error.code))
      } else if (response as AnyObject?) === FlutterMethodNotImplemented {
        outcome = .failure(.unsupported)
      } else {
        outcome = .success(())
      }
      if case .failure(let failure) = outcome {
        NSLog("coordinateTermination(%@) failed without fallback: %@", kind, failure.code)
      }
      completion?(outcome)
    }
  }

  func requestClose(
    id: String,
    scope: String,
    completion: @escaping (Result<Bool, PlatformChannelError>) -> Void
  ) {
    methods.invokeMethod("requestClose", arguments: ["id": id, "scope": scope]) { response in
      if let error = response as? FlutterError {
        completion(.failure(PlatformChannelError(code: error.code)))
      } else if (response as AnyObject?) === FlutterMethodNotImplemented {
        completion(.failure(.unsupported))
      } else if let approved = PlatformChannelArguments.strictBool(response) {
        completion(.success(approved))
      } else {
        completion(.failure(.failed))
      }
    }
  }

  func prepareToClose(windowOnly: Bool, completion: @escaping () -> Void) {
    if let window { SecureKeyboardGuard.shared.detach(window) }
    if !windowOnly {
      LocalIPCController.shared.shutdown()
    }
    closePrepare.prepare(
      windowOnly: windowOnly,
      invoke: { [methods] method, callback in
        methods.invokeMethod(method, arguments: nil) { response in
          callback(response as? Bool == true)
        }
      },
      cleanup: { [self] _ in
        _ = onCancel(withArguments: nil)
        methods.setMethodCallHandler(nil)
        events.setStreamHandler(nil)
        completion()
      }
    )
    cancelWindowOperations(closingStore: true)
  }

  func cancelWindowOperations(closingStore: Bool = false) {
    externalAuthHandler.cancelActive()
    secureStoreHandler.cancelAuthentication(closingStore: closingStore)
    panelPresenter.cancelAll()
  }

  func menuSelected(_ item: String) {
    windowHandler.menuSelected(item)
  }

  func windowArgument(_ argument: String) {
    windowHandler.windowArgument(argument)
  }

  func fileDropped(_ url: URL) -> Bool {
    fileHandler.receiveDrop(url)
  }

  func notifyStateChanged() {
    NotificationCenter.default.post(name: Self.stateChangedNotification, object: self)
  }

  // MARK: WindowChannelHost

  func setSecureInputActive(_ active: Bool) -> OSStatus? {
    guard let window else { return nil }
    return SecureKeyboardGuard.shared.setActive(active, for: window)
  }

  func updateMenuItems(references: [String: String], hiddenIds: Set<String>) -> Bool {
    guard let window else { return false }
    if window.menuReferences != references || window.hiddenMenuIds != hiddenIds {
      window.menuReferences = references
      window.hiddenMenuIds = hiddenIds
      (NSApp.delegate as? AppDelegate)?.refreshMenus()
    }
    return true
  }

  func setStatusItem(_ arguments: Any?) -> Bool {
    guard isMainWindow, let app = NSApp.delegate as? AppDelegate else { return false }
    return app.setStatusItem(arguments)
  }

  func activateMainWindow() -> Bool {
    (NSApp.delegate as? AppDelegate)?.activateMainWindow() == true
  }

  func hideMainWindow() -> Bool {
    (NSApp.delegate as? AppDelegate)?.hideMainWindow() == true
  }

  func requestApplicationTermination() -> Bool {
    guard let delegate = NSApp.delegate as? AppDelegate else { return false }
    DispatchQueue.main.async { delegate.requestApplicationTermination(NSApp) }
    return true
  }

  func applyWindowPresentation(_ presentation: WindowPresentation) -> Bool {
    guard let configurable = window as? WindowPresentationConfigurable else { return false }
    return configurable.applyWindowPresentation(presentation)
  }

  func openSecondaryWindow(
    main: String,
    id: String,
    title: String,
    argument: String?,
    presentation: WindowPresentation,
    reply: @escaping PlatformReply
  ) {
    ChildWindows.open(
      main: main,
      id: id,
      title: title,
      argument: argument,
      presentation: presentation
    ) { outcome in
      if let error = outcome as? FlutterError {
        reply(.failure(PlatformChannelError(code: error.code)))
      } else {
        reply(.success(nil))
      }
    }
  }

  func closeSecondaryWindow() -> Bool {
    guard let child = window as? SettingsWindow else { return false }
    DispatchQueue.main.async { child.performClose(nil) }
    return true
  }

  func closeSecondaryWindows() -> Bool {
    guard isMainWindow else { return false }
    ChildWindows.closeAllOpenWindows()
    return true
  }

  func promptWindowClose(requestId: String, windowId: String, scope: String, reply: @escaping PlatformReply) {
    guard isMainWindow, let delegate = NSApp.delegate as? AppDelegate else {
      reply(.failure(.unsupported))
      return
    }
    delegate.promptWindowClose(requestId: requestId, windowId: windowId, scope: scope, reply: reply)
  }

  func hideSecondaryWindow(_ windowId: String) -> PlatformChannelError? {
    guard isMainWindow, let delegate = NSApp.delegate as? AppDelegate else { return .unsupported }
    return delegate.hideSecondaryWindow(windowId)
  }

  func restoreSecondaryWindows(_ windowIds: [String]) {
    guard isMainWindow else { return }
    (NSApp.delegate as? AppDelegate)?.restoreSecondaryWindows(windowIds)
  }

  func completeTermination(closeWindowIds: [String], reply: @escaping PlatformReply) {
    guard isMainWindow, let delegate = NSApp.delegate as? AppDelegate else {
      reply(.failure(.unsupported))
      return
    }
    delegate.completeTermination(closeWindowIds: closeWindowIds, reply: reply)
  }

  func currentWindowChromeMetrics() -> WindowChromeMetrics? {
    guard let window, let contentView = window.contentView else { return nil }
    let contentFrameInWindow = contentView.convert(contentView.bounds, to: nil)
    let controlFrames = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
      .compactMap { type -> NSRect? in
        guard let button = window.standardWindowButton(type),
              button.window === window,
              !button.isHidden,
              !button.isHiddenOrHasHiddenAncestor
        else { return nil }
        return button.convert(button.bounds, to: nil)
      }
    return WindowChromeMetrics.measure(
      contentFrameInWindow: contentFrameInWindow,
      contentLayoutRect: window.contentLayoutRect,
      controlFramesInWindow: controlFrames,
      fullSizeContentView: window.styleMask.contains(.fullSizeContentView),
      fullScreen: window.styleMask.contains(.fullScreen)
    )
  }

  func startWindowDrag() {
    guard let window else { return }
    let event = window.currentEvent ?? NSApp.currentEvent
    if let event, event.window === window,
       event.type == .leftMouseDown || event.type == .leftMouseDragged {
      window.performDrag(with: event)
    }
  }

  func performTitlebarDoubleClick() {
    guard let window else { return }
    let action = TitlebarDoubleClickAction.resolve(
      preference: UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick"),
      fullScreen: window.styleMask.contains(.fullScreen)
    )
    DispatchQueue.main.async {
      switch action {
      case .minimize:
        window.miniaturize(nil)
      case .maximize:
        window.performZoom(nil)
      case .none:
        break
      }
    }
  }

  func performWindowControl(_ action: String) -> Bool {
    guard let window else { return false }
    switch action {
    case "minimize":
      DispatchQueue.main.async { window.miniaturize(nil) }
      return true
    case "maximize":
      DispatchQueue.main.async { window.performZoom(nil) }
      return true
    case "close":
      DispatchQueue.main.async { window.performClose(nil) }
      return true
    default:
      return false
    }
  }

  // MARK: FlutterStreamHandler

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    removeObservers()
    sink = events
    windowHandler.flushPendingWindowArguments()
    let local = NotificationCenter.default
    if isMainWindow {
      ipcSinkToken = LocalIPCController.shared.attachEventSink { [weak self] payload in
        self?.sink?(Self.encodeValue(payload))
      }
      observe(DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsLocked"), "screenLocked")
      observe(NSWorkspace.shared.notificationCenter, NSWorkspace.willSleepNotification, "willSleep")
      observe(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification, "didWake")
      observe(local, NSApplication.didBecomeActiveNotification, "appActivated")
      observe(local, NSApplication.didResignActiveNotification, "appDeactivated")
    }
    observers.append((local, local.addObserver(
      forName: Self.stateChangedNotification, object: nil, queue: .main
    ) { [weak self] notice in
      guard let self, notice.object as? PlatformChannel !== self else { return }
      self.windowHandler.emitPeerStateChanged()
    }))
    if let window {
      observeWindowChrome(window, local: local)
    }
    DispatchQueue.main.async { [weak self] in
      self?.windowHandler.emitWindowInsetsIfChanged()
    }
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    removeObservers()
    if isMainWindow, let token = ipcSinkToken {
      LocalIPCController.shared.detachEventSink(token)
      ipcSinkToken = nil
    }
    sink = nil
    return nil
  }

  private func observeWindowChrome(_ window: NSWindow, local: NotificationCenter) {
    let windowNotifications: [Notification.Name] = [
      NSWindow.didResizeNotification,
      NSWindow.didEnterFullScreenNotification,
      NSWindow.didExitFullScreenNotification,
      NSWindow.didChangeBackingPropertiesNotification,
      NSWindow.didChangeScreenNotification,
    ]
    for name in windowNotifications {
      let token = local.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
        self?.windowHandler.emitWindowInsetsIfChanged()
      }
      observers.append((local, token))
    }
    var observedViews = Set<ObjectIdentifier>()
    for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
      guard let button = window.standardWindowButton(type) else { continue }
      for view in [button, button.superview].compactMap({ $0 }) {
        let id = ObjectIdentifier(view)
        guard observedViews.insert(id).inserted else { continue }
        view.postsFrameChangedNotifications = true
        let token = local.addObserver(
          forName: NSView.frameDidChangeNotification, object: view, queue: .main
        ) { [weak self] _ in
          self?.windowHandler.emitWindowInsetsIfChanged()
        }
        observers.append((local, token))
      }
    }
  }

  private func removeObservers() {
    for (center, token) in observers { center.removeObserver(token) }
    observers.removeAll()
  }

  private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ event: String) {
    let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
      self?.sink?(event)
    }
    observers.append((center, token))
  }

  deinit {
    externalAuthHandler.cancelActive()
    removeObservers()
  }

  private static func decodeArguments(_ raw: Any?) -> Any? {
    if let typed = raw as? FlutterStandardTypedData {
      return PlatformBytes(typed.data)
    }
    if let dict = raw as? [String: Any] {
      return dict.mapValues { decodeArguments($0) as Any }
    }
    return raw
  }

  private static func encodeValue(_ raw: Any?) -> Any? {
    if let bytes = raw as? PlatformBytes {
      return FlutterStandardTypedData(bytes: bytes.data)
    }
    if let dict = raw as? [String: Any] {
      return dict.mapValues { encodeValue($0) as Any }
    }
    return raw
  }
}
