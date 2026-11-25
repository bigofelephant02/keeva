import Cocoa
import FlutterMacOS
import KeepluneNative
import Vision
import ImageIO
import UniformTypeIdentifiers

private enum QRCodeImageFailure: Error { case unsupported }

enum NativeQRCodeImageResult {
    case cancelled
    case payload(String)
    case unreadableSelection
    case emptyClipboard
    case invalidImage
}

protocol NativeQRCodeImageAccess {
    func selectQRCodeImage(_ receive: @escaping (NativeQRCodeImageResult) -> Void)
    func pasteQRCodeImage(_ receive: @escaping (NativeQRCodeImageResult) -> Void)
    func readQRCodeFile(_ url: URL, _ receive: @escaping (NativeQRCodeImageResult) -> Void)
    func readQRCodeData(_ data: Data, _ receive: @escaping (NativeQRCodeImageResult) -> Void)
}

// OS image input only. OTP interpretation and validation remain in Rust.
final class NativeQRCodeImageReader: NativeQRCodeImageAccess {
    private let queue = DispatchQueue(label: "dev.keeplune.qr-image", qos: .userInitiated)
    fileprivate static let maxImageBytes = 32 * 1024 * 1024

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
        let payloads = (request.results ?? []).compactMap { $0.payloadStringValue }
        let encoded = try JSONEncoder().encode(payloads)
        var selected = 0
        let status = encoded.withUnsafeBytes { raw in
            kl_totp_image_payload_index(raw.bindMemory(to: UInt8.self).baseAddress, raw.count, &selected)
        }
        guard status == KL_OK, payloads.indices.contains(selected) else { return nil }
        return payloads[selected]
    }

    private func publishQRCode(_ text: String?, _ result: @escaping (NativeQRCodeImageResult) -> Void) {
        DispatchQueue.main.async {
            result(text.map(NativeQRCodeImageResult.payload) ?? .invalidImage)
        }
    }

    func selectQRCodeImage(_ result: @escaping (NativeQRCodeImageResult) -> Void) {
        let panel = NSOpenPanel()
        panel.title = "选择验证码二维码图片"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK else { result(.cancelled); return }
        guard let url = panel.url else {
            result(.unreadableSelection)
            return
        }
        readQRCodeFile(url, result)
    }

    func readQRCodeFile(_ url: URL, _ result: @escaping (NativeQRCodeImageResult) -> Void) {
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

    func pasteQRCodeImage(_ result: @escaping (NativeQRCodeImageResult) -> Void) {
        // This method is reached only by an explicit user action, never polling.
        guard let data = NSPasteboard.general.data(forType: .png)
                ?? NSPasteboard.general.data(forType: .tiff),
              !data.isEmpty, data.count <= Self.maxImageBytes else {
            result(.emptyClipboard); return
        }
        readQRCodeData(data, result)
    }

    func readQRCodeData(_ data: Data, _ result: @escaping (NativeQRCodeImageResult) -> Void) {
        queue.async {
            let text = try? Self.qrPayload(data)
            self.publishQRCode(text, result)
        }
    }
}

final class NativeQRCodeDropFactory: NSObject, FlutterPlatformViewFactory {
    private let messenger: FlutterBinaryMessenger
    private let context: () -> String?
    private let reader: any NativeQRCodeImageAccess

    init(messenger: FlutterBinaryMessenger, reader: any NativeQRCodeImageAccess, context: @escaping () -> String?) {
        self.messenger = messenger
        self.reader = reader
        self.context = context
    }

    func create(withViewIdentifier viewId: Int64, arguments: Any?) -> NSView {
        let channel = FlutterMethodChannel(name: "dev.keeplune/qr-drop/\(viewId)", binaryMessenger: messenger)
        return NativeQRCodeDropView(channel: channel, reader: reader, context: context)
    }
}

private final class NativeQRCodeDropView: NSView {
    private let channel: FlutterMethodChannel
    private let reader: any NativeQRCodeImageAccess
    private let context: () -> String?
    private let birth: String?
    private var reading = false

    init(channel: FlutterMethodChannel, reader: any NativeQRCodeImageAccess, context: @escaping () -> String?) {
        self.channel = channel
        self.reader = reader
        self.context = context
        birth = context()
        super.init(frame: .zero)
        registerForDraggedTypes([.fileURL, .png, .tiff])
    }

    required init?(coder: NSCoder) { nil }
    private var active: Bool { birth != nil && context() == birth && window != nil }

    private func recognizes(_ sender: NSDraggingInfo) -> Bool {
        guard active, !reading else { return false }
        let pasteboard = sender.draggingPasteboard
        return pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
            || pasteboard.availableType(from: [.png, .tiff]) != nil
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        recognizes(sender) ? .copy : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        recognizes(sender) ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard recognizes(sender) else { return false }
        let pasteboard = sender.draggingPasteboard
        let completion: (NativeQRCodeImageResult) -> Void = { [weak self] result in
            guard let self else { return }
            self.reading = false
            guard self.active else {
                self.channel.invokeMethod("cancelled", arguments: nil)
                return
            }
            if case .payload(let text) = result {
                self.channel.invokeMethod("image", arguments: text)
            } else {
                self.channel.invokeMethod("invalidImage", arguments: nil)
            }
        }
        if let files = pasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], !files.isEmpty {
            guard files.count == 1, let url = files.first else {
                completion(.invalidImage)
                return false
            }
            reading = true
            channel.invokeMethod("started", arguments: nil)
            reader.readQRCodeFile(url, completion)
        } else if let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff),
                  data.count <= NativeQRCodeImageReader.maxImageBytes {
            reading = true
            channel.invokeMethod("started", arguments: nil)
            reader.readQRCodeData(data, completion)
        } else {
            completion(.invalidImage)
            return false
        }
        return true
    }
}
