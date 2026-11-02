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
        guard panel.runModal() == .OK, let url = panel.url else { result(nil); return }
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

    func readDroppedQRCode(_ pasteboard: NSPasteboard, _ result: @escaping FlutterResult) {
        guard pasteboard.pasteboardItems?.count == 1 else {
            result(FlutterError(code: "qr_drop", message: "请拖入一张二维码图片", details: nil)); return
        }
        if let raw = pasteboard.string(forType: .fileURL), let url = URL(string: raw), url.isFileURL {
            readQRCodeFile(url, result)
            return
        }
        guard let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff),
              !data.isEmpty, data.count <= Self.maxImageBytes else {
            result(FlutterError(code: "qr_drop", message: "无法读取图片", details: nil)); return
        }
        queue.async {
            self.publishQRCode(try? Self.qrPayload(data), result)
        }
    }

}

// An invisible drop surface. Flutter draws all labels and interaction feedback.
final class NativeQRCodeDropFactory: NSObject, FlutterPlatformViewFactory {
    private let messenger: FlutterBinaryMessenger
    private let read: (NSPasteboard, @escaping FlutterResult) -> Void
    init(messenger: FlutterBinaryMessenger, read: @escaping (NSPasteboard, @escaping FlutterResult) -> Void) {
        self.messenger = messenger; self.read = read
    }
    func createArgsCodec() -> (FlutterMessageCodec & NSObjectProtocol)? {
        FlutterStandardMessageCodec.sharedInstance()
    }
    func create(withViewIdentifier viewId: Int64, arguments args: Any?) -> NSView {
        NativeQRCodeDropView(channel: FlutterMethodChannel(name: "dev.keeplune/qr-drop/\(viewId)", binaryMessenger: messenger), read: read)
    }
}

private final class NativeQRCodeDropView: NSView {
    private let channel: FlutterMethodChannel
    private let read: (NSPasteboard, @escaping FlutterResult) -> Void
    private var working = false
    init(channel: FlutterMethodChannel, read: @escaping (NSPasteboard, @escaping FlutterResult) -> Void) {
        self.channel = channel; self.read = read
        super.init(frame: .zero)
        registerForDraggedTypes([.fileURL, .png, .tiff])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        working ? [] : .copy
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard !working else { return false }
        working = true
        channel.invokeMethod("reading", arguments: nil)
        read(sender.draggingPasteboard) { [weak self] value in
            guard let self else { return }
            self.working = false
            if let text = value as? String {
                self.channel.invokeMethod("recognized", arguments: text)
            } else {
                self.channel.invokeMethod("failed", arguments: nil)
            }
        }
        return true
    }
}
