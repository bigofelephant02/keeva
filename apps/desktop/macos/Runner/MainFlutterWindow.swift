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
  override func accessibilityChildren() -> [Any]? {
    // This SDK does not merge AppKit platform-view accessibility into Flutter's
    // semantics tree. Publish only our live input controls through public AX.
    (super.accessibilityChildren() ?? []) + (secureInputs?.accessibilityFields(in: self) ?? []) + (searchInputs?.accessibilityFields(in: self) ?? [])
  }
  private var presentationTimer: Timer?
  deinit { presentationTimer?.invalidate() }
  private let compactContentSize = NSSize(width: 520, height: 620)
  private let compactMinimumSize = NSSize(width: 440, height: 520)
  private let standardContentSize = NSSize(width: 1120, height: 760)
  private let standardMinimumSize = NSSize(width: 700, height: 600)
  private var compactLayout: Bool?
  private var presentationCover: NSView?
  private var presentationGate = WindowPresentationGate()
  private func preparePresentation(compact: Bool) -> [String: Any]? {
    let previousID = presentationGate.id
    guard let id = presentationGate.begin(compact: compact, currentCompact: compactLayout) else { return nil }
    if id != previousID || presentationCover == nil {
      presentationCover?.removeFromSuperview()
      guard let content = contentViewController?.view else { return nil }
      // Never freeze or retain a snapshot of unlocked vault contents.
      let cover = NSView(frame: content.bounds)
      cover.wantsLayer = true
      cover.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
      cover.autoresizingMask = [.width, .height]
      content.addSubview(cover, positioned: .above, relativeTo: nil)
      presentationCover = cover
      applyWindowLayout(compact: compact)
      content.layoutSubtreeIfNeeded()
    }
    guard let size = contentViewController?.view.bounds.size else { return nil }
    return ["id": id, "compact": compact, "width": size.width, "height": size.height]
  }
  private func presentPreparedFrame(id: String, compact: Bool, width: Double, height: Double) -> Bool {
    guard compact == compactLayout,
          let size = contentViewController?.view.bounds.size,
          presentationGate.accept(id: id, compact: compact,
            rendered: CGSize(width: width, height: height), current: size) else { return false }
    presentationCover?.removeFromSuperview()
    presentationCover = nil
    return true
  }

  func applyWindowLayout(compact: Bool, initial: Bool = false) {
    guard compactLayout != compact || initial else { return }
    compactLayout = compact
    if compact {
      // Keep the compact frame out of the main-window autosave so locking a
      // vault does not destroy the user's preferred three-column geometry.
      setFrameAutosaveName("")
      contentMinSize = compactMinimumSize
      toolbar?.isVisible = false
      setContentSize(compactContentSize)
      if initial { center() }
    } else {
      contentMinSize = standardMinimumSize
      toolbar?.isVisible = true
      let restored = setFrameUsingName("KeepluneMainWindow")
      if !restored || contentLayoutRect.width < 820 || contentLayoutRect.height < 600 {
        setContentSize(standardContentSize)
      }
      setFrameAutosaveName("KeepluneMainWindow")
    }
    if !styleMask.contains(.fullScreen), let visibleFrame = screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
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
    let dirty = core?.hasDirtyEdits ?? false
    if isDocumentEdited != dirty { isDocumentEdited = dirty }
    toolbar?.validateVisibleItems()
  }
  var canUseCommands: Bool { core?.canUseCommands ?? false }
  var canSearch: Bool { core?.canSearch ?? false }
  var canSaveAs: Bool { core?.canSaveAs ?? false }
  var canSaveWorkspace: Bool { core?.canSaveWorkspace ?? false }
  var canCreateEntry: Bool { canUseCommands && canSaveAs }
  var hasDirtyEdits: Bool { core?.hasDirtyEdits ?? false }
  var currentPreferences: NativeAppPreferences { core?.currentPreferences ?? NativePreferencesStore().load() }
  func updatePreferences(_ value: NativeAppPreferences) throws {
    guard let core else { throw PreferencesFailure.invalid }
    try core.updatePreferences(value)
  }
  func requestEditingCommand(_ name: String) { core?.requestEditingCommand(name) }
  func requestAction(_ name: String) { core?.requestAction(name) }
  func focusNativeSearch() -> Bool {
    guard canUseCommands, canSearch else { return false }
    return searchInputs?.focusSearch(in: self) ?? false
  }
  func lockVault() { core?.lockNow() }
  @objc private func toggleSidebar(_ sender: Any?) { requestAction("toggleSidebarRequested") }
  @objc private func newEntry(_ sender: Any?) { requestAction("newEntryRequested") }
  @objc private func lockFromToolbar(_ sender: Any?) { lockVault() }
  func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    [.toggleSidebar, VaultToolbarItem.sidebar, .flexibleSpace,
     VaultToolbarItem.entry, VaultToolbarItem.lock]
  }
  func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    [VaultToolbarItem.sidebar, .flexibleSpace,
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
    guard canUseCommands else { return false }
    switch item.itemIdentifier {
    case VaultToolbarItem.sidebar, VaultToolbarItem.lock: return canSearch
    case VaultToolbarItem.entry: return canCreateEntry
    default: return false
    }
  }
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    // Flutter's revealed text editor can consume the menu equivalent before
    // the application menu sees it. Lock must also work inside that editor.
    let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
      .subtracting([.capsLock, .numericPad, .function])
    if event.type == .keyDown, modifiers == .command,
       event.charactersIgnoringModifiers?.lowercased() == "f", focusNativeSearch() { return true }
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
    backgroundColor = .windowBackgroundColor
    flutterViewController.backgroundColor = .windowBackgroundColor
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    let messenger = flutterViewController.engine.binaryMessenger
    let inputs = NativeSecureInputFactory(messenger: messenger) { [weak self] in self?.core?.inputPrivacyContext }
    secureInputs = inputs
    flutterViewController.registrar(forPlugin: "KeepluneSecureInput").register(inputs, withId: "dev.keeplune/secure-input")
    let searches = NativeSecureInputFactory(messenger: messenger, searching: true) { [weak self] in self?.core?.inputPrivacyContext }
    searchInputs = searches
    flutterViewController.registrar(forPlugin: "KeepluneSearchInput").register(searches, withId: "dev.keeplune/search-input")
    core = CoreBridge(messenger: messenger, prepareWindow: { [weak self] compact in
      self?.preparePresentation(compact: compact)
    }, presentWindow: { [weak self] id, compact, width, height in
      self?.presentPreparedFrame(id: id, compact: compact, width: width, height: height) ?? false
    }, revokeInputs: { [weak inputs, weak searches] in
      inputs?.revokeAll(); searches?.revokeAll()
    })
    let nativeToolbar = NSToolbar(identifier: "dev.keeplune.main")
    nativeToolbar.delegate = self
    nativeToolbar.displayMode = .iconOnly
    nativeToolbar.allowsUserCustomization = false
    toolbarStyle = .unified
    toolbar = nativeToolbar
    applyWindowLayout(compact: true, initial: true)
    let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.updateDocumentPresentation() }
    RunLoop.main.add(timer, forMode: .common); presentationTimer = timer
    updateDocumentPresentation()

    super.awakeFromNib()
  }
}
