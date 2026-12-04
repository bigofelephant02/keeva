import Darwin
import Foundation

enum DirectoryFiles {
  static func bookmark(for url: URL) throws -> Data {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    return try withDirectory(url) { _ in try ScopedFiles().createReference(to: url).data }
  }

  static func write(_ reference: Data, fileName: String, bytes: Data) throws {
    guard bytes.count <= ScopedFiles.fileSizeLimit else { throw FileOperationError.tooLarge }
    try mutate(reference, fileName: fileName) { directory in
      _ = try regularFileExists(in: directory, named: fileName)
      let temporary = ".keelune-\(UUID().uuidString)"
      let fd = openat(directory, temporary, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
      guard fd >= 0 else { throw FileOperationError(posix: errno) }
      do {
        try ScopedFiles.withDescriptor(fd) { fd in
          try ScopedFiles.write(bytes, to: fd)
          try ScopedFiles.sync(fd)
        }
        guard renameat(directory, temporary, directory, fileName) == 0 else {
          throw FileOperationError(posix: errno)
        }
      } catch {
        unlinkat(directory, temporary, 0)
        throw error
      }
    }
  }

  static func delete(_ reference: Data, fileName: String) throws {
    try mutate(reference, fileName: fileName) { directory in
      guard try regularFileExists(in: directory, named: fileName) else { throw FileOperationError.notFound }
      guard unlinkat(directory, fileName, 0) == 0 else { throw FileOperationError(posix: errno) }
    }
  }

  static func executable(named name: String, in bundle: Bundle = .main) throws -> String {
    try requireName(name)
    let bundleURL = bundle.bundleURL
    let flags = O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW
    return try withDirectory(bundleURL) { root in
      try ScopedFiles.withDescriptor(openat(root, "Contents", flags)) { contents in
        try ScopedFiles.withDescriptor(openat(contents, "Helpers", flags)) { helpers in
          guard try regularFileExists(in: helpers, named: name) else { throw FileOperationError.notFound }
          guard faccessat(helpers, name, X_OK, AT_EACCESS | AT_SYMLINK_NOFOLLOW) == 0 else {
            throw FileOperationError(posix: errno)
          }
          return bundleURL.appendingPathComponent("Contents/Helpers").appendingPathComponent(name).path
        }
      }
    }
  }

  private static func requireName(_ name: String) throws {
    let bytes = name.utf8
    guard !name.isEmpty, name != ".", name != "..", !bytes.contains(0),
          !bytes.contains(UInt8(ascii: "/")), !bytes.contains(UInt8(ascii: "\\")) else {
      throw FileOperationError.invalidReference
    }
  }

  private static func regularFileExists(in directory: Int32, named name: String) throws -> Bool {
    var info = stat()
    guard fstatat(directory, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
      if errno == ENOENT { return false }
      throw FileOperationError(posix: errno)
    }
    if info.st_mode & S_IFMT == S_IFDIR { throw FileOperationError.permissionDenied }
    guard info.st_mode & S_IFMT == S_IFREG else { throw FileOperationError.invalidReference }
    return true
  }

  private static func withDirectory<T>(_ url: URL, _ work: (Int32) throws -> T) throws -> T {
    let fd = try ScopedFiles.openDirectory(url)
    if fd < 0 && errno == ENOTDIR { throw FileOperationError.invalidReference }
    return try ScopedFiles.withDescriptor(fd, work)
  }

  private static func mutate(_ reference: Data, fileName: String, _ operation: (Int32) throws -> Void) throws {
    try requireName(fileName)
    var published = false
    do {
      try ScopedFiles().withReference(reference) { url in
        try withDirectory(url) { directory in
          try operation(directory)
          published = true
          try ScopedFiles.sync(directory)
        }
      }
    } catch {
      if published { throw FileOperationError.outcomeUncertain }
      throw FileOperationError(error)
    }
  }
}
