import AppKit
import Carbon

/// All Flutter engines share one Carbon acquisition on the AppKit main thread.
final class SecureKeyboardGuard: NSObject {
  static let shared = SecureKeyboardGuard()

  private let requests = NSMapTable<NSWindow, NSNumber>.weakToStrongObjects()
  private let eligibleWindow: () -> NSWindow?
  private let enable: () -> OSStatus
  private let disable: () -> OSStatus
  private var ownsSecureInput = false

  init(center: NotificationCenter = .default, eligibleWindow: @escaping () -> NSWindow? = {
    guard NSApp.isActive, !NSApp.isHidden, NSApp.modalWindow == nil,
          let window = NSApp.keyWindow, window.isKeyWindow, window.isVisible,
          !window.isMiniaturized, window.attachedSheet == nil else { return nil }
    return window
  }, enable: @escaping () -> OSStatus = EnableSecureEventInput,
     disable: @escaping () -> OSStatus = DisableSecureEventInput) {
    self.eligibleWindow = eligibleWindow
    self.enable = enable
    self.disable = disable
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

  @objc private func changed(_ notification: Notification) {
    let window = notification.object as? NSWindow
    switch notification.name {
    case NSApplication.willTerminateNotification:
      requests.removeAllObjects()
      _ = update(false)
    case NSApplication.didResignActiveNotification, NSApplication.didHideNotification:
      _ = update(false)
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
    guard let window = eligibleWindow(), window !== excluding else { return update(false) }
    return update(requests.object(forKey: window)?.boolValue == true)
  }

  private func update(_ active: Bool) -> OSStatus {
    guard active != ownsSecureInput else { return noErr }
    let status = active ? enable() : disable()
    if status == noErr {
      ownsSecureInput = active
    } else {
      NSLog("Secure keyboard input transition failed (active=%d, OSStatus=%d)", active, status)
    }
    return status
  }
}
