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
  private var quickPresentationID = UUID().uuidString
  private var lastSnapshot: [String: Any]?
  private var preferenceWrite: [String: String]?
  private var backupLocationWrite: [String: Any]?
  private var changingBackupLocation = false
  private var backupLocationPanel: NSOpenPanel?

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
      case "snapshot":
        NativeBackupDirectory.refreshLocationAvailability()
        result(self.snapshot())
      case "savePreferences":
        guard !self.changingBackupLocation else {
          result(FlutterError(code: "busy", message: "请先完成文件夹选择", details: nil)); return
        }
        guard let args = call.arguments as? [String: Any],
              Set(args.keys) == Set(["preferences", "presentation", "operation"]),
              self.window.isVisible,
              args["presentation"] as? String == self.quickPresentationID,
              let operation = args["operation"] as? String,
              !operation.isEmpty, operation.utf8.count <= 128,
              let raw = args["preferences"] as? [String: Any],
              let value = NativeAppPreferences(transport: raw) else {
          result(FlutterError(code: "invalid_preferences", message: nil, details: nil)); return
        }
        do {
          try main.updatePreferences(value)
          let receipt = ["presentation": self.quickPresentationID, "operation": operation]
          self.preferenceWrite = receipt
          result(["preferences": main.currentPreferences.transport,
                  "presentation": self.quickPresentationID, "operation": operation])
          self.publishSnapshot()
        } catch { result(FlutterError(code: "preferences_io", message: nil, details: nil)) }
      case "vaultAction":
        guard !self.changingBackupLocation, let action = call.arguments as? String,
              ["manualBackup", "browseBackups"].contains(action) else { result(false); return }
        let command = action == "manualBackup" ? "manualBackupRequested" : "backupListRequested"
        guard main.commandIsEnabled(command) else { result(false); return }
        self.window.orderOut(nil)
        main.makeKeyAndOrderFront(nil)
        main.requestAction(command)
        result(true)
      case "quickUnlockAction":
        guard self.window.isVisible,
              let payload = call.arguments as? [String: Any],
              Set(payload.keys) == Set(["action", "presentation"]),
              let action = payload["action"] as? String, ["enable", "disable"].contains(action),
              payload["presentation"] as? String == self.quickPresentationID else { result(false); return }
        result(main.requestQuickUnlockEvent("quickUnlockRequested", arguments: ["action": action, "presentation": self.quickPresentationID]))
      case "chooseBackupLocation":
        guard let operation = self.backupOperation(call.arguments) else {
          result(FlutterError(code: "stale", message: nil, details: nil)); return
        }
        self.chooseBackupLocation(main, operation: operation, result: result)
      case "useDefaultBackupLocation":
        guard let operation = self.backupOperation(call.arguments),
              !self.changingBackupLocation, main.canUseCommands else {
          result(FlutterError(code: "busy", message: "请等待当前操作完成", details: nil)); return
        }
        do {
          try NativeBackupDirectory.useDefaultLocation()
          self.recordBackupLocationWrite(operation)
          result(self.snapshot())
          self.publishSnapshot()
        } catch {
          result(FlutterError(code: "backup_location_unavailable", message: "无法使用默认备份位置，请重试。", details: nil))
        }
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
    backupLocationPanel?.cancel(nil)
    channel.setMethodCallHandler(nil)
    engine.shutDownEngine()
  }

  private func refreshCapabilities() {
    quickUnlockAvailable = NativeBiometricCapability.available()
    NativeBackupDirectory.refreshLocationAvailability()
  }

  private func backupOperation(_ payload: Any?) -> String? {
    guard window.isVisible, let args = payload as? [String: Any],
          Set(args.keys) == Set(["presentation", "operation"]),
          args["presentation"] as? String == quickPresentationID,
          let operation = args["operation"] as? String,
          !operation.isEmpty, operation.utf8.count <= 128 else { return nil }
    return operation
  }

  private func recordBackupLocationWrite(_ operation: String) {
    let location = NativeBackupDirectory.locationSnapshot()
    backupLocationWrite = ["presentation": quickPresentationID, "operation": operation,
                           "path": location.path, "isDefault": location.isDefault]
  }

  private func chooseBackupLocation(_ main: MainFlutterWindow, operation: String, result: @escaping FlutterResult) {
    guard !changingBackupLocation, main.canUseCommands else {
      result(FlutterError(code: "busy", message: "请等待当前操作完成", details: nil)); return
    }
    changingBackupLocation = true
    let presentation = quickPresentationID
    let panel = NSOpenPanel()
    backupLocationPanel = panel
    panel.title = "选择自动备份位置"
    panel.message = "自动备份将保存在所选文件夹。现有备份会保留在原位置。"
    panel.prompt = "使用此文件夹"
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.allowsMultipleSelection = false
    panel.canCreateDirectories = true
    let location = NativeBackupDirectory.locationSnapshot()
    if location.available { panel.directoryURL = URL(fileURLWithPath: location.path, isDirectory: true) }
    publishSnapshot()
    panel.beginSheetModal(for: window) { [weak self, weak main] response in
      guard let self else { result(nil); return }
      self.backupLocationPanel = nil
      self.changingBackupLocation = false
      guard response == .OK, let url = panel.url else {
        result(nil); self.publishSnapshot(); return
      }
      guard self.window.isVisible, self.quickPresentationID == presentation,
            let main, main.canUseCommands else {
        result(FlutterError(code: "busy", message: "请等待当前操作完成后重新选择", details: nil))
        self.publishSnapshot(); return
      }
      do {
        try NativeBackupDirectory.chooseLocation(url)
        self.recordBackupLocationWrite(operation)
        result(self.snapshot())
      } catch {
        result(FlutterError(code: "backup_location_unavailable", message: "无法使用此备份位置，请重新选择文件夹。", details: nil))
      }
      self.publishSnapshot()
    }
  }

  private func snapshot() -> [String: Any]? {
    guard let main = vaultWindow else { return nil }
    let color = NSColor.controlAccentColor.usingColorSpace(.deviceRGB) ?? .systemBlue
    let accent = (255 << 24) | (Int((color.redComponent * 255).rounded()) << 16)
      | (Int((color.greenComponent * 255).rounded()) << 8) | Int((color.blueComponent * 255).rounded())
    var location = NativeBackupDirectory.locationSnapshot().transport
    location["canChange"] = main.canUseCommands && !changingBackupLocation
    return ["presentation": quickPresentationID, "preferences": main.currentPreferences.transport,
      "preferenceWrite": preferenceWrite as Any? ?? NSNull(),
      "backupLocationWrite": backupLocationWrite as Any? ?? NSNull(),
      "canUseVaultActions": (main.commandIsEnabled("manualBackupRequested") || main.commandIsEnabled("backupListRequested")) && !changingBackupLocation,
      "canManualBackup": main.commandIsEnabled("manualBackupRequested") && !changingBackupLocation,
      "canBrowseBackups": main.commandIsEnabled("backupListRequested") && !changingBackupLocation,
      "quickUnlock": main.quickUnlockSnapshot,
      "quickUnlockAvailable": quickUnlockAvailable, "accent": accent, "backupLocation": location]
  }

  private func publishSnapshot() {
    guard window.isVisible, let next = snapshot() else { return }
    if let previous = lastSnapshot, NSDictionary(dictionary: previous).isEqual(to: next) { return }
    lastSnapshot = next
    channel.invokeMethod("stateChanged", arguments: next)
  }

  func show(_ sender: Any?) {
    if !window.isVisible && !window.isMiniaturized {
      quickPresentationID = UUID().uuidString
      preferenceWrite = nil
      backupLocationWrite = nil
    }
    refreshCapabilities()
    vaultWindow?.requestQuickUnlockEvent("quickUnlockRefreshRequested")
    lastSnapshot = nil
    window.makeKeyAndOrderFront(sender)
    NSApp.activate(ignoringOtherApps: true)
    publishSnapshot()
  }

  func flush(_ completion: @escaping () -> Void) {
    // A pending Flutter location request is completed by the sheet callback.
    // End that sheet before asking Flutter to await it during application quit.
    backupLocationPanel?.cancel(nil)
    channel.invokeMethod("flush", arguments: nil) { _ in completion() }
  }

  func windowWillClose(_ notification: Notification) {
    backupLocationPanel?.cancel(nil)
    vaultWindow?.requestQuickUnlockEvent("quickUnlockCancelRequested", arguments: ["presentation": quickPresentationID])
  }

  func windowDidBecomeKey(_ notification: Notification) {
    refreshCapabilities()
    publishSnapshot()
  }
}
