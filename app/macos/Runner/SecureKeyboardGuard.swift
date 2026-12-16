import AppKit
import Carbon

struct KeyboardInputSourceSnapshot {
  let id: String
  let isASCIIKeyboardLayout: Bool
  let token: AnyObject
}

protocol InputSourceControlling: AnyObject {
  func currentSource() -> KeyboardInputSourceSnapshot?
  func selectASCIICapableKeyboardLayout() -> String?
  func selectSource(_ token: AnyObject)
}

final class SystemInputSourceController: InputSourceControlling {
  private final class RetainedInputSource {
    let source: TISInputSource
    init(_ source: TISInputSource) {
      self.source = source
    }
  }

  func currentSource() -> KeyboardInputSourceSnapshot? {
    guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
          let id = Self.stringProperty(kTISPropertyInputSourceID, of: source) else {
      return nil
    }
    return KeyboardInputSourceSnapshot(
      id: id,
      isASCIIKeyboardLayout: Self.isASCIIKeyboardLayout(source),
      token: RetainedInputSource(source)
    )
  }

  func selectASCIICapableKeyboardLayout() -> String? {
    guard let layout = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
          let id = Self.stringProperty(kTISPropertyInputSourceID, of: layout),
          TISSelectInputSource(layout) == noErr else {
      return nil
    }
    return id
  }

  func selectSource(_ token: AnyObject) {
    guard let retained = token as? RetainedInputSource else { return }
    _ = TISSelectInputSource(retained.source)
  }

  private static func isASCIIKeyboardLayout(_ source: TISInputSource) -> Bool {
    stringProperty(kTISPropertyInputSourceType, of: source) == (kTISTypeKeyboardLayout as String)
      && boolProperty(kTISPropertyInputSourceIsASCIICapable, of: source)
  }

  private static func stringProperty(_ key: CFString, of source: TISInputSource) -> String? {
    guard let raw = TISGetInputSourceProperty(source, key) else { return nil }
    return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
  }

  private static func boolProperty(_ key: CFString, of source: TISInputSource) -> Bool {
    guard let raw = TISGetInputSourceProperty(source, key) else { return false }
    return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(raw).takeUnretainedValue())
  }
}

protocol SecureInputMethodGuarding: AnyObject {
  func activate(for window: NSWindow)
  func syncFirstResponder(for window: NSWindow)
  func deactivate(restoreInputSource: Bool)
}

final class SystemSecureInputMethodGuard: SecureInputMethodGuarding {
  private let inputContextForWindow: (NSWindow) -> NSTextInputContext?
  private let inputSources: InputSourceControlling
  private weak var restrictedContext: NSTextInputContext?
  private var previousInputSource: AnyObject?
  private var forcedInputSourceID: String?

  init(
    inputContextForWindow: @escaping (NSWindow) -> NSTextInputContext? = {
      ($0.firstResponder as? NSView)?.inputContext
    },
    inputSources: InputSourceControlling = SystemInputSourceController()
  ) {
    self.inputContextForWindow = inputContextForWindow
    self.inputSources = inputSources
  }

  func activate(for window: NSWindow) {
    restrictInputContext(for: window)
    switchToASCIILayoutIfNeeded()
  }

  func syncFirstResponder(for window: NSWindow) {
    restrictInputContext(for: window)
    switchToASCIILayoutIfNeeded()
  }

  func deactivate(restoreInputSource: Bool) {
    restrictedContext?.allowedInputSourceLocales = nil
    restrictedContext = nil
    let previous = previousInputSource
    let forcedID = forcedInputSourceID
    previousInputSource = nil
    forcedInputSourceID = nil
    guard restoreInputSource,
          let previous,
          let forcedID,
          inputSources.currentSource()?.id == forcedID else { return }
    inputSources.selectSource(previous)
  }

  private func restrictInputContext(for window: NSWindow) {
    let next = inputContextForWindow(window)
    guard restrictedContext !== next else { return }
    restrictedContext?.allowedInputSourceLocales = nil
    restrictedContext = next
    if let next {
      next.discardMarkedText()
      next.allowedInputSourceLocales = [NSAllRomanInputSourcesLocaleIdentifier]
    }
  }

  private func switchToASCIILayoutIfNeeded() {
    guard let current = inputSources.currentSource(), !current.isASCIIKeyboardLayout else { return }
    guard let forcedID = inputSources.selectASCIICapableKeyboardLayout() else { return }
    if previousInputSource == nil {
      previousInputSource = current.token
    }
    forcedInputSourceID = forcedID
  }
}

