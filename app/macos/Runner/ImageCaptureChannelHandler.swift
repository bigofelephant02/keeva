import Foundation

protocol ClipboardImageReading {
  func readPasteboardBytes(maxBytes: Int) -> Result<(png: Data?, tiff: Data?), PlatformImageError>
}

extension ClipboardImageReader: ClipboardImageReading {}

protocol ScreenImageCapturing {
  func capture(
    displayID: UInt32?,
    excludeSelf: Bool,
    maxEdgePx: Int,
    maxBytes: Int,
    completion: @escaping (Result<Data, PlatformImageError>) -> Void
  )
}

extension ScreenCapturer: ScreenImageCapturing {}

final class ImageCaptureChannelHandler: PlatformMethodHandling {
  private let workQueue: DispatchQueue
  private let makeClipboardReader: () -> ClipboardImageReading
  private let processPasteboardBytes: ((png: Data?, tiff: Data?), Int, Int) -> Result<Data, PlatformImageError>
  private let makeScreenCapturer: () -> ScreenImageCapturing

  init(
    workQueue: DispatchQueue = DispatchQueue(label: "tech.taicheng.keelune.image-capture", qos: .userInitiated),
    makeClipboardReader: @escaping () -> ClipboardImageReading = { ClipboardImageReader() },
    processPasteboardBytes: @escaping ((png: Data?, tiff: Data?), Int, Int) -> Result<Data, PlatformImageError> = {
      ClipboardImageReader.processPasteboardBytes($0, maxEdgePx: $1, maxBytes: $2)
    },
    makeScreenCapturer: @escaping () -> ScreenImageCapturing = { ScreenCapturer() }
  ) {
    self.workQueue = workQueue
    self.makeClipboardReader = makeClipboardReader
    self.processPasteboardBytes = processPasteboardBytes
    self.makeScreenCapturer = makeScreenCapturer
  }

  func handle(method: String, arguments: Any?, reply: @escaping PlatformReply) -> Bool {
    let args = arguments as? [String: Any] ?? [:]
    switch method {
    case "clipboardReadImage":
      handleClipboardReadImage(args, reply: reply)
    case "captureScreenImage":
      handleCaptureScreenImage(args, reply: reply)
    case "pickPhotoImage":
      reply(.failure(.unsupported))
    case "captureCameraImage":
      reply(.failure(.unsupported))
    default:
      return false
    }
    return true
  }

  private func handleClipboardReadImage(_ args: [String: Any], reply: @escaping PlatformReply) {
    guard let maxEdgePx = PlatformChannelArguments.integer(args["maxEdgePx"]), maxEdgePx > 0,
          let maxBytes = PlatformChannelArguments.integer(args["maxBytes"]), maxBytes > 0 else {
      return reply(.failure(.failed))
    }
    switch makeClipboardReader().readPasteboardBytes(maxBytes: maxBytes) {
    case .failure(let error):
      reply(.failure(PlatformChannelError(code: error.rawValue)))
    case .success(let raw):
      workQueue.async { [processPasteboardBytes] in
        let processed = processPasteboardBytes(raw, maxEdgePx, maxBytes)
        DispatchQueue.main.async {
          switch processed {
          case .success(let bytes):
            reply(.success(PlatformBytes(bytes)))
          case .failure(let error):
            reply(.failure(PlatformChannelError(code: error.rawValue)))
          }
        }
      }
    }
  }

  private func handleCaptureScreenImage(_ args: [String: Any], reply: @escaping PlatformReply) {
    guard let maxEdgePx = PlatformChannelArguments.integer(args["maxEdgePx"]), maxEdgePx > 0,
          let maxBytes = PlatformChannelArguments.integer(args["maxBytes"]), maxBytes > 0 else {
      return reply(.failure(.failed))
    }
    guard let excludeSelf = PlatformChannelArguments.strictBool(args["excludeSelf"]) else {
      return reply(.failure(.invalidArgument))
    }
    let displayID: UInt32?
    if let value = args["displayId"], !(value is NSNull) {
      guard let value = PlatformChannelArguments.integer(value),
            value >= 0,
            value <= Int(UInt32.max) else {
        return reply(.failure(.invalidArgument))
      }
      displayID = UInt32(value)
    } else {
      displayID = nil
    }
    makeScreenCapturer().capture(
      displayID: displayID,
      excludeSelf: excludeSelf,
      maxEdgePx: maxEdgePx,
      maxBytes: maxBytes
    ) { outcome in
      DispatchQueue.main.async {
        switch outcome {
        case .success(let bytes):
          reply(.success(PlatformBytes(bytes)))
        case .failure(let error):
          reply(.failure(PlatformChannelError(code: error.rawValue)))
        }
      }
    }
  }
}
