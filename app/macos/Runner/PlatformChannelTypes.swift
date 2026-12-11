import Foundation

struct PlatformBytes: Equatable {
  let data: Data

  init(_ data: Data) {
    self.data = data
  }
}

enum PlatformErrorDetails: Equatable {
  case integer(Int)
  case systemError(PlatformSystemErrorDetail)

  var foundationValue: Any {
    switch self {
    case .integer(let value):
      return value
    case .systemError(let detail):
      return detail.detailsDictionary
    }
  }
}

struct PlatformChannelError: Error, Equatable {
  let code: String
  let details: PlatformErrorDetails?

  init(code: String, details: PlatformErrorDetails? = nil) {
    self.code = code
    self.details = details
  }

  init(code: String, systemError: PlatformSystemErrorDetail?) {
    self.code = code
    self.details = systemError.map(PlatformErrorDetails.systemError)
  }

  static let invalidArgument = PlatformChannelError(code: "invalidArgument")
  static let invalidReference = PlatformChannelError(code: "invalidReference")
  static let notFound = PlatformChannelError(code: "notFound")
  static let unsupported = PlatformChannelError(code: "unsupported")
  static let failed = PlatformChannelError(code: "failed")
  static let io = PlatformChannelError(code: "io")
}

typealias PlatformReply = (Result<Any?, PlatformChannelError>) -> Void

enum PlatformDispatchResult {
  case success(Any?)
  case failure(PlatformChannelError)
  case notImplemented
}

protocol PlatformMethodHandling: AnyObject {
  func handle(method: String, arguments: Any?, reply: @escaping PlatformReply) -> Bool
}

final class PlatformMethodRouter {
  private let handlers: [PlatformMethodHandling]

  init(handlers: [PlatformMethodHandling]) {
    self.handlers = handlers
  }

  func dispatch(method: String, arguments: Any?, reply: @escaping (PlatformDispatchResult) -> Void) {
    for handler in handlers {
      let handled = handler.handle(method: method, arguments: arguments) { outcome in
        switch outcome {
        case .success(let value):
          reply(.success(value))
        case .failure(let error):
          reply(.failure(error))
        }
      }
      if handled { return }
    }
    reply(.notImplemented)
  }
}

enum PlatformChannelArguments {
  static let maxReferenceBytes = 1024 * 1024

  static func integer(_ value: Any?) -> Int? {
    guard let number = value as? NSNumber,
          CFGetTypeID(number) != CFBooleanGetTypeID(),
          !["f", "d"].contains(String(cString: number.objCType))
    else { return nil }
    return number as? Int
  }

  static func nonNegativeInteger(_ value: Any?) -> Int? {
    guard let integer = integer(value), integer >= 0 else { return nil }
    return integer
  }

  static func finiteDouble(_ value: Any?) -> Double? {
    guard let number = value as? NSNumber,
          CFGetTypeID(number) != CFBooleanGetTypeID()
    else { return nil }
    let doubleValue = number.doubleValue
    return doubleValue.isFinite ? doubleValue : nil
  }

  static func argb32(_ value: Any?) -> UInt32? {
    guard let number = value as? NSNumber,
          CFGetTypeID(number) != CFBooleanGetTypeID(),
          !["f", "d"].contains(String(cString: number.objCType))
    else { return nil }
    let raw = number.int64Value
    if raw >= 0 && raw <= Int64(UInt32.max) {
      return UInt32(raw)
    }
    if raw >= Int64(Int32.min) && raw < 0 {
      return UInt32(bitPattern: Int32(raw))
    }
    return nil
  }

  static func strictBool(_ value: Any?) -> Bool? {
    guard let number = value as? NSNumber,
          CFGetTypeID(number) == CFBooleanGetTypeID()
    else { return nil }
    return number.boolValue
  }

  static func bytes(_ value: Any?) -> Data? {
    if let wrapped = value as? PlatformBytes { return wrapped.data }
    return value as? Data
  }

  static func referenceData(_ arguments: [String: Any]) -> Data? {
    guard let text = arguments["reference"] as? String,
          text.utf8.count <= maxReferenceBytes
    else { return nil }
    return Data(base64Encoded: text)
  }
}
