// Internal synthetic APFS/Sandbox acceptance only. Never part of Keeplune.
import AppKit
import Foundation
import Darwin
import CryptoKit
import KeepluneNative

private enum Failed: Error { case invariant(Int) }
private func check(_ value: Bool, line: Int = #line) throws { if !value { throw Failed.invariant(line) } }
private func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
private struct Evidence: Sendable {
    var passed = false
    var stages: [String] = []
    var fillErrno: Int32?
    var saveStatus: UInt32?
    var failureLine: Int?
    var volumeBytes: UInt64 = 0
}
private func entry(_ host: UInt64, _ token: KlSessionToken) throws -> String {
    var bytes = [UInt8](repeating: 0, count: 65536), count = 0
    let code = bytes.withUnsafeMutableBufferPointer { kl_entries_page(host, token, 0, 1, $0.baseAddress, $0.count, &count) }
    try check(code == KL_OK)
    let object = try JSONSerialization.jsonObject(with: Data(bytes.prefix(count))) as? [String: Any]
    guard let entries = object?["entries"] as? [[String: Any]], let id = entries.first?["id"] as? String else { throw Failed.invariant(#line) }
    return id
}
private func fill(access: NativeWriteDirectoryAccess, grant: WriteDirectoryCapability, evidence: inout Evidence) throws {
    try access.withDirectory(grant) { lease in try lease.withDescriptor { directory in
        var info = statfs()
        try check(fstatfs(directory, &info) == 0)
        evidence.volumeBytes = UInt64(info.f_bsize) * info.f_blocks
        // This guard precedes filler creation: never fill a normal system disk.
        try check(evidence.volumeBytes > 0 && evidence.volumeBytes <= 96 * 1024 * 1024)
        let fd = openat(directory, ".keeplune-enospc-filler", O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        try check(fd >= 0)
        defer { close(fd) }
        let block = [UInt8](repeating: 0, count: 65536)
        var written = 0
        while written < 128 * 1024 * 1024 {
            let count = block.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
            if count < 0 {
                let observed = errno
                try check(observed == ENOSPC)
                evidence.fillErrno = observed
                break
            }
            try check(count > 0)
            written += count
        }
        try check(evidence.fillErrno == ENOSPC)
    } }
}
private func exercise(_ root: URL, pinned: String, evidence: inout Evidence) throws {
    let access = NativeWriteDirectoryAccess(), reads = NativeFileAccess()
    defer { access.shutdown(); reads.shutdown() }
    let bookmark = try DirectoryWriteBookmark.forSelectedDirectory(root)
    let grant = try access.openBookmark(bookmark)
    let file = root.appendingPathComponent("vault.kdbx")
    let readBookmark = try access.withDirectory(grant) { _ in try SecurityScopedBookmarks().issueBookmark(for: file, permission: .readOnly) }
    let read = try reads.openBookmark(readBookmark)
    let before = try reads.read(read).bytes
    try check(digest(before) == pinned && before.count > 15 * 1024 * 1024)
    let workspace = try NativeRecoveryWorkspace.openForCurrentApplication()
    let identity = try workspace.sourceIdentity(forVaultAt: file)
    var host: UInt64 = 0
    try check(kl_host_create(&host) == KL_OK)
    defer { _ = kl_host_destroy(host) }
    let source = try NativeReadSourceBinding(host: host, access: reads, capability: read)
    try source.refresh()
    let password = Data("fixture-only".utf8)
    let token = try NativeLocalWriteBinding.unlockSource(host: host, source: source.source, password: password, keyfile: nil)
    let binding = try NativeLocalWriteBinding.bindLegacy(host: host, token: token, name: "vault.kdbx", sourceID: identity,
        vaultAccess: access, vault: grant, recoveryAccess: workspace.recoveryAccess, recovery: workspace.recovery)
    let fields = try JSONSerialization.data(withJSONObject: [["name": "Title", "value": "synthetic-sandbox-enospc", "protected": NSNull()]])
    try binding.edit(entry: entry(host, token), fields: fields)
    try check(binding.state().phase == 1)
    evidence.stages.append("dirty_draft_accepted")
    try fill(access: access, grant: grant, evidence: &evidence)
    evidence.stages.append("selected_small_volume_full")
    do { try binding.save(); throw Failed.invariant(#line) }
    catch let failure as NativeCoreFailure { evidence.saveStatus = failure.status }
    guard let saveStatus = evidence.saveStatus else { throw Failed.invariant(#line) }
    try check(saveStatus != UInt32(KL_OK))
    try check(reads.read(read).bytes == before)
    let failed = try binding.state()
    try check(failed.revision != failed.saved_revision)
    evidence.stages.append("save_failed_source_and_dirty_preserved")
    try access.withDirectory(grant) { lease in try lease.withDescriptor { directory in
        try check(unlinkat(directory, ".keeplune-enospc-filler", 0) == 0)
        try check(fsync(directory) == 0)
    } }
    try binding.reconcile(using: access, capability: grant)
    try check(reads.read(read).bytes == before)
    evidence.stages.append("space_released_and_reconciled")
    try binding.save()
    try check(binding.state().phase == 0 && reads.read(read).bytes != before)
    var reader: UInt64 = 0
    try check(kl_host_create(&reader) == KL_OK)
    defer { _ = kl_host_destroy(reader) }
    let reopened = try NativeReadSourceBinding(host: reader, access: reads, capability: read)
    try reopened.refresh()
    _ = try reopened.unlock(password: password)
    evidence.stages.append("same_native_save_retry_and_reopen_passed")
}
@MainActor
private final class Delegate: NSObject, NSApplicationDelegate {
    private var probe: (Bool, Int32)?
    private var runID: String?
    private func finish(_ evidence: Evidence) {
        let report: [String: Any] = ["schema_version": 1, "run_id": runID as Any? ?? NSNull(),
            "passed": evidence.passed, "synthetic_only": true,
            "outside_write_denied_before_scope": probe.map { $0.0 as Any } ?? NSNull(),
            "negative_probe_errno": probe.map { Int($0.1) as Any } ?? NSNull(),
            "filler_errno": evidence.fillErrno.map { Int($0) as Any } ?? NSNull(),
            "native_save_failure_status": evidence.saveStatus.map { Int($0) as Any } ?? NSNull(),
            "volume_bytes": evidence.volumeBytes, "observations": evidence.stages,
            "failure_line": evidence.failureLine.map { $0 as Any } ?? NSNull()]
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]) {
            FileHandle.standardOutput.write(data); FileHandle.standardOutput.write(Data([10]))
        }
        NSApplication.shared.terminate(nil)
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let args = CommandLine.arguments
            try check(args.count == 4 && UUID(uuidString: args[2]) != nil && args[3].count == 64)
            runID = args[2]
            let root = URL(fileURLWithPath: args[1], isDirectory: true).standardizedFileURL
            let path = root.appendingPathComponent(".sandbox-negative").path
            let fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
            if fd >= 0 { close(fd); _ = unlink(path); probe = (false, 0) }
            else { let code = errno; probe = (code == EPERM || code == EACCES, code) }
            try check(probe?.0 == true)
            let panel = NSOpenPanel()
            panel.title = "Keeplune 内部空间耗尽验证"; panel.message = "仅选择本轮 64 MiB 合成测试卷。"
            panel.prompt = "授权合成测试卷"; panel.canChooseFiles = false; panel.canChooseDirectories = true
            panel.allowsMultipleSelection = false; panel.directoryURL = root
            NSApplication.shared.activate(ignoringOtherApps: true)
            try check(panel.runModal() == .OK && panel.url?.standardizedFileURL == root)
            let pinned = args[3]
            DispatchQueue.global().async {
                var evidence = Evidence()
                do { try exercise(root, pinned: pinned, evidence: &evidence); evidence.passed = true }
                catch Failed.invariant(let line) { evidence.failureLine = line }
                catch let failure as NativeCoreFailure { if evidence.saveStatus == nil { evidence.saveStatus = failure.status } }
                catch {}
                let observed = evidence
                DispatchQueue.main.async { self.finish(observed) }
            }
        } catch {
            var evidence = Evidence()
            if case Failed.invariant(let line) = error { evidence.failureLine = line }
            finish(evidence)
        }
    }
}
@main struct SandboxDiskFullApplication {
    static func main() {
        let app = NSApplication.shared, delegate = Delegate()
        app.delegate = delegate; app.setActivationPolicy(.regular); app.run()
        withExtendedLifetime(delegate) {}
    }
}
