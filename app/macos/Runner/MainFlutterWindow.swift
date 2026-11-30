import Cocoa
import FlutterMacOS
import LocalAuthentication
import UniformTypeIdentifiers

// macOS 原子能力（docs/dev/architecture.md「能力清单」）。只用系统名词，
// 只持有系统句柄并如实返回结果；顺序、重试、截止时间都由 Rust 决定。

class MainFlutterWindow: NSWindow, NSWindowDelegate {
  private(set) var platform: PlatformChannel?

  /// 产品名 Keelune Next 仅用于与老版分开安装；运行时会按 CFBundleName 改写标题，
  /// 这里固定为 Keelune，与老版、H5 一致。
  override var title: String {
    get { super.title }
    set { super.title = "Keelune" }
  }

  override func awakeFromNib() {
    // 与老版一致：内容区默认 1120×760、最小 700×600，记住上次位置。
    let standardContentSize = NSSize(width: 1120, height: 760)
    let standardMinimumSize = NSSize(width: 700, height: 600)
    contentMinSize = standardMinimumSize
    let restored = setFrameUsingName("KeeluneMainWindow")
    if !restored || contentLayoutRect.width < standardMinimumSize.width
      || contentLayoutRect.height < standardMinimumSize.height {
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
    return urls?.first
  }
}

/// 首帧前的窗口底色与 Flutter surface 一致（浅 #FFFFFF / 深 #1E1E1E），避免冷启动闪一块异色。
let launchSurface = NSColor(name: nil) { appearance in
  appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    ? NSColor(srgbRed: 0x1E / 255, green: 0x1E / 255, blue: 0x1E / 255, alpha: 1)
    : .white
}

private final class SettingsWindow: NSWindow {
  func restorePosition(using name: NSWindow.FrameAutosaveName) {
    // 旧版保存了可调整窗口的完整 frame。只沿用左上角。
    if !setFrameUsingName(name, force: true) { center() }
    setFrameAutosaveName(name)
    fitToScreen(keepVisible: true)

    let notifications = NotificationCenter.default
    notifications.addObserver(self, selector: #selector(changedScreen(_:)),
      name: NSWindow.didChangeScreenNotification, object: self)
    notifications.addObserver(self, selector: #selector(changedScreen(_:)),
      name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
  }

  @objc private func changedScreen(_ notification: Notification) {
    fitToScreen(keepVisible: notification.name == NSApplication.didChangeScreenParametersNotification)
  }

  private func fitToScreen(keepVisible: Bool) {
    guard let visible = (screen ?? NSScreen.main)?.visibleFrame else { return }
    let ideal = frameRect(forContentRect: NSRect(origin: .zero, size: SettingsWindowTokens.initial))
    let size = NSSize(width: min(ideal.width, visible.width), height: min(ideal.height, visible.height))
    guard keepVisible || frame.size != size else { return }
    let origin = NSPoint(
      x: min(max(frame.minX, visible.minX), visible.maxX - size.width),
      y: min(max(frame.maxY - size.height, visible.minY), visible.maxY - size.height))
    let target = NSRect(origin: origin, size: size)
    if target != frame { setFrame(target, display: isVisible) }
  }
}

/// 由 Dart 入口函数驱动的附加窗口：每个窗口一个 FlutterEngine，同一 id 只开一个。
/// 同进程，静态链接的 Rust 只有一份。窗口关闭后等待引擎归还在途回执。
enum ChildWindows {
  private static var open: [String: NSWindow] = [:]
  private static var observers: [String: NSObjectProtocol] = [:]

  private static let closing = DispatchGroup()

  static func open(main: String, id: String, title: String) {
    if let w = open[id] {
      w.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
      return
    }
    let project = FlutterDartProject()
    let controller = FlutterViewController(project: project)
    // 与主窗口相同：首帧前先铺底色，否则打开时先黑一下。
    controller.backgroundColor = launchSurface
    controller.engine.run(withEntrypoint: main)
    let window = SettingsWindow(
      contentRect: NSRect(origin: .zero, size: SettingsWindowTokens.initial),
      styleMask: [.titled, .closable, .miniaturizable],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentViewController = controller
    window.backgroundColor = launchSurface
    window.setContentSize(SettingsWindowTokens.initial)
    window.standardWindowButton(.zoomButton)?.isEnabled = false
    window.collectionBehavior = [.fullScreenNone]
    window.title = title
    window.restorePosition(using: "Keelune-\(id)")
    RegisterGeneratedPlugins(registry: controller)
    let channel = PlatformChannel(messenger: controller.engine.binaryMessenger, window: window)
    observers[id] = NotificationCenter.default.addObserver(
      forName: NSWindow.willCloseNotification, object: window, queue: .main
    ) { _ in
      if let o = observers.removeValue(forKey: id) { NotificationCenter.default.removeObserver(o) }
      open.removeValue(forKey: id)
      closing.enter()
      channel.prepareToClose(windowOnly: true) {
        controller.engine.shutDownEngine()
        closing.leave()
      }
    }
    open[id] = window
    window.makeKeyAndOrderFront(nil)
  }

  static func closeAll(completion: @escaping () -> Void) {
    for window in Array(open.values) { window.close() }
    closing.notify(queue: .main, execute: completion)
  }
}

final class PlatformChannel: NSObject, FlutterStreamHandler, NSMenuItemValidation {
  private let secureStore: SecureStore
  private static let files = ScopedFiles()
  private static let fileQueue = DispatchQueue(label: "tech.taicheng.keelune.file-access", qos: .userInitiated)
  private static let stateChanged = Notification.Name("KeeluneStateChanged")
  static let maxFileBytes = 32 * 1024 * 1024
  static let maxReferenceBytes = 1024 * 1024

