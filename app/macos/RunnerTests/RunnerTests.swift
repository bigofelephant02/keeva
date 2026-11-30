import Darwin
import Foundation
import LocalAuthentication
import Security
import XCTest

final class RunnerTests: XCTestCase {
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

  func testNewFileGrantNeverCreatesAnEmptyDestination() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let destination = directory.appendingPathComponent("synthetic.bin")
    let files = ScopedFiles()
    let first = try files.selectNewFile(destination)
    XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    try files.stageNewFile(first, bytes: Data([1, 2]))
    XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    files.discardNewFile(first)
    XCTAssertThrowsError(try files.publishNewFile(first))
    XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))

    let second = try files.selectNewFile(destination)
    try files.stageNewFile(second, bytes: Data([1, 2]))
    try files.publishNewFile(second)
    XCTAssertEqual(try Data(contentsOf: destination), Data([1, 2]))
  }

  func testNewFilePublicationPreservesCompetingDestination() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let destination = directory.appendingPathComponent("synthetic.bin")
    let files = ScopedFiles()
    let output = try files.selectNewFile(destination)
    try files.stageNewFile(output, bytes: Data([1]))
    try Data([2]).write(to: destination)
    XCTAssertThrowsError(try files.publishNewFile(output)) {
      XCTAssertEqual($0 as? NewFileError, .alreadyExists)
    }
    files.discardNewFile(output)
    XCTAssertEqual(try Data(contentsOf: destination), Data([2]))
    XCTAssertThrowsError(try files.selectNewFile(destination))
  }

  func testIdentityAndReadUseTheSameOpenedFileAfterPathIsReplaced() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let source = directory.appendingPathComponent("sample.txt")
    try Data([1]).write(to: source)
    let files = ScopedFiles()
    let reference = try files.createReference(to: source)
    let lease = try files.beginAccess(reference.data)
    defer { try? files.endAccess(lease) }
    let fd = try files.openFd(lease: lease, mode: .read)
    defer { Darwin.close(fd) }
    let original = try XCTUnwrap(ScopedFiles.identity(of: fd))
    try Data([2]).write(to: source, options: .atomic)
    XCTAssertEqual(try ScopedFiles.identity(of: fd), original)
    var byte: UInt8 = 0
    XCTAssertEqual(Darwin.read(fd, &byte, 1), 1)
    XCTAssertEqual(byte, 1)
    let other = try files.openFd(lease: lease, mode: .read)
    defer { Darwin.close(other) }
    XCTAssertNotEqual(try ScopedFiles.identity(of: other), original)
  }

  func testEndedLeaseCannotBeOpenedOrEndedAgain() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try Data([3]).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    let files = ScopedFiles()
    let ref = try files.createReference(to: file)
    XCTAssertEqual(try files.resolve(ref.data).url.standardizedFileURL, file.standardizedFileURL)
    let first = try files.beginAccess(ref.data)
    let second = try files.beginAccess(ref.data)
    try files.endAccess(first)
    XCTAssertThrowsError(try files.openFd(lease: first, mode: .read))
    XCTAssertThrowsError(try files.endAccess(first))
    let fd = try files.openFd(lease: second, mode: .read)
    defer { Darwin.close(fd) }
    XCTAssertNotNil(try ScopedFiles.identity(of: fd))
    try files.endAccess(second)
  }

  func testDiscardingAnEarlierDropPreservesItsReplacement() throws {
    let firstURL = URL(fileURLWithPath: "/tmp/synthetic-A")
    let secondURL = URL(fileURLWithPath: "/tmp/synthetic-B")
    var drops = DroppedFileHandles()
    let first = drops.receive(firstURL)
    let second = drops.receive(secondURL)
    drops.discard(first)
    XCTAssertThrowsError(try drops.take(first))
    XCTAssertEqual(try drops.take(second), secondURL)
    XCTAssertThrowsError(try drops.take(second))
    let last = drops.receive(firstURL)
    drops.discard(last)
    XCTAssertThrowsError(try drops.take(last))
  }

  func testClosingChannelCancelsProtectedReadsAndStillAllowsCleanup() async throws {
    let store = SecureStore(service: "tech.taicheng.keelune.contracts." + UUID().uuidString)
    store.cancelAuthentication()
    do {
      _ = try await store.get("absent")
      XCTFail("A closing store must reject new protected reads")
    } catch {
      XCTAssertEqual(error as? SecureStore.Failure, .cancelled)
    }
    XCTAssertThrowsError(try store.delete("absent")) {
      XCTAssertEqual($0 as? SecureStore.Failure, .notFound)
    }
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
        _ = try await store.get(account)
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
      _ = try await store.get("absent")
      XCTFail("A missing account must not return protected data")
    } catch {
      XCTAssertEqual(error as? SecureStore.Failure, .notFound)
    }
    XCTAssertThrowsError(try store.delete("absent")) {
      XCTAssertEqual($0 as? SecureStore.Failure, .notFound)
    }
    XCTAssertThrowsError(try SecureStore.accounts(status: errSecMissingEntitlement, items: nil)) {
      XCTAssertEqual($0 as? SecureStore.Failure, .unavailable)
    }
    XCTAssertEqual(SecureStore.Failure(errSecUserCanceled), .cancelled)
    XCTAssertEqual(SecureStore.Failure(errSecAuthFailed), .failed)
  }
}
