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

protocol NativeSensitiveClipboard {
    /// Opaque token of the current pasteboard claim, for withdrawal effects.
    var ownershipTicket: UUID { get }
    /// Writes concealed text and returns the claim's opaque token.
    func write(_ text: String, window: NativeClipboardWriteWindow) throws -> UUID
    func clear() -> Bool
    /// Clears only if this token still owns the pasteboard. Reports whether
    /// the call finished and whether the content was still ours.
    func clear(ownedBy expected: UUID) -> (done: Bool, wasOwned: Bool)
}

// Platform-owned pasteboard claim, never a vault/session or business state.
// Rust owns the deadline and asks for clearClipboardIfToken when it is due.
// A supplied private pasteboard keeps internal verification off the user's board.
final class NativeProtectedClipboard: NativeSensitiveClipboard {
    private let board: NSPasteboard
    private let clearContents: (NSPasteboard) -> Void
    private let writeItem: (NSPasteboard, NSPasteboardItem) -> Bool
    private let now: () -> Date
    private var count: Int?
    private var ticket = UUID()
    var ownershipTicket: UUID { ticket }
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
    deinit { clear() }
    @discardableResult
    func clear() -> Bool {
        if let count, board.changeCount == count {
            clearContents(board)
            guard board.changeCount != count else { return false }
        }
        count = nil
        ticket = UUID()
        return true
    }
    func clear(ownedBy expected: UUID) -> (done: Bool, wasOwned: Bool) {
        // A different ticket proves this particular pasteboard claim is gone.
        guard expected == ticket else { return (true, false) }
        let owned = count == board.changeCount
        return (clear(), owned)
    }
    func write(_ text: String, window: NativeClipboardWriteWindow) throws -> UUID {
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
        guard writeItem(board, item) else {
            if board.changeCount == prepared { count = prepared; _ = clear() }
            throw FileAccessFailure.unavailable
        }
        // A later count may already belong to another application.
        guard board.changeCount == prepared else { throw FileAccessFailure.revoked }
        count = prepared
        guard window.contains(now().timeIntervalSince1970) else {
            _ = clear()
            throw NativeClipboardWindowFailure.expired
        }
        return ticket
    }
}
