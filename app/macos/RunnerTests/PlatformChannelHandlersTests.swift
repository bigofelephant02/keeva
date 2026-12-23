import Foundation
import XCTest

private final class StubWindowHost: WindowChannelHost {
  var secureInputStatus: OSStatus? = noErr
  var secureInputTransitions: [Bool] = []
  var updatedMenuReferences: [String: String]?
  var updatedHiddenMenuIds: Set<String>?
  var updateMenuItemsResult = true
  var activateResult = true
  var closeSecondaryResult = true
  var dragCount = 0
  var doubleClickCount = 0
  var windowControlActions: [String] = []
  var appliedPresentations: [WindowPresentation] = []
  var openSecondaryRequests: [(main: String, id: String, title: String, argument: String?, presentation: WindowPresentation)] = []
  var metrics = WindowChromeMetrics(
    topInset: 38,
    extendsIntoTitlebar: true,
    controlRects: [NSRect(x: 12, y: 12, width: 14, height: 14)]
  )

  func setSecureInputActive(_ active: Bool) -> OSStatus? {
    secureInputTransitions.append(active)
    return secureInputStatus
  }

  func updateMenuItems(references: [String: String], hiddenIds: Set<String>) -> Bool {
    updatedMenuReferences = references
    updatedHiddenMenuIds = hiddenIds
    return updateMenuItemsResult
  }

  func activateMainWindow() -> Bool { activateResult }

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
  func currentWindowChromeMetrics() -> WindowChromeMetrics? { metrics }
  func startWindowDrag() { dragCount += 1 }
  func performTitlebarDoubleClick() { doubleClickCount += 1 }

