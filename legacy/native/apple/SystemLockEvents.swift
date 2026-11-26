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

    // Accessed on the main thread by the system observer and stream handler.
    final class Receipts {
        private var pending: Bool?
        private var sink: ((Bool) -> Void)?

        func listen(_ sink: @escaping (Bool) -> Void) {
            self.sink = sink
            publish()
        }

        func cancel() { sink = nil }

        func record(confirmed: Bool) {
            pending = confirmed
            publish()
        }

        private func publish() {
            guard let sink, let pending else { return }
            // Replay an outstanding failure if the event stream is replaced.
            if pending { self.pending = nil }
            sink(pending)
        }
    }
}
