import Foundation

// UI control lifetime only; this confers no vault/session authority.
final class NativeSecureInputLifecycle {
    let context: String
    private(set) var revoked = false
    private(set) var revision: UInt64 = 0
    private var command: UInt64 = 0

    init(context: String) { self.context = context }
    func accepts(_ current: String?) -> Bool { !revoked && current == context }
    func replace(command next: UInt64, current: String?) -> Bool {
        guard accepts(current), next > command, revision < UInt64.max else { return false }
        command = next; revision += 1
        return true
    }
    func edited(current: String?) -> Bool {
        guard accepts(current), revision < UInt64.max else { return false }
        revision += 1
        return true
    }
    func revoke() { revoked = true }
}
