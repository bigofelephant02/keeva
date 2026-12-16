import AppKit
import Carbon
import XCTest

private final class SpySecureInputMethodGuard: SecureInputMethodGuarding {
  enum Event: Equatable {
    case activate(ObjectIdentifier)
    case sync(ObjectIdentifier)
    case deactivate(restoreInputSource: Bool)
  }

  var events: [Event] = []
  var onEvent: ((Event) -> Void)?

  func activate(for window: NSWindow) {
    let event = Event.activate(ObjectIdentifier(window))
    events.append(event)
    onEvent?(event)
  }

  func syncFirstResponder(for window: NSWindow) {
    let event = Event.sync(ObjectIdentifier(window))
    events.append(event)
    onEvent?(event)
  }

  func deactivate(restoreInputSource: Bool) {
    let event = Event.deactivate(restoreInputSource: restoreInputSource)
    events.append(event)
    onEvent?(event)
  }
}

private final class FakeInputSourceController: InputSourceControlling {
  final class Token {
    let id: String
    let isASCIIKeyboardLayout: Bool

    init(id: String, isASCIIKeyboardLayout: Bool) {
      self.id = id
      self.isASCIIKeyboardLayout = isASCIIKeyboardLayout
    }
  }

  var active: Token?
  var asciiLayout = Token(id: "com.apple.keylayout.ABC", isASCIIKeyboardLayout: true)
  var asciiSelectionFails = false
  var selectedASCIICount = 0
  var restoredIDs: [String] = []

  init(active: Token?) {
    self.active = active
  }

  func currentSource() -> KeyboardInputSourceSnapshot? {
    guard let active else { return nil }
    return KeyboardInputSourceSnapshot(
      id: active.id,
      isASCIIKeyboardLayout: active.isASCIIKeyboardLayout,
      token: active
    )
  }

  func selectASCIICapableKeyboardLayout() -> String? {
    selectedASCIICount += 1
    guard !asciiSelectionFails else { return nil }
    active = asciiLayout
    return asciiLayout.id
  }

  func selectSource(_ token: AnyObject) {
    guard let target = token as? Token else { return }
    active = target
    restoredIDs.append(target.id)
  }
}

final class SecureKeyboardGuardTests: XCTestCase {
  @MainActor
  func testOnlyTheEligibleWindowCanRequestInputAndTeardownDiscardsLateRequests() {
    let center = NotificationCenter()
    let main = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
    let child = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
    var eligible: NSWindow? = main
    var transitions: [Bool] = []
    let ime = SpySecureInputMethodGuard()
    let input = SecureKeyboardGuard(center: center, eligibleWindow: { eligible }, enable: {
      transitions.append(true)
      return noErr
    }, disable: {
      transitions.append(false)
      return noErr
    }, inputMethodGuard: ime)
    input.attach(main)
    input.attach(child)
    XCTAssertEqual(input.setActive(true, for: child), noErr)
    XCTAssertTrue(transitions.isEmpty)
    XCTAssertEqual(input.setActive(true, for: main), noErr)
    XCTAssertEqual(input.setActive(true, for: main), noErr)
    XCTAssertEqual(transitions, [true])

    center.post(name: NSWindow.willBeginSheetNotification, object: main)
    XCTAssertEqual(transitions, [true, false])
    XCTAssertEqual(ime.events.last, .deactivate(restoreInputSource: true))
    center.post(name: NSWindow.didEndSheetNotification, object: main)
    XCTAssertEqual(transitions, [true, false, true])
    eligible = nil
    center.post(name: NSApplication.didResignActiveNotification, object: NSApp)
    XCTAssertEqual(ime.events.last, .deactivate(restoreInputSource: false))
    eligible = child
    center.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
    XCTAssertEqual(transitions, [true, false, true, false, true])

    eligible = nil
    center.post(name: NSWindow.didMiniaturizeNotification, object: child)
    XCTAssertEqual(ime.events.last, .deactivate(restoreInputSource: true))
    eligible = child
    center.post(name: NSWindow.didDeminiaturizeNotification, object: child)
    center.post(name: NSWindow.willCloseNotification, object: child)
    XCTAssertEqual(ime.events.last, .deactivate(restoreInputSource: true))
    XCTAssertEqual(input.setActive(true, for: child), noErr)
    XCTAssertEqual(transitions.suffix(3), [false, true, false])
    eligible = main
    center.post(name: NSWindow.didBecomeKeyNotification, object: main)
    center.post(name: NSApplication.willTerminateNotification, object: NSApp)
    XCTAssertEqual(ime.events.last, .deactivate(restoreInputSource: false))
    XCTAssertEqual(input.setActive(true, for: main), noErr)
    XCTAssertEqual(transitions, [true, false, true, false, true, false, true, false, true, false])
  }

