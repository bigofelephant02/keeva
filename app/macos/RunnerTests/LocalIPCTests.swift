import Darwin
import Foundation
import XCTest

final class LocalIPCTests: XCTestCase {
  private func withSocketPair(_ work: (Int32, Int32) throws -> Void) throws {
    var sockets: [Int32] = [-1, -1]
    guard socketpair(AF_UNIX, SOCK_STREAM, 0, &sockets) == 0 else {
      throw POSIXError(.EIO)
    }
    defer {
      Darwin.close(sockets[0])
      Darwin.close(sockets[1])
    }
    try work(sockets[0], sockets[1])
  }

  func testSignedTestHostWithoutProductionGroupCannotActAsEitherPeer() throws {
    // The native test host has the app's Team ID and code identifier. Its signed
    // entitlements omit the production app group.
    try withSocketPair { sender, receiver in
      XCTAssertThrowsError(try LocalIPCTransport.verifyPeer(of: sender, expecting: .helper)) { error in
        XCTAssertEqual((error as? POSIXError)?.code, .EACCES)
      }
      XCTAssertThrowsError(try LocalIPCTransport.verifyPeer(of: receiver, expecting: .app)) { error in
        XCTAssertEqual((error as? POSIXError)?.code, .EACCES)
      }
    }
  }

  func testEndpointCannotEscapeGroupDirectory() {
    for endpoint in ["../outside", "/outside", ".", "", "a\u{0}b"] {
      XCTAssertThrowsError(try LocalIPCTransport.socketPath(endpoint: endpoint)) { error in
        XCTAssertEqual((error as? POSIXError)?.code, .EINVAL)
      }
    }
  }

  func testClosedServerRejectsDataAndUnknownConnections() throws {
    let server = LocalIPC { _ in XCTFail("No event exists without an authenticated connection") }
    XCTAssertThrowsError(try server.listen(endpoint: "../outside"))
    XCTAssertThrowsError(try server.send(connectionId: "missing", bytes: Data([1])))
    XCTAssertThrowsError(try server.close(connectionId: "missing"))
    XCTAssertThrowsError(try server.stop(endpoint: "ipc.sock"))
    server.shutdown()
  }

  func testReaderPreservesBoundariesAndRecognizesEOFOnlyBetweenFrames() throws {
    try withSocketPair { sender, receiver in
      let frames: [UInt8] = [2, 0, 0, 0, 0, 255, 1, 0, 0, 0, 17]
      XCTAssertEqual(Darwin.write(sender, frames, frames.count), frames.count)
      Darwin.shutdown(sender, SHUT_WR)
      XCTAssertEqual(try LocalIPCTransport.readFrame(from: receiver), Data([0, 255]))
      XCTAssertEqual(try LocalIPCTransport.readFrame(from: receiver), Data([17]))
      XCTAssertNil(try LocalIPCTransport.readFrame(from: receiver))
    }
    for bytes: [UInt8] in [[1, 0], [2, 0, 0, 0], [2, 0, 0, 0, 7]] {
      try withSocketPair { sender, receiver in
        XCTAssertEqual(Darwin.write(sender, bytes, bytes.count), bytes.count)
        Darwin.shutdown(sender, SHUT_WR)
        XCTAssertThrowsError(try LocalIPCTransport.readFrame(from: receiver)) { error in
          XCTAssertEqual((error as? POSIXError)?.code, .EPROTO)
        }
      }
    }
  }

  func testWriterRejectsOversizeWithoutSendingAPartialFrame() throws {
    try withSocketPair { sender, receiver in
      XCTAssertThrowsError(try LocalIPCTransport.writeFrame(Data(count: 96 * 1024 + 1), to: sender))
      try LocalIPCTransport.writeFrame(Data([3, 128]), to: sender)
      Darwin.shutdown(sender, SHUT_WR)
      var raw = [UInt8](repeating: 0, count: 7)
      XCTAssertEqual(Darwin.recv(receiver, &raw, raw.count, MSG_WAITALL), 6)
      XCTAssertEqual(Array(raw.prefix(6)), [2, 0, 0, 0, 3, 128])
    }
  }

  func testReaderRejectsOversizeBeforeReceivingPayload() throws {
    try withSocketPair { sender, receiver in
      // 96 KiB + 1 in little-endian order.
      let header: [UInt8] = [1, 128, 1, 0]
      XCTAssertEqual(Darwin.write(sender, header, header.count), header.count)
      Darwin.shutdown(sender, SHUT_WR)
      XCTAssertThrowsError(try LocalIPCTransport.readFrame(from: receiver)) { error in
        XCTAssertEqual((error as? POSIXError)?.code, .EMSGSIZE)
      }
    }
  }
}
