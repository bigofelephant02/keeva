import Cocoa
import FlutterMacOS

// macOS 原子能力（docs/dev/architecture.md「能力清单」）。只用系统名词，
// 只持有系统句柄并如实返回结果；顺序、重试、截止时间都由 Rust 决定。

class MainFlutterWindow: NSWindow {
  private var platform: PlatformChannel?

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
    // 首帧前的窗口底色与 Flutter surface 一致（浅 #FFFFFF / 深 #1E1E1E），避免冷启动闪一块异色。
    let surface = NSColor(name: nil) { appearance in
      appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        ? NSColor(srgbRed: 0x1E / 255, green: 0x1E / 255, blue: 0x1E / 255, alpha: 1)
        : .white
    }
    self.backgroundColor = surface
    flutterViewController.backgroundColor = surface
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    platform = PlatformChannel(messenger: flutterViewController.engine.binaryMessenger, window: self)

    super.awakeFromNib()
  }
}

final class PlatformChannel: NSObject, FlutterStreamHandler {
  static let maxFileBytes = 32 * 1024 * 1024
  static let maxReferenceBytes = 1024 * 1024

  private let methods: FlutterMethodChannel
  private let events: FlutterEventChannel
  private weak var window: NSWindow?
  private var sink: FlutterEventSink?
  private var observers: [(NotificationCenter, NSObjectProtocol)] = []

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
    default:
      result(FlutterMethodNotImplemented)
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
