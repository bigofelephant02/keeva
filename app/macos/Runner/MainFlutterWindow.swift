import Cocoa
import FlutterMacOS
import LocalAuthentication
import Security

/// 本机 Keychain 通用条目（Data Protection Keychain，不同步）。写入附带生物识别访问策略：
/// biometryCurrentSet——增删指纹后条目读作不存在；WhenPasscodeSetThisDeviceOnly——只留本机。
/// 只做单项系统操作并如实返回 OSStatus 分类；条目内容与版本由 Rust 决定。
enum SecureStore {
  static let service = "tech.taicheng.keelune.secure-store"

  enum Failure: Error {
    case cancelled, notFound, unavailable, failed

    var code: String {
      switch self {
      case .cancelled: return "cancelled"
      case .notFound: return "notFound"
      case .unavailable: return "unavailable"
      case .failed: return "failed"
      }
    }

    init(_ status: OSStatus) {
      switch status {
      case errSecUserCanceled: self = .cancelled
      case errSecItemNotFound: self = .notFound
      case errSecNotAvailable, errSecInteractionNotAllowed, errSecMissingEntitlement,
        errSecUnimplemented, errSecNoAccessForItem:
        self = .unavailable
      default: self = .failed
      }
    }
  }

  private static func base(_ account: String? = nil) -> [String: Any] {
    var q: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrSynchronizable as String: false,
      kSecUseDataProtectionKeychain as String: true,
    ]
    if let account { q[kSecAttrAccount as String] = account }
    return q
  }

  /// 同 account 覆盖：先删再加（带访问策略的条目不能就地更新访问策略）。
  static func put(_ account: String, _ bytes: Data) throws {
    var error: Unmanaged<CFError>?
    guard let control = SecAccessControlCreateWithFlags(
      nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .biometryCurrentSet, &error)
    else { throw Failure.unavailable }
    SecItemDelete(base(account) as CFDictionary)
    var q = base(account)
    q[kSecAttrAccessControl as String] = control
    q[kSecValueData as String] = bytes
    let status = SecItemAdd(q as CFDictionary, nil)
    guard status == errSecSuccess else { throw Failure(status) }
  }

  /// 读取；系统按访问策略弹出生物识别。阻塞调用，须在后台队列执行。
  static func get(_ account: String) throws -> Data {
    let context = LAContext()
    context.localizedReason = "读取钥匙串条目"
    var q = base(account)
    q[kSecReturnData as String] = true
    q[kSecMatchLimit as String] = kSecMatchLimitOne
    q[kSecUseAuthenticationContext as String] = context
    var out: CFTypeRef?
    let status = SecItemCopyMatching(q as CFDictionary, &out)
    guard status == errSecSuccess else { throw Failure(status) }
    guard let data = out as? Data else { throw Failure.failed }
    return data
  }

  /// 删除；不存在也算成功。
  static func delete(_ account: String) {
    SecItemDelete(base(account) as CFDictionary)
  }

  /// 只列 account，不读内容、不弹验证。
  static func list() -> [String] {
    let context = LAContext()
    context.interactionNotAllowed = true
    var q = base()
    q[kSecReturnAttributes as String] = true
    q[kSecMatchLimit as String] = kSecMatchLimitAll
    q[kSecUseAuthenticationContext as String] = context
    var out: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
      let items = out as? [[String: Any]]
    else { return [] }
    return items.compactMap { $0[kSecAttrAccount as String] as? String }
  }
}

// macOS 原子能力（docs/dev/architecture.md「能力清单」）。只用系统名词，
// 只持有系统句柄并如实返回结果；顺序、重试、截止时间都由 Rust 决定。

class MainFlutterWindow: NSWindow {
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
    registerForDraggedTypes([.fileURL])

    super.awakeFromNib()
  }

  // MARK: 文件拖入：只取第一个文件 URL，原样交给平台通道。

  @objc func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    droppedURL(sender) == nil ? [] : .copy
  }

  @objc func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    guard let url = droppedURL(sender) else { return false }
    platform?.fileDropped(url)
    return true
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
/// 同进程，静态链接的 Rust 只有一份。窗口关闭即释放引擎。
enum ChildWindows {
  private static var open: [String: NSWindow] = [:]
  private static var channels: [String: PlatformChannel] = [:]
  private static var observers: [String: NSObjectProtocol] = [:]

