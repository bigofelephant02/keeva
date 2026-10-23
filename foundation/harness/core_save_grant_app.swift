// Isolated synthetic App Sandbox verification. Never compiled into the product.
import AppKit
import Foundation
import Darwin
import CryptoKit

private enum Failure: Error { case invariant }
private func require(_ value: Bool) throws { if !value { throw Failure.invariant } }
private func encrypted(_ lease: NativeWriteDirectoryLease, _ name: String) throws -> Data {
    try lease.withDescriptor { directory in
        let file = openat(directory, name, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard file >= 0 else { throw Failure.invariant }
        defer { close(file) }
        var attributes = stat()
        try require(fstat(file, &attributes) == 0 && attributes.st_mode & S_IFMT == S_IFREG && attributes.st_size > 0 && attributes.st_size <= 32 * 1024 * 1024)
        var bytes = Data(count: Int(attributes.st_size))
        try require(bytes.withUnsafeMutableBytes { Darwin.read(file, $0.baseAddress, $0.count) } == bytes.count)
        return bytes
    }
}
private func directDenied(_ directory: URL) -> Bool {
    let url = directory.appendingPathComponent(".sandbox-negative")
    let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
    if fd >= 0 { close(fd); _ = unlink(url.path); return false }
    return errno == EACCES || errno == EPERM
}
private func exercise(_ bookmark: Data, originalDigest: String) throws {
    let access = NativeWriteDirectoryAccess(); defer { access.shutdown() }
    let grant = try access.openBookmark(DirectoryWriteBookmark.restore(bookmark))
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
    // Actual scoped authority revocation reaches Core before returning. A new
    // real bookmark restoration must preserve dirty edits on the same model.
    try require(core.perform(1).value == 2)
    access.revoke(grant)
    try require(core.state().value == 9 && core.perform(2).status == 10)
    let fresh = try access.openBookmark(DirectoryWriteBookmark.restore(bookmark))
    let rebound = try core.reauthorize(fresh)
    try require(rebound.state().value == 2)
    try require(rebound.perform(2).status == 0 && rebound.perform(3).status == 0)
    let reopened = try FixtureCoreBinding(access: access, capability: fresh)
    try require(reopened.state().status == 0 && reopened.state().value == 1)
    try require(reopened.lock() == 0 && reopened.perform(1).status != 0)
}

@MainActor
private final class CoreSaveGrantDelegate: NSObject, NSApplicationDelegate {
    private var result: URL?
    private var phase = "unknown"
    private func finish(_ passed: Bool) {
        let report: [String: Any] = ["phase": phase, "passed": passed,
            "outside_write_denied_before_grant": passed, "scoped_core_edit_commit_backup_reopen": passed,
            "synchronous_revoke_dirty_preserving_regrant": passed]
        if let result, let data = try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]) {
            try? data.write(to: result, options: .atomic)
        }
        NSApplication.shared.terminate(nil)
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let args = CommandLine.arguments
            try require(args.count == 5 && ["select", "restore"].contains(args[1]) && UUID(uuidString: args[3]) != nil && args[4].count == 64)
            phase = args[1]
            let expected = URL(fileURLWithPath: args[2], isDirectory: true).standardizedFileURL
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("KeepluneCoreSaveHarness", isDirectory: true)
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            result = support.appendingPathComponent(args[3] + "-" + phase + ".json")
            let saved = support.appendingPathComponent(args[3] + ".write-bookmark")
            try require(directDenied(expected))
            if phase == "select" {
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
            let bookmark = try Data(contentsOf: saved), digest = phase == "select" ? args[4] : ""
            DispatchQueue.global().async {
                let passed: Bool
                do { try exercise(bookmark, originalDigest: digest); passed = true }
                catch { passed = false }
                DispatchQueue.main.async { self.finish(passed) }
            }
        } catch { finish(false) }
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
