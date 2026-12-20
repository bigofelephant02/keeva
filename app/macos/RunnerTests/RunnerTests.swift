import AppKit
import Darwin
import ImageIO
import UniformTypeIdentifiers
import Foundation
import LocalAuthentication
import Security
import ScreenCaptureKit
import XCTest

private final class SilentReadContext: LAContext {
  override func evaluatePolicy(_ policy: LAPolicy, localizedReason: String,
                               reply: @escaping @Sendable (Bool, Error?) -> Void) {
    XCTFail("A silent read must not request user authentication")
    reply(false, LAError(.appCancel))
  }
}

private final class MenuActionRecorder: NSObject {
  private(set) var count = 0
  @objc func record(_ sender: NSMenuItem) { count += 1 }
}

private struct StubDeviceIdentifierProvider: DeviceIdentifierProviding {
  let identifier: Data?

  init(_ value: String = "SYNTHETIC-DEVICE-UUID-0001") {
    self.identifier = Data(value.utf8)
  }

  init(data: Data?) {
    self.identifier = data
  }

  func deviceIdentifier() -> Data? { identifier }
}

private final class RecordingKeychainStorage: KeychainItemStorage {
  struct QueryRecord {
    let returnAttributes: Bool
    let returnData: Bool
  }

  var items: [String: [String: Any]] = [:]
  var queries: [QueryRecord] = []
  var addedItems: [[String: Any]] = []
  var updatedChanges: [[String: Any]] = []
  var events: [String] = []
  var onMutate: ((String) -> Void)?

  func copyMatching(_ query: [String: Any]) -> (status: OSStatus, result: CFTypeRef?) {
    let returnAttributes = (query[kSecReturnAttributes as String] as? Bool) == true
    let returnData = (query[kSecReturnData as String] as? Bool) == true
    queries.append(QueryRecord(returnAttributes: returnAttributes, returnData: returnData))
    events.append("query(attr=\(returnAttributes),data=\(returnData))")
    guard let account = query[kSecAttrAccount as String] as? String else {
      return (errSecSuccess, Array(items.values) as CFArray)
    }
    guard let stored = items[account] else {
      return (errSecItemNotFound, nil)
    }
    var result: [String: Any] = [:]
    if returnAttributes {
      for (key, value) in stored where key != (kSecValueData as String) {
        result[key] = value
      }
    }
    if returnData, let data = stored[kSecValueData as String] {
      result[kSecValueData as String] = data
    }
    return (errSecSuccess, result as CFDictionary)
  }

  func add(_ item: [String: Any]) -> OSStatus {
    guard let account = item[kSecAttrAccount as String] as? String else { return errSecParam }
    if items[account] != nil { return errSecDuplicateItem }
    addedItems.append(item)
    items[account] = item
    onMutate?("add")
    return errSecSuccess
  }

  func update(_ query: [String: Any], with attributesToUpdate: [String: Any]) -> OSStatus {
    updatedChanges.append(attributesToUpdate)
    guard let account = query[kSecAttrAccount as String] as? String,
          var existing = items[account] else { return errSecItemNotFound }
    for (key, value) in attributesToUpdate { existing[key] = value }
    items[account] = existing
    onMutate?("update")
    return errSecSuccess
  }

  func delete(_ query: [String: Any]) -> OSStatus {
    guard let account = query[kSecAttrAccount as String] as? String else { return errSecParam }
    let existed = items.removeValue(forKey: account) != nil
    if existed { onMutate?("delete") }
    return existed ? errSecSuccess : errSecItemNotFound
  }
}

private final class ControlledContinuation {
  private let lock = NSLock()
  private var continuation: CheckedContinuation<Bool, Error>?
  private var pendingOutcome: Result<Bool, Error>?

  func wait() async throws -> Bool {
    try await withCheckedThrowingContinuation { cont in
      let immediate: Result<Bool, Error>? = lock.withLock {
        if let pendingOutcome {
          self.pendingOutcome = nil
          return pendingOutcome
        }
        self.continuation = cont
        return nil
      }
      if let immediate {
        cont.resume(with: immediate)
      }
    }
  }

  func resolve(with result: Result<Bool, Error>) {
    let cont: CheckedContinuation<Bool, Error>? = lock.withLock {
      if let continuation {
        self.continuation = nil
        return continuation
      }
      if pendingOutcome == nil {
        pendingOutcome = result
      }
      return nil
    }
    cont?.resume(with: result)
  }
}

private final class RecordingBiometricContext: BiometricAuthContext {
  var interactionNotAllowed = false
  private var storedDomainState: Data?
  var evaluatedPolicyDomainState: Data? {
    get {
      domainStateReadCount += 1
      onReadDomainState?()
      return storedDomainState
    }
    set { storedDomainState = newValue }
  }
  var biometryType: LABiometryType = .touchID
  var canEvaluateError: Error?
  var evaluateResult: Result<Bool, Error> = .success(true)
  private let events: () -> Void
  private(set) var canEvaluateCount = 0
  private(set) var evaluateCount = 0
  private(set) var domainStateReadCount = 0
  private(set) var evaluateReasons: [String] = []
  private(set) var interactionNotAllowedAtCanEvaluate: [Bool] = []
  private(set) var interactionNotAllowedAtEvaluate: [Bool] = []
  private(set) var invalidated = false
  private let onEvaluate: () -> Void
  var onReadDomainState: (() -> Void)?
  var evaluateHandler: ((String, RecordingBiometricContext) async throws -> Bool)?
  var onInvalidate: (() -> Void)?

  init(domainState: Data?, onEvent: @escaping () -> Void = {}, onEvaluate: @escaping () -> Void = {}) {
    self.storedDomainState = domainState
    self.events = onEvent
    self.onEvaluate = onEvaluate
  }

  func canEvaluateBiometrics() throws {
    canEvaluateCount += 1
    interactionNotAllowedAtCanEvaluate.append(interactionNotAllowed)
    events()
    if let canEvaluateError { throw canEvaluateError }
  }

  func evaluateBiometrics(localizedReason: String) async throws -> Bool {
    evaluateCount += 1
    evaluateReasons.append(localizedReason)
    interactionNotAllowedAtEvaluate.append(interactionNotAllowed)
    onEvaluate()
    if let evaluateHandler {
      return try await evaluateHandler(localizedReason, self)
    }
    return try evaluateResult.get()
  }

  func invalidate() {
    invalidated = true
    onInvalidate?()
  }
}

final class RunnerTests: XCTestCase {
  @MainActor
  func testStatusBarIconHasMenuBarSizeAndUsesSystemTint() {
    let icon = MenuWindow.statusBarIcon()
    XCTAssertEqual(icon.size, NSSize(width: 20, height: 20))
    XCTAssertTrue(icon.isTemplate)
  }

  @MainActor
  func testMenuWindowDisablesSharingByDefault() {
    let window = MenuWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
    XCTAssertEqual(window.sharingType, .none)
  }

  #if DEBUG
  @MainActor
  func testDebugScreenCaptureUpdatesExistingAndNewWindows() {
    func makeWindow() -> MenuWindow {
      MenuWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
    }
    let first = makeWindow()
    var windows = [first]
    defer { MenuWindow.setDebugScreenCaptureAllowed(false, in: windows) }

    MenuWindow.setDebugScreenCaptureAllowed(true, in: windows)
    let second = makeWindow()
    windows.append(second)
    XCTAssertEqual(first.sharingType, .readOnly)
    XCTAssertEqual(second.sharingType, .readOnly)

    MenuWindow.setDebugScreenCaptureAllowed(false, in: windows)
    XCTAssertEqual(first.sharingType, .none)
    XCTAssertEqual(second.sharingType, .none)
    XCTAssertEqual(makeWindow().sharingType, .none)
  }
  #endif

  func testMenuCommandRoutingHonorsRustStatusEnabledWithoutSpecialCases() throws {
    let presentation = try XCTUnwrap(StatusItemPresentation(arguments: [
      "header": "Synthetic",
      "actions": [
        ["id": "lock", "title": "Lock", "enabled": true, "reference": "R-lock"],
        ["id": "openMain", "title": "Open", "enabled": false, "reference": ""],
        ["id": "appSettings", "title": "Settings", "enabled": true, "reference": "R-settings"],
      ],
    ]))

    XCTAssertEqual(
      MenuCommandRouting.target(
        itemId: "lock",
        isStatusMenu: true,
        isRunning: true,
        hasNativeModal: false,
        statusPresentation: presentation,
        mainChannel: "main",
        foregroundChannel: nil as String?
      ),
      "main"
    )
    XCTAssertNil(
      MenuCommandRouting.target(
        itemId: "openMain",
        isStatusMenu: true,
        isRunning: true,
        hasNativeModal: false,
        statusPresentation: presentation,
        mainChannel: "main",
        foregroundChannel: "fg"
      )
    )

    XCTAssertNil(
      MenuCommandRouting.target(
        itemId: "appSettings",
        isStatusMenu: false,
        isRunning: true,
        hasNativeModal: false,
        statusPresentation: presentation,
        mainChannel: "main",
        foregroundChannel: nil as String?
      )
    )
    XCTAssertEqual(
      MenuCommandRouting.target(
        itemId: "appSettings",
        isStatusMenu: false,
        isRunning: true,
        hasNativeModal: false,
        statusPresentation: presentation,
        mainChannel: "main",
        foregroundChannel: "settings"
      ),
      "settings"
    )
  }

  func testStatusItemPresentationCarriesReferencesWithoutMenuBindingTable() throws {
    let presentation = try XCTUnwrap(StatusItemPresentation(arguments: [
      "header": "Synthetic",
      "actions": [
        ["id": "openMain", "title": "Open", "enabled": true, "reference": "R-open", "separatorBefore": true],
        ["id": "lock", "title": "Lock", "enabled": false, "reference": "", "separatorBefore": false],
        ["id": "opaque", "title": "Other", "enabled": true, "reference": "R-other"],
        ["id": "opaque-disabled", "title": "Disabled", "enabled": false, "reference": "R-disabled"],
      ],
    ]))
    XCTAssertEqual(presentation.action("openMain")?.reference, "R-open")
    XCTAssertEqual(presentation.action("lock")?.reference, "")
    XCTAssertEqual(presentation.actions.map(\.separatorBefore), [true, false, false, false])
    XCTAssertEqual(presentation.action("opaque")?.reference, "R-other")
    XCTAssertEqual(presentation.action("opaque-disabled")?.reference, "R-disabled")
    XCTAssertFalse(presentation.isActionEnabled("lock"))
    XCTAssertNil(presentation.action("missing"))
    let invalidActions: [[String: Any]] = [
      ["id": "openMain", "title": "Open", "enabled": true],
      ["id": "openMain", "title": "Open", "enabled": true, "reference": ""],
      ["id": "opaque", "title": "Other", "enabled": true, "reference": "R-other", "separatorBefore": 1],
      ["id": "opaque", "title": "Other", "enabled": true, "reference": "R-other", "separatorBefore": "true"],
      ["id": "opaque", "title": "Other", "enabled": 1, "reference": "R-other"],
    ]
    for action in invalidActions {
      XCTAssertNil(StatusItemPresentation(arguments: ["header": "Synthetic", "actions": [action]]))
    }
  }

  @MainActor
  func testVisibleMenuSeparatorsCollapseWithoutBusinessIdentifiers() {
    let menu = NSMenu()
    let leading = NSMenuItem.separator()
    let first = NSMenuItem(title: "First", action: nil, keyEquivalent: "")
    let middle = NSMenuItem.separator()
    let repeated = NSMenuItem.separator()
    let hidden = NSMenuItem(title: "Hidden", action: nil, keyEquivalent: "")
    let second = NSMenuItem(title: "Second", action: nil, keyEquivalent: "")
    let trailing = NSMenuItem.separator()
    hidden.isHidden = true
    for item in [leading, first, middle, hidden, repeated, second, trailing] { menu.addItem(item) }
    MenuWindow.collapseSeparators(in: menu)
    XCTAssertTrue(leading.isHidden)
    XCTAssertFalse(middle.isHidden)
    XCTAssertTrue(repeated.isHidden)
    XCTAssertTrue(trailing.isHidden)
    XCTAssertTrue(hidden.isHidden)
    second.isHidden = true
    MenuWindow.collapseSeparators(in: menu)
    XCTAssertTrue(middle.isHidden)
    XCTAssertTrue(repeated.isHidden)
    second.isHidden = false
    MenuWindow.collapseSeparators(in: menu)
    XCTAssertFalse(middle.isHidden)
  }

  func testMainMenuExposesTheApprovedCommandsAndShortcuts() throws {
    let runner = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    let document = try XMLDocument(contentsOf: runner.appendingPathComponent("Runner/Base.lproj/MainMenu.xib"))
    let menus = try XCTUnwrap(document.nodes(forXPath: "//menu[@systemMenu='main']/items/menuItem/menu") as? [XMLElement])
    XCTAssertEqual(menus.map { $0.attribute(forName: "title")?.stringValue }, ["Keeva", "文件", "编辑", "显示", "窗口"])
    XCTAssertTrue(try document.nodes(forXPath: "//menu[@systemMenu='services']").isEmpty)
    let file = try XCTUnwrap(menus.first { $0.attribute(forName: "title")?.stringValue == "文件" })
    let items = try XCTUnwrap(file.nodes(forXPath: "items/menuItem[@title]") as? [XMLElement])
    XCTAssertEqual(items.map { $0.attribute(forName: "title")?.stringValue },
                   ["新建条目", "保存", "新建密码库", "打开密码库…", "当前密码库设置…", "导入…", "导出…", "锁定密码库", "关闭窗口"])
    XCTAssertEqual(items.map { $0.attribute(forName: "keyEquivalent")?.stringValue ?? "" },
                   ["n", "s", "N", "o", "", "", "", "l", "w"])
    let edit = try XCTUnwrap(menus.first { $0.attribute(forName: "title")?.stringValue == "编辑" })
    let editItems = try XCTUnwrap(edit.nodes(forXPath: "items/menuItem[@title]") as? [XMLElement])
    XCTAssertEqual(editItems.map { $0.attribute(forName: "title")?.stringValue },
                   ["撤销", "重做", "剪切", "拷贝", "粘贴", "删除", "全选", "编辑条目", "移入回收站", "搜索密码库"])
  }