  static func open(main: String, id: String) {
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
    window.title = "设置"
    window.restorePosition(using: "Keelune-\(id)")
    RegisterGeneratedPlugins(registry: controller)
    channels[id] = PlatformChannel(messenger: controller.engine.binaryMessenger, window: window)
    observers[id] = NotificationCenter.default.addObserver(
      forName: NSWindow.willCloseNotification, object: window, queue: .main
    ) { _ in
      if let o = observers.removeValue(forKey: id) { NotificationCenter.default.removeObserver(o) }
      channels.removeValue(forKey: id)
      open.removeValue(forKey: id)
      controller.engine.shutDownEngine()
    }
    open[id] = window
    window.makeKeyAndOrderFront(nil)
  }
}

final class PlatformChannel: NSObject, FlutterStreamHandler {
  static let settingsChanged = Notification.Name("KeeluneSettingsChanged")
  static let maxFileBytes = 32 * 1024 * 1024
  static let maxReferenceBytes = 1024 * 1024

  private let methods: FlutterMethodChannel
  private let events: FlutterEventChannel
  private weak var window: NSWindow?
  private var sink: FlutterEventSink?
  private var observers: [(NotificationCenter, NSObjectProtocol)] = []
  /// 拖入时系统授予的文件 URL，按不透明句柄保存；只保留最近一次。
  private var drops: [String: URL] = [:]

