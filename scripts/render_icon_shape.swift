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
// Sample a continuous superellipse. The curvature eases into each side.
let outline = CGMutablePath()
for step in 0..<512 {
    let angle = Double(step) * 2 * Double.pi / 512
    let x = cos(angle), y = sin(angle)
    let point = CGPoint(
        x: tile.midX + tile.width / 2 * (x < 0 ? -1 : 1) * pow(abs(x), 0.4),
        y: tile.midY + tile.height / 2 * (y < 0 ? -1 : 1) * pow(abs(y), 0.4)
    )
    if step == 0 { outline.move(to: point) } else { outline.addLine(to: point) }
}
outline.closeSubpath()
canvas.interpolationQuality = .high
canvas.addPath(outline)
canvas.clip()
canvas.draw(image, in: tile)
guard let rendered = canvas.makeImage(),
      let destination = CGImageDestinationCreateWithURL(
          URL(fileURLWithPath: arguments[2]) as CFURL, UTType.png.identifier as CFString, 1, nil
      ) else { fatalError("Cannot create icon output") }
CGImageDestinationAddImage(destination, rendered, nil)
guard CGImageDestinationFinalize(destination) else { fatalError("Cannot write icon output") }
