import AppKit
import Darwin
import KeepluneNative

@MainActor
final class SelectedFileReplaceProbe: NSObject, NSApplicationDelegate {
    private var expectedRoot: String? {
        guard let config = Bundle.main.url(forResource: "probe-root", withExtension: "txt") else {
            return nil
        }
        return try? String(contentsOf: config, encoding: .utf8)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        switch CommandLine.arguments.last {
        case "cold-reopen": finish(coldReopen())
        case "core-resume", "core-reopen":
            do { finish(try exerciseCore(mode: CommandLine.arguments.last!, selected: nil)) }
            catch { finish(coreFailure(error)) }
        default: return
        }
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
        let bookmark = try NativeRecoveryWorkspace.issueFileReference(SecurityScopedBookmarks(), for: url, writableEligible: true)
        try workspace.rememberSelection(.init(sourceID: identity, filename: url.lastPathComponent,
            readBookmark: bookmark, writeDirectoryBookmark: nil, lastOpened: Date()), replacing: nil)
        try workspace.setRecentAccess(sourceID: identity, retained: true)
    }

    private func requireCore(_ code: UInt32) throws {
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
    }

    private func coreFailure(_ error: Error) -> [String: Any] {
        if let failure = error as? NativeCoreFailure { return ["core_status": failure.status] }
        let failure = error as NSError
        return ["error_domain": failure.domain, "error_code": failure.code]
    }

