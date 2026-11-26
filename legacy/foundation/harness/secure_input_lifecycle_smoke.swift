import Foundation
import Darwin

private enum Failed: Error { case invariant }
private func check(_ value: Bool) throws { if !value { throw Failed.invariant } }

@main
struct SecureInputLifecycleSmoke {
    static func main() {
        do {
            let old = NativeSecureInputLifecycle(context: "context-a")
            try check(!old.accepts(nil) && !old.accepts("context-b"))
            try check(old.replace(command: 1, current: "context-a") && old.revision == 1)
            try check(!old.replace(command: 1, current: "context-a"))
            try check(old.edited(current: "context-a") && old.revision == 2)
            try check(old.replace(command: 2, current: "context-a") && old.revision == 3)
            old.revoke()
            try check(!old.accepts("context-a"))
            try check(!old.edited(current: "context-a"))
            try check(!old.replace(command: 3, current: "context-a"))
            let late = NativeSecureInputLifecycle(context: "context-a")
            try check(!late.replace(command: 1, current: "context-b"))
            let fresh = NativeSecureInputLifecycle(context: "context-b")
            try check(fresh.replace(command: 1, current: "context-b"))
            try check(old.revision == 3 && late.revision == 0)
            print("PASS: secure input context, replay, revocation and late control refusal")
        } catch {
            FileHandle.standardError.write(Data("SECURE_INPUT_LIFECYCLE_INVARIANT\n".utf8)); exit(1)
        }
    }
}
