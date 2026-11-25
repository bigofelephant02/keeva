import Cocoa
import FlutterMacOS

protocol NativeWorkspaceStorageAccess {
  func metadataDirectory() throws -> URL
  func openRecoveryWorkspace() throws -> NativeRecoveryWorkspace
  func legacyPreferences() throws -> NativeAppPreferences
  func legacyPaneWidths() throws -> [String: Any]?
  func legacyNavigation(source: Data) throws -> [String: Any]?
  func clearLegacyNavigation()
  func legacyEntryMetadata(source: Data, isCurrent: () -> Bool) throws -> [String: Any]
}

struct MacosWorkspaceStorage: NativeWorkspaceStorageAccess {
  let fileBookmarks: any NativeFileBookmarkAccess
  let directoryGrants: any NativeDirectoryWriteGrantAccess
  private let preferences = NativePreferencesStore()
  private let navigation = NativeNavigationStore()
  private let entryMetadata = NativeEntryMetadataStore()

  func metadataDirectory() throws -> URL {
    try openRecoveryWorkspace().metadataDirectory
  }

  func openRecoveryWorkspace() throws -> NativeRecoveryWorkspace {
    try NativeRecoveryWorkspace.openForCurrentApplication(fileBookmarks: fileBookmarks, directoryGrants: directoryGrants)
  }

  func legacyPreferences() throws -> NativeAppPreferences {
    try preferences.load()
  }

  func legacyPaneWidths() throws -> [String: Any]? {
    let key = "KeepluneWindowPaneWidths"
    guard let stored = UserDefaults.standard.object(forKey: key) else { return nil }
    guard let widths = stored as? [String: Any] else { throw PreferencesFailure.invalid }
    return widths
  }

  func legacyNavigation(source: Data) throws -> [String: Any]? {
    try navigation.load(source: source)
  }

  func clearLegacyNavigation() {
    navigation.clearLegacy()
  }

  func legacyEntryMetadata(source: Data, isCurrent: () -> Bool) throws -> [String: Any] {
    try entryMetadata.read(source: source, isCurrent: isCurrent)
  }
}

