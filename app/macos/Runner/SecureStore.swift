import Foundation
import LocalAuthentication
import Security

/// App-local encrypted storage for device-bound secrets and RAM-only storage for biometric secrets.
/// Existing legacy login Keychain records are transparently migrated on read and cleaned up.
final class SecureStore {
  private let service: String
  private let fileStore: LocalEncryptedEnvelopeStore
  private let biometricStorage: InMemoryBiometricStorage
  private let legacyStorage: KeychainItemStorage?
  private let makeContext: () -> BiometricAuthContext
  private let lock = NSLock()
  private var contexts: [ObjectIdentifier: BiometricAuthContext] = [:]
  private var closing = false

  init(
    service: String,
    storage: KeychainItemStorage? = SecurityKeychainStorage(),
    makeContext: @escaping () -> BiometricAuthContext = { LABiometricAuthContext() },
    storageDirectory: URL = LocalEncryptedEnvelopeStore.defaultBaseDirectoryURL(),
    biometricStorage: InMemoryBiometricStorage = .shared,
    deviceIdentifierProvider: DeviceIdentifierProviding = IOKitDeviceIdentifierProvider()
  ) {
    self.service = service
    self.legacyStorage = storage
    self.makeContext = makeContext
    self.biometricStorage = biometricStorage
    self.fileStore = LocalEncryptedEnvelopeStore(
      service: service,
      baseDirectoryURL: storageDirectory,
      deviceIdentifierProvider: deviceIdentifierProvider
    )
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

  private func legacyQuery(_ account: String? = nil) -> [String: Any] {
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

  private func readLegacyPolicy(account: String, from storage: KeychainItemStorage) throws -> Policy {
    var query = legacyQuery(account)
    query[kSecReturnAttributes as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    let (status, out) = storage.copyMatching(query)
    guard status == errSecSuccess else { throw Failure(status) }
    guard let attributes = out as? [String: Any],
          let policy = Self.parsePolicy(from: attributes)
    else { throw Failure.unavailable }
    return policy
  }

  private func readLegacyPolicyAndData(
    account: String,
    from storage: KeychainItemStorage
  ) throws -> (Policy, Data) {
    var query = legacyQuery(account)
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
    guard !account.isEmpty else { throw Failure.failed }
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
      try fileStore.write(account: account, policy: .whenUnlockedThisDeviceOnly, plaintext: encoded)
      biometricStorage.delete(service: service, account: account)
      if let legacyStorage {
        _ = legacyStorage.delete(legacyQuery(account))
      }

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
        biometricStorage.set(encoded, service: service, account: account)
        try? fileStore.delete(account: account)
        if let legacyStorage {
          _ = legacyStorage.delete(legacyQuery(account))
        }
      }
    }
  }

  func get(_ account: String, prompt: String) async throws -> Data {
    try await withContext { context in
      if biometricStorage.get(service: service, account: account) != nil {
        let authenticatedDomainState = try await authenticateBiometrics(using: context, prompt: prompt)
        guard var raw = biometricStorage.get(service: service, account: account) else {
          throw Failure.notFound
        }
        defer { raw.resetBytes(in: raw.indices) }
        return try unwrapBiometryEnvelope(
          raw,
          authenticatedDomainState: authenticatedDomainState,
          account: account
        )
      }

      if let (storedPolicy, rawRead) = try fileStore.read(account: account) {
        var raw = rawRead
        defer { raw.resetBytes(in: raw.indices) }
        guard storedPolicy == .whenUnlockedThisDeviceOnly,
              let envelope = Envelope.decode(raw),
              envelope.policy == .whenUnlockedThisDeviceOnly else {
          throw Failure.unavailable
        }
        return envelope.payload
      }

      guard let legacyStorage else { throw Failure.notFound }
      let legacyPolicy = try readLegacyPolicy(account: account, from: legacyStorage)
      switch legacyPolicy {
      case .biometryCurrentSet:
        // Biometric secrets are RAM-only across restarts; purge legacy login Keychain items silently.
        _ = legacyStorage.delete(legacyQuery(account))
        throw Failure.notFound

      case .whenUnlockedThisDeviceOnly:
        var (confirmedPolicy, raw) = try readLegacyPolicyAndData(account: account, from: legacyStorage)
        defer { raw.resetBytes(in: raw.indices) }
        guard confirmedPolicy == .whenUnlockedThisDeviceOnly,
              let envelope = Envelope.decode(raw),
              envelope.policy == .whenUnlockedThisDeviceOnly else {
          throw Failure.unavailable
        }
        if (try? fileStore.write(account: account, policy: .whenUnlockedThisDeviceOnly, plaintext: raw)) != nil {
          _ = legacyStorage.delete(legacyQuery(account))
        }
        return envelope.payload
      }
    }
  }

  func delete(_ account: String) throws {
    biometricStorage.delete(service: service, account: account)
    try fileStore.delete(account: account)
    if let legacyStorage {
      let status = legacyStorage.delete(legacyQuery(account))
      guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status) }
    }
  }

  func list() throws -> [String] {
    var accounts = Set<String>(biometricStorage.list(service: service))
    accounts.formUnion(try fileStore.list())
    if let legacyStorage {
      var item = legacyQuery()
      item[kSecReturnAttributes as String] = true
      item[kSecMatchLimit as String] = kSecMatchLimitAll
      let (status, out) = legacyStorage.copyMatching(item)
      if status == errSecSuccess, let records = out as? [[String: Any]] {
        for record in records {
          guard let account = record[kSecAttrAccount as String] as? String else { throw Failure.failed }
          if Self.parsePolicy(from: record) == .biometryCurrentSet {
            _ = legacyStorage.delete(legacyQuery(account))
            continue
          }
          accounts.insert(account)
        }
      } else if status != errSecItemNotFound {
        throw Failure(status)
      }
    }
    return accounts.sorted()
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
