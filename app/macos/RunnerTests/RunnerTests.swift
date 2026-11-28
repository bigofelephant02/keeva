import Darwin
import Foundation
import Security
import XCTest

final class RunnerTests: XCTestCase {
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

  func testClosingChannelCancelsProtectedReadsAndStillAllowsCleanup() throws {
    let store = SecureStore(service: "tech.taicheng.keelune.contracts." + UUID().uuidString)
    store.cancelAuthentication()
    XCTAssertThrowsError(try store.get("absent")) {
      XCTAssertEqual($0 as? SecureStore.Failure, .cancelled)
    }
    XCTAssertThrowsError(try store.delete("absent")) {
      XCTAssertEqual($0 as? SecureStore.Failure, .notFound)
    }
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

  func testKeychainListAndDeleteDistinguishMissingFromSystemErrors() throws {
    let store = SecureStore(service: "tech.taicheng.keelune.contracts." + UUID().uuidString)
    XCTAssertEqual(try store.list(), [])
    XCTAssertThrowsError(try store.get("absent")) {
      XCTAssertEqual($0 as? SecureStore.Failure, .notFound)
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
