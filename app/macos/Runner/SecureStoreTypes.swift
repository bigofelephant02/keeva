import CryptoKit
import Darwin
import Foundation
import IOKit
import LocalAuthentication
import Security

protocol KeychainItemStorage {
  func copyMatching(_ query: [String: Any]) -> (status: OSStatus, result: CFTypeRef?)
  func add(_ item: [String: Any]) -> OSStatus
  func update(_ query: [String: Any], with attributesToUpdate: [String: Any]) -> OSStatus
  func delete(_ query: [String: Any]) -> OSStatus
}

struct SecurityKeychainStorage: KeychainItemStorage {
  func copyMatching(_ query: [String: Any]) -> (status: OSStatus, result: CFTypeRef?) {
    var out: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &out)
    return (status, out)
  }

  func add(_ item: [String: Any]) -> OSStatus {
    SecItemAdd(item as CFDictionary, nil)
  }

  func update(_ query: [String: Any], with attributesToUpdate: [String: Any]) -> OSStatus {
    SecItemUpdate(query as CFDictionary, attributesToUpdate as CFDictionary)
  }

  func delete(_ query: [String: Any]) -> OSStatus {
    SecItemDelete(query as CFDictionary)
  }
}

protocol DeviceIdentifierProviding {
  func deviceIdentifier() -> Data?
}

struct IOKitDeviceIdentifierProvider: DeviceIdentifierProviding {
  func deviceIdentifier() -> Data? {
    let matching = IOServiceMatching("IOPlatformExpertDevice")
    let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
    guard service != 0 else { return nil }
    defer { IOObjectRelease(service) }
    guard let uuidRef = IORegistryEntryCreateCFProperty(
      service,
      kIOPlatformUUIDKey as CFString,
      kCFAllocatorDefault,
      0
    )?.takeRetainedValue(),
    let uuid = uuidRef as? String,
    !uuid.isEmpty else {
      return nil
    }
    return Data(uuid.utf8)
  }
}

/// Process-scoped RAM storage for biometric-protected items; cleared on quit.
final class InMemoryBiometricStorage {
  static let shared = InMemoryBiometricStorage()

  private let lock = NSLock()
  private var entries: [String: [String: Data]] = [:]

  init() {}

  func get(service: String, account: String) -> Data? {
    lock.withLock { entries[service]?[account] }
  }

  func set(_ data: Data, service: String, account: String) {
    lock.withLock {
      var bucket = entries[service] ?? [:]
      if var existing = bucket.removeValue(forKey: account) {
        existing.resetBytes(in: existing.indices)
      }
      bucket[account] = data
      entries[service] = bucket
    }
  }

  func delete(service: String, account: String) {
    lock.withLock {
      guard var bucket = entries[service] else { return }
      if var existing = bucket.removeValue(forKey: account) {
        existing.resetBytes(in: existing.indices)
      }
      if bucket.isEmpty {
        entries.removeValue(forKey: service)
      } else {
        entries[service] = bucket
      }
    }
  }

  func list(service: String) -> [String] {
    lock.withLock {
      guard let bucket = entries[service] else { return [] }
      return bucket.keys.sorted()
    }
  }

  func clearAll() {
    lock.withLock {
      for service in Array(entries.keys) {
        guard var bucket = entries.removeValue(forKey: service) else { continue }
        for account in Array(bucket.keys) {
          if var data = bucket.removeValue(forKey: account) {
            data.resetBytes(in: data.indices)
          }
        }
      }
    }
  }
}

protocol BiometricAuthContext: AnyObject {
  var interactionNotAllowed: Bool { get set }
  var evaluatedPolicyDomainState: Data? { get }
  var biometryType: LABiometryType { get }
  func canEvaluateBiometrics() throws
  func evaluateBiometrics(localizedReason: String) async throws -> Bool
  func invalidate()
}

final class LABiometricAuthContext: BiometricAuthContext {
  private let context: LAContext

