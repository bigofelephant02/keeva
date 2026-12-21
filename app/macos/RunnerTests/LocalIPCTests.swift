import Darwin
import Foundation
import Security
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

  func testLaunchCommandIsStrictAndWhitespaceTolerant() {
    for packet in ["{\"v\":1,\"kind\":\"launch\"}", " { \"kind\" : \"launch\", \"v\" : 1 } "] {
      XCTAssertTrue(LocalIPCTransport.isLaunchCommand(Data(packet.utf8)))
    }
    for packet in [
      "{\"v\":1,\"kind\":\"handshake\"}", "{\"v\":true,\"kind\":\"launch\"}",
      "{\"v\":\"1\",\"kind\":\"launch\"}", "{\"v\":2,\"kind\":\"launch\"}",
      "{\"v\":1,\"kind\":\"launch\",\"extra\":0}", "{\"v\":1.5,\"kind\":\"launch\"}", "invalid",
    ] {
      XCTAssertFalse(LocalIPCTransport.isLaunchCommand(Data(packet.utf8)), packet)
    }
  }

  func testHostStatusFramesContainOnlyNonSensitiveReason() throws {
    for reason in [LocalIPCTransport.HostStatusReason.appNotRunning, .serviceDisabled, .ready, .launchFailed] {
      let frame = try JSONSerialization.jsonObject(with: LocalIPCTransport.hostStatusFrame(reason: reason)) as? [String: Any]
      XCTAssertEqual(frame?.count, 3)
      XCTAssertEqual(frame?["v"] as? Int, 1)
      XCTAssertEqual(frame?["kind"] as? String, "hostStatus")
      XCTAssertEqual(frame?["reason"] as? String, reason.rawValue)
    }
  }

  func testSiblingAppResolutionRequiresExpectedBundleLayout() {
    let app = URL(fileURLWithPath: "/synthetic/Keeva.app", isDirectory: true)
    XCTAssertEqual(LocalIPCTransport.resolveSiblingAppBundleURL(
      helperExecutableURL: app.appendingPathComponent("Contents/Helpers/KeevaNativeMessagingHost")), app)
    for path in [
      "/synthetic/Keeva/Contents/Helpers/KeevaNativeMessagingHost",
      "/synthetic/Keeva.app/Contents/MacOS/KeevaNativeMessagingHost",
      "/synthetic/Keeva.app/Contents/Helpers/Other",
    ] {
      XCTAssertNil(LocalIPCTransport.resolveSiblingAppBundleURL(helperExecutableURL: URL(fileURLWithPath: path)))
    }
  }

  func testSignedTestHostWithoutHardenedRuntimeCannotActAsEitherPeer() throws {
    // The native test host has the app's code identifier and signing identity,
    // but it does not enable Hardened Runtime and cannot act as a production peer.
    try withSocketPair { sender, receiver in
      XCTAssertThrowsError(try LocalIPCTransport.verifyPeer(of: sender, expecting: .helper)) { error in
        XCTAssertEqual((error as? POSIXError)?.code, .EACCES)
      }
      XCTAssertThrowsError(try LocalIPCTransport.verifyPeer(of: receiver, expecting: .app)) { error in
        XCTAssertEqual((error as? POSIXError)?.code, .EACCES)
      }
    }
  }

  func testPeerRequirementPinsIdentifierAndLeafCertificateHash() {
    let hash = String(repeating: "a1b2c3d4", count: 5)
    let requirementString = LocalIPCTransport.peerRequirementString(for: .helper, leafSHA1: hash.uppercased())
    XCTAssertEqual(
      requirementString,
      "identifier \"tech.taicheng.keeva.bridge\" and certificate leaf = H\"\(hash)\""
    )
    var requirement: SecRequirement?
    XCTAssertEqual(
      SecRequirementCreateWithString((requirementString ?? "") as CFString, [], &requirement),
      errSecSuccess
    )
    XCTAssertNotNil(requirement)

    XCTAssertNil(LocalIPCTransport.peerRequirementString(for: .helper, leafSHA1: ""))
    XCTAssertNil(LocalIPCTransport.peerRequirementString(for: .helper, leafSHA1: "abcd"))
    XCTAssertNil(LocalIPCTransport.peerRequirementString(for: .helper, leafSHA1: String(repeating: "g", count: 40)))
  }

  func testHardenedRuntimeFlagPolicyEnforcesStaticDynamicAndDebugRules() {
    let runtime = SecCodeSignatureFlags.runtime.rawValue
    let validAndRuntime = SecCodeStatus.valid.rawValue | LocalIPCTransport.dynamicStatusRuntimeFlag
    let debugged = validAndRuntime | SecCodeStatus.debugged.rawValue
    let getTaskAllow = validAndRuntime | LocalIPCTransport.dynamicStatusGetTaskAllowFlag

    XCTAssertTrue(LocalIPCTransport.hasActiveHardenedRuntime(
      staticFlags: runtime, status: validAndRuntime, allowDebugged: false))
    XCTAssertFalse(LocalIPCTransport.hasActiveHardenedRuntime(
      staticFlags: 0, status: validAndRuntime, allowDebugged: false))
    XCTAssertFalse(LocalIPCTransport.hasActiveHardenedRuntime(
      staticFlags: runtime, status: LocalIPCTransport.dynamicStatusRuntimeFlag, allowDebugged: false))
    XCTAssertFalse(LocalIPCTransport.hasActiveHardenedRuntime(
      staticFlags: runtime, status: SecCodeStatus.valid.rawValue, allowDebugged: false))
    XCTAssertFalse(LocalIPCTransport.hasActiveHardenedRuntime(
      staticFlags: runtime, status: debugged, allowDebugged: false))
    XCTAssertFalse(LocalIPCTransport.hasActiveHardenedRuntime(
      staticFlags: runtime, status: getTaskAllow, allowDebugged: false))
    XCTAssertTrue(LocalIPCTransport.hasActiveHardenedRuntime(
      staticFlags: runtime, status: debugged, allowDebugged: true))
    XCTAssertTrue(LocalIPCTransport.hasActiveHardenedRuntime(
      staticFlags: runtime, status: getTaskAllow, allowDebugged: true))
  }

  func testEntitlementPolicyMatchesReleaseAndDebugAllowlists() {
    let lvOnly: [String: Any] = ["com.apple.security.cs.disable-library-validation": true]
    let debugApp: [String: Any] = [
      "com.apple.security.get-task-allow": true,
      "com.apple.security.cs.allow-jit": true,
      "com.apple.security.cs.disable-library-validation": true,
    ]
    let debugHelper: [String: Any] = ["com.apple.security.get-task-allow": true]
    let dyldEnv: [String: Any] = ["com.apple.security.cs.allow-dyld-environment-variables": true]

    XCTAssertTrue(LocalIPCTransport.hasAllowedEntitlements(
      for: .app, hasRawEntitlements: true, entitlements: lvOnly, allowDebugEntitlements: false))
    XCTAssertTrue(LocalIPCTransport.hasAllowedEntitlements(
      for: .app, hasRawEntitlements: false, entitlements: nil, allowDebugEntitlements: false))
    XCTAssertTrue(LocalIPCTransport.hasAllowedEntitlements(
      for: .helper, hasRawEntitlements: true, entitlements: [:], allowDebugEntitlements: false))
    XCTAssertFalse(LocalIPCTransport.hasAllowedEntitlements(
      for: .helper, hasRawEntitlements: true, entitlements: lvOnly, allowDebugEntitlements: false))
    XCTAssertFalse(LocalIPCTransport.hasAllowedEntitlements(
      for: .app, hasRawEntitlements: true, entitlements: debugApp, allowDebugEntitlements: false))
    XCTAssertFalse(LocalIPCTransport.hasAllowedEntitlements(
      for: .helper, hasRawEntitlements: true, entitlements: debugHelper, allowDebugEntitlements: false))
    XCTAssertFalse(LocalIPCTransport.hasAllowedEntitlements(
      for: .app, hasRawEntitlements: true, entitlements: nil, allowDebugEntitlements: false))
    XCTAssertFalse(LocalIPCTransport.hasAllowedEntitlements(
      for: .app, hasRawEntitlements: true, entitlements: dyldEnv, allowDebugEntitlements: true))
    XCTAssertTrue(LocalIPCTransport.hasAllowedEntitlements(
      for: .app, hasRawEntitlements: true, entitlements: debugApp, allowDebugEntitlements: true))
    XCTAssertTrue(LocalIPCTransport.hasAllowedEntitlements(
      for: .helper, hasRawEntitlements: true, entitlements: debugHelper, allowDebugEntitlements: true))
  }

  func testEndpointCannotEscapeIPCDirectory() {
    for endpoint in ["../outside", "/outside", ".", "..", "", "a/b", "a\\b", "a\u{0}b"] {
      XCTAssertThrowsError(try LocalIPCTransport.socketPath(endpoint: endpoint)) { error in
        XCTAssertEqual((error as? POSIXError)?.code, .EINVAL)
      }
    }
  }

  func testSafeBasenameEndpointsResolveInSecureDirectoryAndRejectInsecureDirectoryOrExistingFile() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("i-\(UUID().uuidString.prefix(6))")
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: base) }

    let ipcDir = base.appendingPathComponent("ipc")
    let pathA = try LocalIPCTransport.socketPath(endpoint: "fixture", in: ipcDir.path)
    let pathB = try LocalIPCTransport.socketPath(endpoint: "custom.sock", in: ipcDir.path)
    XCTAssertEqual(pathA, ipcDir.path + "/fixture")
    XCTAssertEqual(pathB, ipcDir.path + "/custom.sock")

    var info = stat()
    XCTAssertEqual(lstat(ipcDir.path, &info), 0)
    XCTAssertEqual(info.st_mode & 0o777, 0o700)

    let symlinkDir = base.appendingPathComponent("symlink-ipc")
    try FileManager.default.createSymbolicLink(atPath: symlinkDir.path, withDestinationPath: ipcDir.path)
    XCTAssertThrowsError(try LocalIPCTransport.socketPath(endpoint: "fixture", in: symlinkDir.path)) { error in
      XCTAssertEqual((error as? POSIXError)?.code, .EACCES)
    }

    let insecureDir = base.appendingPathComponent("badmode")
    try FileManager.default.createDirectory(at: insecureDir, withIntermediateDirectories: false)
    XCTAssertEqual(chmod(insecureDir.path, 0o755), 0)
    XCTAssertThrowsError(try LocalIPCTransport.socketPath(endpoint: "fixture", in: insecureDir.path)) { error in
      XCTAssertEqual((error as? POSIXError)?.code, .EACCES)
    }
    var insecureInfo = stat()
    XCTAssertEqual(lstat(insecureDir.path, &insecureInfo), 0)
    XCTAssertEqual(insecureInfo.st_mode & 0o777, 0o755)

    try Data([1]).write(to: URL(fileURLWithPath: pathA))
    let server = LocalIPC(
      resolveSocketPath: { try LocalIPCTransport.socketPath(endpoint: $0, in: ipcDir.path) },
      verifyPeer: { _ in },
      emit: { _ in }
    )
    XCTAssertThrowsError(try server.listen(endpoint: "fixture")) { error in
      XCTAssertEqual((error as? POSIXError)?.code, .EEXIST)
    }
    server.shutdown()
  }

  func testListenAcceptSendAcrossConnectionsWithoutHeadOfLineBlockingOrMainThreadDeadlock() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("l-\(UUID().uuidString.prefix(6))")
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: base) }
    let ipcDir = base.appendingPathComponent("s")

    let connectedExpectation = expectation(description: "Two connections authenticated")
    connectedExpectation.expectedFulfillmentCount = 2
    let messageExpectation = expectation(description: "Message received while main thread is busy")
    let disconnectedExpectation = expectation(description: "Connections disconnected")
    disconnectedExpectation.expectedFulfillmentCount = 2

    let lock = NSLock()
    var connectionIds: [String] = []
    var receivedMessages: [(String, Data)] = []
    let blockedMainSemaphore = DispatchSemaphore(value: 0)

    let server = LocalIPC(
      resolveSocketPath: { try LocalIPCTransport.socketPath(endpoint: $0, in: ipcDir.path) },
      verifyPeer: { _ in },
      emit: { event in
        lock.lock()
        defer { lock.unlock() }
        switch event {
        case let .connected(id, _):
          connectionIds.append(id)
          connectedExpectation.fulfill()
        case let .message(id, bytes):
          receivedMessages.append((id, bytes))
          blockedMainSemaphore.signal()
          messageExpectation.fulfill()
        case .disconnected:
          disconnectedExpectation.fulfill()
        }
      }
    )

    try server.listen(endpoint: "fixture")
    defer { server.shutdown() }

    func connectClient() throws -> Int32 {
      let path = try LocalIPCTransport.socketPath(endpoint: "fixture", in: ipcDir.path)
      let fd = socket(AF_UNIX, SOCK_STREAM, 0)
      XCTAssertGreaterThanOrEqual(fd, 0)
      try LocalIPCTransport.withAddress(path) { address, length in
        XCTAssertEqual(Darwin.connect(fd, address, length), 0)
      }
      return fd
    }

    let clientA = try connectClient()
    let clientB = try connectClient()
    defer {
      Darwin.close(clientA)
      Darwin.close(clientB)
    }

    wait(for: [connectedExpectation], timeout: 3)
    XCTAssertEqual(connectionIds.count, 2)

    try LocalIPCTransport.writeFrame(Data([9, 8, 7]), to: clientB)
    XCTAssertEqual(blockedMainSemaphore.wait(timeout: .now() + 2), .success)
    wait(for: [messageExpectation], timeout: 3)
    XCTAssertEqual(receivedMessages.first?.1, Data([9, 8, 7]))

    var smallBuf: Int32 = 1024
    _ = setsockopt(clientA, SOL_SOCKET, SO_RCVBUF, &smallBuf, socklen_t(MemoryLayout<Int32>.size))
    _ = setsockopt(clientA, SOL_SOCKET, SO_SNDBUF, &smallBuf, socklen_t(MemoryLayout<Int32>.size))
    let idA = connectionIds[0]
    let idB = connectionIds[1]
    let bigFrame = Data(repeating: 0xAA, count: 64 * 1024)
    let bSent = expectation(description: "Send on connection B completes without waiting on stalled A")
    server.send(connectionId: idA, bytes: bigFrame) { _ in }
    server.send(connectionId: idA, bytes: bigFrame) { _ in }
    server.send(connectionId: idB, bytes: Data([1, 2, 3])) { result in
      if case .success = result { bSent.fulfill() }
    }
    wait(for: [bSent], timeout: 0.8)

    try server.stop(endpoint: "fixture")
    wait(for: [disconnectedExpectation], timeout: 3)

    try server.listen(endpoint: "fixture")
    try server.stop(endpoint: "fixture")
  }

  func testClosedServerRejectsDataAndUnknownConnections() throws {
    let server = LocalIPC { _ in XCTFail("No event exists without an authenticated connection") }
    XCTAssertThrowsError(try server.listen(endpoint: "../outside"))
    let missingSend = expectation(description: "Missing connection rejects async send")
    var sendResult: Result<Void, Error>?
    server.send(connectionId: "missing", bytes: Data([1])) { result in
      sendResult = result
      missingSend.fulfill()
    }
    wait(for: [missingSend], timeout: 1)
    XCTAssertThrowsError(try XCTUnwrap(sendResult).get()) { error in
      XCTAssertEqual((error as? POSIXError)?.code, .ENOTCONN)
    }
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
      let maxPayload = Data((0..<(96 * 1024)).map { UInt8($0 & 0xFF) })
      let readerDone = expectation(description: "Read max-sized single-buffer frame")
      var readMax: Data?
      DispatchQueue.global(qos: .userInitiated).async {
        defer { readerDone.fulfill() }
        var raw = [UInt8](repeating: 0, count: 6)
        XCTAssertEqual(Darwin.recv(receiver, &raw, raw.count, MSG_WAITALL), 6)
        XCTAssertEqual(raw, [2, 0, 0, 0, 3, 128])
        readMax = try? LocalIPCTransport.readFrame(from: receiver)
      }
      try LocalIPCTransport.writeFrame(maxPayload, to: sender)
      Darwin.shutdown(sender, SHUT_WR)
      wait(for: [readerDone], timeout: 2)
      XCTAssertEqual(readMax, maxPayload)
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
