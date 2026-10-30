import Cocoa
import FlutterMacOS
import LocalAuthentication
import SwiftUI

private final class SettingsModel: ObservableObject {
  @Published var value: NativeAppPreferences
  @Published var error: String?
  weak var vaultWindow: MainFlutterWindow?
  weak var settingsWindow: NSWindow?
  init(window: MainFlutterWindow) {
    vaultWindow = window
    value = window.currentPreferences
  }
  func browseBackups(_ action: String = "backupListRequested") {
    guard let vaultWindow, vaultWindow.canSearch, vaultWindow.canUseCommands else { return }
    settingsWindow?.orderOut(nil)
    vaultWindow.makeKeyAndOrderFront(nil)
    vaultWindow.requestAction(action)
  }
  func change(_ update: (inout NativeAppPreferences) -> Void) {
    var next = value
    update(&next)
    do {
      guard let vaultWindow else {
        self.error = "设置窗口已失去连接，请重新打开"
        return
      }
      try vaultWindow.updatePreferences(next)
      value = next
      error = nil
    } catch { self.error = "无法保存设置，请重试" }
  }
}

private struct SettingsView: View {
  private var quickUnlockStatus: String {
    let context = LAContext()
    var error: NSError?
    if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) {
      return "此 Mac 支持生物识别；V1 仍要求主密码，生物识别解锁尚未启用。"
    }
    return "此 Mac 未提供可用的生物识别，快速解锁不可用。"
  }
  @ObservedObject var model: SettingsModel
  var body: some View {
    ScrollView {
    Form {
      Section("通用") {
        Toggle("启动时打开最近的密码库", isOn: Binding(
          get: { model.value.restoreRecentVault },
          set: { enabled in model.change { $0.restoreRecentVault = enabled } }
        ))
        Toggle("恢复上次浏览位置", isOn: Binding(
          get: { model.value.restoreNavigation },
          set: { enabled in model.change { $0.restoreNavigation = enabled } }
        ))
        Text("解锁后恢复分组或栏目，不恢复搜索和条目详情。")
          .font(.footnote).foregroundStyle(.secondary)
        Text("仍需解锁，不保存主密码。")
          .font(.footnote).foregroundStyle(.secondary)
      }
      Section("外观") {
        Picker("界面外观", selection: Binding(
          get: { model.value.appearance.rawValue },
          set: { raw in model.change { $0.appearance = NativeAppPreferences.Appearance(rawValue: raw) ?? .system } }
        )) {
          Text("跟随系统").tag("system")
          Text("浅色").tag("light")
          Text("深色").tag("dark")
        }
        Picker("列表密度", selection: Binding(
          get: { model.value.listDensity.rawValue },
          set: { raw in model.change { $0.listDensity = NativeAppPreferences.ListDensity(rawValue: raw) ?? .standard } }
        )) {
          Text("标准").tag("standard")
          Text("紧凑").tag("compact")
        }
      }
      Section("备份") {
        Toggle("自动备份", isOn: Binding(
          get: { model.value.backupEnabled },
          set: { enabled in model.change { $0.backupEnabled = enabled } }
        ))
        if model.value.backupEnabled {
          Picker("最多保留", selection: Binding(
            get: { model.value.backupLimit },
            set: { count in model.change { $0.backupLimit = count } }
          )) {
            ForEach(NativeAppPreferences.backupChoices, id: \.self) { value in
              Text("\(value) 份").tag(value)
            }
          }
        }
        Text("每日首次保存及高风险操作前创建独立加密备份。")
          .font(.footnote).foregroundStyle(.secondary)
        Button("手动备份…") { model.browseBackups("manualBackupRequested") }
          .disabled(model.vaultWindow?.canSearch != true || model.vaultWindow?.canUseCommands != true)
        Button("浏览备份…") {
          model.browseBackups()
        }
        .disabled(model.vaultWindow?.canSearch != true || model.vaultWindow?.canUseCommands != true)
      }
      Section("快速解锁") {
        Text(quickUnlockStatus)
          .font(.footnote)
          .foregroundStyle(.secondary)
      }
      Section("安全") {
        Picker("空闲后锁定", selection: Binding(
          get: { model.value.idleMinutes },
          set: { minutes in model.change { $0.idleMinutes = minutes } }
        )) {
          ForEach(NativeAppPreferences.idleChoices, id: \.self) { value in
            Text("\(value) 分钟").tag(value)
          }
        }
        Picker("复制内容保留时间", selection: Binding(
          get: { model.value.clipboardSeconds },
          set: { seconds in model.change { $0.clipboardSeconds = seconds } }
        )) {
          ForEach(NativeAppPreferences.clipboardChoices, id: \.self) { value in
            Text("\(value) 秒").tag(value)
          }
        }
        Text("锁屏或睡眠时立即锁定密码库。")
          .font(.footnote).foregroundStyle(.secondary)
        Text("只清理由 Keeplune 复制且未被替换的内容。")
          .font(.footnote).foregroundStyle(.secondary)
      }
      if let error = model.error {
        Text(error).foregroundStyle(.red).accessibilityLabel(error)
      }
    }
    .padding(16)
    }
    .frame(minWidth: 520, minHeight: 520, alignment: .topLeading)
  }
}

