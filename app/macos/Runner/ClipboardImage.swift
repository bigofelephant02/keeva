import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Image adapters report system facts without interpreting image contents.
enum PlatformImageError: String, Error {
  case empty, tooLarge, permissionDenied, cancelled, unavailable, unsupported, failed
}

struct ClipboardImageReader {
  let pasteboard: NSPasteboard

  init(pasteboard: NSPasteboard = .general) {
    self.pasteboard = pasteboard
  }

  func readPNG(maxEdgePx: Int, maxBytes: Int) -> Result<Data, PlatformImageError> {
    guard maxEdgePx > 0, maxBytes > 0 else { return .failure(.failed) }
    switch readPasteboardBytes(maxBytes: maxBytes) {
    case .failure(let error):
      return .failure(error)
    case .success(let raw):
      return Self.processPasteboardBytes(raw, maxEdgePx: maxEdgePx, maxBytes: maxBytes)
    }
  }

  func readPasteboardBytes(maxBytes: Int) -> Result<(png: Data?, tiff: Data?), PlatformImageError> {
    guard maxBytes > 0 else { return .failure(.failed) }
    if let png = pasteboard.data(forType: .png) {
      guard png.count <= maxBytes else { return .failure(.tooLarge) }
      guard png.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) else { return .failure(.failed) }
      return .success((png: png, tiff: nil))
    }
    guard let tiff = pasteboard.data(forType: .tiff) else { return .failure(.empty) }
    guard tiff.count <= maxBytes else { return .failure(.tooLarge) }
    return .success((png: nil, tiff: tiff))
  }

  static func processPasteboardBytes(
    _ raw: (png: Data?, tiff: Data?),
    maxEdgePx: Int,
    maxBytes: Int
  ) -> Result<Data, PlatformImageError> {
    guard maxEdgePx > 0, maxBytes > 0 else { return .failure(.failed) }
    do {
      if let png = raw.png {
        _ = try boundedSource(png, maxEdgePx: maxEdgePx)
        return .success(png)
      }
      guard let tiff = raw.tiff else { return .failure(.empty) }
      let source = try boundedSource(tiff, maxEdgePx: maxEdgePx)
      let options = [kCGImageSourceShouldCache: false] as CFDictionary
      guard let image = CGImageSourceCreateImageAtIndex(source, 0, options) else { return .failure(.failed) }
      let output = NSMutableData()
      guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else {
        return .failure(.failed)
      }
      CGImageDestinationAddImage(destination, image, nil)
      guard CGImageDestinationFinalize(destination) else { return .failure(.failed) }
      guard output.length <= maxBytes else { return .failure(.tooLarge) }
      return .success(output as Data)
    } catch let error as PlatformImageError {
      return .failure(error)
    } catch {
      return .failure(.failed)
    }
  }

  /// ImageIO reads metadata with caching disabled before any pixel allocation.
  private static func boundedSource(_ data: Data, maxEdgePx: Int) throws -> CGImageSource {
    let options = [kCGImageSourceShouldCache: false] as CFDictionary
    guard let source = CGImageSourceCreateWithData(data as CFData, options),
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
          let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
          let height = properties[kCGImagePropertyPixelHeight] as? NSNumber else {
      throw PlatformImageError.failed
    }
    let w = width.doubleValue
    let h = height.doubleValue
    guard w.isFinite, h.isFinite, w > 0, h > 0,
          w.rounded(.towardZero) == w, h.rounded(.towardZero) == h else {
      throw PlatformImageError.failed
    }
    guard w <= Double(maxEdgePx), h <= Double(maxEdgePx) else { throw PlatformImageError.tooLarge }
    return source
  }
}