  @MainActor
  func testFailedCarbonCallsPreserveOwnershipForTheNextTransition() {
    let window = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
    var enables = 0
    var disables = 0
    var timeline: [String] = []
    let ime = SpySecureInputMethodGuard()
    ime.onEvent = { event in
      switch event {
      case .activate:
        timeline.append("ime.activate")
      case .sync:
        timeline.append("ime.sync")
      case .deactivate(let restore):
        timeline.append("ime.deactivate(\(restore))")
      }
    }
    let input = SecureKeyboardGuard(center: NotificationCenter(), eligibleWindow: { window }, enable: {
      enables += 1
      timeline.append("carbon.enable(\(enables))")
      return enables == 1 ? OSStatus(paramErr) : noErr
    }, disable: {
      disables += 1
      timeline.append("carbon.disable(\(disables))")
      return disables == 1 ? OSStatus(paramErr) : noErr
    }, inputMethodGuard: ime)
    input.attach(window)
    XCTAssertEqual(input.setActive(true, for: window), OSStatus(paramErr))
    XCTAssertEqual(input.setActive(false, for: window), noErr)
    XCTAssertEqual(disables, 0)
    XCTAssertEqual(input.setActive(true, for: window), noErr)
    XCTAssertEqual(input.setActive(false, for: window), OSStatus(paramErr))
    XCTAssertEqual(input.setActive(true, for: window), noErr)
    XCTAssertEqual(enables, 2)
    XCTAssertEqual(input.detach(window), noErr)
    XCTAssertEqual(disables, 2)
    XCTAssertEqual(timeline, [
      "ime.activate",
      "carbon.enable(1)",
      "ime.deactivate(true)",
      "ime.activate",
      "carbon.enable(2)",
      "carbon.disable(1)",
      "ime.sync",
      "carbon.disable(2)",
      "ime.deactivate(true)",
    ])
  }

  @MainActor
  func testCarbonSecureInputPairsWithAnIndependentAcquisition() {
    let window = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
    let ime = SpySecureInputMethodGuard()
    let input = SecureKeyboardGuard(
      center: NotificationCenter(),
      eligibleWindow: { window },
      inputMethodGuard: ime
    )
    input.attach(window)
    defer { XCTAssertEqual(input.detach(window), noErr) }
    XCTAssertEqual(input.setActive(true, for: window), noErr)
    XCTAssertTrue(IsSecureEventInputEnabled())
    let independent = EnableSecureEventInput()
    XCTAssertEqual(independent, noErr)
    guard independent == noErr else { return }
    defer { XCTAssertEqual(DisableSecureEventInput(), noErr) }
    XCTAssertEqual(input.setActive(false, for: window), noErr)
    XCTAssertEqual(input.setActive(false, for: window), noErr)
    XCTAssertTrue(IsSecureEventInputEnabled())
  }

  @MainActor
  func testFirstResponderChangesSyncOnlyWhenActiveAndAppHideDoesNotRestoreInputSource() {
    let center = NotificationCenter()
    let main = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
    let child = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
    let unattached = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
    var eligible: NSWindow? = main
    var enables = 0
    var disables = 0
    let ime = SpySecureInputMethodGuard()
    let input = SecureKeyboardGuard(center: center, eligibleWindow: { eligible }, enable: {
      enables += 1
      return noErr
    }, disable: {
      disables += 1
      return noErr
    }, inputMethodGuard: ime)

    input.firstResponderDidChange(in: unattached)
    XCTAssertTrue(ime.events.isEmpty)

    input.attach(main)
    input.attach(child)
    input.firstResponderDidChange(in: main)
    XCTAssertTrue(ime.events.isEmpty)
    XCTAssertEqual(enables, 0)

    XCTAssertEqual(input.setActive(true, for: main), noErr)
    XCTAssertEqual(enables, 1)
    input.firstResponderDidChange(in: main)
    XCTAssertEqual(enables, 1)
    XCTAssertEqual(ime.events, [
      .activate(ObjectIdentifier(main)),
      .sync(ObjectIdentifier(main)),
    ])

    XCTAssertEqual(input.setActive(true, for: child), noErr)
    eligible = child
    input.firstResponderDidChange(in: child)
    XCTAssertEqual(enables, 1)
    XCTAssertEqual(ime.events.last, .sync(ObjectIdentifier(child)))

    center.post(name: NSApplication.didHideNotification, object: NSApp)
    XCTAssertEqual(disables, 1)
    XCTAssertEqual(ime.events.last, .deactivate(restoreInputSource: false))
  }

