import Darwin
import Foundation
import LocalAuthentication
import XCTest

private final class StubPanelPresenter: FilePanelPresenting {
  var nextOpenURL: URL?
  var nextSaveURL: URL?

  func pickOpenFile(allowedExtensions: [String], completion: @escaping (URL?) -> Void) {
    completion(nextOpenURL)
  }

  func pickSaveFile(suggestedName: String, allowedExtensions: [String], completion: @escaping (URL?) -> Void) {
    completion(nextSaveURL)
  }
}

private final class StubClipboardPasteboard: ClipboardPasteboard {
  var changeCount: Int? = 10
  var written: [(text: String, concealed: Bool)] = []
  var nextWriteCount: Int? = 11
  var clearSucceeds = true
  private(set) var clearCount = 0

  var currentChangeCount: Int? { changeCount }

  func writeText(_ text: String, concealed: Bool) -> Int? {
    written.append((text, concealed))
    if let next = nextWriteCount {
      changeCount = next
    }
    return nextWriteCount
  }

  func clearContents() -> Int? {
    clearCount += 1
    guard clearSucceeds else { return nil }
    let next = (changeCount ?? 0) + 1
    changeCount = next
    return next
  }
}

private struct StubClipboardImageReader: ClipboardImageReading {
  let result: Result<(png: Data?, tiff: Data?), PlatformImageError>

  func readPasteboardBytes(maxBytes: Int) -> Result<(png: Data?, tiff: Data?), PlatformImageError> {
    result
  }
}

private final class StubScreenCapturer: ScreenImageCapturing {
  var capturedRequests: [(displayID: UInt32?, excludeSelf: Bool, maxEdgePx: Int, maxBytes: Int)] = []
  var nextResult: Result<Data, PlatformImageError> = .failure(.unavailable)

  func capture(
    displayID: UInt32?,
    excludeSelf: Bool,
    maxEdgePx: Int,
    maxBytes: Int,
    completion: @escaping (Result<Data, PlatformImageError>) -> Void
  ) {
    capturedRequests.append((displayID, excludeSelf, maxEdgePx, maxBytes))
    completion(nextResult)
  }
}

private final class StubWindowHost: WindowChannelHost {
  var isMainWindow = true
  var secureInputStatus: OSStatus? = noErr
  var secureInputTransitions: [Bool] = []
  var updatedMenuReferences: [String: String]?
  var updatedHiddenMenuIds: Set<String>?
  var updateMenuItemsResult = true
  var statusItemResult = true
  var lastStatusItemArguments: Any?
  var activateResult = true
  var hideResult = true
  var terminationResult = true
  var closeSecondaryResult = true
  var closeSecondaryWindowsResult = true
  var closeSecondaryWindowsCount = 0
  var stateNotifyCount = 0
  var dragCount = 0
  var doubleClickCount = 0
  var windowControlActions: [String] = []
  var appliedPresentations: [WindowPresentation] = []
  var openSecondaryRequests: [(main: String, id: String, title: String, argument: String?, presentation: WindowPresentation)] = []
  var promptWindowCloseRequests: [(requestId: String, windowId: String, scope: String)] = []
  var promptWindowCloseOutcome: Result<Bool, PlatformChannelError> = .success(true)
  var hiddenSecondaryIds: [String] = []
  var hideSecondaryError: PlatformChannelError?
  var restoredSecondaryBatches: [[String]] = []
  var completedTerminationIds: [[String]] = []
  var completeTerminationError: PlatformChannelError?
  var metrics = WindowChromeMetrics(topInset: 38, extendsIntoTitlebar: true, controlRects: [NSRect(x: 12, y: 12, width: 14, height: 14)])

  func setSecureInputActive(_ active: Bool) -> OSStatus? {
    secureInputTransitions.append(active)
    return secureInputStatus
  }

  func updateMenuItems(references: [String: String], hiddenIds: Set<String>) -> Bool {
    updatedMenuReferences = references
    updatedHiddenMenuIds = hiddenIds
    return updateMenuItemsResult
  }

  func setStatusItem(_ arguments: Any?) -> Bool {
    lastStatusItemArguments = arguments
    return statusItemResult
  }

