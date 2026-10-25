import Foundation

// A main dispatch-queue block can be suspended inside a native file panel's
// nested run loop. Revoke on the main thread without waiting for that block to
// return. Never carry notification payloads or vault data into the callback.
enum NativeSystemLockEvents {
    static func observe(center: NotificationCenter, name: Notification.Name,
                        action: @escaping @Sendable () -> Void) -> NSObjectProtocol {
        center.addObserver(forName: name, object: nil, queue: nil) { _ in
            if Thread.isMainThread {
                action()
            } else {
                RunLoop.main.perform(inModes: [.common], block: action)
            }
        }
    }
}
