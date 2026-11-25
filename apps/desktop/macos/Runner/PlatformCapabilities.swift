import FlutterMacOS
import Foundation

/// macOS atomic capabilities (architecture-boundaries.md "能力清单"). One
/// channel, one method per capability name, facts or a structured error only.
/// Capabilities not yet migrated report FlutterMethodNotImplemented, which the
/// UI turns into an explicit Unimplemented outcome (no substitute).
final class NativePlatformCapabilities {
    private let channel: FlutterMethodChannel
    private let clipboard: any NativeSensitiveClipboard

    init(messenger: FlutterBinaryMessenger, clipboard: any NativeSensitiveClipboard) {
        self.clipboard = clipboard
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
        default:
            // TODO: register each capability as its flow migrates to effects.
            result(FlutterMethodNotImplemented)
        }
    }
}