  @MainActor
  func testCommandEquivalentUsesTheNativeItemOnceAndConsumesDisabledCommands() throws {
    let application = NSApplication.shared
    let previous = application.mainMenu
    defer { application.mainMenu = previous }
    let main = NSMenu()
    let file = NSMenu(title: "文件")
    file.autoenablesItems = false
    main.addItem(withTitle: "文件", action: nil, keyEquivalent: "").submenu = file
    let action = MenuActionRecorder()
    let item = file.addItem(withTitle: "保存", action: #selector(MenuActionRecorder.record(_:)), keyEquivalent: "s")
    item.identifier = .init("save")
    item.target = action
    application.mainMenu = main
    let window = MenuWindow(contentRect: .zero, styleMask: .titled, backing: .buffered, defer: true)
    let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                               timestamp: 0, windowNumber: 0, context: nil,
                                               characters: "s", charactersIgnoringModifiers: "s", isARepeat: false, keyCode: 1))
    XCTAssertTrue(window.performKeyEquivalent(with: event))
    XCTAssertEqual(action.count, 1)
    item.isEnabled = false
    XCTAssertTrue(window.performKeyEquivalent(with: event))
    XCTAssertEqual(action.count, 1)
    item.isEnabled = true
    item.isHidden = true
    XCTAssertTrue(window.performKeyEquivalent(with: event))
    XCTAssertEqual(action.count, 1)
    final class UnhideDelegate: NSObject, NSMenuDelegate {
      func menuNeedsUpdate(_ menu: NSMenu) {
        for item in menu.items { item.isHidden = false }
      }
    }
    let delegate = UnhideDelegate()
    file.delegate = delegate
    XCTAssertTrue(window.performKeyEquivalent(with: event))
    XCTAssertEqual(action.count, 2)
  }

  func testSettingsWindowRestoresUserSizeAndPosition() {
    let frame = NSRect(x: -1150, y: 40, width: 920, height: 704)
    let visible = NSRect(x: -1280, y: 0, width: 1280, height: 800)
    XCTAssertEqual(SettingsWindowGeometry.fittedFrame(frame, contentSize: NSSize(width: 920, height: 680),
                                                       visible: visible), frame)
  }

  func testSettingsWindowDoesNotMigrateLegacy640x320SizeAndOnlyClampsMinimumAndScreen() {
    let frame = NSRect(x: 80, y: 340, width: 640, height: 344)
    let visible = NSRect(x: 0, y: 0, width: 1440, height: 900)
    let fitted = SettingsWindowGeometry.fittedFrame(frame, contentSize: NSSize(width: 640, height: 320),
                                                     visible: visible)
    XCTAssertEqual(fitted, NSRect(x: 80, y: 200, width: 640, height: 484))
  }

  func testSettingsWindowFitsSmallScreenAfterDisplayDisconnects() {
    let frame = NSRect(x: -1180, y: 400, width: 990, height: 650)
    let visible = NSRect(x: 0, y: 45, width: 600, height: 410)
    XCTAssertEqual(SettingsWindowGeometry.fittedFrame(frame, contentSize: NSSize(width: 990, height: 626),
                                                       visible: visible), visible)
  }

  func testSettingsWindowEnforcesMinimumAfterScreenGrows() {
    let frame = NSRect(x: 0, y: 200, width: 600, height: 410)
    let visible = NSRect(x: 0, y: 0, width: 1440, height: 900)
    let expanded = SettingsWindowGeometry.fittedFrame(frame, contentSize: NSSize(width: 600, height: 386),
                                                      visible: visible)
    XCTAssertEqual(expanded, NSRect(x: 0, y: 126, width: 640, height: 484))
  }

  func testSettingsWindowFullSizeContentViewGeometry() {
    let visible = NSRect(x: 0, y: 0, width: 1440, height: 900)
    let restored = NSRect(x: 120, y: 140, width: 820, height: 610)
    XCTAssertEqual(
      SettingsWindowGeometry.fittedFrame(restored, contentSize: restored.size, visible: visible),
      restored)

    let legacySized = NSRect(x: 80, y: 340, width: 640, height: 348)
    XCTAssertEqual(
      SettingsWindowGeometry.fittedFrame(legacySized, contentSize: legacySized.size, visible: visible),
      NSRect(x: 80, y: 228, width: 640, height: 460))

    let tooSmall = NSRect(x: 0, y: 200, width: 580, height: 400)
    XCTAssertEqual(
      SettingsWindowGeometry.fittedFrame(tooSmall, contentSize: tooSmall.size, visible: visible),
      NSRect(x: 0, y: 140, width: 640, height: 460))

    let window = NSWindow(
      contentRect: NSRect(origin: .zero, size: SettingsWindowTokens.initial),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered, defer: false)
    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden
    window.isMovableByWindowBackground = true
    XCTAssertEqual(window.contentRect(forFrameRect: window.frame).size, window.frame.size)
    XCTAssertLessThan(window.contentLayoutRect.height, window.frame.height)
  }

  func testCloseTimeoutCancelsOnceAndIgnoresLateApproval() {
    var replies: [Bool] = []
    var cancellations = 0
    let reply = CloseReplyOnce { replies.append($0) }
    reply.finish(false) { cancellations += 1 }
    reply.finish(true)
    reply.finish(false) { cancellations += 1 }
    XCTAssertEqual(replies, [false])
    XCTAssertEqual(cancellations, 1)
  }

  func testTimelyCloseApprovalSuppressesCancellation() {
    var replies: [Bool] = []
    let reply = CloseReplyOnce { replies.append($0) }
    reply.finish(true)
    reply.finish(false) { XCTFail("A completed request must not send cancellation") }
    XCTAssertEqual(replies, [true])
  }

  func testClosePrepareTimeoutSettlesSecondaryWindowOnceWithFalseAndIgnoresLateCallback() throws {
    var scheduledTimeout: (() -> Void)?
    var cancelCount = 0
    let coordinator = ClosePrepareCoordinator { timeout in
      scheduledTimeout = timeout
      return { cancelCount += 1 }
    }
    var invokedMethod: String?
    var lateCallback: ((Bool) -> Void)?
    var cleanupOutcomes: [Bool] = []

    coordinator.prepare(
      windowOnly: true,
      invoke: { method, callback in
        invokedMethod = method
        lateCallback = callback
      },
      cleanup: { approved in
        cleanupOutcomes.append(approved)
      }
    )

    XCTAssertEqual(invokedMethod, "windowWillClose")
    XCTAssertEqual(cleanupOutcomes, [])
    XCTAssertEqual(cancelCount, 0)

    let fireTimeout = try XCTUnwrap(scheduledTimeout)
    fireTimeout()
    XCTAssertEqual(cleanupOutcomes, [false])
    XCTAssertEqual(cancelCount, 0)

    lateCallback?(true)
    XCTAssertEqual(cleanupOutcomes, [false])
  }

  func testClosePrepareTimelyReplyCancelsTimeoutAndIgnoresLateTimeout() throws {
    var scheduledTimeout: (() -> Void)?
    var cancelCount = 0
    let coordinator = ClosePrepareCoordinator { timeout in
      scheduledTimeout = timeout
      return { cancelCount += 1 }
    }
    var cleanupOutcomes: [Bool] = []

    coordinator.prepare(
      windowOnly: true,
      invoke: { _, callback in
        callback(true)
      },
      cleanup: { approved in
        cleanupOutcomes.append(approved)
      }
    )

    XCTAssertEqual(cancelCount, 1)
    XCTAssertEqual(cleanupOutcomes, [true])
    try XCTUnwrap(scheduledTimeout)()
    XCTAssertEqual(cleanupOutcomes, [true])
  }

  func testClosePrepareMainProcessTimeoutSettlesOnceWithFalse() throws {
    var scheduledTimeout: (() -> Void)?
    let coordinator = ClosePrepareCoordinator { timeout in
      scheduledTimeout = timeout
      return {}
    }
    var invokedMethod: String?
    var lateCallback: ((Bool) -> Void)?
    var cleanupOutcomes: [Bool] = []

    coordinator.prepare(
      windowOnly: false,
      invoke: { method, callback in
        invokedMethod = method
        lateCallback = callback
      },
      cleanup: { approved in
        cleanupOutcomes.append(approved)
      }
    )

    XCTAssertEqual(invokedMethod, "applicationWillTerminate")
    try XCTUnwrap(scheduledTimeout)()
    XCTAssertEqual(cleanupOutcomes, [false])
    lateCallback?(true)
    XCTAssertEqual(cleanupOutcomes, [false])
  }

  func testNewFileGrantCreatesNothingUntilItIsConsumed() throws {
    try withSyntheticDirectory { directory in
      let destination = directory.appendingPathComponent("synthetic.bin")
      let files = ScopedFiles()
      let first = try files.selectNewFile(destination)
      XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
      XCTAssertNotNil(first.destinationIdentity)
      files.discardSaveGrant(first.token)
      XCTAssertThrowsError(try files.writeNewFile(first.token, bytes: Data([1, 2]))) {
        XCTAssertEqual(($0 as? FileOperationError)?.kind, .notFound)
      }
      XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))

      let second = try files.selectNewFile(destination)
      XCTAssertEqual(first.destinationIdentity, second.destinationIdentity)
      let created = try files.writeNewFile(second.token, bytes: Data([1, 2]))
      let result = try files.readFile(created.reference.data, maxBytes: 2)
      XCTAssertEqual(result.bytes, Data([1, 2]))
      XCTAssertNotNil(created.identity)
      XCTAssertEqual(result.identity, created.identity)
      XCTAssertEqual(created.reference.url, destination)
      XCTAssertThrowsError(try files.writeNewFile(second.token, bytes: Data([3]))) {
        XCTAssertEqual(($0 as? FileOperationError)?.kind, .notFound)
      }
    }
  }

  func testSaveGrantDestinationIdentityUsesOSVolumeAndMatchesEquivalentTargets() throws {
    try withSyntheticDirectory { directory in
      let sub = directory.appendingPathComponent("sub", isDirectory: true)
      try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: false)
      let files = ScopedFiles()

      let first = try files.selectNewFile(directory.appendingPathComponent("Alpha.kdbx"))
      let second = try files.selectNewFile(directory.appendingPathComponent("Beta.kdbx"))
      let otherDir = try files.selectNewFile(sub.appendingPathComponent("Alpha.kdbx"))
      let id1 = try XCTUnwrap(first.destinationIdentity)
      let id2 = try XCTUnwrap(second.destinationIdentity)
      let id3 = try XCTUnwrap(otherDir.destinationIdentity)
      XCTAssertNotEqual(id1, id2)
      XCTAssertNotEqual(id1, id3)
      XCTAssertFalse(id1.value.contains("Alpha.kdbx"))
      XCTAssertFalse(id1.value.contains(directory.path))

      let caseInsensitive = fpathconf(try ScopedFiles.openDirectory(directory), _PC_CASE_SENSITIVE) == 0
      if caseInsensitive {
        let differentCase = try files.selectNewFile(directory.appendingPathComponent("alpha.kdbx"))
        XCTAssertEqual(id1, differentCase.destinationIdentity)
      }
    }
  }

  func testNewFilePublicationPreservesCompetingDestination() throws {
    try withSyntheticDirectory { directory in
      let destination = directory.appendingPathComponent("synthetic.bin")
      let files = ScopedFiles()
      let grant = try files.selectNewFile(destination)
      try Data([2]).write(to: destination)
      XCTAssertThrowsError(try files.writeNewFile(grant.token, bytes: Data([1]))) {
        XCTAssertEqual(($0 as? FileOperationError)?.kind, .alreadyExists)
      }
      XCTAssertEqual(try Data(contentsOf: destination), Data([2]))
      XCTAssertThrowsError(try files.selectNewFile(destination)) {
        XCTAssertEqual(($0 as? FileOperationError)?.kind, .alreadyExists)
      }
    }
  }

  func testNewFilePublicationFailsBeforeWriteWhenParentIsUnavailable() throws {
    try withSyntheticDirectory { directory in
      let parent = directory.appendingPathComponent("parent", isDirectory: true)
      try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false)
      let destination = parent.appendingPathComponent("synthetic.bin")
      let files = ScopedFiles()
      let grant = try files.selectNewFile(destination)
      try FileManager.default.removeItem(at: parent)
      XCTAssertThrowsError(try files.writeNewFile(grant.token, bytes: Data([1]))) {
        let failure = $0 as? FileOperationError
        XCTAssertEqual(failure?.kind, .notFound)
        XCTAssertEqual(failure?.systemError, PlatformSystemErrorDetail(domain: .posix, code: ENOENT))
      }
      XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }
  }

  func testSaveGrantsStayThreadSafeAndSingleUseUnderConcurrentSelectWriteAndDiscard() throws {
    try withSyntheticDirectory { directory in
      let files = ScopedFiles()
      let workers = 8
      let rounds = 40
      let failuresLock = NSLock()
      var failures: [String] = []
      func recordFailure(_ message: String) {
        failuresLock.withLock { failures.append(message) }
      }

      let startGate = DispatchGroup()
      startGate.enter()
      let doneGroup = DispatchGroup()
      for worker in 0..<workers {
        doneGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async {
          defer { doneGroup.leave() }
          startGate.wait()
          for round in 0..<rounds {
            let destination = directory.appendingPathComponent("concurrent-\(worker)-\(round).bin")
            do {
              let grant = try files.selectNewFile(destination)
              if round.isMultiple(of: 2) {
                let payload = Data([UInt8(worker & 0xFF), UInt8(round & 0xFF)])
                let created = try files.writeNewFile(grant.token, bytes: payload)
                let read = try files.readFile(created.reference.data, maxBytes: payload.count)
                if read.bytes != payload {
                  recordFailure("Unexpected bytes for \(destination.lastPathComponent)")
                }
                do {
                  _ = try files.writeNewFile(grant.token, bytes: payload)
                  recordFailure("Grant \(grant.token) was consumed twice")
                } catch let error as FileOperationError where error.kind == .notFound {
                }
              } else {
                files.discardSaveGrant(grant.token)
                do {
                  _ = try files.writeNewFile(grant.token, bytes: Data([1]))
                  recordFailure("Discarded grant \(grant.token) still succeeded")
                } catch let error as FileOperationError where error.kind == .notFound {
                }
                if FileManager.default.fileExists(atPath: destination.path) {
                  recordFailure("Discarded grant created file \(destination.lastPathComponent)")
                }
              }
            } catch {
              recordFailure("Worker \(worker) round \(round) failed: \(error)")
            }
          }
        }
      }
      startGate.leave()
      doneGroup.wait()
      XCTAssertEqual(failures, [])

      for trial in 0..<80 {
        let destination = directory.appendingPathComponent("race-\(trial).bin")
        let grant = try files.selectNewFile(destination)
        let payload = Data([UInt8(trial & 0xFF), 0xAA])
        let raceGate = DispatchGroup()
        raceGate.enter()
        let raceDone = DispatchGroup()
        var wins = 0
        var notFounds = 0
        var otherErrors: [Error] = []
        let outcomeLock = NSLock()
        for _ in 0..<2 {
          raceDone.enter()
          DispatchQueue.global(qos: .userInitiated).async {
            defer { raceDone.leave() }
            raceGate.wait()
            do {
              _ = try files.writeNewFile(grant.token, bytes: payload)
              outcomeLock.withLock { wins += 1 }
            } catch let error as FileOperationError where error.kind == .notFound {
              outcomeLock.withLock { notFounds += 1 }
            } catch {
              outcomeLock.withLock { otherErrors.append(error) }
            }
          }
        }
        raceGate.leave()
        raceDone.wait()
        XCTAssertTrue(otherErrors.isEmpty, "Unexpected racing errors on trial \(trial): \(otherErrors)")
        XCTAssertEqual(wins, 1, "Exactly one racer must consume grant on trial \(trial)")
        XCTAssertEqual(notFounds, 1, "Losing racer must observe notFound on trial \(trial)")
      }
    }
  }

  func testPostPublishFailurePreservesWhitelistedSystemErrorOnOutcomeUncertain() throws {
    try withSyntheticDirectory { directory in
      let files = ScopedFiles()

      let whitelistedDest = directory.appendingPathComponent("whitelisted.bin")
      XCTAssertThrowsError(
        try files.publish(at: whitelistedDest, bytes: Data([1, 2]), exclusive: true) { _, _ in
          throw NSError(domain: NSOSStatusErrorDomain, code: -67034)
        }
      ) {
        let failure = $0 as? FileOperationError
        XCTAssertEqual(failure?.kind, .outcomeUncertain)
        XCTAssertEqual(
          failure?.systemError,
          PlatformSystemErrorDetail(domain: .osStatus, code: -67034)
        )
      }
      XCTAssertEqual(try Data(contentsOf: whitelistedDest), Data([1, 2]))

      let unknownDest = directory.appendingPathComponent("unknown.bin")
      XCTAssertThrowsError(
        try files.publish(at: unknownDest, bytes: Data([3, 4]), exclusive: true) { _, _ in
          throw NSError(domain: "com.example.UntrustedDomain", code: 987654)
        }
      ) {
        let failure = $0 as? FileOperationError
        XCTAssertEqual(failure?.kind, .outcomeUncertain)
        XCTAssertNil(failure?.systemError)
      }
      XCTAssertEqual(try Data(contentsOf: unknownDest), Data([3, 4]))
    }
  }

  func testReadFileReturnsIdentityAndRespectsByteBound() throws {
    try withSyntheticDirectory { directory in
      let file = directory.appendingPathComponent("synthetic.bin")
      let bytes = Data(repeating: 3, count: 64 * 1024 + 1)
      try bytes.write(to: file)
      let files = ScopedFiles()
      let reference = try files.createReference(to: file)
      XCTAssertThrowsError(try files.readFile(reference.data, maxBytes: bytes.count - 1)) {
        XCTAssertEqual(($0 as? FileOperationError)?.kind, .tooLarge)
      }
      let result = try files.readFile(reference.data, maxBytes: bytes.count)
      XCTAssertEqual(result.bytes, bytes)
      XCTAssertNotNil(result.identity)
      XCTAssertEqual(result.writable, true)
      try Data().write(to: file)
      let empty = try files.readFile(reference.data, maxBytes: 0)
      XCTAssertTrue(empty.bytes.isEmpty)
      XCTAssertEqual(empty.identity, result.identity)
      let aboveLegacyCap = try files.readFile(reference.data, maxBytes: 33 * 1024 * 1024)
      XCTAssertTrue(aboveLegacyCap.bytes.isEmpty)
    }
  }

  func testReadFileRejectsNonregularTarget() throws {
    try withSyntheticDirectory { directory in
      let files = ScopedFiles()
      let reference = try files.createReference(to: directory)
      XCTAssertThrowsError(try files.readFile(reference.data, maxBytes: 100)) {
        XCTAssertEqual(($0 as? FileOperationError)?.kind, .invalidReference)
      }
    }
  }

  func testAtomicReplacementPreservesModeAndReturnsPublishedIdentity() throws {
    try withSyntheticDirectory { directory in
      let source = directory.appendingPathComponent("synthetic.bin")
      try Data([1]).write(to: source)
      XCTAssertEqual(chmod(source.path, 0o640), 0)
      let files = ScopedFiles()
      let reference = try files.createReference(to: source)
      let original = try XCTUnwrap(files.readFile(reference.data, maxBytes: 1).identity)
      let published = try XCTUnwrap(files.atomicReplace(reference.data, bytes: Data([2])))
      let result = try files.readFile(reference.data, maxBytes: 1)
      XCTAssertEqual(result.bytes, Data([2]))
      XCTAssertEqual(result.identity, published)
      XCTAssertNotEqual(published, original)
      let mode = try FileManager.default.attributesOfItem(atPath: source.path)[.posixPermissions] as? NSNumber
      XCTAssertEqual(mode?.intValue, 0o640)
    }
  }

  func testAtomicReplacementRejectsReadOnlyFileWithoutChangingIt() throws {
    try withSyntheticDirectory { directory in
      let source = directory.appendingPathComponent("synthetic.bin")
      let originalBytes = Data([1])
      try originalBytes.write(to: source)
      let files = ScopedFiles()
      let reference = try files.createReference(to: source)
      let original = try XCTUnwrap(files.readFile(reference.data, maxBytes: 1).identity)
      let manager = FileManager.default
      let mode = try XCTUnwrap(manager.attributesOfItem(atPath: source.path)[.posixPermissions])
      try manager.setAttributes([.posixPermissions: 0o400], ofItemAtPath: source.path)
      defer { XCTAssertNoThrow(try manager.setAttributes([.posixPermissions: mode], ofItemAtPath: source.path)) }

      XCTAssertThrowsError(try files.atomicReplace(reference.data, bytes: Data([2]))) {
        XCTAssertEqual(($0 as? FileOperationError)?.kind, .permissionDenied)
      }
      let result = try files.readFile(reference.data, maxBytes: 1)
      XCTAssertEqual(result.bytes, originalBytes)
      XCTAssertEqual(result.identity, original)
    }
  }

  func testAtomicReplacementRejectsReadOnlyDirectoryWithoutChangingFile() throws {
    try withSyntheticDirectory { directory in
      let source = directory.appendingPathComponent("synthetic.bin")
      let originalBytes = Data([1])
      try originalBytes.write(to: source)
      let files = ScopedFiles()
      let reference = try files.createReference(to: source)
      let original = try XCTUnwrap(files.readFile(reference.data, maxBytes: 1).identity)
      let manager = FileManager.default
      let mode = try XCTUnwrap(manager.attributesOfItem(atPath: directory.path)[.posixPermissions])
      try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
      defer { XCTAssertNoThrow(try manager.setAttributes([.posixPermissions: mode], ofItemAtPath: directory.path)) }

      XCTAssertThrowsError(try files.atomicReplace(reference.data, bytes: Data([2]))) {
        XCTAssertEqual(($0 as? FileOperationError)?.kind, .permissionDenied)
      }
      let result = try files.readFile(reference.data, maxBytes: 1)
      XCTAssertEqual(result.bytes, originalBytes)
      XCTAssertEqual(result.identity, original)
    }
  }

  func testAtomicReplacementDoesNotRecreateRemovedFile() throws {
    try withSyntheticDirectory { directory in
      let source = directory.appendingPathComponent("synthetic.bin")
      try Data([1]).write(to: source)
      let files = ScopedFiles()
      let reference = try files.createReference(to: source)
      try FileManager.default.removeItem(at: source)

      XCTAssertThrowsError(try files.atomicReplace(reference.data, bytes: Data([2]))) {
        let failure = ($0 as? FileOperationError)?.kind
        XCTAssertTrue(failure == .notFound || failure == .invalidReference, "Unexpected failure: \($0)")
      }
      var info = stat()
      let status = lstat(source.path, &info)
      let failure = errno
      XCTAssertEqual(status, -1)
      XCTAssertEqual(failure, ENOENT)
    }
  }

  func testAtomicReplacementDoesNotFollowOrOverwriteSubstitutedSymlink() throws {
    try withSyntheticDirectory { directory in
      let source = directory.appendingPathComponent("synthetic.bin")
      let target = directory.appendingPathComponent("target.bin")
      try Data([1]).write(to: source)
      let targetBytes = Data([3])
      try targetBytes.write(to: target)
      let files = ScopedFiles()
      let reference = try files.createReference(to: source)
      let manager = FileManager.default
      try manager.removeItem(at: source)
      try manager.createSymbolicLink(atPath: source.path, withDestinationPath: target.lastPathComponent)

      XCTAssertThrowsError(try files.atomicReplace(reference.data, bytes: Data([2]))) {
        let failure = ($0 as? FileOperationError)?.kind
        XCTAssertTrue(failure == .notFound || failure == .invalidReference, "Unexpected failure: \($0)")
      }
      XCTAssertEqual(try manager.destinationOfSymbolicLink(atPath: source.path), target.lastPathComponent)
      XCTAssertEqual(try Data(contentsOf: target), targetBytes)
    }
  }

  func testDiscardingAnEarlierDropPreservesItsReplacement() throws {
    try withSyntheticDirectory { directory in
      let firstURL = directory.appendingPathComponent("synthetic-A")
      let secondURL = directory.appendingPathComponent("synthetic-B")
      try Data([1]).write(to: firstURL)
      try Data([2]).write(to: secondURL)
      let drops = DroppedFileHandles()
      let first = try drops.receive(firstURL)
      let second = try drops.receive(secondURL)
      drops.discard(first)
      XCTAssertThrowsError(try drops.take(first))
      XCTAssertThrowsError(try drops.receive(directory)) {
        XCTAssertEqual(($0 as? FileOperationError)?.kind, .invalidReference)
      }
      XCTAssertEqual(try drops.take(second), secondURL)
      XCTAssertThrowsError(try drops.take(second))
      let last = try drops.receive(firstURL)
      drops.discard(last)
      XCTAssertThrowsError(try drops.take(last))
    }
  }

  func testMultipleDropHandlesStayIndependentUntilTakenOrDiscarded() throws {
    try withSyntheticDirectory { directory in
      let firstURL = directory.appendingPathComponent("synthetic-A")
      let secondURL = directory.appendingPathComponent("synthetic-B")
      try Data([1]).write(to: firstURL)
      try Data([2]).write(to: secondURL)
      let drops = DroppedFileHandles()
      let first = try drops.receive(firstURL)
      let second = try drops.receive(secondURL)
      XCTAssertNotEqual(first, second)
      XCTAssertEqual(try drops.take(first), firstURL)
      XCTAssertThrowsError(try drops.take(first)) {
        XCTAssertEqual(($0 as? FileOperationError)?.kind, .notFound)
      }
      XCTAssertEqual(try drops.take(second), secondURL)
      XCTAssertThrowsError(try drops.take(second)) {
        XCTAssertEqual(($0 as? FileOperationError)?.kind, .notFound)
      }
    }
  }

  func testDropFilterAndHandlesRejectSymlinksToRegularFilesAndDirectories() throws {
    try withSyntheticDirectory { directory in
      let regularFile = directory.appendingPathComponent("synthetic-regular.kdbx")
      let subdir = directory.appendingPathComponent("synthetic-dir", isDirectory: true)
      let fileSymlink = directory.appendingPathComponent("synthetic-file-link.kdbx")
      let dirSymlink = directory.appendingPathComponent("synthetic-dir-link")
      try Data([1, 2, 3]).write(to: regularFile)
      try FileManager.default.createDirectory(at: subdir, withIntermediateDirectories: false)
      try FileManager.default.createSymbolicLink(atPath: fileSymlink.path, withDestinationPath: regularFile.path)
      try FileManager.default.createSymbolicLink(atPath: dirSymlink.path, withDestinationPath: subdir.path)

      XCTAssertNil(ScopedFiles.firstDroppedRegularFile(in: [fileSymlink, dirSymlink, subdir]))
      XCTAssertEqual(
        ScopedFiles.firstDroppedRegularFile(in: [fileSymlink, subdir, regularFile]),
        regularFile
      )
      let drops = DroppedFileHandles()
      XCTAssertThrowsError(try drops.receive(fileSymlink)) {
        XCTAssertEqual(($0 as? FileOperationError)?.kind, .invalidReference)
      }
      XCTAssertThrowsError(try drops.receive(dirSymlink)) {
        XCTAssertEqual(($0 as? FileOperationError)?.kind, .invalidReference)
      }
    }
  }

  private func withSyntheticDirectory(_ body: (URL) throws -> Void) throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    try body(directory)
  }

  private func makeIsolatedStoreDirectory() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("keeva-secure-store-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
    return dir
  }

  func testHidingWindowAllowsAnotherProtectedReadAfterCancellation() async throws {
    let dir = try makeIsolatedStoreDirectory()
    let store = SecureStore(
      service: "tech.taicheng.keeva.contracts." + UUID().uuidString,
      storage: nil,
      storageDirectory: dir,
      biometricStorage: InMemoryBiometricStorage(),
      deviceIdentifierProvider: StubDeviceIdentifierProvider()
    )
    store.cancelAuthentication()
    do {
      _ = try await store.get("absent", prompt: "Synthetic contract read")
      XCTFail("The synthetic account must be absent")
    } catch {
      XCTAssertEqual((error as? SecureStore.Failure)?.kind, .notFound)
    }
  }

  func testClosingChannelCancelsProtectedReadsAndStillAllowsCleanup() async throws {
    let dir = try makeIsolatedStoreDirectory()
    let store = SecureStore(
      service: "tech.taicheng.keeva.contracts." + UUID().uuidString,
      storage: nil,
      storageDirectory: dir,
      biometricStorage: InMemoryBiometricStorage(),
      deviceIdentifierProvider: StubDeviceIdentifierProvider()
    )
    store.cancelAuthentication(closingStore: true)
    do {
      _ = try await store.get("absent", prompt: "Synthetic contract read")
      XCTFail("A closing store must reject new protected reads")
    } catch {
      XCTAssertEqual((error as? SecureStore.Failure)?.kind, .cancelled)
    }
    try store.delete("absent")
  }

  func testClosingStoreCompletesAPendingProtectedReadWithoutBiometricInput() async throws {
    let dir = try makeIsolatedStoreDirectory()
    let pending = ControlledContinuation()
    let started = expectation(description: "The protected read started")
    let returnedBeforeClose = XCTestExpectation(description: "The read returned before closing")
    let finished = expectation(description: "Closing must complete the pending read")
    var suspendNextContext = false
    var pendingContext: RecordingBiometricContext?
    let store = SecureStore(
      service: "tech.taicheng.keeva.contracts." + UUID().uuidString,
      storage: nil,
      makeContext: {
        let context = RecordingBiometricContext(domainState: Data([1, 2, 3]))
        if suspendNextContext {
          pendingContext = context
          context.evaluateHandler = { _, _ in
            started.fulfill()
            return try await pending.wait()
          }
          context.onInvalidate = {
            pending.resolve(with: .failure(LAError(.appCancel)))
          }
        }
        return context
      },
      storageDirectory: dir,
      biometricStorage: InMemoryBiometricStorage(),
      deviceIdentifierProvider: StubDeviceIdentifierProvider()
    )
    let account = "pending-read"
    try await store.put(account, Data([7]), policy: "biometryCurrentSet", prompt: "Synthetic contract enroll")
    addTeardownBlock {
      try store.delete(account)
      XCTAssertEqual(try store.list(), [], "The synthetic item must be removed after closing")
    }

    suspendNextContext = true
    Task.detached {
      defer {
        returnedBeforeClose.fulfill()
        finished.fulfill()
      }
      do {
        _ = try await store.get(account, prompt: "Synthetic contract read")
        XCTFail("A protected read must not succeed without biometric input")
      } catch {
        XCTAssertEqual((error as? SecureStore.Failure)?.kind, .cancelled)
      }
    }
    await fulfillment(of: [started], timeout: 3)
    let before = await XCTWaiter.fulfillment(of: [returnedBeforeClose], timeout: 0.2)
    XCTAssertEqual(before, .timedOut, "The protected read must be pending at shutdown")
    store.cancelAuthentication(closingStore: true)
    await fulfillment(of: [finished], timeout: 3)
    XCTAssertEqual(pendingContext?.invalidated, true)
  }

  func testListingAndDeletingAnAccountAreScopedToItsService() async throws {
    let dir = try makeIsolatedStoreDirectory()
    let biometric = InMemoryBiometricStorage()
    let service = "tech.taicheng.keeva.contracts." + UUID().uuidString
    let store = SecureStore(
      service: service,
      storage: nil,
      storageDirectory: dir,
      biometricStorage: biometric,
      deviceIdentifierProvider: StubDeviceIdentifierProvider()
    )
    let other = SecureStore(
      service: service + ".other",
      storage: nil,
      storageDirectory: dir,
      biometricStorage: biometric,
      deviceIdentifierProvider: StubDeviceIdentifierProvider()
    )
    let account = "synthetic"
    try await store.put(account, Data([7]), policy: "whenUnlockedThisDeviceOnly")
    XCTAssertEqual(try store.list(), [account])
    XCTAssertEqual(try other.list(), [])
    try store.delete(account)
    XCTAssertEqual(try store.list(), [])
  }

  func testPuttingDuplicateAccountRecreatesItWithTheRequestedAccessPolicy() async throws {
    let dir = try makeIsolatedStoreDirectory()
    let legacy = RecordingKeychainStorage()
    let service = "tech.taicheng.keeva.contracts." + UUID().uuidString
    let store = SecureStore(
      service: service,
      storage: legacy,
      makeContext: { RecordingBiometricContext(domainState: Data([1, 2, 3])) },
      storageDirectory: dir,
      biometricStorage: InMemoryBiometricStorage(),
      deviceIdentifierProvider: StubDeviceIdentifierProvider()
    )
    let account = "synthetic-duplicate"
    try await store.put(account, Data([1]), policy: "whenUnlockedThisDeviceOnly")
    XCTAssertTrue(legacy.addedItems.isEmpty, "Device-bound put must not write to login Keychain")

    try await store.put(account, Data([2]), policy: "biometryCurrentSet", prompt: "Synthetic contract enroll")
    XCTAssertTrue(legacy.addedItems.isEmpty, "Biometric put must not write to login Keychain")
    do {
      _ = try await store.get(account, prompt: "")
      XCTFail("A silent read of a biometryCurrentSet item must not succeed")
    } catch {
      XCTAssertEqual(error as? SecureStore.Failure, SecureStore.Failure(errSecInteractionNotAllowed))
      XCTAssertEqual((error as? SecureStore.Failure)?.kind, .unavailable)
    }
    let stored = try await store.get(account, prompt: "Synthetic contract read")
    XCTAssertEqual(stored, Data([2]))
  }

  func testSilentKeychainReadReportsInteractionRequiredWithoutOpeningAuthentication() async throws {
    let dir = try makeIsolatedStoreDirectory()
    let service = "tech.taicheng.keeva.contracts." + UUID().uuidString
    var createdContexts: [RecordingBiometricContext] = []
    let store = SecureStore(
      service: service,
      storage: nil,
      makeContext: {
        let context = RecordingBiometricContext(domainState: Data([1, 2, 3]))
        createdContexts.append(context)
        return context
      },
      storageDirectory: dir,
      biometricStorage: InMemoryBiometricStorage(),
      deviceIdentifierProvider: StubDeviceIdentifierProvider()
    )
    let account = "synthetic-silent-read"
    try await store.put(account, Data("secret".utf8), policy: "biometryCurrentSet", prompt: "Synthetic contract enroll")
    createdContexts.removeAll()
    do {
      _ = try await store.get(account, prompt: "")
      XCTFail("A silent read must report interaction required")
    } catch {
      XCTAssertEqual(error as? SecureStore.Failure, SecureStore.Failure(errSecInteractionNotAllowed))
    }
    XCTAssertEqual(createdContexts.first?.canEvaluateCount ?? 0, 0)
    XCTAssertEqual(createdContexts.first?.evaluateCount ?? 0, 0)
  }

  func testDeviceBoundSecretsAreEncryptedOnDiskWithStrictPermissionsAndZeroKeychainWrites() async throws {
    let dir = try makeIsolatedStoreDirectory()
    let legacy = RecordingKeychainStorage()
    let service = "tech.taicheng.keeva.contracts." + UUID().uuidString
    let device = StubDeviceIdentifierProvider("SYNTHETIC-MAC-UUID-A")
    let store = SecureStore(
      service: service,
      storage: legacy,
      storageDirectory: dir,
      biometricStorage: InMemoryBiometricStorage(),
      deviceIdentifierProvider: device
    )
    let account = "remote-connection-v1:synthetic"
    let secret = Data("synthetic-oauth-refresh-token-1234567890".utf8)
    try await store.put(account, secret, policy: "whenUnlockedThisDeviceOnly")
    XCTAssertTrue(legacy.addedItems.isEmpty)
    XCTAssertTrue(legacy.updatedChanges.isEmpty)

    let serviceDir = dir.appendingPathComponent(LocalEncryptedEnvelopeStore.sha256Hex(service), isDirectory: true)
    let fileURL = serviceDir.appendingPathComponent(LocalEncryptedEnvelopeStore.filename(for: account))
    let keyURL = serviceDir.appendingPathComponent(".device-key")
    let rawFile = try Data(contentsOf: fileURL)
    XCTAssertNil(rawFile.range(of: secret), "Plaintext secret must never appear on disk")

    let dirPerms = try FileManager.default.attributesOfItem(atPath: serviceDir.path)[.posixPermissions] as? Int
    let filePerms = try FileManager.default.attributesOfItem(atPath: fileURL.path)[.posixPermissions] as? Int
    let keyPerms = try FileManager.default.attributesOfItem(atPath: keyURL.path)[.posixPermissions] as? Int
    XCTAssertEqual(dirPerms, 0o700)
    XCTAssertEqual(filePerms, 0o600)
    XCTAssertEqual(keyPerms, 0o600)

    let updatedSecret = Data("synthetic-rotated-token-9876543210".utf8)
    try await store.put(account, updatedSecret, policy: "whenUnlockedThisDeviceOnly")
    let reloaded = SecureStore(
      service: service,
      storage: legacy,
      storageDirectory: dir,
      biometricStorage: InMemoryBiometricStorage(),
      deviceIdentifierProvider: device
    )
    let reloadedValue = try await reloaded.get(account, prompt: "")
    XCTAssertEqual(reloadedValue, updatedSecret)
    XCTAssertTrue(legacy.queries.isEmpty, "Steady-state reads must not touch login Keychain")

    // Different hardware UUID cannot decrypt the device-bound envelope.
    let wrongDeviceStore = SecureStore(
      service: service,
      storage: nil,
      storageDirectory: dir,
      biometricStorage: InMemoryBiometricStorage(),
      deviceIdentifierProvider: StubDeviceIdentifierProvider("SYNTHETIC-MAC-UUID-B")
    )
    do {
      _ = try await wrongDeviceStore.get(account, prompt: "")
      XCTFail("A different device UUID must fail authentication")
    } catch {
      XCTAssertEqual((error as? SecureStore.Failure)?.kind, .unavailable)
    }

    // Tampering with ciphertext fails GCM authentication.
    var tampered = try Data(contentsOf: fileURL)
    tampered[tampered.count - 1] ^= 0xFF
    try tampered.write(to: fileURL, options: .atomic)
    do {
      _ = try await reloaded.get(account, prompt: "")
      XCTFail("Tampered ciphertext must be rejected")
    } catch {
      XCTAssertEqual((error as? SecureStore.Failure)?.kind, .unavailable)
    }
  }

  func testBiometricSecretsStayInMemoryOnlyAndShareAcrossWindowsUntilCleared() async throws {
    let dir = try makeIsolatedStoreDirectory()
    let legacy = RecordingKeychainStorage()
    let sharedRam = InMemoryBiometricStorage()
    let service = "tech.taicheng.keeva.contracts." + UUID().uuidString
    let settingsWindowStore = SecureStore(
      service: service,
      storage: legacy,
      makeContext: { RecordingBiometricContext(domainState: Data([1, 2, 3])) },
      storageDirectory: dir,
      biometricStorage: sharedRam,
      deviceIdentifierProvider: StubDeviceIdentifierProvider()
    )
    let mainWindowStore = SecureStore(
      service: service,
      storage: legacy,
      makeContext: { RecordingBiometricContext(domainState: Data([1, 2, 3])) },
      storageDirectory: dir,
      biometricStorage: sharedRam,
      deviceIdentifierProvider: StubDeviceIdentifierProvider()
    )

    try await settingsWindowStore.put("quick-uuid", Data([9, 8, 7]), policy: "biometryCurrentSet", prompt: "Enable Touch ID")
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), [], "Biometric secrets must never write files to disk")
    XCTAssertTrue(legacy.addedItems.isEmpty, "Biometric secrets must never write to login Keychain")
    XCTAssertEqual(try mainWindowStore.list(), ["quick-uuid"])
    let sharedRead = try await mainWindowStore.get("quick-uuid", prompt: "Unlock")
    XCTAssertEqual(sharedRead, Data([9, 8, 7]))

    // Simulating process restart clears RAM secrets while keeping encrypted files intact.
    try await mainWindowStore.put("remote-connection-v1:1", Data("tok".utf8), policy: "whenUnlockedThisDeviceOnly")
    sharedRam.clearAll()
    XCTAssertEqual(try mainWindowStore.list(), ["remote-connection-v1:1"])
    do {
      _ = try await mainWindowStore.get("quick-uuid", prompt: "Unlock")
      XCTFail("Cleared RAM biometric secret must report notFound after restart")
    } catch {
      XCTAssertEqual((error as? SecureStore.Failure)?.kind, .notFound)
    }
    let persistentAfterRestart = try await mainWindowStore.get("remote-connection-v1:1", prompt: "")
    XCTAssertEqual(persistentAfterRestart, Data("tok".utf8))
  }

  func testLegacyKeychainMigrationMovesDeviceBoundToEncryptedFileAndPurgesLegacyBiometricSilently() async throws {
    let dir = try makeIsolatedStoreDirectory()
    let legacy = RecordingKeychainStorage()
    let service = "tech.taicheng.keeva.contracts." + UUID().uuidString

    let deviceEnvelope = try XCTUnwrap(SecureStore.Envelope(
      policy: .whenUnlockedThisDeviceOnly,
      domainState: Data(),
      payload: Data("legacy-dropbox-token".utf8)
    ))
    let bioEnvelope = try XCTUnwrap(SecureStore.Envelope(
      policy: .biometryCurrentSet,
      domainState: Data([1, 2, 3]),
      payload: Data("legacy-quick-digest".utf8)
    ))
    XCTAssertEqual(legacy.add([
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: "remote-connection-v1:legacy",
      kSecAttrGeneric as String: Data("whenUnlockedThisDeviceOnly".utf8),
      kSecValueData as String: deviceEnvelope.encode(),
    ]), errSecSuccess)
    XCTAssertEqual(legacy.add([
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: "legacy-quick-uuid",
      kSecAttrGeneric as String: Data("biometryCurrentSet".utf8),
      kSecValueData as String: bioEnvelope.encode(),
    ]), errSecSuccess)
    legacy.queries.removeAll()

    let store = SecureStore(
      service: service,
      storage: legacy,
      makeContext: { RecordingBiometricContext(domainState: Data([1, 2, 3])) },
      storageDirectory: dir,
      biometricStorage: InMemoryBiometricStorage(),
      deviceIdentifierProvider: StubDeviceIdentifierProvider()
    )

    // Startup list purges legacy biometryCurrentSet without reading secret data, keeping device-bound for migration.
    XCTAssertEqual(try store.list(), ["remote-connection-v1:legacy"])
    XCTAssertTrue(legacy.queries.allSatisfy { !$0.returnData }, "list() must never request Keychain secret data")
    XCTAssertNil(legacy.items["legacy-quick-uuid"], "Legacy biometric Keychain entry must be purged")

    // First read migrates legacy device-bound item to encrypted local file and deletes the Keychain record.
    let migrated = try await store.get("remote-connection-v1:legacy", prompt: "")
    XCTAssertEqual(migrated, Data("legacy-dropbox-token".utf8))
    XCTAssertNil(legacy.items["remote-connection-v1:legacy"], "Migrated legacy Keychain entry must be deleted")

    // Subsequent reads never touch legacy Keychain again.
    legacy.queries.removeAll()
    let postMigrationRead = try await store.get("remote-connection-v1:legacy", prompt: "")
    XCTAssertEqual(postMigrationRead, Data("legacy-dropbox-token".utf8))
    XCTAssertTrue(legacy.queries.isEmpty, "Post-migration reads must not query legacy Keychain")
  }

  func testEnvelopeRoundTripsPoliciesAndRejectsTamperedOrTruncatedData() throws {
    let deviceOnly = try XCTUnwrap(SecureStore.Envelope(
      policy: .whenUnlockedThisDeviceOnly,
      domainState: Data(),
      payload: Data([1, 2, 3])
    ))
    let encodedDeviceOnly = deviceOnly.encode()
    XCTAssertEqual(SecureStore.Envelope.decode(encodedDeviceOnly), deviceOnly)

    let biometry = try XCTUnwrap(SecureStore.Envelope(
      policy: .biometryCurrentSet,
      domainState: Data([9, 8, 7]),
      payload: Data([4, 5])
    ))
    let encodedBiometry = biometry.encode()
    XCTAssertEqual(SecureStore.Envelope.decode(encodedBiometry), biometry)

    XCTAssertNil(SecureStore.Envelope(policy: .whenUnlockedThisDeviceOnly, domainState: Data([1]), payload: Data()))
    XCTAssertNil(SecureStore.Envelope(policy: .biometryCurrentSet, domainState: Data(), payload: Data()))
    XCTAssertNil(SecureStore.Envelope.decode(Data()))
    XCTAssertNil(SecureStore.Envelope.decode(Data("BAD1".utf8) + encodedDeviceOnly.dropFirst(4)))
    XCTAssertNil(SecureStore.Envelope.decode(Data(encodedBiometry.prefix(7))))
  }

  func testTamperedPolicyAttributeIsRejectedWithoutReturningSecret() async throws {
    let dir = try makeIsolatedStoreDirectory()
    let legacy = RecordingKeychainStorage()
    let service = "tech.taicheng.keeva.contracts." + UUID().uuidString
    let store = SecureStore(
      service: service,
      storage: legacy,
      storageDirectory: dir,
      biometricStorage: InMemoryBiometricStorage(),
      deviceIdentifierProvider: StubDeviceIdentifierProvider()
    )
    let account = "tampered-policy"
    let envelope = try XCTUnwrap(SecureStore.Envelope(
      policy: .biometryCurrentSet,
      domainState: Data([1, 2, 3, 4]),
      payload: Data([42])
    ))
    let item: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecAttrGeneric as String: Data("whenUnlockedThisDeviceOnly".utf8),
      kSecValueData as String: envelope.encode(),
    ]
    XCTAssertEqual(legacy.add(item), errSecSuccess)

    do {
      _ = try await store.get(account, prompt: "")
      XCTFail("A downgraded kSecAttrGeneric must not bypass envelope policy verification")
    } catch {
      XCTAssertEqual((error as? SecureStore.Failure)?.kind, .unavailable)
    }
  }

  func testBiometryDomainStateChangeDeletesInvalidatedItemAndReportsNotFound() async throws {
    let dir = try makeIsolatedStoreDirectory()
    let biometric = InMemoryBiometricStorage()
    let service = "tech.taicheng.keeva.contracts." + UUID().uuidString
    var currentDomain = Data([1, 2, 3])
    let store = SecureStore(
      service: service,
      storage: nil,
      makeContext: { RecordingBiometricContext(domainState: currentDomain) },
      storageDirectory: dir,
      biometricStorage: biometric,
      deviceIdentifierProvider: StubDeviceIdentifierProvider()
    )
    let account = "stale-biometry"
    try await store.put(account, Data([99]), policy: "biometryCurrentSet", prompt: "Enroll")

    currentDomain = Data([1, 2, 4])
    do {
      _ = try await store.get(account, prompt: "Unlock")
      XCTFail("Domain state change must invalidate biometric item")
    } catch {
      XCTAssertEqual((error as? SecureStore.Failure)?.kind, .notFound)
    }
    XCTAssertEqual(try store.list(), [])
  }

  func testPutRejectsAnUnknownAccessPolicyWithoutFallingBack() async throws {
    let dir = try makeIsolatedStoreDirectory()
    let store = SecureStore(
      service: "tech.taicheng.keeva.contracts." + UUID().uuidString,
      storage: nil,
      storageDirectory: dir,
      biometricStorage: InMemoryBiometricStorage(),
      deviceIdentifierProvider: StubDeviceIdentifierProvider()
    )
    do {
      try await store.put("unknown-policy", Data([7]), policy: "not-a-policy")
      XCTFail("An unknown policy must not be replaced by a platform default")
    } catch {
      XCTAssertEqual((error as? SecureStore.Failure)?.kind, .unavailable)
    }
    XCTAssertEqual(try store.list(), [], "A rejected policy must not write an item")
  }

  func testKeychainGetChecksPromptBeforeBiometricAuthenticationWithoutTouchingKeychain() async throws {
    let dir = try makeIsolatedStoreDirectory()
    let legacy = RecordingKeychainStorage()
    var createdContexts: [RecordingBiometricContext] = []
    let store = SecureStore(
      service: "tech.taicheng.keeva.contracts." + UUID().uuidString,
      storage: legacy,
      makeContext: {
        let context = RecordingBiometricContext(
          domainState: Data([1, 2, 3]),
          onEvent: { legacy.events.append("canEvaluate") },
          onEvaluate: { legacy.events.append("evaluate") }
        )
        createdContexts.append(context)
        return context
      },
      storageDirectory: dir,
      biometricStorage: InMemoryBiometricStorage(),
      deviceIdentifierProvider: StubDeviceIdentifierProvider()
    )

    let account = "synthetic-bio"
    try await store.put(account, Data([42, 43]), policy: "biometryCurrentSet", prompt: "Synthetic prompt")

    legacy.queries.removeAll()
    legacy.events.removeAll()
    createdContexts.removeAll()
    do {
      _ = try await store.get(account, prompt: "")
      XCTFail("Empty prompt must reject without authenticating")
    } catch {
      XCTAssertEqual(error as? SecureStore.Failure, SecureStore.Failure(errSecInteractionNotAllowed))
    }
    XCTAssertTrue(legacy.queries.isEmpty)
    XCTAssertEqual(createdContexts.first?.canEvaluateCount ?? 0, 0)
    XCTAssertEqual(createdContexts.first?.evaluateCount ?? 0, 0)

    legacy.queries.removeAll()
    legacy.events.removeAll()
    createdContexts.removeAll()
    let secret = try await store.get(account, prompt: "Synthetic prompt")
    XCTAssertEqual(secret, Data([42, 43]))
    XCTAssertTrue(legacy.queries.isEmpty)
    XCTAssertEqual(legacy.events, ["canEvaluate", "evaluate"])

    legacy.queries.removeAll()
    legacy.events.removeAll()
    createdContexts.removeAll()
    do {
      _ = try await store.get(account, prompt: "   \n ")
      XCTFail("Whitespace-only prompt must reject without authenticating")
    } catch {
      XCTAssertEqual(error as? SecureStore.Failure, SecureStore.Failure(errSecInteractionNotAllowed))
    }
    XCTAssertTrue(legacy.events.isEmpty)
    XCTAssertEqual(createdContexts.first?.evaluateCount ?? 0, 0)
  }

  func testSilentKeychainReadStillReportsInteractionRequiredWhenBiometryIsUnavailable() async throws {
    let dir = try makeIsolatedStoreDirectory()
    let biometric = InMemoryBiometricStorage()
    let service = "tech.taicheng.keeva.contracts." + UUID().uuidString
    let account = "synthetic-silent-unavailable"
    let envelope = try XCTUnwrap(SecureStore.Envelope(
      policy: .biometryCurrentSet,
      domainState: Data([1, 2, 3]),
      payload: Data("secret".utf8)
    ))
    biometric.set(envelope.encode(), service: service, account: account)

    var createdContexts: [RecordingBiometricContext] = []
    let store = SecureStore(
      service: service,
      storage: nil,
      makeContext: {
        let context = RecordingBiometricContext(
          domainState: Data([1, 2, 3])
        )
        context.canEvaluateError = LAError(.biometryNotAvailable)
        createdContexts.append(context)
        return context
      },
      storageDirectory: dir,
      biometricStorage: biometric,
      deviceIdentifierProvider: StubDeviceIdentifierProvider()
    )

    do {
      _ = try await store.get(account, prompt: "")
      XCTFail("A silent read must report interaction required even when biometry is unavailable")
    } catch {
      XCTAssertEqual(error as? SecureStore.Failure, SecureStore.Failure(errSecInteractionNotAllowed))
      XCTAssertEqual((error as? SecureStore.Failure)?.kind, .unavailable)
    }
    XCTAssertEqual(createdContexts.first?.canEvaluateCount ?? 0, 0)
    XCTAssertEqual(createdContexts.first?.evaluateCount ?? 0, 0)
  }

  func testKeychainPutBiometryRejectsEmptyAndWhitespacePromptWithoutAuthOrWrite() async throws {
    let dir = try makeIsolatedStoreDirectory()
    var createdContexts: [RecordingBiometricContext] = []
    let store = SecureStore(
      service: "tech.taicheng.keeva.contracts." + UUID().uuidString,
      storage: nil,
      makeContext: {
        let context = RecordingBiometricContext(domainState: Data([1, 2, 3]))
        createdContexts.append(context)
        return context
      },
      storageDirectory: dir,
      biometricStorage: InMemoryBiometricStorage(),
      deviceIdentifierProvider: StubDeviceIdentifierProvider()
    )
    try await store.put("existing", Data([99]), policy: "whenUnlockedThisDeviceOnly")

    for (account, prompt) in [("fresh", ""), ("existing", "   \n\t ")] {
      do {
        try await store.put(account, Data([1, 2]), policy: "biometryCurrentSet", prompt: prompt)
        XCTFail("Empty or whitespace prompt must reject without writing")
      } catch {
        XCTAssertEqual(error as? SecureStore.Failure, SecureStore.Failure(errSecInteractionNotAllowed))
        XCTAssertEqual((error as? SecureStore.Failure)?.kind, .unavailable)
      }
    }

    XCTAssertTrue(createdContexts.allSatisfy { $0.canEvaluateCount == 0 && $0.evaluateCount == 0 })
    XCTAssertEqual(try store.list(), ["existing"])
    let preservedExisting = try await store.get("existing", prompt: "")
    XCTAssertEqual(preservedExisting, Data([99]))
  }

  func testKeychainPutBiometryAuthenticatesAndReadsDomainStateOnlyAfterSuccessBeforeWrite() async throws {
    let dir = try makeIsolatedStoreDirectory()
    let biometric = InMemoryBiometricStorage()
    let service = "tech.taicheng.keeva.contracts." + UUID().uuidString
    var trace: [String] = []
    var createdContexts: [RecordingBiometricContext] = []
    let store = SecureStore(
      service: service,
      storage: nil,
      makeContext: {
        let context = RecordingBiometricContext(
          domainState: nil,
          onEvent: { trace.append("canEvaluate") },
          onEvaluate: { trace.append("evaluate") }
        )
        context.onReadDomainState = {
          trace.append("readDomainState")
          XCTAssertEqual(context.evaluateCount, 1, "Domain state must not be read before biometric evaluation")
        }
        context.evaluateHandler = { _, ctx in
          ctx.evaluatedPolicyDomainState = Data([10, 20, 30])
          return true
        }
        createdContexts.append(context)
        return context
      },
      storageDirectory: dir,
      biometricStorage: biometric,
      deviceIdentifierProvider: StubDeviceIdentifierProvider()
    )

    try await store.put("bio-enroll", Data([7, 8, 9]), policy: "biometryCurrentSet", prompt: "Enable Touch ID")
    XCTAssertEqual(trace, ["canEvaluate", "evaluate", "readDomainState"])
    let putContext = try XCTUnwrap(createdContexts.first)
    XCTAssertEqual(putContext.interactionNotAllowedAtCanEvaluate, [true])
    XCTAssertEqual(putContext.interactionNotAllowedAtEvaluate, [false])
    XCTAssertEqual(putContext.evaluateReasons, ["Enable Touch ID"])

    let storedData = try XCTUnwrap(biometric.get(service: service, account: "bio-enroll"))
    let envelope = try XCTUnwrap(SecureStore.Envelope.decode(storedData))
    XCTAssertEqual(envelope.policy, .biometryCurrentSet)
    XCTAssertEqual(envelope.domainState, Data([10, 20, 30]))
    XCTAssertEqual(envelope.payload, Data([7, 8, 9]))

    let readBack = try await store.get("bio-enroll", prompt: "Unlock")
    XCTAssertEqual(readBack, Data([7, 8, 9]))

    trace.removeAll()
    try await store.put("bio-enroll", Data([10, 11]), policy: "biometryCurrentSet", prompt: "Re-enroll Touch ID")
    XCTAssertEqual(trace, ["canEvaluate", "evaluate", "readDomainState"])
    let reenrolled = try await store.get("bio-enroll", prompt: "Unlock")
    XCTAssertEqual(reenrolled, Data([10, 11]))
  }

  func testKeychainPutBiometryFailurePreservesExistingItemAndMapsErrorsLikeGet() async throws {
    let dir = try makeIsolatedStoreDirectory()
    var nextCanEvaluateError: Error?
    var nextEvaluateResult: Result<Bool, Error> = .success(true)
    var createdContexts: [RecordingBiometricContext] = []
    let store = SecureStore(
      service: "tech.taicheng.keeva.contracts." + UUID().uuidString,
      storage: nil,
      makeContext: {
        let context = RecordingBiometricContext(domainState: Data([1, 2, 3]))
        context.canEvaluateError = nextCanEvaluateError
        context.evaluateResult = nextEvaluateResult
        createdContexts.append(context)
        return context
      },
      storageDirectory: dir,
      biometricStorage: InMemoryBiometricStorage(),
      deviceIdentifierProvider: StubDeviceIdentifierProvider()
    )

    let account = "existing-account"
    try await store.put(account, Data([1, 2, 3]), policy: "whenUnlockedThisDeviceOnly")

    nextEvaluateResult = .failure(LAError(.userCancel))
    do {
      try await store.put(account, Data([9, 9]), policy: "biometryCurrentSet", prompt: "Enable Touch ID")
      XCTFail("userCancel must fail without overwriting existing item")
    } catch {
      XCTAssertEqual(error as? SecureStore.Failure, SecureStore.Failure(laError: LAError(.userCancel)))
    }
    XCTAssertEqual(createdContexts.last?.domainStateReadCount, 0)

    nextEvaluateResult = .failure(LAError(.authenticationFailed))
    do {
      try await store.put(account, Data([9, 9]), policy: "biometryCurrentSet", prompt: "Enable Touch ID")
      XCTFail("authenticationFailed must fail without overwriting existing item")
    } catch {
      XCTAssertEqual(error as? SecureStore.Failure, SecureStore.Failure(laError: LAError(.authenticationFailed)))
    }

    nextEvaluateResult = .success(false)
    do {
      try await store.put(account, Data([9, 9]), policy: "biometryCurrentSet", prompt: "Enable Touch ID")
      XCTFail("False biometric evaluation must fail without overwriting existing item")
    } catch {
      XCTAssertEqual(error as? SecureStore.Failure, .failed)
    }

    nextEvaluateResult = .success(true)
    nextCanEvaluateError = LAError(.biometryNotAvailable)
    do {
      try await store.put(account, Data([9, 9]), policy: "biometryCurrentSet", prompt: "Enable Touch ID")
      XCTFail("Unavailable biometrics must fail without overwriting existing item")
    } catch {
      XCTAssertEqual(error as? SecureStore.Failure, SecureStore.Failure(laError: LAError(.biometryNotAvailable)))
    }
    XCTAssertEqual(createdContexts.last?.evaluateCount, 0)

    let preserved = try await store.get(account, prompt: "")
    XCTAssertEqual(preserved, Data([1, 2, 3]))
  }

  func testKeychainPutCancelsInFlightEnrollmentAndBlocksLateSuccessBeforeWrite() async throws {
    let dir = try makeIsolatedStoreDirectory()
    var activeContinuation: ControlledContinuation?
    var cancelViaAppCancel = true
    var createdContexts: [RecordingBiometricContext] = []
    var startedExpectation: XCTestExpectation?
    let store = SecureStore(
      service: "tech.taicheng.keeva.contracts." + UUID().uuidString,
      storage: nil,
      makeContext: {
        let context = RecordingBiometricContext(domainState: Data([5, 6, 7]))
        if let continuation = activeContinuation {
          context.evaluateHandler = { _, _ in
            startedExpectation?.fulfill()
            return try await continuation.wait()
          }
          if cancelViaAppCancel {
            context.onInvalidate = {
              continuation.resolve(with: .failure(LAError(.appCancel)))
            }
          }
        }
        createdContexts.append(context)
        return context
      },
      storageDirectory: dir,
      biometricStorage: InMemoryBiometricStorage(),
      deviceIdentifierProvider: StubDeviceIdentifierProvider()
    )

    try await store.put("acct", Data([11]), policy: "whenUnlockedThisDeviceOnly")

    let cont1 = ControlledContinuation()
    activeContinuation = cont1
    cancelViaAppCancel = true
    let started1 = expectation(description: "First enrollment started")
    startedExpectation = started1
    let putTask1 = Task {
      try await store.put("acct", Data([22]), policy: "biometryCurrentSet", prompt: "Enroll Touch ID")
    }
    await fulfillment(of: [started1], timeout: 2)
    store.cancelAuthentication(closingStore: false)
    do {
      try await putTask1.value
      XCTFail("Cancelled in-flight put must fail")
    } catch {
      XCTAssertEqual((error as? SecureStore.Failure)?.kind, .cancelled)
    }
    XCTAssertEqual(createdContexts.last?.invalidated, true)
    let acctAfterCancel1 = try await store.get("acct", prompt: "")
    XCTAssertEqual(acctAfterCancel1, Data([11]))

    let cont2 = ControlledContinuation()
    activeContinuation = cont2
    cancelViaAppCancel = false
    let started2 = expectation(description: "Late-success enrollment started")
    startedExpectation = started2
    let putTask2 = Task {
      try await store.put("acct", Data([33]), policy: "biometryCurrentSet", prompt: "Enroll Touch ID")
    }
    await fulfillment(of: [started2], timeout: 2)
    let lateContext = try XCTUnwrap(createdContexts.last)
    store.cancelAuthentication(closingStore: false)
    XCTAssertTrue(lateContext.invalidated)
    cont2.resolve(with: .success(true))
    do {
      try await putTask2.value
      XCTFail("Late success after cancelAuthentication must not write")
    } catch {
      XCTAssertEqual(error as? SecureStore.Failure, .cancelled)
    }
    XCTAssertEqual(lateContext.domainStateReadCount, 0)
    let acctAfterCancel2 = try await store.get("acct", prompt: "")
    XCTAssertEqual(acctAfterCancel2, Data([11]))

    let cont3 = ControlledContinuation()
    activeContinuation = cont3
    let started3 = expectation(description: "Closing late-success enrollment started")
    startedExpectation = started3
    let putTask3 = Task {
      try await store.put("acct", Data([44]), policy: "biometryCurrentSet", prompt: "Enroll Touch ID")
    }
    await fulfillment(of: [started3], timeout: 2)
    store.cancelAuthentication(closingStore: true)
    cont3.resolve(with: .success(true))
    do {
      try await putTask3.value
      XCTFail("Late success after closingStore must not write")
    } catch {
      XCTAssertEqual(error as? SecureStore.Failure, .cancelled)
    }

    activeContinuation = nil
    let countBeforeClosedPut = createdContexts.count
    do {
      try await store.put("acct", Data([55]), policy: "biometryCurrentSet", prompt: "Enroll Touch ID")
      XCTFail("Closed store must reject subsequent biometric put")
    } catch {
      XCTAssertEqual(error as? SecureStore.Failure, .cancelled)
    }
    XCTAssertEqual(createdContexts.dropFirst(countBeforeClosedPut).first?.evaluateCount ?? 0, 0)
  }

  func testKeychainPutDeviceBoundAllowsEmptyPromptWithoutBiometricAuth() async throws {
    let dir = try makeIsolatedStoreDirectory()
    var createdContexts: [RecordingBiometricContext] = []
    let store = SecureStore(
      service: "tech.taicheng.keeva.contracts." + UUID().uuidString,
      storage: nil,
      makeContext: {
        let context = RecordingBiometricContext(domainState: Data([1]))
        createdContexts.append(context)
        return context
      },
      storageDirectory: dir,
      biometricStorage: InMemoryBiometricStorage(),
      deviceIdentifierProvider: StubDeviceIdentifierProvider()
    )

    try await store.put("device-bound", Data([5, 6]), policy: "whenUnlockedThisDeviceOnly", prompt: "")
    try await store.put("device-bound", Data([7, 8]), policy: "whenUnlockedThisDeviceOnly")
    XCTAssertTrue(createdContexts.isEmpty, "whenUnlockedThisDeviceOnly put must not create biometric context")
    let deviceData = try await store.get("device-bound", prompt: "")
    XCTAssertEqual(deviceData, Data([7, 8]))
    XCTAssertTrue(createdContexts.allSatisfy { $0.canEvaluateCount == 0 && $0.evaluateCount == 0 })
  }

  func testKeychainListAndDeleteDistinguishMissingFromSystemErrors() async throws {
    let dir = try makeIsolatedStoreDirectory()
    let legacy = RecordingKeychainStorage()
    let store = SecureStore(
      service: "tech.taicheng.keeva.contracts." + UUID().uuidString,
      storage: legacy,
      storageDirectory: dir,
      biometricStorage: InMemoryBiometricStorage(),
      deviceIdentifierProvider: StubDeviceIdentifierProvider()
    )
    XCTAssertEqual(try store.list(), [])
    do {
      _ = try await store.get("absent", prompt: "Synthetic contract read")
      XCTFail("A missing account must not return protected data")
    } catch {
      let failure = error as? SecureStore.Failure
      XCTAssertEqual(failure?.kind, .notFound)
      XCTAssertEqual(
        failure?.systemError,
        PlatformSystemErrorDetail(domain: .osStatus, code: errSecItemNotFound)
      )
    }
    try store.delete("absent")
    XCTAssertThrowsError(try SecureStore.accounts(status: errSecMissingEntitlement, items: nil)) {
      let failure = $0 as? SecureStore.Failure
      XCTAssertEqual(failure?.kind, .unavailable)
      XCTAssertEqual(
        failure?.systemError,
        PlatformSystemErrorDetail(domain: .osStatus, code: errSecMissingEntitlement)
      )
    }
    XCTAssertEqual(SecureStore.Failure(errSecUserCanceled).kind, .cancelled)
    XCTAssertEqual(
      SecureStore.Failure(errSecUserCanceled).systemError,
      PlatformSystemErrorDetail(domain: .osStatus, code: errSecUserCanceled)
    )
    XCTAssertEqual(SecureStore.Failure(errSecAuthFailed).kind, .failed)
    XCTAssertEqual(
      SecureStore.Failure(errSecAuthFailed).systemError,
      PlatformSystemErrorDetail(domain: .osStatus, code: errSecAuthFailed)
    )
  }

  func testStructuredSystemErrorWhitelistAndUnknownDomainDiscard() {
    XCTAssertEqual(PlatformSystemErrorDomain(rawDomain: NSCocoaErrorDomain), .cocoa)
    XCTAssertEqual(PlatformSystemErrorDomain(rawDomain: NSPOSIXErrorDomain), .posix)
    XCTAssertEqual(PlatformSystemErrorDomain(rawDomain: LAErrorDomain), .localAuthentication)
    XCTAssertEqual(PlatformSystemErrorDomain(rawDomain: NSOSStatusErrorDomain), .osStatus)
    XCTAssertNil(PlatformSystemErrorDomain(rawDomain: "com.example.UntrustedDomain"))
    XCTAssertNil(PlatformSystemErrorDetail.fromWhitelisted(domain: "com.example.UntrustedDomain", code: 987654))

    let posixErr = FileOperationError(posix: EACCES)
    XCTAssertEqual(posixErr.kind, .permissionDenied)
    XCTAssertEqual(posixErr.rawValue, "permissionDenied")
    XCTAssertEqual(posixErr.details?["domain"] as? String, "posix")
    XCTAssertEqual(posixErr.details?["code"] as? Int, Int(EACCES))

    let efbigErr = FileOperationError(posix: EFBIG)
    XCTAssertEqual(efbigErr.kind, .tooLarge)
    XCTAssertEqual(efbigErr.rawValue, "tooLarge")
    XCTAssertEqual(efbigErr.details?["domain"] as? String, "posix")
    XCTAssertEqual(efbigErr.details?["code"] as? Int, Int(EFBIG))

    let cocoaErr = FileOperationError(NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError))
    XCTAssertEqual(cocoaErr.kind, .permissionDenied)
    XCTAssertEqual(cocoaErr.details?["domain"] as? String, "cocoa")
    XCTAssertEqual(cocoaErr.details?["code"] as? Int, NSFileReadNoPermissionError)

    let unknownErr = FileOperationError(NSError(domain: "com.example.UntrustedDomain", code: 987654))
    XCTAssertEqual(unknownErr.kind, .io)
    XCTAssertNil(unknownErr.systemError)
    XCTAssertNil(unknownErr.details)

    let laErr = SecureStore.Failure(laError: LAError(.userCancel))
    XCTAssertEqual(laErr.kind, .cancelled)
    XCTAssertEqual(laErr.details?["domain"] as? String, "local_authentication")
    XCTAssertEqual(laErr.details?["code"] as? Int, LAError.userCancel.rawValue)
  }

  func testFileOperationErrorsClassifyPosixInvalidInputsWithoutEmittingInvalidArgument() {
    let einval = FileOperationError(posix: EINVAL)
    XCTAssertEqual(einval.kind, .io)
    XCTAssertEqual(einval.rawValue, "io")
    XCTAssertEqual(einval.details?["domain"] as? String, "posix")
    XCTAssertEqual(einval.details?["code"] as? Int, Int(EINVAL))

    let ebadf = FileOperationError(posix: EBADF)
    XCTAssertEqual(ebadf.kind, .io)
    XCTAssertEqual(ebadf.rawValue, "io")
  }

  func testWindowChromeMetricsConvertBottomLeftControlsToTopLeftLogicalCoordinates() {
    let contentFrame = NSRect(x: 0, y: 0, width: 1120, height: 760)
    let layoutRect = NSRect(x: 0, y: 0, width: 1120, height: 722)
    let controls = [
      NSRect(x: 14, y: 734, width: 14, height: 14),
      NSRect(x: 34, y: 734, width: 14, height: 14),
      NSRect(x: 54, y: 734, width: 14, height: 14),
    ]
    let metrics = WindowChromeMetrics.measure(
      contentFrameInWindow: contentFrame,
      contentLayoutRect: layoutRect,
      controlFramesInWindow: controls,
      fullSizeContentView: true,
      fullScreen: false)
    XCTAssertTrue(metrics.extendsIntoTitlebar)
    XCTAssertEqual(metrics.topInset, 38, accuracy: 0.01)
    XCTAssertEqual(metrics.controlRects, [
      NSRect(x: 14, y: 12, width: 14, height: 14),
      NSRect(x: 34, y: 12, width: 14, height: 14),
      NSRect(x: 54, y: 12, width: 14, height: 14),
    ])
  }

  func testWindowChromeMetricsExpandTopInsetWhenControlsExceedContentLayoutInset() {
    let metrics = WindowChromeMetrics.measure(
      contentFrameInWindow: NSRect(x: 8, y: 4, width: 780, height: 580),
      contentLayoutRect: NSRect(x: 8, y: 4, width: 780, height: 552),
      controlFramesInWindow: [NSRect(x: 20, y: 546, width: 14, height: 14)],
      fullSizeContentView: true,
      fullScreen: false)
    XCTAssertTrue(metrics.extendsIntoTitlebar)
    XCTAssertEqual(metrics.topInset, 38, accuracy: 0.01)
    XCTAssertEqual(metrics.controlRects, [NSRect(x: 12, y: 24, width: 14, height: 14)])
  }

  func testWindowChromeMetricsClearInsetsInFullScreenOrStandardTitlebar() {
    let controls = [NSRect(x: 14, y: 734, width: 14, height: 14)]
    let fullScreen = WindowChromeMetrics.measure(
      contentFrameInWindow: NSRect(x: 0, y: 0, width: 1440, height: 900),
      contentLayoutRect: NSRect(x: 0, y: 0, width: 1440, height: 872),
      controlFramesInWindow: controls,
      fullSizeContentView: true,
      fullScreen: true)
    XCTAssertEqual(fullScreen, .empty)

    let standardTitlebar = WindowChromeMetrics.measure(
      contentFrameInWindow: NSRect(x: 0, y: 0, width: 800, height: 600),
      contentLayoutRect: NSRect(x: 0, y: 0, width: 800, height: 600),
      controlFramesInWindow: controls,
      fullSizeContentView: false,
      fullScreen: false)
    XCTAssertEqual(standardTitlebar, .empty)
  }

  func testTitlebarDoubleClickActionHonorsSystemPreferenceAndFullScreen() {
    XCTAssertEqual(TitlebarDoubleClickAction.resolve(preference: "Minimize", fullScreen: false), .minimize)
    XCTAssertEqual(TitlebarDoubleClickAction.resolve(preference: "Maximize", fullScreen: false), .maximize)
    XCTAssertEqual(TitlebarDoubleClickAction.resolve(preference: "None", fullScreen: false), .none)
    XCTAssertEqual(TitlebarDoubleClickAction.resolve(preference: nil, fullScreen: false), .maximize)
    XCTAssertEqual(TitlebarDoubleClickAction.resolve(preference: "Minimize", fullScreen: true), .none)
  }

  func testWindowGeometryClampsToVisibleScreenAndPreservesRestoredSizeAfterInitialPresentation() {
    let visible = NSRect(x: 100, y: 50, width: 1000, height: 700)
    let oversizedOffscreen = NSRect(x: -200, y: 900, width: 1400, height: 900)
    let clamped = WindowGeometry.clampToVisibleFrame(oversizedOffscreen, visible: visible)
    XCTAssertEqual(clamped, NSRect(x: 100, y: 50, width: 1000, height: 700))

    var fresh = WindowGeometry.PresentationState(hasRestoredFrame: false)
    let first = fresh.resolvePresentationChange(
      WindowPresentation(
        title: "Synthetic",
        initialSize: NSSize(width: 900, height: 600),
        minimumSize: NSSize(width: 500, height: 400),
        backgroundArgb: 0xFF102030
      ),
      currentContentSize: NSSize(width: 480, height: 360),
      visibleContentSize: visible.size
    )
    XCTAssertEqual(first.targetContentSize, NSSize(width: 900, height: 600))
    XCTAssertTrue(first.shouldCenter)
    XCTAssertEqual(first.minimumContentSize, NSSize(width: 500, height: 400))

    let themeUpdate = fresh.resolvePresentationChange(
      WindowPresentation(
        title: nil,
        initialSize: NSSize(width: 900, height: 600),
        minimumSize: NSSize(width: 500, height: 400),
        backgroundArgb: 0xFFFFFFFF
      ),
      currentContentSize: NSSize(width: 980, height: 680),
      visibleContentSize: visible.size
    )
    XCTAssertNil(themeUpdate.targetContentSize)
    XCTAssertFalse(themeUpdate.shouldCenter)

    var restored = WindowGeometry.PresentationState(hasRestoredFrame: true)
    let keepRestored = restored.resolvePresentationChange(
      WindowPresentation(
        title: "Synthetic",
        initialSize: NSSize(width: 900, height: 600),
        minimumSize: NSSize(width: 500, height: 400),
        backgroundArgb: nil
      ),
      currentContentSize: NSSize(width: 820, height: 550),
      visibleContentSize: visible.size
    )
    XCTAssertNil(keepRestored.targetContentSize)
    XCTAssertFalse(keepRestored.shouldCenter)
  }

  @MainActor
  func testHeldSecondaryWindowsOrderedIdsAndHideRestorePreservesOSVisibility() {
    let first = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 150),
                         styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: true)
    let second = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 150),
                          styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: true)
    let hidden = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 150),
                          styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: true)
    first.orderBack(nil)
    second.orderBack(nil)

    let open = ["alpha": hidden, "beta": second, "gamma": first]
    let ordered = HeldSecondaryWindows.orderedIds(open: open, orderedWindows: [first, second])
    XCTAssertEqual(ordered, ["gamma", "beta", "alpha"])

    var held = HeldSecondaryWindows()
    held.hide(id: "gamma", window: first)
    held.hide(id: "alpha", window: hidden)
    XCTAssertFalse(first.isVisible)
    XCTAssertFalse(hidden.isVisible)

    held.restore(ids: ["alpha", "gamma"], windowForId: { open[$0] })
    XCTAssertTrue(first.isVisible)
    XCTAssertFalse(hidden.isVisible)
    first.orderOut(nil)
    second.orderOut(nil)
  }

  @MainActor
  func testPromptBeforeHidePreservesOriginalMinimizedStateAndIsolatesRequestAndWindowLifecycles() {
    final class TrackingWindow: NSWindow {
      var mockVisible = false
      var mockMiniaturized = false
      var events: [String] = []

      override var isVisible: Bool { mockVisible }
      override var isMiniaturized: Bool { mockMiniaturized }

      override func orderBack(_ sender: Any?) {
        events.append("orderBack")
        mockVisible = true
      }

      override func orderOut(_ sender: Any?) {
        events.append("orderOut")
        mockVisible = false
      }

      override func miniaturize(_ sender: Any?) {
        events.append("miniaturize")
        mockMiniaturized = true
        mockVisible = false
      }

      override func deminiaturize(_ sender: Any?) {
        events.append("deminiaturize")
        mockMiniaturized = false
        mockVisible = true
      }

      func simulateActivate() {
        if mockMiniaturized { deminiaturize(nil) }
        orderBack(nil)
      }
    }

    let minimized = TrackingWindow(
      contentRect: NSRect(x: 0, y: 0, width: 200, height: 150),
      styleMask: [.titled, .closable, .miniaturizable],
      backing: .buffered,
      defer: true
    )
    minimized.mockMiniaturized = true
    minimized.mockVisible = false

    let activateWindow: (NSWindow) -> Void = { window in
      if window.isMiniaturized { window.deminiaturize(nil) }
      window.orderBack(nil)
    }

    var held = HeldSecondaryWindows()
    held.beginPrompt(requestId: "r1", id: "settings", window: minimized, activate: activateWindow)
    XCTAssertFalse(minimized.isMiniaturized)
    XCTAssertTrue(minimized.isVisible)

    held.finishPrompt(requestId: "wrong", id: "settings", approved: false)
    held.finishPrompt(requestId: "r1", id: "settings", approved: true)
    held.hide(id: "settings", window: minimized)
    XCTAssertFalse(minimized.isVisible)

    minimized.events.removeAll()
    held.restore(ids: ["settings"], windowForId: { $0 == "settings" ? minimized : nil })
    XCTAssertEqual(minimized.events, ["orderBack", "miniaturize"])
    XCTAssertTrue(minimized.isMiniaturized)

    minimized.events.removeAll()
    held.restore(ids: ["settings"], windowForId: { $0 == "settings" ? minimized : nil })
    XCTAssertTrue(minimized.events.isEmpty)

    held.beginPrompt(requestId: "r2", id: "settings", window: minimized, activate: activateWindow)
    XCTAssertTrue(minimized.isVisible)
    XCTAssertFalse(minimized.isMiniaturized)
    held.finishPrompt(requestId: "r2", id: "settings", approved: false)

    held.beginPrompt(requestId: "r3", id: "settings", window: minimized, activate: activateWindow)
    held.finishPrompt(requestId: "r3", id: "settings", approved: true)
    held.hide(id: "settings", window: minimized)
    minimized.events.removeAll()
    held.restore(ids: ["settings"], windowForId: { $0 == "settings" ? minimized : nil })
    XCTAssertEqual(minimized.events, ["orderBack"])
    XCTAssertTrue(minimized.isVisible)
    XCTAssertFalse(minimized.isMiniaturized)

    minimized.mockMiniaturized = true
    minimized.mockVisible = false
    held.beginPrompt(requestId: "r4", id: "settings", window: minimized, activate: activateWindow)
    held.finishPrompt(requestId: "r4", id: "settings", approved: true)
    held.hide(id: "settings", window: minimized)
    held.remove(id: "settings")

    let replacement = TrackingWindow(
      contentRect: NSRect(x: 0, y: 0, width: 200, height: 150),
      styleMask: [.titled, .closable, .miniaturizable],
      backing: .buffered,
      defer: true
    )
    replacement.mockVisible = true
    held.restore(ids: ["settings"], windowForId: { $0 == "settings" ? replacement : nil })
    XCTAssertTrue(replacement.events.isEmpty)
    XCTAssertTrue(replacement.isVisible)
    XCTAssertFalse(replacement.isMiniaturized)
  }
}

