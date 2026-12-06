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

private final class TestMenuWindow: MenuWindow {
  var shown = true
  override var isVisible: Bool { shown }
}

final class RunnerTests: XCTestCase {
  @MainActor
  func testStatusBarIconHasMenuBarSizeAndUsesSystemTint() {
    let icon = MenuWindow.statusBarIcon()
    XCTAssertEqual(icon.size, NSSize(width: 18, height: 18))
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

  @MainActor
  func testBackgroundChildCanDisableResidentActionsUntilItLeavesOrAcceptsThem() {
    let first = TestMenuWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
    let second = TestMenuWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
    let windows = [first, second]
    first.menuReferences = ["lock": "first-reference"]
    XCTAssertFalse(MenuWindow.permitsStatusAction("lock", in: windows))
    second.menuReferences = ["lock": "second-reference"]
    XCTAssertTrue(MenuWindow.permitsStatusAction("lock", in: windows))
    first.menuReferences = [:]
    XCTAssertFalse(MenuWindow.permitsStatusAction("lock", in: windows))
    first.shown = false
    XCTAssertTrue(MenuWindow.permitsStatusAction("lock", in: windows))
  }

  func testMainMenuExposesTheApprovedCommandsAndShortcuts() throws {
    let runner = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    let document = try XMLDocument(contentsOf: runner.appendingPathComponent("Runner/Base.lproj/MainMenu.xib"))
    let menus = try XCTUnwrap(document.nodes(forXPath: "//menu[@systemMenu='main']/items/menuItem/menu") as? [XMLElement])
    XCTAssertEqual(menus.map { $0.attribute(forName: "title")?.stringValue }, ["Keelune", "文件", "编辑", "显示", "窗口"])
    XCTAssertTrue(try document.nodes(forXPath: "//menu[@systemMenu='services']").isEmpty)
    let file = try XCTUnwrap(menus.first { $0.attribute(forName: "title")?.stringValue == "文件" })
    let items = try XCTUnwrap(file.nodes(forXPath: "items/menuItem[@title]") as? [XMLElement])
    XCTAssertEqual(items.map { $0.attribute(forName: "title")?.stringValue },
                   ["新建条目", "保存", "新建密码库…", "打开密码库…", "当前密码库设置…", "锁定密码库", "关闭窗口"])
    XCTAssertEqual(items.map { $0.attribute(forName: "keyEquivalent")?.stringValue ?? "" },
                   ["n", "s", "N", "o", "", "l", "w"])
    let edit = try XCTUnwrap(menus.first { $0.attribute(forName: "title")?.stringValue == "编辑" })
    let editItems = try XCTUnwrap(edit.nodes(forXPath: "items/menuItem[@title]") as? [XMLElement])
    XCTAssertEqual(editItems.map { $0.attribute(forName: "title")?.stringValue },
                   ["撤销", "重做", "剪切", "拷贝", "粘贴", "删除", "全选", "编辑条目", "移入回收站", "搜索密码库…"])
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
  }

  func testSettingsWindowRestoresUserSizeAndPosition() {
    let frame = NSRect(x: -1150, y: 40, width: 920, height: 704)
    let visible = NSRect(x: -1280, y: 0, width: 1280, height: 800)
    XCTAssertEqual(SettingsWindowGeometry.fittedFrame(frame, contentSize: NSSize(width: 920, height: 680),
                                                       visible: visible, restoring: true), frame)
  }

  func testSettingsWindowMigratesOldFixedSizeAtSavedTopLeft() {
    let frame = NSRect(x: 80, y: 340, width: 640, height: 344)
    let visible = NSRect(x: 0, y: 0, width: 1440, height: 900)
    let migrated = SettingsWindowGeometry.fittedFrame(frame, contentSize: NSSize(width: 640, height: 320),
                                                      visible: visible, restoring: true)
    XCTAssertEqual(migrated, NSRect(x: 80, y: 80, width: 780, height: 604))
  }

  func testSettingsWindowFitsSmallScreenAfterDisplayDisconnects() {
    let frame = NSRect(x: -1180, y: 400, width: 990, height: 650)
    let visible = NSRect(x: 0, y: 45, width: 600, height: 410)
    XCTAssertEqual(SettingsWindowGeometry.fittedFrame(frame, contentSize: NSSize(width: 990, height: 626),
                                                       visible: visible, restoring: false), visible)
  }

  func testSettingsWindowEnforcesMinimumAfterScreenGrows() {
    let frame = NSRect(x: 0, y: 200, width: 600, height: 410)
    let visible = NSRect(x: 0, y: 0, width: 1440, height: 900)
    let expanded = SettingsWindowGeometry.fittedFrame(frame, contentSize: NSSize(width: 600, height: 386),
                                                      visible: visible, restoring: false)
    XCTAssertEqual(expanded, NSRect(x: 0, y: 126, width: 640, height: 484))
  }

  func testSettingsWindowFullSizeContentViewGeometry() {
    let visible = NSRect(x: 0, y: 0, width: 1440, height: 900)
    let restored = NSRect(x: 120, y: 140, width: 820, height: 610)
    XCTAssertEqual(
      SettingsWindowGeometry.fittedFrame(restored, contentSize: restored.size, visible: visible, restoring: true),
      restored)

    let legacyFixed = NSRect(x: 80, y: 340, width: 640, height: 348)
    XCTAssertEqual(
      SettingsWindowGeometry.fittedFrame(legacyFixed, contentSize: legacyFixed.size, visible: visible, restoring: true),
      NSRect(x: 80, y: 108, width: 780, height: 580))

    let tooSmall = NSRect(x: 0, y: 200, width: 580, height: 400)
    XCTAssertEqual(
      SettingsWindowGeometry.fittedFrame(tooSmall, contentSize: tooSmall.size, visible: visible, restoring: false),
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

  func testProgrammaticTerminationWaitsForTheActiveCloseReceipt() throws {
    var requests = AppCloseRequests()
    let active = try XCTUnwrap(requests.begin())
    XCTAssertNil(requests.begin())
    XCTAssertFalse(requests.requestTermination())
    XCTAssertFalse(requests.requestTermination())
    XCTAssertNil(requests.finish(UUID()))
    XCTAssertEqual(requests.finish(active), true)
    XCTAssertNil(requests.finish(active))

    let next = try XCTUnwrap(requests.begin())
    XCTAssertEqual(requests.finish(next), false)
    XCTAssertTrue(requests.requestTermination())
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

  func testNewFileGrantCreatesNothingUntilItIsConsumed() throws {
    try withSyntheticDirectory { directory in
      let destination = directory.appendingPathComponent("synthetic.bin")
      let files = ScopedFiles()
      let first = try files.selectNewFile(destination)
      XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
      files.discardSaveGrant(first)
      XCTAssertThrowsError(try files.writeNewFile(first, bytes: Data([1, 2]))) {
        XCTAssertEqual(($0 as? FileOperationError)?.kind, .notFound)
      }
      XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))

      let second = try files.selectNewFile(destination)
      let created = try files.writeNewFile(second, bytes: Data([1, 2]))
      let result = try files.readFile(created.reference.data, maxBytes: 2)
      XCTAssertEqual(result.bytes, Data([1, 2]))
      XCTAssertNotNil(created.identity)
      XCTAssertEqual(result.identity, created.identity)
      XCTAssertEqual(created.reference.url, destination)
      XCTAssertThrowsError(try files.writeNewFile(second, bytes: Data([3]))) {
        XCTAssertEqual(($0 as? FileOperationError)?.kind, .notFound)
      }
    }
  }

  func testNewFilePublicationPreservesCompetingDestination() throws {
    try withSyntheticDirectory { directory in
      let destination = directory.appendingPathComponent("synthetic.bin")
      let files = ScopedFiles()
      let grant = try files.selectNewFile(destination)
      try Data([2]).write(to: destination)
      XCTAssertThrowsError(try files.writeNewFile(grant, bytes: Data([1]))) {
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
      XCTAssertThrowsError(try files.writeNewFile(grant, bytes: Data([1]))) {
        let failure = $0 as? FileOperationError
        XCTAssertEqual(failure?.kind, .notFound)
        XCTAssertEqual(failure?.systemError, PlatformSystemErrorDetail(domain: .posix, code: ENOENT))
      }
      XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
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
      var drops = DroppedFileHandles()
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

  private func withSyntheticDirectory(_ body: (URL) throws -> Void) throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    try body(directory)
  }

  func testHidingWindowAllowsAnotherProtectedReadAfterCancellation() async throws {
    let store = SecureStore(service: "tech.taicheng.keelune.contracts." + UUID().uuidString)
    store.cancelAuthentication()
    do {
      _ = try await store.get("absent", prompt: "Synthetic contract read")
      XCTFail("The synthetic account must be absent")
    } catch {
      XCTAssertEqual((error as? SecureStore.Failure)?.kind, .notFound)
    }
  }

  func testClosingChannelCancelsProtectedReadsAndStillAllowsCleanup() async throws {
    let store = SecureStore(service: "tech.taicheng.keelune.contracts." + UUID().uuidString)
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
    guard LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else {
      throw XCTSkip("This contract requires a Mac with enrolled biometrics")
    }
    let store = SecureStore(service: "tech.taicheng.keelune.contracts." + UUID().uuidString)
    let account = "pending-read"
    try await store.put(account, Data([7]), policy: "biometryCurrentSet")
    addTeardownBlock {
      try store.delete(account)
      XCTAssertEqual(try store.list(), [], "The synthetic item must be removed after closing")
    }

    let started = expectation(description: "The protected read started")
    let returnedBeforeClose = XCTestExpectation(description: "The read returned before closing")
    let finished = expectation(description: "Closing must complete the pending read")
    Task.detached {
      started.fulfill()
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
    let before = await XCTWaiter.fulfillment(of: [returnedBeforeClose], timeout: 1)
    XCTAssertEqual(before, .timedOut, "The protected read must be pending at shutdown")
    store.cancelAuthentication(closingStore: true)
    await fulfillment(of: [finished], timeout: 3)
  }

  func testListingAndDeletingAnAccountAreScopedToItsService() throws {
    let service = "tech.taicheng.keelune.contracts." + UUID().uuidString
    let store = SecureStore(service: service)
    let other = SecureStore(service: service + ".other")
    let account = "synthetic"
    let item: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecUseDataProtectionKeychain as String: true,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecValueData as String: Data([7]),
    ]
    XCTAssertEqual(SecItemAdd(item as CFDictionary, nil), errSecSuccess)
    defer { try? store.delete(account) }
    XCTAssertEqual(try store.list(), [account])
    XCTAssertEqual(try other.list(), [])
    try store.delete(account)
    XCTAssertEqual(try store.list(), [])
  }

  func testPuttingDuplicateAccountRecreatesItWithTheRequestedAccessPolicy() async throws {
    let service = "tech.taicheng.keelune.contracts." + UUID().uuidString
    let store = SecureStore(service: service)
    let account = "synthetic-duplicate"
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecUseDataProtectionKeychain as String: true,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ]
    var old = query
    old[kSecValueData as String] = Data([1])
    XCTAssertEqual(SecItemAdd(old as CFDictionary, nil), errSecSuccess)
    defer { try? store.delete(account) }

    try await store.put(account, Data([2]), policy: "biometryCurrentSet")
    // A protected account need not be enumerable without interaction.
    let context = LAContext()
    context.interactionNotAllowed = true
    var read = query
    read[kSecUseAuthenticationContext as String] = context
    read[kSecReturnData as String] = true
    var data: CFTypeRef?
    let biometricsAvailable = LAContext().canEvaluatePolicy(
      .deviceOwnerAuthenticationWithBiometrics, error: nil)
    let status = SecItemCopyMatching(read as CFDictionary, &data)
    if biometricsAvailable {
      XCTAssertEqual(status, errSecInteractionNotAllowed)
    } else {
      XCTAssertTrue(status == errSecInteractionNotAllowed || status == errSecAuthFailed,
                    "Unexpected Keychain status: \(status)")
    }
    XCTAssertNil(data)
  }

  func testSilentKeychainReadReportsInteractionRequiredWithoutOpeningAuthentication() async {
    let store = SecureStore(service: "tech.taicheng.keelune.contracts." + UUID().uuidString)
    let context = SilentReadContext()
    context.interactionNotAllowed = true
    do {
      try await store.perform("", using: context) { errSecInteractionNotAllowed }
      XCTFail("A silent read must report the original Keychain refusal")
    } catch {
      XCTAssertEqual(error as? SecureStore.Failure, SecureStore.Failure(errSecInteractionNotAllowed))
      XCTAssertTrue(context.interactionNotAllowed)
    }
  }

  func testDeviceUnlockedPolicyUpdatesTheSameLocalKeychainItem() async throws {
    let service = "tech.taicheng.keelune.contracts." + UUID().uuidString
    let store = SecureStore(service: service)
    let account = "synthetic-device-only"
    defer { try? store.delete(account) }
    func persistentReference() throws -> Data {
      let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: service,
        kSecAttrAccount as String: account,
        kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        kSecAttrSynchronizable as String: false,
        kSecUseDataProtectionKeychain as String: true,
        kSecReturnPersistentRef as String: true,
      ]
      var result: CFTypeRef?
      XCTAssertEqual(SecItemCopyMatching(query as CFDictionary, &result), errSecSuccess)
      return try XCTUnwrap(result as? Data)
    }
    try await store.put(account, Data([1]), policy: "whenUnlockedThisDeviceOnly")
    let original = try persistentReference()
    try await store.put(account, Data([2]), policy: "whenUnlockedThisDeviceOnly")
    XCTAssertTrue(try persistentReference() == original)
    let updated = try await store.get(account, prompt: "Synthetic contract read")
    XCTAssertTrue(updated == Data([2]))
  }

  func testPutRejectsAnUnknownAccessPolicyWithoutFallingBack() async throws {
    let store = SecureStore(service: "tech.taicheng.keelune.contracts." + UUID().uuidString)
    do {
      try await store.put("unknown-policy", Data([7]), policy: "not-a-policy")
      XCTFail("An unknown policy must not be replaced by a platform default")
    } catch {
      XCTAssertEqual((error as? SecureStore.Failure)?.kind, .unavailable)
    }
    XCTAssertEqual(try store.list(), [], "A rejected policy must not write an item")
  }

  func testKeychainListAndDeleteDistinguishMissingFromSystemErrors() async throws {
    let store = SecureStore(service: "tech.taicheng.keelune.contracts." + UUID().uuidString)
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
    // control maxY in window = 560, contentFrame maxY = 584 -> top-left y = 24, height = 14 -> bottom = 38 > 32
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
}

final class ClipboardImageTests: XCTestCase {
  @MainActor
  func testH02TIFFRejectsByteAndPixelLimitsBeforeDecoding() throws {
    let board = NSPasteboard(name: .init("keelune-image-test-\(UUID().uuidString)"))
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
    let board = NSPasteboard(name: .init("keelune-image-test-\(UUID().uuidString)"))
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
    let board = NSPasteboard(name: .init("keelune-image-test-\(UUID().uuidString)"))
    defer { board.releaseGlobally() }
    let reader = ClipboardImageReader(pasteboard: board)
    let png = try syntheticImageData(width: 65, height: 2, type: .png)
    board.setData(png, forType: .png)
    assertImageFailure(reader.readPNG(maxEdgePx: 64, maxBytes: 4096), .tooLarge)
    assertImageFailure(reader.readPNG(maxEdgePx: 65, maxBytes: png.count - 1), .tooLarge)
    assertImageFailure(reader.readPNG(maxEdgePx: 0, maxBytes: 4096), .tooLarge)
    assertImageFailure(reader.readPNG(maxEdgePx: 65, maxBytes: 0), .tooLarge)
    XCTAssertTrue(try imageSuccess(reader.readPNG(maxEdgePx: 65, maxBytes: png.count)) == png)
    board.setData(Data([0, 1, 2, 3]), forType: .png)
    assertImageFailure(reader.readPNG(maxEdgePx: 64, maxBytes: 4096), .failed)
    board.setData(Data([137, 80, 78, 71, 13, 10, 26, 10]), forType: .png)
    assertImageFailure(reader.readPNG(maxEdgePx: 64, maxBytes: 4096), .failed)
  }

  @MainActor
  func testH02PNGIsReturnedWithoutReencoding() throws {
    let board = NSPasteboard(name: .init("keelune-image-test-\(UUID().uuidString)"))
    defer { board.releaseGlobally() }
    let png = try syntheticImageData(width: 3, height: 2, type: .png)
    board.setData(png, forType: .png)
    let result = ClipboardImageReader(pasteboard: board).readPNG(maxEdgePx: 64, maxBytes: 4096)
    let returned = try imageSuccess(result)
    XCTAssertTrue(returned == png, "PNG bytes must remain unchanged")
  }

  @MainActor
  func testH02EmptyAndTextClipboardHaveNoImage() {
    let board = NSPasteboard(name: .init("keelune-image-test-\(UUID().uuidString)"))
    defer { board.releaseGlobally() }
    let reader = ClipboardImageReader(pasteboard: board)
    assertImageFailure(reader.readPNG(maxEdgePx: 64, maxBytes: 4096), .empty)
    board.setString("synthetic text", forType: .string)
    assertImageFailure(reader.readPNG(maxEdgePx: 64, maxBytes: 4096), .empty)
  }
}

private func assertImageFailure(_ result: Result<Data, PlatformImageError>,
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
    assertImageFailure(ScreenCaptureEncoder.encodeGrayscalePNG(cgImage: input, maxEdgePx: 64, maxBytes: 0), .tooLarge)
    assertImageFailure(ScreenCaptureEncoder.encodeGrayscalePNG(cgImage: input, maxEdgePx: 64, maxBytes: -1), .tooLarge)
    assertImageFailure(ScreenCaptureEncoder.encodeGrayscalePNG(cgImage: input, maxEdgePx: 0, maxBytes: 4096), .tooLarge)
    assertImageFailure(ScreenCaptureEncoder.encodeGrayscalePNG(cgImage: input, maxEdgePx: -1, maxBytes: 4096), .tooLarge)
    let png = try imageSuccess(ScreenCaptureEncoder.encodeGrayscalePNG(cgImage: input, maxEdgePx: 64, maxBytes: 4096))
    _ = try imageSuccess(ScreenCaptureEncoder.encodeGrayscalePNG(cgImage: input, maxEdgePx: 64, maxBytes: png.count))
    assertImageFailure(ScreenCaptureEncoder.encodeGrayscalePNG(cgImage: input, maxEdgePx: 64, maxBytes: png.count - 1), .tooLarge)
  }

  func testH04ScalingPreservesAspectRatioWithoutEnlarging() throws {
    for (width, height, edge, expectedWidth, expectedHeight) in [
      (12, 6, 4, 4, 2), (6, 12, 4, 2, 4), (3, 2, 64, 3, 2), (13, 7, 4, 4, 2),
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
