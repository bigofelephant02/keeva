import Foundation
import LocalAuthentication
import Security

/// A non-synchronizing login Keychain namespace on this device with explicit policy envelopes.
final class SecureStore {
  private let service: String
  private let storage: KeychainItemStorage
  private let makeContext: () -> BiometricAuthContext
  private let lock = NSLock()
  private var contexts: [ObjectIdentifier: BiometricAuthContext] = [:]
  private var closing = false

  init(
    service: String,
    storage: KeychainItemStorage = SecurityKeychainStorage(),
    makeContext: @escaping () -> BiometricAuthContext = { LABiometricAuthContext() }
  ) {
    self.service = service
    self.storage = storage
    self.makeContext = makeContext
  }

  func cancelAuthentication(closingStore: Bool = false) {
    lock.lock()
    if closingStore { closing = true }
    let pending = Array(contexts.values)
    contexts.removeAll()
    lock.unlock()
    for context in pending { context.invalidate() }
  }

  private func withContext<T>(_ operation: (BiometricAuthContext) async throws -> T) async throws -> T {
    let context = makeContext()
    let id = ObjectIdentifier(context)
    try lock.withLock {
      guard !closing else { throw Failure.cancelled }
      contexts[id] = context
    }
    defer { _ = lock.withLock { contexts.removeValue(forKey: id) } }
    context.interactionNotAllowed = true
    return try await operation(context)
  }

