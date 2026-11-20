import Foundation
import CoreFoundation
import Darwin

private final class Observations: @unchecked Sendable {
    private let mutex = NSLock()
    private var calls = 0
    private var mainOnly = true
    func received() {
        mutex.lock(); defer { mutex.unlock() }
        calls += 1; mainOnly = mainOnly && Thread.isMainThread
    }
    func matches(_ expected: Int) -> Bool {
        mutex.lock(); defer { mutex.unlock() }
        return calls == expected && mainOnly
    }
}

@main
struct SystemLockEventsSmoke {
    static func main() {
        DispatchQueue.main.async {
            let receipts = NativeSystemLockEvents.Receipts()
            var received: [Bool] = []
            receipts.record(confirmed: true)
            receipts.listen { received.append($0) }
            receipts.cancel()
            receipts.listen { received.append($0) }
            guard received == [true] else { exit(4) }
            receipts.cancel()
            receipts.record(confirmed: false)
            guard received == [true] else { exit(5) }
            receipts.listen { received.append($0) }
            receipts.cancel()
            receipts.listen { received.append($0) }
            receipts.record(confirmed: true)
            receipts.cancel()
            receipts.listen { received.append($0) }
            guard received == [true, false, false, true] else { exit(6) }

            // A private center cannot lock the desktop or another application.
            let center = NotificationCenter(), state = Observations()
            let name = Notification.Name("dev.keeplune.synthetic.lock-event")
            let token = NativeSystemLockEvents.observe(center: center, name: name) { state.received() }
            center.post(name: name, object: nil)
            guard state.matches(1) else { exit(1) }

            let mode = CFRunLoopMode("dev.keeplune.synthetic.lock-mode" as CFString)
            CFRunLoopAddCommonMode(CFRunLoopGetMain(), mode)
            let timer = Timer(timeInterval: 1, repeats: false) { _ in }
            RunLoop.main.add(timer, forMode: .common)
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) {
                center.post(name: name, object: nil)
            }
            CFRunLoopRunInMode(mode, 0.7, false)
            // The callback must already have run before this main-queue block
            // exits. Merely checking after dispatch resumes misses the defect.
            guard state.matches(2) else { exit(2) }
            center.removeObserver(token)
            center.post(name: name, object: nil)
            guard state.matches(2) else { exit(3) }
            timer.invalidate()
            print("PASS: inline and nested main-runloop lock delivery; observer removal")
            exit(0)
        }
        dispatchMain()
    }
}
