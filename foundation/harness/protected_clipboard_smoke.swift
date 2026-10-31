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
  try clipboard.write("synthetic-owned",seconds:15)
  try check(board.string(forType:.string)=="synthetic-owned")
  try check(board.data(forType:.init("org.nspasteboard.ConcealedType")) != nil)
  clipboard.clear(); try check(board.string(forType:.string)==nil)
  try clipboard.write("synthetic-owned",seconds:30)
  board.clearContents();board.setString("synthetic-external",forType:.string)
  clipboard.clear();try check(board.string(forType:.string)=="synthetic-external")
  do { try clipboard.write("synthetic",seconds:0); throw Failed.invariant(#line) } catch is FileAccessFailure {}
  do { try clipboard.write(String(repeating:"s",count:1024*1024+1),seconds:15); throw Failed.invariant(#line) } catch is FileAccessFailure {}
  try check(board.string(forType:.string)=="synthetic-external")
  try check(try NativeClipboardWriteWindow.parse([:]) == nil)
  for invalid: [String: Any] in [
   ["notBeforeUnixSeconds": 1], ["notAfterUnixSeconds": 2],
   ["notBeforeUnixSeconds": true, "notAfterUnixSeconds": 2],
   ["notBeforeUnixSeconds": 1.5, "notAfterUnixSeconds": 2],
   ["notBeforeUnixSeconds": "1", "notAfterUnixSeconds": 2],
   ["notBeforeUnixSeconds": -1, "notAfterUnixSeconds": 2],
   ["notBeforeUnixSeconds": 2, "notAfterUnixSeconds": 2]
  ] {
   do { _ = try NativeClipboardWriteWindow.parse(invalid); throw Failed.invariant(#line) }
   catch is NativeClipboardWindowFailure {}
  }
  let expired = try NativeClipboardWriteWindow.parse(["notBeforeUnixSeconds": 0, "notAfterUnixSeconds": 1])!
  try check(expired.contains(0) && !expired.contains(1) && !expired.contains(-1) && !expired.contains(.nan))
  do { try clipboard.write("synthetic-stale",seconds:15,window:expired); throw Failed.invariant(#line) }
  catch is NativeClipboardWindowFailure {}
  try check(board.string(forType:.string)=="synthetic-external")
  let futureStart = Int64(Date().timeIntervalSince1970) + 60
  let future = try NativeClipboardWriteWindow.parse(["notBeforeUnixSeconds": futureStart, "notAfterUnixSeconds": futureStart + 30])!
  do { try clipboard.write("synthetic-clock-before-window",seconds:15,window:future); throw Failed.invariant(#line) }
  catch is NativeClipboardWindowFailure {}
  try check(board.string(forType:.string)=="synthetic-external")
  let boundary = Int64(Date().timeIntervalSince1970) + 1
  let short = try NativeClipboardWriteWindow.parse(["notBeforeUnixSeconds": boundary - 1, "notAfterUnixSeconds": boundary])!
  try clipboard.write("synthetic-short-window",seconds:60,window:short)
  RunLoop.main.run(until:Date(timeIntervalSince1970:Double(boundary)+0.2))
  try check(board.string(forType:.string)==nil)
  do { try clipboard.write("synthetic-queued-expired",seconds:15,window:short); throw Failed.invariant(#line) }
  catch is NativeClipboardWindowFailure {}
  try clipboard.write("synthetic-first",seconds:15)
  RunLoop.main.run(until:Date().addingTimeInterval(1))
  try clipboard.write("synthetic-second",seconds:15)
  RunLoop.main.run(until:Date().addingTimeInterval(14.2))
  try check(board.string(forType:.string)=="synthetic-second")
  RunLoop.main.run(until:Date().addingTimeInterval(1.2))
  try check(board.string(forType:.string)==nil)
  var temporary: NativeProtectedClipboard? = NativeProtectedClipboard(board:board)
  weak let released = temporary
  try temporary!.write("synthetic-temporary-owner",seconds:60)
  temporary = nil
  try check(released == nil && board.string(forType:.string) == nil)
  var finished = false, expiredInModal = false
  DispatchQueue.main.async {
   do {
    try clipboard.write("synthetic-modal",seconds:15)
    let mode = RunLoop.Mode("KeepluneSyntheticModal")
    CFRunLoopAddCommonMode(CFRunLoopGetMain(), CFRunLoopMode(rawValue: mode.rawValue as CFString))
    let deadline = Date().addingTimeInterval(15.8)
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
