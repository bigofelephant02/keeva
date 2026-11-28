import Darwin
import Foundation

enum FileOperationError: String, Error {
  case notFound, permissionDenied, invalidReference, invalidArgument, io

  init(posix code: Int32) {
    switch code {
    case ENOENT, ENOTDIR: self = .notFound
    case EACCES, EPERM, EROFS: self = .permissionDenied
    case EBADF, EINVAL: self = .invalidArgument
    default: self = .io
    }
  }

  init(_ error: Error) {
    let value = error as NSError
    if value.domain == NSPOSIXErrorDomain {
      self.init(posix: Int32(value.code))
      return
    }
    if let cause = value.userInfo[NSUnderlyingErrorKey] as? NSError,
      cause.domain == NSPOSIXErrorDomain {
      self.init(posix: Int32(cause.code))
      return
    }
    switch (value.domain, value.code) {
    case (NSCocoaErrorDomain, NSFileReadNoSuchFileError),
         (NSCocoaErrorDomain, NSFileNoSuchFileError): self = .notFound
    case (NSCocoaErrorDomain, NSFileReadNoPermissionError),
         (NSCocoaErrorDomain, NSFileWriteNoPermissionError): self = .permissionDenied
    case (NSCocoaErrorDomain, NSFileReadCorruptFileError): self = .invalidReference
    default: self = .io
    }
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

enum OpenFileMode: String {
  case read, readWrite
}

/// A drag source can replace an earlier URL before the recipient consumes it.
struct DroppedFileHandles {
  private var pending: (id: String, url: URL)?

  mutating func receive(_ url: URL) -> String {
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

/// Bookmarks are persistent values. A lease owns one active security scope.
/// Callers keep the lease alive until they close the descriptor obtained from it.
final class ScopedFiles {
  private var leases: [String: URL] = [:]

  func createReference(to url: URL) throws -> FileReference {
    let writable = try? url.resourceValues(forKeys: [.isWritableKey]).isWritable
    let options: URL.BookmarkCreationOptions = writable == false
      ? [.withSecurityScope, .securityScopeAllowOnlyReadAccess] : [.withSecurityScope]
    do {
      let data = try url.bookmarkData(options: options, includingResourceValuesForKeys: nil, relativeTo: nil)
      return FileReference(data: data, url: url, writable: writable)
    } catch { throw FileOperationError(error) }
  }

  func resolve(_ reference: Data) throws -> (url: URL, stale: Bool) {
    var stale = false
    do {
      let url = try URL(resolvingBookmarkData: reference, options: [.withSecurityScope, .withoutUI],
                        relativeTo: nil, bookmarkDataIsStale: &stale)
      return (url, stale)
    } catch { throw FileOperationError(error) }
  }

  func beginAccess(_ reference: Data) throws -> String {
    let url = try resolve(reference).url
    guard url.startAccessingSecurityScopedResource() else { throw FileOperationError.permissionDenied }
    let identifier = UUID().uuidString
    leases[identifier] = url
    return identifier
  }

  func endAccess(_ identifier: String) throws {
    guard let url = leases.removeValue(forKey: identifier) else { throw FileOperationError.invalidArgument }
    url.stopAccessingSecurityScopedResource()
  }

  /// The recipient takes ownership of this descriptor.
  func openFd(lease: String, mode: OpenFileMode) throws -> Int32 {
    guard let url = leases[lease] else { throw FileOperationError.invalidArgument }
    let flags = (mode == .read ? O_RDONLY : O_RDWR) | O_CLOEXEC | O_NONBLOCK
    return try url.withUnsafeFileSystemRepresentation { path in
      guard let path else { throw FileOperationError.invalidArgument }
      let fd = Darwin.open(path, flags)
      guard fd >= 0 else { throw FileOperationError(posix: errno) }
      return fd
    }
  }

  /// Both queries borrow the opened descriptor. A missing volume UUID means
  /// that the identifiers cannot be compared across mounts or app restarts.
  static func identity(of fd: Int32) throws -> OpenFileIdentity? {
    var info = stat()
    guard fstat(fd, &info) == 0 else { throw FileOperationError(posix: errno) }
    guard info.st_mode & S_IFMT == S_IFREG else { return nil }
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
    guard record.length == 20, volume != UUID(uuid: emptyVolume),
      info.st_ino != 0 else { return nil }
    let birth = info.st_birthtimespec
    return OpenFileIdentity(scope: volume.uuidString,
                            value: "\(info.st_ino):\(info.st_gen):\(birth.tv_sec):\(birth.tv_nsec)")
  }
}
