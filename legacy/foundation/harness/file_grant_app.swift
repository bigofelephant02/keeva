import AppKit
import Foundation
import KeepluneNative
import CryptoKit

// Disposable App Sandbox acceptance harness. Only the runner's SHA-256-pinned
// synthetic file is accepted. This is not the product app or a Credential Provider.
func verifyGrantRustRead(_ data: Data) throws {
    var host: UInt64 = 0
    guard kl_host_create(&host) == KL_OK else { throw FileAccessFailure.unavailable }
    defer { _ = kl_host_destroy(host) }
    var token = KlSessionToken(handle: 0, epoch: 0)
    let password = Array("fixture-only".utf8)
    let result = data.withUnsafeBytes { bytes in
        password.withUnsafeBufferPointer { secret in
            kl_vault_unlock(host, bytes.bindMemory(to: UInt8.self).baseAddress, data.count,
                            secret.baseAddress, secret.count, &token)
        }
    }
    guard result == KL_OK else { throw FileAccessFailure.unavailable }
    var status = KlSessionStatus(epoch: 0, unlocked: 0, reserved: 0)
    guard kl_session_lock(host, token.handle, &status) == KL_OK,
          kl_session_close(host, token.handle) == KL_OK else { throw FileAccessFailure.unavailable }
}

@MainActor
final class FileGrantDelegate: NSObject, NSApplicationDelegate {
    private var resultURL: URL?
    private var phase = "unknown"

    func finish(_ report: [String: Any]) {
        if let resultURL, let data = try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]) {
            try? data.write(to: resultURL, options: [.atomic])
        }
        NSApplication.shared.terminate(nil)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let args = CommandLine.arguments
            guard args.count == 5, ["select", "restore"].contains(args[1]), UUID(uuidString: args[3]) != nil,
                  args[4].count == 64 else { throw FileAccessFailure.invalidGrant }
            phase = args[1]
            let expected = URL(fileURLWithPath: args[2]).standardizedFileURL
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("KeepluneFileGrantHarness", isDirectory: true)
            try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o700])
            resultURL = support.appendingPathComponent(args[3] + "-" + phase + ".json")
            let bookmarkURL = support.appendingPathComponent(args[3] + ".bookmark")
            // The parent verified that the file exists. This negative control must
            // fail before OpenPanel or scope restoration, on both independent launches.
            guard (try? Data(contentsOf: expected)) == nil else { throw FileAccessFailure.permissionDenied }
            let saved: Data
            if phase == "select" {
                let panel = NSOpenPanel()
                panel.title = "Keeplune 合成文件授权验证"
                panel.message = "请选择测试生成的 synthetic.kdbx（只读）。"
                panel.canChooseFiles = true; panel.canChooseDirectories = false
                panel.allowsMultipleSelection = false
                panel.directoryURL = expected.deletingLastPathComponent()
                panel.nameFieldStringValue = expected.lastPathComponent
                NSApplication.shared.activate(ignoringOtherApps: true)
                guard panel.runModal() == .OK, let selected = panel.url,
                      selected.standardizedFileURL == expected else { throw FileAccessFailure.invalidGrant }
                saved = try SecurityScopedBookmarks().issueBookmark(for: selected, permission: .readOnly)
                try saved.write(to: bookmarkURL, options: [.atomic])
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: bookmarkURL.path)
            } else {
                saved = try Data(contentsOf: bookmarkURL)
            }
            let expectedHash = args[4]
            let selectedPhase = phase
            DispatchQueue.global().async {
                var passed = false
                do {
                    let access = NativeFileAccess()
                    let token = try access.openBookmark(saved)
                    let snapshot = try access.read(token)
                    guard SHA256.hash(data: snapshot.bytes).map({ String(format: "%02x", $0) }).joined() == expectedHash
                    else { throw FileAccessFailure.conflict }
                    try verifyGrantRustRead(snapshot.bytes)
                    access.revoke(token)
                    do { _ = try access.read(token); throw FileAccessFailure.unavailable }
                    catch FileAccessFailure.revoked {}
                    passed = true
                } catch { /* Only a fixed status is published; no underlying NSError/path or data. */ }
                let success = passed
                DispatchQueue.main.async {
                    self.finish(["phase": selectedPhase, "passed": success,
                                 "outside_read_denied_before_grant": true,
                                 "security_scoped_native_read_and_rust_unlock": success,
                                 "revoked_capability_refused": success])
                }
            }
        } catch {
            finish(["phase": phase, "passed": false, "failure": "safe-harness-failure"])
        }
    }
}

@main
struct FileGrantApplication {
    static func main() {
        let app = NSApplication.shared
        let delegate = FileGrantDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
        withExtendedLifetime(delegate) {}
    }
}
