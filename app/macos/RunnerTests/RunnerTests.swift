import Darwin
import Foundation
import LocalAuthentication
import Security
import XCTest

final class RunnerTests: XCTestCase {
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
        XCTAssertEqual($0 as? FileOperationError, .notFound)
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
        XCTAssertEqual($0 as? FileOperationError, .notFound)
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
        XCTAssertEqual($0 as? FileOperationError, .alreadyExists)
      }
      XCTAssertEqual(try Data(contentsOf: destination), Data([2]))
      XCTAssertThrowsError(try files.selectNewFile(destination)) {
        XCTAssertEqual($0 as? FileOperationError, .alreadyExists)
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
        XCTAssertEqual($0 as? FileOperationError, .notFound)
      }
      XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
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
        XCTAssertEqual($0 as? FileOperationError, .tooLarge)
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
        XCTAssertEqual($0 as? FileOperationError, .invalidReference)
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
        XCTAssertEqual($0 as? FileOperationError, .permissionDenied)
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
        XCTAssertEqual($0 as? FileOperationError, .permissionDenied)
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
        let failure = $0 as? FileOperationError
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
        let failure = $0 as? FileOperationError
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
        XCTAssertEqual($0 as? FileOperationError, .invalidReference)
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

  func testClosingChannelCancelsProtectedReadsAndStillAllowsCleanup() async throws {
    let store = SecureStore(service: "tech.taicheng.keelune.contracts." + UUID().uuidString)
    store.cancelAuthentication()
    do {
      _ = try await store.get("absent", prompt: "Synthetic contract read")
      XCTFail("A closing store must reject new protected reads")
    } catch {
      XCTAssertEqual(error as? SecureStore.Failure, .cancelled)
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
        XCTAssertEqual(error as? SecureStore.Failure, .cancelled)
      }
    }
    await fulfillment(of: [started], timeout: 3)
    let before = await XCTWaiter.fulfillment(of: [returnedBeforeClose], timeout: 1)
    XCTAssertEqual(before, .timedOut, "The protected read must be pending at shutdown")
    store.cancelAuthentication()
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

  func testPutRejectsAnUnknownAccessPolicyWithoutFallingBack() async throws {
    let store = SecureStore(service: "tech.taicheng.keelune.contracts." + UUID().uuidString)
    do {
      try await store.put("unknown-policy", Data([7]), policy: "not-a-policy")
      XCTFail("An unknown policy must not be replaced by a platform default")
    } catch {
      XCTAssertEqual(error as? SecureStore.Failure, .unavailable)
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
      XCTAssertEqual(error as? SecureStore.Failure, .notFound)
    }
    try store.delete("absent")
    XCTAssertThrowsError(try SecureStore.accounts(status: errSecMissingEntitlement, items: nil)) {
      XCTAssertEqual($0 as? SecureStore.Failure, .unavailable)
    }
    XCTAssertEqual(SecureStore.Failure(errSecUserCanceled), .cancelled)
    XCTAssertEqual(SecureStore.Failure(errSecAuthFailed), .failed)
  }
}