  func performWindowControl(_ action: String) -> Bool {
    windowControlActions.append(action)
    return ["minimize", "maximize", "close"].contains(action)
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

  func testWindowHandlerAcceptsExactlyTenThinUiMethodsAndRejectsLegacyMethods() throws {
    let host = StubWindowHost()
    let handler = WindowChannelHandler(host: host)

    let uiMethods = [
      "openWindow",
      "closeWindow",
      "activateWindow",
      "windowInsets",
      "startWindowDrag",
      "performTitlebarDoubleClick",
      "performWindowControl",
      "setSecureInputActive",
      "setMenuItems",
      "setWindowPresentation",
    ]
    for method in uiMethods {
      let claimed = handler.handle(method: method, arguments: nil) { _ in }
      XCTAssertTrue(claimed, "Expected \(method) to be handled on keeva/ui")
    }

    let removedMethods = [
      "setStatusItem",
      "hideWindow",
      "requestApplicationTermination",
      "stateChanged",
      "closeSecondaryWindows",
      "promptWindowClose",
      "hideSecondaryWindow",
      "restoreSecondaryWindows",
      "completeTermination",
      "pickOpenFile",
      "pickSaveFile",
      "applicationSupportDirectory",
      "createReference",
      "releaseReference",
      "discardHandle",
      "readFile",
      "atomicReplace",
      "writeNewFile",
      "discardSaveGrant",
      "revealInFileManager",
      "keychainPut",
      "keychainGet",
      "keychainDelete",
      "keychainList",
      "biometricCapability",
      "clipboardWrite",
      "clipboardClearIfToken",
      "clipboardReadImage",
      "captureScreenImage",
      "pickPhotoImage",
      "captureCameraImage",
      "openURL",
      "openWebAuth",
      "localIpcListen",
      "localIpcStop",
      "localIpcSend",
      "localIpcClose",
    ]
    for method in removedMethods {
      let claimed = handler.handle(method: method, arguments: nil) { _ in
        XCTFail("Removed method \(method) must not invoke reply")
      }
      XCTAssertFalse(claimed, "Removed method \(method) must not be handled on keeva/ui")
    }
  }

  func testWindowHandlerForwardsPresentationOpenWindowControlsAndEvents() throws {
    let windowHost = StubWindowHost()
    let windowHandler = WindowChannelHandler(host: windowHost)
    var windowEvents: [[String: Any]] = []
    windowHandler.emitEvent = { event in
      windowEvents.append(event)
      return true
    }

    _ = try invoke(windowHandler, method: "setSecureInputActive", arguments: ["active": true]).get()
    XCTAssertEqual(windowHost.secureInputTransitions, [true])

    _ = try invoke(windowHandler, method: "activateWindow").get()
    _ = try invoke(windowHandler, method: "startWindowDrag").get()
    _ = try invoke(windowHandler, method: "performTitlebarDoubleClick").get()
    _ = try invoke(windowHandler, method: "performWindowControl", arguments: ["action": "minimize"]).get()
    XCTAssertEqual(windowHost.dragCount, 1)
    XCTAssertEqual(windowHost.doubleClickCount, 1)
    XCTAssertEqual(windowHost.windowControlActions, ["minimize"])

    _ = try invoke(windowHandler, method: "openWindow", arguments: [
      "main": "settingsMain",
      "id": "settings",
      "title": "Settings",
      "argument": "appearance",
      "initialWidth": 720,
      "initialHeight": 540,
      "minWidth": 500,
      "minHeight": 400,
      "backgroundArgb": 0xFFFFFFFF,
    ]).get()
    XCTAssertEqual(windowHost.openSecondaryRequests.last?.argument, "appearance")
    XCTAssertEqual(windowHost.openSecondaryRequests.last?.presentation.initialSize, NSSize(width: 720, height: 540))
    XCTAssertEqual(windowHost.openSecondaryRequests.last?.presentation.minimumSize, NSSize(width: 500, height: 400))
    XCTAssertEqual(windowHost.openSecondaryRequests.last?.presentation.backgroundArgb, 0xFFFFFFFF)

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

  func testKeevaHostCodecEncodesCAbiPayloadsAndMapsErrors() throws {
    let fileURL = URL(fileURLWithPath: "/tmp/synthetic/vault.kdbx")
    let ref = FileReference(data: Data([1, 2, 3]), url: fileURL, writable: true)
    let selectionData = try XCTUnwrap(KeevaHostCodec.encodeFileSelection(ref))
    let selection = try XCTUnwrap(try JSONSerialization.jsonObject(with: selectionData) as? [String: Any])
    XCTAssertEqual(selection["reference"] as? String, Data([1, 2, 3]).base64EncodedString())
    XCTAssertEqual(selection["display_name"] as? String, "vault.kdbx")
    XCTAssertEqual(selection["directory"] as? String, "/tmp/synthetic")
    XCTAssertEqual(selection["writable"] as? Bool, true)

    let id = OpenFileIdentity(scope: "vol-1", value: "ino-2")
    let grant = ScopedSaveGrant(token: "tok-1", destinationIdentity: id)
    let grantData = try XCTUnwrap(KeevaHostCodec.encodeSaveGrant(grant, url: fileURL))
    let grantJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: grantData) as? [String: Any])
    XCTAssertEqual(grantJSON["token"] as? String, "tok-1")
    XCTAssertEqual(grantJSON["display_name"] as? String, "vault.kdbx")
    XCTAssertEqual(grantJSON["destination_identity"] as? [String: String], ["scope": "vol-1", "value": "ino-2"])

    let created = ScopedCreatedFile(reference: ref, identity: id)
    let createdData = try XCTUnwrap(KeevaHostCodec.encodeCreatedFile(created))
    let createdJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: createdData) as? [String: Any])
    XCTAssertEqual(createdJSON["identity"] as? [String: String], ["scope": "vol-1", "value": "ino-2"])

    let read = ScopedFileRead(bytes: Data([0xAA, 0xBB, 0xCC]), identity: id, writable: false)
    let readPayload = try XCTUnwrap(KeevaHostCodec.encodeReadFilePayload(read))
    XCTAssertGreaterThan(readPayload.count, 4)
    let metaLen = readPayload.prefix(4).enumerated().reduce(UInt32(0)) { acc, pair in
      acc | (UInt32(pair.element) << (8 * pair.offset))
    }
    let metaSlice = readPayload.subdata(in: 4..<(4 + Int(metaLen)))
    let rawSlice = readPayload.subdata(in: (4 + Int(metaLen))..<readPayload.count)
    let metaJSON = try XCTUnwrap(try JSONSerialization.jsonObject(with: metaSlice) as? [String: Any])
    XCTAssertEqual(metaJSON["writable"] as? Bool, false)
    XCTAssertEqual(metaJSON["identity"] as? [String: String], ["scope": "vol-1", "value": "ino-2"])
    XCTAssertEqual(rawSlice, Data([0xAA, 0xBB, 0xCC]))

    XCTAssertEqual(KeevaHostCodec.mapKeychainPolicyName(0), "biometryCurrentSet")
    XCTAssertEqual(KeevaHostCodec.mapKeychainPolicyName(1), "whenUnlockedThisDeviceOnly")
    XCTAssertNil(KeevaHostCodec.mapKeychainPolicyName(2))
    XCTAssertEqual(KeevaHostCodec.mapFileError(.outcomeUncertain), .outcomeUncertain)
    XCTAssertEqual(KeevaHostCodec.mapKeychainError(.cancelled), .cancelled)
    XCTAssertEqual(KeevaHostCodec.mapImageError(.empty), .empty)
    XCTAssertEqual(KeevaHostCodec.mapWebAuthError(.unsupported), .unsupported)
    XCTAssertEqual(KeevaHostCloseScope(rawValue: 0)?.wireName, "window")
    XCTAssertEqual(KeevaHostCloseScope(rawValue: 1)?.wireName, "process")
    XCTAssertEqual(KeevaHostCloseScope(rawValue: 2)?.wireName, "secondaryWindow")

    XCTAssertNil(KeevaHostCodec.validateExternalURL("javascript:alert(1)"))
    XCTAssertNil(KeevaHostCodec.validateExternalURL("file:///synthetic"))
    XCTAssertNil(KeevaHostCodec.validateExternalURL("https://example.invalid\n"))
    XCTAssertEqual(
      KeevaHostCodec.validateExternalURL("https://example.invalid/path")?.absoluteString,
      "https://example.invalid/path"
    )
  }
}
