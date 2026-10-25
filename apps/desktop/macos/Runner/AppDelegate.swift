import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate, NSMenuItemValidation {
  private var vaultWindow: MainFlutterWindow? { NSApp.windows.compactMap { $0 as? MainFlutterWindow }.first }
  @objc private func showPreferences(_ sender: Any?) { vaultWindow?.requestAction("settingsRequested") }
  @objc private func showHelp(_ sender: Any?) { vaultWindow?.requestAction("helpRequested") }
  @objc private func findVault(_ sender: Any?) { vaultWindow?.requestAction("findRequested") }
  @objc private func newVault(_ sender: Any?) { vaultWindow?.requestAction("newRequested") }
  @objc private func recoverDrafts(_ sender: Any?) { vaultWindow?.requestAction("recoveryRequested") }
  @objc private func openVault(_ sender: Any?) { vaultWindow?.requestAction("openRequested") }
  @objc private func saveAsVault(_ sender: Any?) { vaultWindow?.requestAction("saveAsRequested") }
  @objc private func saveVault(_ sender: Any?) { vaultWindow?.requestAction("saveRequested") }
  @objc private func lockVault(_ sender: Any?) { vaultWindow?.lockVault() }
  @objc private func closeVault(_ sender: Any?) { vaultWindow?.performClose(sender) }
  func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
    if menuItem.action == #selector(lockVault(_:)) { return vaultWindow != nil }
    guard vaultWindow?.canUseCommands == true else { return false }
    if menuItem.action == #selector(findVault(_:)) { return vaultWindow?.canSearch == true }
    if menuItem.action == #selector(saveAsVault(_:)) { return vaultWindow?.canSaveAs == true }
    if menuItem.action == #selector(saveVault(_:)) { return vaultWindow?.hasDirtyEdits == true && vaultWindow?.canSaveAs == true }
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
