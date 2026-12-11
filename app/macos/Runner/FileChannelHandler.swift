import AppKit
import Foundation
import UniformTypeIdentifiers

protocol FilePanelPresenting: AnyObject {
  func pickOpenFile(allowedExtensions: [String], completion: @escaping (URL?) -> Void)
  func pickSaveFile(suggestedName: String, allowedExtensions: [String], completion: @escaping (URL?) -> Void)
}

final class FileChannelHandler: PlatformMethodHandling {
  private let files: ScopedFiles
  private let drops: DroppedFileHandles
  private let panels: FilePanelPresenting
  private let readQueue: DispatchQueue
  private let writeQueue: DispatchQueue
  private let supportDirectoryProvider: () throws -> String
  private let revealURL: (URL) -> Void
  var emitEvent: (([String: Any]) -> Bool)?

  init(
    files: ScopedFiles = ScopedFiles(),
    drops: DroppedFileHandles = DroppedFileHandles(),
    panels: FilePanelPresenting,
    readQueue: DispatchQueue = DispatchQueue(
      label: "tech.taicheng.keelune.file-access.read",
      qos: .userInitiated,
      attributes: .concurrent
    ),
    writeQueue: DispatchQueue = DispatchQueue(
      label: "tech.taicheng.keelune.file-access.write",
      qos: .userInitiated
    ),
    supportDirectoryProvider: @escaping () throws -> String = {
      try FileManager.default.url(
        for: .applicationSupportDirectory,
        in: .userDomainMask,
        appropriateFor: nil,
        create: true
      ).path
    },
    revealURL: @escaping (URL) -> Void = { url in
      NSWorkspace.shared.activateFileViewerSelecting([url])
    }
  ) {
    self.files = files
    self.drops = drops
    self.panels = panels
    self.readQueue = readQueue
    self.writeQueue = writeQueue
    self.supportDirectoryProvider = supportDirectoryProvider
    self.revealURL = revealURL
  }

  func receiveDrop(_ url: URL) -> Bool {
    guard let emitEvent, let handle = try? drops.receive(url) else { return false }
    guard emitEvent(["event": "fileDropped", "handle": handle]) else {
      drops.discard(handle)
      return false
    }
    return true
  }

  func handle(method: String, arguments: Any?, reply: @escaping PlatformReply) -> Bool {
    let args = arguments as? [String: Any] ?? [:]
    switch method {
    case "applicationSupportDirectory":
      runFileOperation(on: readQueue, reply: reply) { [supportDirectoryProvider] in
        try supportDirectoryProvider()
      }
    case "pickOpenFile":
      handlePickOpenFile(args, reply: reply)
    case "pickSaveFile":
      handlePickSaveFile(args, reply: reply)
    case "createReference":
      handleCreateReference(args, reply: reply)
    case "discardHandle":
      handleDiscardHandle(args, reply: reply)
    case "readFile":
      handleReadFile(args, reply: reply)
    case "atomicReplace":
      handleAtomicReplace(args, reply: reply)
    case "writeNewFile":
      handleWriteNewFile(args, reply: reply)
    case "discardSaveGrant":
      handleDiscardSaveGrant(args, reply: reply)
    case "releaseReference":
      guard PlatformChannelArguments.referenceData(args) != nil else {
        reply(.failure(.invalidReference))
        return true
      }
      // Security-scoped bookmark data is held by the caller; no native handle needs release here.
      reply(.success(nil))
    case "revealInFileManager":
      handleRevealInFileManager(args, reply: reply)
    default:
      return false
    }
    return true
  }

  private func handlePickOpenFile(_ args: [String: Any], reply: @escaping PlatformReply) {
    let extensions = args["allowedExtensions"] as? [String] ?? []
    panels.pickOpenFile(allowedExtensions: extensions) { [weak self] url in
      guard let self else { return }
      guard let url else { return reply(.success(nil)) }
      self.runFileOperation(on: self.readQueue, reply: reply) {
        Self.describeReference(try self.files.createReference(to: url))
      }
    }
  }

  private func handlePickSaveFile(_ args: [String: Any], reply: @escaping PlatformReply) {
    let suggestedName = args["suggestedName"] as? String ?? ""
    let extensions = args["allowedExtensions"] as? [String] ?? []
    panels.pickSaveFile(suggestedName: suggestedName, allowedExtensions: extensions) { [weak self] url in
      guard let self else { return }
      guard let url else { return reply(.success(nil)) }
      self.runFileOperation(on: self.writeQueue, reply: reply) {
        let grant = try self.files.selectNewFile(url)
        var fields: [String: Any] = [
          "token": grant.token,
          "displayName": url.lastPathComponent,
          "directory": url.deletingLastPathComponent().path,
        ]
        if let identity = Self.describeIdentity(grant.destinationIdentity) {
          fields["destinationIdentity"] = identity
        }
        return fields
      }
    }
  }