  @MainActor
  func testSystemInputMethodGuardRestrictsContextSwitchesFromIMEAndRestores() {
    let window = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
    let firstView = NSTextView(frame: .zero)
    let secondView = NSTextView(frame: .zero)
    let firstContext = NSTextInputContext(client: firstView)
    let secondContext = NSTextInputContext(client: secondView)
    var activeContext: NSTextInputContext? = firstContext

    let chineseIME = FakeInputSourceController.Token(
      id: "com.thirdparty.inputmethod.Chinese",
      isASCIIKeyboardLayout: false
    )
    let sources = FakeInputSourceController(active: chineseIME)
    let guarder = SystemSecureInputMethodGuard(
      inputContextForWindow: { _ in activeContext },
      inputSources: sources
    )

    guarder.activate(for: window)
    XCTAssertEqual(firstContext.allowedInputSourceLocales, [NSAllRomanInputSourcesLocaleIdentifier])
    XCTAssertEqual(sources.selectedASCIICount, 1)
    XCTAssertEqual(sources.active?.id, "com.apple.keylayout.ABC")

    activeContext = secondContext
    guarder.syncFirstResponder(for: window)
    XCTAssertNil(firstContext.allowedInputSourceLocales)
    XCTAssertEqual(secondContext.allowedInputSourceLocales, [NSAllRomanInputSourcesLocaleIdentifier])
    XCTAssertEqual(sources.selectedASCIICount, 1)

    activeContext = nil
    guarder.syncFirstResponder(for: window)
    XCTAssertNil(secondContext.allowedInputSourceLocales)

    activeContext = firstContext
    guarder.syncFirstResponder(for: window)
    XCTAssertEqual(firstContext.allowedInputSourceLocales, [NSAllRomanInputSourcesLocaleIdentifier])

    guarder.deactivate(restoreInputSource: true)
    XCTAssertNil(firstContext.allowedInputSourceLocales)
    XCTAssertEqual(sources.active?.id, chineseIME.id)
    XCTAssertEqual(sources.restoredIDs, [chineseIME.id])
  }

  @MainActor
  func testSystemInputMethodGuardRespectsNoRestoreManualSwitchAndAlreadyASCII() {
    let window = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
    let view = NSTextView(frame: .zero)
    let context = NSTextInputContext(client: view)

    let chineseIME = FakeInputSourceController.Token(
      id: "com.thirdparty.inputmethod.Chinese",
      isASCIIKeyboardLayout: false
    )
    let manualLayout = FakeInputSourceController.Token(
      id: "com.apple.keylayout.Dvorak",
      isASCIIKeyboardLayout: true
    )

    // 1. restoreInputSource: false clears restriction without restoring previous IME.
    let sourcesNoRestore = FakeInputSourceController(active: chineseIME)
    let guardNoRestore = SystemSecureInputMethodGuard(
      inputContextForWindow: { _ in context },
      inputSources: sourcesNoRestore
    )
    guardNoRestore.activate(for: window)
    XCTAssertEqual(sourcesNoRestore.active?.id, "com.apple.keylayout.ABC")
    guardNoRestore.deactivate(restoreInputSource: false)
    XCTAssertNil(context.allowedInputSourceLocales)
    XCTAssertEqual(sourcesNoRestore.active?.id, "com.apple.keylayout.ABC")
    XCTAssertTrue(sourcesNoRestore.restoredIDs.isEmpty)

    // 2. Manual switch during secure input is not overwritten on restore.
    let sourcesManual = FakeInputSourceController(active: chineseIME)
    let guardManual = SystemSecureInputMethodGuard(
      inputContextForWindow: { _ in context },
      inputSources: sourcesManual
    )
    guardManual.activate(for: window)
    sourcesManual.active = manualLayout
    guardManual.deactivate(restoreInputSource: true)
    XCTAssertNil(context.allowedInputSourceLocales)
    XCTAssertEqual(sourcesManual.active?.id, manualLayout.id)
    XCTAssertTrue(sourcesManual.restoredIDs.isEmpty)

    // 3. Starting on an ASCII keyboard layout does not switch or restore.
    let sourcesASCII = FakeInputSourceController(active: manualLayout)
    let guardASCII = SystemSecureInputMethodGuard(
      inputContextForWindow: { _ in context },
      inputSources: sourcesASCII
    )
    guardASCII.activate(for: window)
    XCTAssertEqual(context.allowedInputSourceLocales, [NSAllRomanInputSourcesLocaleIdentifier])
    XCTAssertEqual(sourcesASCII.selectedASCIICount, 0)
    guardASCII.deactivate(restoreInputSource: true)
    XCTAssertNil(context.allowedInputSourceLocales)
    XCTAssertEqual(sourcesASCII.active?.id, manualLayout.id)
    XCTAssertTrue(sourcesASCII.restoredIDs.isEmpty)
  }
}
