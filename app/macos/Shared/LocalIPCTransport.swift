import CryptoKit
import Darwin
import Foundation
import Security

/// The helper and the app use Chrome's four-byte, little-endian frame boundary.
enum LocalIPCTransport {
  static let maxFrameSize = 96 * 1024
  static let ipcHomeRelativeDirectory = "/Library/Caches/tech.taicheng.keeva.ipc"
  // XNU kern/cs_blobs.h dynamic cs_flags exposed via kSecCodeInfoStatus.
  static let dynamicStatusGetTaskAllowFlag: UInt32 = 0x0000_0004
  static let dynamicStatusRuntimeFlag: UInt32 = 0x0001_0000

  enum Peer: String {
    case app = "tech.taicheng.keeva"
    case helper = "tech.taicheng.keeva.bridge"
  }

  enum HostStatusReason: String {
    case appNotRunning, serviceDisabled, ready, launchFailed
  }

  static func isLaunchCommand(_ frame: Data) -> Bool {
    guard let object = try? JSONSerialization.jsonObject(with: frame),
          let packet = object as? [String: Any], packet.count == 2,
          let version = packet["v"] as? NSNumber,
          CFGetTypeID(version) != CFBooleanGetTypeID(),
          version.intValue == 1, version.doubleValue == 1,
          packet["kind"] as? String == "launch" else { return false }
    return true
  }

  static func hostStatusFrame(reason: HostStatusReason) -> Data {
    Data("{\"v\":1,\"kind\":\"hostStatus\",\"reason\":\"\(reason.rawValue)\"}".utf8)
  }

  static func resolveSiblingAppBundleURL(helperExecutableURL: URL) -> URL? {
    let helper = helperExecutableURL.standardizedFileURL
    let helpers = helper.deletingLastPathComponent()
    let contents = helpers.deletingLastPathComponent()
    let app = contents.deletingLastPathComponent()
    guard helper.lastPathComponent == "KeevaNativeMessagingHost",
          helpers.lastPathComponent == "Helpers", contents.lastPathComponent == "Contents",
          app.pathExtension == "app" else { return nil }
    return app
  }

