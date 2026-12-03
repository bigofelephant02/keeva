import Darwin
import Foundation
import Security

/// The helper and the app use Chrome's four-byte, little-endian frame boundary.
enum LocalIPCTransport {
  static let maxFrameSize = 96 * 1024
  static let endpoint = "ipc.sock"
  private static let appGroup = "A4KKS99F42.keelune"

  enum Peer: String {
    case app = "tech.taicheng.keelune"
    case helper = "tech.taicheng.keelune.bridge"
  }

  static func verifyPeer(of fd: Int32, expecting peer: Peer) throws {
    var uid: uid_t = 0
    var gid: gid_t = 0
    var token = audit_token_t()
    var length = socklen_t(MemoryLayout.size(ofValue: token))
    guard getpeereid(fd, &uid, &gid) == 0, uid == geteuid(),
          getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &length) == 0,
          length == MemoryLayout.size(ofValue: token) else { throw POSIXError(.EACCES) }
    let attributes = [kSecGuestAttributeAudit as String: withUnsafeBytes(of: token) { Data($0) }]
    var guest: SecCode?
    var requirement: SecRequirement?
    let rule = "anchor apple generic and certificate leaf[subject.OU] = \"A4KKS99F42\" and identifier \"\(peer.rawValue)\""
    guard SecCodeCopyGuestWithAttributes(nil, attributes as CFDictionary, [], &guest) == errSecSuccess,
          let guest,
          SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
          let requirement,
          SecCodeCheckValidity(guest, [], requirement) == errSecSuccess else {
      throw POSIXError(.EACCES)
    }
    // Query the running peer using the same kernel token as the signature check.
    // The signing identity alone can also belong to a host outside this group.
    let sandbox = "com.apple.security.app-sandbox"
    let applicationGroups = "com.apple.security.application-groups"
    guard let task = SecTaskCreateWithAuditToken(nil, token),
          let entitlements = SecTaskCopyValuesForEntitlements(task, [sandbox, applicationGroups] as CFArray, nil) as? [String: Any],
          entitlements[sandbox] as? Bool == true,
          let groups = entitlements[applicationGroups] as? [String],
          groups.contains(appGroup) else { throw POSIXError(.EACCES) }
  }

  static func socketPath(endpoint name: String) throws -> String {
    guard name == endpoint else { throw POSIXError(.EINVAL) }
    guard let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) else {
      throw POSIXError(.EACCES)
    }
    return group.appendingPathComponent(name).path
  }

  static func withAddress<T>(_ path: String, _ action: (UnsafePointer<sockaddr>, socklen_t) throws -> T) throws -> T {
    var address = sockaddr_un()
    let pathBytes = path.utf8CString
    guard pathBytes.count <= MemoryLayout.size(ofValue: address.sun_path) else {
      throw POSIXError(.ENAMETOOLONG)
    }
    withUnsafeMutableBytes(of: &address.sun_path) { destination in
      pathBytes.withUnsafeBytes { destination.copyMemory(from: $0) }
    }
    address.sun_family = sa_family_t(AF_UNIX)
    address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    return try withUnsafePointer(to: &address) { pointer in
      try pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        try action($0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
  }

  static func configureSocket(_ fd: Int32) throws {
    var enabled: Int32 = 1
    guard fcntl(fd, F_SETFD, FD_CLOEXEC) == 0,
          setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
      throw systemError()
    }
  }

  static func connect(endpoint: String) throws -> Int32 {
    let path = try socketPath(endpoint: endpoint)
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { throw systemError() }
    do {
      try configureSocket(fd)
      try withAddress(path) { address, length in
        guard Darwin.connect(fd, address, length) == 0 else { throw systemError() }
      }
      try verifyPeer(of: fd, expecting: .app)
      return fd
    } catch {
      Darwin.close(fd)
      throw error
    }
  }

  static func systemError() -> POSIXError {
    POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
  }

  static func readFrame(from fd: Int32) throws -> Data? {
    var header: UInt32 = 0
    let hasHeader = try withUnsafeMutableBytes(of: &header) {
      try readExactly($0, from: fd)
    }
    guard hasHeader else { return nil }
    let count = Int(UInt32(littleEndian: header))
    guard count <= maxFrameSize else { throw POSIXError(.EMSGSIZE) }
    var bytes = Data(count: count)
    let complete = try bytes.withUnsafeMutableBytes { buffer in
      try readExactly(buffer, from: fd)
    }
    guard complete else { throw POSIXError(.EPROTO) }
    return bytes
  }

  private static func readExactly(_ buffer: UnsafeMutableRawBufferPointer, from fd: Int32) throws -> Bool {
    var offset = 0
    while offset < buffer.count {
      let n = Darwin.read(fd, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
      if n == 0 {
        guard offset == 0 else { throw POSIXError(.EPROTO) }
        return false
      }
      if n < 0 {
        if errno == EINTR { continue }
        throw systemError()
      }
      offset += n
    }
    return true
  }

  static func writeFrame(_ bytes: Data, to fd: Int32) throws {
    guard bytes.count <= maxFrameSize else { throw POSIXError(.EMSGSIZE) }
    var header = UInt32(bytes.count).littleEndian
    try withUnsafeBytes(of: &header) { try writeAll($0, to: fd) }
    try bytes.withUnsafeBytes { try writeAll($0, to: fd) }
  }

  private static func writeAll(_ buffer: UnsafeRawBufferPointer, to fd: Int32) throws {
    var offset = 0
    while offset < buffer.count {
      let n = Darwin.write(fd, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
      if n < 0 {
        if errno == EINTR { continue }
        throw systemError()
      }
      guard n > 0 else { throw POSIXError(.EPIPE) }
      offset += n
    }
  }
}