  init(context: LAContext = LAContext()) {
    self.context = context
  }

  var interactionNotAllowed: Bool {
    get { context.interactionNotAllowed }
    set { context.interactionNotAllowed = newValue }
  }

  var evaluatedPolicyDomainState: Data? {
    context.evaluatedPolicyDomainState
  }

  var biometryType: LABiometryType {
    context.biometryType
  }

  func canEvaluateBiometrics() throws {
    var authError: NSError?
    guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &authError) else {
      if let laError = authError as? LAError {
        throw SecureStore.Failure(laError: laError)
      }
      let detail = authError.flatMap { PlatformSystemErrorDetail.fromNSError($0) }
      throw SecureStore.Failure(.unavailable, systemError: detail)
    }
  }

  func evaluateBiometrics(localizedReason: String) async throws -> Bool {
    try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: localizedReason)
  }

  func invalidate() {
    context.invalidate()
  }
}

enum EncryptedFileEnvelope {
  static let magic: [UInt8] = [0x4B, 0x4D, 0x53, 0x31] // "KMS1"
  static let version: UInt8 = 1
  static let nonceLength = 12
  static let tagLength = 16
  static let maxAccountBytes = 64 * 1024
  static let maxFileBytes = 16 * 1024 * 1024

  private static let headerPrefixLength = 4 + 1 + 1 + 4

  static func aad(
    version: UInt8,
    policy: SecureStore.Policy,
    account: String,
    service: String
  ) -> Data {
    let accountBytes = Data(account.utf8)
    let serviceBytes = Data(service.utf8)
    var out = Data(capacity: 4 + 1 + 1 + 4 + accountBytes.count + 4 + serviceBytes.count)
    out.append(contentsOf: magic)
    out.append(version)
    out.append(policy.rawValue)
    appendUInt32BE(UInt32(accountBytes.count), to: &out)
    out.append(accountBytes)
    appendUInt32BE(UInt32(serviceBytes.count), to: &out)
    out.append(serviceBytes)
    return out
  }

  static func seal(
    account: String,
    service: String,
    policy: SecureStore.Policy,
    plaintext: Data,
    key: SymmetricKey
  ) throws -> Data {
    let accountBytes = Data(account.utf8)
    guard !accountBytes.isEmpty, accountBytes.count <= maxAccountBytes else {
      throw SecureStore.Failure.failed
    }
    let nonce = AES.GCM.Nonce()
    let aadData = aad(version: version, policy: policy, account: account, service: service)
    let sealed: AES.GCM.SealedBox
    do {
      sealed = try AES.GCM.seal(plaintext, using: key, nonce: nonce, authenticating: aadData)
    } catch {
      throw SecureStore.Failure.failed
    }
    let nonceBytes = Data(sealed.nonce)
    guard nonceBytes.count == nonceLength, sealed.tag.count == tagLength else {
      throw SecureStore.Failure.failed
    }
    let total = headerPrefixLength + accountBytes.count + nonceLength + 4 + sealed.ciphertext.count + tagLength
    guard total <= maxFileBytes else { throw SecureStore.Failure.failed }
    var out = Data(capacity: total)
    out.append(contentsOf: magic)
    out.append(version)
    out.append(policy.rawValue)
    appendUInt32BE(UInt32(accountBytes.count), to: &out)
    out.append(accountBytes)
    out.append(nonceBytes)
    appendUInt32BE(UInt32(sealed.ciphertext.count), to: &out)
    out.append(sealed.ciphertext)
    out.append(sealed.tag)
    return out
  }

