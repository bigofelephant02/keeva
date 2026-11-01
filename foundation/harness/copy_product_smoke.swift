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
@main struct Probe {
    static func main() {
        do { try run() }
        catch Failed.invariant(let line) { FileHandle.standardError.write(Data("COPY_INVARIANT_\(line)\n".utf8)); exit(1) }
        catch let failure as NativeCoreFailure { FileHandle.standardError.write(Data("COPY_CORE_\(failure.status)\n".utf8)); exit(1) }
        catch { FileHandle.standardError.write(Data("COPY_PLATFORM_FAILURE\n".utf8)); exit(1) }
    }
    static func run() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try check(try String(contentsOf: root.appendingPathComponent(".keeplune-interop-fixture"), encoding: .utf8) == "synthetic-only-v1\n")
        let mode = CommandLine.arguments[2]
        try check(["password", "combo", "keyfile", "empty-combo"].contains(mode))
        let p: Data? = mode == "keyfile" ? nil : Data((mode == "empty-combo" ? "" : "fixture-only").utf8)
        let k: Data? = mode == "password" ? nil : Data(repeating: 7, count: 32)
        let original = try Data(contentsOf: root.appendingPathComponent("input.kdbx"))
        var host: UInt64 = 0
        try check(kl_host_create(&host) == KL_OK)
        defer { _ = kl_host_destroy(host) }
        let sourceID = try source(host, original)
        let backend = Scope(root), access = NativeWriteDirectoryAccess(backend: Scope(root))
        let accessDenied = NativeWriteDirectoryAccess(backend: backend)
        defer { access.shutdown(); accessDenied.shutdown() }
        let bookmark = try DirectoryWriteBookmark.restore(Data("keeplune-directory-write-v1\0copy-synthetic".utf8))
        let grant = try access.openBookmark(bookmark)
        let deniedGrant = try accessDenied.openBookmark(bookmark)
        let binding = try NativeUpgradeCopyBinding.prepare(host: host, source: sourceID, name: "rust.kdbx", password: p, keyfile: k, access: access, capability: grant)
        try check(try binding.state() == 0)
        try binding.create()
        try check(try binding.state() == 4)
        try check(try Data(contentsOf: root.appendingPathComponent("input.kdbx")) == original)
        let copied = try Data(contentsOf: root.appendingPathComponent("rust.kdbx"))
        try check(Array(copied[8..<12]) == [1, 0, 4, 0])
        // Production reauthorization uses the same exact destination, without
        // rewriting its ciphertext. Unknown/different files stay refused.
        let reauthorized = try binding.reauthorized(access: access, capability: grant)
        try check(try reauthorized.state() == 4)
        try check(try Data(contentsOf: root.appendingPathComponent("rust.kdbx")) == copied)
        let denied = try NativeUpgradeCopyBinding.prepare(host: host, source: sourceID, name: "permission.kdbx", password: p, keyfile: k, access: accessDenied, capability: deniedGrant)
        backend.allow(false)
        do { try denied.create(); throw Failed.invariant(#line) }
        catch let failure as NativeCoreFailure { try check(failure.status == KL_COMMIT_UNCERTAIN) }
        try check(try denied.state() == 3)
        backend.allow(true)
        let retry = try denied.reauthorized(access: access, capability: grant)
        try check(try retry.state() == 0)
        try retry.create()
        try check(try retry.state() == 4)
        // Reopen a separate synthetic copy through the existing production 4.1
        // edit/durable-recovery/save binding, preserving rust.kdbx for comparison.
        try copied.write(to: root.appendingPathComponent("continued.kdbx"), options: .withoutOverwriting)
        let updatedSource = try source(host, copied)
        let token = try NativeLocalWriteBinding.unlockSource(host: host, source: updatedSource, password: p, keyfile: k)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("private"), withIntermediateDirectories: false)
        let workspace = try NativeRecoveryWorkspace.open(applicationSupport: root.appendingPathComponent("private"), applicationIdentifier: "dev.keeplune.copy-probe")
        let identity = try workspace.sourceIdentity(forVaultAt: root.appendingPathComponent("continued.kdbx"))
        let editor = try NativeLocalWriteBinding.bindLegacy(host: host, token: token, name: "continued.kdbx", sourceID: identity, vaultAccess: access, vault: grant, recoveryAccess: workspace.recoveryAccess, recovery: workspace.recovery)
        let item = try entry(host, token)
        let fields = try JSONSerialization.data(withJSONObject: [["name": "Title", "value": "SYNTHETIC_COPY_CONTINUED", "protected": NSNull()]])
        try editor.edit(entry: item, fields: fields)
        try editor.save()
        try check(try editor.state().revision == 1)
        let continued = try Data(contentsOf: root.appendingPathComponent("continued.kdbx"))
        try check(continued != copied)
        let verifySource = try source(host, continued)
        let verifyToken = try NativeLocalWriteBinding.unlockSource(host: host, source: verifySource, password: p, keyfile: k)
        try check(try entry(host, verifyToken) == item)
        var fieldBuffer = [UInt8](repeating: 0, count: 65536), fieldCount = 0
        let entryBytes = Array(item.utf8), fieldName = Array("Title".utf8)
        let fieldCode = entryBytes.withUnsafeBufferPointer { entry in fieldName.withUnsafeBufferPointer { name in fieldBuffer.withUnsafeMutableBufferPointer { bytes in
            kl_entry_field(host, verifyToken, entry.baseAddress, entry.count, name.baseAddress, name.count, bytes.baseAddress, bytes.count, &fieldCount)
        } } }
        try check(fieldCode == KL_OK)
        let field = try JSONSerialization.jsonObject(with: Data(fieldBuffer.prefix(fieldCount))) as? [String: Any]
        try check(field?["value"] as? String == "SYNTHETIC_COPY_CONTINUED")
        _ = fieldBuffer.withUnsafeMutableBytes { $0.initializeMemory(as: UInt8.self, repeating: 0) }
        let pending = try NativeUpgradeCopyBinding.prepare(host: host, source: sourceID, name: "late.kdbx", password: p, keyfile: k, access: access, capability: grant)
        try check(try pending.state() == 0)
        try check(kl_host_lock_all(host) == KL_OK)
        do { try pending.create(); throw Failed.invariant(#line) } catch is NativeCoreFailure {}
        try check(!FileManager.default.fileExists(atPath: root.appendingPathComponent("late.kdbx").path))
        try check(try Data(contentsOf: root.appendingPathComponent("input.kdbx")) == original)
        print("PASS: formal copy ABI1, credential reauthentication, production scope/regrant, qualified continued edit/save and lock revocation")
    }
}
