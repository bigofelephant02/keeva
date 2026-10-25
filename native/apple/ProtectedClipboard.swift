import AppKit

// Platform-owned pasteboard ticket, never a vault/session or business state.
// A supplied private pasteboard keeps internal verification off the user's board.
final class NativeProtectedClipboard {
    private let board: NSPasteboard
    private var count: Int?
    private var ticket = UUID()
    private var timer: Timer?
    init(board: NSPasteboard = .general) { self.board = board }
    deinit { clear() }
    func clear() {
        ticket = UUID()
        timer?.invalidate(); timer = nil
        if let count, board.changeCount == count { board.clearContents() }
        count = nil
    }
    fileprivate func expire(_ current: UUID) {
        guard current == ticket else { return }
        clear()
    }
    func write(_ text: String, seconds: Int) throws {
        guard [15, 30, 60].contains(seconds), text.utf8.count <= 1024 * 1024 else { throw FileAccessFailure.resourceLimit }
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
        let expiry = Timer(timeInterval: Double(seconds), target: target,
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
