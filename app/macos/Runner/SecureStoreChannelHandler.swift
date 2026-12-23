import Foundation
import LocalAuthentication

final class SecureStoreChannelHandler: PlatformMethodHandling {
  private let store: SecureStore
  private let makeBiometricContext: () -> BiometricAuthContext

  init(
    store: SecureStore,
    makeBiometricContext: @escaping () -> BiometricAuthContext = { LABiometricAuthContext() }
  ) {
    self.store = store
    self.makeBiometricContext = makeBiometricContext
  }

  func cancelAuthentication(closingStore: Bool = false) {
    store.cancelAuthentication(closingStore: closingStore)
  }

  func handle(method: String, arguments: Any?, reply: @escaping PlatformReply) -> Bool {
    let args = arguments as? [String: Any] ?? [:]
    switch method {
    case "keychainPut":
      guard let account = args["account"] as? String,
            let bytes = PlatformChannelArguments.bytes(args["bytes"]),
            let policy = args["policy"] as? String,
            let prompt = args["prompt"] as? String else {
        reply(.failure(.invalidArgument))
        return true
      }
      let authGeneration = store.currentAuthGeneration()
      runAsync(reply) { [store] in
        try await store.put(
          account,
          bytes,
          policy: policy,
          prompt: prompt,
          authGeneration: authGeneration
        )
        return nil
      }
    case "keychainGet":
      guard let account = args["account"] as? String,
            let prompt = args["prompt"] as? String else {
        reply(.failure(.invalidArgument))
        return true
      }
      let authGeneration = store.currentAuthGeneration()
      runAsync(reply) { [store] in
        PlatformBytes(try await store.get(account, prompt: prompt, authGeneration: authGeneration))
      }
    case "keychainDelete":
      guard let account = args["account"] as? String else {
        reply(.failure(.invalidArgument))
        return true
      }
      runAsync(reply) { [store] in
        try store.delete(account)
        return nil
      }
    case "keychainList":
      runAsync(reply) { [store] in
        try store.list()
      }
    case "biometricCapability":
      runAsync(reply) { [makeBiometricContext] in
        let context = makeBiometricContext()
        do {
          try context.canEvaluateBiometrics()
        } catch {
          return "unavailable"
        }
        switch context.biometryType {
        case .touchID:
          return "touchId"
        case .faceID:
          return "faceId"
        default:
          return "other"
        }
      }
    default:
      return false
    }
    return true
  }

  private func runAsync(_ reply: @escaping PlatformReply, _ work: @escaping () async throws -> Any?) {
    Task.detached(priority: .userInitiated) {
      let outcome: Result<Any?, PlatformChannelError>
      do {
        outcome = .success(try await work())
      } catch let failure as SecureStore.Failure {
        outcome = .failure(PlatformChannelError(code: failure.rawValue, systemError: failure.systemError))
      } catch {
        outcome = .failure(.failed)
      }
      DispatchQueue.main.async { reply(outcome) }
    }
  }
}
