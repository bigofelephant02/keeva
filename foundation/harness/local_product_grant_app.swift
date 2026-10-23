// Internal synthetic App Sandbox acceptance only; never linked into Keeplune.
import AppKit
import Foundation
import Darwin
import CryptoKit
import KeepluneNative

private enum Failed: Error { case invariant(Int) }
private func check(_ condition: Bool, line: Int = #line) throws { if !condition { throw Failed.invariant(line) } }
private func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
private func directDenied(_ root: URL) -> Bool {
    let path = root.appendingPathComponent(".sandbox-negative").path
    let fd = Darwin.open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
    if fd >= 0 { Darwin.close(fd); _ = unlink(path); return false }
    return errno == EACCES || errno == EPERM
}
private func entry(_ host: UInt64, _ token: KlSessionToken) throws -> String {
    var bytes = [UInt8](repeating: 0, count: 64 * 1024), length = 0
    let status = bytes.withUnsafeMutableBufferPointer { kl_entries_page(host, token, 0, 1, $0.baseAddress, $0.count, &length) }
    try check(status == KL_OK)
    let object = try JSONSerialization.jsonObject(with: Data(bytes.prefix(length))) as? [String: Any]
    guard let rows = object?["entries"] as? [[String: Any]], let id = rows.first?["id"] as? String else { throw Failed.invariant(#line) }
    return id
}
private func title(_ host: UInt64, _ token: KlSessionToken, _ id: String) throws -> String {
    var bytes = [UInt8](repeating: 0, count: 64 * 1024), length = 0
    defer { _ = bytes.withUnsafeMutableBytes { $0.initializeMemory(as: UInt8.self, repeating: 0) } }
    let identity = Array(id.utf8), field = Array("Title".utf8)
    let status = identity.withUnsafeBufferPointer { id in field.withUnsafeBufferPointer { name in bytes.withUnsafeMutableBufferPointer {
        kl_entry_field(host, token, id.baseAddress, id.count, name.baseAddress, name.count, $0.baseAddress, $0.count, &length)
    } } }
    try check(status == KL_OK)
    guard let object = try JSONSerialization.jsonObject(with: Data(bytes.prefix(length))) as? [String: Any], let value = object["value"] as? String else { throw Failed.invariant(#line) }
    return value
}
private func exercise(root: URL, phase: String, pinnedDigest: String) throws {
    let workspace = try NativeRecoveryWorkspace.openForCurrentApplication(), file = root.appendingPathComponent("vault.kdbx")
    let identity = try workspace.sourceIdentity(forVaultAt: file)
    let location = try workspace.location(sourceID: identity)
    try check(location != nil)
    guard let directoryBookmark = location?.location.writeDirectoryBookmark else { throw Failed.invariant(#line) }
    let writes = NativeWriteDirectoryAccess(), reads = NativeFileAccess()
    defer { writes.shutdown(); reads.shutdown() }
    let write = try writes.openBookmark(DirectoryWriteBookmark.restore(directoryBookmark))
    let read = try reads.openBookmark(location!.location.readBookmark)
    let before = try reads.read(read).bytes
    try check(digest(before) == pinnedDigest)
    var host: UInt64 = 0
    try check(kl_host_create(&host) == KL_OK)
    defer { _ = kl_host_destroy(host) }
    let source = try NativeReadSourceBinding(host: host, access: reads, capability: read)
    try source.refresh()
    let password = Data("fixture-only".utf8)
    if phase == "select" {
        var token = KlSessionToken()
        let code = password.withUnsafeBytes {
            kl_local_source_unlock(host, source.source, $0.bindMemory(to: UInt8.self).baseAddress, $0.count, nil, 0, UInt32(KL_CREDENTIAL_PASSWORD), &token)
        }
        try check(code == KL_OK)
        let binding = try NativeLocalWriteBinding(host: host, token: token, name: "vault.kdbx", sourceID: identity,
            vaultAccess: writes, vault: write, recoveryAccess: workspace.recoveryAccess, recovery: workspace.recovery)
        let fields = try JSONSerialization.data(withJSONObject: [["name":"Title", "value":"synthetic-cold-recovery", "protected":NSNull()]])
        try binding.edit(entry: entry(host, token), fields: fields)
        try check(binding.state().phase == 1 && reads.read(read).bytes == before)
        try check(kl_host_lock_all(host) == KL_OK)
        return // Draft and mapping must outlive the entire process.
    }
    let (restored, token) = try NativeLocalWriteBinding.restore(host: host, source: source.source, name: "vault.kdbx", sourceID: identity,
        password: password, keyfile: nil, vaultAccess: writes, vault: write, recoveryAccess: workspace.recoveryAccess, recovery: workspace.recovery)
    try check(restored.state().phase == 1 && title(host, token, entry(host, token)) == "synthetic-cold-recovery")
    try restored.save()
    try check(restored.state().phase == 0)
    let saved = try reads.read(read).bytes
    try check(saved != before)
    // Reopening uses a separate host/source. Refreshing the writer's own source
    // intentionally invalidates its session and cannot precede reauthorization.
    var readHost: UInt64 = 0
    try check(kl_host_create(&readHost) == KL_OK)
    defer { _ = kl_host_destroy(readHost) }
    let reopenedSource = try NativeReadSourceBinding(host: readHost, access: reads, capability: read)
    try reopenedSource.refresh()
    let reader = try reopenedSource.unlock(password: password)
    try check(title(readHost, reader, entry(readHost, reader)) == "synthetic-cold-recovery")
    // Actual scope revocation propagates synchronously to the live Core binding.
    writes.revoke(write)
    let fresh = try writes.openBookmark(DirectoryWriteBookmark.restore(directoryBookmark))
    let rebound = try restored.reauthorized(vaultAccess: writes, vault: fresh,
        recoveryAccess: workspace.recoveryAccess, recovery: workspace.recovery)
    try check(rebound.state().phase == 0)
    let fields = try JSONSerialization.data(withJSONObject: [["name":"Title", "value":"synthetic-explicit-discard", "protected":NSNull()]])
    try rebound.edit(entry: entry(host, token), fields: fields)
    let observation = try NativeLocalWriteBinding.inspectRecovery(sourceID: identity, observed: saved,
        access: workspace.recoveryAccess, capability: workspace.recovery)
    try check(observation.disposition == 1 && kl_host_lock_all(host) == KL_OK)
    try NativeLocalWriteBinding.retireRecovery(observation, access: workspace.recoveryAccess, capability: workspace.recovery)
    try NativeLocalWriteBinding.retireRecovery(observation, access: workspace.recoveryAccess, capability: workspace.recovery)
    let absent = try NativeLocalWriteBinding.inspectRecovery(sourceID: identity, observed: saved,
        access: workspace.recoveryAccess, capability: workspace.recovery)
    try check(absent.disposition == 0 && reads.read(read).bytes == saved)
}

@MainActor
private final class Delegate: NSObject, NSApplicationDelegate {
    private var report: URL?
    private var phase = "unknown"
    private func finish(_ passed: Bool, failureLine: Int? = nil, status: UInt32? = nil) {
        var value: [String: Any] = ["phase":phase, "passed":passed, "synthetic_only":true,
            "formal_native_and_production_swift":passed, "outside_write_denied_before_scope":passed,
            "private_container_and_persistent_source":passed, "cold_draft_reauthentication_and_save":phase == "restore" && passed,
            "explicit_retirement_preserves_original":phase == "restore" && passed]
        if let failureLine { value["failure_line"] = failureLine }
        if let status { value["native_failure_status"] = status }
        if let report, let bytes = try? JSONSerialization.data(withJSONObject: value, options: .sortedKeys) {
            try? bytes.write(to: report, options: .atomic)
        }
        NSApplication.shared.terminate(nil)
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let arguments = CommandLine.arguments
            try check(arguments.count == 5 && ["select","restore"].contains(arguments[1]) && UUID(uuidString: arguments[3]) != nil && arguments[4].count == 64)
            phase = arguments[1]
            let expected = URL(fileURLWithPath: arguments[2], isDirectory: true).standardizedFileURL
            let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            report = support.appendingPathComponent(arguments[3] + "-" + phase + ".json")
            try check(directDenied(expected))
            if phase == "select" {
                let panel = NSOpenPanel()
                panel.title = "Keeplune 独立合成保存验证"
                panel.message = "仅选择本次新建的合成目录。此窗口不属于 Keeplune 产品。"
                panel.prompt = "授权合成目录"
                panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false; panel.directoryURL = expected
                NSApplication.shared.activate(ignoringOtherApps: true)
                try check(panel.runModal() == .OK && panel.url?.standardizedFileURL == expected)
                let write = try DirectoryWriteBookmark.forSelectedDirectory(expected)
                let access = NativeWriteDirectoryAccess(); defer { access.shutdown() }
                let capability = try access.openBookmark(write)
                let file = expected.appendingPathComponent("vault.kdbx")
                let read = try access.withDirectory(capability) { _ in try SecurityScopedBookmarks.bookmarkForReadSelection(file) }
                let workspace = try NativeRecoveryWorkspace.openForCurrentApplication()
                let identity = try workspace.sourceIdentity(forVaultAt: file)
                try check(workspace.location(sourceID: identity) == nil)
                try workspace.rememberSelection(.init(sourceID: identity, filename: "vault.kdbx", readBookmark: read,
                    writeDirectoryBookmark: write.storedData(), lastOpened: Date()), replacing: nil)
            }
            let selectedPhase = phase, original = arguments[4]
            DispatchQueue.global().async {
                var passed = false, failureLine: Int?, status: UInt32?
                do { try exercise(root: expected, phase: selectedPhase, pinnedDigest: original); passed = true }
                catch Failed.invariant(let line) { failureLine = line }
                catch let failure as NativeCoreFailure { status = failure.status }
                catch {}
                let outcome = passed, line = failureLine, code = status
                DispatchQueue.main.async { self.finish(outcome, failureLine: line, status: code) }
            }
        } catch { finish(false) }
    }
}
@main
struct LocalProductGrantApplication {
    static func main() {
        let application = NSApplication.shared, delegate = Delegate()
        application.delegate = delegate; application.setActivationPolicy(.regular); application.run()
        withExtendedLifetime(delegate) {}
    }
}
