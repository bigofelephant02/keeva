import Cocoa
import FlutterMacOS
import Vision
import ImageIO
import UniformTypeIdentifiers

private enum QRCodeImageFailure: Error { case unsupported }

enum NativeQRCodeImageResult {
    case cancelled
    case detections([String])
    case unreadableSelection
    case emptyClipboard
    case invalidImage
}

private enum NativeImageLimits {
    static let maxBytes = 32 * 1024 * 1024
}

protocol NativeImageInput {
    func chooseImage(title: String) throws -> URL?
    func readClipboardImage() -> Data?
    func readImageFile(_ url: URL, _ receive: @escaping (Data?) -> Void)
}

struct AppKitImageInput: NativeImageInput {
    private let queue = DispatchQueue(label: "dev.keeplune.image-input", qos: .userInitiated)

    func chooseImage(title: String) throws -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK else { return nil }
        guard let url = panel.url else { throw QRCodeImageFailure.unsupported }
        return url
    }

    func readClipboardImage() -> Data? {
        let board = NSPasteboard.general
        guard let data = board.data(forType: .png) ?? board.data(forType: .tiff),
              !data.isEmpty, data.count <= NativeImageLimits.maxBytes else { return nil }
        return data
    }

    func readImageFile(_ url: URL, _ receive: @escaping (Data?) -> Void) {
        let scoped = url.startAccessingSecurityScopedResource()
        queue.async {
            let data = try? Self.readImageData(url)
            if scoped { url.stopAccessingSecurityScopedResource() }
            receive(data)
        }
    }

    private static func readImageData(_ url: URL) throws -> Data {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true, let bytes = values.fileSize,
              bytes > 0, bytes <= NativeImageLimits.maxBytes else { throw QRCodeImageFailure.unsupported }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var data = Data()
        // Read one extra byte to distinguish an exact-budget image from a file
        // which grew after selection. Never allocate based on a raced file size.
        while data.count <= NativeImageLimits.maxBytes {
            let remaining = NativeImageLimits.maxBytes + 1 - data.count
            guard let chunk = try file.read(upToCount: min(64 * 1024, remaining)),
                  !chunk.isEmpty else { break }
            data.append(chunk)
        }
        guard !data.isEmpty, data.count <= NativeImageLimits.maxBytes else { throw QRCodeImageFailure.unsupported }
        return data
    }

}

protocol NativeQRCodeDetecting {
    func detectQRCodes(_ data: Data) throws -> [String]
}

struct VisionQRCodeDetector: NativeQRCodeDetecting {
    func detectQRCodes(_ data: Data) throws -> [String] {
        guard !data.isEmpty, data.count <= NativeImageLimits.maxBytes,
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
        return (request.results ?? []).compactMap { $0.payloadStringValue }
    }

}

final class QRCodeImageBridge {
    private let input: any NativeImageInput
    private let detector: any NativeQRCodeDetecting
    private let queue = DispatchQueue(label: "dev.keeplune.qr-image", qos: .userInitiated)

    init(input: any NativeImageInput, detector: any NativeQRCodeDetecting) {
        self.input = input
        self.detector = detector
    }

    func selectQRCodeImage(title: String, _ result: @escaping (NativeQRCodeImageResult) -> Void) {
        do {
            guard let url = try input.chooseImage(title: title) else {
                result(.cancelled)
                return
            }
            readQRCodeFile(url, result)
        } catch { result(.unreadableSelection) }
    }

    func readQRCodeFile(_ url: URL, _ result: @escaping (NativeQRCodeImageResult) -> Void) {
        input.readImageFile(url) { [self] data in
            guard let data else {
                DispatchQueue.main.async { result(.invalidImage) }
                return
            }
            readQRCodeData(data, result)
        }
    }

    func pasteQRCodeImage(_ result: @escaping (NativeQRCodeImageResult) -> Void) {
        guard let data = input.readClipboardImage() else { result(.emptyClipboard); return }
        readQRCodeData(data, result)
    }

    func readQRCodeData(_ data: Data, _ result: @escaping (NativeQRCodeImageResult) -> Void) {
        queue.async { [self] in
            let payloads = try? detector.detectQRCodes(data)
            DispatchQueue.main.async {
                result(payloads.map(NativeQRCodeImageResult.detections) ?? .invalidImage)
            }
        }
    }
}

final class NativeQRCodeDropFactory: NSObject, FlutterPlatformViewFactory {
    private let messenger: FlutterBinaryMessenger
    private let context: () -> String?
    private let reader: QRCodeImageBridge

    init(messenger: FlutterBinaryMessenger, reader: QRCodeImageBridge, context: @escaping () -> String?) {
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
    private let reader: QRCodeImageBridge
    private let context: () -> String?
    private let birth: String?
    private var reading = false

    init(channel: FlutterMethodChannel, reader: QRCodeImageBridge, context: @escaping () -> String?) {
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
            if case .detections(let payloads) = result, let text = CoreBridge.totpImagePayload(payloads) {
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
                  data.count <= NativeImageLimits.maxBytes {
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
