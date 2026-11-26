import Foundation
import Darwin
import KeepluneNative

private enum Failed: Error { case invariant(Int) }
private func check(_ value: Bool, line: Int = #line) throws { if !value { throw Failed.invariant(line) } }
private final class Scope: DirectoryWriteScopeBackend, @unchecked Sendable {
    let url: URL
    private let mutex = NSLock()
    private var allowed = true
    init(_ url: URL) { self.url = url }
    func allow(_ value: Bool) { mutex.lock(); allowed = value; mutex.unlock() }
    func resolveWrite(_ data: Data) throws -> (url: URL, stale: Bool) { (url, false) }
    func startWrite(_ url: URL) -> Bool { mutex.lock(); defer { mutex.unlock() }; return allowed }
    func stopWrite(_ url: URL) {}
}
private func source(_ host: UInt64, _ encrypted: Data) throws -> UInt64 {
    var source: UInt64 = 0, version: UInt64 = 0, ticket = KlSourceReadTicket()
    try check(kl_source_create(host, &source) == KL_OK)
    try check(kl_source_read_begin(host, source, &ticket) == KL_OK)
    try check(encrypted.withUnsafeBytes { kl_source_read_publish(host, ticket, $0.bindMemory(to: UInt8.self).baseAddress, $0.count, &version) } == KL_OK)
    return source
}
private func entry(_ host: UInt64, _ token: KlSessionToken) throws -> String {
    var buffer = [UInt8](repeating: 0, count: 65536), count = 0
    try check(buffer.withUnsafeMutableBufferPointer { kl_entries_page(host, token, 0, 1, $0.baseAddress, $0.count, &count) } == KL_OK)
    let object = try JSONSerialization.jsonObject(with: Data(buffer.prefix(count))) as? [String: Any]
    guard let entries = object?["entries"] as? [[String: Any]], let id = entries.first?["id"] as? String else { throw Failed.invariant(#line) }
    return id
}
private func groups(_ host: UInt64, _ token: KlSessionToken) throws -> [[String: Any]] {
    var buffer = [UInt8](repeating: 0, count: 2 * 1024 * 1024), count = 0
    try check(buffer.withUnsafeMutableBufferPointer { kl_groups_page(host, token, 0, 100, $0.baseAddress, $0.count, &count) } == KL_OK)
    let data = try JSONSerialization.jsonObject(with: Data(buffer.prefix(count))) as? [String: Any]
    guard let groups = data?["groups"] as? [[String: Any]] else { throw Failed.invariant(#line) }
    return groups
}
@main struct Probe {
    static func main() {
        do { try run() }
        catch Failed.invariant(let line) { FileHandle.standardError.write(Data("NEW_VAULT_INVARIANT_\(line)\n".utf8)); exit(1) }
        catch let failure as NativeCoreFailure { FileHandle.standardError.write(Data("NEW_VAULT_CORE_\(failure.status)\n".utf8)); exit(1) }
        catch { FileHandle.standardError.write(Data("NEW_VAULT_PLATFORM_FAILURE\n".utf8)); exit(1) }
    }
    static func run() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try check(try String(contentsOf: root.appendingPathComponent(".keeplune-interop-fixture"), encoding: .utf8) == "synthetic-only-v1\n")
        let mode = CommandLine.arguments[2]
        try check(["password", "combo", "keyfile", "empty-combo"].contains(mode))
        let p: Data? = mode == "keyfile" ? nil : Data((mode == "empty-combo" ? "" : "fixture-only").utf8)
        let k: Data? = mode == "password" ? nil : Data(repeating: 7, count: 32)
        var host: UInt64 = 0
        try check(kl_host_create(&host) == KL_OK); defer { _ = kl_host_destroy(host) }
        let access = NativeWriteDirectoryAccess(backend: Scope(root)); defer { access.shutdown() }
        let grant = try access.openBookmark(try DirectoryWriteBookmark.restore(Data("keeplune-directory-write-v1\0new-vault-synthetic".utf8)))
        let request = try NativeNewVaultRequest(host: host)
        try request.create(name: "input.kdbx", title: "SYNTHETIC_NEW_VAULT", password: p, keyfile: k, access: access, capability: grant)
        let original = try Data(contentsOf: root.appendingPathComponent("input.kdbx"))
        try check(Array(original[8..<12]) == [1, 0, 4, 0])
        let sourceID = try source(host, original)
        do {
            _ = try NativeLocalWriteBinding.unlockSource(host: host, source: sourceID,
                password: Data("synthetic incorrect credential".utf8), keyfile: k)
            throw Failed.invariant(#line)
        } catch let error as NativeCoreFailure { try check(error.status == UInt32(KL_AUTHENTICATION_FAILED)) }
        let token = try NativeLocalWriteBinding.unlockSource(host: host, source: sourceID, password: p, keyfile: k)
        let projected = try groups(host, token)
        try check(projected.count == 1 && projected.first?["name"] as? String == "SYNTHETIC_NEW_VAULT")
        let canceled = try NativeNewVaultRequest(host: host); canceled.cancel()
        do { try canceled.create(name: "canceled.kdbx", title: "synthetic", password: p, keyfile: k, access: access, capability: grant); throw Failed.invariant(#line) } catch is NativeCoreFailure {}
        try check(!FileManager.default.fileExists(atPath: root.appendingPathComponent("canceled.kdbx").path))
        let existing = try NativeNewVaultRequest(host: host)
        do { try existing.create(name: "input.kdbx", title: "synthetic", password: p, keyfile: k, access: access, capability: grant); throw Failed.invariant(#line) } catch is NativeCoreFailure {}
        try check(try Data(contentsOf: root.appendingPathComponent("input.kdbx")) == original)
        let queued = try NativeNewVaultRequest(host: host); try check(kl_host_lock_all(host) == KL_OK)
        do { try queued.create(name: "late.kdbx", title: "synthetic", password: p, keyfile: k, access: access, capability: grant); throw Failed.invariant(#line) } catch is NativeCoreFailure {}
        try check(!FileManager.default.fileExists(atPath: root.appendingPathComponent("late.kdbx").path))
        print("PASS: production empty KDBX4.1, native cancellation before dispatch, four-mode unlock and no overwrite")
    }
}
