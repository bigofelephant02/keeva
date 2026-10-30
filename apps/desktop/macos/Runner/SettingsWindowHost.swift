import Cocoa
import FlutterMacOS
import LocalAuthentication

// A native window and system-capability adapter. All settings content and
// interaction live in Flutter; this engine never constructs a CoreBridge/Host.
final class SettingsWindowHost: NSObject, NSWindowDelegate {
  private weak var vaultWindow: MainFlutterWindow?
  private let engine: FlutterEngine
  private let channel: FlutterMethodChannel
  private let window: NSWindow
  private var quickUnlockAvailable = false
  private var lastSnapshot: [String: Any]?

  init?(vaultWindow: MainFlutterWindow) {
    self.vaultWindow = vaultWindow
    engine = FlutterEngine(name: "KeepluneSettings", project: nil, allowHeadlessExecution: true)
    channel = FlutterMethodChannel(name: "dev.keeplune/settings-window", binaryMessenger: engine.binaryMessenger)
    window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 640),
      styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    super.init()
    window.title = "设置"
    window.isReleasedWhenClosed = false
    window.isRestorable = false
    window.contentMinSize = NSSize(width: 520, height: 440)
    window.backgroundColor = .windowBackgroundColor
    window.delegate = self
    if !window.setFrameUsingName("KeepluneSettingsWindow") { window.center() }
    window.setFrameAutosaveName("KeepluneSettingsWindow")
    if let visible = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
      window.setFrame(fittedWindowFrame(window.frame, in: visible), display: false)
    }
    refreshCapabilities()
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self, let main = self.vaultWindow else {
        result(FlutterError(code: "disconnected", message: nil, details: nil)); return
      }
      switch call.method {
      case "snapshot": result(self.snapshot())
      case "savePreferences":
        guard let args = call.arguments as? [String: Any], let value = NativeAppPreferences(transport: args) else {
          result(FlutterError(code: "invalid_preferences", message: nil, details: nil)); return
        }
        do {
          try main.updatePreferences(value)
          result(main.currentPreferences.transport)
          self.publishSnapshot()
        } catch { result(FlutterError(code: "preferences_io", message: nil, details: nil)) }
      case "vaultAction":
        guard main.canSearch, main.canUseCommands, let action = call.arguments as? String,
              ["manualBackup", "browseBackups"].contains(action) else { result(false); return }
        self.window.orderOut(nil)
        main.makeKeyAndOrderFront(nil)
        main.requestAction(action == "manualBackup" ? "manualBackupRequested" : "backupListRequested")
        result(true)
      default: result(FlutterMethodNotImplemented)
      }
    }
    let controller = FlutterViewController(engine: engine, nibName: nil, bundle: nil)
    controller.backgroundColor = .windowBackgroundColor
    let restoredFrame = window.frame
    window.contentViewController = controller
    window.setFrame(restoredFrame, display: false)
    RegisterGeneratedPlugins(registry: controller)
    guard engine.run(withEntrypoint: "settingsMain") else { return nil }
    vaultWindow.platformPresentationChanged = { [weak self] in self?.publishSnapshot() }
  }

  deinit {
    channel.setMethodCallHandler(nil)
    engine.shutDownEngine()
  }

  private func refreshCapabilities() {
    quickUnlockAvailable = LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
  }

  private func snapshot() -> [String: Any]? {
    guard let main = vaultWindow else { return nil }
    let color = NSColor.controlAccentColor.usingColorSpace(.deviceRGB) ?? .systemBlue
    let accent = (255 << 24) | (Int((color.redComponent * 255).rounded()) << 16)
      | (Int((color.greenComponent * 255).rounded()) << 8) | Int((color.blueComponent * 255).rounded())
    return ["preferences": main.currentPreferences.transport,
      "canUseVaultActions": main.canSearch && main.canUseCommands,
      "quickUnlockAvailable": quickUnlockAvailable, "accent": accent]
  }

  private func publishSnapshot() {
    guard window.isVisible, let next = snapshot() else { return }
    if let previous = lastSnapshot, NSDictionary(dictionary: previous).isEqual(to: next) { return }
    lastSnapshot = next
    channel.invokeMethod("stateChanged", arguments: next)
  }

  func show(_ sender: Any?) {
    refreshCapabilities()
    lastSnapshot = nil
    window.makeKeyAndOrderFront(sender)
    NSApp.activate(ignoringOtherApps: true)
    publishSnapshot()
  }

  func flush(_ completion: @escaping () -> Void) {
    channel.invokeMethod("flush", arguments: nil) { _ in completion() }
  }

  func windowDidBecomeKey(_ notification: Notification) {
    refreshCapabilities()
    publishSnapshot()
  }
}
