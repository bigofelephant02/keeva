import Foundation
import Darwin
import KeepluneNative

private enum Failed: Error { case invariant(Int) }
private func check(_ value: Bool, line: Int = #line) throws { if !value { throw Failed.invariant(line) } }
private final class Scope: DirectoryWriteScopeBackend, @unchecked Sendable {
    let url: URL
    init(_ url: URL) { self.url = url }
    func resolveWrite(_ data: Data) throws -> (url: URL, stale: Bool) { (url, false) }
    func startWrite(_ url: URL) -> Bool { true }
    func stopWrite(_ url: URL) {}
}
private func source(_ host: UInt64, _ encrypted: Data) throws -> UInt64 {
    var source: UInt64 = 0, version: UInt64 = 0, ticket = KlSourceReadTicket()
    try check(kl_source_create(host, &source) == KL_OK)
    try check(kl_source_read_begin(host, source, &ticket) == KL_OK)
    try check(encrypted.withUnsafeBytes { kl_source_read_publish(host, ticket, $0.bindMemory(to: UInt8.self).baseAddress, $0.count, &version) } == KL_OK)
    return source
}
@main struct Probe {
    static func main() {
        do { try run() }
        catch Failed.invariant(let line) { FileHandle.standardError.write(Data("CONFLICT_INVARIANT_\(line)\n".utf8)); exit(1) }
        catch let failure as NativeCoreFailure { FileHandle.standardError.write(Data("CONFLICT_CORE_\(failure.status)\n".utf8)); exit(1) }
        catch { FileHandle.standardError.write(Data("CONFLICT_PLATFORM_FAILURE\n".utf8)); exit(1) }
    }
    static func run() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try check(try String(contentsOf: root.appendingPathComponent(".keeplune-interop-fixture"), encoding: .utf8) == "synthetic-only-v1\n")
        let password = Data("fixture-only".utf8)
        let original = try Data(contentsOf: root.appendingPathComponent("input.kdbx"))
        let currentURL = root.appendingPathComponent("rust.kdbx")
        try original.write(to: currentURL, options: .withoutOverwriting)
        var host: UInt64 = 0
        try check(kl_host_create(&host) == KL_OK)
        defer { _ = kl_host_destroy(host) }
        let sourceID = try source(host, original)
        let access = NativeWriteDirectoryAccess(backend: Scope(root))
        defer { access.shutdown() }
        let grant = try access.openBookmark(try DirectoryWriteBookmark.restore(Data("keeplune-directory-write-v1\0conflict-synthetic".utf8)))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("private"), withIntermediateDirectories: false)
        let workspace = try NativeRecoveryWorkspace.open(applicationSupport: root.appendingPathComponent("private"), applicationIdentifier: "dev.keeplune.conflict-probe")
        let identity = try workspace.sourceIdentity(forVaultAt: currentURL)
        let token = try NativeLocalWriteBinding.unlockSource(host: host, source: sourceID, password: password, keyfile: nil)
        let binding = try NativeLocalWriteBinding.bindLegacy(host: host, token: token, name: "rust.kdbx", sourceID: identity,
                                                  vaultAccess: access, vault: grant,
                                                  recoveryAccess: workspace.recoveryAccess, recovery: workspace.recovery)
        try binding.mutate(try JSONSerialization.data(withJSONObject: ["kind": "create_group", "parent": NSNull(), "name": "CONFLICT_ONE"]))
        try binding.save()
        let afterFirstSave = try Data(contentsOf: currentURL)
        try check(afterFirstSave != original)
        let external = Data("external writer replaced this file\n".utf8)
        try external.write(to: currentURL)
        try binding.mutate(try JSONSerialization.data(withJSONObject: ["kind": "create_group", "parent": NSNull(), "name": "CONFLICT_TWO"]))
        var conflict = false
        do {
            try binding.save()
        } catch let failure as NativeCoreFailure {
            try check(failure.status == UInt32(KL_CONFLICT))
            conflict = true
        }
        try check(conflict)
        try check(try Data(contentsOf: currentURL) == external)
        try check(try Data(contentsOf: root.appendingPathComponent("input.kdbx")) == original)
        print("PASS: external file modification detected; save refused without overwriting external bytes")
    }
}