final class ClipboardImageTests: XCTestCase {
  @MainActor
  func testH02TIFFRejectsByteAndPixelLimitsBeforeDecoding() throws {
    let board = NSPasteboard(name: .init("keeva-image-test-\(UUID().uuidString)"))
    defer { board.releaseGlobally() }
    let reader = ClipboardImageReader(pasteboard: board)
    let tiff = try syntheticImageData(width: 2, height: 65, type: .tiff)
    board.setData(tiff, forType: .tiff)
    assertImageFailure(reader.readPNG(maxEdgePx: 64, maxBytes: 4096), .tooLarge)
    assertImageFailure(reader.readPNG(maxEdgePx: 65, maxBytes: tiff.count - 1), .tooLarge)
    _ = try imageSuccess(reader.readPNG(maxEdgePx: 65, maxBytes: 4096))
    board.setData(Data([73, 73, 42, 0]), forType: .tiff)
    assertImageFailure(reader.readPNG(maxEdgePx: 64, maxBytes: 4096), .failed)
  }

  @MainActor
  func testH02TIFFConvertsToPNG() throws {
    let board = NSPasteboard(name: .init("keeva-image-test-\(UUID().uuidString)"))
    defer { board.releaseGlobally() }
    board.setData(try syntheticImageData(width: 3, height: 2, type: .tiff), forType: .tiff)
    let png = try imageSuccess(ClipboardImageReader(pasteboard: board)
      .readPNG(maxEdgePx: 64, maxBytes: 4096))
    XCTAssertTrue(png.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]))
    let source = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil))
    let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
    XCTAssertEqual(image.width, 3)
    XCTAssertEqual(image.height, 2)
  }

  @MainActor
  func testH02PNGRejectsByteAndPixelLimitsBeforeDecoding() throws {
    let board = NSPasteboard(name: .init("keeva-image-test-\(UUID().uuidString)"))
    defer { board.releaseGlobally() }
    let reader = ClipboardImageReader(pasteboard: board)
    let png = try syntheticImageData(width: 65, height: 2, type: .png)
    board.setData(png, forType: .png)
    assertImageFailure(reader.readPNG(maxEdgePx: 64, maxBytes: 4096), .tooLarge)
    assertImageFailure(reader.readPNG(maxEdgePx: 65, maxBytes: png.count - 1), .tooLarge)
    assertImageFailure(reader.readPNG(maxEdgePx: 0, maxBytes: 4096), .failed)
    assertImageFailure(reader.readPNG(maxEdgePx: -1, maxBytes: 4096), .failed)
    assertImageFailure(reader.readPNG(maxEdgePx: 65, maxBytes: 0), .failed)
    assertImageFailure(reader.readPNG(maxEdgePx: 65, maxBytes: -1), .failed)
    assertImageFailure(reader.readPasteboardBytes(maxBytes: 0), .failed)
    assertImageFailure(ClipboardImageReader.processPasteboardBytes((png: png, tiff: nil), maxEdgePx: 0, maxBytes: 4096), .failed)
    assertImageFailure(ClipboardImageReader.processPasteboardBytes((png: png, tiff: nil), maxEdgePx: 65, maxBytes: 0), .failed)
    XCTAssertTrue(try imageSuccess(reader.readPNG(maxEdgePx: 65, maxBytes: png.count)) == png)
    board.setData(Data([0, 1, 2, 3]), forType: .png)
    assertImageFailure(reader.readPNG(maxEdgePx: 64, maxBytes: 4096), .failed)
    board.setData(Data([137, 80, 78, 71, 13, 10, 26, 10]), forType: .png)
    assertImageFailure(reader.readPNG(maxEdgePx: 64, maxBytes: 4096), .failed)
  }

  @MainActor
  func testH02PNGIsReturnedWithoutReencoding() throws {
    let board = NSPasteboard(name: .init("keeva-image-test-\(UUID().uuidString)"))
    defer { board.releaseGlobally() }
    let png = try syntheticImageData(width: 3, height: 2, type: .png)
    board.setData(png, forType: .png)
    let result = ClipboardImageReader(pasteboard: board).readPNG(maxEdgePx: 64, maxBytes: 4096)
    let returned = try imageSuccess(result)
    XCTAssertTrue(returned == png, "PNG bytes must remain unchanged")
  }

  @MainActor
  func testH02EmptyAndTextClipboardHaveNoImage() {
    let board = NSPasteboard(name: .init("keeva-image-test-\(UUID().uuidString)"))
    defer { board.releaseGlobally() }
    let reader = ClipboardImageReader(pasteboard: board)
    assertImageFailure(reader.readPNG(maxEdgePx: 64, maxBytes: 4096), .empty)
    board.setString("synthetic text", forType: .string)
    assertImageFailure(reader.readPNG(maxEdgePx: 64, maxBytes: 4096), .empty)
  }
}

