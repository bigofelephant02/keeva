// Isolated synthetic App Sandbox verification. Never compiled into the product.
import AppKit
import Foundation
import Darwin
import CryptoKit

private enum Failure: Error { case invariant(Int) }
private func require(_ value: Bool, line: Int = #line) throws { if !value { throw Failure.invariant(line) } }
private func encrypted(_ lease: NativeWriteDirectoryLease, _ name: String) throws -> Data {
    try lease.withDescriptor { directory in
        let file = openat(directory, name, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard file >= 0 else { throw Failure.invariant(#line) }
        defer { close(file) }
        var attributes = stat()
        try require(fstat(file, &attributes) == 0 && attributes.st_mode & S_IFMT == S_IFREG && attributes.st_size > 0 && attributes.st_size <= 32 * 1024 * 1024)
        var bytes = Data(count: Int(attributes.st_size))
        try require(bytes.withUnsafeMutableBytes { Darwin.read(file, $0.baseAddress, $0.count) } == bytes.count)
        return bytes
    }
}
private func directProbe(_ directory: URL) -> (denied: Bool, error: Int32) {
    let url = directory.appendingPathComponent(".sandbox-negative")
    let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
    if fd >= 0 { close(fd); _ = unlink(url.path); return (false, 0) }
    let observed = errno
    return (observed == EACCES || observed == EPERM, observed)
}
private func exercise(_ bookmark: Data, originalDigest: String, record: (String) -> Void) throws {
    let access = NativeWriteDirectoryAccess(); defer { access.shutdown() }
    let grant = try access.openBookmark(DirectoryWriteBookmark.restore(bookmark))
    record("bookmark_scope_opened")
    let before = try access.withDirectory(grant) { try encrypted($0, "vault.kdbx") }
    // The cold phase deliberately starts from the saved candidate, whereas the
    // first selected grant must begin at the pinned synthetic source.
    if !originalDigest.isEmpty {
        try require(SHA256.hash(data: before).map { String(format: "%02x", $0) }.joined() == originalDigest)
    }
    let core = try FixtureCoreBinding(access: access, capability: grant)
    try require(core.state().status == 0 && core.state().value == 1)
    try require(core.perform(1).value == 2 && core.perform(2).value == 4)
    let committed = core.perform(3)
    try require(committed.status == 0 && committed.value == 1)
    try access.withDirectory(grant) { lease in
        try require(encrypted(lease, "vault.kdbx") != before && encrypted(lease, ".vault.kdbx.bak") == before)
    }
    record("scoped_commit_and_backup_verified")
    // Actual scoped authority revocation reaches Core before returning. A new
    // real bookmark restoration must preserve dirty edits on the same model.
    try require(core.perform(1).value == 2)
    access.revoke(grant)
    try require(core.state().value == 9 && core.perform(2).status == 10)
    record("revocation_observed")
    let fresh = try access.openBookmark(DirectoryWriteBookmark.restore(bookmark))
    let rebound = try core.reauthorize(fresh)
    try require(rebound.state().value == 2)
    try require(rebound.perform(2).status == 0 && rebound.perform(3).status == 0)
    record("dirty_regrant_committed")
    let reopened = try FixtureCoreBinding(access: access, capability: fresh)
    try require(reopened.state().status == 0 && reopened.state().value == 1)
    try require(reopened.lock() == 0 && reopened.perform(1).status != 0)
    record("reopen_and_lock_verified")
}

@MainActor
private final class CoreSaveGrantDelegate: NSObject, NSApplicationDelegate {
    private var result: URL?
    private var phase = "unknown"
    private var probe: (denied: Bool, error: Int32)?
    private var stage = "arguments"
    private var runID: String?
    private func finish(_ passed: Bool, observations: [String] = [], failureLine: Int? = nil) {
        let report: [String: Any] = ["schema_version": 2, "run_id": runID as Any? ?? NSNull(), "phase": phase, "passed": passed,
            "outside_write_denied_before_grant": probe.map { $0.denied as Any } ?? NSNull(),
            "negative_probe_errno": probe.map { Int($0.error) as Any } ?? NSNull(),
            "last_stage": observations.last ?? stage, "observations": observations,
            "failure_line": failureLine.map { $0 as Any } ?? NSNull(),
            "scoped_core_edit_commit_backup_reopen": observations.contains("reopen_and_lock_verified"),
            "synchronous_revoke_dirty_preserving_regrant": observations.contains("dirty_regrant_committed")]
        if let result, let data = try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]) {
            try? data.write(to: result, options: .atomic)
            FileHandle.standardOutput.write(data)
            FileHandle.standardOutput.write(Data([10]))
        }
        NSApplication.shared.terminate(nil)
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let args = CommandLine.arguments
            try require(args.count == 5 && ["select", "restore"].contains(args[1]) && UUID(uuidString: args[3]) != nil && args[4].count == 64)
            phase = args[1]; runID = args[3]
            let expected = URL(fileURLWithPath: args[2], isDirectory: true).standardizedFileURL
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("KeepluneCoreSaveHarness", isDirectory: true)
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            result = support.appendingPathComponent(args[3] + "-" + phase + ".json")
            let saved = support.appendingPathComponent(args[3] + ".write-bookmark")
            stage = "negative_probe"
            probe = directProbe(expected)
            try require(probe?.denied == true)
            if phase == "select" {
                stage = "select_directory"
                let panel = NSOpenPanel()
                panel.title = "Keeplune 内部合成保存验收"
                panel.message = "仅选择脚本新建的合成目录。"
                panel.prompt = "授权合成目录"
                panel.canChooseDirectories = true; panel.canChooseFiles = false
                panel.allowsMultipleSelection = false; panel.directoryURL = expected
                NSApplication.shared.activate(ignoringOtherApps: true)
                try require(panel.runModal() == .OK && panel.url?.standardizedFileURL == expected)
                let bookmark = try DirectoryWriteBookmark.forSelectedDirectory(expected)
                try bookmark.storedData().write(to: saved, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: saved.path)
            }
            stage = "load_bookmark"
            let bookmark = try Data(contentsOf: saved), digest = phase == "select" ? args[4] : ""
            DispatchQueue.global().async {
                var observations: [String] = []
                let passed: Bool, failureLine: Int?
                do {
                    try exercise(bookmark, originalDigest: digest) { observations.append($0) }
                    passed = true; failureLine = nil
                } catch {
                    passed = false
                    if case Failure.invariant(let line) = error { failureLine = line } else { failureLine = nil }
                }
                let completed = observations
                DispatchQueue.main.async { self.finish(passed, observations: completed, failureLine: failureLine) }
            }
        } catch {
            if case Failure.invariant(let line) = error { finish(false, failureLine: line) }
            else { finish(false) }
        }
    }
}
@main
struct CoreSaveGrantApplication {
    static func main() {
        let app = NSApplication.shared, delegate = CoreSaveGrantDelegate()
        app.delegate = delegate; app.setActivationPolicy(.regular); app.run()
        withExtendedLifetime(delegate) {}
    }
}
