import Cocoa
import FlutterMacOS

private final class SecureInputFocusOwner {
    weak var view: NSView?
}

// AppKit owns named search and concealed editing surfaces. Password controls
// remain NSSecureTextField with a secure accessibility value.
// No Flutter runtime swizzling, private engine pointers or credential storage.
final class NativeSecureInputFactory: NSObject, FlutterPlatformViewFactory {
    private final class WeakView {
        weak var value: NativeSecureInputView?
        init(_ value: NativeSecureInputView) { self.value = value }
    }
    private let messenger: FlutterBinaryMessenger
    private let searching: Bool
    private let context: () -> String?
    private let focusOwner = SecureInputFocusOwner()
    private var views: [WeakView] = []

    init(messenger: FlutterBinaryMessenger, searching: Bool = false, context: @escaping () -> String?) {
        self.searching = searching; self.messenger = messenger; self.context = context
    }
    func createArgsCodec() -> (FlutterMessageCodec & NSObjectProtocol)? {
        FlutterStandardMessageCodec.sharedInstance()
    }
    func create(withViewIdentifier viewId: Int64, arguments args: Any?) -> NSView {
        let data = args as? [String: Any] ?? [:]
        let birth = data["context"] as? String ?? ""
        let label = data["label"] as? String ?? "密码"
        let view = NativeSecureInputView(id: viewId, label: String(label.prefix(4096)),
            context: birth, searching: searching, currentContext: context, focusOwner: focusOwner, messenger: messenger)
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
    func focusSearch(in window: NSWindow) -> Bool {
        guard searching, let view = views.compactMap({ $0.value }).first(where: {
            $0.window === window && $0.isCurrent && $0.field.isEnabled && !$0.field.isHiddenOrHasHiddenAncestor
        }) else { return false }
        view.field.selectText(nil)
        return view.field.currentEditor() === window.firstResponder
    }
    func editor(in window: NSWindow) -> NSTextView? {
        views.compactMap { $0.value }.first(where: {
            $0.window === window && $0.isCurrent && $0.field.currentEditor() === window.firstResponder
        })?.field.currentEditor() as? NSTextView
    }
}

private protocol InputFocusReporting: AnyObject { var onFocus: (() -> Void)? { get set } }

private final class AccessibleSearchField: NSSearchField, InputFocusReporting {
    var onFocus: (() -> Void)?
    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onFocus?() }
        return accepted
    }
    override func accessibilityParent() -> Any? { window ?? super.accessibilityParent() }
}

private final class AccessibleSecureTextField: NSSecureTextField, InputFocusReporting {
    var onFocus: (() -> Void)?
    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onFocus?() }
        return accepted
    }
    override func accessibilityParent() -> Any? { window ?? super.accessibilityParent() }
}

private final class NativeSecureInputView: NSView, NSTextFieldDelegate {
    let field: NSTextField
    private let searching: Bool
    private var inputHeight: NSLayoutConstraint?
    private let lifecycle: NativeSecureInputLifecycle
    private let currentContext: () -> String?
    private let channel: FlutterMethodChannel
    private let focusOwner: SecureInputFocusOwner
    private var enabled = true
    private var wantsFocus = false
    private var detaching = false
    private var focusSerial: UInt64 = 0
    private var selectionBeforeEnd: NSRange?
    var isCurrent: Bool { lifecycle.accepts(currentContext()) }

