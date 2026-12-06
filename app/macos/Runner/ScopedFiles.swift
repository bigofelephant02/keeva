import Darwin
import Foundation
import LocalAuthentication

enum PlatformSystemErrorDomain: String, Equatable {
  case cocoa
  case posix
  case localAuthentication = "local_authentication"
  case osStatus = "os_status"

  init?(rawDomain: String) {
    switch rawDomain {
    case NSCocoaErrorDomain, "cocoa", "Cocoa":
      self = .cocoa
    case NSPOSIXErrorDomain, "posix", "Posix":
      self = .posix
    case LAErrorDomain, "local_authentication", "localAuthentication", "LocalAuthentication":
      self = .localAuthentication
    case NSOSStatusErrorDomain, "os_status", "osStatus", "OsStatus":
      self = .osStatus
    default:
      return nil
    }
  }
}

struct PlatformSystemErrorDetail: Equatable {
  let domain: PlatformSystemErrorDomain
  let code: Int32

  var detailsDictionary: [String: Any] {
    ["domain": domain.rawValue, "code": Int(code)]
  }

  static func fromWhitelisted(domain: String, code: Int32) -> PlatformSystemErrorDetail? {
    PlatformSystemErrorDomain(rawDomain: domain).map {
      PlatformSystemErrorDetail(domain: $0, code: code)
    }
  }

  static func fromNSError(_ error: NSError) -> PlatformSystemErrorDetail? {
    if let code = Int32(exactly: error.code),
       let detail = fromWhitelisted(domain: error.domain, code: code) {
      return detail
    }
    if let cause = error.userInfo[NSUnderlyingErrorKey] as? NSError,
       let code = Int32(exactly: cause.code) {
      return fromWhitelisted(domain: cause.domain, code: code)
    }
    return nil
  }
}

struct FileOperationError: Error, Equatable {
  enum Kind: String, Equatable {
    case notFound, permissionDenied, alreadyExists, tooLarge, invalidReference, invalidArgument
    case unsupported, io, outcomeUncertain
  }

  let kind: Kind
  let systemError: PlatformSystemErrorDetail?

  var rawValue: String { kind.rawValue }
  var details: [String: Any]? { systemError?.detailsDictionary }

  static let notFound = FileOperationError(.notFound)
  static let permissionDenied = FileOperationError(.permissionDenied)
  static let alreadyExists = FileOperationError(.alreadyExists)
  static let tooLarge = FileOperationError(.tooLarge)
  static let invalidReference = FileOperationError(.invalidReference)
  static let invalidArgument = FileOperationError(.invalidArgument)
  static let unsupported = FileOperationError(.unsupported)
  static let io = FileOperationError(.io)
  static let outcomeUncertain = FileOperationError(.outcomeUncertain)

  init(_ kind: Kind, systemError: PlatformSystemErrorDetail? = nil) {
    self.kind = kind
    self.systemError = systemError
  }

  init(posix code: Int32) {
    let kind: Kind
    switch code {
    case ENOENT, ENOTDIR, ENOTCONN: kind = .notFound
    case EACCES, EPERM, EROFS: kind = .permissionDenied
    case EEXIST, EADDRINUSE: kind = .alreadyExists
    case EMSGSIZE: kind = .tooLarge
    case ELOOP: kind = .invalidReference
    case EBADF, EINVAL: kind = .invalidArgument
    case ENOTSUP, EXDEV, ENOSYS: kind = .unsupported
    default: kind = .io
    }
    self.kind = kind
    self.systemError = PlatformSystemErrorDetail(domain: .posix, code: code)
  }

  init(_ error: Error) {
    if let failure = error as? Self {
      self = failure
      return
    }
    let value = error as NSError
    if value.domain == NSPOSIXErrorDomain, let code = Int32(exactly: value.code) {
      self.init(posix: code)
      return
    }
    if let cause = value.userInfo[NSUnderlyingErrorKey] as? NSError,
       cause.domain == NSPOSIXErrorDomain,
       let code = Int32(exactly: cause.code) {
      self.init(posix: code)
      return
    }
    let kind: Kind
    switch (value.domain, value.code) {
    case (NSCocoaErrorDomain, NSFileReadNoSuchFileError),
         (NSCocoaErrorDomain, NSFileNoSuchFileError): kind = .notFound
    case (NSCocoaErrorDomain, NSFileReadNoPermissionError),
         (NSCocoaErrorDomain, NSFileWriteNoPermissionError): kind = .permissionDenied
    case (NSCocoaErrorDomain, NSFileReadCorruptFileError): kind = .invalidReference
    default: kind = .io
    }
    self.init(kind, systemError: PlatformSystemErrorDetail.fromNSError(value))
  }
}

