import Cocoa
import FlutterMacOS
import LocalAuthentication
import UniformTypeIdentifiers

// macOS 原子能力（docs/architecture.md「能力清单」）。只用系统名词，
// 只持有系统句柄并如实返回结果；顺序、重试、截止时间都由 Rust 决定。

class MainFlutterWindow: MenuWindow, NSWindowDelegate {
  private(set) var platform: PlatformChannel?

  /// 产品名 Keelune Next 仅用于与老版分开安装；运行时会按 CFBundleName 改写标题，
  /// 这里固定为 Keelune，与老版、H5 一致。
  override var title: String {
    get { super.title }
    set { super.title = "Keelune" }
  }

  override func awakeFromNib() {
    styleMask.insert(.fullSizeContentView)
    titlebarAppearsTransparent = true
    titleVisibility = .hidden
    isMovableByWindowBackground = false

    // 内容区默认 1240×760，最小 700×600。优先恢复上次窗口。
    let standardContentSize = NSSize(width: 1240, height: 760)
    let standardMinimumSize = NSSize(width: 700, height: 600)
    contentMinSize = standardMinimumSize
    let restored = setFrameUsingName("KeeluneMainWindow")
    let restoredContentSize = contentRect(forFrameRect: frame).size
    if !restored || restoredContentSize.width < standardMinimumSize.width
      || restoredContentSize.height < standardMinimumSize.height {
      setContentSize(standardContentSize)
      if !restored { center() }
    }
    setFrameAutosaveName("KeeluneMainWindow")
    // 恢复的位置可能落在已断开的屏幕上，移回当前屏幕可见区域。
    if let visible = screen?.visibleFrame ?? NSScreen.main?.visibleFrame,
      !visible.contains(frame) {
      var f = frame
      f.size.width = min(f.width, visible.width)
      f.size.height = min(f.height, visible.height)
      f.origin.x = min(max(f.minX, visible.minX), visible.maxX - f.width)
      f.origin.y = min(max(f.minY, visible.minY), visible.maxY - f.height)
      setFrame(f, display: false)
    }

    let flutterViewController = FlutterViewController()
    let surface = launchSurface
    self.backgroundColor = surface
    flutterViewController.backgroundColor = surface
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    platform = PlatformChannel(messenger: flutterViewController.engine.binaryMessenger, window: self)
    delegate = self
    registerForDraggedTypes([.fileURL])

    super.awakeFromNib()
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    guard platform != nil, let app = NSApp.delegate as? AppDelegate else { return true }
    app.requestWindowClose(self)
    return false
  }

  func windowWillClose(_ notification: Notification) {
    platform?.cancelWindowOperations()
  }

  // MARK: 文件拖入：只取第一个文件 URL，原样交给平台通道。

  @objc func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    droppedURL(sender) == nil ? [] : .copy
  }

  @objc func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    guard let url = droppedURL(sender) else { return false }
    return platform?.fileDropped(url) ?? false
  }

  private func droppedURL(_ sender: NSDraggingInfo) -> URL? {
    let urls = sender.draggingPasteboard.readObjects(
      forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
    return urls?.first(where: { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true })
  }
}

/// 首帧前的窗口底色与 Flutter surface 一致（浅 #FFFFFF / 深 #1E1E1E），避免冷启动闪一块异色。
let launchSurface = NSColor(name: nil) { appearance in
  appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    ? NSColor(srgbRed: 0x1E / 255, green: 0x1E / 255, blue: 0x1E / 255, alpha: 1)
    : .white
}

