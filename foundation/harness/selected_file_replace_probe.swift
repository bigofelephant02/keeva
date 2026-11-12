import AppKit
import Darwin

@MainActor
final class SelectedFileReplaceProbe: NSObject, NSApplicationDelegate {
    private var expectedRoot: String? {
        guard let config = Bundle.main.url(forResource: "probe-root", withExtension: "txt") else {
            return nil
        }
        return try? String(contentsOf: config, encoding: .utf8)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard CommandLine.arguments.last == "cold-reopen" else { return }
        finish(coldReopen())
    }

    private func workspace() throws -> (NativeRecoveryWorkspace, URL) {
        guard let expectedRoot else { throw FileAccessFailure.invalidGrant }
        let root = URL(fileURLWithPath: expectedRoot, isDirectory: true)
        let support = URL.applicationSupportDirectory.appendingPathComponent(root.lastPathComponent, isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        return (try NativeRecoveryWorkspace.open(applicationSupport: support,
            applicationIdentifier: "synthetic-selected-file-probe"), support)
    }

    private func coldReopen() -> [String: Any] {
        do {
            guard let expectedRoot else { throw FileAccessFailure.invalidGrant }
            let (workspace, support) = try workspace()
            defer { try? FileManager.default.removeItem(at: support) }
            let expected = URL(fileURLWithPath: expectedRoot, isDirectory: true)
                .appendingPathComponent("synthetic-target.kdbx")
            let identity = try workspace.sourceIdentity(forVaultAt: expected)
            guard let stored = try workspace.location(sourceID: identity) else {
                throw FileAccessFailure.notFound
            }
            let stale = try SecurityScopedBookmarks().resolve(stored.location.readBookmark).stale
            if stale {
                do {
                    _ = try workspace.recentReadSelection(sourceID: identity, publication: { _ in
                        throw FileAccessFailure.revoked
                    })
                    return ["revoked_refresh_was_published": true]
                } catch FileAccessFailure.revoked {
                    guard try workspace.location(sourceID: identity)?.version == stored.version else {
                        return ["revoked_refresh_was_published": true]
                    }
                }
            }
            let selection = try workspace.recentReadSelection(sourceID: identity)
            guard selection.url.standardizedFileURL == expected.standardizedFileURL,
                  try workspace.location(sourceID: identity)?.location.readBookmark == selection.bookmark else {
                throw FileAccessFailure.conflict
            }
            let access = NativeFileAccess()
            defer { access.shutdown() }
            let grant = try access.openBookmark(selection.bookmark)
            let observed = try access.read(grant)
            let writable = access.canOpenForWriting(grant, matching: observed.observation)
            return ["cold_reopen": true, "writable": writable, "renewed": stale]
        } catch {
            let failure = error as NSError
            return ["error_domain": failure.domain, "error_code": failure.code]
        }
    }

    private func saveBookmark(for url: URL) throws {
        let (workspace, _) = try workspace()
        let identity = try workspace.sourceIdentity(forVaultAt: url)
        let bookmark = try SecurityScopedBookmarks.bookmarkForVaultSelection(url)
        try workspace.rememberSelection(.init(sourceID: identity, filename: url.lastPathComponent,
            readBookmark: bookmark, writeDirectoryBookmark: nil, lastOpened: Date()), replacing: nil)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard urls.count == 1, let url = urls.first,
              url.lastPathComponent == "synthetic-target.kdbx",
              let root = expectedRoot,
              url.deletingLastPathComponent().standardizedFileURL.path == root,
              let candidate = Bundle.main.url(forResource: "candidate", withExtension: "kdbx") else {
            finish(["invalid_target": true])
            return
        }
        guard url.startAccessingSecurityScopedResource() else {
            finish(["file_scope": false])
            return
        }
        defer { url.stopAccessingSecurityScopedResource() }
        let parent = Darwin.open(root, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        let parentDenied = parent < 0 && (errno == EPERM || errno == EACCES)
        if parent >= 0 { Darwin.close(parent) }
        guard parentDenied else { finish(["parent_denied": false]); return }
        let mode = CommandLine.arguments.last
        do {
            if mode == "after-replace" { try saveBookmark(for: url) }
            let before = try NativeFileAccess.readBounded(url).observation
            if mode == "conflict" {
                emit(["observed": true, "pid": getpid()])
                raise(SIGSTOP)
            }
            let bytes = try Data(contentsOf: candidate)
            _ = try SelectedVaultReplacement.replace(at: url, matching: before, encrypted: bytes) { replace in
                if mode == "revoked" { throw FileAccessFailure.revoked }
                if mode == "before-replace" {
                    emit(["interrupted": "before"])
                    kill(getpid(), SIGKILL)
                }
                try replace()
                if mode == "after-replace" {
                    emit(["interrupted": "after"])
                    kill(getpid(), SIGKILL)
                }
            }
            if mode == "bookmark" { try saveBookmark(for: url) }
            finish(["parent_denied": true, "replaced": true])
        } catch FileAccessFailure.conflict {
            finish(["parent_denied": true, "conflict": true])
        } catch FileAccessFailure.revoked {
            finish(["parent_denied": true, "revoked": true])
        } catch SelectedVaultReplacementFailure.commitUncertain {
            finish(["commit_uncertain": true])
        } catch {
            let failure = error as NSError
            finish(["error_domain": failure.domain, "error_code": failure.code])
        }
    }

    private func emit(_ value: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: value) else { return }
        FileHandle.standardOutput.write(data + Data([10]))
    }

    private func finish(_ value: [String: Any]) {
        emit(value)
        NSApp.terminate(nil)
    }

    static func main() {
        let application = NSApplication.shared
        application.setActivationPolicy(.prohibited)
        let probe = SelectedFileReplaceProbe()
        application.delegate = probe
        withExtendedLifetime(probe) { application.run() }
    }
}

@main
enum SelectedFileReplaceProbeMain {
    @MainActor static func main() { SelectedFileReplaceProbe.main() }
}