@main
class AppDelegate: FlutterAppDelegate, NSMenuItemValidation {
  private var vaultWindow: MainFlutterWindow? { NSApp.windows.compactMap { $0 as? MainFlutterWindow }.first }
  private var settingsWindow: NSWindow?
  @objc func showPreferences(_ sender: Any?) {
    if let settingsWindow {
      settingsWindow.makeKeyAndOrderFront(sender)
      NSApp.activate(ignoringOtherApps: true)
      return
    }
    guard let vaultWindow else { return }
    let model = SettingsModel(window: vaultWindow)
    let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
    model.settingsWindow = window
    window.title = "设置"
    window.styleMask = [.titled, .closable, .miniaturizable]
    window.setContentSize(NSSize(width: 560, height: 560))
    window.minSize = NSSize(width: 480, height: 420)
    window.center()
    window.isReleasedWhenClosed = false
    settingsWindow = window
    window.makeKeyAndOrderFront(sender)
    NSApp.activate(ignoringOtherApps: true)
  }
  @objc private func showHelp(_ sender: Any?) { vaultWindow?.requestAction("helpRequested") }
  @objc private func findVault(_ sender: Any?) {
    if vaultWindow?.focusNativeSearch() != true { vaultWindow?.requestAction("findRequested") }
  }
  @objc private func newVault(_ sender: Any?) { vaultWindow?.requestAction("newRequested") }
  @objc private func newEntry(_ sender: Any?) { vaultWindow?.requestAction("newEntryRequested") }
  @objc private func recoverDrafts(_ sender: Any?) { vaultWindow?.requestAction("recoveryRequested") }
  @objc private func openRecentVault(_ sender: Any?) { vaultWindow?.requestAction("openRecentRequested") }
  @objc private func openVault(_ sender: Any?) { vaultWindow?.requestAction("openRequested") }
  @objc private func browseVaultBackups(_ sender: Any?) { vaultWindow?.requestAction("backupListRequested") }
  @objc private func showVaultSettings(_ sender: Any?) { vaultWindow?.requestAction("vaultSettingsRequested") }
  @objc private func manualBackup(_ sender: Any?) { vaultWindow?.requestAction("manualBackupRequested") }
  @objc private func saveAsVault(_ sender: Any?) { vaultWindow?.requestAction("saveAsRequested") }
  @objc private func saveVault(_ sender: Any?) { vaultWindow?.requestAction("saveRequested") }
  @objc private func lockVault(_ sender: Any?) { vaultWindow?.lockVault() }
  @objc private func closeVault(_ sender: Any?) { editingWindow?.performClose(sender) }
  private func editingSelector(_ action: Selector?) -> Selector? {
    if action == #selector(copySelection(_:)) { return NSSelectorFromString("copy:") }
    if action == #selector(cutSelection(_:)) { return NSSelectorFromString("cut:") }
    if action == #selector(selectAllText(_:)) { return NSSelectorFromString("selectAll:") }
    return nil
  }
  private var editingWindow: NSWindow? { NSApp.modalWindow ?? NSApp.keyWindow ?? NSApp.mainWindow ?? vaultWindow }
  private func routeEditing(_ name: String, native: Selector, sender: Any?) {
    if let window = editingWindow as? MainFlutterWindow {
      if let editor = window.secureInputEditor {
        if name == "selectAll" { NSApp.sendAction(native, to: editor, from: sender) }
        return
      }
      if let editor = window.searchInputEditor { NSApp.sendAction(native, to: editor, from: sender); return }
      window.requestEditingCommand(name)
    } else { NSApp.sendAction(native, to: nil, from: sender) }
  }
  @objc private func copySelection(_ sender: Any?) { routeEditing("copy", native: NSSelectorFromString("copy:"), sender: sender) }
  @objc private func cutSelection(_ sender: Any?) { routeEditing("cut", native: NSSelectorFromString("cut:"), sender: sender) }
  @objc private func selectAllText(_ sender: Any?) { routeEditing("selectAll", native: NSSelectorFromString("selectAll:"), sender: sender) }
  func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
    if menuItem.action == #selector(closeVault(_:)) {
      return editingWindow?.styleMask.contains(.closable) == true
    }
    if menuItem.action == #selector(showPreferences(_:)) { return vaultWindow != nil }
    if let selector = editingSelector(menuItem.action) {
      if let window = editingWindow as? MainFlutterWindow {
        if window.secureInputEditor != nil { return selector == NSSelectorFromString("selectAll:") }
        if let editor = window.searchInputEditor {
          return selector == NSSelectorFromString("selectAll:") || editor.selectedRange().length > 0
        }
        if selector == NSSelectorFromString("selectAll:"), window.canSearch { return true }
        guard let editor = window.firstResponder as? NSTextView else { return false }
        return selector == NSSelectorFromString("selectAll:") || editor.selectedRange().length > 0
      }
      guard let target = NSApp.target(forAction: selector) else { return false }
      let original = NSMenuItem(title: menuItem.title, action: selector, keyEquivalent: menuItem.keyEquivalent)
      return (target as? NSMenuItemValidation)?.validateMenuItem(original) ?? true
    }
    if menuItem.action == #selector(lockVault(_:)) { return vaultWindow != nil }
    if menuItem.action == #selector(saveVault(_:)) {
      return vaultWindow?.canSaveWorkspace == true ||
        (vaultWindow?.canUseCommands == true && vaultWindow?.hasDirtyEdits == true && vaultWindow?.canSaveAs == true)
    }
    guard vaultWindow?.canUseCommands == true else { return false }
    if menuItem.action == #selector(findVault(_:)) { return vaultWindow?.canSearch == true }
    if menuItem.action == #selector(showVaultSettings(_:)) { return vaultWindow?.canSearch == true }
    if menuItem.action == #selector(newEntry(_:)) { return vaultWindow?.canCreateEntry == true }
    if menuItem.action == #selector(manualBackup(_:)) || menuItem.action == #selector(browseVaultBackups(_:)) {
      return vaultWindow?.canSearch == true && vaultWindow?.canUseCommands == true
    }
    if menuItem.action == #selector(saveAsVault(_:)) { return vaultWindow?.canSaveAs == true }
    return vaultWindow != nil
  }

  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard let window = sender.windows.compactMap({ $0 as? MainFlutterWindow }).first else { return .terminateNow }
    window.requestTermination { allowed in DispatchQueue.main.async { sender.reply(toApplicationShouldTerminate: allowed) } }
    return .terminateLater
  }
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
