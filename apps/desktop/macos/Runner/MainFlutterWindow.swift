import Cocoa
import FlutterMacOS

private enum VaultToolbarItem {
  static let sidebar = NSToolbarItem.Identifier("dev.keeplune.toolbar.sidebar")
  static let entry = NSToolbarItem.Identifier("dev.keeplune.toolbar.entry")
  static let lock = NSToolbarItem.Identifier("dev.keeplune.toolbar.lock")
}

class MainFlutterWindow: NSWindow, NSToolbarDelegate, NSToolbarItemValidation {
  private var core: CoreBridge?
  private var searchInputs: NativeSecureInputFactory?
  var searchInputEditor: NSTextView? { searchInputs?.editor(in: self) }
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
    let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Keeplune"
    let desiredTitle = core?.representedVaultName ?? appName
    // AppKit recreates the document proxy when the title/toolbar changes.
    // This is an application window; keep the selected file in CoreBridge only.
    if representedURL != nil { representedURL = nil }
    if title != desiredTitle { title = desiredTitle }
    let dirty = core?.documentEdited ?? false
    if isDocumentEdited != dirty { isDocumentEdited = dirty }
    // Keep the toolbar/titlebar geometry, but expose vault actions only while
    // a session exists. Editing/busy states still use ordinary item validation.
    if let toolbar {
      let desired = toolbarDefaultItemIdentifiers(toolbar)
      if toolbar.items.map(\.itemIdentifier) != desired {
        for index in toolbar.items.indices.reversed() { toolbar.removeItem(at: index) }
        for (index, identifier) in desired.enumerated() {
          toolbar.insertItem(withItemIdentifier: identifier, at: index)
        }
      }
      toolbar.validateVisibleItems()
    }
    platformPresentationChanged?()
  }
  var quickUnlockSnapshot: [String: Any] { core?.quickUnlockSnapshot ?? ["configured": false, "canEnable": false, "canDisable": false, "working": false, "error": NSNull()] }
  @discardableResult func requestQuickUnlockEvent(_ name: String, arguments: Any? = nil) -> Bool { core?.requestQuickUnlockEvent(name, arguments: arguments) ?? false }
  var canUseCommands: Bool { core?.canUseCommands ?? false }
  var canSearch: Bool { core?.canSearch ?? false }
  var canSaveAs: Bool { core?.canSaveAs ?? false }
  var canSaveWorkspace: Bool { core?.canSaveWorkspace ?? false }
  var canCreateEntry: Bool { canUseCommands && canSaveAs }
  var currentPreferences: NativeAppPreferences { core?.currentPreferences ?? NativePreferencesStore().load() }
  func updatePreferences(_ value: NativeAppPreferences) throws {
    guard let core else { throw PreferencesFailure.invalid }
    try core.updatePreferences(value)
  }
  func requestEditingCommand(_ name: String) { core?.requestEditingCommand(name) }
  func historyMenuEnabled(redo: Bool) -> Bool { core?.historyMenuEnabled(redo: redo) ?? false }
  func historyMenuTitle(redo: Bool) -> String { core?.historyMenuTitle(redo: redo) ?? (redo ? "重做" : "撤销") }
  func requestHistoryCommand(redo: Bool) { core?.requestHistoryCommand(redo: redo) }
  func entryMenuEnabled(recycle: Bool) -> Bool { core?.entryMenuEnabled(recycle: recycle) ?? false }
  func requestEntryCommand(recycle: Bool) { core?.requestEntryCommand(recycle: recycle) }
  func requestAction(_ name: String) { core?.requestAction(name) }
  func commandIsEnabled(_ name: String) -> Bool { core?.commandIsEnabled(name) ?? false }
  @objc private func toggleSidebar(_ sender: Any?) { requestAction("toggleSidebarRequested") }
  @objc private func newEntry(_ sender: Any?) { requestAction("newEntryRequested") }
  @objc private func lockFromToolbar(_ sender: Any?) { requestAction("lockRequested") }
  func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    [.toggleSidebar, VaultToolbarItem.sidebar, .flexibleSpace,
     VaultToolbarItem.entry, VaultToolbarItem.lock]
  }
  func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    guard core?.hasActiveSession == true else { return [.flexibleSpace] }
    return [VaultToolbarItem.sidebar, .flexibleSpace,
            VaultToolbarItem.entry, VaultToolbarItem.lock]
  }
  func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
               willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
    let item = NSToolbarItem(itemIdentifier: identifier)
    switch identifier {
    case VaultToolbarItem.sidebar:
      item.label = "侧边栏"; item.toolTip = "显示或隐藏侧边栏"
      item.image = NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: item.label)
      item.action = #selector(toggleSidebar(_:))
    case VaultToolbarItem.entry:
      item.label = "新建条目"; item.toolTip = "新建条目 (⌘N)"
      item.image = NSImage(systemSymbolName: "plus", accessibilityDescription: item.label)
      item.action = #selector(newEntry(_:))
    case VaultToolbarItem.lock:
      item.label = "锁定"; item.toolTip = "锁定密码库 (⌘L)"
      item.image = NSImage(systemSymbolName: "lock", accessibilityDescription: item.label)
      item.action = #selector(lockFromToolbar(_:))
    default: return nil
    }
    item.target = self
    return item
  }
  func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
    guard NSApp.modalWindow == nil, attachedSheet == nil else { return false }
    switch item.itemIdentifier {
    case VaultToolbarItem.sidebar: return commandIsEnabled("toggleSidebarRequested")
    case VaultToolbarItem.lock: return commandIsEnabled("lockRequested")
    case VaultToolbarItem.entry: return commandIsEnabled("newEntryRequested")
    default: return false
    }
  }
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
    let nativeToolbar = NSToolbar(identifier: "dev.keeplune.main")
    nativeToolbar.delegate = self
    nativeToolbar.displayMode = .iconOnly
    nativeToolbar.allowsUserCustomization = false
    toolbarStyle = .unified
    toolbar = nativeToolbar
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
    let searches = NativeSecureInputFactory(messenger: messenger, searching: true) { [weak self] in self?.core?.inputPrivacyContext }
    searchInputs = searches
    flutterViewController.registrar(forPlugin: "KeepluneSearchInput").register(searches, withId: "dev.keeplune/search-input")
    core = CoreBridge(messenger: messenger, revokeInputs: { [weak inputs, weak searches] in
      inputs?.revokeAll(); searches?.revokeAll()
    })
    let qrDrops = NativeQRCodeDropFactory(messenger: messenger) { [weak self] pasteboard, result in
      guard let core = self?.core else { result(nil); return }
      core.readDroppedQRCode(pasteboard, result)
    }
    flutterViewController.registrar(forPlugin: "KeepluneQRCodeDrop").register(qrDrops, withId: "dev.keeplune/qr-drop")
    let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.updateDocumentPresentation() }
    RunLoop.main.add(timer, forMode: .common); presentationTimer = timer
    updateDocumentPresentation()

    super.awakeFromNib()
  }
}
