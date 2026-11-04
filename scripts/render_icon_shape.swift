import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Compose the supplied artwork into a legacy icon canvas.
let arguments = CommandLine.arguments
guard arguments.count == 4,
      let inset = Double(arguments[3]), inset >= 0, inset < 0.5,
      let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: arguments[1]) as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
      let space = CGColorSpace(name: CGColorSpace.sRGB),
      let canvas = CGContext(data: nil, width: 1024, height: 1024,
                             bitsPerComponent: 8, bytesPerRow: 0, space: space,
                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
    fatalError("Expected source PNG, destination PNG, and inset fraction")
}
let bounds = CGRect(x: 0, y: 0, width: 1024, height: 1024)
let tile = bounds.insetBy(dx: bounds.width * inset, dy: bounds.height * inset)
let radius = tile.width * 0.22
canvas.interpolationQuality = .high
canvas.addPath(CGPath(roundedRect: tile, cornerWidth: radius, cornerHeight: radius, transform: nil))
canvas.clip()
canvas.draw(image, in: tile)
guard let rendered = canvas.makeImage(),
      let destination = CGImageDestinationCreateWithURL(
          URL(fileURLWithPath: arguments[2]) as CFURL, UTType.png.identifier as CFString, 1, nil
      ) else { fatalError("Cannot create icon output") }
CGImageDestinationAddImage(destination, rendered, nil)
guard CGImageDestinationFinalize(destination) else { fatalError("Cannot write icon output") }
