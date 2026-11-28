import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard let channel = (mainFlutterWindow as? MainFlutterWindow)?.platform else { return .terminateNow }
    // Start Rust shutdown before draining windows. Request completion
    // asynchronously so the method channel can still deliver callbacks.
    let draining = DispatchGroup()
    draining.enter()
    channel.prepareToClose(windowOnly: false) { draining.leave() }
    draining.enter()
    ChildWindows.closeAll { draining.leave() }
    draining.notify(queue: .main) { sender.reply(toApplicationShouldTerminate: true) }
    return .terminateLater
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  /// MainMenu.xib「Preferences…」（⌘,）的动作。
  @objc func openAppSettings(_ sender: Any?) {
    let main = NSApp.windows.compactMap { $0 as? MainFlutterWindow }.first
    main?.platform?.menuSelected("appSettings")
  }
}
