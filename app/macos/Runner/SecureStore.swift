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

  private func authenticated<T>(_ operation: (LAContext) throws -> T) throws -> T {
    let context = LAContext()
    let id = ObjectIdentifier(context)
    lock.lock()
    guard !closing else { lock.unlock(); throw Failure.cancelled }
    contexts[id] = context
    lock.unlock()
    defer {
      lock.lock()
      contexts.removeValue(forKey: id)
      lock.unlock()
    }
    return try operation(context)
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

  func put(_ account: String, _ bytes: Data) throws {
    try authenticated { context in
      var error: Unmanaged<CFError>?
      guard let control = SecAccessControlCreateWithFlags(
        nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .biometryCurrentSet, &error)
      else {
        _ = error?.takeRetainedValue()
        throw Failure.unavailable
      }
      var item = query(account)
      item[kSecAttrAccessControl as String] = control
      item[kSecValueData as String] = bytes
      var status = SecItemAdd(item as CFDictionary, nil)
      if status == errSecDuplicateItem {
        // Keep the original ACL and value when a replacement fails.
        var existing = query(account)
        existing[kSecUseAuthenticationContext as String] = context
        status = SecItemUpdate(existing as CFDictionary, [kSecValueData: bytes] as CFDictionary)
      }
      guard status == errSecSuccess else { throw Failure(status) }
    }
  }

  func get(_ account: String) throws -> Data {
    try authenticated { context in
      context.localizedReason = "读取钥匙串条目"
      var item = query(account)
      item[kSecReturnData as String] = true
      item[kSecMatchLimit as String] = kSecMatchLimitOne
      item[kSecUseAuthenticationContext as String] = context
      var out: CFTypeRef?
      let status = SecItemCopyMatching(item as CFDictionary, &out)
      guard status == errSecSuccess else { throw Failure(status) }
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
