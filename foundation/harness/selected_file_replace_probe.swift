import AppKit
import Darwin

@MainActor
final class SelectedFileReplaceProbe: NSObject, NSApplicationDelegate {
    private let bookmarkURL = URL.applicationSupportDirectory
        .appendingPathComponent("selected-file-probe.bookmark")
    private var expectedRoot: String? {
        guard let config = Bundle.main.url(forResource: "probe-root", withExtension: "txt") else {
            return nil
        }
        return try? String(contentsOf: config, encoding: .utf8)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard CommandLine.arguments.last == "cold-reopen" else { return }
        let result = coldReopen()
        try? FileManager.default.removeItem(at: bookmarkURL)
        finish(result)
    }

    private func coldReopen() -> [String: Any] {
        do {
            let bookmark = try Data(contentsOf: bookmarkURL)
            let access = NativeFileAccess()
            defer { access.shutdown() }
            let grant = try access.openBookmark(bookmark)
            let observed = try access.read(grant)
            let writable = access.canOpenForWriting(grant, matching: observed.observation)
            return ["cold_reopen": true, "writable": writable]
        } catch FileAccessFailure.staleBookmark {
            return staleBookmarkProbe()
        } catch {
            let failure = error as NSError
            return ["error_domain": failure.domain, "error_code": failure.code]
        }
    }

    private func staleBookmarkProbe() -> [String: Any] {
        var result = ["cold_reopen": false, "stale_bookmark": true]
        do {
            let bookmark = try Data(contentsOf: bookmarkURL)
            let scope = SecurityScopedBookmarks()
            let resolved = try scope.resolve(bookmark)
            guard resolved.stale,
                  resolved.url.lastPathComponent == "synthetic-target.kdbx",
                  resolved.url.deletingLastPathComponent().standardizedFileURL.path == expectedRoot else {
                result["same_path"] = false
                return result
            }
            result["same_path"] = true
            let started = scope.start(resolved.url)
            result["scope_started"] = started
            guard started else { return result }
            defer { scope.stop(resolved.url) }
            let fresh = try SecurityScopedBookmarks.bookmarkForVaultSelection(resolved.url)
            let access = NativeFileAccess()
            defer { access.shutdown() }
            let grant = try access.openBookmark(fresh)
            let read = try access.read(grant)
            result["refreshed_writable"] = access.canOpenForWriting(grant, matching: read.observation)
        } catch {
            result["refreshed_writable"] = false
        }
        return result
    }

    private func saveBookmark(for url: URL) throws {
        try FileManager.default.createDirectory(
            at: bookmarkURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let bookmark = try SecurityScopedBookmarks.bookmarkForVaultSelection(url)
        try bookmark.write(to: bookmarkURL, options: .atomic)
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
