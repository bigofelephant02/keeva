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
                          "HTTPS://EXAMPLE.COM/login", " https://example.com "] {
                let url = try NativeWebsiteLink.parse(value)
                var calls = 0
                try NativeWebsiteLink.open(url, isCurrent: { true }, launch: { opened in
                    calls += 1
                    return opened.scheme?.lowercased() == "http" || opened.scheme?.lowercased() == "https"
                })
                try check(calls == 1)
            }
            for value in ["", "   ", "example.com", "//example.com", "file:///tmp/example",
                          "javascript:alert(1)", "data:text/plain,example", "ftp://example.com",
                          "cmd://example", "https:///missing", "https://user@example.com",
                          "https://user:password@example.com", "https://example.com:0",
                          "https://example.com:65536", "https://example.com/\npath",
                          "https://example.com/\0path", "https://%00.example.com",
                          String(repeating: "x", count: 8193)] {
                try refuses { _ = try NativeWebsiteLink.parse(value) }
            }
            // Both directions refuse before a value can reach the OS.
            for (observed, actual) in [(UInt64(7), UInt64(8)), (8, 7)] {
                try refuses {
                    _ = try NativeWebsiteLink.parseObserved("https://example.com",
                        observedRevision: observed, actualRevision: actual)
                }
            }
            _ = try NativeWebsiteLink.parseObserved("https://example.com",
                observedRevision: 0, actualRevision: 0)
            _ = try NativeWebsiteLink.parseObserved("https://example.com",
                observedRevision: UInt64.max, actualRevision: UInt64.max)
            var calls = 0
            let url = try NativeWebsiteLink.parse("https://example.com")
            try refuses {
                try NativeWebsiteLink.open(url, isCurrent: { false }, launch: { _ in calls += 1; return true })
            }
            try check(calls == 0)
            try refuses {
                try NativeWebsiteLink.open(URL(fileURLWithPath: "/tmp/example"), isCurrent: { true },
                                           launch: { _ in calls += 1; return true })
            }
            try check(calls == 0)
            try refuses {
                try NativeWebsiteLink.open(url, isCurrent: { true }, launch: { _ in calls += 1; return false })
            }
            try check(calls == 1)
            print("PASS: bounded website schemes, observed revision, current-session guard and launch failure")
        } catch {
            // Invariant locations only; never output addresses or field values.
            fputs("Website link invariant failed\n", stderr)
            exit(1)
        }
    }
}