struct FileReference {
  let data: Data
  let url: URL
  let writable: Bool?
}

struct OpenFileIdentity: Equatable {
  let scope: String
  let value: String
}

struct ScopedFileRead {
  let bytes: Data
  let identity: OpenFileIdentity?
  let writable: Bool?
}

struct ScopedCreatedFile {
  let reference: FileReference
  let identity: OpenFileIdentity?
}

/// A drag source can replace an earlier URL before the recipient consumes it.
struct DroppedFileHandles {
  private var pending: (id: String, url: URL)?

  mutating func receive(_ url: URL) throws -> String {
    var info = stat()
    let status = try withFilePath(url) { lstat($0, &info) }
    guard status == 0 else { throw FileOperationError(posix: errno) }
    guard info.st_mode & S_IFMT == S_IFREG else { throw FileOperationError.invalidReference }
    let id = UUID().uuidString
    pending = (id, url)
    return id
  }

  mutating func take(_ id: String) throws -> URL {
    guard let file = pending, file.id == id else { throw FileOperationError.notFound }
    pending = nil
    return file.url
  }

  mutating func discard(_ id: String) {
    if pending?.id == id { pending = nil }
  }
}

/// File descriptors and active bookmark scopes stay inside each operation.
final class ScopedFiles {
  static let fileSizeLimit = 32 * 1024 * 1024
  private var outputs: [String: NewFileGrant] = [:]

  func createReference(to url: URL) throws -> FileReference {
    let writable = try? url.resourceValues(forKeys: [.isWritableKey]).isWritable
    let options: URL.BookmarkCreationOptions = writable == false
      ? [.withSecurityScope, .securityScopeAllowOnlyReadAccess] : [.withSecurityScope]
    do {
      let data = try url.bookmarkData(options: options, includingResourceValuesForKeys: nil, relativeTo: nil)
      return FileReference(data: data, url: url, writable: writable)
    } catch { throw FileOperationError(error) }
  }

  func withReference<T>(_ reference: Data, _ work: (URL) throws -> T) throws -> T {
    var stale = false
    let url: URL
    do {
      url = try URL(resolvingBookmarkData: reference, options: [.withSecurityScope, .withoutUI],
                    relativeTo: nil, bookmarkDataIsStale: &stale)
    } catch { throw FileOperationError(error) }
    guard url.startAccessingSecurityScopedResource() else { throw FileOperationError.permissionDenied }
    defer { url.stopAccessingSecurityScopedResource() }
    return try work(url)
  }

  func readFile(_ reference: Data, maxBytes: Int) throws -> ScopedFileRead {
    guard maxBytes >= 0 else { throw FileOperationError.invalidArgument }
    return try withReference(reference) { url in
      let fd = try withFilePath(url) { Darwin.open($0, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW) }
      return try Self.withDescriptor(fd) { fd in
        let info = try Self.fileInfo(fd)
        guard info.st_size >= 0, info.st_size <= maxBytes else { throw FileOperationError.tooLarge }
        let identity = try Self.identity(of: fd, info: info)
        let writable = Self.writable(fd)
        var bytes = Data()
        var completed = false
        defer {
          if !completed { bytes.resetBytes(in: bytes.indices) }
        }
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        defer {
          buffer.withUnsafeMutableBytes { buffer in
            _ = Darwin.memset_s(buffer.baseAddress!, buffer.count, 0, buffer.count)
          }
        }
        while true {
          // Probe at most one byte past the bound, including when the file grows.
          let remaining = maxBytes - bytes.count
          let limit = remaining < buffer.count ? remaining + 1 : buffer.count
          let count = Darwin.read(fd, &buffer, limit)
          if count < 0 {
            if errno == EINTR { continue }
            throw FileOperationError(posix: errno)
          }
          if count == 0 { break }
          guard count <= remaining else { throw FileOperationError.tooLarge }
          bytes.append(contentsOf: buffer.prefix(count))
        }
        completed = true
        return ScopedFileRead(bytes: bytes, identity: identity, writable: writable)
      }
    }
  }

