import Foundation
import LocalAuthentication

enum PlatformSystemErrorDomain: String, Equatable {
  case cocoa
  case posix
  case localAuthentication = "local_authentication"
  case osStatus = "os_status"

  init?(rawDomain: String) {
    switch rawDomain {
    case NSCocoaErrorDomain, "cocoa", "Cocoa":
      self = .cocoa
    case NSPOSIXErrorDomain, "posix", "Posix":
      self = .posix
    case LAErrorDomain, "local_authentication", "localAuthentication", "LocalAuthentication":
      self = .localAuthentication
    case NSOSStatusErrorDomain, "os_status", "osStatus", "OsStatus":
      self = .osStatus
    default:
      return nil
    }
  }
}

struct PlatformSystemErrorDetail: Equatable {
  let domain: PlatformSystemErrorDomain
  let code: Int32

  var detailsDictionary: [String: Any] {
    ["domain": domain.rawValue, "code": Int(code)]
  }

  static func fromWhitelisted(domain: String, code: Int32) -> PlatformSystemErrorDetail? {
    PlatformSystemErrorDomain(rawDomain: domain).map {
      PlatformSystemErrorDetail(domain: $0, code: code)
    }
  }

  static func fromNSError(_ error: NSError) -> PlatformSystemErrorDetail? {
    if let code = Int32(exactly: error.code),
       let detail = fromWhitelisted(domain: error.domain, code: code) {
      return detail
    }
    if let cause = error.userInfo[NSUnderlyingErrorKey] as? NSError,
       let code = Int32(exactly: cause.code) {
      return fromWhitelisted(domain: cause.domain, code: code)
    }
    return nil
  }
}

struct FileOperationError: Error, Equatable {
  enum Kind: String, Equatable {
    case notFound, permissionDenied, alreadyExists, tooLarge, invalidReference
    case unsupported, io, outcomeUncertain
  }

  let kind: Kind
  let systemError: PlatformSystemErrorDetail?

  var rawValue: String { kind.rawValue }
  var details: [String: Any]? { systemError?.detailsDictionary }

  static let notFound = FileOperationError(.notFound)
  static let permissionDenied = FileOperationError(.permissionDenied)
  static let alreadyExists = FileOperationError(.alreadyExists)
  static let tooLarge = FileOperationError(.tooLarge)
  static let invalidReference = FileOperationError(.invalidReference)
  static let unsupported = FileOperationError(.unsupported)
  static let io = FileOperationError(.io)
  static let outcomeUncertain = FileOperationError(.outcomeUncertain)

  init(_ kind: Kind, systemError: PlatformSystemErrorDetail? = nil) {
    self.kind = kind
    self.systemError = systemError
  }

  init(posix code: Int32) {
    let kind: Kind
    switch code {
    case ENOENT, ENOTDIR, ENOTCONN: kind = .notFound
    case EACCES, EPERM, EROFS: kind = .permissionDenied
    case EEXIST, EADDRINUSE: kind = .alreadyExists
    case EFBIG, EMSGSIZE: kind = .tooLarge
    case ELOOP: kind = .invalidReference
    case ENOTSUP, EXDEV, ENOSYS: kind = .unsupported
    default: kind = .io
    }
    self.kind = kind
    self.systemError = PlatformSystemErrorDetail(domain: .posix, code: code)
  }

  init(_ error: Error) {
    if let failure = error as? Self {
      self = failure
      return
    }
    let value = error as NSError
    if value.domain == NSPOSIXErrorDomain, let code = Int32(exactly: value.code) {
      self.init(posix: code)
      return
    }
    if let cause = value.userInfo[NSUnderlyingErrorKey] as? NSError,
       cause.domain == NSPOSIXErrorDomain,
       let code = Int32(exactly: cause.code) {
      self.init(posix: code)
      return
    }
    let kind: Kind
    switch (value.domain, value.code) {
    case (NSCocoaErrorDomain, NSFileReadNoSuchFileError),
         (NSCocoaErrorDomain, NSFileNoSuchFileError): kind = .notFound
    case (NSCocoaErrorDomain, NSFileReadNoPermissionError),
         (NSCocoaErrorDomain, NSFileWriteNoPermissionError): kind = .permissionDenied
    case (NSCocoaErrorDomain, NSFileReadCorruptFileError): kind = .invalidReference
    default: kind = .io
    }
    self.init(kind, systemError: PlatformSystemErrorDetail.fromNSError(value))
  }
}

struct FileReference {
  let data: Data
  let url: URL
  let writable: Bool?
}

struct OpenFileIdentity: Equatable {
  let scope: String
  let value: String
}

struct ScopedFileRead {
  let bytes: Data
  let identity: OpenFileIdentity?
  let writable: Bool?
}

struct ScopedSaveGrant: Equatable {
  let token: String
  let destinationIdentity: OpenFileIdentity?
}

struct ScopedCreatedFile {
  let reference: FileReference
  let identity: OpenFileIdentity?
}
