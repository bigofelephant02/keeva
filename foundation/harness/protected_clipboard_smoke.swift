import AppKit
private enum Failed: Error { case invariant(Int) }
private func check(_ value: Bool, line: Int = #line) throws { if !value { throw Failed.invariant(line) } }
@main struct Probe {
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
  try clipboard.write("synthetic-first",seconds:15)
  RunLoop.main.run(until:Date().addingTimeInterval(1))
  try clipboard.write("synthetic-second",seconds:15)
  RunLoop.main.run(until:Date().addingTimeInterval(14.2))
  try check(board.string(forType:.string)=="synthetic-second")
  RunLoop.main.run(until:Date().addingTimeInterval(1.2))
  try check(board.string(forType:.string)==nil)
  print("PASS: private AppKit pasteboard ownership, conceal marker, bounded writes and real expiration; user clipboard untouched")
 }
}