final class SettingsWindow: MenuWindow, NSWindowDelegate {
  weak var platform: PlatformChannel?
  private var closeRequest: UUID?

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
      platform.requestClose(id: request.uuidString, scope: "window") { approved in
        guard self.closeRequest == request else { return completion(false) }
        self.closeRequest = nil
        completion(approved)
      }
    }
  }

  func windowWillClose(_ notification: Notification) {
    closeRequest = nil
    platform?.cancelWindowOperations()
  }

  func restoreGeometry(using name: NSWindow.FrameAutosaveName) {
    let restored = setFrameUsingName(name, force: true)
    if !restored { center() }
    setFrameAutosaveName(name)
    fitToScreen(restoring: restored, keepVisible: true)

    let notifications = NotificationCenter.default
    notifications.addObserver(self, selector: #selector(changedScreen(_:)),
      name: NSWindow.didChangeScreenNotification, object: self)
    notifications.addObserver(self, selector: #selector(changedScreen(_:)),
      name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
  }

  @objc private func changedScreen(_ notification: Notification) {
    fitToScreen(keepVisible: notification.name == NSApplication.didChangeScreenParametersNotification)
  }

  private func fitToScreen(restoring: Bool = false, keepVisible: Bool) {
    guard let visible = (screen ?? NSScreen.main)?.visibleFrame else { return }
    let current = frame
    let target = SettingsWindowGeometry.fittedFrame(current, contentSize: contentRect(forFrameRect: current).size,
                                                    visible: visible, restoring: restoring)
    let available = contentRect(forFrameRect: visible).size
    contentMinSize = NSSize(width: min(SettingsWindowTokens.minimum.width, available.width),
                            height: min(SettingsWindowTokens.minimum.height, available.height))
    if target != frame && (keepVisible || target.size != frame.size) {
      setFrame(target, display: isVisible)
    }
  }
}

/// 由 Dart 入口函数驱动的附加窗口：每个窗口一个 FlutterEngine，同一 id 只开一个。
/// 同进程，静态链接的 Rust 只有一份。窗口关闭后等待引擎归还在途回执。
enum ChildWindows {
  private static var open: [String: SettingsWindow] = [:]
  private static var observers: [String: NSObjectProtocol] = [:]

  private static var draining: [String: DispatchGroup] = [:]
  private static let closing = DispatchGroup()
  private static var terminating = false

  static var allowsWindowClose: Bool { !terminating }

  static func open(main: String, id: String, title: String, argument: String?, result: @escaping FlutterResult) {
    guard !terminating else { return result(FlutterError(code: "closing", message: nil, details: nil)) }
    if let pending = draining[id] {
      pending.notify(queue: .main) { open(main: main, id: id, title: title, argument: argument, result: result) }
      return
    }
    if let w = open[id] {
      if let argument { w.platform?.windowArgument(argument) }
      w.activate()
      return result(nil)
    }
    let project = FlutterDartProject()
    let controller = FlutterViewController(project: project)
    // 与主窗口相同：首帧前先铺底色，否则打开时先黑一下。
    controller.backgroundColor = launchSurface
    guard controller.engine.run(withEntrypoint: main) else {
      return result(FlutterError(code: "failed", message: nil, details: nil))
    }
    let window = SettingsWindow(
      contentRect: NSRect(origin: .zero, size: SettingsWindowTokens.initial),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered, defer: false)
    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden
    window.isMovableByWindowBackground = false
    window.isReleasedWhenClosed = false
    window.contentViewController = controller
    window.backgroundColor = launchSurface
    window.setContentSize(SettingsWindowTokens.initial)
    window.collectionBehavior = [.fullScreenNone]
    window.title = title
    window.restoreGeometry(using: "Keelune-\(id)")
    RegisterGeneratedPlugins(registry: controller)
    let channel = PlatformChannel(messenger: controller.engine.binaryMessenger, window: window)
    if let argument { channel.windowArgument(argument) }
    window.platform = channel
    window.delegate = window
    observers[id] = NotificationCenter.default.addObserver(
      forName: NSWindow.willCloseNotification, object: window, queue: .main
    ) { _ in
      if let o = observers.removeValue(forKey: id) { NotificationCenter.default.removeObserver(o) }
      window.saveFrame(usingName: window.frameAutosaveName)
      window.setFrameAutosaveName("")
      open.removeValue(forKey: id)
      let pending = DispatchGroup()
      pending.enter()
      draining[id] = pending
      closing.enter()
      channel.prepareToClose(windowOnly: true) {
        channel.notifyStateChanged()
        controller.engine.shutDownEngine()
        draining.removeValue(forKey: id)
        pending.leave()
        closing.leave()
      }
    }
    open[id] = window
    window.activate()
    result(nil)
  }