  private func query(_ account: String? = nil) -> [String: Any] {
    var query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
    ]
    if let account { query[kSecAttrAccount as String] = account }
    return query
  }

  private static func parsePolicy(from attributes: [String: Any]) -> Policy? {
    guard let raw = attributes[kSecAttrGeneric as String] as? Data,
          let name = String(data: raw, encoding: .utf8)
    else { return nil }
    return Policy(name: name)
  }

  private func readStoredPolicy(account: String) throws -> Policy {
    var query = query(account)
    query[kSecReturnAttributes as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    let (status, out) = storage.copyMatching(query)
    guard status == errSecSuccess else { throw Failure(status) }
    guard let attributes = out as? [String: Any],
          let policy = Self.parsePolicy(from: attributes)
    else { throw Failure.unavailable }
    return policy
  }

  private func readStoredPolicyAndData(account: String) throws -> (Policy, Data) {
    var query = query(account)
    query[kSecReturnAttributes as String] = true
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    let (status, out) = storage.copyMatching(query)
    guard status == errSecSuccess else { throw Failure(status) }
    guard let attributes = out as? [String: Any],
          let policy = Self.parsePolicy(from: attributes),
          let bytes = attributes[kSecValueData as String] as? Data
    else { throw Failure.unavailable }
    return (policy, bytes)
  }

  func unwrapBiometryEnvelope(
    _ data: Data,
    authenticatedDomainState: Data,
    account: String
  ) throws -> Data {
    guard let envelope = Envelope.decode(data),
          envelope.policy == .biometryCurrentSet
    else { throw Failure.unavailable }
    if envelope.domainState != authenticatedDomainState {
      try? delete(account)
      throw Failure.notFound
    }
    return envelope.payload
  }

  private func ensureContextActive(_ context: BiometricAuthContext) throws {
    let active = lock.withLock { !closing && contexts[ObjectIdentifier(context)] != nil }
    guard active else { throw Failure.cancelled }
  }

  private func authenticateBiometrics(
    using context: BiometricAuthContext,
    prompt: String
  ) async throws -> Data {
    guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw Failure(errSecInteractionNotAllowed)
    }
    do {
      try context.canEvaluateBiometrics()
    } catch let failure as Failure {
      throw failure
    } catch let error as LAError {
      throw Failure(laError: error)
    } catch {
      throw Failure(.unavailable, systemError: PlatformSystemErrorDetail.fromNSError(error as NSError))
    }
    context.interactionNotAllowed = false
    do {
      guard try await context.evaluateBiometrics(localizedReason: prompt)
      else { throw Failure.failed }
    } catch let error as LAError {
      if lock.withLock({ closing || contexts[ObjectIdentifier(context)] == nil }) {
        throw Failure(.cancelled, systemError: Int32(exactly: error.errorCode).map {
          PlatformSystemErrorDetail(domain: .localAuthentication, code: $0)
        })
      }
      throw Failure(laError: error)
    } catch let failure as Failure {
      throw failure
    } catch {
      if lock.withLock({ closing || contexts[ObjectIdentifier(context)] == nil }) {
        throw Failure(.cancelled, systemError: PlatformSystemErrorDetail.fromNSError(error as NSError))
      }
      throw Failure(.failed, systemError: PlatformSystemErrorDetail.fromNSError(error as NSError))
    }
    try ensureContextActive(context)
    guard let authenticatedDomainState = context.evaluatedPolicyDomainState,
          !authenticatedDomainState.isEmpty else {
      throw Failure.unavailable
    }
    return authenticatedDomainState
  }

  func put(_ account: String, _ bytes: Data, policy policyName: String, prompt: String = "") async throws {
    guard let policy = Policy(name: policyName) else { throw Failure.unavailable }
    switch policy {
    case .whenUnlockedThisDeviceOnly:
      guard let envelope = Envelope(
        policy: .whenUnlockedThisDeviceOnly,
        domainState: Data(),
        payload: bytes
      ) else { throw Failure.unavailable }
      var encoded = envelope.encode()
      defer { encoded.resetBytes(in: encoded.indices) }
      let policyData = Data(policy.rawName.utf8)
      let local = query(account)
      var item = local
      item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
      item[kSecAttrGeneric as String] = policyData
      item[kSecValueData as String] = encoded
      var status = storage.add(item)
      if status == errSecDuplicateItem {
        let changes: [String: Any] = [
          kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
          kSecAttrGeneric as String: policyData,
          kSecValueData as String: encoded,
        ]
        status = storage.update(local, with: changes)
      }
      guard status == errSecSuccess else { throw Failure(status) }

    case .biometryCurrentSet:
      guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        throw Failure(errSecInteractionNotAllowed)
      }
      try await withContext { context in
        let domainState = try await authenticateBiometrics(using: context, prompt: prompt)
        guard let envelope = Envelope(
          policy: .biometryCurrentSet,
          domainState: domainState,
          payload: bytes
        ) else { throw Failure.unavailable }
        var encoded = envelope.encode()
        defer { encoded.resetBytes(in: encoded.indices) }
        try ensureContextActive(context)
        var item = query(account)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        item[kSecAttrGeneric as String] = Data(policy.rawName.utf8)
        item[kSecValueData as String] = encoded
        var status = storage.add(item)
        if status == errSecDuplicateItem {
          try delete(account)
          status = storage.add(item)
        }
        guard status == errSecSuccess else { throw Failure(status) }
      }
    }
  }

  func get(_ account: String, prompt: String) async throws -> Data {
    try await withContext { context in
      let storedPolicy = try readStoredPolicy(account: account)
      switch storedPolicy {
      case .whenUnlockedThisDeviceOnly:
        let (_, raw) = try readStoredPolicyAndData(account: account)
        guard let envelope = Envelope.decode(raw),
              envelope.policy == .whenUnlockedThisDeviceOnly
        else { throw Failure.unavailable }
        return envelope.payload

      case .biometryCurrentSet:
        let authenticatedDomainState = try await authenticateBiometrics(using: context, prompt: prompt)
        let (_, raw) = try readStoredPolicyAndData(account: account)
        return try unwrapBiometryEnvelope(
          raw,
          authenticatedDomainState: authenticatedDomainState,
          account: account
        )
      }
    }
  }

  func delete(_ account: String) throws {
    let status = storage.delete(query(account))
    guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status) }
  }

  func list() throws -> [String] {
    var item = query()
    item[kSecReturnAttributes as String] = true
    item[kSecMatchLimit as String] = kSecMatchLimitAll
    let (status, out) = storage.copyMatching(item)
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
