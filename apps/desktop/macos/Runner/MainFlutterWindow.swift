import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var core: CoreBridge?
  private var secureInputs: NativeSecureInputFactory?
  var secureInputEditor: NSTextView? { secureInputs?.editor(in: self) }
  override func accessibilityChildren() -> [Any]? {
    // This SDK does not merge AppKit platform-view accessibility into Flutter's
    // semantics tree. Publish only our live secure controls through public AX.
    (super.accessibilityChildren() ?? []) + (secureInputs?.accessibilityFields(in: self) ?? [])
  }
  private var presentationTimer: Timer?
  deinit { presentationTimer?.invalidate() }
  private func updateDocumentPresentation() {
    let url = core?.representedVaultURL
    let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Keeplune"
    let desiredTitle = url.map { $0.lastPathComponent + " — " + appName } ?? appName
    if title != desiredTitle { title = desiredTitle }
    if representedURL != url { representedURL = url }
    let dirty = core?.hasDirtyEdits ?? false
    if isDocumentEdited != dirty { isDocumentEdited = dirty }
  }
  var canUseCommands: Bool { core?.canUseCommands ?? false }
  var canSearch: Bool { core?.canSearch ?? false }
  var canSaveAs: Bool { core?.canSaveAs ?? false }
  var hasDirtyEdits: Bool { core?.hasDirtyEdits ?? false }
  func requestEditingCommand(_ name: String) { core?.requestEditingCommand(name) }
  func requestAction(_ name: String) { core?.requestAction(name) }
  func lockVault() { core?.lockNow() }
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    // Flutter's revealed text editor can consume the menu equivalent before
    // the application menu sees it. Lock must also work inside that editor.
    let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
      .subtracting([.capsLock, .numericPad, .function])
    if event.type == .keyDown, modifiers == .command,
       event.charactersIgnoringModifiers?.lowercased() == "l" {
      lockVault()
      return true
    }
    return super.performKeyEquivalent(with: event)
  }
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
    isRestorable = false
    disableSnapshotRestoration()
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    let messenger = flutterViewController.engine.binaryMessenger
    let inputs = NativeSecureInputFactory(messenger: messenger) { [weak self] in self?.core?.inputPrivacyContext }
    secureInputs = inputs
    flutterViewController.registrar(forPlugin: "KeepluneSecureInput").register(inputs, withId: "dev.keeplune/secure-input")
    core = CoreBridge(messenger: messenger, revokeInputs: { [weak inputs] in inputs?.revokeAll() })
    contentMinSize = NSSize(width: 900, height: 640)
    if !setFrameUsingName("KeepluneMainWindow") { setContentSize(NSSize(width: 1120, height: 760)) }
    if let content = contentView?.frame.size, content.width < 900 || content.height < 640 {
      setContentSize(NSSize(width: max(content.width, 900), height: max(content.height, 640)))
    }
    setFrameAutosaveName("KeepluneMainWindow")
    let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.updateDocumentPresentation() }
    RunLoop.main.add(timer, forMode: .common); presentationTimer = timer
    updateDocumentPresentation()

    super.awakeFromNib()
  }
}
