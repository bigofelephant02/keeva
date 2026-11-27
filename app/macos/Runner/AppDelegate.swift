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
  /// TODO(设置第 3 步)：改为上报 menuSelected(appSettings)，由 Flutter 调 openWindow。
  @objc func openAppSettings(_ sender: Any?) {
    ChildWindows.open(main: "settingsMain", id: "appSettings")
  }
}
