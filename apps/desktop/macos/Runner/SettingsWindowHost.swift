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
  private let biometricCapabilities: any NativeBiometricCapabilityCalls
  private let backupDirectoryPicker: BackupDirectoryPicking
  private let backupLocation: any BackupLocationSettingsAccess.Type
  private var backupLocationTicket: UInt64?

  init?(vaultWindow: MainFlutterWindow, backupDirectoryPicker: BackupDirectoryPicking,
        backupLocation: any BackupLocationSettingsAccess.Type,
        biometricCapabilities: any NativeBiometricCapabilityCalls) {
    self.vaultWindow = vaultWindow
    self.backupDirectoryPicker = backupDirectoryPicker
    self.backupLocation = backupLocation
    self.biometricCapabilities = biometricCapabilities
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
        self.backupLocation.refreshLocationAvailability()
        self.respondSnapshot(result)
      case "savePreferences":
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
        let choosing = call.method == "chooseBackupLocation"
        let keys: Set<String> = choosing ? ["presentation", "operation", "prompt"] : ["presentation", "operation"]
        guard let operation = self.settingsOperation(call.arguments, keys: keys) else {
          result(FlutterError(code: "stale", message: nil, details: nil)); return
        }
        let prompt = NativePanelPrompt((call.arguments as? [String: Any])?["prompt"] as? [String: Any])
        self.changeBackupLocation(operation: operation, useDefault: !choosing, prompt: prompt, result: result)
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
    retireSettingsPresentation()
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
    quickUnlockAvailable = NativeBiometricCapability.available(calls: biometricCapabilities)
    backupLocation.refreshLocationAvailability()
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
    result: FlutterResult, failureCode: String,
    write: () throws -> Bool
  ) {
    do {
      guard try write() else { result(nil); return }
      let location = backupLocation.locationSnapshot()
      respondSnapshot(result, backupLocation: location)
    } catch FileAccessFailure.revoked {
      result(FlutterError(code: "stale", message: nil, details: nil))
    } catch FileAccessFailure.conflict {
      result(FlutterError(code: "busy", message: nil, details: nil))
    } catch let issue as NativeCoreFailure where issue.status == KL_COMMIT_UNCERTAIN {
      result(FlutterError(code: "backup_location_unconfirmed", message: nil, details: nil))
    } catch {
      result(FlutterError(code: failureCode, message: nil, details: nil))
    }
  }

  private func retireSettingsPresentation() {
    if updatePreferenceWindow(visible: false) {
      backupLocationTicket = nil
      backupDirectoryPicker.cancel()
    } else {
      cancelBackupLocationPicker()
    }
  }

  private func cancelBackupLocationPicker() {
    guard let ticket = backupLocationTicket else { return }
    backupLocationTicket = nil
    backupLocation.cancelLocationChange(ticket, presentation: quickPresentationID)
    backupDirectoryPicker.cancel()
  }

  private func changeBackupLocation(
    operation: String, useDefault: Bool, prompt: NativePanelPrompt, result: @escaping FlutterResult
  ) {
    let presentation = quickPresentationID
    defer { publishSnapshot() }
    if useDefault {
      writeBackupLocation(result: result,
        failureCode: "backup_default_unavailable") {
        try backupLocation.useDefaultLocation(presentation: presentation, operation: operation)
        return true
      }
      return
    }
    let ticket: UInt64
    do { ticket = try backupLocation.beginLocationChange(presentation: presentation, operation: operation) }
    catch FileAccessFailure.conflict {
      result(FlutterError(code: "busy", message: nil, details: nil))
      return
    } catch FileAccessFailure.revoked {
      result(FlutterError(code: "stale", message: nil, details: nil))
      return
    } catch {
      result(FlutterError(code: "backup_location_unavailable", message: nil, details: nil))
      return
    }
    presentBackupLocationPicker(presentation: presentation, operation: operation, ticket: ticket, prompt: prompt, result: result)
  }

  private func presentBackupLocationPicker(
    presentation: String, operation: String, ticket: UInt64, prompt: NativePanelPrompt, result: @escaping FlutterResult
  ) {
    backupLocationTicket = ticket
    let location = backupLocation.locationSnapshot()
    let initialURL = location.available
      ? URL(fileURLWithPath: location.path, isDirectory: true) : nil
    backupDirectoryPicker.choose(in: window, initialURL: initialURL, prompt: prompt) { [weak self] selection in
      guard let self else {
        result(FlutterError(code: "disconnected", message: nil, details: nil)); return
      }
      guard self.backupLocationTicket == ticket else {
        result(nil); return
      }
      self.backupLocationTicket = nil
      defer { self.publishSnapshot() }
      guard self.vaultWindow?.settingsPresentation != nil else {
        self.backupLocation.cancelLocationChange(ticket, presentation: presentation)
        result(FlutterError(code: "disconnected", message: nil, details: nil)); return
      }
      self.writeBackupLocation(result: result,
          failureCode: "backup_folder_unavailable") {
        try self.backupLocation.finishDirectorySelection(selection, ticket: ticket, presentation: presentation, operation: operation)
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
    let observed = backupLocation ?? self.backupLocation.locationSnapshot()
    var location = observed.transport
    location["canChange"] = self.backupLocation.canChangeLocation
    return ["presentation": quickPresentationID, "preferences": state.preferences.transport,
      "preferenceWrite": preferenceReceipt() as Any? ?? NSNull(),
      "backupLocationWrite": backupLocationReceipt(location: observed) as Any? ?? NSNull(),
      "quickUnlock": state.quickUnlock.transport,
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
    retireSettingsPresentation()
  }

  func windowDidBecomeKey(_ notification: Notification) {
    refreshCapabilities()
    publishSnapshot()
  }
}
