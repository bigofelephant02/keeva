import Foundation
import Dispatch
import Darwin
import KeepluneNative

private enum ProbeError: Error { case failed, business }
private func check(_ value: @autoclosure () -> Bool) throws { if !value() { throw ProbeError.failed } }
private func refuses<T>(_ expected: FileAccessFailure, _ action: () throws -> T) throws {
    do { _ = try action(); throw ProbeError.failed }
    catch let error as FileAccessFailure { try check(error == expected) }
}
// Fixed test phases only: never include a selected path, bookmark or value.
private func phase(_ name: StaticString) {
    fputs("BACKUP_LOCATION_PHASE \(name)\n", stderr); fflush(stderr)
}
private final class MemoryStore: NativeBackupLocationStore, @unchecked Sendable {
    private let mutex = NSLock()
    private var data: Data?
    private var failing = false
    private var loseNextReceipt = false
    private var readbackUnavailable = false
    private var nextSaveCheck: (() throws -> Void)?
    func load() throws -> Data? { mutex.lock(); defer { mutex.unlock() }; return data }
    func loadCommitted() throws -> Data? {
        mutex.lock(); defer { mutex.unlock() }
        guard !readbackUnavailable else { throw FileAccessFailure.unavailable }
        return data
    }
    func save(_ value: Data?) throws {
        mutex.lock(); defer { mutex.unlock() }
        guard !failing else { throw FileAccessFailure.unavailable }
        let check = nextSaveCheck
        nextSaveCheck = nil
        try check?()
        data = value
        if loseNextReceipt {
            loseNextReceipt = false
            throw NativeCoreFailure(status: UInt32(KL_COMMIT_UNCERTAIN))
        }
    }
    func loseReceipt() {
        mutex.lock(); defer { mutex.unlock() }
        loseNextReceipt = true
        readbackUnavailable = true
    }
    func allowReadback() {
        mutex.lock(); defer { mutex.unlock() }
        readbackUnavailable = false
    }
    func fail(_ value: Bool) { mutex.lock(); failing = value; mutex.unlock() }
    func checkNextSave(_ check: @escaping () throws -> Void) {
        mutex.lock(); defer { mutex.unlock() }
        nextSaveCheck = check
    }
}
private final class Backend: NativeBackupLocationBackend, DirectoryWriteScopeBackend, @unchecked Sendable {
    let defaultURL: URL
    private let mutex = NSLock()
    private var defaultOpens = 0, externalOpens = 0, started = 0, stopped = 0
    private var stale = false, denied = false
    private var gate: (DispatchSemaphore, DispatchSemaphore)?
    init(_ url: URL) { defaultURL = url }
    var defaultDisplayPath: String { defaultURL.path }
    func bookmark(forSelected url: URL) throws -> Data {
        Data("keeplune-directory-write-v1\0".utf8) + Data(url.path.utf8)
    }
    func openDefault() throws -> (NativeWriteDirectoryAccess, WriteDirectoryCapability) {
        mutex.lock(); defaultOpens += 1; mutex.unlock()
        return try NativeWriteDirectoryAccess.forPrivateContainerDirectory(defaultURL)
    }
    func openExternal(_ data: Data) throws -> (NativeWriteDirectoryAccess, WriteDirectoryCapability) {
        mutex.lock(); externalOpens += 1; mutex.unlock()
        let bookmark = try DirectoryWriteBookmark.restore(data)
        let access = NativeWriteDirectoryAccess(backend: self)
        do { return (access, try access.openBookmark(bookmark)) }
        catch { access.shutdown(); throw error }
    }
    func resolveWrite(_ bookmark: Data) throws -> (url: URL, stale: Bool) {
        mutex.lock(); let captured = gate; gate = nil; let isStale = stale; mutex.unlock()
        if let captured { captured.0.signal(); guard captured.1.wait(timeout: .now() + 5) == .success else { throw FileAccessFailure.unavailable } }
        guard let path = String(data: bookmark, encoding: .utf8), path.hasPrefix("/") else { throw FileAccessFailure.invalidGrant }
        return (URL(fileURLWithPath: path, isDirectory: true), isStale)
    }
    func startWrite(_ url: URL) -> Bool {
        mutex.lock(); defer { mutex.unlock() }; if denied { return false }; started += 1; return true
    }
    func stopWrite(_ url: URL) { mutex.lock(); stopped += 1; mutex.unlock() }
    func set(stale value: Bool) { mutex.lock(); stale = value; mutex.unlock() }
    func set(denied value: Bool) { mutex.lock(); denied = value; mutex.unlock() }
    func pause(_ entered: DispatchSemaphore, _ resume: DispatchSemaphore) { mutex.lock(); gate = (entered, resume); mutex.unlock() }
    var counts: (Int, Int) { mutex.lock(); defer { mutex.unlock() }; return (defaultOpens, externalOpens) }
    var balanced: Bool { mutex.lock(); defer { mutex.unlock() }; return started == stopped }
}
private final class Outcome: @unchecked Sendable {
    private let mutex = NSLock(); private var succeeded = false
    func success() { mutex.lock(); succeeded = true; mutex.unlock() }
    var ok: Bool { mutex.lock(); defer { mutex.unlock() }; return succeeded }
}
private final class PurposeOutcome: @unchecked Sendable {
    private let mutex = NSLock(); private var captured: String?
    func capture(_ purpose: String) { mutex.lock(); captured = purpose; mutex.unlock() }
    var value: String? { mutex.lock(); defer { mutex.unlock() }; return captured }
}
private func probe(_ manager: NativeBackupLocationSelection) throws {
    try manager.withSelectedDirectory { access, capability in
        try access.withDirectory(capability) { lease in try lease.withDescriptor { descriptor in
            var metadata = stat(); guard fstat(descriptor, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFDIR else { throw ProbeError.failed }
        } }
    }
}

@main
struct BackupLocationSmoke {
    static func main() {
        do { try run(); print("PASS: isolated backup location capabilities") }
        catch { fputs("Backup location capability validation failed\n", stderr); exit(1) }
    }
    static func run() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("keeplune-backup-location-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let defaultURL = root.appendingPathComponent("default", isDirectory: true)
        let external = root.appendingPathComponent("external", isDirectory: true)
        let alternate = root.appendingPathComponent("alternate", isDirectory: true)
        for url in [defaultURL, external, alternate] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        }
        phase("fixtures-ready")
        do {
            let interrupted = MemoryStore()
            let selection = NativeBackupLocationSelection(store: interrupted, backend: Backend(defaultURL))
            try selection.choose(external)
            let old = selection.currentGeneration
            interrupted.loseReceipt()
            do {
                try selection.choose(alternate)
                throw ProbeError.failed
            } catch let issue as NativeCoreFailure {
                try check(issue.status == KL_COMMIT_UNCERTAIN)
            }
            try check(!selection.canChange && !selection.snapshot().available)
            do {
                _ = try selection.beginChange()
                throw ProbeError.failed
            } catch let issue as NativeCoreFailure {
                try check(issue.status == KL_COMMIT_UNCERTAIN)
            }
            interrupted.allowReadback()
            let recovered = try selection.beginChange()
            try check(!selection.canChange)
            selection.cancelChange(recovered)
            try check(selection.snapshot().path == alternate.path && selection.canChange)
            try check(selection.currentGeneration != old)
        }
        // Generation is an opaque in-process authority, not display metadata.
        // Even reselecting the same directory/default revokes old tickets.
        do {
            let generationStore = MemoryStore(), generationBackend = Backend(defaultURL)
            let selection = NativeBackupLocationSelection(store: generationStore, backend: generationBackend)
            let initial = selection.currentGeneration
            try check(selection.canChange)
            let retired = try selection.beginChange()
            try check(!selection.canChange)
            selection.cancelChange(retired)
            let second = try selection.beginChange()
            try refuses(.revoked) { try selection.choose(alternate, ticket: retired) }
            try refuses(.revoked) { try selection.useDefault(ticket: retired) }
            selection.cancelChange(second)
            try check(selection.canChange && selection.currentGeneration == initial)
            try selection.withSelectedDirectory(expectedGeneration: initial) { access, capability in
                try access.withDirectory(capability) { lease in try lease.withDescriptor { _ in () } }
                try check(!selection.canChange)
                try refuses(.conflict) { try selection.choose(external) }
                try refuses(.conflict) { try selection.useDefault() }
                try check(selection.currentGeneration == initial)
            }
            try check(selection.canChange)
            try selection.choose(external)
            let externalGeneration = selection.currentGeneration
            try check(externalGeneration != initial)
            try check(selection.snapshot().available)
            try check(selection.snapshot().path == external.path)
            var called = false
            let beforeStale = generationBackend.counts
            try refuses(.revoked) {
                try selection.withSelectedDirectory(expectedGeneration: initial) { _, _ in called = true }
            }
            try check(!called && generationBackend.counts == beforeStale)
            try selection.choose(external)
            try check(selection.currentGeneration != externalGeneration)
            try refuses(.revoked) {
                try selection.withSelectedDirectory(expectedGeneration: externalGeneration) { _, _ in called = true }
            }
            let beforeFailure = selection.currentGeneration
            generationStore.fail(true)
            try refuses(.unavailable) { try selection.choose(alternate) }
            try check(selection.currentGeneration == beforeFailure)
            generationStore.fail(false)
            let defaultTicket = try selection.beginChange()
            try selection.useDefault(ticket: defaultTicket)
            let firstDefault = selection.currentGeneration
            try check(firstDefault != beforeFailure)
            try selection.useDefault()
            try check(selection.currentGeneration != firstDefault)
            try refuses(.revoked) {
                try selection.withSelectedDirectory(expectedGeneration: firstDefault) { _, _ in called = true }
            }
            let current = selection.currentGeneration
            try refuses(.revoked) {
                try selection.withSelectedDirectory(expectedGeneration: current) { access, _ in access.shutdown() }
            }
            try check(selection.currentGeneration == current && generationBackend.balanced)
        }
        do {
            let presentation = "synthetic-settings-window", operation = "synthetic-change"
            let selection = NativeBackupLocationSelection(store: MemoryStore(), backend: Backend(defaultURL))
            try Array(presentation.utf8).withUnsafeBufferPointer { id in
                try check(kl_preferences_window_visibility(id.baseAddress, id.count, 1) == KL_OK)
                defer { _ = kl_preferences_window_visibility(id.baseAddress, id.count, 0) }
                func receiptLength(_ generation: UInt64) throws -> Int {
                    var reply = [UInt8](repeating: 0, count: 128)
                    var length = 0
                    let status = reply.withUnsafeMutableBufferPointer { output in
                        kl_backup_settings_receipt(id.baseAddress, id.count, generation,
                            output.baseAddress, output.count, &length)
                    }
                    try check(status == KL_OK)
                    return length
                }
                let cancelled = try selection.beginChange(settings: (presentation, "cancelled-change"))
                try refuses(.revoked) {
                    try selection.finishCancelledSelection(ticket: cancelled, settings: (presentation, "wrong-change"))
                }
                try check(!selection.canChange)
                try selection.finishCancelledSelection(ticket: cancelled, settings: (presentation, "cancelled-change"))
                try check((try? receiptLength(cancelled)) == 0)
                let ticket = try selection.beginChange(settings: (presentation, operation))
                try check((try? receiptLength(ticket)) == 0)
                selection.cancelChange(cancelled, presentation: presentation)
                try refuses(.conflict) {
                    try selection.beginChange(settings: (presentation, "competing-change"))
                }
                try refuses(.revoked) {
                    try selection.choose(external, ticket: ticket, settings: (presentation, "wrong-change"))
                }
                try selection.choose(external, ticket: ticket, settings: (presentation, operation))
                try check((try? receiptLength(ticket)) == operation.utf8.count)
                try check((try? receiptLength(ticket + 1)) == 0)
                try selection.useDefault(settings: (presentation, "immediate-default"))
                try check(selection.snapshot().isDefault)
                try check((try? receiptLength(selection.currentGeneration)) == "immediate-default".utf8.count)
                let rejected = try selection.beginChange(settings: (presentation, "bad-directory"))
                try refuses(.invalidGrant) {
                    try selection.choose(URL(string: "https://synthetic.invalid")!, ticket: rejected,
                                         settings: (presentation, "bad-directory"))
                }
                try check(selection.canChange)
                _ = try selection.beginChange(settings: (presentation, "dismissed-change"))
                try check(!selection.canChange)
                try check(kl_preferences_window_visibility(id.baseAddress, id.count, 0) == KL_OK)
                try check(selection.canChange)
                try check((try? receiptLength(ticket)) == 0)
            }
        }
        phase("generation-capabilities-checked")
        let store = MemoryStore(), backend = Backend(defaultURL)
        let manager = NativeBackupLocationSelection(store: store, backend: backend)
        let start = backend.counts
        for _ in 0..<100 { try check(manager.snapshot().isDefault && manager.snapshot().path == defaultURL.path) }
        try check(backend.counts == start)
        phase("default-probe-begin")
        manager.refreshAvailability(); try check(manager.snapshot().available)
        try probe(manager)
        phase("default-probe-end")
        phase("external-selection-begin")
        store.checkNextSave { try check(!backend.balanced) }
        try manager.choose(external)
        try check(backend.balanced)
        phase("external-selection-end")
        try check(!manager.snapshot().isDefault && manager.snapshot().available && manager.snapshot().path == external.path)
        let stored = try store.load()
        guard let stored,
              let legacyFields = try PropertyListSerialization.propertyList(from: stored, options: [], format: nil) as? [String: Any]
        else { throw ProbeError.failed }
        try check(legacyFields["version"] as? Int == 1 && legacyFields["path"] as? String == external.path)
        try check((legacyFields["bookmark"] as? Data)?.isEmpty == false)
        for name in ["line\nbreak", "control\u{1F}", "delete\u{7F}"] {
            try refuses(.invalidGrant) { try manager.choose(root.appendingPathComponent(name, isDirectory: true)) }
            let unchanged = try store.load(); try check(unchanged == stored && manager.snapshot().path == external.path)
        }
        phase("cold-load-begin")
        let cold = NativeBackupLocationSelection(store: store, backend: backend)
        let count = backend.counts
        for _ in 0..<100 { try check(!cold.snapshot().isDefault && cold.snapshot().path == external.path) }
        try check(backend.counts == count)
        cold.refreshAvailability(); try check(cold.snapshot().available)
        try probe(cold)
        phase("cold-load-end")
        phase("persistence-failure-begin")
        store.fail(true)
        try refuses(.unavailable) { try manager.choose(alternate) }
        try refuses(.unavailable) { try manager.useDefault() }
        try check(manager.snapshot().path == external.path && !manager.snapshot().isDefault && manager.snapshot().available)
        let actualStored = try store.load(); try check(actualStored == stored)
        store.fail(false)
        phase("persistence-failure-end")
        phase("grant-failure-begin")
        let defaultsBeforeFailures = backend.counts.0
        backend.set(stale: true)
        manager.refreshAvailability()
        try check(!manager.snapshot().available && manager.snapshot().path == external.path && !manager.snapshot().isDefault)
        try refuses(.staleBookmark) { try probe(manager) }
        try refuses(.staleBookmark) { try manager.choose(alternate) }
        let afterStale = try store.load(); try check(afterStale == stored)
        backend.set(stale: false); backend.set(denied: true)
        try refuses(.permissionDenied) { try probe(manager) }
        backend.set(denied: false)
        let offline = root.appendingPathComponent("offline", isDirectory: true)
        try FileManager.default.moveItem(at: external, to: offline)
        manager.refreshAvailability()
        try check(!manager.snapshot().available && !manager.snapshot().isDefault && manager.snapshot().path == external.path)
        try refuses(.notFound) { try probe(manager) }
        try check(backend.counts.0 == defaultsBeforeFailures)
        try FileManager.default.moveItem(at: offline, to: external)
        manager.refreshAvailability(); try check(manager.snapshot().available)
        phase("grant-failure-end")
        phase("business-and-revocation-begin")
        // Business errors do not classify a valid directory as offline.
        do { try manager.withSelectedDirectory { _, _ in throw ProbeError.business } }
        catch ProbeError.business {} catch { throw ProbeError.failed }
        try check(manager.snapshot().available && manager.canChange)
        try refuses(.revoked) { try manager.withSelectedDirectory { access, capability in
            access.revoke(capability)
        } }
        try check(!manager.snapshot().available && !manager.snapshot().isDefault && manager.snapshot().path == external.path)
        try check(manager.canChange)
        manager.refreshAvailability(); try check(manager.snapshot().available)
        try manager.withSelectedDirectory { _, _ in
            let beforeProbe = backend.counts
            manager.refreshAvailability()
            try check(backend.counts == beforeProbe && manager.snapshot().available)
            try refuses(.conflict) { try manager.choose(alternate) }
            try refuses(.conflict) { try manager.useDefault() }
            try check(manager.snapshot().path == external.path)
        }
        phase("business-and-revocation-end")
        phase("concurrent-resolution-begin")
        // Resolution/coordination callbacks run without the manager mutex. The
        // active owner lease also blocks changes before a directory FD exists.
        let entered = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0), done = DispatchSemaphore(value: 0)
        let outcome = Outcome(); backend.pause(entered, resume)
        DispatchQueue.global().async {
            do { try probe(manager); outcome.success() } catch {}
            done.signal()
        }
        try check(entered.wait(timeout: .now() + 5) == .success)
        let beforeBusyProbe = backend.counts
        manager.refreshAvailability()
        try check(backend.counts == beforeBusyProbe && manager.snapshot().available)
        try refuses(.conflict) { try manager.useDefault() }
        try refuses(.conflict) { try manager.choose(alternate) }
        try check(manager.snapshot().path == external.path)
        resume.signal(); try check(done.wait(timeout: .now() + 5) == .success && outcome.ok)
        phase("concurrent-resolution-end")
        phase("same-directory-setup")
        // A selected backup can legally be the vault's directory: two distinct
        // access owners must finish nested coordination without removing fences.
        let independent = NativeWriteDirectoryAccess(backend: backend)
        defer { independent.shutdown() }
        let capability = try independent.openBookmark(DirectoryWriteBookmark.restore(backend.bookmark(forSelected: external)))
        phase("same-directory-outer-coordinate-begin")
        try independent.withDirectory(capability) { vault in
            phase("same-directory-outer-entered")
            let purpose = vault.coordinationPurposeIdentifier
            try check(UUID(uuidString: purpose) != nil)
            try vault.withDescriptor { _ in
                phase("same-directory-selected-owner-begin")
                try manager.withSelectedDirectory { access, backup in
                    phase("same-directory-inner-coordinate-begin")
                    try access.withDirectory(backup) { lease in
                        phase("same-directory-inner-entered")
                        try check(lease.coordinationPurposeIdentifier == purpose)
                        try lease.withDescriptor { _ in () }
                    }
                    phase("same-directory-inner-coordinate-end")
                }
                phase("same-directory-selected-owner-end")
            }
        }
        phase("same-directory-outer-coordinate-end")
        phase("purpose-top-level-isolation-begin")
        let firstPurpose = try independent.withDirectory(capability) { $0.coordinationPurposeIdentifier }
        let secondPurpose = try independent.withDirectory(capability) { $0.coordinationPurposeIdentifier }
        try check(firstPurpose != secondPurpose && UUID(uuidString: secondPurpose) != nil)
        var throwingPurpose = ""
        try refuses(.conflict) { try independent.withDirectory(capability) { lease in
            throwingPurpose = lease.coordinationPurposeIdentifier
            throw FileAccessFailure.conflict
        } }
        let afterThrowing = try independent.withDirectory(capability) { $0.coordinationPurposeIdentifier }
        try check(afterThrowing != throwingPurpose && afterThrowing != secondPurpose)
        phase("purpose-top-level-isolation-end")
        phase("purpose-cross-thread-exclusion-begin")
        let parallel = NativeWriteDirectoryAccess(backend: backend)
        defer { parallel.shutdown() }
        let parallelCapability = try parallel.openBookmark(DirectoryWriteBookmark.restore(backend.bookmark(forSelected: external)))
        let waiting = DispatchSemaphore(value: 0), completed = DispatchSemaphore(value: 0)
        let parallelPurpose = PurposeOutcome(); var heldPurpose = ""
        try independent.withDirectory(capability) { lease in
            heldPurpose = lease.coordinationPurposeIdentifier
            DispatchQueue.global().async {
                waiting.signal()
                do { try parallel.withDirectory(parallelCapability) { parallelPurpose.capture($0.coordinationPurposeIdentifier) } }
                catch {}
                completed.signal()
            }
            try check(waiting.wait(timeout: .now() + 5) == .success)
            try check(completed.wait(timeout: .now() + 0.15) == .timedOut)
        }
        try check(completed.wait(timeout: .now() + 5) == .success)
        try check(parallelPurpose.value != nil && parallelPurpose.value != heldPurpose)
        phase("purpose-cross-thread-exclusion-end")
        try check(backend.balanced)
        phase("return-default-begin")
        phase("changing-selection-probe-begin")
        let choosingEntered = DispatchSemaphore(value: 0), choosingResume = DispatchSemaphore(value: 0), choosingDone = DispatchSemaphore(value: 0)
        let previousSelection = manager.snapshot()
        let choosingOutcome = Outcome(); backend.pause(choosingEntered, choosingResume)
        DispatchQueue.global().async {
            do { try manager.choose(alternate); choosingOutcome.success() } catch {}
            choosingDone.signal()
        }
        try check(choosingEntered.wait(timeout: .now() + 5) == .success)
        let beforeChangingProbe = backend.counts
        manager.refreshAvailability()
        try check(backend.counts == beforeChangingProbe && manager.snapshot().available && manager.snapshot().path == external.path)
        try check(manager.snapshot().generation == previousSelection.generation)
        choosingResume.signal(); try check(choosingDone.wait(timeout: .now() + 5) == .success && choosingOutcome.ok)
        let committedSelection = manager.snapshot()
        try check(committedSelection.path == alternate.path && committedSelection.generation != previousSelection.generation)
        phase("changing-selection-probe-end")
        try manager.useDefault(); try check(manager.snapshot().isDefault && manager.snapshot().available)
        let afterDefault = try store.load(); try check(afterDefault == nil)
        phase("return-default-end")
        phase("damaged-record-begin")
        // A damaged grant cannot silently become the private default. Its
        // display path is kept even though it is never used as authority.
        let broken = try PropertyListSerialization.data(fromPropertyList: ["version": 1, "path": external.path, "bookmark": Data("invalid".utf8)], format: .binary, options: 0)
        try store.save(broken)
        let damaged = NativeBackupLocationSelection(store: store, backend: backend)
        try refuses(.invalidGrant) { try probe(damaged) }
        try check(!damaged.snapshot().isDefault && !damaged.snapshot().available && damaged.snapshot().path == external.path)
        try store.save(Data("corrupt record".utf8))
        let unknown = NativeBackupLocationSelection(store: store, backend: backend)
        try check(!unknown.snapshot().isDefault && !unknown.snapshot().available && unknown.snapshot().path.isEmpty)
        try refuses(.invalidGrant) { try probe(unknown) }
        phase("damaged-record-end")
        phase("legacy-location-import-begin")
        let suite = "dev.keeplune.synthetic.backup-location.\(UUID())"
        guard let defaults = UserDefaults(suiteName: suite) else { throw ProbeError.failed }
        defer { defaults.removePersistentDomain(forName: suite) }
        let metadata = root.appendingPathComponent("metadata", isDirectory: true)
        try FileManager.default.createDirectory(at: metadata, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let key = "keeplune.backup.directory.selection.v1"
        let previous = try PropertyListSerialization.data(fromPropertyList: [
            "version": 1, "path": external.path, "bookmark": backend.bookmark(forSelected: external)
        ], format: .binary, options: 0)
        defaults.set(previous, forKey: key)
        let persistent = NativeBackupLocationSelection(
            store: RustBackupLocationStore(metadataDirectory: metadata, defaults: defaults), backend: backend)
        try check(!persistent.snapshot().isDefault && persistent.snapshot().path == external.path)
        try persistent.choose(alternate)
        guard let fresh = UserDefaults(suiteName: suite) else { throw ProbeError.failed }
        let restored = NativeBackupLocationSelection(
            store: RustBackupLocationStore(metadataDirectory: metadata, defaults: fresh), backend: backend)
        try check(!restored.snapshot().isDefault && restored.snapshot().path == alternate.path)
        try probe(restored); try check(restored.snapshot().available && backend.balanced)
        try check(fresh.data(forKey: key) == previous)
        let index = metadata.appendingPathComponent("backup-location-v1")
        let displaced = metadata.appendingPathComponent("displaced-synthetic-location")
        try FileManager.default.moveItem(at: index, to: displaced)
        let beforeMissing = backend.counts
        do { try probe(restored); throw ProbeError.failed }
        catch let error as NativeCoreFailure { try check(error.status == KL_NOT_FOUND) }
        try check(backend.counts == beforeMissing)
        try check(!restored.snapshot().available && !restored.snapshot().isDefault)
        try FileManager.default.moveItem(at: displaced, to: index)
        try probe(restored)
        try check(restored.snapshot().available && restored.snapshot().path == alternate.path)
        phase("legacy-location-import-end")
    }
}
