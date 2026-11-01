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
private func json(_ host: UInt64, _ token: KlSessionToken, _ call: (UnsafeMutablePointer<UInt8>?, Int, UnsafeMutablePointer<Int>?) -> UInt32) throws -> [String: Any] {
    var buffer = [UInt8](repeating: 0, count: 2 * 1024 * 1024), count = 0
    try check(call(&buffer, buffer.count, &count) == KL_OK)
    guard let value = try JSONSerialization.jsonObject(with: Data(buffer.prefix(count))) as? [String: Any] else { throw Failed.invariant(#line) }
    return value
}
@main struct Probe {
    static func main() {
        do { try run() }
        catch Failed.invariant(let line) { FileHandle.standardError.write(Data("BATCH_INVARIANT_\(line)\n".utf8)); exit(1) }
        catch let failure as NativeCoreFailure { FileHandle.standardError.write(Data("BATCH_CORE_\(failure.status)\n".utf8)); exit(1) }
        catch { FileHandle.standardError.write(Data("BATCH_PLATFORM_FAILURE\n".utf8)); exit(1) }
    }
    static func run() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try check(try String(contentsOf: root.appendingPathComponent(".keeplune-interop-fixture"), encoding: .utf8) == "synthetic-only-v1\n")
        let current = try Data(contentsOf: root.appendingPathComponent("input.kdbx"))
        try current.write(to: root.appendingPathComponent("rust.kdbx"), options: .withoutOverwriting)
        var host: UInt64 = 0
        try check(kl_host_create(&host) == KL_OK)
        defer { _ = kl_host_destroy(host) }
        let sourceID = try source(host, current)
        let access = NativeWriteDirectoryAccess(backend: Scope(root))
        defer { access.shutdown() }
        let grant = try access.openBookmark(try DirectoryWriteBookmark.restore(Data("keeplune-directory-write-v1\0batch-synthetic".utf8)))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("private"), withIntermediateDirectories: false)
        let workspace = try NativeRecoveryWorkspace.open(applicationSupport: root.appendingPathComponent("private"), applicationIdentifier: "dev.keeplune.batch-probe")
        let identity = try workspace.sourceIdentity(forVaultAt: root.appendingPathComponent("rust.kdbx"))
        let token = try NativeLocalWriteBinding.unlockSource(host: host, source: sourceID, password: Data("fixture-only".utf8), keyfile: nil)
        let binding = try NativeLocalWriteBinding.bindLegacy(host: host, token: token, name: "rust.kdbx", sourceID: identity,
                                                  vaultAccess: access, vault: grant,
                                                  recoveryAccess: workspace.recoveryAccess, recovery: workspace.recovery)
        let page = try json(host, token) { kl_entries_page(host, token, 0, 100, $0, $1, $2) }
        guard let entries = page["entries"] as? [[String: Any]], entries.count >= 2 else { throw Failed.invariant(#line) }
        let ids = entries.prefix(2).compactMap { $0["id"] as? String }
        try check(ids.count == 2)
        let mode = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "recycle"
        try check(["recycle", "move", "tags", "remove-tags", "copy"].contains(mode))
        if mode == "remove-tags" {
            let seeded = ids.map { ["kind": "add_tags", "id": $0, "tags": ["alpha", "beta"]] }
            try binding.mutate(try JSONSerialization.data(withJSONObject: ["kind": "batch", "operations": seeded]))
        }
        if mode == "move" {
            try binding.mutate(try JSONSerialization.data(withJSONObject: [
                "kind": "create_group", "parent": NSNull(), "name": "BATCH_DEST",
            ]))
        }
        let groups = try json(host, token) { kl_groups_page(host, token, 0, 100, $0, $1, $2) }
        guard let allGroups = groups["groups"] as? [[String: Any]] else { throw Failed.invariant(#line) }
        let operations: [[String: Any]]
        if mode == "copy" {
            operations = ids.map { ["kind": "copy_entry", "id": $0] }
        } else if mode == "remove-tags" {
            operations = ids.map { ["kind": "remove_tags", "id": $0, "tags": ["alpha"]] }
        } else if mode == "tags" {
            operations = ids.map { ["kind": "add_tags", "id": $0, "tags": ["alpha", "beta"]] }
        } else if mode == "move" {
            guard let destination = allGroups.first(where: { $0["name"] as? String == "BATCH_DEST" })?["id"] as? String else {
                throw Failed.invariant(#line)
            }
            operations = ids.map { ["kind": "move_entry", "id": $0, "group": destination] }
        } else {
            operations = ids.map { ["kind": "trash_entry", "id": $0] }
        }
        let input = try JSONSerialization.data(withJSONObject: ["kind": "batch", "operations": operations])
        try binding.mutate(input)
        if mode != "tags" && mode != "remove-tags" && mode != "copy" {
            let groupsAfter = try json(host, token) { kl_groups_page(host, token, 0, 100, $0, $1, $2) }
            guard let projected = groupsAfter["groups"] as? [[String: Any]] else { throw Failed.invariant(#line) }
            let targetID: String?
            if mode == "move" {
                targetID = projected.first(where: { $0["name"] as? String == "BATCH_DEST" })?["id"] as? String
            } else {
                targetID = projected.first(where: { $0["recycle_bin"] as? Bool == true })?["id"] as? String
            }
            guard let targetID else { throw Failed.invariant(#line) }
            let targetBytes = Array(targetID.utf8)
            var pageBuffer = [UInt8](repeating: 0, count: 2 * 1024 * 1024)
            var pageLength = 0
            let pageStatus = targetBytes.withUnsafeBufferPointer { group in
                kl_group_entries_page(host, token, group.baseAddress, group.count, 0, 100,
                                      &pageBuffer, pageBuffer.count, &pageLength)
            }
            try check(pageStatus == KL_OK)
            let page2 = try JSONSerialization.jsonObject(with: Data(pageBuffer.prefix(pageLength))) as? [String: Any]
            try check(page2?["total"] as? Int == 2)
        }
        if mode == "copy" {
            let copied = try json(host, token) { kl_entries_page(host, token, 0, 100, $0, $1, $2) }
            let all = copied["entries"] as? [[String: Any]] ?? []
            try check(all.count == 4)
            try check(Set(all.compactMap { $0["id"] as? String }).count == 4)
        }
        try binding.save()
        print("PASS: batch command applied to two entries and published one save")
    }
}
