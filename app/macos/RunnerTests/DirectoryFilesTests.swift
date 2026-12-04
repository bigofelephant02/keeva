import Darwin
import Foundation
import XCTest

final class DirectoryFilesTests: XCTestCase {
  private let manager = FileManager.default

  private func fixtureDirectory() throws -> URL {
    let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try manager.createDirectory(at: directory, withIntermediateDirectories: false)
    addTeardownBlock { try FileManager.default.removeItem(at: directory) }
    return directory
  }

  func testOnlyExecutableRegularFilesWithinBundledHelpersResolve() throws {
    let directory = try fixtureDirectory()
    let application = directory.appendingPathComponent("Synthetic.app")
    let contents = application.appendingPathComponent("Contents")
    let helpers = contents.appendingPathComponent("Helpers")
    try manager.createDirectory(at: helpers, withIntermediateDirectories: true)
    let info = ["CFBundleIdentifier": "tech.taicheng.keelune.synthetic", "CFBundlePackageType": "APPL"]
    let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
    try plist.write(to: contents.appendingPathComponent("Info.plist"))
    let bundle = try XCTUnwrap(Bundle(url: application))
    let helper = helpers.appendingPathComponent("synthetic-helper")
    try Data([0]).write(to: helper)
    XCTAssertEqual(chmod(helper.path, 0o700), 0)
    XCTAssertEqual(try DirectoryFiles.executable(named: "synthetic-helper", in: bundle), helper.path)
    XCTAssertEqual(chmod(helper.path, 0o600), 0)
    XCTAssertThrowsError(try DirectoryFiles.executable(named: "synthetic-helper", in: bundle))
    XCTAssertThrowsError(try DirectoryFiles.executable(named: "..", in: bundle))
    XCTAssertThrowsError(try DirectoryFiles.executable(named: "../Info.plist", in: bundle))
    XCTAssertThrowsError(try DirectoryFiles.executable(named: "missing", in: bundle))
    let outside = directory.appendingPathComponent("outside")
    try manager.createDirectory(at: outside, withIntermediateDirectories: false)
    let external = outside.appendingPathComponent("executable")
    try Data([1]).write(to: external)
    XCTAssertEqual(chmod(external.path, 0o700), 0)
    try manager.createSymbolicLink(at: helpers.appendingPathComponent("link"), withDestinationURL: external)
    XCTAssertThrowsError(try DirectoryFiles.executable(named: "link", in: bundle))
    try manager.moveItem(at: helpers, to: contents.appendingPathComponent("original"))
    try manager.createSymbolicLink(at: helpers, withDestinationURL: outside)
    XCTAssertThrowsError(try DirectoryFiles.executable(named: "executable", in: bundle))
  }

  func testDirectoryOperationsRejectTraversalLinksAndWrongBookmarks() throws {
    let root = try fixtureDirectory()
    let directory = root.appendingPathComponent("selected")
    try manager.createDirectory(at: directory, withIntermediateDirectories: false)
    let outside = root.appendingPathComponent("outside")
    try Data([1]).write(to: outside)
    let link = directory.appendingPathComponent("link")
    try manager.createSymbolicLink(at: link, withDestinationURL: outside)
    let ref = try DirectoryFiles.bookmark(for: directory)
    for name in ["", ".", "..", "../outside", "nested/file", "part\\other", "nul\0suffix", "link"] {
      XCTAssertThrowsError(try DirectoryFiles.write(ref, fileName: name, bytes: Data([2]))) {
        XCTAssertEqual(($0 as? FileOperationError)?.kind, .invalidReference)
      }
      XCTAssertThrowsError(try DirectoryFiles.delete(ref, fileName: name)) {
        XCTAssertEqual(($0 as? FileOperationError)?.kind, .invalidReference)
      }
    }
    XCTAssertThrowsError(try DirectoryFiles.bookmark(for: outside))
    let directoryLink = root.appendingPathComponent("linked-directory")
    try manager.createSymbolicLink(at: directoryLink, withDestinationURL: directory)
    XCTAssertThrowsError(try DirectoryFiles.bookmark(for: directoryLink))
    let fileReference = try ScopedFiles().createReference(to: outside).data
    XCTAssertThrowsError(try DirectoryFiles.delete(fileReference, fileName: "outside"))
    XCTAssertThrowsError(try DirectoryFiles.write(ref, fileName: "large", bytes: Data(count: 32 * 1024 * 1024 + 1))) {
      XCTAssertEqual(($0 as? FileOperationError)?.kind, .tooLarge)
    }
    XCTAssertThrowsError(try DirectoryFiles.delete(ref, fileName: "missing")) {
      XCTAssertEqual(($0 as? FileOperationError)?.kind, .notFound)
    }
    XCTAssertEqual(try Data(contentsOf: outside), Data([1]))
    XCTAssertEqual(try manager.contentsOfDirectory(atPath: directory.path), ["link"])
  }

  func testDirectoryBookmarkCreatesReplacesAndDeletesFile() throws {
    let directory = try fixtureDirectory()
    let reference = try DirectoryFiles.bookmark(for: directory)
    let destination = directory.appendingPathComponent("synthetic.json")
    try DirectoryFiles.write(reference, fileName: destination.lastPathComponent, bytes: Data([1]))
    let original = try FileHandle(forReadingFrom: destination)
    defer { try? original.close() }
    try DirectoryFiles.write(reference, fileName: destination.lastPathComponent, bytes: Data([2]))
    XCTAssertEqual(try original.readToEnd(), Data([1]))
    XCTAssertEqual(try Data(contentsOf: destination), Data([2]))
    try DirectoryFiles.delete(reference, fileName: destination.lastPathComponent)
    XCTAssertEqual(try manager.contentsOfDirectory(atPath: directory.path), [])
  }
}
