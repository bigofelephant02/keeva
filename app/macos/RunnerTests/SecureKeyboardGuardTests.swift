import AppKit
import Carbon
import XCTest

final class SecureKeyboardGuardTests: XCTestCase {
  @MainActor
  func testOnlyTheEligibleWindowCanRequestInputAndTeardownDiscardsLateRequests() {
    let center = NotificationCenter()
    let main = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
    let child = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
    var eligible: NSWindow? = main
    var transitions: [Bool] = []
    let input = SecureKeyboardGuard(center: center, eligibleWindow: { eligible }, enable: {
      transitions.append(true)
      return noErr
    }, disable: {
      transitions.append(false)
      return noErr
    })
    input.attach(main)
    input.attach(child)
    XCTAssertEqual(input.setActive(true, for: child), noErr)
    XCTAssertTrue(transitions.isEmpty)
    XCTAssertEqual(input.setActive(true, for: main), noErr)
    XCTAssertEqual(input.setActive(true, for: main), noErr)
    XCTAssertEqual(transitions, [true])

    center.post(name: NSWindow.willBeginSheetNotification, object: main)
    XCTAssertEqual(transitions, [true, false])
    center.post(name: NSWindow.didEndSheetNotification, object: main)
    XCTAssertEqual(transitions, [true, false, true])
    eligible = nil
    center.post(name: NSApplication.didResignActiveNotification, object: NSApp)
    eligible = child
    center.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
    XCTAssertEqual(transitions, [true, false, true, false, true])

    eligible = nil
    center.post(name: NSWindow.didMiniaturizeNotification, object: child)
    eligible = child
    center.post(name: NSWindow.didDeminiaturizeNotification, object: child)
    center.post(name: NSWindow.willCloseNotification, object: child)
    XCTAssertEqual(input.setActive(true, for: child), noErr)
    XCTAssertEqual(transitions.suffix(3), [false, true, false])
    eligible = main
    center.post(name: NSWindow.didBecomeKeyNotification, object: main)
    center.post(name: NSApplication.willTerminateNotification, object: NSApp)
    XCTAssertEqual(input.setActive(true, for: main), noErr)
    XCTAssertEqual(transitions, [true, false, true, false, true, false, true, false, true, false])
  }

  @MainActor
  func testFailedCarbonCallsPreserveOwnershipForTheNextTransition() {
    let window = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
    var enables = 0
    var disables = 0
    let input = SecureKeyboardGuard(center: NotificationCenter(), eligibleWindow: { window }, enable: {
      enables += 1
      return enables == 1 ? OSStatus(paramErr) : noErr
    }, disable: {
      disables += 1
      return disables == 1 ? OSStatus(paramErr) : noErr
    })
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
  }

  @MainActor
  func testCarbonSecureInputPairsWithAnIndependentAcquisition() {
    let window = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
    let input = SecureKeyboardGuard(center: NotificationCenter(), eligibleWindow: { window })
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
}
