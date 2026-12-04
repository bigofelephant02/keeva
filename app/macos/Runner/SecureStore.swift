import Foundation
import LocalAuthentication
import Security

/// A non-synchronizing Data Protection Keychain namespace on this device.
final class SecureStore {
  private let service: String
  private let lock = NSLock()
  private var contexts: [ObjectIdentifier: LAContext] = [:]
  private var closing = false

  init(service: String) { self.service = service }

  func cancelAuthentication(closingStore: Bool = false) {
    lock.lock()
    if closingStore { closing = true }
    let pending = Array(contexts.values)
    contexts.removeAll()
    lock.unlock()
    for context in pending { context.invalidate() }
  }

  private func withContext<T>(_ operation: (LAContext) async throws -> T) async throws -> T {
    let context = LAContext()
    let id = ObjectIdentifier(context)
    try lock.withLock {
      guard !closing else { throw Failure.cancelled }
      contexts[id] = context
    }
    defer { _ = lock.withLock { contexts.removeValue(forKey: id) } }
    context.interactionNotAllowed = true
    return try await operation(context)
  }

  /// Security may present its own dialog if allowed to interact. Keep the prompt
  /// in LocalAuthentication so invalidate() can finish it during window shutdown.
  func perform(_ reason: String, using context: LAContext,
                       operation: () -> OSStatus) async throws {
    var status = operation()
    if status == errSecInteractionNotAllowed && !reason.isEmpty {
      context.interactionNotAllowed = false
      do {
        guard try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
                                               localizedReason: reason) else { throw Failure.failed }
      } catch let error as LAError {
        if lock.withLock({ contexts[ObjectIdentifier(context)] == nil }) {
          throw Failure(.cancelled, systemError: Int32(exactly: error.errorCode).map {
            PlatformSystemErrorDetail(domain: .localAuthentication, code: $0)
          })
        }
        throw Failure(laError: error)
      } catch {
        throw Failure(.failed, systemError: PlatformSystemErrorDetail.fromNSError(error as NSError))
      }
      context.interactionNotAllowed = true
      status = operation()
    }
    guard status == errSecSuccess else { throw Failure(status) }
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

  private func query(_ account: String? = nil) -> [String: Any] {
    var query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrSynchronizable as String: false,
      kSecUseDataProtectionKeychain as String: true,
    ]
    if let account { query[kSecAttrAccount as String] = account }
    return query
  }

  /// 把 Rust 传入的策略标识映射为系统访问控制标志。未知标识如实报不可用，不自行选定。
  private static func flags(for policy: String) -> SecAccessControlCreateFlags? {
    switch policy {
    case "biometryCurrentSet": return .biometryCurrentSet
    default: return nil
    }
  }

  func put(_ account: String, _ bytes: Data, policy: String) async throws {
    try await withContext { context in
      if policy == "whenUnlockedThisDeviceOnly" {
        var local = query(account)
        local[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        local[kSecUseAuthenticationContext as String] = context
        var item = local
        item[kSecValueData as String] = bytes
        var status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem {
          let changes = [kSecValueData as String: bytes]
          status = SecItemUpdate(local as CFDictionary, changes as CFDictionary)
        }
        guard status == errSecSuccess else { throw Failure(status) }
        return
      }
      guard let flags = Self.flags(for: policy) else { throw Failure.unavailable }
      var error: Unmanaged<CFError>?
      guard let control = SecAccessControlCreateWithFlags(
        nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, flags, &error)
      else {
        let cfError = error?.takeRetainedValue()
        let detail = cfError.flatMap { PlatformSystemErrorDetail.fromNSError($0 as Error as NSError) }
        throw Failure(.unavailable, systemError: detail)
      }
      var item = query(account)
      item[kSecAttrAccessControl as String] = control
      item[kSecValueData as String] = bytes
      item[kSecUseAuthenticationContext as String] = context
      var status = SecItemAdd(item as CFDictionary, nil)
      if status == errSecDuplicateItem {
        // Recreate the ACL. Updating data alone leaves the old biometric set in effect.
        try delete(account)
        status = SecItemAdd(item as CFDictionary, nil)
      }
      guard status == errSecSuccess else { throw Failure(status) }
    }
  }

  func get(_ account: String, prompt: String) async throws -> Data {
    try await withContext { context in
      var item = query(account)
      item[kSecReturnData as String] = true
      item[kSecMatchLimit as String] = kSecMatchLimitOne
      item[kSecUseAuthenticationContext as String] = context
      var out: CFTypeRef?
      try await perform(prompt, using: context) {
        SecItemCopyMatching(item as CFDictionary, &out)
      }
      guard let bytes = out as? Data else { throw Failure.failed }
      return bytes
    }
  }

  func delete(_ account: String) throws {
    let status = SecItemDelete(query(account) as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status) }
  }

  func list() throws -> [String] {
    let context = LAContext()
    context.interactionNotAllowed = true
    var item = query()
    item[kSecReturnAttributes as String] = true
    item[kSecMatchLimit as String] = kSecMatchLimitAll
    item[kSecUseAuthenticationContext as String] = context
    var out: CFTypeRef?
    let status = SecItemCopyMatching(item as CFDictionary, &out)
    return try Self.accounts(status: status, items: out)
  }

  static func accounts(status: OSStatus, items: CFTypeRef?) throws -> [String] {
    if status == errSecItemNotFound { return [] }
    guard status == errSecSuccess else { throw Failure(status) }
    guard let records = items as? [[String: Any]] else { throw Failure.failed }
    return try records.map { record in
      guard let account = record[kSecAttrAccount as String] as? String else { throw Failure.failed }
      return account
    }
  }
}
