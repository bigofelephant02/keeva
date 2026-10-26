import Cocoa
import FlutterMacOS

// AppKit owns the concealed editing surface and its secure accessibility value.
// No Flutter runtime swizzling, private engine pointers or credential storage.
final class NativeSecureInputFactory: NSObject, FlutterPlatformViewFactory {
    private final class WeakView {
        weak var value: NativeSecureInputView?
        init(_ value: NativeSecureInputView) { self.value = value }
    }
    private let messenger: FlutterBinaryMessenger
    private let context: () -> String?
    private var views: [WeakView] = []

    init(messenger: FlutterBinaryMessenger, context: @escaping () -> String?) {
        self.messenger = messenger; self.context = context
    }
    func createArgsCodec() -> (FlutterMessageCodec & NSObjectProtocol)? {
        FlutterStandardMessageCodec.sharedInstance()
    }
    func create(withViewIdentifier viewId: Int64, arguments args: Any?) -> NSView {
        let data = args as? [String: Any] ?? [:]
        let birth = data["context"] as? String ?? ""
        let label = data["label"] as? String ?? "密码"
        let view = NativeSecureInputView(id: viewId, label: String(label.prefix(4096)),
            context: birth, currentContext: context, messenger: messenger)
        views.removeAll { $0.value == nil }
        views.append(WeakView(view))
        return view
    }
    func revokeAll() { views.forEach { $0.value?.revoke(notify: true) } }
    func accessibilityFields(in window: NSWindow) -> [Any] {
        views.compactMap { $0.value }.filter {
            $0.window === window && $0.isCurrent && !$0.field.isHiddenOrHasHiddenAncestor
        }.map { $0.field }
    }
    func editor(in window: NSWindow) -> NSTextView? {
        views.compactMap { $0.value }.first(where: {
            $0.window === window && $0.isCurrent && $0.field.currentEditor() === window.firstResponder
        })?.field.currentEditor() as? NSTextView
    }
}

private final class AccessibleSecureTextField: NSSecureTextField {
    override func accessibilityParent() -> Any? { window ?? super.accessibilityParent() }
}

private final class NativeSecureInputView: NSView, NSTextFieldDelegate {
    let field = AccessibleSecureTextField(frame: .zero)
    private let lifecycle: NativeSecureInputLifecycle
    private let currentContext: () -> String?
    private let channel: FlutterMethodChannel
    private var enabled = true
    private var wantsFocus = false
    var isCurrent: Bool { lifecycle.accepts(currentContext()) }

    init(id: Int64, label: String, context: String, currentContext: @escaping () -> String?,
         messenger: FlutterBinaryMessenger) {
        lifecycle = NativeSecureInputLifecycle(context: context)
        self.currentContext = currentContext
        channel = FlutterMethodChannel(name: "dev.keeplune/secure-input/\(id)", binaryMessenger: messenger)
        super.init(frame: .zero)
        field.font = NSFont.systemFont(ofSize: 16)
        field.isBordered = false; field.drawsBackground = false
        field.focusRingType = .none; field.textColor = .labelColor
        field.setAccessibilityLabel(label)
        field.delegate = self
        field.isEnabled = false
        field.translatesAutoresizingMaskIntoConstraints = false
        addSubview(field)
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: leadingAnchor),
            field.trailingAnchor.constraint(equalTo: trailingAnchor),
            field.centerYAnchor.constraint(equalTo: centerYAnchor),
            field.heightAnchor.constraint(equalToConstant: 24),
        ])
        channel.setMethodCallHandler { [weak self] call, result in
            guard let self else { result(FlutterError(code: "cancelled", message: nil, details: nil)); return }
            if call.method == "dispose" {
                self.revoke(notify: false); result(nil)
                self.channel.setMethodCallHandler(nil)
                return
            }
            guard self.isCurrent else {
                self.revoke(notify: false)
                result(FlutterError(code: "cancelled", message: nil, details: nil)); return
            }
            let args = call.arguments as? [String: Any] ?? [:]
            switch call.method {
            case "replace":
                guard let command = args["command"] as? UInt64, let text = args["value"] as? String,
                      self.lifecycle.replace(command: command, current: self.currentContext()) else {
                    result(FlutterError(code: "cancelled", message: nil, details: nil)); return
                }
                self.field.stringValue = text
                if let editor = self.field.currentEditor() as? NSTextView {
                    editor.string = text
                    editor.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
                }
                result(["revision": self.lifecycle.revision])
            case "settings":
                self.enabled = args["enabled"] as? Bool ?? true
                self.field.isEnabled = self.enabled
                if !self.enabled, self.field.currentEditor() === self.window?.firstResponder {
                    self.window?.makeFirstResponder(nil)
                }
                self.wantsFocus = args["autofocus"] as? Bool ?? false
                if self.wantsFocus { self.focus() }
                result(nil)
            case "focus": self.focus(); result(nil)
            case "blur":
                if self.field.currentEditor() === self.window?.firstResponder { self.window?.makeFirstResponder(nil) }
                result(nil)
            default: result(FlutterMethodNotImplemented)
            }
        }
    }
    required init?(coder: NSCoder) { nil }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if wantsFocus { focus() }
    }
    private func focus() {
        guard isCurrent, enabled else { return }
        wantsFocus = true
        if field.currentEditor() !== window?.firstResponder { window?.makeFirstResponder(field) }
    }
    func revoke(notify: Bool) {
        guard !lifecycle.revoked else { return }
        lifecycle.revoke()
        wantsFocus = false; enabled = false
        if let editor = field.currentEditor() as? NSTextView {
            editor.string = ""
            if window?.firstResponder === editor { window?.makeFirstResponder(nil) }
        }
        field.stringValue = ""; field.isEnabled = false
        if notify { channel.invokeMethod("revoked", arguments: nil) }
    }
    func controlTextDidBeginEditing(_ obj: Notification) {
        guard isCurrent else { revoke(notify: true); return }
        if let editor = field.currentEditor() as? NSTextView {
            editor.allowsUndo = false
            editor.isAutomaticTextCompletionEnabled = false
            editor.isAutomaticQuoteSubstitutionEnabled = false
            editor.isAutomaticDashSubstitutionEnabled = false
            editor.isAutomaticSpellingCorrectionEnabled = false
            editor.isContinuousSpellCheckingEnabled = false
            editor.isAutomaticTextReplacementEnabled = false
        }
        channel.invokeMethod("focus", arguments: true)
    }
    func controlTextDidEndEditing(_ obj: Notification) {
        guard isCurrent else { return }
        channel.invokeMethod("focus", arguments: false)
    }
    func controlTextDidChange(_ obj: Notification) {
        guard lifecycle.edited(current: currentContext()) else { revoke(notify: true); return }
        let text = (field.currentEditor() as? NSTextView)?.string ?? field.stringValue
        channel.invokeMethod("changed", arguments: ["revision": lifecycle.revision, "value": text])
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard isCurrent else { revoke(notify: true); return true }
        switch NSStringFromSelector(commandSelector) {
        case "insertNewline:": channel.invokeMethod("submitted", arguments: nil); return true
        case "insertTab:": channel.invokeMethod("traverse", arguments: true); return true
        case "insertBacktab:": channel.invokeMethod("traverse", arguments: false); return true
        case "cancelOperation:": channel.invokeMethod("escape", arguments: nil); return true
        default: return false
        }
    }
}