  func activateMainWindow() -> Bool { activateResult }
  func hideMainWindow() -> Bool { hideResult }
  func requestApplicationTermination() -> Bool { terminationResult }
  func notifyStateChanged() { stateNotifyCount += 1 }
  func applyWindowPresentation(_ presentation: WindowPresentation) -> Bool {
    appliedPresentations.append(presentation)
    return true
  }
  func openSecondaryWindow(
    main: String,
    id: String,
    title: String,
    argument: String?,
    presentation: WindowPresentation,
    reply: @escaping PlatformReply
  ) {
    openSecondaryRequests.append((main, id, title, argument, presentation))
    reply(.success(nil))
  }
  func closeSecondaryWindow() -> Bool { closeSecondaryResult }
  func closeSecondaryWindows() -> Bool {
    closeSecondaryWindowsCount += 1
    return closeSecondaryWindowsResult
  }
  func promptWindowClose(requestId: String, windowId: String, scope: String, reply: @escaping PlatformReply) {
    promptWindowCloseRequests.append((requestId, windowId, scope))
    switch promptWindowCloseOutcome {
    case .success(let approved):
      reply(.success(approved))
    case .failure(let error):
      reply(.failure(error))
    }
  }
  func hideSecondaryWindow(_ windowId: String) -> PlatformChannelError? {
    hiddenSecondaryIds.append(windowId)
    return hideSecondaryError
  }
  func restoreSecondaryWindows(_ windowIds: [String]) {
    restoredSecondaryBatches.append(windowIds)
  }
  func completeTermination(closeWindowIds: [String], reply: @escaping PlatformReply) {
    completedTerminationIds.append(closeWindowIds)
    if let completeTerminationError {
      reply(.failure(completeTerminationError))
    } else {
      reply(.success(nil))
    }
  }
  func currentWindowChromeMetrics() -> WindowChromeMetrics? { metrics }
  func startWindowDrag() { dragCount += 1 }
  func performTitlebarDoubleClick() { doubleClickCount += 1 }
  func performWindowControl(_ action: String) -> Bool {
    windowControlActions.append(action)
    return ["minimize", "maximize", "close"].contains(action)
  }
}

private final class StubBiometricContext: BiometricAuthContext {
  var interactionNotAllowed = false
  var evaluatedPolicyDomainState: Data? = Data([1, 2, 3])
  var biometryType: LABiometryType
  var canEvaluateError: Error?
  var evaluateResult: Result<Bool, Error> = .success(true)
  private(set) var evaluateReasons: [String] = []
  private(set) var evaluateCount = 0

  init(biometryType: LABiometryType = .touchID, canEvaluateError: Error? = nil) {
    self.biometryType = biometryType
    self.canEvaluateError = canEvaluateError
  }

  func canEvaluateBiometrics() throws {
    if let canEvaluateError { throw canEvaluateError }
  }

  func evaluateBiometrics(localizedReason: String) async throws -> Bool {
    evaluateCount += 1
    evaluateReasons.append(localizedReason)
    return try evaluateResult.get()
  }
  func invalidate() {}
}

private final class InMemoryKeychainStorage: KeychainItemStorage {
  private var items: [String: [String: Any]] = [:]

  func copyMatching(_ query: [String: Any]) -> (status: OSStatus, result: CFTypeRef?) {
    let returnAttributes = (query[kSecReturnAttributes as String] as? Bool) == true
    let returnData = (query[kSecReturnData as String] as? Bool) == true
    guard let account = query[kSecAttrAccount as String] as? String else {
      return (errSecSuccess, Array(items.values) as CFArray)
    }
    guard let stored = items[account] else { return (errSecItemNotFound, nil) }
    var out: [String: Any] = [:]
    if returnAttributes {
      for (k, v) in stored where k != (kSecValueData as String) { out[k] = v }
    }
    if returnData, let data = stored[kSecValueData as String] {
      out[kSecValueData as String] = data
    }
    return (errSecSuccess, out as CFDictionary)
  }

  func add(_ item: [String: Any]) -> OSStatus {
    guard let account = item[kSecAttrAccount as String] as? String else { return errSecParam }
    if items[account] != nil { return errSecDuplicateItem }
    items[account] = item
    return errSecSuccess
  }

  func update(_ query: [String: Any], with attributesToUpdate: [String: Any]) -> OSStatus {
    guard let account = query[kSecAttrAccount as String] as? String,
          var existing = items[account] else { return errSecItemNotFound }
    for (k, v) in attributesToUpdate { existing[k] = v }
    items[account] = existing
    return errSecSuccess
  }

  func delete(_ query: [String: Any]) -> OSStatus {
    guard let account = query[kSecAttrAccount as String] as? String else { return errSecParam }
    return items.removeValue(forKey: account) != nil ? errSecSuccess : errSecItemNotFound
  }
}

final class PlatformChannelHandlersTests: XCTestCase {
  private func invoke(
    _ handler: PlatformMethodHandling,
    method: String,
    arguments: Any? = nil
  ) throws -> Result<Any?, PlatformChannelError> {
    let done = expectation(description: "Invoke \(method)")
    var outcome: Result<Any?, PlatformChannelError>?
    let handled = handler.handle(method: method, arguments: arguments) { result in
      outcome = result
      done.fulfill()
    }
    XCTAssertTrue(handled, "Handler must handle \(method)")
    wait(for: [done], timeout: 2)
    return try XCTUnwrap(outcome)
  }

