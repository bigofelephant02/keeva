// Internal synthetic App Sandbox acceptance only; never linked into Keeplune.
import AppKit
import Foundation
import Darwin
import CryptoKit
import KeepluneNative
#if STORAGE_STAGE_PROBE
import KeepluneAcceptanceProbe
#endif

private enum Failed: Error { case invariant(Int) }
private func check(_ condition: Bool, line: Int = #line) throws { if !condition { throw Failed.invariant(line) } }
private func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
private func directProbe(_ root: URL) -> (denied: Bool, error: Int32) {
    let path = root.appendingPathComponent(".sandbox-negative").path
    let fd = Darwin.open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
    if fd >= 0 { Darwin.close(fd); _ = unlink(path); return (false, 0) }
    let observed = errno
    return (observed == EACCES || observed == EPERM, observed)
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
private func exercise(root: URL, phase: String, pinnedDigest: String, credentialMode: String, crashCheckpoint: (() -> Void)? = nil, saveStage: UInt32? = nil, saveCheckpoint: (() -> Void)? = nil, record: (String) -> Void) throws {
    let workspace = try NativeRecoveryWorkspace.openForCurrentApplication(), file = root.appendingPathComponent("vault.kdbx")
    record("private_workspace_opened")
    let identity = try workspace.sourceIdentity(forVaultAt: file)
    let location = try workspace.location(sourceID: identity)
    try check(location != nil)
    guard let directoryBookmark = location?.location.writeDirectoryBookmark else { throw Failed.invariant(#line) }
    let writes = NativeWriteDirectoryAccess(), reads = NativeFileAccess()
    defer { writes.shutdown(); reads.shutdown() }
    let write = try writes.openBookmark(DirectoryWriteBookmark.restore(directoryBookmark))
    let read: FileCapability
    if phase == "restore", saveStage != nil {
        let directory = try DirectoryWriteBookmark.restore(directoryBookmark)
        for unsafeName in ["../vault.kdbx", "synthetic-link.kdbx"] {
            do { _ = try directory.currentReadSelection(filename: unsafeName); throw Failed.invariant(#line) }
            catch FileAccessFailure.invalidGrant {}
        }
        if (saveStage ?? 0) >= 5 {
            let code = try writes.withDirectory(write) { lease in try withLocalDirectoryScope(lease) { scope in
                let name = Array("vault.kdbx".utf8)
                return name.withUnsafeBufferPointer { kl_local_file_recover(scope, $0.baseAddress, $0.count) }
            } }
            try check(code == KL_OK)
            record("namespace_recovered")
        }
        // Atomic publication replaces the file bookmarked before the crash.
        // Recreate the read selection only under the retained directory grant.
        let renewed = try workspace.recentReadSelection(sourceID: identity)
        try check(renewed.url.standardizedFileURL == file.standardizedFileURL)
        read = try reads.openBookmark(renewed.bookmark)
        let repeated = try workspace.recentReadSelection(sourceID: identity)
        try check(repeated.url == renewed.url && repeated.bookmark == renewed.bookmark)
        record("current_file_bookmark_renewed")
    } else {
        read = try reads.openBookmark(location!.location.readBookmark)
    }
    record("bookmarks_restored")
    let before = try reads.read(read).bytes
    try check((phase == "restore" && (saveStage ?? 0) >= 5) ? digest(before) != pinnedDigest : digest(before) == pinnedDigest)
    var host: UInt64 = 0
    try check(kl_host_create(&host) == KL_OK)
    defer { _ = kl_host_destroy(host) }
    let source = try NativeReadSourceBinding(host: host, access: reads, capability: read)
    try source.refresh()
    let password: Data? = credentialMode == "keyfile-only" ? nil :
        (credentialMode == "empty-combo" ? Data() : Data("fixture-only".utf8))
    let keyfile: Data? = credentialMode == "password" ? nil : try writes.withDirectory(write) { _ in
        let bytes = try Data(contentsOf: root.appendingPathComponent("vault.keyx"))
        try check(!bytes.isEmpty && bytes.count < 4096)
        return bytes
    }
    if phase == "select" {
        let token = try NativeLocalWriteBinding.unlockSource(host: host, source: source.source, password: password, keyfile: keyfile)
        let binding = try NativeLocalWriteBinding.bindLegacy(host: host, token: token, name: "vault.kdbx", sourceID: identity,
            vaultAccess: writes, vault: write, recoveryAccess: workspace.recoveryAccess, recovery: workspace.recovery)
        let fields = try JSONSerialization.data(withJSONObject: [["name":"Title", "value":"synthetic-cold-recovery", "protected":NSNull()]])
        try binding.edit(entry: entry(host, token), fields: fields)
        try check(binding.state().phase == 1 && reads.read(read).bytes == before)
        #if STORAGE_STAGE_PROBE
        if let saveStage, let saveCheckpoint {
            record("durable_draft_accepted")
            let checkpoint = StageCheckpoint(saveCheckpoint)
            try check(kl_acceptance_probe_abi_version() == 1)
            try check(kl_acceptance_probe_arm(saveStage, { raw, _ in
                Unmanaged<StageCheckpoint>.fromOpaque(raw!).takeUnretainedValue().fire()
            }, Unmanaged.passUnretained(checkpoint).toOpaque()) == KL_OK)
            defer { _ = kl_acceptance_probe_disarm(); withExtendedLifetime(checkpoint) {} }
            try binding.save()
            throw Failed.invariant(#line) // Must stop inside the synchronous callback.
        }
        #endif
        if let crashCheckpoint {
            record("durable_draft_checkpoint")
            crashCheckpoint()
            throw Failed.invariant(#line)
        }
        try check(kl_host_lock_all(host) == KL_OK)
        try check(reads.read(read).bytes == before)
        record("dirty_draft_written_locked")
        return // Draft and mapping must outlive the entire process.
    }
    if (saveStage ?? 0) >= 5 {
        // Already published: authenticate the current file before retiring the
        // exact encrypted draft. Never restore/reapply the former candidate.
        do {
            _ = try NativeLocalWriteBinding.unlockSource(host: host, source: source.source,
                password: credentialMode == "keyfile-only" ? nil : Data("fixture-wrong".utf8),
                keyfile: credentialMode == "keyfile-only" ? Data(repeating: 8, count: 32) : keyfile)
            throw Failed.invariant(#line)
        } catch let failure as NativeCoreFailure { try check(failure.status == UInt32(KL_AUTHENTICATION_FAILED)) }
        record("wrong_credentials_rejected")
        let token = try NativeLocalWriteBinding.unlockSource(host: host, source: source.source, password: password, keyfile: keyfile)
        try check(title(host, token, entry(host, token)) == "synthetic-cold-recovery")
        record("published_value_authenticated")
        let observation = try NativeLocalWriteBinding.inspectRecovery(sourceID: identity, observed: before,
            access: workspace.recoveryAccess, capability: workspace.recovery)
        try check(observation.disposition == 2)
        record("already_saved_draft_identified")
        let savedObservation = try NativeLocalWriteBinding.savedRecoveryObservation(sourceID: identity, observed: before,
            access: workspace.recoveryAccess, capability: workspace.recovery)
        try check(kl_host_lock_all(host) == KL_OK)
        do {
            try NativeLocalWriteBinding.retireSavedRecovery(savedObservation, expectedHash: Data(repeating: 0, count: 32),
                name: "vault.kdbx", reads: reads, read: read, writes: writes, vault: write,
                recoveryAccess: workspace.recoveryAccess, recovery: workspace.recovery)
            throw Failed.invariant(#line)
        } catch let failure as NativeCoreFailure { try check(failure.status == UInt32(KL_CONFLICT)) }
        try NativeLocalWriteBinding.retireSavedRecovery(savedObservation, expectedHash: Data(SHA256.hash(data: before)),
            name: "vault.kdbx", reads: reads, read: read, writes: writes, vault: write,
            recoveryAccess: workspace.recoveryAccess, recovery: workspace.recovery)
        try NativeLocalWriteBinding.retireRecovery(observation, access: workspace.recoveryAccess, capability: workspace.recovery)
        let absent = try NativeLocalWriteBinding.inspectRecovery(sourceID: identity, observed: before,
            access: workspace.recoveryAccess, capability: workspace.recovery)
        try check(absent.disposition == 0 && reads.read(read).bytes == before)
        record("published_draft_retired_without_rewrite")
        return
    }
    do {
        _ = try NativeLocalWriteBinding.restore(host: host, source: source.source, name: "vault.kdbx", sourceID: identity,
            password: credentialMode == "keyfile-only" ? nil : Data("fixture-wrong".utf8),
            keyfile: credentialMode == "keyfile-only" ? Data(repeating: 8, count: 32) : keyfile, vaultAccess: writes, vault: write,
            recoveryAccess: workspace.recoveryAccess, recovery: workspace.recovery)
        throw Failed.invariant(#line)
    } catch let failure as NativeCoreFailure {
        try check(failure.status == UInt32(KL_AUTHENTICATION_FAILED))
    }
    try check(reads.read(read).bytes == before)
    if let saveStage, saveStage < 5 {
        let names = try writes.withDirectory(write) { _ in try FileManager.default.contentsOfDirectory(atPath: root.path) }
        try check(!names.contains(".keeplune-transaction.intent") && !names.contains(".keeplune-transaction.new"))
        record("namespace_recovered_by_explicit_restore")
    }
    record("wrong_credentials_rejected")
    let (restored, token) = try NativeLocalWriteBinding.restore(host: host, source: source.source, name: "vault.kdbx", sourceID: identity,
        password: password, keyfile: keyfile, vaultAccess: writes, vault: write, recoveryAccess: workspace.recoveryAccess, recovery: workspace.recovery)
    try check(restored.state().phase == 1 && title(host, token, entry(host, token)) == "synthetic-cold-recovery")
    record("cold_draft_restored")
    try restored.save()
    try check(restored.state().phase == 0)
    let saved = try reads.read(read).bytes
    try check(saved != before)
    record("save_committed")
    // Reopening uses a separate host/source. Refreshing the writer's own source
    // intentionally invalidates its session and cannot precede reauthorization.
    var readHost: UInt64 = 0
    try check(kl_host_create(&readHost) == KL_OK)
    defer { _ = kl_host_destroy(readHost) }
    let reopenedSource = try NativeReadSourceBinding(host: readHost, access: reads, capability: read)
    try reopenedSource.refresh()
    let reader = try reopenedSource.unlock(password: password, keyfile: keyfile)
    try check(title(readHost, reader, entry(readHost, reader)) == "synthetic-cold-recovery")
    record("independent_native_reopen")
    // Actual scope revocation propagates synchronously to the live Core binding.
    writes.revoke(write)
    let fresh = try writes.openBookmark(DirectoryWriteBookmark.restore(directoryBookmark))
    let rebound = try restored.reauthorized(vaultAccess: writes, vault: fresh,
        recoveryAccess: workspace.recoveryAccess, recovery: workspace.recovery)
    try check(rebound.state().phase == 0)
    record("revoke_regrant")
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
    record("recovery_retired")
}

#if STORAGE_STAGE_PROBE
private final class StageCheckpoint {
    let fire: () -> Void
    init(_ fire: @escaping () -> Void) { self.fire = fire }
}
#endif

@MainActor
private final class Delegate: NSObject, NSApplicationDelegate {
    private var report: URL?
    private var phase = "unknown"
    private var saveStage: UInt32?
    private var runID: String?
    private var credentialMode = "password"
    private var probe: (denied: Bool, error: Int32)?
    private var stage = "arguments"
    private func finish(_ passed: Bool, observations: [String] = [], failureLine: Int? = nil, status: UInt32? = nil) {
        var value: [String: Any] = ["schema_version": 3, "credential_mode": credentialMode, "run_id": runID as Any? ?? NSNull(),
            "phase":phase, "passed":passed, "synthetic_only":true,
            "outside_write_denied_before_scope": probe.map { $0.denied as Any } ?? NSNull(),
            "negative_probe_errno": probe.map { Int($0.error) as Any } ?? NSNull(),
            "last_stage": observations.last ?? stage, "observations": observations,
            "formal_native_and_production_swift": observations.contains(phase == "select" ? "dirty_draft_written_locked" : "recovery_retired") || observations.contains("published_draft_retired_without_rewrite"),
            "private_container_and_persistent_source": observations.contains("bookmarks_restored"),
            "cold_draft_reauthentication_and_save": observations.contains("cold_draft_restored") && observations.contains("save_committed"),
            "explicit_retirement_preserves_original": observations.contains("recovery_retired")]
        if let saveStage { value["save_stage"] = Int(saveStage) }
        if let failureLine { value["failure_line"] = failureLine }
        if let status { value["native_failure_status"] = status }
        if let report, let bytes = try? JSONSerialization.data(withJSONObject: value, options: .sortedKeys) {
            try? bytes.write(to: report, options: .atomic)
            FileHandle.standardOutput.write(bytes)
            FileHandle.standardOutput.write(Data([10]))
        }
        NSApplication.shared.terminate(nil)
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let arguments = CommandLine.arguments
            #if STORAGE_STAGE_PROBE
            if arguments.count == 7, arguments[6].hasPrefix("--save-stage="),
               let parsed = UInt32(arguments[6].dropFirst("--save-stage=".count)), parsed < 8 { saveStage = parsed }
            #endif
            try check((arguments.count == 6 || (arguments.count == 7 && (arguments[6] == "--crash-after-draft" || saveStage != nil))) && ["select","restore"].contains(arguments[1]) && UUID(uuidString: arguments[3]) != nil && arguments[4].count == 64)
            phase = arguments[1]; runID = arguments[3]; credentialMode = arguments[5]
            try check(["password", "combo", "keyfile-only", "empty-combo"].contains(credentialMode))
            let expected = URL(fileURLWithPath: arguments[2], isDirectory: true).standardizedFileURL
            let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            report = support.appendingPathComponent(arguments[3] + "-" + phase + ".json")
            stage = "negative_probe"
            probe = directProbe(expected)
            try check(probe?.denied == true)
            if phase == "select" {
                stage = "select_directory"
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
            let selectedPhase = phase, original = arguments[4], selectedMode = credentialMode
            let crashRequested = arguments.count == 7 && arguments[6] == "--crash-after-draft"
            try check(!crashRequested || selectedPhase == "select")
            let selectedRun = arguments[3], denied = probe?.denied == true, probeCode = probe?.error ?? 0
            let selectedSaveStage = saveStage
            DispatchQueue.global().async {
                var passed = false, failureLine: Int?, status: UInt32?
                var observations: [String] = []
                let checkpoint: (() -> Void)? = crashRequested ? {
                    let value: [String: Any] = ["schema_version": 1, "event": "durable_draft_checkpoint",
                        "run_id": selectedRun, "credential_mode": selectedMode, "pid": Int(getpid()),
                        "outside_write_denied_before_scope": denied, "negative_probe_errno": Int(probeCode),
                        "observations": observations]
                    if let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) {
                        FileHandle.standardOutput.write(data); FileHandle.standardOutput.write(Data([10]))
                    }
                    // The external controller verifies this exact PID/argv and
                    // sends SIGKILL. No lock/shutdown/deinit may run first.
                    while true { _ = pause() }
                } : nil
                let saveCheckpoint: (() -> Void)? = selectedSaveStage.map { saveStage in {
                    let value: [String: Any] = ["schema_version": 1, "event": "save_stage_checkpoint",
                        "run_id": selectedRun, "credential_mode": selectedMode, "pid": Int(getpid()),
                        "save_stage": Int(saveStage), "outside_write_denied_before_scope": denied,
                        "negative_probe_errno": Int(probeCode), "observations": observations]
                    if let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) {
                        FileHandle.standardOutput.write(data); FileHandle.standardOutput.write(Data([10]))
                    }
                    while true { _ = pause() }
                } }
                do { try exercise(root: expected, phase: selectedPhase, pinnedDigest: original,
                    credentialMode: selectedMode, crashCheckpoint: checkpoint, saveStage: selectedSaveStage, saveCheckpoint: saveCheckpoint) { observations.append($0) }; passed = true }
                catch Failed.invariant(let line) { failureLine = line }
                catch let failure as NativeCoreFailure { status = failure.status }
                catch {}
                let outcome = passed, line = failureLine, code = status, completed = observations
                DispatchQueue.main.async { self.finish(outcome, observations: completed, failureLine: line, status: code) }
            }
        } catch Failed.invariant(let line) { finish(false, failureLine: line) }
        catch let failure as NativeCoreFailure { finish(false, status: failure.status) }
        catch { finish(false) }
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
