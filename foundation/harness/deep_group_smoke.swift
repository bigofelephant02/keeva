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
        catch Failed.invariant(let line) { FileHandle.standardError.write(Data("DEEP_INVARIANT_\(line)\n".utf8)); exit(1) }
        catch let failure as NativeCoreFailure { FileHandle.standardError.write(Data("DEEP_CORE_\(failure.status)\n".utf8)); exit(1) }
        catch { FileHandle.standardError.write(Data("DEEP_PLATFORM_FAILURE\n".utf8)); exit(1) }
    }
    static func run() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try check(try String(contentsOf: root.appendingPathComponent(".keeplune-interop-fixture"), encoding: .utf8) == "synthetic-only-v1\n")
        let password = Data("fixture-only".utf8)
        let original = try Data(contentsOf: root.appendingPathComponent("input.kdbx"))
        try original.write(to: root.appendingPathComponent("rust.kdbx"), options: .withoutOverwriting)
        var host: UInt64 = 0
        try check(kl_host_create(&host) == KL_OK)
        defer { _ = kl_host_destroy(host) }
        let sourceID = try source(host, original)
        let access = NativeWriteDirectoryAccess(backend: Scope(root))
        defer { access.shutdown() }
        let grant = try access.openBookmark(try DirectoryWriteBookmark.restore(Data("keeplune-directory-write-v1\0deep-group-synthetic".utf8)))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("private"), withIntermediateDirectories: false)
        let workspace = try NativeRecoveryWorkspace.open(applicationSupport: root.appendingPathComponent("private"), applicationIdentifier: "dev.keeplune.deep-group-probe")
        let identity = try workspace.sourceIdentity(forVaultAt: root.appendingPathComponent("rust.kdbx"))
        let token = try NativeLocalWriteBinding.unlockSource(host: host, source: sourceID, password: password, keyfile: nil)
        let binding = try NativeLocalWriteBinding.bindLegacy(host: host, token: token, name: "rust.kdbx", sourceID: identity, vaultAccess: access, vault: grant, recoveryAccess: workspace.recoveryAccess, recovery: workspace.recovery)
        let projected = try groups(host, token)
        guard let deepest = projected.max(by: { (($0["depth"] as? Int) ?? 0) < (($1["depth"] as? Int) ?? 0) }),
              let id = deepest["id"] as? String, (deepest["depth"] as? Int) == 80,
              let duplicate = projected.first(where: { ($0["depth"] as? Int) == 40 }),
              let duplicateName = duplicate["name"] as? String else { throw Failed.invariant(#line) }
        do {
            try binding.mutate(try JSONSerialization.data(withJSONObject: [
                "kind": "rename_group", "id": id, "name": duplicateName,
                "tags": ["unsupported-tag"],
            ]))
            throw Failed.invariant(#line)
        } catch let failure as NativeCoreFailure {
            try check(failure.status == KL_INVALID_ARGUMENT)
        }
        try binding.mutate(try JSONSerialization.data(withJSONObject: [
            "kind": "rename_group", "id": id, "name": duplicateName,
        ]))
        let renamed = try groups(host, token)
        let duplicates = renamed.filter { $0["name"] as? String == duplicateName }
        try check(duplicates.count == 2)
        try check(Set(duplicates.compactMap { $0["path"] as? String }).count == 2)
        try binding.mutate(try JSONSerialization.data(withJSONObject: [
            "kind": "create_group", "parent": NSNull(), "name": "SYNTHETIC_GROUP_CLOSURE_DEST",
        ]))
        let created = try groups(host, token)
        guard let destination = created.first(where: { $0["name"] as? String == "SYNTHETIC_GROUP_CLOSURE_DEST" })?["id"] as? String else {
            throw Failed.invariant(#line)
        }
        try binding.mutate(try JSONSerialization.data(withJSONObject: [
            "kind": "move_group", "id": id, "parent": destination,
        ]))
        try binding.mutate(try JSONSerialization.data(withJSONObject: ["kind": "trash_group", "id": id]))
        try binding.mutate(try JSONSerialization.data(withJSONObject: ["kind": "restore_group", "id": id]))
        let final = try groups(host, token)
        guard let moved = final.first(where: { $0["id"] as? String == id }) else { throw Failed.invariant(#line) }
        try check(moved["parent"] as? String == destination)
        try check((moved["path"] as? String)?.hasSuffix("/\(duplicateName)") == true)
        try binding.save()
        try check(try Data(contentsOf: root.appendingPathComponent("input.kdbx")) == original)
        try check(try Data(contentsOf: root.appendingPathComponent("rust.kdbx")) != original)
        print("PASS: formal Native deep-group rename/move/trash/restore with duplicate paths and four-mode save")
    }
}