  init(messenger: FlutterBinaryMessenger, window: NSWindow) {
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
    case "pickOpenFile":
      pickOpenFile(extensions: args["allowedExtensions"] as? [String] ?? [], result)
    case "resolveReference":
      guard let data = reference(args) else { return result(invalid()) }
      do {
        let (url, stale) = try resolve(data)
        result(["path": url.path, "stale": stale])
      } catch {
        result(FlutterError(code: "invalidReference", message: nil, details: nil))
      }
    case "createReference":
      guard let handle = args["handle"] as? String, let url = drops.removeValue(forKey: handle) else {
        return result(FlutterError(code: "notFound", message: nil, details: nil))
      }
      let writable = FileManager.default.isWritableFile(atPath: url.path)
      do {
        let data = try url.bookmarkData(
          options: writable ? [.withSecurityScope] : [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
          includingResourceValuesForKeys: nil, relativeTo: nil)
        result(["reference": data.base64EncodedString(), "path": url.path, "writable": writable])
      } catch {
        result(FlutterError(code: "permissionDenied", message: nil, details: nil))
      }
    case "revealInFileManager":
      guard let data = reference(args) else { return result(invalid()) }
      do {
        let (url, _) = try resolve(data)
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard FileManager.default.fileExists(atPath: url.path) else {
          return result(FlutterError(code: "notFound", message: nil, details: nil))
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
        result(nil)
      } catch {
        result(FlutterError(code: "notFound", message: nil, details: nil))
      }
    case "releaseReference":
      // 书签数据由调用方保存；本平台没有需要释放的句柄。
      result(nil)
    case "readFile":
      guard let data = reference(args) else { return result(invalid()) }
      DispatchQueue.global(qos: .userInitiated).async {
        let outcome = Self.readFile(data)
        DispatchQueue.main.async { result(outcome) }
      }
    case "pickSaveFile":
      pickSaveFile(name: args["suggestedName"] as? String ?? "", result)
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
    case "settingsChanged":
      // 同进程广播：每个窗口的通道都转给自己的 Flutter 引擎。
      NotificationCenter.default.post(name: PlatformChannel.settingsChanged, object: nil)
      result(nil)
    case "openWindow":
      guard let main = args["main"] as? String, let id = args["id"] as? String else {
        return result(invalid())
      }
      ChildWindows.open(main: main, id: id)
      result(nil)
    case "keychainPut":
      guard let account = args["account"] as? String,
        let bytes = (args["bytes"] as? FlutterStandardTypedData)?.data
      else { return result(invalid()) }
      Self.background(result) {
        try SecureStore.put(account, bytes)
        return nil
      }
    case "keychainGet":
      guard let account = args["account"] as? String else { return result(invalid()) }
      Self.background(result) { FlutterStandardTypedData(bytes: try SecureStore.get(account)) }
    case "keychainDelete":
      guard let account = args["account"] as? String else { return result(invalid()) }
      Self.background(result) {
        SecureStore.delete(account)
        return nil
      }
    case "keychainList":
      Self.background(result) { SecureStore.list() }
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
  private static func background(_ result: @escaping FlutterResult, _ work: @escaping () throws -> Any?) {
    DispatchQueue.global(qos: .userInitiated).async {
      let outcome: Any?
      do {
        outcome = try work()
      } catch let failure as SecureStore.Failure {
        outcome = FlutterError(code: failure.code, message: nil, details: nil)
      } catch {
        outcome = FlutterError(code: "failed", message: nil, details: nil)
      }
      DispatchQueue.main.async { result(outcome) }
    }
  }

  private func pickOpenFile(extensions: [String], _ result: @escaping FlutterResult) {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    if !extensions.isEmpty { panel.allowedFileTypes = extensions }
    let finish: (NSApplication.ModalResponse) -> Void = { response in
      guard response == .OK, let url = panel.url else { return result(nil) }
      // 不再只申请只读书签：可写的库以后要能保存；不可写的如实报告（§2.2）。
      let writable = FileManager.default.isWritableFile(atPath: url.path)
      do {
        let data = try url.bookmarkData(
          options: writable ? [.withSecurityScope] : [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
          includingResourceValuesForKeys: nil, relativeTo: nil)
        result(["reference": data.base64EncodedString(), "path": url.path, "writable": writable])
      } catch {
        result(FlutterError(code: "permissionDenied", message: nil, details: nil))
      }
    }
    if let window = window {
      panel.beginSheetModal(for: window, completionHandler: finish)
    } else {
      finish(panel.runModal())
    }
  }

  /// 系统保存面板。目标须存在才能签发安全书签，先创建空文件（不覆盖已有内容），
  /// 真正内容由 atomicReplace 写入。返回可读写引用。
  private func pickSaveFile(name: String, _ result: @escaping FlutterResult) {
    let panel = NSSavePanel()
    panel.allowedFileTypes = ["kdbx"]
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
        result(["reference": data.base64EncodedString(), "path": url.path])
      } catch {
        result(FlutterError(code: "permissionDenied", message: nil, details: nil))
      }
    }
    if let window = window {
      panel.beginSheetModal(for: window, completionHandler: finish)
    } else {
      finish(panel.runModal())
    }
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

  private func resolve(_ data: Data) throws -> (URL, Bool) {
    var stale = false
    let url = try URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI],
                      relativeTo: nil, bookmarkDataIsStale: &stale)
    return (url, stale)
  }

  private static func readFile(_ data: Data) -> Any {
    var stale = false
    guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI],
                             relativeTo: nil, bookmarkDataIsStale: &stale) else {
      return FlutterError(code: "notFound", message: nil, details: nil)
    }
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    guard let handle = try? FileHandle(forReadingFrom: url) else {
      let exists = FileManager.default.fileExists(atPath: url.path)
      return FlutterError(code: exists ? "permissionDenied" : "notFound", message: nil, details: nil)
    }
    defer { try? handle.close() }
    // 多读 1 字节用于判断超限，不信任事先取得的文件大小。
    guard let bytes = try? handle.read(upToCount: maxFileBytes + 1) else {
      return FlutterError(code: "io", message: nil, details: nil)
    }
    if bytes.count > maxFileBytes {
      return FlutterError(code: "tooLarge", message: nil, details: nil)
    }
    return FlutterStandardTypedData(bytes: bytes)
  }

  private func invalid() -> FlutterError {
    FlutterError(code: "invalidArgument", message: nil, details: nil)
  }

  /// 上报菜单项被选中；打开什么由 Flutter 决定。
  func menuSelected(_ item: String) {
    sink?(["event": "menuSelected", "item": item])
  }

  /// 上报文件拖入：保存系统授予的 URL，只把句柄与路径交出去。
  func fileDropped(_ url: URL) {
    let handle = UUID().uuidString
    drops = [handle: url]
    sink?(["event": "fileDropped", "handle": handle, "path": url.path])
  }

  // MARK: 系统事件

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events
    let distributed = DistributedNotificationCenter.default()
    let workspace = NSWorkspace.shared.notificationCenter
    let local = NotificationCenter.default
    observe(distributed, Notification.Name("com.apple.screenIsLocked"), "screenLocked")
    observe(workspace, NSWorkspace.willSleepNotification, "willSleep")
    observe(local, NSApplication.didBecomeActiveNotification, "appActivated")
    observe(local, NSApplication.didResignActiveNotification, "appDeactivated")
    observers.append((local, local.addObserver(
      forName: Self.settingsChanged, object: nil, queue: .main
    ) { [weak self] _ in self?.sink?(["event": "settingsChanged"]) }))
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