  func atomicReplace(_ reference: Data, bytes: Data) throws -> OpenFileIdentity? {
    try withReference(reference) { url in
      try publish(at: url, bytes: bytes, exclusive: false) { candidate, identity in
        try self.revalidate(reference, candidate: candidate)
        return identity
      }
    }
  }

  /// A save panel URL grants access for one operation. Selection creates no file.
  func selectNewFile(_ url: URL) throws -> String {
    let grant = NewFileGrant(url)
    var info = stat()
    let status = try withFilePath(url) { lstat($0, &info) }
    if status == 0 { throw FileOperationError.alreadyExists }
    guard errno == ENOENT else { throw FileOperationError(posix: errno) }
    let id = UUID().uuidString
    outputs[id] = grant
    return id
  }

  func writeNewFile(_ grant: String, bytes: Data) throws -> ScopedCreatedFile {
    guard let output = outputs.removeValue(forKey: grant) else { throw FileOperationError.notFound }
    // A save panel URL can carry implicit access. Keep any explicit scope until publication completes.
    return try withExtendedLifetime(output) {
      try publish(at: output.destination, bytes: bytes, exclusive: true) { candidate, identity in
        let reference = try self.createReference(to: output.destination)
        try self.revalidate(reference.data, candidate: candidate)
        return ScopedCreatedFile(reference: reference, identity: identity)
      }
    }
  }

  func discardSaveGrant(_ grant: String) {
    outputs.removeValue(forKey: grant)
  }