  static func decodeHeader(from data: Data) -> (policy: SecureStore.Policy, account: String)? {
    guard data.count >= headerPrefixLength + nonceLength + 4 + tagLength,
          data.count <= maxFileBytes else {
      return nil
    }
    let start = data.startIndex
    guard Array(data[start..<(start + 4)]) == magic,
          data[start + 4] == version,
          let policy = SecureStore.Policy(rawValue: data[start + 5]) else {
      return nil
    }
    let accountLen = readUInt32BE(data, at: start + 6)
    guard accountLen > 0, accountLen <= maxAccountBytes else { return nil }
    let accountStart = start + headerPrefixLength
    let accountEnd = accountStart + accountLen
    guard accountEnd + nonceLength + 4 + tagLength <= data.endIndex else { return nil }
    guard let account = String(bytes: data[accountStart..<accountEnd], encoding: .utf8),
          !account.isEmpty else {
      return nil
    }
    return (policy, account)
  }

  static func open(
    _ data: Data,
    expectedAccount: String,
    service: String,
    key: SymmetricKey
  ) throws -> (SecureStore.Policy, Data) {
    guard let header = decodeHeader(from: data), header.account == expectedAccount else {
      throw SecureStore.Failure.unavailable
    }
    let start = data.startIndex
    let accountLen = readUInt32BE(data, at: start + 6)
    let nonceStart = start + headerPrefixLength + accountLen
    let nonceEnd = nonceStart + nonceLength
    let ctLenOffset = nonceEnd
    let ctLen = readUInt32BE(data, at: ctLenOffset)
    let ctStart = ctLenOffset + 4
    let ctEnd = ctStart + ctLen
    let tagEnd = ctEnd + tagLength
    guard tagEnd == data.endIndex else {
      throw SecureStore.Failure.unavailable
    }
    let aadData = aad(version: version, policy: header.policy, account: header.account, service: service)
    do {
      let nonce = try AES.GCM.Nonce(data: data[nonceStart..<nonceEnd])
      let box = try AES.GCM.SealedBox(
        nonce: nonce,
        ciphertext: data[ctStart..<ctEnd],
        tag: data[ctEnd..<tagEnd]
      )
      let plaintext = try AES.GCM.open(box, using: key, authenticating: aadData)
      return (header.policy, plaintext)
    } catch {
      throw SecureStore.Failure.unavailable
    }
  }

  private static func appendUInt32BE(_ value: UInt32, to data: inout Data) {
    var big = value.bigEndian
    withUnsafeBytes(of: &big) { data.append(contentsOf: $0) }
  }

  private static func readUInt32BE(_ data: Data, at index: Data.Index) -> Int {
    (Int(data[index]) << 24)
      | (Int(data[index + 1]) << 16)
      | (Int(data[index + 2]) << 8)
      | Int(data[index + 3])
  }
}

/// App-local AES-256-GCM encrypted file store bound to this Mac's hardware UUID and per-install key.
final class LocalEncryptedEnvelopeStore {
  private static let deviceKeyFilename = ".device-key"
  private static let deviceKeyBytes = 32
  private static let envelopeExtension = ".dat"

  private let service: String
  private let baseDirectoryURL: URL
  private let serviceDirectoryURL: URL
  private let deviceIdentifierProvider: DeviceIdentifierProviding
  private let lock = NSLock()

  init(
    service: String,
    baseDirectoryURL: URL = LocalEncryptedEnvelopeStore.defaultBaseDirectoryURL(),
    deviceIdentifierProvider: DeviceIdentifierProviding = IOKitDeviceIdentifierProvider()
  ) {
    self.service = service
    self.baseDirectoryURL = baseDirectoryURL
    self.serviceDirectoryURL = baseDirectoryURL.appendingPathComponent(
      Self.sha256Hex(service),
      isDirectory: true
    )
    self.deviceIdentifierProvider = deviceIdentifierProvider
  }

  static func defaultBaseDirectoryURL() -> URL {
    let support = (try? FileManager.default.url(
      for: .applicationSupportDirectory,
      in: .userDomainMask,
      appropriateFor: nil,
      create: false
    )) ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
      .appendingPathComponent("Library", isDirectory: true)
      .appendingPathComponent("Application Support", isDirectory: true)
    return support
      .appendingPathComponent("keeva", isDirectory: true)
      .appendingPathComponent("secure_store", isDirectory: true)
  }