  static func verifySiblingAppBundle(at appURL: URL) throws {
    var code: SecStaticCode?
    var requirement: SecRequirement?
    guard let leafSHA1 = cachedSelfLeafCertificateSHA1,
          let rule = peerRequirementString(for: .app, leafSHA1: leafSHA1),
          SecStaticCodeCreateWithPath(appURL as CFURL, [], &code) == errSecSuccess,
          let code,
          SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
          let requirement,
          SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess else {
      throw POSIXError(.EACCES)
    }
    var infoRef: CFDictionary?
    #if DEBUG || PROFILE
    let allowDebugEntitlements = true
    #else
    let allowDebugEntitlements = false
    #endif
    guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &infoRef) == errSecSuccess,
          let info = infoRef as? [String: Any],
          let flags = (info[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value,
          SecCodeSignatureFlags(rawValue: flags).contains(.runtime),
          hasAllowedEntitlements(
            for: .app, hasRawEntitlements: info[kSecCodeInfoEntitlements as String] != nil,
            entitlements: info[kSecCodeInfoEntitlementsDict as String] as? [String: Any],
            allowDebugEntitlements: allowDebugEntitlements
          ) else { throw POSIXError(.EACCES) }
  }

  static func peerRequirementString(for peer: Peer, leafSHA1: String) -> String? {
    let normalized = leafSHA1.lowercased()
    guard normalized.count == 40,
          normalized.unicodeScalars.allSatisfy({
            ($0.value >= 48 && $0.value <= 57) || ($0.value >= 97 && $0.value <= 102)
          })
    else { return nil }
    return "identifier \"\(peer.rawValue)\" and certificate leaf = H\"\(normalized)\""
  }

  static func hasActiveHardenedRuntime(
    staticFlags: UInt32,
    status: UInt32,
    allowDebugged: Bool
  ) -> Bool {
    guard SecCodeSignatureFlags(rawValue: staticFlags).contains(.runtime),
          SecCodeStatus(rawValue: status).contains(.valid),
          (status & dynamicStatusRuntimeFlag) != 0 else {
      return false
    }
    if !allowDebugged {
      guard !SecCodeStatus(rawValue: status).contains(.debugged),
            (status & dynamicStatusGetTaskAllowFlag) == 0 else {
        return false
      }
    }
    return true
  }

  static func hasAllowedEntitlements(
    for peer: Peer,
    hasRawEntitlements: Bool,
    entitlements: [String: Any]?,
    allowDebugEntitlements: Bool
  ) -> Bool {
    if hasRawEntitlements && entitlements == nil {
      return false
    }
    let actual = entitlements ?? [:]
    let allowedKeys: Set<String>
    switch (peer, allowDebugEntitlements) {
    case (.helper, false):
      allowedKeys = []
    case (.app, false):
      allowedKeys = ["com.apple.security.cs.disable-library-validation"]
    case (.helper, true):
      allowedKeys = ["com.apple.security.get-task-allow"]
    case (.app, true):
      allowedKeys = [
        "com.apple.security.get-task-allow",
        "com.apple.security.cs.allow-jit",
        "com.apple.security.cs.disable-library-validation",
      ]
    }
    return actual.allSatisfy { allowedKeys.contains($0.key) && ($0.value as? Bool) == true }
  }

  private static let cachedSelfLeafCertificateSHA1: String? = {
    var selfCode: SecCode?
    guard SecCodeCopySelf([], &selfCode) == errSecSuccess, let selfCode else { return nil }
    var staticCode: SecStaticCode?
    guard SecCodeCopyStaticCode(selfCode, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
    var infoRef: CFDictionary?
    guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &infoRef) == errSecSuccess,
          let info = infoRef as? [String: Any],
          let certificates = info[kSecCodeInfoCertificates as String] as? [SecCertificate],
          let leaf = certificates.first
    else { return nil }
    let der = SecCertificateCopyData(leaf) as Data
    return Insecure.SHA1.hash(data: der).map { String(format: "%02x", $0) }.joined()
  }()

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
    guard let leafSHA1 = cachedSelfLeafCertificateSHA1,
          let rule = peerRequirementString(for: peer, leafSHA1: leafSHA1),
          SecCodeCopyGuestWithAttributes(nil, attributes as CFDictionary, [], &guest) == errSecSuccess,
          let guest,
          SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
          let requirement,
          SecCodeCheckValidity(guest, [], requirement) == errSecSuccess else {
      throw POSIXError(.EACCES)
    }
    // SecCode.h documents passing SecCodeRef to SecCodeCopySigningInformation for
    // kSecCSDynamicInformation even though the C prototype uses SecStaticCodeRef.
    var infoRef: CFDictionary?
    let dynamicFlags = SecCSFlags(rawValue: kSecCSDynamicInformation)
    #if DEBUG || PROFILE
    let allowDebugPeer = true
    #else
    let allowDebugPeer = false
    #endif
    guard SecCodeCopySigningInformation(
            unsafeBitCast(guest, to: SecStaticCode.self),
            dynamicFlags,
            &infoRef
          ) == errSecSuccess,
          let info = infoRef as? [String: Any],
          let staticFlags = (info[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value,
          let status = (info[kSecCodeInfoStatus as String] as? NSNumber)?.uint32Value,
          hasActiveHardenedRuntime(
            staticFlags: staticFlags,
            status: status,
            allowDebugged: allowDebugPeer
          ),
          hasAllowedEntitlements(
            for: peer,
            hasRawEntitlements: info[kSecCodeInfoEntitlements as String] != nil,
            entitlements: info[kSecCodeInfoEntitlementsDict as String] as? [String: Any],
            allowDebugEntitlements: allowDebugPeer
          ) else {
      throw POSIXError(.EACCES)
    }
  }

  static func validateEndpoint(_ name: String) throws {
    guard !name.isEmpty,
          name != ".",
          name != "..",
          !name.contains("/"),
          !name.contains("\\"),
          !name.contains("\0"),
          !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
    else { throw POSIXError(.EINVAL) }
  }

  static func socketPath(endpoint name: String) throws -> String {
    guard let pw = getpwuid(getuid()), let homePtr = pw.pointee.pw_dir else {
      throw POSIXError(.EACCES)
    }
    let realHome = String(cString: homePtr)
    let dir = realHome + ipcHomeRelativeDirectory
    return try socketPath(endpoint: name, in: dir)
  }

  static func socketPath(endpoint name: String, in dir: String) throws -> String {
    try validateEndpoint(name)
    var info = stat()
    if lstat(dir, &info) != 0 {
      guard errno == ENOENT else { throw systemError() }
      let parent = (dir as NSString).deletingLastPathComponent
      if !parent.isEmpty && parent != "/" {
        _ = mkdir(parent, 0o700)
      }
      guard mkdir(dir, 0o700) == 0 || errno == EEXIST else { throw systemError() }
    }
    let dirFD = open(dir, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard dirFD >= 0 else {
      let code = errno
      if code == ENOTDIR || code == ELOOP || code == EACCES || code == EPERM {
        throw POSIXError(.EACCES)
      }
      throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }
    defer { Darwin.close(dirFD) }
    var dirInfo = stat()
    guard fstat(dirFD, &dirInfo) == 0 else { throw systemError() }
    guard (dirInfo.st_mode & S_IFMT) == S_IFDIR,
          dirInfo.st_uid == geteuid(),
          (dirInfo.st_mode & 0o777) == 0o700 else {
      throw POSIXError(.EACCES)
    }
    let path = dir + "/" + name
    let probe = sockaddr_un()
    guard path.utf8CString.count <= MemoryLayout.size(ofValue: probe.sun_path) else {
      throw POSIXError(.ENAMETOOLONG)
    }
    return path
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
    var frame = Data(capacity: MemoryLayout<UInt32>.size + bytes.count)
    withUnsafeBytes(of: &header) { frame.append(contentsOf: $0) }
    frame.append(bytes)
    defer { frame.resetBytes(in: frame.indices) }
    try frame.withUnsafeBytes { try writeAll($0, to: fd) }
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
