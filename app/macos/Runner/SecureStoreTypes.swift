import Foundation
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