  private func withSyntheticDir(_ work: (URL) throws -> Void) throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pch-\(UUID().uuidString.prefix(8))")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    try work(dir)
  }

  func testClipboardHandlerReturnsThreeStateClearResultWithoutClearingUnverifiableOwnership() throws {
    let board = StubClipboardPasteboard()
    let handler = ClipboardChannelHandler(pasteboard: board)

    let token = try XCTUnwrap(try invoke(handler, method: "clipboardWrite", arguments: [
      "text": "synthetic-secret",
      "concealed": true,
    ]).get() as? String)
    XCTAssertEqual(token, "11")
    XCTAssertEqual(board.written.count, 1)
    XCTAssertEqual(board.written[0].text, "synthetic-secret")
    XCTAssertTrue(board.written[0].concealed)

    XCTAssertEqual(
      try invoke(handler, method: "clipboardClearIfToken", arguments: ["clipboardToken": "11"]).get() as? String,
      "cleared"
    )
    XCTAssertEqual(board.clearCount, 1)

    XCTAssertEqual(
      try invoke(handler, method: "clipboardClearIfToken", arguments: ["clipboardToken": "11"]).get() as? String,
      "ownerChanged"
    )
    XCTAssertEqual(board.clearCount, 1)

    XCTAssertEqual(
      try invoke(handler, method: "clipboardClearIfToken", arguments: ["clipboardToken": ""]).get() as? String,
      "failed"
    )
    board.changeCount = nil
    XCTAssertEqual(
      try invoke(handler, method: "clipboardClearIfToken", arguments: ["clipboardToken": "12"]).get() as? String,
      "failed"
    )
    XCTAssertEqual(board.clearCount, 1)

    board.changeCount = 15
    board.clearSucceeds = false
    XCTAssertEqual(
      try invoke(handler, method: "clipboardClearIfToken", arguments: ["clipboardToken": "15"]).get() as? String,
      "failed"
    )
    XCTAssertEqual(board.clearCount, 2)
  }

  func testImageCaptureHandlerReturnsFailedForNonpositiveBoundsAndUnsupportedForMobileEntries() throws {
    let capturer = StubScreenCapturer()
    let handler = ImageCaptureChannelHandler(
      makeClipboardReader: { StubClipboardImageReader(result: .failure(.empty)) },
      makeScreenCapturer: { capturer }
    )

    for (edge, bytes) in [(0, 4096), (-5, 4096), (128, 0), (128, -1)] {
      let clipResult = try invoke(handler, method: "clipboardReadImage", arguments: [
        "maxEdgePx": edge,
        "maxBytes": bytes,
      ])
      guard case .failure(let clipError) = clipResult else {
        return XCTFail("Expected clipboardReadImage failure")
      }
      XCTAssertEqual(clipError.code, "failed")

      let screenResult = try invoke(handler, method: "captureScreenImage", arguments: [
        "excludeSelf": true,
        "maxEdgePx": edge,
        "maxBytes": bytes,
      ])
      guard case .failure(let screenError) = screenResult else {
        return XCTFail("Expected captureScreenImage failure")
      }
      XCTAssertEqual(screenError.code, "failed")
    }
    XCTAssertTrue(capturer.capturedRequests.isEmpty)

    capturer.nextResult = .success(Data([137, 80, 78, 71]))
    let ok = try invoke(handler, method: "captureScreenImage", arguments: [
      "displayId": 17,
      "excludeSelf": false,
      "maxEdgePx": 1024,
      "maxBytes": 4096,
    ])
    XCTAssertEqual(try ok.get() as? PlatformBytes, PlatformBytes(Data([137, 80, 78, 71])))
    XCTAssertEqual(capturer.capturedRequests.first?.displayID, 17)
    XCTAssertEqual(capturer.capturedRequests.first?.excludeSelf, false)

    for mobile in ["pickPhotoImage", "captureCameraImage"] {
      let result = try invoke(handler, method: mobile)
      guard case .failure(let error) = result else { return XCTFail("Expected unsupported") }
      XCTAssertEqual(error, .unsupported)
    }
  }

  func testExternalAuthHandlerReturnsFalseForInvalidSchemesAndForwardsValidHttpAndWebAuth() throws {
    var openedURLs: [URL] = []
    let webAuth = WebAuthenticator(makeSession: { _, _, _ in
      throw PlatformWebAuthError.unsupported
    })
    let handler = ExternalAuthChannelHandler(webAuthenticator: webAuth) { url in
      openedURLs.append(url)
      return true
    }

    for invalid in [
      "file:///synthetic",
      "smb://example.invalid/share",
      "javascript:alert(1)",
      "https://",
      "",
      "https://example.invalid\n",
    ] {
      let result = try invoke(handler, method: "openURL", arguments: ["url": invalid])
      XCTAssertEqual(try result.get() as? Bool, false, "Expected false for \(invalid)")
    }
    XCTAssertTrue(openedURLs.isEmpty)

    XCTAssertEqual(
      try invoke(handler, method: "openURL", arguments: ["url": "https://example.invalid/path"]).get() as? Bool,
      true
    )
    XCTAssertEqual(openedURLs.map(\.absoluteString), ["https://example.invalid/path"])

    let webResult = try invoke(handler, method: "openWebAuth", arguments: [
      "authUrl": "https://auth.example.test/authorize",
      "callbackScheme": "keeva-test",
    ])
    guard case .failure(let authError) = webResult else { return XCTFail("Expected unsupported") }
    XCTAssertEqual(authError.code, "unsupported")
  }

  func testLocalIPCControllerSurvivesEventSinkDetachUntilExplicitShutdown() throws {
    try withSyntheticDir { dir in
      let ipcDir = dir.appendingPathComponent("s")
      var receivedWhileDetached = false
      let secondConnected = expectation(description: "Second connection emitted after detach and reattach")

      let controller = LocalIPCController { emit in
        LocalIPC(
          resolveSocketPath: { try LocalIPCTransport.socketPath(endpoint: $0, in: ipcDir.path) },
          verifyPeer: { _ in },
          emit: emit
        )
      }
      let handler = LocalIPCChannelHandler(controller: controller)
      defer { controller.shutdown() }

      let token1 = controller.attachEventSink { _ in
        receivedWhileDetached = true
      }
      _ = try invoke(handler, method: "localIpcListen", arguments: ["endpoint": "fixture"]).get()

      controller.detachEventSink(token1)

      let path = try LocalIPCTransport.socketPath(endpoint: "fixture", in: ipcDir.path)
      let client1 = socket(AF_UNIX, SOCK_STREAM, 0)
      XCTAssertGreaterThanOrEqual(client1, 0)
      defer { Darwin.close(client1) }
      try LocalIPCTransport.withAddress(path) { address, length in
        XCTAssertEqual(Darwin.connect(client1, address, length), 0)
      }

      var reattachedCount = 0
      _ = controller.attachEventSink { payload in
        if payload["event"] as? String == "localIpcConnected" {
          reattachedCount += 1
          if reattachedCount == 1 {
            secondConnected.fulfill()
          }
        }
      }
      let client2 = socket(AF_UNIX, SOCK_STREAM, 0)
      XCTAssertGreaterThanOrEqual(client2, 0)
      defer { Darwin.close(client2) }
      try LocalIPCTransport.withAddress(path) { address, length in
        XCTAssertEqual(Darwin.connect(client2, address, length), 0)
      }
      wait(for: [secondConnected], timeout: 3)

      _ = try invoke(handler, method: "localIpcStop", arguments: ["endpoint": "fixture"]).get()
      XCTAssertFalse(receivedWhileDetached)
    }
  }

  func testFileChannelHandlerSupportsReadAboveLegacyCapSaveIdentityDropsAndReveal() throws {
    try withSyntheticDir { dir in
      let presenter = StubPanelPresenter()
      var revealed: [URL] = []
      var emittedEvents: [[String: Any]] = []
      let handler = FileChannelHandler(
        panels: presenter,
        supportDirectoryProvider: { dir.path },
        revealURL: { revealed.append($0) }
      )
      handler.emitEvent = { event in
        emittedEvents.append(event)
        return true
      }

      XCTAssertEqual(try invoke(handler, method: "applicationSupportDirectory").get() as? String, dir.path)

      let newFileURL = dir.appendingPathComponent("synthetic-created.kdbx")
      presenter.nextSaveURL = newFileURL
      let pickedSave = try XCTUnwrap(
        try invoke(handler, method: "pickSaveFile", arguments: [
          "suggestedName": "synthetic-created.kdbx",
          "allowedExtensions": ["kdbx"],
        ]).get() as? [String: Any]
      )
      let grantToken = try XCTUnwrap(pickedSave["token"] as? String)
      XCTAssertEqual(pickedSave["displayName"] as? String, "synthetic-created.kdbx")
      XCTAssertNotNil(pickedSave["destinationIdentity"] as? [String: String])

      let created = try XCTUnwrap(
        try invoke(handler, method: "writeNewFile", arguments: [
          "grant": grantToken,
          "bytes": PlatformBytes(Data([1, 2, 3])),
        ]).get() as? [String: Any]
      )
      let ref = try XCTUnwrap(created["reference"] as? String)

      let read = try XCTUnwrap(
        try invoke(handler, method: "readFile", arguments: [
          "reference": ref,
          "maxBytes": 40 * 1024 * 1024,
        ]).get() as? [String: Any]
      )
      XCTAssertEqual(read["bytes"] as? PlatformBytes, PlatformBytes(Data([1, 2, 3])))

      _ = try invoke(handler, method: "revealInFileManager", arguments: ["reference": ref]).get()
      XCTAssertEqual(revealed.map { $0.resolvingSymlinksInPath() }, [newFileURL.resolvingSymlinksInPath()])

      let secondFileURL = dir.appendingPathComponent("dropped-2.kdbx")
      try Data([9]).write(to: secondFileURL)
      XCTAssertTrue(handler.receiveDrop(newFileURL))
      XCTAssertTrue(handler.receiveDrop(secondFileURL))
      XCTAssertEqual(emittedEvents.count, 2)
      let handle1 = try XCTUnwrap(emittedEvents[0]["handle"] as? String)
      let handle2 = try XCTUnwrap(emittedEvents[1]["handle"] as? String)
      _ = try invoke(handler, method: "discardHandle", arguments: ["handle": handle1]).get()
      let createdFromDrop2 = try XCTUnwrap(
        try invoke(handler, method: "createReference", arguments: ["handle": handle2]).get() as? [String: Any]
      )
      XCTAssertEqual(createdFromDrop2["displayName"] as? String, "dropped-2.kdbx")
      _ = try invoke(handler, method: "releaseReference", arguments: ["reference": ref]).get()
    }
  }

  func testFileChannelHandlerRunsReadOnlyOperationsConcurrently() throws {
    let firstEntered = expectation(description: "First read-only call started")
    let secondCompleted = expectation(description: "Second read-only call completed while first blocked")
    let releaseFirst = DispatchSemaphore(value: 0)
    defer { releaseFirst.signal() }
    var callCount = 0
    let countLock = NSLock()
    let handler = FileChannelHandler(
      panels: StubPanelPresenter(),
      supportDirectoryProvider: {
        let index = countLock.withLock {
          callCount += 1
          return callCount
        }
        if index == 1 {
          firstEntered.fulfill()
          _ = releaseFirst.wait(timeout: .now() + 2)
        }
        return "/synthetic/support-\(index)"
      }
    )

    var firstOutcome: Result<Any?, PlatformChannelError>?
    let firstDone = expectation(description: "First finished")
    XCTAssertTrue(handler.handle(method: "applicationSupportDirectory", arguments: nil) { result in
      firstOutcome = result
      firstDone.fulfill()
    })
    wait(for: [firstEntered], timeout: 1)

    var secondOutcome: Result<Any?, PlatformChannelError>?
    XCTAssertTrue(handler.handle(method: "applicationSupportDirectory", arguments: nil) { result in
      secondOutcome = result
      secondCompleted.fulfill()
    })
    wait(for: [secondCompleted], timeout: 1)
    releaseFirst.signal()
    wait(for: [firstDone], timeout: 1)
    XCTAssertEqual(try firstOutcome?.get() as? String, "/synthetic/support-1")
    XCTAssertEqual(try secondOutcome?.get() as? String, "/synthetic/support-2")
  }

  func testFileAndLocalIPCHandlersMapInvalidInputsToFileErrorContractInsteadOfInvalidArgument() throws {
    let fileHandler = FileChannelHandler(panels: StubPanelPresenter())
    for (method, expectedCode) in [
      ("readFile", "invalidReference"),
      ("atomicReplace", "invalidReference"),
      ("releaseReference", "invalidReference"),
      ("revealInFileManager", "invalidReference"),
      ("createReference", "io"),
      ("discardHandle", "io"),
      ("writeNewFile", "io"),
      ("discardSaveGrant", "io"),
    ] {
      guard case .failure(let error) = try invoke(fileHandler, method: method, arguments: nil) else {
        return XCTFail("Expected failure for \(method)")
      }
      XCTAssertEqual(error.code, expectedCode, "\(method) must not emit invalidArgument (maps to FileError.unexpected)")
    }

    let ipcHandler = LocalIPCChannelHandler()
    for method in ["localIpcListen", "localIpcStop", "localIpcSend", "localIpcClose"] {
      guard case .failure(let error) = try invoke(ipcHandler, method: method, arguments: nil) else {
        return XCTFail("Expected failure for \(method)")
      }
      XCTAssertEqual(error.code, "io", "\(method) must map missing arguments to io, not invalidArgument")
    }
  }

  func testSecureStoreAndWindowHandlersAndRouterCoverAllMethodsWithoutOverlap() throws {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("keeva-handler-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
    let storage = InMemoryKeychainStorage()
    let store = SecureStore(
      service: "tech.taicheng.keeva.contracts." + UUID().uuidString,
      storage: storage,
      makeContext: { StubBiometricContext(biometryType: .touchID) },
      storageDirectory: dir,
      biometricStorage: InMemoryBiometricStorage()
    )
    let secureHandler = SecureStoreChannelHandler(
      store: store,
      makeBiometricContext: { StubBiometricContext(biometryType: .faceID) }
    )
    XCTAssertEqual(try invoke(secureHandler, method: "biometricCapability").get() as? String, "faceId")
    _ = try invoke(secureHandler, method: "keychainPut", arguments: [
      "account": "acc",
      "bytes": PlatformBytes(Data([7, 8])),
      "policy": "whenUnlockedThisDeviceOnly",
      "prompt": "",
    ]).get()
    XCTAssertEqual(try invoke(secureHandler, method: "keychainList").get() as? [String], ["acc"])
    XCTAssertEqual(
      try invoke(secureHandler, method: "keychainGet", arguments: ["account": "acc", "prompt": ""]).get() as? PlatformBytes,
      PlatformBytes(Data([7, 8]))
    )
    _ = try invoke(secureHandler, method: "keychainDelete", arguments: ["account": "acc"]).get()
    XCTAssertEqual(try invoke(secureHandler, method: "keychainList").get() as? [String], [])

    let windowHost = StubWindowHost()
    let windowHandler = WindowChannelHandler(host: windowHost)
    var windowEvents: [[String: Any]] = []
    windowHandler.emitEvent = { event in
      windowEvents.append(event)
      return true
    }
    _ = try invoke(windowHandler, method: "setSecureInputActive", arguments: ["active": true]).get()
    XCTAssertEqual(windowHost.secureInputTransitions, [true])
    _ = try invoke(windowHandler, method: "setMenuItems", arguments: [
      "items": [["id": "save", "enabled": true, "visible": true, "reference": "ref-1"]],
    ]).get()
    XCTAssertEqual(windowHost.updatedMenuReferences, ["save": "ref-1"])
    _ = try invoke(windowHandler, method: "setStatusItem", arguments: nil).get()
    XCTAssertNil(windowHost.lastStatusItemArguments)
    _ = try invoke(windowHandler, method: "openWindow", arguments: [
      "main": "settingsMain",
      "id": "settings",
      "title": "Settings",
      "argument": "appearance",
    ]).get()
    XCTAssertEqual(windowHost.openSecondaryRequests.first?.argument, "appearance")
    _ = try invoke(windowHandler, method: "setWindowPresentation", arguments: [
      "title": "Synthetic Title",
      "initialWidth": 900.0,
      "initialHeight": 620.0,
      "minWidth": 520.0,
      "minHeight": 420.0,
      "backgroundArgb": 0xFF141C2C,
    ]).get()
    XCTAssertEqual(windowHost.appliedPresentations.last?.title, "Synthetic Title")
    XCTAssertEqual(windowHost.appliedPresentations.last?.initialSize, NSSize(width: 900, height: 620))
    XCTAssertEqual(windowHost.appliedPresentations.last?.minimumSize, NSSize(width: 520, height: 420))
    XCTAssertEqual(windowHost.appliedPresentations.last?.backgroundArgb, 0xFF141C2C)

    _ = try invoke(windowHandler, method: "openWindow", arguments: [
      "main": "settingsMain",
      "id": "secondary-1",
      "title": "Secondary",
      "initialWidth": 720,
      "initialHeight": 540,
      "minWidth": 500,
      "minHeight": 400,
      "backgroundArgb": 0xFFFFFFFF,
    ]).get()
    XCTAssertEqual(windowHost.openSecondaryRequests.last?.presentation.initialSize, NSSize(width: 720, height: 540))
    XCTAssertEqual(windowHost.openSecondaryRequests.last?.presentation.minimumSize, NSSize(width: 500, height: 400))
    XCTAssertEqual(windowHost.openSecondaryRequests.last?.presentation.backgroundArgb, 0xFFFFFFFF)

    for badArgs: Any? in [
      nil,
      [:],
      ["initialWidth": 800],
      ["minHeight": 400],
      ["initialWidth": 0, "initialHeight": 600],
      ["initialWidth": Double.nan, "initialHeight": 600],
      ["backgroundArgb": true],
      ["backgroundArgb": 12.5],
      ["backgroundArgb": Int64(UInt32.max) + 1],
      ["title": 42],
    ] {
      guard case .failure(let error) = try invoke(windowHandler, method: "setWindowPresentation", arguments: badArgs) else {
        return XCTFail("Expected invalidArgument for \(String(describing: badArgs))")
      }
      XCTAssertEqual(error, .invalidArgument)
    }

    let insets = try XCTUnwrap(try invoke(windowHandler, method: "windowInsets").get() as? [String: Any])
    XCTAssertEqual(insets["topInset"] as? Double, 38)
    windowHandler.windowArgument("arg-1")
    windowHandler.menuSelected("item-1")
    XCTAssertEqual(windowEvents.map { $0["event"] as? String }, ["windowArgument", "menuSelected"])

    let allHandlers: [PlatformMethodHandling] = [
      windowHandler,
      FileChannelHandler(panels: StubPanelPresenter()),
      ClipboardChannelHandler(pasteboard: StubClipboardPasteboard()),
      ImageCaptureChannelHandler(),
      secureHandler,
      ExternalAuthChannelHandler(webAuthenticator: WebAuthenticator(makeSession: { _, _, _ in throw PlatformWebAuthError.unsupported })),
      LocalIPCChannelHandler(),
    ]
    let router = PlatformMethodRouter(handlers: allHandlers)
    let unknownDone = expectation(description: "Unknown method returns notImplemented")
    router.dispatch(method: "unknownMethod", arguments: nil) { result in
      if case .notImplemented = result { unknownDone.fulfill() }
    }
    wait(for: [unknownDone], timeout: 1)

    let expectedMethods = [
      "pickOpenFile", "pickSaveFile", "localIpcListen", "localIpcStop", "localIpcSend", "localIpcClose",
      "applicationSupportDirectory", "createReference", "releaseReference", "discardHandle", "readFile",
      "atomicReplace", "writeNewFile", "discardSaveGrant", "keychainPut", "keychainGet", "keychainDelete",
      "keychainList", "biometricCapability", "clipboardWrite", "clipboardClearIfToken", "clipboardReadImage",
      "captureScreenImage", "pickPhotoImage", "captureCameraImage", "setStatusItem", "activateWindow",
      "hideWindow", "requestApplicationTermination", "openURL", "openWebAuth", "revealInFileManager",
      "openWindow", "closeWindow", "stateChanged", "windowInsets", "startWindowDrag",
      "performTitlebarDoubleClick", "performWindowControl", "setSecureInputActive", "setMenuItems", "setWindowPresentation",
      "promptWindowClose", "hideSecondaryWindow", "restoreSecondaryWindows", "completeTermination", "closeSecondaryWindows",
    ]
    for method in expectedMethods {
      let claimedBy = allHandlers.filter { handler in
        handler.handle(method: method, arguments: nil) { _ in }
      }
      XCTAssertEqual(claimedBy.count, 1, "Method \(method) must be handled by exactly one handler")
    }
  }

  func testSecureStoreHandlerKeychainPutRequiresPromptAndForwardsBiometricPrompt() throws {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("keeva-handler-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
    let storage = InMemoryKeychainStorage()
    var createdContexts: [StubBiometricContext] = []
    let store = SecureStore(
      service: "tech.taicheng.keeva.contracts." + UUID().uuidString,
      storage: storage,
      makeContext: {
        let context = StubBiometricContext(biometryType: .touchID)
        createdContexts.append(context)
        return context
      },
      storageDirectory: dir,
      biometricStorage: InMemoryBiometricStorage()
    )
    let handler = SecureStoreChannelHandler(store: store)

    for badArgs: [String: Any] in [
      [
        "account": "acc-missing-device",
        "bytes": PlatformBytes(Data([1, 2])),
        "policy": "whenUnlockedThisDeviceOnly",
      ],
      [
        "account": "acc-missing-bio",
        "bytes": PlatformBytes(Data([1, 2])),
        "policy": "biometryCurrentSet",
      ],
      [
        "account": "acc-nonstring",
        "bytes": PlatformBytes(Data([1, 2])),
        "policy": "biometryCurrentSet",
        "prompt": 123,
      ],
    ] {
      guard case .failure(let error) = try invoke(handler, method: "keychainPut", arguments: badArgs) else {
        return XCTFail("keychainPut without String prompt must return invalidArgument")
      }
      XCTAssertEqual(error, .invalidArgument)
    }
    XCTAssertEqual(try invoke(handler, method: "keychainList").get() as? [String], [])

    guard case .failure(let emptyPromptError) = try invoke(handler, method: "keychainPut", arguments: [
      "account": "acc-empty-bio",
      "bytes": PlatformBytes(Data([3, 4])),
      "policy": "biometryCurrentSet",
      "prompt": "   ",
    ]) else {
      return XCTFail("biometryCurrentSet with blank prompt must fail")
    }
    XCTAssertEqual(emptyPromptError.code, "unavailable")
    XCTAssertEqual(
      emptyPromptError.details,
      .systemError(PlatformSystemErrorDetail(domain: .osStatus, code: errSecInteractionNotAllowed))
    )
    XCTAssertEqual(try invoke(handler, method: "keychainList").get() as? [String], [])
    XCTAssertTrue(createdContexts.allSatisfy { $0.evaluateCount == 0 })

    _ = try invoke(handler, method: "keychainPut", arguments: [
      "account": "acc-bio",
      "bytes": PlatformBytes(Data([5, 6])),
      "policy": "biometryCurrentSet",
      "prompt": "Enable Touch ID",
    ]).get()
    XCTAssertEqual(createdContexts.last?.evaluateReasons, ["Enable Touch ID"])

    let read = try invoke(handler, method: "keychainGet", arguments: [
      "account": "acc-bio",
      "prompt": "Unlock vault",
    ]).get() as? PlatformBytes
    XCTAssertEqual(read, PlatformBytes(Data([5, 6])))
  }

  func testMenuItemsForwardVisibilityAndReferencesWithoutInferringBusinessState() throws {
    let host = StubWindowHost()
    let handler = WindowChannelHandler(host: host)
    _ = try invoke(handler, method: "setMenuItems", arguments: [
      "items": [
        ["id": "opaque-a", "enabled": true, "visible": true, "reference": "ref-a"],
        ["id": "opaque-b", "enabled": false, "visible": false, "reference": "ref-b"],
        ["id": "opaque-c", "enabled": true, "visible": false, "reference": "ref-c"],
        ["id": "opaque-d", "enabled": false, "visible": true],
      ],
    ]).get()
    XCTAssertEqual(host.updatedMenuReferences, ["opaque-a": "ref-a", "opaque-c": "ref-c"])
    XCTAssertEqual(host.updatedHiddenMenuIds, Set(["opaque-b", "opaque-c"]))

    _ = try invoke(handler, method: "setMenuItems", arguments: ["items": []]).get()
    XCTAssertEqual(host.updatedMenuReferences, [:])
    XCTAssertEqual(host.updatedHiddenMenuIds, Set<String>())
  }

  func testMenuItemsRejectLegacyMapAndNonBooleanVisibilityAtomically() throws {
    let host = StubWindowHost()
    let handler = WindowChannelHandler(host: host)
    for invalid: Any? in [
      nil,
      ["items": ["opaque": true]],
      ["items": [["id": "opaque", "enabled": true, "reference": "ref"]]],
      ["items": [["id": "opaque", "enabled": true, "visible": 1, "reference": "ref"]]],
      ["items": [["id": "opaque", "enabled": true, "visible": "true", "reference": "ref"]]],
      ["items": [
        ["id": "good", "enabled": true, "visible": false, "reference": "ref"],
        ["id": "bad", "enabled": true],
      ]],
    ] {
      guard case .failure(let error) = try invoke(handler, method: "setMenuItems", arguments: invalid) else {
        return XCTFail("Malformed menu projection must fail")
      }
      XCTAssertEqual(error, .invalidArgument)
      XCTAssertNil(host.updatedMenuReferences)
      XCTAssertNil(host.updatedHiddenMenuIds)
    }
    host.updateMenuItemsResult = false
    guard case .failure(let error) = try invoke(handler, method: "setMenuItems", arguments: ["items": []]) else {
      return XCTFail("Missing menu host must fail")
    }
    XCTAssertEqual(error, .invalidArgument)
  }

  func testCloseSecondaryWindowsRequiresMainHostAndReturnsUnsupported() throws {
    let host = StubWindowHost()
    let handler = WindowChannelHandler(host: host)
    _ = try invoke(handler, method: "closeSecondaryWindows").get()
    XCTAssertEqual(host.closeSecondaryWindowsCount, 1)
    host.isMainWindow = false
    guard case .failure(let secondaryError) = try invoke(handler, method: "closeSecondaryWindows") else {
      return XCTFail("Secondary host must not close peer windows")
    }
    XCTAssertEqual(secondaryError, .unsupported)
    XCTAssertEqual(host.closeSecondaryWindowsCount, 1)
    host.isMainWindow = true
    host.closeSecondaryWindowsResult = false
    guard case .failure(let unavailableError) = try invoke(handler, method: "closeSecondaryWindows") else {
      return XCTFail("Unavailable main host must fail")
    }
    XCTAssertEqual(unavailableError, .unsupported)
    XCTAssertEqual(host.closeSecondaryWindowsCount, 2)
  }

  func testWindowHandlerCloseCoordinationForwardsAndRejectsInvalidOrMissingHandlerWithoutFallback() throws {
    let windowHost = StubWindowHost()
    let handler = WindowChannelHandler(host: windowHost)

    windowHost.promptWindowCloseOutcome = .success(false)
    let promptFalse = try invoke(handler, method: "promptWindowClose", arguments: [
      "requestId": "req-1",
      "windowId": "settings",
      "scope": "secondaryWindow",
    ]).get() as? Bool
    XCTAssertEqual(promptFalse, false)
    XCTAssertEqual(windowHost.promptWindowCloseRequests.last?.requestId, "req-1")
    XCTAssertEqual(windowHost.promptWindowCloseRequests.last?.windowId, "settings")
    XCTAssertEqual(windowHost.promptWindowCloseRequests.last?.scope, "secondaryWindow")

    windowHost.promptWindowCloseOutcome = .failure(.unsupported)
    guard case .failure(let missingHandlerError) = try invoke(handler, method: "promptWindowClose", arguments: [
      "requestId": "req-2",
      "windowId": "main",
      "scope": "process",
    ]) else {
      return XCTFail("Missing Dart close handler must fail explicitly without fallback")
    }
    XCTAssertEqual(missingHandlerError, .unsupported)

    for badPrompt: Any? in [
      nil,
      ["requestId": "", "windowId": "main", "scope": "window"],
      ["requestId": "req", "windowId": "", "scope": "window"],
      ["requestId": "req", "windowId": "main", "scope": "bogus"],
    ] {
      guard case .failure(let error) = try invoke(handler, method: "promptWindowClose", arguments: badPrompt) else {
        return XCTFail("Expected invalidArgument for promptWindowClose \(String(describing: badPrompt))")
      }
      XCTAssertEqual(error, .invalidArgument)
    }

    _ = try invoke(handler, method: "hideSecondaryWindow", arguments: ["windowId": "settings"]).get()
    XCTAssertEqual(windowHost.hiddenSecondaryIds, ["settings"])
    windowHost.hideSecondaryError = .notFound
    guard case .failure(let missingWindow) = try invoke(handler, method: "hideSecondaryWindow", arguments: ["windowId": "absent"]) else {
      return XCTFail("Expected notFound for missing secondary window")
    }
    XCTAssertEqual(missingWindow, .notFound)

    for badHide: Any? in [nil, ["windowId": ""], ["windowId": "main"]] {
      guard case .failure(let error) = try invoke(handler, method: "hideSecondaryWindow", arguments: badHide) else {
        return XCTFail("Expected invalidArgument for hideSecondaryWindow \(String(describing: badHide))")
      }
      XCTAssertEqual(error, .invalidArgument)
    }

    _ = try invoke(handler, method: "restoreSecondaryWindows", arguments: ["windowIds": ["generator", "settings"]]).get()
    XCTAssertEqual(windowHost.restoredSecondaryBatches, [["generator", "settings"]])
    for badRestore: Any? in [nil, ["windowIds": ["main"]], ["windowIds": [123]]] {
      guard case .failure(let error) = try invoke(handler, method: "restoreSecondaryWindows", arguments: badRestore) else {
        return XCTFail("Expected invalidArgument for restoreSecondaryWindows")
      }
      XCTAssertEqual(error, .invalidArgument)
    }

    _ = try invoke(handler, method: "completeTermination", arguments: ["closeWindowIds": ["settings"]]).get()
    XCTAssertEqual(windowHost.completedTerminationIds, [["settings"]])

    windowHost.isMainWindow = false
    for mainOnlyMethod in ["promptWindowClose", "hideSecondaryWindow", "restoreSecondaryWindows", "completeTermination"] {
      let args: [String: Any] = switch mainOnlyMethod {
      case "promptWindowClose": ["requestId": "r", "windowId": "main", "scope": "window"]
      case "hideSecondaryWindow": ["windowId": "settings"]
      case "restoreSecondaryWindows": ["windowIds": ["settings"]]
      default: ["closeWindowIds": ["settings"]]
      }
      guard case .failure(let error) = try invoke(handler, method: mainOnlyMethod, arguments: args) else {
        return XCTFail("Secondary window must not drive \(mainOnlyMethod)")
      }
      XCTAssertEqual(error, .invalidArgument)
    }
  }
}
