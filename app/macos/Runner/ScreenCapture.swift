import AppKit
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

enum ScreenCaptureErrorMapper {
  static func map(_ error: Error) -> PlatformImageError {
    let system = error as NSError
    if system.domain == SCStreamErrorDomain {
      switch system.code {
      case SCStreamError.Code.userDeclined.rawValue: return .permissionDenied
      case SCStreamError.Code.noDisplayList.rawValue, SCStreamError.Code.noCaptureSource.rawValue:
        return .unavailable
      case SCStreamError.Code.userStopped.rawValue: return .cancelled
      default: return .failed
      }
    }
    if system.domain == NSCocoaErrorDomain, system.code == NSUserCancelledError { return .cancelled }
    if system.domain == NSURLErrorDomain, system.code == NSURLErrorCancelled { return .cancelled }
    return .failed
  }
}

enum ScreenCaptureEncoder {
  static func encodeGrayscalePNG(cgImage: CGImage, maxEdgePx: Int,
                                 maxBytes: Int) -> Result<Data, PlatformImageError> {
    guard maxEdgePx > 0, maxBytes > 0, cgImage.width > 0, cgImage.height > 0 else {
      return .failure(.failed)
    }
    guard let size = boundedDimensions(width: cgImage.width, height: cgImage.height, maxEdgePx: maxEdgePx) else {
      return .failure(.failed)
    }
    guard let context = CGContext(data: nil, width: size.width, height: size.height,
      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return .failure(.failed) }
    context.interpolationQuality = .high
    context.draw(cgImage, in: CGRect(x: 0, y: 0, width: size.width, height: size.height))
    guard let image = context.makeImage() else { return .failure(.failed) }
    let output = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else {
      return .failure(.failed)
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { return .failure(.failed) }
    guard output.length <= maxBytes else { return .failure(.tooLarge) }
    return .success(output as Data)
  }

  fileprivate static func boundedDimensions(width: Int, height: Int, maxEdgePx: Int) -> (width: Int, height: Int)? {
    guard width > 0, height > 0, maxEdgePx > 0 else { return nil }
    if width <= maxEdgePx && height <= maxEdgePx {
      return (width, height)
    }
    if width >= height {
      let scaledHeight = Int((Int64(height) * Int64(maxEdgePx)) / Int64(width))
      return (maxEdgePx, max(1, min(maxEdgePx, scaledHeight)))
    }
    let scaledWidth = Int((Int64(width) * Int64(maxEdgePx)) / Int64(height))
    return (max(1, min(maxEdgePx, scaledWidth)), maxEdgePx)
  }
}

struct ScreenCapturer {
  func capture(displayID: UInt32?, excludeSelf: Bool, maxEdgePx: Int, maxBytes: Int,
               completion: @escaping (Result<Data, PlatformImageError>) -> Void) {
    guard #available(macOS 15.0, *) else {
      completion(.failure(.unsupported))
      return
    }
    guard maxEdgePx > 0, maxBytes > 0 else {
      completion(.failure(.failed))
      return
    }
    // AppKit window and screen facts are read only on the main thread.
    let snapshotAndCapture = {
      let activeDisplayID = (NSApp.keyWindow?.screen?.deviceDescription[
        NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
      Self.capture(displayID: displayID, activeDisplayID: activeDisplayID,
                   excludeSelf: excludeSelf, maxEdgePx: maxEdgePx, maxBytes: maxBytes,
                   completion: completion)
    }
    if Thread.isMainThread {
      snapshotAndCapture()
    } else {
      DispatchQueue.main.async(execute: snapshotAndCapture)
    }
  }

  @available(macOS 15.0, *)
  private static func capture(displayID: UInt32?, activeDisplayID: UInt32?, excludeSelf: Bool,
                              maxEdgePx: Int, maxBytes: Int,
                              completion: @escaping (Result<Data, PlatformImageError>) -> Void) {
    SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { content, error in
      if let error {
        completion(.failure(ScreenCaptureErrorMapper.map(error)))
        return
      }
      guard let content else {
        completion(.failure(.unavailable))
        return
      }
      let display: SCDisplay?
      if let displayID {
        // An explicit display request must never fall back to another display.
        display = content.displays.first { $0.displayID == displayID }
      } else {
        display = content.displays.first { $0.displayID == activeDisplayID } ?? content.displays.first
      }
      guard let display,
            let size = ScreenCaptureEncoder.boundedDimensions(
              width: display.width, height: display.height, maxEdgePx: maxEdgePx) else {
        completion(.failure(.unavailable))
        return
      }
      let excludedApplications = excludeSelf
        ? content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        : []
      // Missing application facts cannot establish that self-exclusion succeeded.
      guard !excludeSelf || !excludedApplications.isEmpty else {
        completion(.failure(.unavailable))
        return
      }
      let filter = SCContentFilter(display: display, excludingApplications: excludedApplications,
                                   exceptingWindows: [])
      let configuration = SCStreamConfiguration()
      configuration.width = size.width
      configuration.height = size.height
      configuration.showsCursor = false
      configuration.capturesAudio = false
      SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration) { image, error in
        if let error {
          completion(.failure(ScreenCaptureErrorMapper.map(error)))
        } else if let image {
          completion(ScreenCaptureEncoder.encodeGrayscalePNG(
            cgImage: image, maxEdgePx: maxEdgePx, maxBytes: maxBytes))
        } else {
          completion(.failure(.failed))
        }
      }
    }
  }
}