private func assertImageFailure<T>(_ result: Result<T, PlatformImageError>,
                                   _ expected: PlatformImageError,
                                   file: StaticString = #filePath, line: UInt = #line) {
  switch result {
  case .success: XCTFail("Expected image failure", file: file, line: line)
  case .failure(let error): XCTAssertEqual(error, expected, file: file, line: line)
  }
}

private func syntheticImage(width: Int, height: Int) throws -> CGImage {
  let bytes = Data(repeating: 127, count: width * height)
  let provider = try XCTUnwrap(CGDataProvider(data: bytes as CFData))
  return try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: 8,
                              bitsPerPixel: 8, bytesPerRow: width,
                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [],
                              provider: provider, decode: nil, shouldInterpolate: false,
                              intent: .defaultIntent))
}

private func syntheticImageData(width: Int, height: Int, type: UTType) throws -> Data {
  let image = try syntheticImage(width: width, height: height)
  let data = NSMutableData()
  let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
  CGImageDestinationAddImage(destination, image, nil)
  XCTAssertTrue(CGImageDestinationFinalize(destination))
  return data as Data
}

private func imageSuccess(_ result: Result<Data, PlatformImageError>,
                          file: StaticString = #filePath, line: UInt = #line) throws -> Data {
  switch result {
  case .success(let data): return data
  case .failure(let error):
    XCTFail("Unexpected image error: \(error.rawValue)", file: file, line: line)
    throw error
  }
}

