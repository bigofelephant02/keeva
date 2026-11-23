import Cocoa
import FlutterMacOS
import KeepluneNative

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
  private var backupLocationPicker: (panel: NSOpenPanel, ticket: UInt64)?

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
      guard let self, let main = self.vaultWindow, main.settingsPresentation != nil else {
        result(FlutterError(code: "disconnected", message: nil, details: nil)); return
      }
      switch call.method {
      case "snapshot":
        NativeBackupDirectory.refreshLocationAvailability()
        self.respondSnapshot(result)
      case "savePreferences":
        guard self.backupLocationPicker == nil else {
          result(FlutterError(code: "busy", message: "请先完成文件夹选择", details: nil)); return
        }
        guard let args = call.arguments as? [String: Any],
              let operation = self.settingsOperation(args, keys: ["preferences", "presentation", "operation"]),
              let raw = args["preferences"] as? [String: Any],
              let value = NativeAppPreferences(transport: raw) else {
          result(FlutterError(code: "invalid_preferences", message: nil, details: nil)); return
        }
        let origin = self.quickPresentationID
        main.requestPreferencesSave(value, presentation: origin, operation: operation) { [weak self] reply in
          guard let self, self.quickPresentationID == origin else {
            result(FlutterError(code: "stale", message: nil, details: nil)); return
          }
          guard let saved = reply as? [String: Any] else {
            result(FlutterError(code: "preferences_io", message: nil, details: nil)); return
          }
          var response: [String: Any] = ["preferences": saved, "presentation": origin]
          response["operation"] = self.preferenceReceipt()?["operation"]
          result(response)
          self.publishSnapshot()
        }
      case "quickUnlockAction":
        guard self.window.isVisible,
              let payload = call.arguments as? [String: Any],
              Set(payload.keys) == Set(["action", "presentation"]),
              let action = payload["action"] as? String, ["enable", "disable"].contains(action),
              payload["presentation"] as? String == self.quickPresentationID else { result(false); return }
        main.requestQuickUnlockEvent(.change,
          arguments: ["action": action, "presentation": self.quickPresentationID], result: result)
      case "chooseBackupLocation", "useDefaultBackupLocation":
        guard let operation = self.settingsOperation(call.arguments) else {
          result(FlutterError(code: "stale", message: nil, details: nil)); return
        }
        self.changeBackupLocation(operation: operation,
          useDefault: call.method == "useDefaultBackupLocation", result: result)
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
    _ = updatePreferenceWindow(visible: false)
    cancelBackupLocationPicker()
    channel.setMethodCallHandler(nil)
    engine.shutDownEngine()
  }

  private func updatePreferenceWindow(visible: Bool) -> Bool {
    Array(quickPresentationID.utf8).withUnsafeBufferPointer { id in
      kl_preferences_window_visibility(id.baseAddress, id.count, visible ? 1 : 0) == KL_OK
    }
  }

  private func preferenceReceipt() -> [String: String]? {
    var reply = [UInt8](repeating: 0, count: 128)
    var length = 0
    let status = Array(quickPresentationID.utf8).withUnsafeBufferPointer { id in
      reply.withUnsafeMutableBufferPointer { output in
        kl_preferences_window_receipt(id.baseAddress, id.count, output.baseAddress, output.count, &length)
      }
    }
    guard status == KL_OK, length > 0, length <= reply.count,
          let operation = String(bytes: reply.prefix(length), encoding: .utf8) else { return nil }
    return ["presentation": quickPresentationID, "operation": operation]
  }

  private func refreshCapabilities() {
    quickUnlockAvailable = NativeBiometricCapability.available()
    NativeBackupDirectory.refreshLocationAvailability()
  }

  private func settingsOperation(
    _ payload: Any?, keys: Set<String> = ["presentation", "operation"]
  ) -> String? {
    guard window.isVisible, let args = payload as? [String: Any],
          Set(args.keys) == keys,
          args["presentation"] as? String == quickPresentationID,
          let operation = args["operation"] as? String,
          !operation.isEmpty, operation.utf8.count <= 128 else { return nil }
    return operation
  }

  private func writeBackupLocation(
    result: FlutterResult, failureMessage: String,
    write: () throws -> Void
  ) {
    do {
      try write()
      let location = NativeBackupDirectory.locationSnapshot()
      respondSnapshot(result, backupLocation: location)
    } catch let issue as NativeCoreFailure where issue.status == KL_COMMIT_UNCERTAIN {
      result(FlutterError(code: "backup_location_unconfirmed", message: "正在核对备份位置，请稍候重试。", details: nil))
    } catch {
      result(FlutterError(code: "backup_location_unavailable", message: failureMessage, details: nil))
    }
  }

  private func cancelBackupLocationPicker() {
    guard let picker = backupLocationPicker else { return }
    // AppKit may deliver the sheet completion after the window closes.
    backupLocationPicker = nil
    NativeBackupDirectory.cancelLocationChange(picker.ticket)
    picker.panel.cancel(nil)
  }

  private func changeBackupLocation(
    operation: String, useDefault: Bool, result: @escaping FlutterResult
  ) {
    guard backupLocationPicker == nil else {
      result(FlutterError(code: "busy", message: "请等待当前操作完成", details: nil)); return
    }
    let presentation = quickPresentationID
    defer { publishSnapshot() }
    let ticket: UInt64
    do { ticket = try NativeBackupDirectory.beginLocationChange(presentation: presentation, operation: operation) }
    catch FileAccessFailure.conflict {
      result(FlutterError(code: "busy", message: "请等待当前操作完成", details: nil))
      return
    } catch {
      result(FlutterError(code: "backup_location_unavailable", message: "暂时无法修改备份位置。", details: nil))
      return
    }
    if useDefault {
      defer { NativeBackupDirectory.cancelLocationChange(ticket) }
      writeBackupLocation(result: result,
        failureMessage: "无法使用默认备份位置，请重试。") {
        try NativeBackupDirectory.useDefaultLocation(ticket: ticket, presentation: presentation, operation: operation)
      }
      return
    }
    presentBackupLocationPicker(operation: operation, ticket: ticket, result: result)
  }

  private func presentBackupLocationPicker(
    operation: String, ticket: UInt64, result: @escaping FlutterResult
  ) {
    let presentation = quickPresentationID
    let panel = NSOpenPanel()
    backupLocationPicker = (panel, ticket)
    panel.title = "选择自动备份位置"
    panel.message = "自动备份将保存在所选文件夹。现有备份会保留在原位置。"
    panel.prompt = "使用此文件夹"
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.allowsMultipleSelection = false
    panel.canCreateDirectories = true
    let location = NativeBackupDirectory.locationSnapshot()
    if location.available { panel.directoryURL = URL(fileURLWithPath: location.path, isDirectory: true) }
    panel.beginSheetModal(for: window) { [weak self] response in
      guard let self else {
        result(FlutterError(code: "disconnected", message: nil, details: nil)); return
      }
      guard self.backupLocationPicker?.panel === panel else {
        result(nil); return
      }
      self.backupLocationPicker = nil
      defer {
        NativeBackupDirectory.cancelLocationChange(ticket)
        self.publishSnapshot()
      }
      guard self.window.isVisible, self.quickPresentationID == presentation else {
        result(FlutterError(code: "stale", message: nil, details: nil)); return
      }
      guard response == .OK else {
        NativeBackupDirectory.cancelLocationChange(ticket)
        result(nil)
        return
      }
      guard let url = panel.url else {
        result(FlutterError(code: "backup_location_unavailable", message: "无法取得所选文件夹。", details: nil)); return
      }
      guard self.vaultWindow?.settingsPresentation != nil else {
        result(FlutterError(code: "disconnected", message: nil, details: nil)); return
      }
      self.writeBackupLocation(result: result,
          failureMessage: "无法使用此备份位置，请重新选择文件夹。") {
        try NativeBackupDirectory.chooseLocation(url, ticket: ticket, presentation: presentation, operation: operation)
      }
    }
  }

  private func backupLocationReceipt(location: NativeBackupLocationSnapshot) -> [String: Any]? {
    var reply = [UInt8](repeating: 0, count: 128)
    var length = 0
    let status = Array(quickPresentationID.utf8).withUnsafeBufferPointer { id in
      reply.withUnsafeMutableBufferPointer { output in
        kl_backup_settings_receipt(id.baseAddress, id.count, location.generation, output.baseAddress, output.count, &length)
      }
    }
    guard status == KL_OK, length > 0, length <= reply.count,
          let operation = String(bytes: reply.prefix(length), encoding: .utf8)
    else { return nil }
    return ["presentation": quickPresentationID, "operation": operation,
            "path": location.path, "isDefault": location.isDefault]
  }

  private func snapshot(backupLocation: NativeBackupLocationSnapshot? = nil) -> [String: Any]? {
    guard let main = vaultWindow, let state = main.settingsPresentation else { return nil }
    let observed = backupLocation ?? NativeBackupDirectory.locationSnapshot()
    var location = observed.transport
    location["canChange"] = NativeBackupDirectory.canChangeLocation && backupLocationPicker == nil
    return ["presentation": quickPresentationID, "preferences": state.preferences.transport,
      "preferenceWrite": preferenceReceipt() as Any? ?? NSNull(),
      "backupLocationWrite": backupLocationReceipt(location: observed) as Any? ?? NSNull(),
      "quickUnlock": state.quickUnlock,
      "quickUnlockAvailable": quickUnlockAvailable, "backupLocation": location]
  }

  private func respondSnapshot(_ result: FlutterResult, backupLocation: NativeBackupLocationSnapshot? = nil) {
    guard let value = snapshot(backupLocation: backupLocation) else {
      result(FlutterError(code: "disconnected", message: nil, details: nil)); return
    }
    result(value)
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
    }
    guard updatePreferenceWindow(visible: true) else { return }
    refreshCapabilities()
    vaultWindow?.requestQuickUnlockEvent(.refresh)
    lastSnapshot = nil
    window.makeKeyAndOrderFront(sender)
    NSApp.activate(ignoringOtherApps: true)
    publishSnapshot()
  }

  func flush(_ completion: @escaping (Bool) -> Void) {
    // A pending Flutter location request is completed by the sheet callback.
    // End that sheet before asking Flutter to await it during application quit.
    cancelBackupLocationPicker()
    channel.invokeMethod("flush", arguments: nil) { result in
      completion(result as? Bool == true)
    }
  }

  func windowWillClose(_ notification: Notification) {
    _ = updatePreferenceWindow(visible: false)
    cancelBackupLocationPicker()
    vaultWindow?.requestQuickUnlockEvent(.cancel, arguments: ["presentation": quickPresentationID])
  }

  func windowDidBecomeKey(_ notification: Notification) {
    refreshCapabilities()
    publishSnapshot()
  }
}
