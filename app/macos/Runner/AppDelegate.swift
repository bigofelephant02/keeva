import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate, NSMenuDelegate {
  @IBOutlet private weak var editMenu: NSMenu?
  @IBOutlet private weak var undoMenuItem: NSMenuItem?
  @IBOutlet private weak var redoMenuItem: NSMenuItem?

  private enum Termination { case running, draining, ready }
  private var termination = Termination.running
  private var closeRequests = AppCloseRequests()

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
    requestClose(channel, scope: "process") {
      self.drainAndTerminate(sender, channel)
    }
    return .terminateCancel
  }

  func requestWindowClose(_ window: MainFlutterWindow) {
    guard let channel = window.platform else { return }
    requestClose(channel, scope: "window") {
      window.close()
    }
  }

  func requestApplicationTermination(_ sender: NSApplication) {
    guard case .running = termination, closeRequests.requestTermination() else { return }
    sender.terminate(nil)
  }

  private func requestClose(_ channel: PlatformChannel, scope: String, allow: @escaping () -> Void) {
    guard case .running = termination, let request = closeRequests.begin() else { return }
    // Keep AppKit's normal event loop available while the host decides.
    DispatchQueue.main.async {
      channel.requestClose(id: request.uuidString, scope: scope) { approved in
        guard let terminate = self.closeRequests.finish(request) else { return }
        if approved { allow() }
        if approved && terminate { self.requestApplicationTermination(NSApp) }
      }
    }
  }

  private func drainAndTerminate(_ sender: NSApplication, _ channel: PlatformChannel) {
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
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  private var editPlatform: PlatformChannel? {
    guard let window = NSApp.keyWindow as? MainFlutterWindow, window.attachedSheet == nil else {
      return nil
    }
    return window.platform
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    if let platform = editPlatform {
      undoMenuItem?.target = platform
      undoMenuItem?.action = #selector(PlatformChannel.forwardUndo(_:))
      redoMenuItem?.target = platform
      redoMenuItem?.action = #selector(PlatformChannel.forwardRedo(_:))
    } else {
      undoMenuItem?.target = nil
      undoMenuItem?.action = NSSelectorFromString("undo:")
      redoMenuItem?.target = nil
      redoMenuItem?.action = NSSelectorFromString("redo:")
    }
  }

  func menuWillOpen(_ menu: NSMenu) {
    editPlatform?.menuSelected("editMenuOpened")
  }

  func refreshEditMenu() {
    editMenu?.update()
  }

  /// MainMenu.xib「Preferences…」（⌘,）的动作。
  @objc func openAppSettings(_ sender: Any?) {
    let main = NSApp.windows.compactMap { $0 as? MainFlutterWindow }.first
    main?.platform?.menuSelected("appSettings")
  }

  @objc func openLibrarySettings(_ sender: Any?) {
    let main = NSApp.windows.compactMap { $0 as? MainFlutterWindow }.first
    main?.platform?.menuSelected("librarySettings")
  }
}