final class ScreenCaptureTests: XCTestCase {
  func testH03CaptureInterfaceCompilesWithoutRequestingScreenAccess() {
    // Reference the production interface only. Do not invoke it or trigger TCC.
    _ = ScreenCapturer().capture
  }

  func testH04EncodingRejectsByteAndNonpositiveLimits() throws {
    let input = try syntheticImage(width: 3, height: 2)
    assertImageFailure(ScreenCaptureEncoder.encodeGrayscalePNG(cgImage: input, maxEdgePx: 64, maxBytes: 1), .tooLarge)
    assertImageFailure(ScreenCaptureEncoder.encodeGrayscalePNG(cgImage: input, maxEdgePx: 64, maxBytes: 0), .failed)
    assertImageFailure(ScreenCaptureEncoder.encodeGrayscalePNG(cgImage: input, maxEdgePx: 64, maxBytes: -1), .failed)
    assertImageFailure(ScreenCaptureEncoder.encodeGrayscalePNG(cgImage: input, maxEdgePx: 0, maxBytes: 4096), .failed)
    assertImageFailure(ScreenCaptureEncoder.encodeGrayscalePNG(cgImage: input, maxEdgePx: -1, maxBytes: 4096), .failed)
    let png = try imageSuccess(ScreenCaptureEncoder.encodeGrayscalePNG(cgImage: input, maxEdgePx: 64, maxBytes: 4096))
    _ = try imageSuccess(ScreenCaptureEncoder.encodeGrayscalePNG(cgImage: input, maxEdgePx: 64, maxBytes: png.count))
    assertImageFailure(ScreenCaptureEncoder.encodeGrayscalePNG(cgImage: input, maxEdgePx: 64, maxBytes: png.count - 1), .tooLarge)

    for (edge, bytes) in [(0, 4096), (-1, 4096), (64, 0), (64, -1)] {
      let done = expectation(description: "Nonpositive screen capture bound fails without TCC")
      var outcome: Result<Data, PlatformImageError>?
      ScreenCapturer().capture(displayID: nil, excludeSelf: true, maxEdgePx: edge, maxBytes: bytes) { result in
        outcome = result
        done.fulfill()
      }
      wait(for: [done], timeout: 2)
      assertImageFailure(try XCTUnwrap(outcome), .failed)
    }
  }

