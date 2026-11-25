import FlutterMacOS
import Foundation

/// macOS atomic capabilities (architecture-boundaries.md "能力清单"). One
/// channel, one method per capability name, facts or a structured error only.
/// Capabilities not yet migrated report FlutterMethodNotImplemented, which the
/// UI turns into an explicit Unimplemented outcome (no substitute).
final class NativePlatformCapabilities {
    private let channel: FlutterMethodChannel
    private let clipboard: any NativeSensitiveClipboard
    private let opener: any NativeWebsiteOpening

    init(messenger: FlutterBinaryMessenger, clipboard: any NativeSensitiveClipboard,
         opener: any NativeWebsiteOpening) {
        self.clipboard = clipboard
        self.opener = opener
        channel = FlutterMethodChannel(name: "dev.keeplune/capabilities", binaryMessenger: messenger)
        channel.setMethodCallHandler { [weak self] call, result in
            guard let self else { result(FlutterMethodNotImplemented); return }
            self.invoke(call.method, call.arguments as? [String: Any] ?? [:], result)
        }
    }

    deinit { channel.setMethodCallHandler(nil) }

    private func invoke(_ capability: String, _ args: [String: Any], _ result: FlutterResult) {
        switch capability {
        case "clipboardClearIfToken":
            guard let raw = args["token"] as? String, let token = UUID(uuidString: raw) else {
                result(FlutterError(code: "invalid_argument", message: nil, details: nil)); return
            }
            let outcome = clipboard.clear(ownedBy: token)
            result(["done": outcome.done, "wasOwned": outcome.wasOwned])
        case "openUrl":
            // Rust validated the address; the platform only converts and opens it.
            guard let text = args["url"] as? String, let url = URLComponents(string: text)?.url else {
                result(FlutterError(code: "invalid_argument", message: nil, details: nil)); return
            }
            guard opener.open(url) else {
                result(FlutterError(code: "launch_failed", message: nil, details: nil)); return
            }
            result(true)
        default:
            // TODO: register each capability as its flow migrates to effects.
            result(FlutterMethodNotImplemented)
        }
    }
}
