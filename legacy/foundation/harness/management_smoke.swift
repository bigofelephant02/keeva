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
        catch Failed.invariant(let line) { FileHandle.standardError.write(Data("MANAGEMENT_INVARIANT_\(line)\n".utf8)); exit(1) }
        catch let failure as NativeCoreFailure { FileHandle.standardError.write(Data("MANAGEMENT_CORE_\(failure.status)\n".utf8)); exit(1) }
        catch { FileHandle.standardError.write(Data("MANAGEMENT_PLATFORM_FAILURE\n".utf8)); exit(1) }
    }
    static func run() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try check(try String(contentsOf: root.appendingPathComponent(".keeplune-interop-fixture"), encoding: .utf8) == "synthetic-only-v1\n")
        let mode = CommandLine.arguments[2]
        try check(["password", "combo", "keyfile", "empty-combo"].contains(mode))
        let p: Data? = mode == "keyfile" ? nil : Data((mode == "empty-combo" ? "" : "fixture-only").utf8)
        let k: Data? = mode == "password" ? nil : Data(repeating: 7, count: 32)
        let original = try Data(contentsOf: root.appendingPathComponent("input.kdbx"))
        try original.write(to: root.appendingPathComponent("rust.kdbx"), options: .withoutOverwriting)
        var host: UInt64 = 0
        try check(kl_host_create(&host) == KL_OK)
        defer { _ = kl_host_destroy(host) }
        let sourceID = try source(host, original)
        let access = NativeWriteDirectoryAccess(backend: Scope(root))
        defer { access.shutdown() }
        let grant = try access.openBookmark(try DirectoryWriteBookmark.restore(Data("keeplune-directory-write-v1\0management-synthetic".utf8)))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("private"), withIntermediateDirectories: false)
        let workspace = try NativeRecoveryWorkspace.open(applicationSupport: root.appendingPathComponent("private"), applicationIdentifier: "dev.keeplune.management-probe")
        let identity = try workspace.sourceIdentity(forVaultAt: root.appendingPathComponent("rust.kdbx"))
        let moving = CommandLine.arguments.count > 3 && CommandLine.arguments[3] == "movement"
        let withAttachments = CommandLine.arguments.count > 3 && CommandLine.arguments[3] == "attachments"
        let token = try NativeLocalWriteBinding.unlockSource(host: host, source: sourceID, password: p, keyfile: k)
        let binding = try NativeLocalWriteBinding.bindLegacy(host: host, token: token, name: "rust.kdbx", sourceID: identity, vaultAccess: access, vault: grant, recoveryAccess: workspace.recoveryAccess, recovery: workspace.recovery)
        let movedEntry = moving ? try entry(host, token) : nil
        try binding.mutate(try JSONSerialization.data(withJSONObject: ["kind": "create_group", "parent": NSNull(), "name": "SYNTHETIC_CREATED_GROUP"]))
        let projectedGroups = try groups(host, token)
        try check(projectedGroups.first?["has_children"] as? Bool == true)
        guard let group = projectedGroups.first(where: { $0["name"] as? String == "SYNTHETIC_CREATED_GROUP" }),
              let id = group["id"] as? String else { throw Failed.invariant(#line) }
        try check(group["has_children"] as? Bool == false)
        let fields: [[String: Any]] = [
            ["name":"Title", "value":"SYNTHETIC_CREATED_TITLE", "protected":false],
            ["name":"UserName", "value":"SYNTHETIC_CREATED_USERNAME", "protected":NSNull()],
            ["name":"Password", "value":"SYNTHETIC_CREATED_PASSWORD", "protected":false],
            ["name":"URL", "value":"https://synthetic.invalid/created", "protected":NSNull()],
            ["name":"Notes", "value":"合成新建\n第二行", "protected":NSNull()],
            ["name":"Synthetic created custom", "value":"SYNTHETIC_CREATED_CUSTOM", "protected":true]]
        let creation = try JSONSerialization.data(withJSONObject: ["kind":"create_entry", "group":id, "fields":fields, "tags":["synthetic-new-tag"]])
        let attachments = [NativeNewAttachment(name: "created.bin", data: Data([9, 0, 253])),
                           NativeNewAttachment(name: "empty.bin", data: Data())]
        if withAttachments {
            do {
                try binding.createEntry(Data("{\"kind\":\"empty_recycle_bin\"}".utf8), attachments: [])
                throw Failed.invariant(#line)
            } catch let failure as NativeCoreFailure {
                try check(failure.status == KL_INVALID_ARGUMENT)
            }
            do {
                try binding.createEntry(creation, attachments: [attachments[0], attachments[0]])
                throw Failed.invariant(#line)
            } catch let failure as NativeCoreFailure {
                try check(failure.status == KL_CONFLICT)
            }
            try check(try binding.state().revision == 1)
            try binding.createEntry(creation, attachments: attachments)
            try check(try binding.state().revision == 2)
        } else {
            try binding.mutate(creation)
        }
        try binding.mutate(try JSONSerialization.data(withJSONObject: ["kind":"rename_group", "id":id, "name":"SYNTHETIC_RENAMED_GROUP"]))
        if let movedEntry {
            guard let target = try groups(host, token).first(where: { $0["name"] as? String == "Nested 合成" }), let parent = target["id"] as? String else { throw Failed.invariant(#line) }
            try binding.mutate(try JSONSerialization.data(withJSONObject: ["kind":"move_entry", "id":movedEntry, "group":id]))
            try binding.mutate(try JSONSerialization.data(withJSONObject: ["kind":"move_group", "id":id, "parent":parent]))
        }
        try check(try binding.state().revision == (moving ? 5 : 3))
        var buffer = [UInt8](repeating: 0, count: 65536), count = 0
        let identifier = Array(id.utf8)
        try check(identifier.withUnsafeBufferPointer { g in buffer.withUnsafeMutableBufferPointer { kl_group_entries_page(host, token, g.baseAddress, g.count, 0, 100, $0.baseAddress, $0.count, &count) } } == KL_OK)
        let page = try JSONSerialization.jsonObject(with: Data(buffer.prefix(count))) as? [String:Any]
        try check(page?["total"] as? Int == (moving ? 2 : 1))
        try check(try Data(contentsOf: root.appendingPathComponent("rust.kdbx")) == original)
        try check(kl_host_lock_all(host) == KL_OK)
        if withAttachments {
            do {
                try binding.createEntry(creation, attachments: attachments)
                throw Failed.invariant(#line)
            } catch let failure as NativeCoreFailure {
                try check([UInt32(KL_INVALID_HANDLE), UInt32(KL_STALE_EPOCH), UInt32(KL_LOCKED)].contains(failure.status))
            }
        }
        let freshSource = try source(host, original)
        let (restored, freshToken) = try NativeLocalWriteBinding.restore(host: host, source: freshSource, name: "rust.kdbx", sourceID: identity, password: p, keyfile: k, vaultAccess: access, vault: grant, recoveryAccess: workspace.recoveryAccess, recovery: workspace.recovery)
        try check(try groups(host, freshToken).contains(where: { $0["id"] as? String == id && $0["name"] as? String == "SYNTHETIC_RENAMED_GROUP" }))
        try restored.save()
        try check(try Data(contentsOf: root.appendingPathComponent("input.kdbx")) == original)
        try check(try Data(contentsOf: root.appendingPathComponent("rust.kdbx")) != original)
        print("PASS: formal group/create/rename, entry creation, encrypted recovery, four-mode save and paged group query")
    }
}