    private func exerciseCore(mode: String, selected: URL?) throws -> [String: Any] {
        guard let expectedRoot else { throw FileAccessFailure.invalidGrant }
        let expected = URL(fileURLWithPath: expectedRoot, isDirectory: true)
            .appendingPathComponent("synthetic-target.kdbx")
        let (workspace, support) = try workspace()
        defer { if selected == nil { try? FileManager.default.removeItem(at: support) } }
        let id = try workspace.sourceIdentity(forVaultAt: expected)
        if let selected { try saveBookmark(for: selected) }
        let selection = try workspace.recentReadSelection(sourceID: id)
        guard selection.url.standardizedFileURL == expected.standardizedFileURL else {
            throw FileAccessFailure.conflict
        }
        let access = NativeFileAccess()
        defer { access.shutdown() }
        let grant = try access.openBookmark(selection.bookmark)
        let original = NativeVaultWriteAccess.selectedFile(access, grant, sourceID: id)
        let before = try access.read(grant)
        guard access.canOpenForWriting(grant, matching: before.observation) else {
            throw FileAccessFailure.permissionDenied
        }
        var host: UInt64 = 0
        try requireCore(kl_host_create(&host))
        defer { _ = kl_host_destroy(host) }
        let source = try NativeReadSourceBinding(host: host, access: access, capability: grant)
        try source.refresh()
        let filename = Array(expected.lastPathComponent.utf8)
        let password = Array("fixture-only".utf8)
        var token = KlSessionToken(), writer: UInt64 = 0, authority: UInt64 = 0
        func withRecovery<T>(_ body: (KlLocalScope) throws -> T) throws -> T {
            try workspace.recoveryAccess.withDirectory(workspace.recovery) { lease in
                try withLocalDirectoryScope(lease, body)
            }
        }
        func disposition() throws -> UInt32 {
            try withRecovery { recovery in
                var value: UInt32 = 0
                let status = id.withUnsafeBytes { identity in
                    before.bytes.withUnsafeBytes { observed in
                        kl_local_recovery_probe(recovery, identity.bindMemory(to: UInt8.self).baseAddress,
                            observed.bindMemory(to: UInt8.self).baseAddress, observed.count, &value)
                    }
                }
                try requireCore(status)
                return value
            }
        }
        func save() throws {
            try original.withScope { vault in
                try withRecovery { recovery in try requireCore(kl_local_save(host, writer, vault, recovery)) }
            }
            var state = KlLocalState()
            try requireCore(kl_local_state(host, writer, &state))
            guard state.phase == 0, state.revision == state.saved_revision else {
                throw FileAccessFailure.conflict
            }
        }
        func registerSaveScope() throws -> NativeLocalWriteBinding {
            let binding = try NativeLocalWriteBinding.adoptEditing(host: host, token: token, context: writer,
                authority: authority, previous: nil, original: original,
                recoveryAccess: workspace.recoveryAccess, recovery: workspace.recovery)
            binding.claimEditingOwnership()
            let registration = try binding.prepareSaveScopePort()
            guard registration.scopeIdentity.writer == writer else { throw FileAccessFailure.conflict }
            return binding
        }
        if mode == "core-resume" {
            guard try disposition() == 1 else { throw FileAccessFailure.conflict }
            try original.withScope { vault in try withRecovery { recovery in
                try filename.withUnsafeBufferPointer { name in try id.withUnsafeBytes { identity in
                    try password.withUnsafeBufferPointer { secret in
                        try requireCore(kl_local_restore(host, source.source, vault, recovery,
                            name.baseAddress, name.count, identity.bindMemory(to: UInt8.self).baseAddress,
                            secret.baseAddress, secret.count, nil, 0, 1, &token, &writer, &authority))
                    }
                } }
            } }
            let binding = try registerSaveScope()
            try withExtendedLifetime(binding) { try save() }
            return ["draft_recovered_and_saved": true]
        }
        try password.withUnsafeBufferPointer { secret in
            try requireCore(kl_local_source_unlock(host, source.source, secret.baseAddress, secret.count,
                nil, 0, 1, &token))
        }
        if mode == "core-reopen" {
            guard try disposition() == 2 else { throw FileAccessFailure.conflict }
            return ["published_draft_recognized": true]
        }
        try original.withScope { vault in try withRecovery { recovery in
            try filename.withUnsafeBufferPointer { name in try id.withUnsafeBytes { identity in
                try requireCore(kl_local_bind(host, token, vault, recovery, name.baseAddress, name.count,
                    identity.bindMemory(to: UInt8.self).baseAddress, &writer, &authority))
            } }
        } }
        let binding = try registerSaveScope()
        defer { withExtendedLifetime(binding) {} }
        func edit(_ name: String) throws {
            var state = KlLocalState()
            try requireCore(kl_local_state(host, writer, &state))
            let mutation = try JSONSerialization.data(withJSONObject: [
                "kind": "edit_metadata", "revision": state.revision, "name": name,
            ])
            try withRecovery { recovery in try mutation.withUnsafeBytes { bytes in
                try requireCore(kl_local_mutate(host, writer, recovery,
                    bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count))
            } }
        }
        try edit("Synthetic selected-file save")
        if mode == "core-before" {
            guard try access.read(grant).bytes == before.bytes, try disposition() == 1 else {
                throw FileAccessFailure.conflict
            }
            emit(["interrupted": "durable-draft"])
            kill(getpid(), SIGKILL)
        }
        try save()
        if mode == "core-after" {
            emit(["interrupted": "before-bookmark-refresh"])
            kill(getpid(), SIGKILL)
        }
        try edit("Synthetic second selected-file save")
        try save()
        return ["two_saves": true]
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
        if let mode, mode.hasPrefix("core-") {
            do { finish(try exerciseCore(mode: mode, selected: url)) }
            catch { finish(coreFailure(error)) }
            return
        }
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
        } catch SelectedVaultReplacementFailure.externalModification {
            finish(["parent_denied": true, "conflict": true])
        } catch FileAccessFailure.revoked {
            finish(["parent_denied": true, "revoked": true])
        } catch SelectedVaultReplacementFailure.commitUncertain {
            finish(["commit_uncertain": true])
        } catch {
            let failure = error as NSError
            let fd = Darwin.open(url.path, O_RDWR | O_NOFOLLOW | O_CLOEXEC)
            let openError = fd < 0 ? errno : 0
            if fd >= 0 { Darwin.close(fd) }
            finish(["error_domain": failure.domain, "error_code": failure.code, "open_error": openError])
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
