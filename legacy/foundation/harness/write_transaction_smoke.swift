import Foundation
import Dispatch
import Darwin
import KeepluneFixtureBridge

private enum Failed: Error { case invariant }
private func check(_ value: Bool) throws { if !value { throw Failed.invariant } }
private final class Scopes: DirectoryWriteScopeBackend, @unchecked Sendable {
    let url: URL
    private let lock = NSLock()
    private var starts = 0, stops = 0
    init(_ url: URL) { self.url = url }
    func resolveWrite(_ data: Data) throws -> (url: URL, stale: Bool) { (url, false) }
    func startWrite(_ url: URL) -> Bool { lock.lock(); starts += 1; lock.unlock(); return true }
    func stopWrite(_ url: URL) { lock.lock(); stops += 1; lock.unlock() }
    var balanced: Bool { lock.lock(); defer { lock.unlock() }; return starts == stops }
}
private final class ResultBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: FixtureTransactionResult?
    func put(_ value: FixtureTransactionResult) { lock.lock(); stored = value; lock.unlock() }
    var value: FixtureTransactionResult? { lock.lock(); defer { lock.unlock() }; return stored }
}
private func bookmark() throws -> DirectoryWriteBookmark {
    try .restore(Data("keeplune-directory-write-v1\0synthetic-transaction".utf8))
}
private func directory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("keeplune-transaction-synthetic-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    try Data("Keeplune synthetic storage workspace v1\n".utf8).write(to: url.appendingPathComponent(".synthetic-workspace"))
    return url
}
private func bytes(_ url: URL, _ name: String = "vault.kdbx") throws -> Data {
    try Data(contentsOf: url.appendingPathComponent(name))
}
private func wait(_ semaphore: DispatchSemaphore) throws {
    try check(semaphore.wait(timeout: .now() + 5) == .success)
}
@main
struct WriteTransactionSmoke {
    static func run() throws {
        try check(kltf_abi_version() == 3)
        guard CommandLine.arguments.count == 3 else { throw Failed.invariant }
        let old = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
        let new = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
        try check(old != new)
        let url = try directory()
        defer { try? FileManager.default.removeItem(at: url) }
        let scopes = Scopes(url)
        // Use the same counted backend for the tests below.
        let counted = NativeWriteDirectoryAccess(backend: scopes)
        defer { counted.shutdown() }
        let grant = try counted.openBookmark(bookmark())
        let state = try counted.withDirectory(grant) { try FixtureTransactionState($0) }
        let created = try counted.withDirectory(grant) { state.run($0, operation: 2, encrypted: old) }
        try check(created.status == 0 && created.value != 0 && bytes(url) == old)
        let observed = try counted.withDirectory(grant) { state.run($0, operation: 1) }
        try check(observed.status == 0 && observed.value == created.value)
        let replaced = try counted.withDirectory(grant) { state.run($0, operation: 2, encrypted: new, expected: created.value) }
        try check(replaced.status == 0 && bytes(url) == new && bytes(url, ".vault.kdbx.bak") == old)
        let stale = try counted.withDirectory(grant) { state.run($0, operation: 2, encrypted: old, expected: created.value) }
        try check(stale.status == 5 && stale.value == 0 && bytes(url) == new)
        let expired = try counted.withDirectory(grant) { $0 }
        try check(state.run(expired, operation: 2, encrypted: old, expected: replaced.value).status == 10)
        try check(bytes(url) == new)
        try check(scopes.balanced)

        // Revoke while Rust is staging, before its next namespace operation.
        // Revocation must return before the blocked stage callback is resumed.
        for closing in [false, true] {
            for stage: UInt32 in 0...7 {
                let root = try directory()
                defer { try? FileManager.default.removeItem(at: root) }
                let backend = Scopes(root)
                let authority = NativeWriteDirectoryAccess(backend: backend)
                defer { authority.shutdown() }
                let capability = try authority.openBookmark(bookmark())
                let transaction = try authority.withDirectory(capability) { try FixtureTransactionState($0) }
                let first = try authority.withDirectory(capability) { transaction.run($0, operation: 2, encrypted: old) }
                try check(first.status == 0)
                let reached = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
                let result = ResultBox()
                DispatchQueue.global().async {
                    do {
                        _ = try authority.withDirectory(capability) { lease in
                            let value = transaction.run(lease, operation: 2, encrypted: new, expected: first.value, stage: { current in
                                if current == stage { reached.signal(); _ = resume.wait(timeout: .now() + 5) }
                                return 0
                            })
                            result.put(value)
                        }
                    } catch let error as FileAccessFailure {
                        if error != .revoked { result.put(FixtureTransactionResult(status: 255, value: 0)) }
                    } catch { result.put(FixtureTransactionResult(status: 255, value: 0)) }
                    done.signal()
                }
                try wait(reached)
                let revoked = DispatchSemaphore(value: 0)
                DispatchQueue.global().async {
                    if closing { authority.shutdown() } else { authority.revoke(capability) }
                    revoked.signal()
                }
                try wait(revoked)
                resume.signal(); try wait(done)
                try check(result.value?.value == 0)
                try check(result.value?.status == (stage >= 5 ? 9 : 10))
                try check(bytes(root) == (stage >= 5 ? new : old))
                if stage >= 3 && stage < 7 { try check(FileManager.default.fileExists(atPath: root.appendingPathComponent(".vault.kdbx.intent").path)) }
                let recoveryAuthority = NativeWriteDirectoryAccess(backend: backend)
                defer { recoveryAuthority.shutdown() }
                let fresh = try recoveryAuthority.openBookmark(bookmark())
                let recovered = try recoveryAuthority.withDirectory(fresh) { transaction.run($0, operation: 3) }
                try check(recovered.status == 0 && recovered.value == (stage == 7 ? 1 : (stage >= 5 ? 3 : 2)))
                let reopened = try recoveryAuthority.withDirectory(fresh) { transaction.run($0, operation: 1) }
                try check(reopened.status == 0 && bytes(root) == (stage >= 5 ? new : old))
                if stage >= 3 { try check(bytes(root, ".vault.kdbx.bak") == old) }
                try check(backend.balanced)
            }
        }
        // Refuse each actual namespace boundary for create AND replace:
        // intent/backup renames, target link/rename, and cleanup unlinks.
        for replace in [false, true] {
            for boundary in 1...4 {
                let root = try directory()
                defer { try? FileManager.default.removeItem(at: root) }
                let authority = NativeWriteDirectoryAccess(backend: Scopes(root))
                defer { authority.shutdown() }
                let capability = try authority.openBookmark(bookmark())
                let transaction = try authority.withDirectory(capability) { try FixtureTransactionState($0) }
                var version: UInt64 = 0
                if replace {
                    let first = try authority.withDirectory(capability) { transaction.run($0, operation: 2, encrypted: old) }
                    try check(first.status == 0); version = first.value
                }
                var calls = 0
                var recorded: FixtureTransactionResult?
                do {
                    _ = try authority.withDirectory(capability) { lease in
                        let value = transaction.run(lease, operation: 2, encrypted: new, expected: version, beforePublication: {
                            calls += 1
                            if calls == boundary { authority.revoke(capability) }
                        })
                        recorded = value
                    }
                    throw Failed.invariant
                } catch let error as FileAccessFailure { try check(error == .revoked) }
                let targetCall = replace ? 3 : 2
                let published = boundary > targetCall
                try check(calls == boundary && recorded?.value == 0)
                try check(recorded?.status == (boundary >= targetCall ? 9 : 10))
                if published || replace { try check(bytes(root) == (published ? new : old)) }
                else { try check(!FileManager.default.fileExists(atPath: root.appendingPathComponent("vault.kdbx").path)) }
                if boundary >= targetCall { try check(FileManager.default.fileExists(atPath: root.appendingPathComponent(".vault.kdbx.intent").path)) }
                let fresh = try authority.openBookmark(bookmark())
                let recovered = try authority.withDirectory(fresh) { transaction.run($0, operation: 3) }
                try check(recovered.status == 0 && recovered.value == (published ? 3 : 2))
            }
        }
        // Reconciliation's backup restoration is also fenced, not just commit.
        do {
            let root = try directory()
            defer { try? FileManager.default.removeItem(at: root) }
            let authority = NativeWriteDirectoryAccess(backend: Scopes(root))
            defer { authority.shutdown() }
            let capability = try authority.openBookmark(bookmark())
            let transaction = try authority.withDirectory(capability) { try FixtureTransactionState($0) }
            let first = try authority.withDirectory(capability) { transaction.run($0, operation: 2, encrypted: old) }
            let interrupted = try authority.withDirectory(capability) { transaction.run($0, operation: 2, encrypted: new, expected: first.value,
                stage: { $0 == 3 ? 7 : 0 }) }
            try check(interrupted.status == 7)
            try FileManager.default.removeItem(at: root.appendingPathComponent("vault.kdbx"))
            var recorded: FixtureTransactionResult?
            do {
                _ = try authority.withDirectory(capability) { lease in
                    recorded = transaction.run(lease, operation: 3, beforePublication: { authority.revoke(capability) })
                }
                throw Failed.invariant
            } catch let error as FileAccessFailure { try check(error == .revoked) }
            try check(recorded?.status == 10 && recorded?.value == 0)
            try check(!FileManager.default.fileExists(atPath: root.appendingPathComponent("vault.kdbx").path))
            try check(bytes(root, ".vault.kdbx.bak") == old)
            let fresh = try authority.openBookmark(bookmark())
            let recovered = try authority.withDirectory(fresh) { transaction.run($0, operation: 3) }
            try check(recovered.status == 0 && recovered.value == 4 && bytes(root) == old)
        }
        // Create FIFO in this process. Forking mkfifo from parallel Rust tests
        // temporarily inherits their flock descriptions before exec, causing
        // unrelated immediate re-acquisition to see genuine WouldBlock.
        do {
            let root = try directory()
            defer { try? FileManager.default.removeItem(at: root) }
            let authority = NativeWriteDirectoryAccess(backend: Scopes(root))
            defer { authority.shutdown() }
            let capability = try authority.openBookmark(bookmark())
            let transaction = try authority.withDirectory(capability) { try FixtureTransactionState($0) }
            let fifo = root.appendingPathComponent("vault.kdbx").path
            try check(Darwin.mkfifo(fifo, 0o600) == 0)
            let rejected = try authority.withDirectory(capability) { transaction.run($0, operation: 1) }
            try check(rejected.status == 3 && rejected.value == 0)
            try FileManager.default.removeItem(atPath: fifo)
            try FileManager.default.removeItem(at: root.appendingPathComponent(".vault.kdbx.lock"))
            try check(Darwin.mkfifo(root.appendingPathComponent(".vault.kdbx.lock").path, 0o600) == 0)
            let lockRejected = try authority.withDirectory(capability) { transaction.run($0, operation: 1) }
            try check(lockRejected.status == 3 && lockRejected.value == 0)
        }
        // No publication can start with a revoked grant.
        counted.revoke(grant)
        do { _ = try counted.withDirectory(grant) { state.run($0, operation: 2, encrypted: old) }; throw Failed.invariant }
        catch let error as FileAccessFailure { try check(error == .revoked) }
        try check(bytes(url) == new)
        // Development ABI argument/output/closed-handle contract.
        var output: UInt64 = 99
        try check(kltf_state_new(-1, &output) == 1 && output == 0)
        try check(kltf_state_close(0) == 2)
        print("PASS: Swift/Rust synthetic transaction bridge, scoped FD/rebind, conflict, expired lease, staging revoke, publication refusal, uncertainty and fresh-authority recovery")
    }
    static func main() {
        do { try run() }
        catch { fputs("Synthetic write transaction harness failed\n", stderr); exit(1) }
    }
}
