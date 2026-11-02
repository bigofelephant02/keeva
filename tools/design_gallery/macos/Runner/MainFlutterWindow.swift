import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: false)
    contentMinSize = NSSize(width: 360, height: 560)
    if !setFrameUsingName("KeepluneDesignWindow") {
      setContentSize(NSSize(width: 1360, height: 860))
      center()
    }
    setFrameAutosaveName("KeepluneDesignWindow")
    backgroundColor = .windowBackgroundColor
    flutterViewController.backgroundColor = .windowBackgroundColor

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}
