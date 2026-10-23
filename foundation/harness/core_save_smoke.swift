import Foundation
import Dispatch
import Darwin
import KeepluneFixtureBridge

private enum Failed: Error { case invariant(Int) }
private func check(_ value: Bool, line: Int = #line) throws { if !value { throw Failed.invariant(line) } }
private final class Scope: DirectoryWriteScopeBackend, @unchecked Sendable {
    let url: URL
    private let mutex = NSLock()
    private var starts = 0, stops = 0
    private var allowed = true
    func allow(_ value: Bool) { mutex.lock(); allowed = value; mutex.unlock() }
    init(_ url: URL) { self.url = url }
    func resolveWrite(_ data: Data) throws -> (url: URL, stale: Bool) { (url, false) }
    func startWrite(_ url: URL) -> Bool { mutex.lock(); defer { mutex.unlock() }; guard allowed else { return false }; starts += 1; return true }
    func stopWrite(_ url: URL) { mutex.lock(); stops += 1; mutex.unlock() }
    var balanced: Bool { mutex.lock(); defer { mutex.unlock() }; return starts == stops }
}
private final class Box: @unchecked Sendable {
    private let mutex = NSLock()
    private var result: FixtureTransactionResult?
    func put(_ value: FixtureTransactionResult) { mutex.lock(); result = value; mutex.unlock() }
    var value: FixtureTransactionResult? { mutex.lock(); defer { mutex.unlock() }; return result }
}
private func bookmark() throws -> DirectoryWriteBookmark { try .restore(Data("keeplune-directory-write-v1\0synthetic-core".utf8)) }
private func fixture(_ data: Data) throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("keeplune-core-save-synthetic-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    try Data("Keeplune synthetic storage workspace v1\n".utf8).write(to: root.appendingPathComponent(".synthetic-workspace"))
    try data.write(to: root.appendingPathComponent("vault.kdbx"), options: .withoutOverwriting)
    return root
}
private func bytes(_ root: URL, _ name: String = "vault.kdbx") throws -> Data { try Data(contentsOf: root.appendingPathComponent(name)) }
private func wait(_ semaphore: DispatchSemaphore) throws { try check(semaphore.wait(timeout: .now() + 5) == .success) }

@main
struct CoreSaveSmoke {
    static func run() throws {
        try check(CommandLine.arguments.count == 5 && kltf_abi_version() == 3)
        var inputs: [Data] = []
        for path in CommandLine.arguments.dropFirst() { inputs.append(try Data(contentsOf: URL(fileURLWithPath: path))) }
        // All fixture credential combinations use real crypto, never a mock codec.
        for mode: UInt32 in 0...3 {
            let old = inputs[Int(mode)], root = try fixture(old), scope = Scope(root)
            defer { try? FileManager.default.removeItem(at: root) }
            let access = NativeWriteDirectoryAccess(backend: scope); defer { access.shutdown() }
            let grant = try access.openBookmark(bookmark())
            let core = try FixtureCoreBinding(access: access, capability: grant, mode: mode)
            try check(core.state().value == 1)
            try check(core.perform(1).value == 2)
            try check(core.perform(2).value == 4)
            let saved = core.perform(3)
            try check(saved.status == 0 && saved.value == 1)
            try check(bytes(root) != old && bytes(root, ".vault.kdbx.bak") == old)
            try check(core.perform(3).status == 5)
            let reopened = try FixtureCoreBinding(access: access, capability: grant, mode: mode)
            try check(reopened.state().status == 0 && reopened.state().value == 1 && scope.balanced)
        }
        // Observed scope/POSIX denial before Native enters Rust IO must revoke
        // Core synchronously; a fresh grant reconciles the original and keeps edits.
        for scopeDenied in [true, false] {
            for prepared in [false, true] {
                let old = inputs[0], root = try fixture(old), scope = Scope(root)
                defer { _ = chmod(root.path, 0o700); try? FileManager.default.removeItem(at: root) }
                let access = NativeWriteDirectoryAccess(backend: scope); defer { access.shutdown() }
                let grant = try access.openBookmark(bookmark())
                let core = try FixtureCoreBinding(access: access, capability: grant)
                try check(core.perform(1).status == 0)
                if prepared { try check(core.perform(2).status == 0) }
                if scopeDenied { scope.allow(false) }
                else { try check(chmod(root.path, 0) == 0) }
                let refused = core.perform(prepared ? 3 : 2)
                try check(refused.status == 7 && refused.value == 0 && core.state().value == (prepared ? 8 : 9) && scope.balanced)
                scope.allow(true)
                try check(chmod(root.path, 0o700) == 0 && bytes(root) == old)
                let fresh = try access.openBookmark(bookmark())
                let rebound = try core.reauthorize(fresh)
                try check(rebound.state().value == 2)
                try check(rebound.perform(2).status == 0 && rebound.perform(3).status == 0)
                try check(bytes(root) != old && bytes(root, ".vault.kdbx.bak") == old && scope.balanced)
            }
        }
        // Change only this private synthetic directory AFTER Native acquired
        // the lease. The next real Rust syscall, rather than a hook error, fails.
        for point: UInt32 in [0x100, 0, 0x201, 0x203, 5, 0x204] {
            let old = inputs[0], root = try fixture(old), scope = Scope(root)
            defer { _ = chmod(root.path, 0o700); try? FileManager.default.removeItem(at: root) }
            let access = NativeWriteDirectoryAccess(backend: scope); defer { access.shutdown() }
            let grant = try access.openBookmark(bookmark())
            let core = try FixtureCoreBinding(access: access, capability: grant)
            try check(core.perform(1).status == 0 && core.perform(2).status == 0)
            let delivered = DispatchSemaphore(value: 0)
            _ = try access.observeRevocation(grant) { delivered.signal() }
            var result = FixtureTransactionResult(status: 255, value: 99)
            if point == 5 || point == 0x204 {
                // Exercise the outer perform wrapper too: permission-triggered
                // revocation must not mask its already known status9.
                result = core.perform(3, stage: { stage in
                    if stage == point { return chmod(root.path, point == 5 ? 0 : 0o500) == 0 ? 0 : 7 }
                    return 0
                })
            } else {
                do {
                    try access.withDirectory(grant) { lease in
                        if point == 0x100 { try check(chmod(root.path, 0o500) == 0) }
                        result = core.run(lease, operation: 3, stage: { stage in
                            if stage == point { return chmod(root.path, point == 5 ? 0 : 0o500) == 0 ? 0 : 7 }
                            return 0
                        })
                        // A notification only latches metadata while Core is active.
                        try check(delivered.wait(timeout: .now()) == .timedOut)
                    }
                    throw Failed.invariant(#line)
                } catch FileAccessFailure.permissionDenied {}
            }
            let uncertain = point == 0x203 || point == 5 || point == 0x204
            let published = point == 5 || point == 0x204
            try check(result.status == (uncertain ? 9 : 7) && result.value == 0)
            try check(delivered.wait(timeout: .now()) == .success && core.state().value == 8 && scope.balanced)
            try check(chmod(root.path, 0o700) == 0)
            try check(published ? bytes(root) != old : bytes(root) == old)
            do { try access.withDirectory(grant) { _ in () }; throw Failed.invariant(#line) }
            catch FileAccessFailure.revoked {}
            let fresh = try access.openBookmark(bookmark())
            let recovered = try access.withDirectory(fresh) { lease in
                try FixtureTransactionState(lease).run(lease, operation: 3)
            }
            try check(recovered.status == 0)
            let rebound = try core.reauthorize(fresh)
            try check(rebound.state().value == (published ? 1 : 2))
            if !published { try check(rebound.perform(2).status == 0 && rebound.perform(3).status == 0) }
            let reopened = try FixtureCoreBinding(access: access, capability: fresh)
            try check(reopened.state().value == 1 && bytes(root, ".vault.kdbx.bak") == old && scope.balanced)
        }
        // Real Core lock / Native revoke (observer) / Core shutdown at every
        // transaction stage and every rename/link/unlink boundary used by save.
        for kind in 0...2 {
            for point: UInt32 in Array(0...7) + [0x201, 0x202, 0x203, 0x204] {
                let old = inputs[0], root = try fixture(old), scope = Scope(root)
                defer { try? FileManager.default.removeItem(at: root) }
                let access = NativeWriteDirectoryAccess(backend: scope); defer { access.shutdown() }
                let grant = try access.openBookmark(bookmark())
                let core = try FixtureCoreBinding(access: access, capability: grant)
                try check(core.perform(1).status == 0 && core.perform(2).status == 0)
                let entered = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
                let result = Box()
                DispatchQueue.global().async {
                    result.put(core.perform(3, stage: { current in
                        if current == point { entered.signal(); _ = resume.wait(timeout: .now() + 5) }
                        return 0
                    }))
                    done.signal()
                }
                try wait(entered)
                let cancelled = DispatchSemaphore(value: 0)
                DispatchQueue.global().async {
                    if kind == 0 { _ = core.lock() }
                    else if kind == 1 { access.revoke(grant) }
                    else { _ = core.shutdown() }
                    cancelled.signal()
                }
                try wait(cancelled)
                // Observer callbacks must invalidate Core before revoke returns.
                if kind < 2 { try check(core.state().value == 8) }
                else { try check(core.state().status == 2) }
                resume.signal(); try wait(done)
                let published = point < 8 ? point >= 5 : point == 0x204
                let uncertain = point < 8 ? point >= 5 : point >= 0x203
                try check(result.value?.status == (uncertain ? 9 : 10) && result.value?.value == 0)
                try check(published ? bytes(root) != old : bytes(root) == old)
                let fresh = try access.openBookmark(bookmark())
                let recovered = try access.withDirectory(fresh) { lease in
                    let storage = try FixtureTransactionState(lease)
                    return storage.run(lease, operation: 3)
                }
                try check(recovered.status == 0)
                if kind < 2 {
                    let observed = try access.withDirectory(fresh) { core.run($0, operation: 4) }
                    try check(observed.status == 0 && observed.value == 9)
                }
                if kind == 1 {
                    // Native fresh permission preserves dirty data if the old
                    // target won, and recognizes the candidate if it published.
                    let rebound = try core.reauthorize(fresh)
                    try check(rebound.state().value == (published ? 1 : 2))
                    if !published { try check(rebound.perform(2).status == 0 && rebound.perform(3).status == 0) }
                }
                let reopened = try FixtureCoreBinding(access: access, capability: fresh)
                try check(reopened.state().status == 0 && reopened.state().value == 1 && scope.balanced)
            }
        }
        var output: UInt64 = 99
        try check(kltf_core_status(0, &output, nil) == 1 && output == 0)
        try check(kltf_core_control(0, 4, 0) == 2)
        print("PASS: actual synthetic KDBX Core/Native save, four credentials, 36 lock/revoke/shutdown points, four observed-denial/regrant cases, six actual Rust IO denial/recovery points, synchronous observer, epoch/publication fences, dirty-preserving regrant and bounded reopen")
    }
    static func main() { do { try run() } catch Failed.invariant(let line) { fputs("Synthetic Core save invariant failed at harness line \(line)\n", stderr); exit(1) } catch { fputs("Synthetic Core save harness failed\n", stderr); exit(1) } }
}
