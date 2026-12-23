import Foundation

enum KeevaHostOpStatus: UInt32, Equatable {
  case ok = 0
  case notFound = 1
  case permissionDenied = 2
  case alreadyExists = 3
  case tooLarge = 4
  case invalidReference = 5
  case unsupported = 6
  case io = 7
  case outcomeUncertain = 8
  case unexpected = 9
  case cancelled = 10
  case unavailable = 11
  case failed = 12
  case empty = 13
}

enum KeevaHostSystemEvent: UInt32, Equatable {
  case screenLocked = 0
  case willSleep = 1
  case didWake = 2
  case appActivated = 3
  case appDeactivated = 4
}

enum KeevaHostCloseKind: UInt32, Equatable {
  case window = 0
  case termination = 1
}

enum KeevaHostCloseScope: UInt32, Equatable {
  case window = 0
  case process = 1
  case secondaryWindow = 2

  var wireName: String {
    switch self {
    case .window: return "window"
    case .process: return "process"
    case .secondaryWindow: return "secondaryWindow"
    }
  }
}

enum KeevaHostCodec {
  static func mapFileError(_ error: FileOperationError.Kind) -> KeevaHostOpStatus {
    switch error {
    case .notFound: return .notFound
    case .permissionDenied: return .permissionDenied
    case .alreadyExists: return .alreadyExists
    case .tooLarge: return .tooLarge
    case .invalidReference: return .invalidReference
    case .unsupported: return .unsupported
    case .io: return .io
    case .outcomeUncertain: return .outcomeUncertain
    }
  }

  static func mapKeychainError(_ error: SecureStore.Failure.Kind) -> KeevaHostOpStatus {
    switch error {
    case .cancelled: return .cancelled
    case .notFound: return .notFound
    case .unavailable: return .unavailable
    case .failed: return .failed
    }
  }

  static func mapImageError(_ error: PlatformImageError) -> KeevaHostOpStatus {
    switch error {
    case .empty: return .empty
    case .tooLarge: return .tooLarge
    case .permissionDenied: return .permissionDenied
    case .cancelled: return .cancelled
    case .unavailable: return .unavailable
    case .unsupported: return .unsupported
    case .failed: return .failed
    }
  }

  static func mapWebAuthError(_ error: PlatformWebAuthError) -> KeevaHostOpStatus {
    switch error {
    case .cancelled: return .cancelled
    case .unsupported: return .unsupported
    case .invalidRequest, .failed: return .failed
    }
  }

  static func mapKeychainPolicyName(_ policyCode: UInt32) -> String? {
    switch policyCode {
    case 0: return "biometryCurrentSet"
    case 1: return "whenUnlockedThisDeviceOnly"
    default: return nil
    }
  }

  static func encodeJSON(_ object: Any) -> Data? {
    try? JSONSerialization.data(withJSONObject: object, options: [])
  }

  static func decodeStringArray(from json: String) -> [String]? {
    guard let data = json.data(using: .utf8),
          let object = try? JSONSerialization.jsonObject(with: data),
          let values = object as? [String] else {
      return nil
    }
    return values
  }

  static func decodeJSONObject(from json: String) -> [String: Any]? {
    guard let data = json.data(using: .utf8),
          let object = try? JSONSerialization.jsonObject(with: data),
          let dict = object as? [String: Any] else {
      return nil
    }
    return dict
  }

  static func encodeIdentity(_ identity: OpenFileIdentity) -> [String: String] {
    ["scope": identity.scope, "value": identity.value]
  }

  static func encodeFileSelection(_ file: FileReference) -> Data? {
    var payload: [String: Any] = [
      "reference": file.data.base64EncodedString(),
      "display_name": file.url.lastPathComponent,
      "directory": file.url.deletingLastPathComponent().path,
    ]
    if let writable = file.writable {
      payload["writable"] = writable
    }
    return encodeJSON(payload)
  }

  static func encodeSaveGrant(_ grant: ScopedSaveGrant, url: URL) -> Data? {
    var payload: [String: Any] = [
      "token": grant.token,
      "display_name": url.lastPathComponent,
      "directory": url.deletingLastPathComponent().path,
    ]
    if let identity = grant.destinationIdentity {
      payload["destination_identity"] = encodeIdentity(identity)
    }
    return encodeJSON(payload)
  }

  static func encodeReadFilePayload(_ read: ScopedFileRead) -> Data? {
    var meta: [String: Any] = [:]
    if let identity = read.identity {
      meta["identity"] = encodeIdentity(identity)
    }
    if let writable = read.writable {
      meta["writable"] = writable
    }
    guard let metaBytes = encodeJSON(meta),
          let metaLen = UInt32(exactly: metaBytes.count) else {
      return nil
    }
    var leLen = metaLen.littleEndian
    var payload = Data(capacity: 4 + metaBytes.count + read.bytes.count)
    withUnsafeBytes(of: &leLen) { payload.append(contentsOf: $0) }
    payload.append(metaBytes)
    payload.append(read.bytes)
    return payload
  }

  static func encodeCreatedFile(_ created: ScopedCreatedFile) -> Data? {
    var payload: [String: Any] = [
      "reference": created.reference.data.base64EncodedString(),
      "display_name": created.reference.url.lastPathComponent,
      "directory": created.reference.url.deletingLastPathComponent().path,
    ]
    if let identity = created.identity {
      payload["identity"] = encodeIdentity(identity)
    }
    return encodeJSON(payload)
  }

  static func validateExternalURL(_ address: String) -> URL? {
    guard !address.isEmpty,
          !address.unicodeScalars.contains(where: {
            CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0)
          }),
          let url = URL(string: address),
          let scheme = url.scheme?.lowercased(),
          ["http", "https"].contains(scheme),
          let host = url.host,
          !host.isEmpty else {
      return nil
    }
    return url
  }
}
