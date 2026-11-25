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

enum NativeClipboardOwnership: Equatable {
    case unowned
    case owned(until: Date)
    case expiredAndCleared
}

protocol NativeSensitiveClipboard {
    var ownershipTicket: UUID { get }
    var ownership: NativeClipboardOwnership { get }
    func write(_ text: String, window: NativeClipboardWriteWindow) throws
    func clear() -> Bool
    func clear(ownedBy expected: UUID) -> Bool
}

// Platform-owned pasteboard ticket, never a vault/session or business state.
// A supplied private pasteboard keeps internal verification off the user's board.
final class NativeProtectedClipboard: NativeSensitiveClipboard {
    private static let clearRetryInterval: TimeInterval = 0.25
    private let board: NSPasteboard
    private let clearContents: (NSPasteboard) -> Void
    private let writeItem: (NSPasteboard, NSPasteboardItem) -> Bool
    private let now: () -> Date
    private var count: Int?
    private var ticket = UUID()
    private var deadline: Date?
    private var timer: Timer?
    private var cleared = false
    var ownershipTicket: UUID { ticket }
    var ownership: NativeClipboardOwnership {
        if let count, board.changeCount == count, let deadline {
            return .owned(until: deadline)
        }
        return cleared ? .expiredAndCleared : .unowned
    }
    init(
        board: NSPasteboard = .general,
        clearContents: @escaping (NSPasteboard) -> Void = { _ = $0.clearContents() },
        writeItem: @escaping (NSPasteboard, NSPasteboardItem) -> Bool = { $0.writeObjects([$1]) },
        now: @escaping () -> Date = { Date() }
    ) {
        self.board = board
        self.clearContents = clearContents
        self.writeItem = writeItem
        self.now = now
    }
    deinit {
        timer?.invalidate()
        clear()
    }
    @discardableResult
    func clear() -> Bool {
        cleared = false
        if let count, board.changeCount == count {
            clearContents(board)
            guard board.changeCount != count else { return false }
        }
        count = nil
        deadline = nil
        ticket = UUID()
        timer?.invalidate()
        timer = nil
        return true
    }
    func clear(ownedBy expected: UUID) -> Bool {
        // A different ticket proves this particular pasteboard claim is gone.
        expected != ticket || clear()
    }
    fileprivate func expire(_ current: UUID) {
        guard current == ticket else { return }
        let previousCount = board.changeCount
        let owned = count == previousCount
        guard clear() else {
            // AppKit did not release our ownership. Keep tracking the exact
            // ticket and retry the OS effect without extending its deadline.
            scheduleExpiry(after: Self.clearRetryInterval)
            return
        }
        cleared = owned && board.changeCount != previousCount &&
            (board.pasteboardItems?.isEmpty ?? true)
    }
    func write(_ text: String, window: NativeClipboardWriteWindow) throws {
        guard text.utf8.count <= 1024 * 1024 else { throw FileAccessFailure.resourceLimit }
        guard window.contains(now().timeIntervalSince1970) else { throw NativeClipboardWindowFailure.expired }
        let item = NSPasteboardItem()
        guard item.setString(text, forType: .string),
              item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")),
              clear() else {
            throw FileAccessFailure.unavailable
        }
        guard window.contains(now().timeIntervalSince1970) else { throw NativeClipboardWindowFailure.expired }
        let prepared = board.prepareForNewContents(with: .currentHostOnly)
        guard board.changeCount == prepared else { throw FileAccessFailure.revoked }
        guard window.contains(now().timeIntervalSince1970) else { throw NativeClipboardWindowFailure.expired }
        guard writeItem(board, item) else {
            if board.changeCount == prepared {
                count = prepared
                if !clear() { scheduleExpiry(after: Self.clearRetryInterval) }
            }
            throw FileAccessFailure.unavailable
        }
        // A later count may already belong to another application.
        guard board.changeCount == prepared else { throw FileAccessFailure.revoked }
        count = prepared
        let completed = now()
        guard window.contains(completed.timeIntervalSince1970) else {
            if !clear() { scheduleExpiry(after: Self.clearRetryInterval) }
            throw NativeClipboardWindowFailure.expired
        }
        let deadline = Date(timeIntervalSince1970: Double(window.notAfterUnixSeconds))
        self.deadline = deadline
        scheduleExpiry(after: deadline.timeIntervalSince(completed))
    }

    private func scheduleExpiry(after lifetime: TimeInterval) {
        // A main-queue block cannot run recursively inside a modal loop that
        // was entered from that queue. Common-mode timers must still expire.
        timer?.invalidate()
        let target = ClipboardExpiry(owner: self, ticket: ticket)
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
