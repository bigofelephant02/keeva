import AppKit
import CoreFoundation
private enum Failed: Error { case invariant(Int) }
private func check(_ value: Bool, line: Int = #line) throws { if !value { throw Failed.invariant(line) } }
@main @MainActor struct Probe {
 static func main() {
  do { try run() }
  catch Failed.invariant(let line) { FileHandle.standardError.write(Data("CLIPBOARD_INVARIANT_\(line)\n".utf8)); exit(1) }
  catch { FileHandle.standardError.write(Data("CLIPBOARD_PLATFORM_FAILURE\n".utf8)); exit(1) }
 }
 static func run() throws {
  let board=NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
  let clipboard=NativeProtectedClipboard(board:board)
  func window(_ seconds: Int64) -> NativeClipboardWriteWindow {
   let now = Int64(Date().timeIntervalSince1970.rounded(.up))
   return NativeClipboardWriteWindow(notBeforeUnixSeconds: now - 1, notAfterUnixSeconds: now + seconds)
  }
  try clipboard.write("synthetic-owned",window:window(15))
  try check(board.string(forType:.string)=="synthetic-owned")
  try check(board.data(forType:.init("org.nspasteboard.ConcealedType")) != nil)
  clipboard.clear(); try check(board.string(forType:.string)==nil)
  try clipboard.write("synthetic-owned",window:window(30))
  board.clearContents();board.setString("synthetic-external",forType:.string)
  clipboard.clear();try check(board.string(forType:.string)=="synthetic-external")
  do { try clipboard.write(String(repeating:"s",count:1024*1024+1),window:window(15)); throw Failed.invariant(#line) } catch is FileAccessFailure {}
  try check(board.string(forType:.string)=="synthetic-external")
  for invalid: [String: Any] in [
   [:], ["notBeforeUnixSeconds": 1], ["notAfterUnixSeconds": 2],
   ["notBeforeUnixSeconds": true, "notAfterUnixSeconds": 2],
   ["notBeforeUnixSeconds": 1.5, "notAfterUnixSeconds": 2],
   ["notBeforeUnixSeconds": "1", "notAfterUnixSeconds": 2],
   ["notBeforeUnixSeconds": -1, "notAfterUnixSeconds": 2],
   ["notBeforeUnixSeconds": 2, "notAfterUnixSeconds": 2]
  ] {
   do { _ = try NativeClipboardWriteWindow.parse(invalid); throw Failed.invariant(#line) }
   catch is NativeClipboardWindowFailure {}
  }
  let expired = try NativeClipboardWriteWindow.parse(["notBeforeUnixSeconds": 0, "notAfterUnixSeconds": 1])
  try check(expired.contains(0) && !expired.contains(1) && !expired.contains(-1) && !expired.contains(.nan))
  do { try clipboard.write("synthetic-stale",window:expired); throw Failed.invariant(#line) }
  catch is NativeClipboardWindowFailure {}
  try check(board.string(forType:.string)=="synthetic-external")
  let futureStart = Int64(Date().timeIntervalSince1970) + 60
  let future = try NativeClipboardWriteWindow.parse(["notBeforeUnixSeconds": futureStart, "notAfterUnixSeconds": futureStart + 30])
  do { try clipboard.write("synthetic-clock-before-window",window:future); throw Failed.invariant(#line) }
  catch is NativeClipboardWindowFailure {}
  try check(board.string(forType:.string)=="synthetic-external")
  let boundary = Int64(Date().timeIntervalSince1970) + 1
  let short = try NativeClipboardWriteWindow.parse(["notBeforeUnixSeconds": boundary - 1, "notAfterUnixSeconds": boundary])
  try clipboard.write("synthetic-short-window",window:short)
  RunLoop.main.run(until:Date(timeIntervalSince1970:Double(boundary)+0.2))
  try check(board.string(forType:.string)==nil)
  do { try clipboard.write("synthetic-queued-expired",window:short); throw Failed.invariant(#line) }
  catch is NativeClipboardWindowFailure {}

  let retryBoard = NSPasteboard.withUniqueName()
  defer { retryBoard.releaseGlobally() }
  var refusedClears = 2
  var attempts = 0
  let retrying = NativeProtectedClipboard(board: retryBoard, clearContents: {
   attempts += 1
   if refusedClears > 0 { refusedClears -= 1; return }
   $0.clearContents()
  })
  let retryWindow = window(1)
  try retrying.write("synthetic-retry", window: retryWindow)
  try check(retrying.ownership == .owned(until: Date(timeIntervalSince1970: Double(retryWindow.notAfterUnixSeconds))))
  try check(!retrying.clear())
  do {
   try retrying.write("synthetic-replacement", window: window(15))
   throw Failed.invariant(#line)
  } catch is FileAccessFailure {}
  try check(retryBoard.string(forType: .string) == "synthetic-retry")
  refusedClears = 1
  RunLoop.main.run(until: Date(timeIntervalSince1970: Double(retryWindow.notAfterUnixSeconds) + 0.75))
  try check(attempts >= 4 && retryBoard.string(forType: .string) == nil)
  try check(retrying.ownership == .expiredAndCleared)

  var refuseWithdrawal = true
  let exact = NativeProtectedClipboard(board: retryBoard, clearContents: {
   if !refuseWithdrawal { $0.clearContents() }
  })
  try exact.write("synthetic-old-claim", window: window(30))
  let oldTicket = exact.ownershipTicket
  try check(!exact.clear(ownedBy: oldTicket))
  refuseWithdrawal = false
  try exact.write("synthetic-new-claim", window: window(30))
  try check(exact.clear(ownedBy: oldTicket))
  try check(retryBoard.string(forType: .string) == "synthetic-new-claim")
  try check(exact.clear(ownedBy: exact.ownershipTicket))
  try check(retryBoard.string(forType: .string) == nil)

  let replaced = NativeProtectedClipboard(board: retryBoard, writeItem: { board, item in
   guard board.writeObjects([item]) else { return false }
   board.clearContents()
   return board.setString("synthetic-other-owner", forType: .string)
  })
  do {
   try replaced.write("synthetic-interrupted", window: window(15))
   throw Failed.invariant(#line)
  } catch let error as FileAccessFailure {
   try check(error == .revoked)
  }
  try check(replaced.ownership == .unowned && replaced.clear())
  try check(retryBoard.string(forType: .string) == "synthetic-other-owner")

  let edge = window(60)
  let validTime = Date(timeIntervalSince1970: Double(edge.notBeforeUnixSeconds))
  let expiredTime = Date(timeIntervalSince1970: Double(edge.notAfterUnixSeconds))
  var timeChecks = 0
  let lateBeforeWrite = NativeProtectedClipboard(board: retryBoard, writeItem: { _, _ in
   fatalError("expired text must not reach the clipboard")
  }, now: {
   timeChecks += 1
   return timeChecks < 3 ? validTime : expiredTime
  })
  do { try lateBeforeWrite.write("synthetic-expired-before-write", window: edge); throw Failed.invariant(#line) }
  catch NativeClipboardWindowFailure.expired {}
  try check(timeChecks == 3 && retryBoard.string(forType: .string) == nil)

  var currentTime = validTime
  let lateAfterWrite = NativeProtectedClipboard(board: retryBoard, writeItem: { board, item in
   let written = board.writeObjects([item])
   currentTime = expiredTime
   return written
  }, now: { currentTime })
  do { try lateAfterWrite.write("synthetic-expired-during-write", window: edge); throw Failed.invariant(#line) }
  catch NativeClipboardWindowFailure.expired {}
  try check(retryBoard.string(forType: .string) == nil && lateAfterWrite.ownership == .unowned)

  let firstWindow = window(15)
  try clipboard.write("synthetic-first",window:firstWindow)
  RunLoop.main.run(until:Date().addingTimeInterval(1))
  let secondWindow = window(15)
  try clipboard.write("synthetic-second",window:secondWindow)
  RunLoop.main.run(until:Date(timeIntervalSince1970:Double(firstWindow.notAfterUnixSeconds)+0.2))
  try check(board.string(forType:.string)=="synthetic-second")
  RunLoop.main.run(until:Date(timeIntervalSince1970:Double(secondWindow.notAfterUnixSeconds)+0.2))
  try check(board.string(forType:.string)==nil)
  var temporary: NativeProtectedClipboard? = NativeProtectedClipboard(board:board)
  weak let released = temporary
  try temporary!.write("synthetic-temporary-owner",window:window(60))
  temporary = nil
  try check(released == nil && board.string(forType:.string) == nil)
  var finished = false, expiredInModal = false
  DispatchQueue.main.async {
   do {
    let modalWindow = window(15)
    try clipboard.write("synthetic-modal",window:modalWindow)
    let mode = RunLoop.Mode("KeepluneSyntheticModal")
    CFRunLoopAddCommonMode(CFRunLoopGetMain(), CFRunLoopMode(rawValue: mode.rawValue as CFString))
    let deadline = Date(timeIntervalSince1970:Double(modalWindow.notAfterUnixSeconds)+0.2)
    while Date() < deadline {
     if !RunLoop.main.run(mode:mode,before:deadline) { Thread.sleep(forTimeInterval:0.005) }
    }
    expiredInModal = board.string(forType:.string) == nil
   } catch { expiredInModal = false }
   finished = true
  }
  let limit = Date().addingTimeInterval(18)
  while !finished && Date() < limit { RunLoop.main.run(until:Date().addingTimeInterval(0.05)) }
  try check(finished && expiredInModal)
  print("PASS: private AppKit pasteboard ownership, conceal marker, bounded writes and real expiration; user clipboard untouched")
 }
}
