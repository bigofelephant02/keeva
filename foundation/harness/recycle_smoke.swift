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
        catch Failed.invariant(let line) { FileHandle.standardError.write(Data("RECYCLE_INVARIANT_\(line)\n".utf8)); exit(1) }
        catch let failure as NativeCoreFailure { FileHandle.standardError.write(Data("RECYCLE_CORE_\(failure.status)\n".utf8)); exit(1) }
        catch { FileHandle.standardError.write(Data("RECYCLE_PLATFORM_FAILURE\n".utf8)); exit(1) }
    }
    static func run() throws {
        try check(CommandLine.arguments.count == 3 || CommandLine.arguments.count == 4)
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try check(try String(contentsOf: root.appendingPathComponent(".keeplune-interop-fixture"), encoding: .utf8) == "synthetic-only-v1\n")
        let mode = CommandLine.arguments[2]
        try check(["password", "combo", "keyfile", "empty-combo"].contains(mode))
        let disabledScenario = CommandLine.arguments.count == 4 ? CommandLine.arguments[3] : nil
        if let disabledScenario { try check(["entry", "group", "ancestor"].contains(disabledScenario)) }
        let p: Data? = mode == "keyfile" ? nil : Data((mode == "empty-combo" ? "" : "fixture-only").utf8)
        let k: Data? = mode == "password" ? nil : Data(repeating: 7, count: 32)
        let original = try Data(contentsOf: root.appendingPathComponent("input.kdbx"))
        let vault = root.appendingPathComponent("rust.kdbx")
        try original.write(to: vault, options: .withoutOverwriting)
        var host: UInt64 = 0
        try check(kl_host_create(&host) == KL_OK)
        defer { _ = kl_host_destroy(host) }
        let sourceID = try source(host, original)
        let access = NativeWriteDirectoryAccess(backend: Scope(root))
        defer { access.shutdown() }
        let grant = try access.openBookmark(try DirectoryWriteBookmark.restore(Data("keeplune-directory-write-v1\0recycle-synthetic".utf8)))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("private"), withIntermediateDirectories: false)
        let workspace = try NativeRecoveryWorkspace.open(applicationSupport: root.appendingPathComponent("private"), applicationIdentifier: "dev.keeplune.recycle-probe")
        let identity = try workspace.sourceIdentity(forVaultAt: vault)
        var token = try NativeLocalWriteBinding.unlockSource(host: host, source: sourceID, password: p, keyfile: k)
        var binding = try NativeLocalWriteBinding(host: host, token: token, name: "rust.kdbx", sourceID: identity, vaultAccess: access, vault: grant, recoveryAccess: workspace.recoveryAccess, recovery: workspace.recovery)
        guard let nested = try groups(host, token).first(where: { $0["name"] as? String == "Nested 合成" }), let groupID = nested["id"] as? String else { throw Failed.invariant(#line) }
        var buffer = [UInt8](repeating: 0, count: 65536), count = 0
        let groupBytes = Array(groupID.utf8)
        try check(groupBytes.withUnsafeBufferPointer { g in buffer.withUnsafeMutableBufferPointer { kl_group_entries_page(host, token, g.baseAddress, g.count, 0, 100, $0.baseAddress, $0.count, &count) } } == KL_OK)
        let page = try JSONSerialization.jsonObject(with: Data(buffer.prefix(count))) as? [String:Any]
        guard let entryID = (page?["entries"] as? [[String:Any]])?.first?["id"] as? String else { throw Failed.invariant(#line) }
        func mutate(_ kind: String, _ id: String? = nil) throws {
            var command: [String:Any] = ["kind":kind]
            if let id { command["id"] = id }
            try binding.mutate(try JSONSerialization.data(withJSONObject: command))
        }
        func save(_ phase: Int) throws {
            try binding.save()
            let encrypted = try Data(contentsOf: vault)
            let prefix = disabledScenario == nil ? "recycle" : "disabled"
            try encrypted.write(to: root.appendingPathComponent("\(prefix)-\(phase).kdbx"), options: .withoutOverwriting)
            try check(try Data(contentsOf: root.appendingPathComponent("input.kdbx")) == original)
        }
        if let disabledScenario {
            let policyCommand: [String: Any] = [
                "kind": "edit_metadata", "revision": try binding.state().revision,
                "recycle_bin_enabled": false,
            ]
            let policy = try JSONSerialization.data(withJSONObject: policyCommand)
            try binding.mutate(policy)
            try check(try Data(contentsOf: vault) == original)
            try save(1)
            try check(binding.state().revision == 1 && binding.state().phase == 0)
            let disabled = try Data(contentsOf: vault)
            if disabledScenario == "ancestor" {
                let tree = try groups(host, token)
                guard let ancestor = tree.first(where: { $0["name"] as? String == "Synthetic recycle ancestor" })?["id"] as? String,
                      let recycle = tree.first(where: { $0["recycle_bin"] as? Bool == true })?["id"] as? String,
                      let rootID = tree.first(where: { $0["depth"] as? Int == 0 })?["id"] as? String else { throw Failed.invariant(#line) }
                for (kind, id) in [("trash_group", ancestor), ("delete_group", ancestor), ("delete_group", recycle), ("delete_group", rootID), ("trash_entry", entryID)] {
                    do { try mutate(kind, id); throw Failed.invariant(#line) }
                    catch let failure as NativeCoreFailure { try check(failure.status == KL_INVALID_ARGUMENT) }
                    try check(binding.state().revision == 1 && binding.state().phase == 0)
                    try check(try Data(contentsOf: vault) == disabled)
                }
                try disabled.write(to: root.appendingPathComponent("disabled-2.kdbx"), options: .withoutOverwriting)
            } else {
                let kind = disabledScenario == "entry" ? "delete_entry" : "delete_group"
                let id = disabledScenario == "entry" ? entryID : groupID
                let command = try JSONSerialization.data(withJSONObject: ["kind": kind, "id": id])
                // The platform UI completes the real snapshot. This headless
                // semantic probe verifies the same shared risk classification.
                try check(NativeMutationRisk.requiresSnapshot(command))
                try binding.mutate(command)
                try check(try Data(contentsOf: vault) == disabled)
                try save(2)
                try check(binding.state().revision == 2 && binding.state().phase == 0)
            }
            try check(try Data(contentsOf: root.appendingPathComponent("input.kdbx")) == original)
            print("PASS: disabled-policy metadata and explicit deletion/refusal snapshots")
            return
        }
        do { try mutate("delete_entry", entryID); throw Failed.invariant(#line) } catch is NativeCoreFailure {}
        try mutate("trash_entry", entryID); try save(1)
        try mutate("restore_entry", entryID); try save(2)
        let beforeTrash = try Data(contentsOf: vault)
        try mutate("trash_group", groupID)
        try check(try Data(contentsOf: vault) == beforeTrash)
        try check(kl_host_lock_all(host) == KL_OK)
        let fresh = try source(host, beforeTrash)
        let restored = try NativeLocalWriteBinding.restore(host: host, source: fresh, name: "rust.kdbx", sourceID: identity, password: p, keyfile: k, vaultAccess: access, vault: grant, recoveryAccess: workspace.recoveryAccess, recovery: workspace.recovery)
        binding = restored.0; token = restored.1
        try check(try groups(host, token).contains(where: { $0["id"] as? String == groupID && $0["recycled"] as? Bool == true }))
        try save(3)
        try mutate("restore_group", groupID); try save(4)
        try mutate("trash_entry", entryID); try mutate("trash_group", groupID); try mutate("delete_group", groupID); try save(5)
        try mutate("restore_entry", entryID); try save(6)
        try mutate("trash_entry", entryID); try mutate("delete_entry", entryID); try save(7)
        try mutate("empty_recycle_bin"); try save(8)
        try check(try groups(host, token).count == 2)
        print("PASS: eight formal recycle/restore/permanent-delete snapshots and encrypted recovery")
    }
}
