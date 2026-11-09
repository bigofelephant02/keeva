import Cocoa
import FlutterMacOS
import Vision
import ImageIO
import UniformTypeIdentifiers

private enum QRCodeImageFailure: Error { case unsupported }

// OS image input only. OTP interpretation and validation remain in Rust.
final class NativeQRCodeImageReader {
    private let queue = DispatchQueue(label: "dev.keeplune.qr-image", qos: .userInitiated)
    private static let maxImageBytes = 32 * 1024 * 1024

    private static func readImageData(_ url: URL) throws -> Data {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true, let bytes = values.fileSize,
              bytes > 0, bytes <= maxImageBytes else { throw QRCodeImageFailure.unsupported }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var data = Data()
        // Read one extra byte to distinguish an exact-budget image from a file
        // which grew after selection. Never allocate based on a raced file size.
        while data.count <= maxImageBytes {
            let remaining = maxImageBytes + 1 - data.count
            guard let chunk = try file.read(upToCount: min(64 * 1024, remaining)),
                  !chunk.isEmpty else { break }
            data.append(chunk)
        }
        guard !data.isEmpty, data.count <= maxImageBytes else { throw QRCodeImageFailure.unsupported }
        return data
    }

    private static func qrPayload(_ data: Data) throws -> String? {
        guard !data.isEmpty, data.count <= Self.maxImageBytes,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber,
              width.doubleValue > 0, height.doubleValue > 0,
              width.doubleValue * height.doubleValue <= 40_000_000 else {
            throw QRCodeImageFailure.unsupported
        }
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try VNImageRequestHandler(data: data, options: [:]).perform([request])
        let payloads = Set((request.results ?? []).compactMap { $0.payloadStringValue })
        guard payloads.count == 1, let value = payloads.first, value.utf8.count <= 4096 else { return nil }
        return value
    }

    private func publishQRCode(_ text: String?, _ result: @escaping FlutterResult) {
        DispatchQueue.main.async {
            guard let text else {
                result(FlutterError(code: "qr_image", message: "无法读取唯一二维码，请使用清晰且只包含一个二维码的图片", details: nil))
                return
            }
            result(text)
        }
    }

    func selectQRCodeImage(_ result: @escaping FlutterResult) {
        let panel = NSOpenPanel()
        panel.title = "选择验证码二维码图片"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK else { result(nil); return }
        guard let url = panel.url else {
            result(FlutterError(code: "qr_image", message: "无法取得所选图片，请重新选择", details: nil))
            return
        }
        readQRCodeFile(url, result)
    }

    private func readQRCodeFile(_ url: URL, _ result: @escaping FlutterResult) {
        let scoped = url.startAccessingSecurityScopedResource()
        queue.async {
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            var text: String?
            do {
                text = try Self.qrPayload(Self.readImageData(url))
            } catch { /* Never return paths or recognized contents in errors. */ }
            self.publishQRCode(text, result)
        }
    }

    func pasteQRCodeImage(_ result: @escaping FlutterResult) {
        // This method is reached only by an explicit user action, never polling.
        guard let data = NSPasteboard.general.data(forType: .png)
                ?? NSPasteboard.general.data(forType: .tiff),
              !data.isEmpty, data.count <= Self.maxImageBytes else {
            result(FlutterError(code: "qr_clipboard", message: "剪贴板中没有可读取的二维码图片", details: nil)); return
        }
        queue.async {
            let text = try? Self.qrPayload(data)
            self.publishQRCode(text, result)
        }
    }
}
