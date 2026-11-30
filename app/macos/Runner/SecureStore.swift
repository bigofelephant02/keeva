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

  func cancelAuthentication() {
    lock.lock()
    closing = true
    let pending = Array(contexts.values)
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
  private func perform(_ reason: String, using context: LAContext,
                       operation: () -> OSStatus) async throws {
    var status = operation()
    if status == errSecInteractionNotAllowed {
      context.interactionNotAllowed = false
      do {
        guard try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
                                               localizedReason: reason) else { throw Failure.failed }
      } catch let error as LAError {
        if lock.withLock({ closing }) { throw Failure.cancelled }
        switch error.code {
        case .userCancel, .appCancel, .systemCancel, .userFallback: throw Failure.cancelled
        case .biometryNotAvailable, .biometryNotEnrolled, .biometryLockout,
             .passcodeNotSet, .notInteractive: throw Failure.unavailable
        default: throw Failure.failed
        }
      }
      context.interactionNotAllowed = true
      status = operation()
    }
    guard status == errSecSuccess else { throw Failure(status) }
  }

  enum Failure: String, Error {
    case cancelled, notFound, unavailable, failed

    init(_ status: OSStatus) {
      switch status {
      case errSecUserCanceled: self = .cancelled
      case errSecItemNotFound: self = .notFound
      case errSecNotAvailable, errSecInteractionNotAllowed, errSecMissingEntitlement,
           errSecUnimplemented, errSecNoAccessForItem: self = .unavailable
      default: self = .failed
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
      guard let flags = Self.flags(for: policy) else { throw Failure.unavailable }
      var error: Unmanaged<CFError>?
      guard let control = SecAccessControlCreateWithFlags(
        nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, flags, &error)
      else {
        _ = error?.takeRetainedValue()
        throw Failure.unavailable
      }
      var item = query(account)
      item[kSecAttrAccessControl as String] = control
      item[kSecValueData as String] = bytes
      item[kSecUseAuthenticationContext as String] = context
      let status = SecItemAdd(item as CFDictionary, nil)
      if status == errSecDuplicateItem {
        // Keep the original ACL and value when a replacement fails.
        var existing = query(account)
        existing[kSecUseAuthenticationContext as String] = context
        try await perform("更新钥匙串条目", using: context) {
          SecItemUpdate(existing as CFDictionary, [kSecValueData: bytes] as CFDictionary)
        }
        return
      }
      guard status == errSecSuccess else { throw Failure(status) }
    }
  }

  func get(_ account: String) async throws -> Data {
    try await withContext { context in
      var item = query(account)
      item[kSecReturnData as String] = true
      item[kSecMatchLimit as String] = kSecMatchLimitOne
      item[kSecUseAuthenticationContext as String] = context
      var out: CFTypeRef?
      try await perform("读取钥匙串条目", using: context) {
        SecItemCopyMatching(item as CFDictionary, &out)
      }
      guard let bytes = out as? Data else { throw Failure.failed }
      return bytes
    }
  }

  func delete(_ account: String) throws {
    let status = SecItemDelete(query(account) as CFDictionary)
    guard status == errSecSuccess else { throw Failure(status) }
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