  func write(account: String, policy: SecureStore.Policy, plaintext: Data) throws {
    guard !account.isEmpty, account.utf8.count <= EncryptedFileEnvelope.maxAccountBytes else {
      throw SecureStore.Failure.failed
    }
    try lock.withLock {
      let dirFD = try ensureServiceDirectoryFD()
      defer { Darwin.close(dirFD) }
      guard let key = try loadOrCreateKey(dirFD: dirFD, createIfMissing: true) else {
        throw SecureStore.Failure.unavailable
      }
      let sealed = try EncryptedFileEnvelope.seal(
        account: account,
        service: service,
        policy: policy,
        plaintext: plaintext,
        key: key
      )
      try writeFileAtomically(sealed, named: Self.filename(for: account), in: dirFD)
    }
  }

  func read(account: String) throws -> (SecureStore.Policy, Data)? {
    guard !account.isEmpty else { return nil }
    return try lock.withLock {
      guard let dirFD = try openExistingServiceDirectoryFD() else { return nil }
      defer { Darwin.close(dirFD) }
      guard let raw = try readRegularFile(
        named: Self.filename(for: account),
        in: dirFD,
        maxBytes: EncryptedFileEnvelope.maxFileBytes
      ) else {
        return nil
      }
      guard let key = try loadOrCreateKey(dirFD: dirFD, createIfMissing: false) else {
        throw SecureStore.Failure.unavailable
      }
      return try EncryptedFileEnvelope.open(raw, expectedAccount: account, service: service, key: key)
    }
  }

  func delete(account: String) throws {
    guard !account.isEmpty else { return }
    try lock.withLock {
      guard let dirFD = try openExistingServiceDirectoryFD() else { return }
      defer { Darwin.close(dirFD) }
      let status = unlinkat(dirFD, Self.filename(for: account), 0)
      if status != 0 && errno != ENOENT {
        throw SecureStore.Failure.failed
      }
    }
  }