  func publish<T>(at destination: URL, bytes: Data, exclusive: Bool,
                  receipt: (stat, OpenFileIdentity?) throws -> T) throws -> T {
    var published = false
    do {
      let parent = try Self.openDirectory(destination.deletingLastPathComponent())
      return try Self.withDescriptor(parent) { parent in
        let name = destination.lastPathComponent
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/") else {
          throw FileOperationError.invalidArgument
        }
        let mode: mode_t
        if exclusive {
          mode = 0o600
        } else {
          let source = openat(parent, name, O_RDWR | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW)
          mode = try Self.withDescriptor(source) { try Self.fileInfo($0).st_mode & 0o7777 }
        }

        // Foundation selects a private staging directory on the destination volume.
        let staging = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                  appropriateFor: destination, create: true)
        var stagingRemoved = false
        defer {
          if !stagingRemoved { try? FileManager.default.removeItem(at: staging) }
        }
        let output = try Self.withDescriptor(Self.openDirectory(staging)) { staging in
          let fd = openat(staging, "payload", O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
          return try Self.withDescriptor(fd) { fd in
            try Self.write(bytes, to: fd)
            guard fchmod(fd, mode) == 0 else { throw FileOperationError(posix: errno) }
            let candidate = try Self.fileInfo(fd)
            var parentInfo = stat()
            guard fstat(parent, &parentInfo) == 0 else { throw FileOperationError(posix: errno) }
            guard candidate.st_dev == parentInfo.st_dev else { throw FileOperationError.unsupported }
            guard candidate.st_mode & 0o7777 == mode else { throw FileOperationError.permissionDenied }
            try Self.sync(fd)

            let status = exclusive
              ? renameatx_np(staging, "payload", parent, name, UInt32(RENAME_EXCL))
              : renameat(staging, "payload", parent, name)
            guard status == 0 else { throw FileOperationError(posix: errno) }
            published = true
            try Self.sync(parent)
            return (candidate, try Self.identity(of: fd, info: candidate))
          }
        }
        let removed = try withFilePath(staging) { rmdir($0) }
        guard removed == 0 else { throw FileOperationError(posix: errno) }
        stagingRemoved = true
        return try receipt(output.0, output.1)
      }
    } catch {
      let failure = FileOperationError(error)
      if published {
        throw FileOperationError(.outcomeUncertain, systemError: failure.systemError)
      }
      throw failure
    }
  }

  private func revalidate(_ reference: Data, candidate: stat) throws {
    try withReference(reference) { url in
      let fd = try withFilePath(url) { Darwin.open($0, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW) }
      try Self.withDescriptor(fd) { fd in
        let info = try Self.fileInfo(fd)
        guard info.st_dev == candidate.st_dev, info.st_ino == candidate.st_ino,
          info.st_gen == candidate.st_gen,
          info.st_birthtimespec.tv_sec == candidate.st_birthtimespec.tv_sec,
          info.st_birthtimespec.tv_nsec == candidate.st_birthtimespec.tv_nsec else {
          throw FileOperationError.outcomeUncertain
        }
      }
    }
  }

  static func openDirectory(_ url: URL) throws -> Int32 {
    try withFilePath(url) { Darwin.open($0, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW) }
  }

  static func withDescriptor<T>(_ fd: Int32, _ work: (Int32) throws -> T) throws -> T {
    guard fd >= 0 else { throw FileOperationError(posix: errno) }
    let value: T
    do {
      value = try work(fd)
    } catch {
      Darwin.close(fd)
      throw error
    }
    guard Darwin.close(fd) == 0 else { throw FileOperationError(posix: errno) }
    return value
  }

  private static func fileInfo(_ fd: Int32) throws -> stat {
    var info = stat()
    guard fstat(fd, &info) == 0 else { throw FileOperationError(posix: errno) }
    guard info.st_mode & S_IFMT == S_IFREG else { throw FileOperationError.invalidReference }
    return info
  }

  static func write(_ data: Data, to fd: Int32) throws {
    try data.withUnsafeBytes { bytes in
      guard let base = bytes.baseAddress else { return }
      var offset = 0
      while offset < bytes.count {
        let count = Darwin.write(fd, base.advanced(by: offset), min(bytes.count - offset, Int(Int32.max)))
        if count < 0 {
          if errno == EINTR { continue }
          throw FileOperationError(posix: errno)
        }
        guard count > 0 else { throw FileOperationError.io }
        offset += count
      }
    }
  }

  static func sync(_ fd: Int32) throws {
    if fcntl(fd, F_FULLFSYNC, 0) == 0 { return }
    guard errno == ENOTSUP else { throw FileOperationError(posix: errno) }
    guard fsync(fd) == 0 else { throw FileOperationError(posix: errno) }
  }

  private static func writable(_ fd: Int32) -> Bool? {
    var attributes = attrlist()
    attributes.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
    attributes.commonattr = UInt32(ATTR_CMN_USERACCESS)
    var record = (length: UInt32(0), access: UInt32(0))
    let status = withUnsafeMutableBytes(of: &record) {
      fgetattrlist(fd, &attributes, $0.baseAddress!, $0.count, 0)
    }
    guard status == 0, record.length == 8 else { return nil }
    return record.access & UInt32(W_OK) != 0
  }

  /// A missing volume UUID means the identifiers cannot be compared across mounts.
  private static func identity(of fd: Int32, info: stat) throws -> OpenFileIdentity? {
    var attributes = attrlist()
    attributes.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
    attributes.volattr = UInt32(ATTR_VOL_INFO) | UInt32(ATTR_VOL_UUID)
    let emptyVolume: uuid_t = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    var record = (length: UInt32(0), volume: emptyVolume)
    let status = withUnsafeMutableBytes(of: &record) {
      fgetattrlist(fd, &attributes, $0.baseAddress!, $0.count, 0)
    }
    guard status == 0 else {
      let code = errno
      if code == ENOTSUP || code == EINVAL || code == ENOTTY { return nil }
      throw FileOperationError(posix: code)
    }
    let volume = UUID(uuid: record.volume)
    guard record.length == 20, volume != UUID(uuid: emptyVolume), info.st_ino != 0 else { return nil }
    let birth = info.st_birthtimespec
    return OpenFileIdentity(scope: volume.uuidString,
                            value: "\(info.st_ino):\(info.st_gen):\(birth.tv_sec):\(birth.tv_nsec)")
  }
}

private func withFilePath<T>(_ url: URL, _ work: (UnsafePointer<CChar>) -> T) throws -> T {
  guard url.isFileURL else { throw FileOperationError.invalidArgument }
  return try url.withUnsafeFileSystemRepresentation { path in
    guard let path else { throw FileOperationError.invalidArgument }
    return work(path)
  }
}

private final class NewFileGrant {
  let destination: URL
  private let scoped: Bool

  init(_ url: URL) {
    destination = url
    scoped = url.startAccessingSecurityScopedResource()
  }

  deinit {
    if scoped { destination.stopAccessingSecurityScopedResource() }
  }
}
