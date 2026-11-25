import Foundation
import Darwin

private enum Failed: Error { case invariant(Int) }
private func check(_ value: Bool, line: Int = #line) throws {
    if !value { throw Failed.invariant(line) }
}
private func refuses(_ action: () throws -> Void, line: Int = #line) throws {
    do { try action() } catch is NativeWebsiteFailure { return }
    throw Failed.invariant(line)
}

@main
struct WebsiteLinkSmoke {
    static func main() {
        do {
            for value in ["https://example.com/a?q=1#part", "http://localhost:8080/",
                          "https://[::1]:8443/a", "https://例子.测试/路径",
                          "https://EXAMPLE.COM/login"] {
                var calls = 0
                try NativeWebsiteLink.openValidated(value, isCurrent: { true }, launch: { opened in
                    calls += 1
                    return opened.scheme?.lowercased() == "http" || opened.scheme?.lowercased() == "https"
                })
                try check(calls == 1)
            }
            var calls = 0
            let url = "https://example.com"
            try refuses {
                try NativeWebsiteLink.openValidated(url, isCurrent: { false }, launch: { _ in calls += 1; return true })
            }
            try check(calls == 0)
            try refuses {
                try NativeWebsiteLink.openValidated("https://[invalid", isCurrent: { true },
                                           launch: { _ in calls += 1; return true })
            }
            try check(calls == 0)
            try refuses {
                try NativeWebsiteLink.openValidated(url, isCurrent: { true }, launch: { _ in calls += 1; return false })
            }
            try check(calls == 1)
            print("PASS: native URL conversion, current-session guard and launch failure")
        } catch {
            // Invariant locations only; never output addresses or field values.
            if case Failed.invariant(let line) = error {
                fputs("Website link invariant failed at line \(line)\n", stderr)
            } else {
                fputs("Website link probe failed\n", stderr)
            }
            exit(1)
        }
    }
}
