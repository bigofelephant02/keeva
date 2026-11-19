import AppKit
import CoreFoundation

enum NativeClipboardWindowFailure: Error { case invalid, expired }

// Validity window chosen by Rust. AppKit enforces it at the pasteboard boundary.
struct NativeClipboardWriteWindow {
    let notBeforeUnixSeconds: Int64
    let notAfterUnixSeconds: Int64
    static func parse(_ arguments: [String: Any]) throws -> Self {
        let before = arguments["notBeforeUnixSeconds"]
        let after = arguments["notAfterUnixSeconds"]
        func integer(_ value: Any?) throws -> Int64 {
            guard let number = value as? NSNumber,
                  CFGetTypeID(number) != CFBooleanGetTypeID(),
                  ["c", "s", "i", "l", "q", "C", "S", "I", "L", "Q"].contains(String(cString: number.objCType)),
                  let result = Int64(number.stringValue), result >= 0 else {
                throw NativeClipboardWindowFailure.invalid
            }
            return result
        }
        let lower = try integer(before), upper = try integer(after)
        guard upper > lower else { throw NativeClipboardWindowFailure.invalid }
        return Self(notBeforeUnixSeconds: lower, notAfterUnixSeconds: upper)
    }
    func contains(_ timestamp: TimeInterval) -> Bool {
        timestamp.isFinite && timestamp >= Double(notBeforeUnixSeconds) && timestamp < Double(notAfterUnixSeconds)
    }
}

// Platform-owned pasteboard ticket, never a vault/session or business state.
// A supplied private pasteboard keeps internal verification off the user's board.
final class NativeProtectedClipboard {
    private let board: NSPasteboard
    private var count: Int?
    private var ticket = UUID()
    private var timer: Timer?
    private var cleared = false
    var noticeSeconds: Int? {
        if let count, board.changeCount == count, let timer {
            return max(1, Int(ceil(timer.fireDate.timeIntervalSinceNow)))
        }
        return cleared ? 0 : nil
    }
    init(board: NSPasteboard = .general) { self.board = board }
    deinit { clear() }
    @discardableResult
    func clear() -> Bool {
        cleared = false
        ticket = UUID()
        timer?.invalidate(); timer = nil
        if let count, board.changeCount == count {
            board.clearContents()
            guard board.changeCount != count else { return false }
        }
        count = nil
        return true
    }
    fileprivate func expire(_ current: UUID) {
        guard current == ticket else { return }
        let previousCount = board.changeCount
        let owned = count == previousCount
        clear()
        cleared = owned && board.changeCount != previousCount &&
            (board.pasteboardItems?.isEmpty ?? true)
    }
    func write(_ text: String, window: NativeClipboardWriteWindow) throws {
        guard text.utf8.count <= 1024 * 1024 else { throw FileAccessFailure.resourceLimit }
        let now = Date().timeIntervalSince1970
        guard window.contains(now) else { throw NativeClipboardWindowFailure.expired }
        clear()
        board.prepareForNewContents(with: .currentHostOnly)
        guard board.setString(text, forType: .string),
              board.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")) else {
            board.clearContents(); throw FileAccessFailure.unavailable
        }
        count = board.changeCount
        // A main-queue block cannot run recursively inside a modal loop that
        // was entered from that queue. Common-mode timers must still expire.
        let target = ClipboardExpiry(owner: self, ticket: ticket)
        let lifetime = Double(window.notAfterUnixSeconds) - now
        let expiry = Timer(timeInterval: lifetime, target: target,
                           selector: #selector(ClipboardExpiry.fire(_:)), userInfo: nil, repeats: false)
        timer = expiry
        RunLoop.main.add(expiry, forMode: .common)
    }
}

// Timer retains its target, so this proxy weakly references the clipboard owner.
// A selector avoids transferring main-run-loop state into a Sendable closure.
private final class ClipboardExpiry: NSObject {
    private weak var owner: NativeProtectedClipboard?
    private let ticket: UUID
    init(owner: NativeProtectedClipboard, ticket: UUID) { self.owner = owner; self.ticket = ticket }
    @objc func fire(_ timer: Timer) { owner?.expire(ticket) }
}