    init(id: Int64, label: String, context: String, searching: Bool, currentContext: @escaping () -> String?,
         focusOwner: SecureInputFocusOwner, messenger: FlutterBinaryMessenger) {
        self.searching = searching
        field = searching ? AccessibleSearchField(frame: .zero) : AccessibleSecureTextField(frame: .zero)
        lifecycle = NativeSecureInputLifecycle(context: context)
        self.currentContext = currentContext
        self.focusOwner = focusOwner
        channel = FlutterMethodChannel(name: "dev.keeplune/\(searching ? "search-input" : "secure-input")/\(id)", binaryMessenger: messenger)
        super.init(frame: .zero)
        field.font = NSFont.systemFont(ofSize: searching ? 14 : 16)
        field.isBordered = false; field.drawsBackground = searching
        if let search = field as? NSSearchField {
            search.isBezeled = true
            search.bezelStyle = .roundedBezel
            search.maximumRecents = 0
            search.recentsAutosaveName = nil
            search.recentSearches = []
            search.placeholderString = label
            search.toolTip = "搜索标题、用户名、网址或分组"
            search.setAccessibilityIdentifier("keeplune-search")
            search.sendsSearchStringImmediately = true
            search.sendsWholeSearchString = false
            search.target = self; search.action = #selector(searchAction(_:))
        }
        field.focusRingType = searching ? .default : .none; field.textColor = .labelColor
        field.setAccessibilityLabel(label)
        field.delegate = self
        (field as? InputFocusReporting)?.onFocus = { [weak self] in self?.beganFocus() }
        field.isEnabled = false
        field.translatesAutoresizingMaskIntoConstraints = false
        addSubview(field)
        let height = field.heightAnchor.constraint(equalToConstant: searching ? 28 : 24)
        inputHeight = height
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: leadingAnchor),
            field.trailingAnchor.constraint(equalTo: trailingAnchor),
            field.centerYAnchor.constraint(equalTo: centerYAnchor),
            height,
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
                if self.searching, let size = args["fontSize"] as? Double {
                    guard size.isFinite, size >= 8, size <= 128 else {
                        result(FlutterError(code: "invalid", message: nil, details: nil)); return
                    }
                    self.field.font = NSFont.systemFont(ofSize: size)
                    self.inputHeight?.constant = size + 14
                }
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
                self.wantsFocus = false
                if self.focusOwner.view === self { self.focusOwner.view = nil }
                if let window = self.window, let editor = self.field.currentEditor(), editor === window.firstResponder {
                    // Flutter owns the next traversal target. Returning to its
                    // canvas keeps subsequent Tab/Shift-Tab key events flowing;
                    // nil would leave the NSWindow itself as first responder.
                    window.makeFirstResponder(window.contentView)
                }
                result(nil)
            default: result(FlutterMethodNotImplemented)
            }
        }
    }
    required init?(coder: NSCoder) { nil }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            detaching = true
            // Preserve only the editor that actually owned focus before a
            // compositor reparent, never an earlier autofocus request.
            wantsFocus = isCurrent && focusOwner.view === self
        }
        super.viewWillMove(toWindow: newWindow)
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        let anotherEditor = detaching && window?.firstResponder is NSTextView &&
            field.currentEditor() !== window?.firstResponder
        let restoredSelection = detaching ? selectionBeforeEnd : nil
        detaching = false
        if wantsFocus && focusOwner.view === self && !anotherEditor {
            focus()
            if let range = restoredSelection, let editor = field.currentEditor() as? NSTextView {
                let length = (editor.string as NSString).length
                if range.location <= length, range.length <= length - range.location { editor.setSelectedRange(range) }
            }
        }
        else { wantsFocus = false }
        selectionBeforeEnd = nil
    }
    private func focus() {
        guard isCurrent, enabled else { return }
        guard let window else { wantsFocus = true; focusOwner.view = self; return }
        // Attachment can recur during Flutter composition. Consume the request
        // once, so a previously focused field cannot steal a sibling's editor.
        wantsFocus = false
        if field.currentEditor() !== window.firstResponder { window.makeFirstResponder(field) }
    }
    func revoke(notify: Bool) {
        guard !lifecycle.revoked else { return }
        lifecycle.revoke()
        selectionBeforeEnd = nil
        wantsFocus = false; enabled = false
        if focusOwner.view === self { focusOwner.view = nil }
        if let editor = field.currentEditor() as? NSTextView {
            editor.string = ""
            if window?.firstResponder === editor { window?.makeFirstResponder(nil) }
        }
        field.stringValue = ""; field.isEnabled = false
        (field as? NSSearchField)?.recentSearches = []
        if notify { channel.invokeMethod("revoked", arguments: nil) }
    }
    private func beganFocus() {
        guard isCurrent else { revoke(notify: true); return }
        focusSerial &+= 1
        wantsFocus = false
        focusOwner.view = self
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
    func controlTextDidBeginEditing(_ obj: Notification) { beganFocus() }
    func controlTextDidEndEditing(_ obj: Notification) {
        if focusOwner.view === self, let editor = obj.userInfo?["NSFieldEditor"] as? NSTextView {
            selectionBeforeEnd = editor.selectedRange()
        }
        // AppKit ends editing before viewWillMove when a compositor detaches
        // a view. Let an immediate reattachment renew focus before notifying
        // Flutter; a real move to another editor still reports focus loss.
        let serial = focusSerial
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isCurrent, self.focusSerial == serial,
                  self.field.currentEditor() == nil else { return }
            self.wantsFocus = false
            if self.focusOwner.view === self { self.focusOwner.view = nil }
            self.channel.invokeMethod("focus", arguments: false)
        }
    }
    @objc private func searchAction(_ sender: NSSearchField) {
        controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: sender))
    }
    func controlTextDidChange(_ obj: Notification) {
        guard lifecycle.edited(current: currentContext()) else { revoke(notify: true); return }
        let text = (field.currentEditor() as? NSTextView)?.string ?? field.stringValue
        channel.invokeMethod("changed", arguments: ["revision": lifecycle.revision, "value": text])
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard isCurrent else { revoke(notify: true); return true }
        switch NSStringFromSelector(commandSelector) {
        case "moveDown:":
            if searching { channel.invokeMethod("navigate", arguments: 1); return true }; return false
        case "moveUp:":
            if searching { channel.invokeMethod("navigate", arguments: -1); return true }; return false
        case "insertNewline:": channel.invokeMethod("submitted", arguments: nil); return true
        case "insertTab:": channel.invokeMethod("traverse", arguments: true); return true
        case "insertBacktab:": channel.invokeMethod("traverse", arguments: false); return true
        case "cancelOperation:": channel.invokeMethod("escape", arguments: nil); return true
        default: return false
        }
    }
}