/// All Flutter engines share one Carbon acquisition on the AppKit main thread.
final class SecureKeyboardGuard: NSObject {
  static let shared = SecureKeyboardGuard()

  private let requests = NSMapTable<NSWindow, NSNumber>.weakToStrongObjects()
  private let eligibleWindow: () -> NSWindow?
  private let enable: () -> OSStatus
  private let disable: () -> OSStatus
  private let inputMethodGuard: SecureInputMethodGuarding
  private var ownsSecureInput = false

  init(center: NotificationCenter = .default, eligibleWindow: @escaping () -> NSWindow? = {
    guard NSApp.isActive, !NSApp.isHidden, NSApp.modalWindow == nil,
          let window = NSApp.keyWindow, window.isKeyWindow, window.isVisible,
          !window.isMiniaturized, window.attachedSheet == nil else { return nil }
    return window
  }, enable: @escaping () -> OSStatus = EnableSecureEventInput,
     disable: @escaping () -> OSStatus = DisableSecureEventInput,
     inputMethodGuard: SecureInputMethodGuarding = SystemSecureInputMethodGuard()) {
    self.eligibleWindow = eligibleWindow
    self.enable = enable
    self.disable = disable
    self.inputMethodGuard = inputMethodGuard
    super.init()
    let changes = [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification,
                   NSApplication.didHideNotification, NSApplication.didUnhideNotification,
                   NSApplication.willTerminateNotification, NSWindow.didBecomeKeyNotification,
                   NSWindow.didResignKeyNotification, NSWindow.didMiniaturizeNotification,
                   NSWindow.didDeminiaturizeNotification, NSWindow.didChangeOcclusionStateNotification,
                   NSWindow.willBeginSheetNotification, NSWindow.didEndSheetNotification,
                   NSWindow.willCloseNotification]
    for name in changes {
      center.addObserver(self, selector: #selector(changed(_:)), name: name, object: nil)
    }
  }

  func attach(_ window: NSWindow) {
    requests.setObject(false, forKey: window)
  }

  @discardableResult
  func detach(_ window: NSWindow) -> OSStatus {
    requests.removeObject(forKey: window)
    return refresh()
  }

  func setActive(_ active: Bool, for window: NSWindow) -> OSStatus {
    guard requests.object(forKey: window) != nil else { return noErr }
    requests.setObject(NSNumber(value: active), forKey: window)
    return refresh()
  }

  func firstResponderDidChange(in window: NSWindow) {
    guard requests.object(forKey: window) != nil else { return }
    _ = refresh()
  }

  @objc private func changed(_ notification: Notification) {
    let window = notification.object as? NSWindow
    switch notification.name {
    case NSApplication.willTerminateNotification:
      requests.removeAllObjects()
      _ = update(false, for: nil, restoreInputSource: false)
    case NSApplication.didResignActiveNotification, NSApplication.didHideNotification:
      _ = update(false, for: nil, restoreInputSource: false)
    case NSWindow.willCloseNotification:
      if let window { detach(window) }
    case NSWindow.willBeginSheetNotification, NSWindow.didResignKeyNotification:
      _ = refresh(excluding: window)
    case NSWindow.didEndSheetNotification:
      // AppKit can finish detaching the sheet after delivering the notification.
      _ = refresh()
      DispatchQueue.main.async { [weak self] in _ = self?.refresh() }
    default:
      _ = refresh()
    }
  }

  private func refresh(excluding: NSWindow? = nil) -> OSStatus {
    guard let window = eligibleWindow(), window !== excluding else {
      return update(false, for: nil, restoreInputSource: true)
    }
    guard requests.object(forKey: window)?.boolValue == true else {
      return update(false, for: nil, restoreInputSource: true)
    }
    if ownsSecureInput {
      inputMethodGuard.syncFirstResponder(for: window)
      return noErr
    }
    return update(true, for: window, restoreInputSource: false)
  }

  private func update(_ active: Bool, for window: NSWindow?, restoreInputSource: Bool) -> OSStatus {
    guard active != ownsSecureInput else { return noErr }
    if active {
      if let window {
        inputMethodGuard.activate(for: window)
      }
      let status = enable()
      if status == noErr {
        ownsSecureInput = true
      } else {
        inputMethodGuard.deactivate(restoreInputSource: true)
        NSLog("Secure keyboard input transition failed (active=%d, OSStatus=%d)", active, status)
      }
      return status
    }
    let status = disable()
    if status == noErr {
      ownsSecureInput = false
      inputMethodGuard.deactivate(restoreInputSource: restoreInputSource)
    } else {
      NSLog("Secure keyboard input transition failed (active=%d, OSStatus=%d)", active, status)
    }
    return status
  }
}