  // Keep approved windows and engines intact until the main window also approves.
  // Hide each approved visible window so it cannot acquire a new draft meanwhile.
  private static var heldWindows: [(window: NSWindow, minimized: Bool, visible: Bool)] = []

  static func approveTermination(_ completion: @escaping (Bool) -> Void) {
    terminating = true
    let windows = NSApp.orderedWindows.compactMap { $0 as? SettingsWindow }
    let remaining = open.values.filter { !windows.contains($0) }
    let ordered = windows + remaining
    func check(_ index: Int) {
      guard index < ordered.count else { return completion(true) }
      let window = ordered[index]
      let state = (window: window as NSWindow, minimized: window.isMiniaturized, visible: window.isVisible)
      window.activate()
      window.requestLeave { approved in
        guard approved else { return completion(false) }
        heldWindows.append(state)
        window.orderOut(nil)
        check(index + 1)
      }
    }
    check(0)
  }

  static func cancelTermination() {
    terminating = false
    for state in heldWindows.reversed() {
      if state.minimized {
        state.window.orderBack(nil)
        state.window.miniaturize(nil)
      } else if state.visible {
        state.window.orderBack(nil)
      }
    }
    heldWindows.removeAll()
  }

  static func closeAll(completion: @escaping () -> Void) {
    terminating = true
    heldWindows.removeAll()
    for window in Array(open.values) { window.close() }
    closing.notify(queue: .main, execute: completion)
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

final class PlatformChannel: NSObject, FlutterStreamHandler {
  private let secureStore: SecureStore
  private let webAuthenticator: WebAuthenticator
  private static let files = ScopedFiles()
  private static let fileQueue = DispatchQueue(label: "tech.taicheng.keelune.file-access", qos: .userInitiated)
  private static let ipcQueue = DispatchQueue(label: "tech.taicheng.keelune.local-ipc", qos: .userInitiated)
  private static let stateChanged = Notification.Name("KeeluneStateChanged")
  static let maxFileBytes = ScopedFiles.fileSizeLimit
  static let maxReferenceBytes = 1024 * 1024

  private let methods: FlutterMethodChannel
  private let events: FlutterEventChannel
  private weak var window: MenuWindow?
  private var sink: FlutterEventSink?
  private var ipcSubscription: IPCSubscription?
  private var hasListened = false
  var menuReferences: [String: String] { window?.menuReferences ?? [:] }
  private var pendingWindowArguments: [String] = []
  private var panels: [ObjectIdentifier: NSSavePanel] = [:]
  private var observers: [(NotificationCenter, NSObjectProtocol)] = []
  private var lastWindowChromeMetrics: WindowChromeMetrics?
  /// 拖入时系统授予的文件 URL，按不透明句柄保存；只保留最近一次。
  private static var drops = DroppedFileHandles()

  init(messenger: FlutterBinaryMessenger, window: MenuWindow) {
    guard let bundleID = Bundle.main.bundleIdentifier else {
      preconditionFailure("Missing CFBundleIdentifier")
    }
    secureStore = SecureStore(service: bundleID + ".secure-store")
    webAuthenticator = WebAuthenticator(presentationAnchor: { [weak window] in window })
    methods = FlutterMethodChannel(name: "keelune/platform", binaryMessenger: messenger)
    events = FlutterEventChannel(name: "keelune/platform/events", binaryMessenger: messenger)
    self.window = window
    super.init()
    SecureKeyboardGuard.shared.attach(window)
    methods.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result) ?? result(FlutterMethodNotImplemented)
    }
    events.setStreamHandler(self)
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "setSecureInputActive":
      guard let window, let value = args["active"] as? NSNumber,
            CFGetTypeID(value) == CFBooleanGetTypeID() else { return result(invalid()) }
      let status = SecureKeyboardGuard.shared.setActive(value.boolValue, for: window)
      if status != noErr {
        return result(FlutterError(code: "secure_input_failed", message: nil, details: Int(status)))
      }
      result(nil)
    case "setMenuItems":
      guard let items = args["items"] as? [[String: Any]] else { return result(invalid()) }
      var references: [String: String] = [:]
      for item in items {
        guard let id = item["id"] as? String, let enabled = item["enabled"] as? Bool else {
          return result(invalid())
        }
        if enabled, let reference = item["reference"] as? String { references[id] = reference }
      }
      guard let window else { return result(invalid()) }
      window.menuReferences = references
      (NSApp.delegate as? AppDelegate)?.refreshMenus()
      result(nil)
    case "setStatusItem":
      guard window is MainFlutterWindow, let app = NSApp.delegate as? AppDelegate,
            app.setStatusItem(call.arguments) else { return result(invalid()) }
      result(nil)
    case "activateWindow":
      guard (NSApp.delegate as? AppDelegate)?.activateMainWindow() == true else {
        return result(Self.missing())
      }
      result(nil)
    case "hideWindow":
      guard let main = (NSApp.delegate as? AppDelegate)?.mainFlutterWindow as? MainFlutterWindow else {
        return result(invalid())
      }
      main.platform?.cancelWindowOperations()
      main.orderOut(nil)
      result(nil)
    case "requestApplicationTermination":
      guard let delegate = NSApp.delegate as? AppDelegate else {
        return result(FlutterMethodNotImplemented)
      }
      result(nil)
      DispatchQueue.main.async { delegate.requestApplicationTermination(NSApp) }
    case "applicationSupportDirectory":
      Self.fileOperation(result) {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: true).path
      }
    case "localIpcListen":
      guard let endpoint = args["endpoint"] as? String else { return result(invalid()) }
      ipcOperation(result) { try $0.listen(endpoint: endpoint) }
    case "localIpcStop":
      guard let endpoint = args["endpoint"] as? String else { return result(invalid()) }
      ipcOperation(result) { try $0.stop(endpoint: endpoint) }
    case "localIpcSend":
      guard let id = args["connectionId"] as? String, let bytes = args["bytes"] as? FlutterStandardTypedData else {
        return result(invalid())
      }
      ipcOperation(result) { try $0.send(connectionId: id, bytes: bytes.data) }
    case "localIpcClose":
      guard let id = args["connectionId"] as? String else { return result(invalid()) }
      ipcOperation(result) { try $0.close(connectionId: id) }
    case "pickOpenFile":
      pickOpenFile(extensions: args["allowedExtensions"] as? [String] ?? [], result)
    case "createReference":
      guard let handle = args["handle"] as? String else { return result(invalid()) }
      guard let url = try? Self.drops.take(handle) else { return result(Self.missing()) }
      Self.fileOperation(result) { try Self.describeReference(to: url) }
    case "discardHandle":
      guard let handle = args["handle"] as? String else { return result(invalid()) }
      Self.drops.discard(handle)
      result(nil)
    case "readFile":
      guard let data = reference(args), let maxBytes = args["maxBytes"] as? Int,
            (0...Self.maxFileBytes).contains(maxBytes) else { return result(invalid()) }
      Self.fileOperation(result) {
        let read = try Self.files.readFile(data, maxBytes: maxBytes)
        var fields: [String: Any] = ["bytes": FlutterStandardTypedData(bytes: read.bytes)]
        fields["identity"] = Self.describeIdentity(read.identity)
        fields["writable"] = read.writable
        return fields
      }
    case "openURL":
      guard let address = args["url"] as? String, let url = URL(string: address),
            let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
            let host = url.host, !host.isEmpty else {
        return result(invalid())
      }
      result(NSWorkspace.shared.open(url))
    case "openWebAuth":
      guard let authURL = args["authUrl"] as? String,
            let callbackScheme = args["callbackScheme"] as? String else { return result(invalid()) }
      webAuthenticator.open(authURL: authURL, callbackScheme: callbackScheme) { outcome in
        switch outcome {
        case .success(let callback): result(callback)
        case .failure(let error):
          result(FlutterError(code: error.rawValue, message: nil, details: nil))
        }
      }
    case "revealInFileManager":
      guard let data = reference(args) else { return result(invalid()) }
      Self.fileQueue.async {
        do {
          try Self.files.withReference(data) { url in
            guard try url.checkResourceIsReachable() else { throw FileOperationError.notFound }
            DispatchQueue.main.sync { NSWorkspace.shared.activateFileViewerSelecting([url]) }
          }
          DispatchQueue.main.async { result(nil) }
        } catch {
          let failure = (error as? FileOperationError) ?? FileOperationError(error)
          DispatchQueue.main.async { result(FlutterError(code: failure.rawValue, message: nil, details: failure.details)) }
        }
      }
    case "releaseReference":
      guard reference(args) != nil else { return result(invalid()) }
      // 书签数据由调用方保存；本平台没有需要释放的句柄。
      result(nil)
    case "pickSaveFile":
      pickSaveFile(name: args["suggestedName"] as? String ?? "",
                   extensions: args["allowedExtensions"] as? [String] ?? [], result)
    case "writeNewFile":
      guard let grant = args["grant"] as? String,
            let bytes = (args["bytes"] as? FlutterStandardTypedData)?.data,
            bytes.count <= Self.maxFileBytes else { return result(invalid()) }
      Self.fileOperation(result) {
        let created = try Self.files.writeNewFile(grant, bytes: bytes)
        var fields = Self.describeReference(created.reference)
        fields["identity"] = Self.describeIdentity(created.identity)
        return fields
      }
    case "discardSaveGrant":
      guard let grant = args["grant"] as? String else { return result(invalid()) }
      Self.fileOperation(result) {
        Self.files.discardSaveGrant(grant)
        return nil
      }
    case "atomicReplace":
      guard let data = reference(args),
            let bytes = (args["bytes"] as? FlutterStandardTypedData)?.data,
            bytes.count <= Self.maxFileBytes else { return result(invalid()) }
      Self.fileOperation(result) {
        Self.describeIdentity(try Self.files.atomicReplace(data, bytes: bytes))
      }
    case "clipboardReadImage":
      guard let maxEdgePx = Self.imageInteger(args["maxEdgePx"]), maxEdgePx > 0,
            let maxBytes = Self.imageInteger(args["maxBytes"]), maxBytes > 0 else {
        return result(invalid())
      }
      switch ClipboardImageReader().readPNG(maxEdgePx: maxEdgePx, maxBytes: maxBytes) {
      case .success(let bytes):
        result(FlutterStandardTypedData(bytes: bytes))
      case .failure(let error):
        result(FlutterError(code: error.rawValue, message: nil, details: nil))
      }
    case "captureScreenImage":
      guard let maxEdgePx = Self.imageInteger(args["maxEdgePx"]), maxEdgePx > 0,
            let maxBytes = Self.imageInteger(args["maxBytes"]), maxBytes > 0,
            let excludeSelf = args["excludeSelf"] as? NSNumber,
            CFGetTypeID(excludeSelf) == CFBooleanGetTypeID() else {
        return result(invalid())
      }
      let displayID: UInt32?
      if let value = args["displayId"], !(value is NSNull) {
        guard let value = Self.imageInteger(value), value >= 0, value <= Int(UInt32.max) else {
          return result(invalid())
        }
        displayID = UInt32(value)
      } else {
        displayID = nil
      }
      ScreenCapturer().capture(displayID: displayID, excludeSelf: excludeSelf.boolValue,
                               maxEdgePx: maxEdgePx, maxBytes: maxBytes) { outcome in
        DispatchQueue.main.async {
          switch outcome {
          case .success(let bytes):
            result(FlutterStandardTypedData(bytes: bytes))
          case .failure(let error):
            result(FlutterError(code: error.rawValue, message: nil, details: nil))
          }
        }
      }
    case "pickPhotoImage":
      result(FlutterError(code: "unsupported", message: nil, details: nil))
    case "captureCameraImage":
      result(FlutterError(code: "unsupported", message: nil, details: nil))
    case "clipboardWrite":
      guard let text = args["text"] as? String, let concealed = args["concealed"] as? Bool
      else { return result(invalid()) }
      let board = NSPasteboard.general
      if concealed {
        board.prepareForNewContents(with: .currentHostOnly)
      } else {
        board.clearContents()
      }
      let item = NSPasteboardItem()
      guard item.setString(text, forType: .string) else {
        return result(FlutterError(code: "io", message: nil, details: nil))
      }
      if concealed {
        for type in ["ConcealedType", "TransientType", "AutoGeneratedType"] {
          guard item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.\(type)"))
          else { return result(FlutterError(code: "io", message: nil, details: nil)) }
        }
      }
      guard board.writeObjects([item]) else {
        return result(FlutterError(code: "io", message: nil, details: nil))
      }
      result(String(board.changeCount))
    case "clipboardClearIfToken":
      guard let token = args["clipboardToken"] as? String else { return result(invalid()) }
      let board = NSPasteboard.general
      if String(board.changeCount) == token {
        board.clearContents()
        result(true)
      } else {
        result(false)
      }
    // Temporary multi-window transport. Remove with the separate settings window.
    case "stateChanged":
      // 发起窗口已经刷新。其他窗口只接收无负载的变化通知。
      notifyStateChanged()
      result(nil)
    case "openWindow":
      guard let main = args["main"] as? String, let id = args["id"] as? String else {
        return result(invalid())
      }
      ChildWindows.open(main: main, id: id, title: args["title"] as? String ?? "",
                        argument: args["argument"] as? String, result: result)
    case "closeWindow":
      guard let child = window as? SettingsWindow else { return result(invalid()) }
      result(nil)
      DispatchQueue.main.async { child.performClose(nil) }
    case "windowInsets":
      let metrics = currentWindowChromeMetrics()
      lastWindowChromeMetrics = metrics
      result(metrics.payload)
    case "startWindowDrag":
      guard let window else { return result(nil) }
      let event = window.currentEvent ?? NSApp.currentEvent
      result(nil)
      if let event, event.window === window,
         event.type == .leftMouseDown || event.type == .leftMouseDragged {
        window.performDrag(with: event)
      }
    case "performTitlebarDoubleClick":
      guard let window else { return result(nil) }
      let action = TitlebarDoubleClickAction.resolve(
        preference: UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick"),
        fullScreen: window.styleMask.contains(.fullScreen))
      result(nil)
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
    case "keychainPut":
      guard let account = args["account"] as? String,
        let bytes = (args["bytes"] as? FlutterStandardTypedData)?.data,
        let policy = args["policy"] as? String
      else { return result(invalid()) }
      Self.background(result) {
        try await self.secureStore.put(account, bytes, policy: policy)
        return nil
      }
    case "keychainGet":
      guard let account = args["account"] as? String, let prompt = args["prompt"] as? String else {
        return result(invalid())
      }
      Self.background(result) {
        FlutterStandardTypedData(bytes: try await self.secureStore.get(account, prompt: prompt))
      }
    case "keychainDelete":
      guard let account = args["account"] as? String else { return result(invalid()) }
      Self.background(result) {
        try self.secureStore.delete(account)
        return nil
      }
    case "keychainList":
      Self.background(result) { try self.secureStore.list() }
    case "biometricCapability":
      Self.background(result) {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else {
          return "unavailable"
        }
        return context.biometryType == .touchID ? "touchId" : "other"
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// Keychain 调用可能阻塞（生物识别对话框），在后台执行，回主线程交回结果。
  private static func background(_ result: @escaping FlutterResult, _ work: @escaping () async throws -> Any?) {
    Task.detached(priority: .userInitiated) {
      let outcome: Any?
      do {
        outcome = try await work()
      } catch let failure as SecureStore.Failure {
        outcome = FlutterError(code: failure.rawValue, message: nil, details: failure.details)
      } catch {
        outcome = FlutterError(code: "failed", message: nil, details: nil)
      }
      DispatchQueue.main.async { result(outcome) }
    }
  }

  private static func describeReference(_ file: FileReference) -> [String: Any] {
    var fields: [String: Any] = ["reference": file.data.base64EncodedString(),
                                 "displayName": file.url.lastPathComponent,
                                 "directory": file.url.deletingLastPathComponent().path]
    fields["writable"] = file.writable
    return fields
  }

  private static func describeReference(to url: URL) throws -> [String: Any] {
    describeReference(try files.createReference(to: url))
  }

  private static func describeIdentity(_ identity: OpenFileIdentity?) -> [String: String]? {
    identity.map { ["scope": $0.scope, "value": $0.value] }
  }

  private static func fileOperation(_ result: @escaping FlutterResult, on queue: DispatchQueue = fileQueue,
                                    _ work: @escaping () throws -> Any?) {
    queue.async {
      let outcome: Any?
      do {
        outcome = try work()
      } catch {
        let failure = FileOperationError(error)
        outcome = FlutterError(code: failure.rawValue, message: nil, details: failure.details)
      }
      DispatchQueue.main.async { result(outcome) }
    }
  }

  private static func missing() -> FlutterError {
    FlutterError(code: "notFound", message: nil, details: nil)
  }

  private func pickOpenFile(extensions: [String], _ result: @escaping FlutterResult) {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    if !extensions.isEmpty { panel.allowedContentTypes = extensions.compactMap { UTType(filenameExtension: $0) } }
    let finish: (NSApplication.ModalResponse) -> Void = { response in
      guard response == .OK, let url = panel.url else { return result(nil) }
      Self.fileOperation(result) { try Self.describeReference(to: url) }
    }
    present(panel, completion: finish)
  }

  private func pickSaveFile(name: String, extensions: [String], _ result: @escaping FlutterResult) {
    let panel = NSSavePanel()
    if !extensions.isEmpty { panel.allowedContentTypes = extensions.compactMap { UTType(filenameExtension: $0) } }
    panel.nameFieldStringValue = name
    panel.canCreateDirectories = true
    present(panel) { response in
      guard response == .OK, let url = panel.url else { return result(nil) }
      Self.fileOperation(result) {
        let token = try Self.files.selectNewFile(url)
        return ["token": token, "displayName": url.lastPathComponent,
                "directory": url.deletingLastPathComponent().path]
      }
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

  func requestClose(id: String, scope: String, completion: @escaping (Bool) -> Void) {
    let reply = CloseReplyOnce(completion)
    let timeout = DispatchWorkItem { [weak self] in
      reply.finish(false) { self?.sink?(["event": "closeRequestCancelled", "id": id]) }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 120, execute: timeout)
    methods.invokeMethod("requestClose", arguments: ["id": id, "scope": scope]) { response in
      timeout.cancel()
      reply.finish(response as? Bool == true)
    }
  }

  func prepareToClose(windowOnly: Bool, completion: @escaping () -> Void) {
    if let window { SecureKeyboardGuard.shared.detach(window) }
    let reply = CloseReplyOnce { [self] _ in
      _ = onCancel(withArguments: nil)
      methods.setMethodCallHandler(nil)
      events.setStreamHandler(nil)
      completion()
    }
    // 已接入事件通道的子引擎必须归还在途回执。启动未完成才允许超时清理。
    let timeout = DispatchWorkItem { [self] in
      if !windowOnly || !hasListened { reply.finish(false) }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: timeout)
    methods.invokeMethod(windowOnly ? "windowWillClose" : "applicationWillTerminate",
                         arguments: nil) { response in
      timeout.cancel()
      reply.finish(response as? Bool == true)
    }
    cancelWindowOperations(closingStore: true)
  }

  func cancelWindowOperations(closingStore: Bool = false) {
    webAuthenticator.cancelActive()
    secureStore.cancelAuthentication(closingStore: closingStore)
    for panel in Array(panels.values) { panel.cancel(nil) }
  }

  private func reference(_ args: [String: Any]) -> Data? {
    guard let text = args["reference"] as? String, text.utf8.count <= Self.maxReferenceBytes else { return nil }
    return Data(base64Encoded: text)
  }

  /// Image budgets and display IDs accept integer values, not booleans or floating-point values.
  private static func imageInteger(_ value: Any?) -> Int? {
    guard let value = value as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
          !["f", "d"].contains(String(cString: value.objCType)) else { return nil }
    return value as? Int
  }

  private func invalid() -> FlutterError {
    FlutterError(code: "invalidArgument", message: nil, details: nil)
  }

  func notifyStateChanged() {
    NotificationCenter.default.post(name: Self.stateChanged, object: self)
  }

  // Only the main engine subscribes. Child engines use the same process-wide listener.
  private final class IPCSubscription {
    let sink: FlutterEventSink
    lazy var service = LocalIPC { [weak self] event in self?.report(event) }

    init(_ sink: @escaping FlutterEventSink) { self.sink = sink }

    private func report(_ event: LocalIPC.Event) {
      switch event {
      case let .connected(id, peer):
        sink(["event": "localIpcConnected", "connectionId": id, "peer": peer])
      case let .message(id, bytes):
        sink(["event": "localIpcMessage", "connectionId": id, "bytes": FlutterStandardTypedData(bytes: bytes)])
      case let .disconnected(id):
        sink(["event": "localIpcDisconnected", "connectionId": id])
      }
    }
  }

  private func ipcOperation(_ result: @escaping FlutterResult, _ work: @escaping (LocalIPC) throws -> Void) {
    let main = (NSApp.delegate as? AppDelegate)?.mainFlutterWindow as? MainFlutterWindow
    guard let service = main?.platform?.ipcSubscription?.service else {
      return result(FlutterError(code: "unavailable", message: nil, details: nil))
    }
    Self.fileOperation(result, on: Self.ipcQueue) {
      try work(service)
      return nil
    }
  }

  private func cancelIPCSubscription() {
    guard let service = ipcSubscription?.service else { return }
    ipcSubscription = nil
    Self.ipcQueue.async { service.shutdown() }
  }

  /// 上报菜单项被选中；打开什么由 Flutter 决定。
  func menuSelected(_ item: String) {
    sink?(["event": "menuSelected", "item": item])
  }

  func windowArgument(_ argument: String) {
    if let sink {
      sink(["event": "windowArgument", "argument": argument])
    } else {
      pendingWindowArguments.append(argument)
    }
  }

  /// 上报文件拖入：保存系统授予的 URL，只交付不透明句柄。
  func fileDropped(_ url: URL) -> Bool {
    guard let sink, let handle = try? Self.drops.receive(url) else { return false }
    sink(["event": "fileDropped", "handle": handle])
    return true
  }

  // MARK: 系统事件

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    removeObservers()
    sink = events
    hasListened = true
    for argument in pendingWindowArguments { windowArgument(argument) }
    pendingWindowArguments.removeAll()
    let local = NotificationCenter.default
    if window is MainFlutterWindow {
      cancelIPCSubscription()
      ipcSubscription = IPCSubscription(events)
      observe(DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsLocked"), "screenLocked")
      observe(NSWorkspace.shared.notificationCenter, NSWorkspace.willSleepNotification, "willSleep")
      observe(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification, "didWake")
      observe(local, NSApplication.didBecomeActiveNotification, "appActivated")
      observe(local, NSApplication.didResignActiveNotification, "appDeactivated")
    }
    observers.append((local, local.addObserver(
      forName: Self.stateChanged, object: nil, queue: .main
    ) { [weak self] notice in
      guard let self, notice.object as? PlatformChannel !== self else { return }
      self.sink?(["event": "stateChanged"])
    }))
    if let window {
      observeWindowChrome(window, local: local)
    }
    DispatchQueue.main.async { [weak self] in
      self?.emitWindowInsetsIfChanged()
    }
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
        self?.emitWindowInsetsIfChanged()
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
          self?.emitWindowInsetsIfChanged()
        }
        observers.append((local, token))
      }
    }
  }

  private func currentWindowChromeMetrics() -> WindowChromeMetrics {
    guard let window, let contentView = window.contentView else { return .empty }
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
      fullScreen: window.styleMask.contains(.fullScreen))
  }

  private func emitWindowInsetsIfChanged() {
    guard let sink else { return }
    let metrics = currentWindowChromeMetrics()
    guard metrics != lastWindowChromeMetrics else { return }
    lastWindowChromeMetrics = metrics
    sink(["event": "windowInsetsChanged", "insets": metrics.payload])
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    removeObservers()
    cancelIPCSubscription()
    sink = nil
    return nil
  }

  private func removeObservers() {
    for (center, token) in observers { center.removeObserver(token) }
    observers.removeAll()
  }

  deinit {
    webAuthenticator.cancelActive()
    removeObservers()
  }

  private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ event: String) {
    let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
      self?.sink?(event)
    }
    observers.append((center, token))
  }
}
