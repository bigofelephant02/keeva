import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var core: CoreBridge?
  var canUseCommands: Bool { core?.canUseCommands ?? false }
  var canSearch: Bool { core?.canSearch ?? false }
  var canSaveAs: Bool { core?.canSaveAs ?? false }
  var hasDirtyEdits: Bool { core?.hasDirtyEdits ?? false }
  func requestAction(_ name: String) { core?.requestAction(name) }
  func lockVault() { core?.lockNow() }
  private var closingApproved = false
  func requestTermination(_ completion: @escaping (Bool) -> Void) {
    guard !closingApproved, let core else { completion(true); return }
    core.requestClose(completion)
  }
  override func close() {
    if closingApproved { super.close(); return }
    requestTermination { [weak self] allowed in
      guard let self, allowed else { return }
      self.closingApproved = true
      self.close()
    }
  }
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    core = CoreBridge(messenger: flutterViewController.engine.binaryMessenger)
    minSize = NSSize(width: 900, height: 640)
    setContentSize(NSSize(width: 1120, height: 760))

    super.awakeFromNib()
  }
}