class MainFlutterWindow: NSWindow {
  let biometricCapabilities: any NativeBiometricCapabilityCalls = NativeSystemBiometricCapabilityCalls()
  private var core: CoreBridge?
  private var secureInputs: NativeSecureInputFactory?
  var secureInputEditor: NSTextView? { secureInputs?.editor(in: self) }
  private var presentationTimer: Timer?
  var platformPresentationChanged: (() -> Void)?
  deinit { presentationTimer?.invalidate() }
  private let standardContentSize = NSSize(width: 1120, height: 760)
  private let standardMinimumSize = NSSize(width: 700, height: 600)
  private func initializeMainWindowFrame() {
    // Authentication and vault contents share the same window geometry. Only
    // startup restoration and explicit user/OS window actions change its frame.
    contentMinSize = standardMinimumSize
    let restored = setFrameUsingName("KeepluneMainWindow")
    if !restored || contentLayoutRect.width < standardMinimumSize.width ||
        contentLayoutRect.height < standardMinimumSize.height {
      setContentSize(standardContentSize)
      if !restored { center() }
    }
    setFrameAutosaveName("KeepluneMainWindow")
    if let visibleFrame = screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
      let fitted = fittedWindowFrame(frame, in: visibleFrame)
      if fitted != frame { setFrame(fitted, display: true) }
    }
  }
  private func updateDocumentPresentation() {
    let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Keelune"
    let desiredTitle = core?.representedVaultName ?? appName
    // AppKit recreates the document proxy when the title/toolbar changes.
    // This is an application window; keep the selected file in CoreBridge only.
    if representedURL != nil { representedURL = nil }
    if title != desiredTitle { title = desiredTitle }
    let dirty = core?.documentEdited ?? false
    if isDocumentEdited != dirty { isDocumentEdited = dirty }
    titleVisibility = core?.hasActiveSession == true ? .hidden : .visible
    platformPresentationChanged?()
  }
  var settingsPresentation: (preferences: NativeAppPreferences, quickUnlock: NativeQuickUnlockPresentation)? {
    guard let core, let preferences = core.currentPreferences else { return nil }
    return (preferences, core.quickUnlockSnapshot)
  }
  func requestQuickUnlockEvent(_ event: CoreBridge.QuickUnlockEvent, arguments: Any? = nil, result: FlutterResult? = nil) {
    guard let core else { result?(FlutterMethodNotImplemented); return }
    core.requestQuickUnlockEvent(event, arguments: arguments, result: result)
  }
  var canUseCommands: Bool { core?.canUseCommands ?? false }
  var canSearch: Bool { core?.canSearch ?? false }
  func requestPreferencesSave(_ value: NativeAppPreferences, presentation: String, operation: String,
                              result: @escaping FlutterResult) {
    guard let core else { result(FlutterMethodNotImplemented); return }
    core.requestPreferencesSave(value, presentation: presentation, operation: operation, result: result)
  }
  func requestEditingCommand(_ name: String) { core?.requestEditingCommand(name) }
  func historyMenuEnabled(redo: Bool) -> Bool { core?.historyMenuEnabled(redo: redo) ?? false }
  func historyMenuTitle(redo: Bool) -> String? { core?.historyMenuTitle(redo: redo) }
  func requestHistoryCommand(redo: Bool) { core?.requestHistoryCommand(redo: redo) }
  func entryMenuEnabled(recycle: Bool) -> Bool { core?.entryMenuEnabled(recycle: recycle) ?? false }
  func requestEntryCommand(recycle: Bool) { core?.requestEntryCommand(recycle: recycle) }
  var windowlessCommands: Set<String> { core?.windowlessCommands ?? [] }
  func requestAction(_ name: String) { core?.requestAction(name) }
  func commandIsEnabled(_ name: String) -> Bool { core?.commandIsEnabled(name) ?? false }
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    // Keep reserved app shortcuts on the Registry path even in revealed text
    // editors. OS lock notifications still synchronously revoke in CoreBridge.
    let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
      .subtracting([.capsLock, .numericPad, .function])
    if event.type == .keyDown, modifiers == .command {
      switch event.charactersIgnoringModifiers?.lowercased() {
      case "f": requestAction("findRequested"); return true
      case "l": requestAction("lockRequested"); return true
      default: break
      }
    }
    return super.performKeyEquivalent(with: event)
  }
  private var closingApproved = false
  func requestTermination(conflictExit: Bool = false, _ completion: @escaping (Bool) -> Void) {
    if closingApproved { completion(true); return }
    guard let core else { completion(false); return }
    core.requestClose(conflictExit: conflictExit, completion)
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
    initializeMainWindowFrame()
    let flutterViewController = FlutterViewController()
    backgroundColor = .windowBackgroundColor
    flutterViewController.backgroundColor = .windowBackgroundColor
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: false)

    RegisterGeneratedPlugins(registry: flutterViewController)
    let messenger = flutterViewController.engine.binaryMessenger
    let inputs = NativeSecureInputFactory(messenger: messenger) { [weak self] in self?.core?.inputPrivacyContext }
    secureInputs = inputs
    flutterViewController.registrar(forPlugin: "KeepluneSecureInput").register(inputs, withId: "dev.keeplune/secure-input")
    let qrImages = QRCodeImageBridge(input: AppKitImageInput(), detector: VisionQRCodeDetector())
    let qrDrop = NativeQRCodeDropFactory(messenger: messenger, reader: qrImages) { [weak self] in self?.core?.inputPrivacyContext }
    flutterViewController.registrar(forPlugin: "KeepluneQrDrop").register(qrDrop, withId: "dev.keeplune/qr-drop")
    let fileBookmarks = SecurityScopedBookmarks()
    let directoryGrants = SecurityScopedDirectoryGrants(fileBookmarks: fileBookmarks)
    core = CoreBridge(messenger: messenger, applicationWindow: AppKitApplicationWindowAccess(),
      filePicker: AppKitFilePicker(), directoryGrants: directoryGrants,
      fileBookmarks: fileBookmarks, applicationEvents: AppKitApplicationEvents(),
      clipboard: NativeProtectedClipboard(), websiteOpener: AppKitWebsiteOpener(), qrImages: qrImages,
      workspaceStorage: MacosWorkspaceStorage(fileBookmarks: fileBookmarks, directoryGrants: directoryGrants),
      browserSessions: MacosChromeAutofill(),
      biometricCapabilities: biometricCapabilities, protectedKeychain: MacosProtectedKeychainProvider(),
      revokeInputs: { [weak inputs] in
      inputs?.revokeAll()
    })
    let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.updateDocumentPresentation() }
    RunLoop.main.add(timer, forMode: .common); presentationTimer = timer
    updateDocumentPresentation()

    super.awakeFromNib()
  }
}
