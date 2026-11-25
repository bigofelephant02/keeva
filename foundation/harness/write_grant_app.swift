import AppKit
import Foundation
import Darwin
import CryptoKit

private func markerMatches(_ descriptor: Int32, digest: String) throws {
    let file = Darwin.openat(descriptor, ".keeplune-write-directory-fixture", O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
    guard file >= 0 else { throw FileAccessFailure.invalidGrant }
    defer { Darwin.close(file) }
    var attributes = stat()
    guard fstat(file, &attributes) == 0, attributes.st_mode & S_IFMT == S_IFREG,
          attributes.st_size > 0, attributes.st_size <= 4096 else { throw FileAccessFailure.invalidGrant }
    var data = Data(count: Int(attributes.st_size))
    let read = data.withUnsafeMutableBytes { Darwin.read(file, $0.baseAddress, $0.count) }
    guard read == data.count,
          SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == digest else { throw FileAccessFailure.invalidGrant }
}
private func directWriteDenied(_ url: URL, name: String) -> Bool {
    let file = Darwin.open(url.appendingPathComponent(name).path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
    if file >= 0 { Darwin.close(file); _ = Darwin.unlink(url.appendingPathComponent(name).path); return false }
    return errno == EACCES || errno == EPERM || errno == EROFS
}
private func writeProbe(_ lease: NativeWriteDirectoryLease, name: String, digest: String) throws {
    let staging = name + ".new", published = name + ".published"
    try lease.withDescriptor { directory in
        try markerMatches(directory, digest: digest)
        let file = Darwin.openat(directory, staging, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard file >= 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
        defer { Darwin.close(file) }
        let bytes = Data("synthetic-write-grant-probe-v1\n".utf8)
        guard bytes.withUnsafeBytes({ Darwin.write(file, $0.baseAddress, $0.count) }) == bytes.count,
              fsync(file) == 0 else { throw FileAccessFailure.unavailable }
    }
    try lease.publish { directory in
        guard linkat(directory, staging, directory, published, 0) == 0 else { throw NativeWriteDirectoryAccess.ioFailure(errno) }
    }
    try lease.withDescriptor { directory in
        guard unlinkat(directory, staging, 0) == 0, unlinkat(directory, published, 0) == 0,
              fsync(directory) == 0 else { throw FileAccessFailure.unavailable }
    }
}
private func readOnlyCannotWrite(_ saved: Data, digest: String, name: String) throws -> Bool {
    let backend = SecurityScopedBookmarks()
    let resolved = try backend.resolve(saved)
    guard !resolved.stale, backend.start(resolved.url) else { throw FileAccessFailure.permissionDenied }
    defer { backend.stop(resolved.url) }
    let directory = Darwin.open(resolved.url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard directory >= 0 else { throw FileAccessFailure.invalidGrant }
    defer { Darwin.close(directory) }
    try markerMatches(directory, digest: digest)
    let file = Darwin.openat(directory, name, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
    if file >= 0 { Darwin.close(file); _ = unlinkat(directory, name, 0); return false }
    return errno == EACCES || errno == EPERM || errno == EROFS
}

@MainActor
private final class WriteGrantDelegate: NSObject, NSApplicationDelegate {
    private var resultURL: URL?
    private var phase = "unknown"
    private func finish(_ report: [String: Any]) {
        if let resultURL, let data = try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]) {
            try? data.write(to: resultURL, options: [.atomic])
        }
        NSApplication.shared.terminate(nil)
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let args = CommandLine.arguments
            guard args.count == 5, ["select", "restore-readonly", "restore-write"].contains(args[1]),
                  UUID(uuidString: args[3]) != nil, args[4].count == 64 else { throw FileAccessFailure.invalidGrant }
            phase = args[1]
            let expected = URL(fileURLWithPath: args[2], isDirectory: true).standardizedFileURL
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("KeepluneWriteGrantHarness", isDirectory: true)
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            resultURL = support.appendingPathComponent(args[3] + "-" + phase + ".json")
            let readFile = support.appendingPathComponent(args[3] + ".readonly-bookmark")
            let writeFile = support.appendingPathComponent(args[3] + ".write-bookmark")
            let name = ".probe-" + args[3] + "-" + phase
            guard directWriteDenied(expected, name: name + "-negative") else { throw FileAccessFailure.permissionDenied }
            if phase == "select" {
                let panel = NSOpenPanel()
                panel.title = "Keeplune 合成目录写授权验证"
                panel.message = "仅授权脚本生成的合成测试目录；不选择真实密码库目录。"
                panel.prompt = "授权合成目录"
                panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
                panel.directoryURL = expected
                NSApplication.shared.activate(ignoringOtherApps: true)
                guard panel.runModal() == .OK, let selected = panel.url, selected.standardizedFileURL == expected else { throw FileAccessFailure.invalidGrant }
                let write = try DirectoryWriteBookmark.forSelectedDirectory(selected)
                let read = try SecurityScopedBookmarks().issueBookmark(for: selected, permission: .readOnly)
                try write.storedData().write(to: writeFile, options: [.atomic]); try read.write(to: readFile, options: [.atomic])
                for file in [writeFile, readFile] { try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) }
            }
            let chosenPhase = phase, digest = args[4]
            let bookmark = try Data(contentsOf: chosenPhase == "restore-readonly" ? readFile : writeFile)
            DispatchQueue.global().async {
                var passed = false
                var readonlyEnvelopeRefused = false
                var readonlyOSDenied = false
                var forgedIntentDenied = false
                do {
                    if chosenPhase == "restore-readonly" {
                        do { _ = try DirectoryWriteBookmark.restore(bookmark) }
                        catch FileAccessFailure.invalidGrant { readonlyEnvelopeRefused = true }
                        readonlyOSDenied = try readOnlyCannotWrite(bookmark, digest: digest, name: name)
                        // Envelope bits are not rights: even forged intent cannot
                        // make the OS permit a write using a read-only bookmark.
                        let forged = try DirectoryWriteBookmark.restore(Data("keeplune-directory-write-v1\0".utf8) + bookmark)
                        let access = NativeWriteDirectoryAccess()
                        let capability = try access.openBookmark(forged)
                        do { try access.withDirectory(capability) { try writeProbe($0, name: name + "-forged", digest: digest) } }
                        catch FileAccessFailure.permissionDenied { forgedIntentDenied = true }
                        catch FileAccessFailure.unavailable { forgedIntentDenied = true }
                        access.shutdown()
                        passed = readonlyEnvelopeRefused && readonlyOSDenied && forgedIntentDenied
                    } else {
                        let access = NativeWriteDirectoryAccess()
                        let capability = try access.openBookmark(DirectoryWriteBookmark.restore(bookmark))
                        try access.withDirectory(capability) { try writeProbe($0, name: name, digest: digest) }
                        access.revoke(capability)
                        do { try access.withDirectory(capability) { _ in () } }
                        catch FileAccessFailure.revoked { passed = true }
                    }
                } catch { /* Fixed outcome only, never NSError/path/bookmark/field data. */ }
                let success = passed, envelope = readonlyEnvelopeRefused, osDenied = readonlyOSDenied, forged = forgedIntentDenied
                DispatchQueue.main.async {
                    var report: [String: Any] = ["phase": chosenPhase, "passed": success, "outside_write_denied_before_grant": true]
                    if chosenPhase == "restore-readonly" {
                        report["raw_read_bookmark_refused_by_write_intent"] = envelope
                        report["os_denied_read_only_scope_write"] = osDenied
                        report["forged_intent_did_not_grant_write"] = forged
                    } else {
                        report["coordinated_scoped_directory_probe"] = success
                        report["revoked_capability_refused"] = success
                    }
                    self.finish(report)
                }
            }
        } catch { finish(["phase": phase, "passed": false, "failure": "safe-write-grant-failure"]) }
    }
}
@main
struct WriteGrantApplication {
    static func main() {
        let app = NSApplication.shared, delegate = WriteGrantDelegate()
        app.delegate = delegate; app.setActivationPolicy(.regular); app.run()
        withExtendedLifetime(delegate) {}
    }
}
