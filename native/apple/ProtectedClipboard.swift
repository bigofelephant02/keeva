import AppKit

// Platform-owned pasteboard ticket, never a vault/session or business state.
// A supplied private pasteboard keeps internal verification off the user's board.
final class NativeProtectedClipboard {
    private let board: NSPasteboard
    private var count: Int?
    private var ticket = UUID()
    private var timer: DispatchWorkItem?
    init(board: NSPasteboard = .general) { self.board = board }
    deinit { clear() }
    func clear() {
        ticket = UUID()
        timer?.cancel(); timer = nil
        if let count, board.changeCount == count { board.clearContents() }
        count = nil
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
        let current = ticket
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.ticket == current else { return }
            self.clear()
        }
        timer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(seconds), execute: work)
    }
}