  func list() throws -> [String] {
    try lock.withLock {
      guard let dirFD = try openExistingServiceDirectoryFD() else { return [] }
      defer { Darwin.close(dirFD) }
      let dupFD = dup(dirFD)
      guard dupFD >= 0 else { throw SecureStore.Failure.failed }
      guard let dir = fdopendir(dupFD) else {
        Darwin.close(dupFD)
        throw SecureStore.Failure.failed
      }
      defer { closedir(dir) }

      var accounts = Set<String>()
      while let entry = readdir(dir) {
        let name = withUnsafePointer(to: entry.pointee.d_name) { ptr in
          ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) {
            String(cString: $0)
          }
        }
        guard name.hasSuffix(Self.envelopeExtension), !name.hasPrefix(".") else { continue }
        guard let raw = try? readRegularFile(
          named: name,
          in: dirFD,
          maxBytes: EncryptedFileEnvelope.maxFileBytes
        ) else {
          continue
        }
        if let header = EncryptedFileEnvelope.decodeHeader(from: raw),
           Self.filename(for: header.account) == name {
          accounts.insert(header.account)
        }
      }
      return accounts.sorted()
    }
  }

  private func loadOrCreateKey(dirFD: Int32, createIfMissing: Bool) throws -> SymmetricKey? {
    guard let deviceId = deviceIdentifierProvider.deviceIdentifier(), !deviceId.isEmpty else {
      throw SecureStore.Failure.unavailable
    }
    var rawKey = try readRegularFile(
      named: Self.deviceKeyFilename,
      in: dirFD,
      maxBytes: Self.deviceKeyBytes
    )
    if rawKey == nil {
      guard createIfMissing else { return nil }
      var generated = Data(count: Self.deviceKeyBytes)
      let status = generated.withUnsafeMutableBytes { buffer -> OSStatus in
        guard let base = buffer.baseAddress else { return errSecAllocate }
        return SecRandomCopyBytes(kSecRandomDefault, Self.deviceKeyBytes, base)
      }
      guard status == errSecSuccess else {
        generated.resetBytes(in: generated.indices)
        throw SecureStore.Failure.failed
      }
      do {
        try writeNewExclusiveFileAtomically(generated, named: Self.deviceKeyFilename, in: dirFD)
        rawKey = generated
      } catch let error as POSIXError where error.code == .EEXIST {
        generated.resetBytes(in: generated.indices)
        rawKey = try readRegularFile(
          named: Self.deviceKeyFilename,
          in: dirFD,
          maxBytes: Self.deviceKeyBytes
        )
      } catch {
        generated.resetBytes(in: generated.indices)
        throw SecureStore.Failure.failed
      }
    }
    guard var keyMaterial = rawKey else { return nil }
    defer { keyMaterial.resetBytes(in: keyMaterial.indices) }
    guard keyMaterial.count == Self.deviceKeyBytes else {
      throw SecureStore.Failure.unavailable
    }
    return HKDF<SHA256>.deriveKey(
      inputKeyMaterial: SymmetricKey(data: keyMaterial),
      salt: deviceId,
      info: Data("keeva-secure-store-v1:\(service)".utf8),
      outputByteCount: 32
    )
  }

  private func ensureServiceDirectoryFD() throws -> Int32 {
    try ensureDirectory(baseDirectoryURL)
    try ensureDirectory(serviceDirectoryURL)
    guard let fd = try openExistingServiceDirectoryFD() else {
      throw SecureStore.Failure.failed
    }
    return fd
  }

  private func ensureDirectory(_ url: URL) throws {
    let parent = url.deletingLastPathComponent()
    if !FileManager.default.fileExists(atPath: parent.path) {
      do {
        try FileManager.default.createDirectory(
          at: parent,
          withIntermediateDirectories: true,
          attributes: [.posixPermissions: 0o700]
        )
      } catch {
        throw SecureStore.Failure.failed
      }
    }
    let created = url.withUnsafeFileSystemRepresentation { path -> Int32 in
      guard let path else {
        errno = EINVAL
        return -1
      }
      return mkdir(path, 0o700)
    }
    if created != 0 && errno != EEXIST {
      throw SecureStore.Failure.failed
    }
  }

  private func openExistingServiceDirectoryFD() throws -> Int32? {
    let fd = serviceDirectoryURL.withUnsafeFileSystemRepresentation { path -> Int32 in
      guard let path else {
        errno = EINVAL
        return -1
      }
      return Darwin.open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    }
    if fd < 0 {
      if errno == ENOENT { return nil }
      throw SecureStore.Failure.failed
    }
    var info = stat()
    guard fstat(fd, &info) == 0,
          (info.st_mode & S_IFMT) == S_IFDIR,
          info.st_uid == geteuid() else {
      Darwin.close(fd)
      throw SecureStore.Failure.failed
    }
    if (info.st_mode & 0o777) != 0o700 {
      guard fchmod(fd, 0o700) == 0 else {
        Darwin.close(fd)
        throw SecureStore.Failure.failed
      }
    }
    return fd
  }

  private func readRegularFile(named name: String, in dirFD: Int32, maxBytes: Int) throws -> Data? {
    let fd = openat(dirFD, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
    if fd < 0 {
      if errno == ENOENT { return nil }
      throw SecureStore.Failure.failed
    }
    defer { Darwin.close(fd) }
    var info = stat()
    guard fstat(fd, &info) == 0,
          (info.st_mode & S_IFMT) == S_IFREG,
          info.st_size >= 0,
          info.st_size <= maxBytes else {
      throw SecureStore.Failure.unavailable
    }
    var data = Data()
    data.reserveCapacity(Int(info.st_size))
    var buffer = [UInt8](repeating: 0, count: 16 * 1024)
    defer {
      buffer.withUnsafeMutableBytes { ptr in
        if let base = ptr.baseAddress {
          _ = Darwin.memset_s(base, ptr.count, 0, ptr.count)
        }
      }
    }
    while true {
      let remaining = maxBytes - data.count
      let limit = min(buffer.count, remaining + 1)
      let count = Darwin.read(fd, &buffer, limit)
      if count < 0 {
        if errno == EINTR { continue }
        throw SecureStore.Failure.failed
      }
      if count == 0 { break }
      guard count <= remaining else { throw SecureStore.Failure.unavailable }
      data.append(contentsOf: buffer.prefix(count))
    }
    return data
  }

  private func writeFileAtomically(_ bytes: Data, named target: String, in dirFD: Int32) throws {
    let temp = ".\(target).\(UUID().uuidString).tmp"
    let fd = openat(dirFD, temp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard fd >= 0 else { throw SecureStore.Failure.failed }
    var moved = false
    var closed = false
    defer {
      if !closed { _ = Darwin.close(fd) }
      if !moved { _ = unlinkat(dirFD, temp, 0) }
    }
    try Self.writeAll(bytes, to: fd)
    guard fchmod(fd, 0o600) == 0 else { throw SecureStore.Failure.failed }
    try Self.syncFD(fd)
    guard Darwin.close(fd) == 0 else { throw SecureStore.Failure.failed }
    closed = true
    guard renameat(dirFD, temp, dirFD, target) == 0 else { throw SecureStore.Failure.failed }
    moved = true
    try Self.syncFD(dirFD)
  }

  private func writeNewExclusiveFileAtomically(_ bytes: Data, named target: String, in dirFD: Int32) throws {
    let temp = ".\(target).\(UUID().uuidString).tmp"
    let fd = openat(dirFD, temp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard fd >= 0 else { throw SecureStore.Failure.failed }
    var moved = false
    var closed = false
    defer {
      if !closed { _ = Darwin.close(fd) }
      if !moved { _ = unlinkat(dirFD, temp, 0) }
    }
    try Self.writeAll(bytes, to: fd)
    guard fchmod(fd, 0o600) == 0 else { throw SecureStore.Failure.failed }
    try Self.syncFD(fd)
    guard Darwin.close(fd) == 0 else { throw SecureStore.Failure.failed }
    closed = true
    if renameatx_np(dirFD, temp, dirFD, target, UInt32(RENAME_EXCL)) != 0 {
      if errno == EEXIST { throw POSIXError(.EEXIST) }
      throw SecureStore.Failure.failed
    }
    moved = true
    try Self.syncFD(dirFD)
  }

  private static func writeAll(_ bytes: Data, to fd: Int32) throws {
    try bytes.withUnsafeBytes { raw in
      guard let base = raw.baseAddress else { return }
      var offset = 0
      while offset < raw.count {
        let written = Darwin.write(fd, base.advanced(by: offset), raw.count - offset)
        if written < 0 {
          if errno == EINTR { continue }
          throw SecureStore.Failure.failed
        }
        guard written > 0 else { throw SecureStore.Failure.failed }
        offset += written
      }
    }
  }

  private static func syncFD(_ fd: Int32) throws {
    if fcntl(fd, F_FULLFSYNC, 0) == 0 { return }
    guard errno == ENOTSUP else { throw SecureStore.Failure.failed }
    guard fsync(fd) == 0 else { throw SecureStore.Failure.failed }
  }

  static func filename(for account: String) -> String {
    sha256Hex(account) + envelopeExtension
  }

  static func sha256Hex(_ input: String) -> String {
    SHA256.hash(data: Data(input.utf8))
      .map { String(format: "%02x", $0) }
      .joined()
  }
}

extension SecureStore {
  enum Policy: UInt8, Equatable {
    case whenUnlockedThisDeviceOnly = 1
    case biometryCurrentSet = 2

    var rawName: String {
      switch self {
      case .whenUnlockedThisDeviceOnly: return "whenUnlockedThisDeviceOnly"
      case .biometryCurrentSet: return "biometryCurrentSet"
      }
    }

    init?(name: String) {
      switch name {
      case "whenUnlockedThisDeviceOnly": self = .whenUnlockedThisDeviceOnly
      case "biometryCurrentSet": self = .biometryCurrentSet
      default: return nil
      }
    }
  }

  struct Envelope: Equatable {
    private static let magic: [UInt8] = [0x4B, 0x4C, 0x53, 0x31] // "KLS1"
    private static let headerSize = 7

    let policy: Policy
    let domainState: Data
    let payload: Data

    init?(policy: Policy, domainState: Data, payload: Data) {
      switch policy {
      case .whenUnlockedThisDeviceOnly:
        guard domainState.isEmpty else { return nil }
      case .biometryCurrentSet:
        guard !domainState.isEmpty, domainState.count <= Int(UInt16.max) else { return nil }
      }
      self.policy = policy
      self.domainState = domainState
      self.payload = payload
    }

    func encode() -> Data {
      var data = Data(capacity: Self.headerSize + domainState.count + payload.count)
      data.append(contentsOf: Self.magic)
      data.append(policy.rawValue)
      let length = UInt16(domainState.count).bigEndian
      withUnsafeBytes(of: length) { data.append(contentsOf: $0) }
      data.append(domainState)
      data.append(payload)
      return data
    }

    static func decode(_ data: Data) -> Envelope? {
      guard data.count >= headerSize else { return nil }
      let magic = Array(data.prefix(4))
      guard magic == Self.magic else { return nil }
      guard let policy = Policy(rawValue: data[data.startIndex + 4]) else { return nil }
      let lenStart = data.startIndex + 5
      let domainLen = (Int(data[lenStart]) << 8) | Int(data[lenStart + 1])
      let domainStart = data.startIndex + headerSize
      let payloadStart = domainStart + domainLen
      guard payloadStart <= data.endIndex else { return nil }
      let domainState = Data(data[domainStart..<payloadStart])
      let payload = Data(data[payloadStart..<data.endIndex])
      return Envelope(policy: policy, domainState: domainState, payload: payload)
    }
  }

  struct Failure: Error, Equatable {
    enum Kind: String, Equatable {
      case cancelled, notFound, unavailable, failed
    }

    let kind: Kind
    let systemError: PlatformSystemErrorDetail?

    var rawValue: String { kind.rawValue }
    var details: [String: Any]? { systemError?.detailsDictionary }

    static let cancelled = Failure(.cancelled)
    static let notFound = Failure(.notFound)
    static let unavailable = Failure(.unavailable)
    static let failed = Failure(.failed)

    init(_ kind: Kind, systemError: PlatformSystemErrorDetail? = nil) {
      self.kind = kind
      self.systemError = systemError
    }

    init(_ status: OSStatus) {
      let kind: Kind
      switch status {
      case errSecUserCanceled: kind = .cancelled
      case errSecItemNotFound: kind = .notFound
      case errSecNotAvailable, errSecInteractionNotAllowed, errSecMissingEntitlement,
           errSecUnimplemented, errSecNoAccessForItem: kind = .unavailable
      default: kind = .failed
      }
      self.kind = kind
      self.systemError = PlatformSystemErrorDetail(domain: .osStatus, code: status)
    }

    init(laError: LAError) {
      let kind: Kind
      switch laError.code {
      case .userCancel, .appCancel, .systemCancel, .userFallback: kind = .cancelled
      case .biometryNotAvailable, .biometryNotEnrolled, .biometryLockout,
           .passcodeNotSet, .notInteractive: kind = .unavailable
      default: kind = .failed
      }
      self.kind = kind
      self.systemError = Int32(exactly: laError.errorCode).map {
        PlatformSystemErrorDetail(domain: .localAuthentication, code: $0)
      }
    }
  }
}
