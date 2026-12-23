import Foundation
import LocalAuthentication
import Security

/// App-local encrypted storage for device-bound secrets and RAM-only storage for biometric secrets.
final class SecureStore {
  private let service: String
  private let fileStore: LocalEncryptedEnvelopeStore
  private let biometricStorage: InMemoryBiometricStorage
  private let makeContext: () -> BiometricAuthContext
  private let lock = NSLock()
  private var contexts: [ObjectIdentifier: BiometricAuthContext] = [:]
  private var authGeneration: UInt64 = 0
  private var closing = false

  init(
    service: String,
    makeContext: @escaping () -> BiometricAuthContext = { LABiometricAuthContext() },
    storageDirectory: URL = LocalEncryptedEnvelopeStore.defaultBaseDirectoryURL(),
    biometricStorage: InMemoryBiometricStorage = .shared,
    deviceIdentifierProvider: DeviceIdentifierProviding = IOKitDeviceIdentifierProvider()
  ) {
    self.service = service
    self.makeContext = makeContext
    self.biometricStorage = biometricStorage
    self.fileStore = LocalEncryptedEnvelopeStore(
      service: service,
      baseDirectoryURL: storageDirectory,
      deviceIdentifierProvider: deviceIdentifierProvider
    )
  }

  func currentAuthGeneration() -> UInt64 {
    lock.withLock { authGeneration }
  }

  func cancelAuthentication(closingStore: Bool = false) {
    lock.lock()
    authGeneration &+= 1
    if closingStore { closing = true }
    let pending = Array(contexts.values)
    contexts.removeAll()
    lock.unlock()
    for context in pending { context.invalidate() }
  }

  private func withContext<T>(
    expectedGeneration: UInt64? = nil,
    _ operation: (BiometricAuthContext) async throws -> T
  ) async throws -> T {
    let context = makeContext()
    let id = ObjectIdentifier(context)
    try lock.withLock {
      guard !closing else { throw Failure.cancelled }
      if let expectedGeneration, authGeneration != expectedGeneration {
        throw Failure.cancelled
      }
      contexts[id] = context
    }
    defer { _ = lock.withLock { contexts.removeValue(forKey: id) } }
    context.interactionNotAllowed = true
    return try await operation(context)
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

  func put(
    _ account: String,
    _ bytes: Data,
    policy policyName: String,
    prompt: String = "",
    authGeneration expectedGeneration: UInt64? = nil
  ) async throws {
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

    case .biometryCurrentSet:
      guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        throw Failure(errSecInteractionNotAllowed)
      }
      try await withContext(expectedGeneration: expectedGeneration) { context in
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
      }
    }
  }

  func get(_ account: String, prompt: String, authGeneration expectedGeneration: UInt64? = nil) async throws -> Data {
    try await withContext(expectedGeneration: expectedGeneration) { context in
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

      throw Failure.notFound
    }
  }

  func delete(_ account: String) throws {
    biometricStorage.delete(service: service, account: account)
    try fileStore.delete(account: account)
  }

  func list() throws -> [String] {
    var accounts = Set<String>(biometricStorage.list(service: service))
    accounts.formUnion(try fileStore.list())
    return accounts.sorted()
  }
}