  func testH04ScalingPreservesAspectRatioWithoutEnlarging() throws {
    for (width, height, edge, expectedWidth, expectedHeight) in [
      (12, 6, 4, 4, 2), (6, 12, 4, 2, 4), (3, 2, 64, 3, 2), (13, 7, 4, 4, 2),
      (5, 13, 4, 1, 4), (3000, 1000, 1000, 1000, 333),
    ] {
      let input = try syntheticImage(width: width, height: height)
      let png = try imageSuccess(ScreenCaptureEncoder.encodeGrayscalePNG(
        cgImage: input, maxEdgePx: edge, maxBytes: 4096))
      let source = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil))
      let output = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
      XCTAssertEqual(output.width, expectedWidth)
      XCTAssertEqual(output.height, expectedHeight)
    }
  }

  func testH04GrayscalePNGPreservesDirectionAndPaddedInputStride() throws {
    let bytes = Data([
      0, 0, 0, 255, 255, 0, 0, 255, 255, 255, 255, 255, 17, 33, 55, 99,
      255, 255, 255, 255, 0, 0, 255, 255, 0, 0, 0, 255, 17, 33, 55, 99,
    ])
    let provider = try XCTUnwrap(CGDataProvider(data: bytes as CFData))
    let input = try XCTUnwrap(CGImage(width: 3, height: 2, bitsPerComponent: 8,
      bitsPerPixel: 32, bytesPerRow: 16, space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
      provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    let png = try imageSuccess(ScreenCaptureEncoder.encodeGrayscalePNG(
      cgImage: input, maxEdgePx: 64, maxBytes: 4096))
    let source = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil))
    let output = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
    XCTAssertEqual(output.width, 3)
    XCTAssertEqual(output.height, 2)
    XCTAssertEqual(output.bitsPerComponent, 8)
    XCTAssertEqual(output.bitsPerPixel, 8)
    XCTAssertEqual(output.colorSpace?.model, .monochrome)
    let decoded = try XCTUnwrap(output.dataProvider?.data)
    let pixels = try XCTUnwrap(CFDataGetBytePtr(decoded))
    XCTAssertEqual(pixels[0], 0)
    XCTAssertEqual(pixels[2], 255)
    XCTAssertEqual(pixels[output.bytesPerRow], 255)
    XCTAssertEqual(pixels[output.bytesPerRow + 2], 0)
    XCTAssertGreaterThan(pixels[1], 0)
    XCTAssertLessThan(pixels[1], 255)
  }

  func testH03ScreenCaptureErrorsPreserveSystemFacts() {
    // Values come from SCError.h. This test never requests screen access.
    XCTAssertEqual(ScreenCaptureErrorMapper.map(NSError(domain: SCStreamErrorDomain, code: -3801)), .permissionDenied)
    XCTAssertEqual(ScreenCaptureErrorMapper.map(NSError(domain: SCStreamErrorDomain, code: -3814)), .unavailable)
    XCTAssertEqual(ScreenCaptureErrorMapper.map(NSError(domain: SCStreamErrorDomain, code: -3815)), .unavailable)
    XCTAssertEqual(ScreenCaptureErrorMapper.map(NSError(domain: SCStreamErrorDomain, code: -3817)), .cancelled)
    XCTAssertEqual(ScreenCaptureErrorMapper.map(NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)), .cancelled)
    XCTAssertEqual(ScreenCaptureErrorMapper.map(NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)), .cancelled)
    XCTAssertEqual(ScreenCaptureErrorMapper.map(NSError(domain: SCStreamErrorDomain, code: -3811)), .failed)
    XCTAssertEqual(ScreenCaptureErrorMapper.map(NSError(domain: "synthetic.other", code: -3801)), .failed)
  }
}
