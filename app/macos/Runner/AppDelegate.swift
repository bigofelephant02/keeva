import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  private enum Termination { case running, draining, ready }
  private var termination = Termination.running

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    switch termination {
    case .ready: return .terminateNow
    case .draining: return .terminateCancel
    case .running: break
    }
    guard let channel = (mainFlutterWindow as? MainFlutterWindow)?.platform else { return .terminateNow }
    // Flutter needs the normal event loop to return pending method calls.
    // AppKit's terminateLater waits in a modal loop that can stall those replies.
    termination = .draining
    let draining = DispatchGroup()
    draining.enter()
    channel.prepareToClose(windowOnly: false) { draining.leave() }
    draining.enter()
    ChildWindows.closeAll { draining.leave() }
    draining.notify(queue: .main) {
      self.termination = .ready
      sender.terminate(nil)
    }
    return .terminateCancel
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