  private func handleCreateReference(_ args: [String: Any], reply: @escaping PlatformReply) {
    guard let handle = args["handle"] as? String else {
      return reply(.failure(.io))
    }
    guard let url = try? drops.take(handle) else {
      return reply(.failure(.notFound))
    }
    runFileOperation(on: readQueue, reply: reply) { [files] in
      Self.describeReference(try files.createReference(to: url))
    }
  }

  private func handleDiscardHandle(_ args: [String: Any], reply: @escaping PlatformReply) {
    guard let handle = args["handle"] as? String else {
      return reply(.failure(.io))
    }
    drops.discard(handle)
    reply(.success(nil))
  }

  private func handleReadFile(_ args: [String: Any], reply: @escaping PlatformReply) {
    guard let data = PlatformChannelArguments.referenceData(args) else {
      return reply(.failure(.invalidReference))
    }
    guard let maxBytes = PlatformChannelArguments.nonNegativeInteger(args["maxBytes"]) else {
      return reply(.failure(.io))
    }
    runFileOperation(on: readQueue, reply: reply) { [files] in
      let read = try files.readFile(data, maxBytes: maxBytes)
      var fields: [String: Any] = ["bytes": PlatformBytes(read.bytes)]
      fields["identity"] = Self.describeIdentity(read.identity)
      fields["writable"] = read.writable
      return fields
    }
  }

  private func handleAtomicReplace(_ args: [String: Any], reply: @escaping PlatformReply) {
    guard let data = PlatformChannelArguments.referenceData(args) else {
      return reply(.failure(.invalidReference))
    }
    guard let bytes = PlatformChannelArguments.bytes(args["bytes"]) else {
      return reply(.failure(.io))
    }
    runFileOperation(on: writeQueue, reply: reply) { [files] in
      Self.describeIdentity(try files.atomicReplace(data, bytes: bytes))
    }
  }

  private func handleWriteNewFile(_ args: [String: Any], reply: @escaping PlatformReply) {
    guard let grant = args["grant"] as? String,
          let bytes = PlatformChannelArguments.bytes(args["bytes"]) else {
      return reply(.failure(.io))
    }
    runFileOperation(on: writeQueue, reply: reply) { [files] in
      let created = try files.writeNewFile(grant, bytes: bytes)
      var fields = Self.describeReference(created.reference)
      fields["identity"] = Self.describeIdentity(created.identity)
      return fields
    }
  }

  private func handleDiscardSaveGrant(_ args: [String: Any], reply: @escaping PlatformReply) {
    guard let grant = args["grant"] as? String else {
      return reply(.failure(.io))
    }
    runFileOperation(on: writeQueue, reply: reply) { [files] in
      files.discardSaveGrant(grant)
      return nil
    }
  }

  private func handleRevealInFileManager(_ args: [String: Any], reply: @escaping PlatformReply) {
    guard let data = PlatformChannelArguments.referenceData(args) else {
      return reply(.failure(.invalidReference))
    }
    readQueue.async { [revealURL] in
      var stale = false
      do {
        let url = try URL(
          resolvingBookmarkData: data,
          options: [.withSecurityScope, .withoutUI],
          relativeTo: nil,
          bookmarkDataIsStale: &stale
        )
        guard url.startAccessingSecurityScopedResource() else {
          throw FileOperationError.permissionDenied
        }
        do {
          guard try url.checkResourceIsReachable() else {
            throw FileOperationError.notFound
          }
          DispatchQueue.main.async {
            defer { url.stopAccessingSecurityScopedResource() }
            revealURL(url)
            reply(.success(nil))
          }
        } catch {
          url.stopAccessingSecurityScopedResource()
          throw error
        }
      } catch {
        let failure = (error as? FileOperationError) ?? FileOperationError(error)
        let mapped = PlatformChannelError(code: failure.rawValue, systemError: failure.systemError)
        DispatchQueue.main.async { reply(.failure(mapped)) }
      }
    }
  }

  private func runFileOperation(
    on queue: DispatchQueue,
    reply: @escaping PlatformReply,
    _ work: @escaping () throws -> Any?
  ) {
    queue.async {
      let outcome: Result<Any?, PlatformChannelError>
      do {
        outcome = .success(try work())
      } catch {
        let failure = FileOperationError(error)
        outcome = .failure(PlatformChannelError(code: failure.rawValue, systemError: failure.systemError))
      }
      DispatchQueue.main.async { reply(outcome) }
    }
  }

  private static func describeReference(_ file: FileReference) -> [String: Any] {
    var fields: [String: Any] = [
      "reference": file.data.base64EncodedString(),
      "displayName": file.url.lastPathComponent,
      "directory": file.url.deletingLastPathComponent().path,
    ]
    fields["writable"] = file.writable
    return fields
  }

  private static func describeIdentity(_ identity: OpenFileIdentity?) -> [String: String]? {
    identity.map { ["scope": $0.scope, "value": $0.value] }
  }
}
