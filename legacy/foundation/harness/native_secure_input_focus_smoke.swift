// Internal offscreen controls only: never inspects or drives another app.
import Cocoa
import FlutterMacOS

final class Messenger: NSObject, FlutterBinaryMessenger {
    var handlers: [String: FlutterBinaryMessageHandler] = [:]
    func send(onChannel channel: String, message: Data?) {}
    func send(onChannel channel: String, message: Data?, binaryReply callback: FlutterBinaryReply?) { callback?(nil) }
    func setMessageHandlerOnChannel(_ channel: String, binaryMessageHandler handler: FlutterBinaryMessageHandler?) -> FlutterBinaryMessengerConnection {
        handlers[channel] = handler
        return Int64(handlers.count)
    }
    func cleanUpConnection(_ connection: FlutterBinaryMessengerConnection) {}
    func call(_ id: Int64, _ name: String, _ args: [String: Any] = [:]) {
        let codec = FlutterStandardMethodCodec.sharedInstance()
        handlers["dev.keeplune/secure-input/\(id)"]?(codec.encode(FlutterMethodCall(methodName: name, arguments: args)), { _ in })
    }
}
@main struct Probe {
    static func main() {
        _ = NSApplication.shared
        let messenger = Messenger()
        let factory = NativeSecureInputFactory(messenger: messenger) { "synthetic-focus-context" }
        let first = factory.create(withViewIdentifier: 1, arguments: ["context":"synthetic-focus-context", "label":"First"])
        let second = factory.create(withViewIdentifier: 2, arguments: ["context":"synthetic-focus-context", "label":"Second"])
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 400, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        let root = NSView(frame: NSRect(x: 0,y: 0,width: 400,height: 200))
        window.contentView = root
        first.frame = NSRect(x: 0,y: 100,width: 300,height: 40)
        second.frame = NSRect(x: 0,y: 40,width: 300,height: 40)
        root.addSubview(first); root.addSubview(second)
        messenger.call(1,"replace",["command":1,"value":"synthetic-first"])
        messenger.call(2,"replace",["command":1,"value":"synthetic-second"])
        messenger.call(1,"settings",["enabled":true,"autofocus":true])
        messenger.call(2,"settings",["enabled":true,"autofocus":false])
        guard let a = first.subviews.first as? NSSecureTextField, let b = second.subviews.first as? NSSecureTextField else { exit(2) }
        guard window.makeFirstResponder(b), b.currentEditor() === window.firstResponder else { print("SETUP_FAILED"); exit(2) }
        first.removeFromSuperview(); root.addSubview(first)
        let preserved = b.currentEditor() === window.firstResponder && a.currentEditor() == nil
        print(preserved ? "PASS: reattaching first secure input preserves second editor focus" : "FAIL: first secure input reclaimed second editor focus")
        (b.currentEditor() as? NSTextView)?.setSelectedRange(NSRange(location: 3, length: 0))
        second.removeFromSuperview(); root.addSubview(second)
        guard (b.currentEditor() as? NSTextView)?.selectedRange() == NSRange(location: 3, length: 0) else { print("FAIL: reattachment changed secure input insertion position"); exit(1) }
        guard b.currentEditor() === window.firstResponder else { print("FAIL: active secure editor lost focus on reattachment"); exit(1) }
        second.removeFromSuperview()
        let ordinary = NSTextField(frame: NSRect(x:0,y:0,width:300,height:30))
        root.addSubview(ordinary)
        guard window.makeFirstResponder(ordinary) else { exit(2) }
        root.addSubview(second)
        guard ordinary.currentEditor() === window.firstResponder else { print("FAIL: detached secure editor stole ordinary editor focus"); exit(1) }
        guard a.stringValue == "synthetic-first", b.stringValue == "synthetic-second" else { exit(1) }
        factory.revokeAll()
        let retired = factory.create(withViewIdentifier: 3, arguments: ["context":"retired-context", "label":"Retired"])
        root.addSubview(retired)
        guard let retiredField = retired.subviews.first as? NSSecureTextField else { exit(2) }
        messenger.call(1,"replace",["command":2,"value":"synthetic-late"])
        messenger.call(3,"replace",["command":1,"value":"synthetic-stale"])
        messenger.call(1,"focus")
        messenger.call(2,"focus")
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02))
        guard a.stringValue.isEmpty, b.stringValue.isEmpty, retiredField.stringValue.isEmpty,
              ordinary.currentEditor() === window.firstResponder else {
            print("FAIL: retired input accepted a value or focus")
            exit(1)
        }
        print("PASS: active reattachment, ordinary editor ownership and revoked value and focus refusal")
        exit(preserved ? 0 : 1)
    }
}
