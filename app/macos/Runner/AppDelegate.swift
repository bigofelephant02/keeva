import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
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