  private let methods: FlutterMethodChannel
  private let events: FlutterEventChannel
  private weak var window: NSWindow?
  private var sink: FlutterEventSink?
  private var menuItems: [String: Bool] = [:]
  private var panels: [ObjectIdentifier: NSSavePanel] = [:]
  private var observers: [(NotificationCenter, NSObjectProtocol)] = []
  /// 拖入时系统授予的文件 URL，按不透明句柄保存；只保留最近一次。
  private static var drops = DroppedFileHandles()

  init(messenger: FlutterBinaryMessenger, window: NSWindow) {
    guard let bundleID = Bundle.main.bundleIdentifier else {
      preconditionFailure("Missing CFBundleIdentifier")
    }
    secureStore = SecureStore(service: bundleID + ".secure-store")
    methods = FlutterMethodChannel(name: "keelune/platform", binaryMessenger: messenger)
    events = FlutterEventChannel(name: "keelune/platform/events", binaryMessenger: messenger)
    self.window = window
    super.init()
    methods.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result) ?? result(FlutterMethodNotImplemented)
    }
    events.setStreamHandler(self)
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "setMenuItems":
      guard let items = call.arguments as? [String: Bool] else { return result(invalid()) }
      menuItems = items
      (NSApp.delegate as? AppDelegate)?.refreshEditMenu()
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
    case "pickOpenFile":
      pickOpenFile(extensions: args["allowedExtensions"] as? [String] ?? [], result)
    case "resolveReference":
      guard let data = reference(args) else { return result(invalid()) }
      Self.fileOperation(result) {
        let resolved = try Self.files.resolve(data)
        return ["path": resolved.url.path, "stale": resolved.stale]
      }
    case "createReference":
      guard let handle = args["handle"] as? String else { return result(invalid()) }
      guard let url = try? Self.drops.take(handle) else { return result(Self.missing()) }
      Self.fileOperation(result) { try Self.describeReference(to: url) }
    case "discardHandle":
      guard let handle = args["handle"] as? String else { return result(invalid()) }
      Self.drops.discard(handle)
      result(nil)
    case "beginAccess":
      guard let data = reference(args) else { return result(invalid()) }
      Self.fileOperation(result) { try Self.files.beginAccess(data) }
    case "endAccess":
      guard let lease = args["lease"] as? String else { return result(invalid()) }
      Self.fileOperation(result) { try Self.files.endAccess(lease); return nil }
    case "openFd":
      guard let lease = args["lease"] as? String, let raw = args["mode"] as? String,
        let mode = OpenFileMode(rawValue: raw) else { return result(invalid()) }
      Self.fileOperation(result) { try Self.files.openFd(lease: lease, mode: mode) }
    case "fileIdentity":
      guard let fd = args["fd"] as? Int32, fd >= 0 else { return result(invalid()) }
      Self.fileOperation(result) {
        try ScopedFiles.identity(of: fd).map { ["scope": $0.scope, "value": $0.value] }
      }
    case "closeFd":
      guard let fd = args["fd"] as? Int32, fd >= 0 else { return result(invalid()) }
      Self.fileOperation(result) {
        guard Darwin.close(fd) == 0 else { throw FileOperationError(posix: errno) }
        return nil
      }
    case "openURL":
      guard let address = args["url"] as? String, let url = URL(string: address) else {
        return result(invalid())
      }
      result(NSWorkspace.shared.open(url))
    case "revealInFileManager":
      guard let data = reference(args) else { return result(invalid()) }
      do {
        let (url, _) = try Self.files.resolve(data)
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard try url.checkResourceIsReachable() else { return result(Self.missing()) }
        NSWorkspace.shared.activateFileViewerSelecting([url])
        result(nil)
      } catch {
        let failure = (error as? FileOperationError) ?? FileOperationError(error)
        result(FlutterError(code: failure.rawValue, message: nil, details: nil))
      }
    case "releaseReference":
      guard reference(args) != nil else { return result(invalid()) }
      // 书签数据由调用方保存；本平台没有需要释放的句柄。
      result(nil)
    case "pickNewFile":
      guard let name = args["name"] as? String else { return result(invalid()) }
      pickNewFile(name: name, result)
    case "stageNewFile":
      guard let reference = args["reference"] as? String,
        let bytes = args["bytes"] as? FlutterStandardTypedData else { return result(invalid()) }
      Self.fileOperation(result) {
        try Self.files.stageNewFile(reference, bytes: bytes.data)
        return nil
      }
    case "planSiblingStage", "stageSiblingFile", "inspectSiblingStage", "discardSiblingStage":
      // TODO: Wire these operations when the filesystem can conditionally replace an existing file.
      result(FlutterError(code: "unsupported", message: nil, details: nil))
    case "publishFileIfUnchanged":
      result(["status": "unsupported"])
    case "publishNewFile":
      guard let reference = args["reference"] as? String else { return result(invalid()) }
      Self.fileOperation(result) {
        try Self.files.publishNewFile(reference)
        return nil
      }
    case "discardNewFile":
      guard let reference = args["reference"] as? String else { return result(invalid()) }
      Self.fileOperation(result) {
        Self.files.discardNewFile(reference)
        return nil
      }
    case "pickSaveFile":
      pickSaveFile(name: args["suggestedName"] as? String ?? "",
                   extensions: args["allowedExtensions"] as? [String] ?? [], result)
    case "atomicReplace":
      guard let data = reference(args),
            let bytes = (args["bytes"] as? FlutterStandardTypedData)?.data,
            bytes.count <= Self.maxFileBytes else { return result(invalid()) }
      DispatchQueue.global(qos: .userInitiated).async {
        let outcome = Self.atomicReplace(data, bytes)
        DispatchQueue.main.async { result(outcome) }
      }
    case "clipboardWrite":
      guard let text = args["text"] as? String else { return result(invalid()) }
      let board = NSPasteboard.general
      board.clearContents()
      let item = NSPasteboardItem()
      item.setString(text, forType: .string)
      // nspasteboard.org 约定：剪贴板管理器不记录这条内容。
      item.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
      guard board.writeObjects([item]) else {
        return result(FlutterError(code: "io", message: nil, details: nil))
      }
      result(String(board.changeCount))
    case "clipboardClearIfOwner":
      guard let owner = args["owner"] as? String else { return result(invalid()) }
      let board = NSPasteboard.general
      if String(board.changeCount) == owner {
        board.clearContents()
        result(true)
      } else {
        result(false)
      }
    case "stateChanged":
      // 发起窗口已经刷新。其他窗口只接收无负载的变化通知。
      NotificationCenter.default.post(name: PlatformChannel.stateChanged, object: self)
      result(nil)
    case "openWindow":
      guard let main = args["main"] as? String, let id = args["id"] as? String else {
        return result(invalid())
      }
      ChildWindows.open(main: main, id: id, title: args["title"] as? String ?? "")
      result(nil)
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
      guard let account = args["account"] as? String else { return result(invalid()) }
      Self.background(result) { FlutterStandardTypedData(bytes: try await self.secureStore.get(account)) }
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
        outcome = FlutterError(code: failure.rawValue, message: nil, details: nil)
      } catch {
        outcome = FlutterError(code: "failed", message: nil, details: nil)
      }
      DispatchQueue.main.async { result(outcome) }
    }
  }

  private static func describeReference(to url: URL) throws -> [String: Any] {
    let file = try files.createReference(to: url)
    var fields: [String: Any] = ["reference": file.data.base64EncodedString(),
                                 "path": url.path, "displayName": url.lastPathComponent,
                                 "directory": url.deletingLastPathComponent().path]
    if let writable = file.writable { fields["writable"] = writable }
    return fields
  }

  private static func fileOperation(_ result: @escaping FlutterResult,
                                    _ work: @escaping () throws -> Any?) {
    fileQueue.async {
      let outcome: Any?
      do {
        outcome = try work()
      } catch {
        let code = (error as? NewFileError)?.rawValue
          ?? ((error as? FileOperationError) ?? FileOperationError(error)).rawValue
        outcome = FlutterError(code: code, message: nil, details: nil)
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

  private func pickNewFile(name: String, _ result: @escaping FlutterResult) {
    let panel = NSSavePanel()
    panel.nameFieldStringValue = name
    panel.canCreateDirectories = true
    present(panel) { response in
      guard response == .OK, let url = panel.url else { return result(nil) }
      Self.fileOperation(result) { try Self.files.selectNewFile(url) }
    }
  }

  /// 系统保存面板。目标须存在才能签发安全书签，先创建空文件（不覆盖已有内容），
  /// 真正内容由 atomicReplace 写入。返回可读写引用。
  private func pickSaveFile(name: String, extensions: [String], _ result: @escaping FlutterResult) {
    let panel = NSSavePanel()
    if !extensions.isEmpty { panel.allowedContentTypes = extensions.compactMap { UTType(filenameExtension: $0) } }
    panel.nameFieldStringValue = name
    panel.canCreateDirectories = true
    let finish: (NSApplication.ModalResponse) -> Void = { response in
      guard response == .OK, let url = panel.url else { return result(nil) }
      if !FileManager.default.fileExists(atPath: url.path) {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
          return result(FlutterError(code: "permissionDenied", message: nil, details: nil))
        }
      }
      do {
        let data = try url.bookmarkData(
          options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
        result(["reference": data.base64EncodedString(), "path": url.path,
                "displayName": url.lastPathComponent,
                "directory": url.deletingLastPathComponent().path])
      } catch {
        result(FlutterError(code: "permissionDenied", message: nil, details: nil))
      }
    }
    present(panel, completion: finish)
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
    methods.invokeMethod("requestClose", arguments: ["id": id, "scope": scope]) { response in
      completion(response as? Bool == true)
    }
  }

  func prepareToClose(windowOnly: Bool, completion: @escaping () -> Void) {
    // Keep the channel alive while Dart completes outstanding native effects.
    methods.invokeMethod(windowOnly ? "windowWillClose" : "applicationWillTerminate",
                         arguments: nil) { [self] _ in
      _ = self.onCancel(withArguments: nil)
      completion()
    }
    secureStore.cancelAuthentication()
    for panel in Array(panels.values) { panel.cancel(nil) }
  }

  /// 同目录临时文件写入并 sync 后 rename 覆盖（Foundation .atomic）。
  private static func atomicReplace(_ data: Data, _ bytes: Data) -> Any? {
    var stale = false
    guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI],
                             relativeTo: nil, bookmarkDataIsStale: &stale) else {
      return FlutterError(code: "notFound", message: nil, details: nil)
    }
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    do {
      try bytes.write(to: url, options: .atomic)
      return nil
    } catch let error as CocoaError where error.code == .fileWriteNoPermission {
      return FlutterError(code: "permissionDenied", message: nil, details: nil)
    } catch {
      return FlutterError(code: "io", message: nil, details: nil)
    }
  }

  private func reference(_ args: [String: Any]) -> Data? {
    guard let text = args["reference"] as? String, text.utf8.count <= Self.maxReferenceBytes else { return nil }
    return Data(base64Encoded: text)
  }

  private func invalid() -> FlutterError {
    FlutterError(code: "invalidArgument", message: nil, details: nil)
  }

  /// 上报菜单项被选中；打开什么由 Flutter 决定。
  func menuSelected(_ item: String) {
    sink?(["event": "menuSelected", "item": item])
  }

  @objc func forwardUndo(_ sender: NSMenuItem) {
    menuSelected("undo")
  }

  @objc func forwardRedo(_ sender: NSMenuItem) {
    menuSelected("redo")
  }

  func validateMenuItem(_ item: NSMenuItem) -> Bool {
    switch item.action {
    case #selector(forwardUndo(_:)): return menuItems["undo"] == true
    case #selector(forwardRedo(_:)): return menuItems["redo"] == true
    default: return false
    }
  }

  /// 上报文件拖入：保存系统授予的 URL，只交付不透明句柄。
  func fileDropped(_ url: URL) -> Bool {
    guard let sink else { return false }
    let handle = Self.drops.receive(url)
    sink(["event": "fileDropped", "handle": handle])
    return true
  }

  // MARK: 系统事件

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events
    let local = NotificationCenter.default
    if window is MainFlutterWindow {
      observe(DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsLocked"), "screenLocked")
      observe(NSWorkspace.shared.notificationCenter, NSWorkspace.willSleepNotification, "willSleep")
      observe(local, NSApplication.didBecomeActiveNotification, "appActivated")
      observe(local, NSApplication.didResignActiveNotification, "appDeactivated")
    }
    observers.append((local, local.addObserver(
      forName: Self.stateChanged, object: nil, queue: .main
    ) { [weak self] notice in
      guard let self, notice.object as? PlatformChannel !== self else { return }
      self.sink?(["event": "stateChanged"])
    }))
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    for (center, token) in observers { center.removeObserver(token) }
    observers.removeAll()
    sink = nil
    return nil
  }

  private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ event: String) {
    let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
      self?.sink?(event)
    }
    observers.append((center, token))
  }
}
