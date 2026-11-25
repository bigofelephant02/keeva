import Foundation
import KeepluneNative

// Formal production transport. No fixture callbacks, test switches or field model.
private final class LocalScopeOwner {
    let lease: NativeWriteDirectoryLease
    init(_ lease: NativeWriteDirectoryLease) { self.lease = lease }
}
private func localOwner(_ raw: UnsafeMutableRawPointer?) -> LocalScopeOwner {
    Unmanaged<LocalScopeOwner>.fromOpaque(raw!).takeUnretainedValue()
}
func withLocalDirectoryScope<T>(_ lease: NativeWriteDirectoryLease, _ action: (KlLocalScope) throws -> T) throws -> T {
    let owner = LocalScopeOwner(lease)
    defer { withExtendedLifetime(owner) {} }
    let callbacks = KlLocalCallbacks(context: Unmanaged.passUnretained(owner).toOpaque(), check: { raw in
        do { try localOwner(raw).lease.withDescriptor { _ in () }; return UInt32(KL_OK) }
        catch { return UInt32(KL_STALE_EPOCH) }
    }, publish: { raw, operation, context in
        guard let operation else { return UInt32(KL_INVALID_ARGUMENT) }
        do { return try localOwner(raw).lease.publish { _ in operation(context) } }
        catch { return UInt32(KL_STALE_EPOCH) }
    }, io_denied: { raw in localOwner(raw).lease.notePermissionDenied() })
    return try lease.withDescriptor { try action(KlLocalScope(descriptor: $0, reserved: 0, callbacks: callbacks, selected_file: nil)) }
}
// Exactly one original-file capability. The recovery and backup directories
// are separate leases, regardless of how the original was selected.
enum NativeVaultWriteAccess: Sendable {
    case directory(NativeWriteDirectoryAccess, WriteDirectoryCapability)
    case selectedFile(NativeFileAccess, FileCapability, sourceID: Data)

    func observeRevocation(_ callback: @escaping @Sendable () -> Void) throws -> UUID {
        switch self {
        case let .directory(access, capability): try access.observeRevocation(capability, callback)
        case let .selectedFile(access, capability, _): try access.observeRevocation(capability, callback)
        }
    }

    func removeRevocationObserver(_ observer: UUID) {
        switch self {
        case let .directory(access, _): access.removeRevocationObserver(observer)
        case let .selectedFile(access, _, _): access.removeRevocationObserver(observer)
        }
    }

    func withScope<T>(_ body: (KlLocalScope) throws -> T) throws -> T {
        switch self {
        case let .directory(access, capability):
            return try access.withDirectory(capability) { try withLocalDirectoryScope($0, body) }
        case let .selectedFile(access, capability, sourceID):
            return try access.withScopedURL(capability) { url in
                let lease = SelectedFileLease(access: access, capability: capability, url: url)
                return try lease.withScope(sourceID: sourceID, body)
            }
        }
    }

    func bookmark(for url: URL) throws -> Data {
        switch self {
        case let .directory(access, capability):
            return try access.withDirectory(capability) { lease in
                try lease.withDescriptor { _ in () }
                return try SecurityScopedBookmarks().issueBookmark(for: URL(fileURLWithPath: url.path), permission: .readOnly)
            }
        case let .selectedFile(access, capability, _):
            return try access.withScopedURL(capability) { selected in
                guard selected.standardizedFileURL == url.standardizedFileURL else {
                    throw FileAccessFailure.conflict
                }
                return try NativeRecoveryWorkspace.issueFileReference(SecurityScopedBookmarks(), for: selected, writableEligible: true)
            }
        }
    }
}

private final class SelectedFileAction {
    let action: () throws -> Void
    init(_ action: @escaping () throws -> Void) { self.action = action }
}

private final class SelectedFileLease {
    let access: NativeFileAccess
    let capability: FileCapability
    let url: URL
    var observed: FileObservation?

    init(access: NativeFileAccess, capability: FileCapability, url: URL) {
        self.access = access; self.capability = capability; self.url = url
    }

    static func from(_ raw: UnsafeMutableRawPointer?) -> SelectedFileLease {
        Unmanaged<SelectedFileLease>.fromOpaque(raw!).takeUnretainedValue()
    }

    private static func status(_ error: Error) -> UInt32 {
        switch error {
        case let failure as NativeCoreFailure: failure.status
        case SelectedVaultReplacementFailure.externalModification: UInt32(KL_EXTERNAL_MODIFICATION)
        case SelectedVaultReplacementFailure.commitUncertain: UInt32(KL_COMMIT_UNCERTAIN)
        case FileAccessFailure.revoked: UInt32(KL_STALE_EPOCH)
        case FileAccessFailure.conflict: UInt32(KL_CONFLICT)
        case FileAccessFailure.notFound: UInt32(KL_NOT_FOUND)
        case FileAccessFailure.resourceLimit: UInt32(KL_RESOURCE_LIMIT)
        default: UInt32(KL_STORAGE_UNAVAILABLE)
        }
    }

    func withScope<T>(sourceID: Data, _ body: (KlLocalScope) throws -> T) throws -> T {
        guard sourceID.count == 32 else { throw FileAccessFailure.invalidGrant }
        let context = Unmanaged.passUnretained(self).toOpaque()
        defer { withExtendedLifetime(self) {} }
        var ops = KlSelectedFileOps()
        ops.context = context
        withUnsafeMutableBytes(of: &ops.source_id) { $0.copyBytes(from: sourceID) }
        ops.read = { raw, receive, receiveContext in
            guard let receive else { return UInt32(KL_INVALID_ARGUMENT) }
            let lease = SelectedFileLease.from(raw)
            do {
                let read = try lease.access.read(lease.capability)
                lease.observed = read.observation
                return read.bytes.withUnsafeBytes { bytes in
                    receive(receiveContext, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count)
                }
            } catch { return SelectedFileLease.status(error) }
        }
        ops.replace = { raw, bytes, count, publish, publishContext in
            guard let bytes, let publish, count > 0, count <= NativeFileAccess.maxSnapshotBytes else {
                return UInt32(KL_INVALID_ARGUMENT)
            }
            let lease = SelectedFileLease.from(raw)
            guard let expected = lease.observed else { return UInt32(KL_CONFLICT) }
            do {
                _ = try SelectedVaultReplacement.replace(at: lease.url, matching: expected,
                    encrypted: Data(bytes: bytes, count: count)) { replace in
                        try withoutActuallyEscaping(replace) { action in
                            let box = SelectedFileAction(action)
                            let code = publish(publishContext, { raw in
                                let box = Unmanaged<SelectedFileAction>.fromOpaque(raw!).takeUnretainedValue()
                                do { try box.action(); return UInt32(KL_OK) }
                                catch { return SelectedFileLease.status(error) }
                            }, Unmanaged.passUnretained(box).toOpaque())
                            withExtendedLifetime(box) {}
                            guard code == KL_OK else { throw NativeCoreFailure(status: code) }
                        }
                    }
                return UInt32(KL_OK)
            } catch { return SelectedFileLease.status(error) }
        }
        let callbacks = KlLocalCallbacks(context: context, check: { raw in
            let lease = SelectedFileLease.from(raw)
            do { try lease.access.checkCurrent(lease.capability); return UInt32(KL_OK) }
            catch { return SelectedFileLease.status(error) }
        }, publish: { raw, action, actionContext in
            guard let action else { return UInt32(KL_INVALID_ARGUMENT) }
            let lease = SelectedFileLease.from(raw)
            do { return try lease.access.publish(lease.capability) { action(actionContext) } }
            catch { return SelectedFileLease.status(error) }
        }, io_denied: nil)
        return try withUnsafePointer(to: &ops) {
            try body(KlLocalScope(descriptor: -1, reserved: 0, callbacks: callbacks, selected_file: $0))
        }
    }
}

/// Settings operations backed by the shared Rust reservation and commit contract.
protocol BackupLocationSettingsAccess {
    static func locationSnapshot() -> NativeBackupLocationSnapshot
    static var canChangeLocation: Bool { get }
    static func refreshLocationAvailability()
    static func beginLocationChange(presentation: String, operation: String) throws -> UInt64
    static func cancelLocationChange(_ ticket: UInt64, presentation: String)
    static func finishDirectorySelection(_ selection: Result<URL?, FileAccessFailure>, ticket: UInt64, presentation: String, operation: String) throws -> Bool
    static func useDefaultLocation(presentation: String, operation: String) throws
}

// App-owned directory location and permissions only; Rust selects backup policy.
enum NativeBackupDirectory: BackupLocationSettingsAccess {
    private static let selected = NativeBackupLocationSelection(store: RustBackupLocationStore())
    static func defaultLocationURL() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return support.appendingPathComponent("Keeplune/Backups", isDirectory: true)
    }
    static func locationSnapshot() -> NativeBackupLocationSnapshot { selected.snapshot() }
    static var canChangeLocation: Bool { selected.canChange }
    static func beginLocationChange(presentation: String, operation: String) throws -> UInt64 {
        try selected.beginChange(settings: (presentation, operation))
    }
    static func cancelLocationChange(_ ticket: UInt64, presentation: String) {
        selected.cancelChange(ticket, presentation: presentation)
    }
    static func finishDirectorySelection(_ selection: Result<URL?, FileAccessFailure>, ticket: UInt64, presentation: String, operation: String) throws -> Bool {
        let settings = (presentation: presentation, operation: operation)
        if case .success(let url?) = selection {
            try selected.choose(url, ticket: ticket, settings: settings)
            return true
        }
        try selected.finishCancelledSelection(ticket: ticket, settings: settings)
        _ = try selection.get()
        return false
    }
    static func useDefaultLocation(presentation: String, operation: String) throws {
        try selected.useDefault(settings: (presentation, operation))
    }
    static func refreshLocationAvailability() { selected.refreshAvailability() }
    static func withSelectedDirectory<T>(_ action: (NativeWriteDirectoryAccess, WriteDirectoryCapability) throws -> T) throws -> T {
        try selected.withSelectedDirectory(action)
    }
    static func root() throws -> URL {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
        return try root(applicationSupport: support)
    }
    static func root(applicationSupport: URL) throws -> URL {
        let root = applicationSupport.appendingPathComponent("Keeplune/Backups", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        return root
    }
}


struct NativeBackupLocationSnapshot: Sendable {
    let isDefault: Bool
    // Display metadata only. Never used to acquire an external capability.
    let path: String
    let available: Bool
    let generation: UInt64
    var transport: [String: Any] { ["isDefault": isDefault, "path": path, "available": available] }
}
protocol NativeBackupLocationStore: Sendable {
    func load() throws -> Data?
    func loadCommitted() throws -> Data?
    func loadForSelection(_ state: UnsafeMutableRawPointer?) throws -> Data?
    // A failure after publication without exact readback is commit-uncertain.
    func save(_ value: Data?) throws
}
extension NativeBackupLocationStore {
    func loadCommitted() throws -> Data? { try load() }
    func loadForSelection(_ state: UnsafeMutableRawPointer?) throws -> Data? { try load() }
}

private final class LegacyBackupLocationPreference: @unchecked Sendable {
    static let selectionKey = "keeplune.backup.directory.selection.v1"
    private let defaults: UserDefaults
    init(_ defaults: UserDefaults = .standard) { self.defaults = defaults }
    func load() throws -> Data? {
        guard let object = defaults.object(forKey: Self.selectionKey) else { return nil }
        guard let data = object as? Data else { throw FileAccessFailure.invalidGrant }
        return data
    }

}

/// Rust persists the choice. AppKit resolves the opaque bookmark.
struct RustBackupLocationStore: NativeBackupLocationStore {
    private let legacy: LegacyBackupLocationPreference
    private let metadataDirectory: URL?

    init(metadataDirectory: URL? = nil, defaults: UserDefaults = .standard) {
        self.metadataDirectory = metadataDirectory
        self.legacy = LegacyBackupLocationPreference(defaults)
    }

    private func directory() throws -> [UInt8] {
        let url = try metadataDirectory ?? NativeRecoveryWorkspace.openForCurrentApplication().metadataDirectory
        return Array(url.path.utf8)
    }

    func load() throws -> Data? { try loadForSelection(nil) }

    func loadForSelection(_ state: UnsafeMutableRawPointer?) throws -> Data? {
        let path = try directory()
        var buffer = [UInt8](repeating: 0, count: NativeWriteDirectoryAccess.maxBookmarkBytes + 65536)
        var length = 0
        let status = withExtendedLifetime(legacy) {
            path.withUnsafeBufferPointer { path in
                buffer.withUnsafeMutableBufferPointer { buffer in
                    kl_backup_location_open(path.baseAddress, path.count, state, { raw, output, capacity, size in
                        guard let raw, let output, let size else { return UInt32(KL_INVALID_ARGUMENT) }
                        let store = Unmanaged<LegacyBackupLocationPreference>.fromOpaque(raw).takeUnretainedValue()
                        do {
                            let value = try store.load() ?? Data()
                            guard value.count <= capacity else { return UInt32(KL_RESOURCE_LIMIT) }
                            value.copyBytes(to: output, count: value.count)
                            size.pointee = value.count
                            return UInt32(KL_OK)
                        } catch { return UInt32(KL_STORAGE_UNAVAILABLE) }
                    }, Unmanaged.passUnretained(legacy).toOpaque(), buffer.baseAddress, buffer.count, &length)
                }
            }
        }
        guard status == KL_OK, length <= buffer.count else { throw NativeCoreFailure(status: status) }
        return length == 0 ? nil : Data(buffer.prefix(length))
    }

    func loadCommitted() throws -> Data? {
        let path = try directory()
        var buffer = [UInt8](repeating: 0, count: NativeWriteDirectoryAccess.maxBookmarkBytes + 65536)
        var length = 0
        let status = path.withUnsafeBufferPointer { path in
            buffer.withUnsafeMutableBufferPointer { buffer in
                kl_backup_location_read(path.baseAddress, path.count, buffer.baseAddress, buffer.count, &length)
            }
        }
        guard status == KL_OK, length <= buffer.count else { throw NativeCoreFailure(status: status) }
        return length == 0 ? nil : Data(buffer.prefix(length))
    }

    func save(_ value: Data?) throws {
        let path = try directory()
        let status = path.withUnsafeBufferPointer { directory in
            (value ?? Data()).withUnsafeBytes { reference in
                kl_backup_location_write(directory.baseAddress, directory.count,
                    reference.bindMemory(to: UInt8.self).baseAddress, reference.count, 0)
            }
        }
        guard status == KL_OK else { throw NativeCoreFailure(status: status) }
    }
}
protocol NativeBackupLocationBackend: Sendable {
    var defaultDisplayPath: String { get }
    func bookmark(forSelected url: URL) throws -> Data
    func openExternal(_ bookmark: Data) throws -> (NativeWriteDirectoryAccess, WriteDirectoryCapability)
    func openDefault() throws -> (NativeWriteDirectoryAccess, WriteDirectoryCapability)
}
struct NativeBackupSystemLocationBackend: NativeBackupLocationBackend {
    var defaultDisplayPath: String { NativeBackupDirectory.defaultLocationURL().path }
    func bookmark(forSelected url: URL) throws -> Data { try DirectoryWriteBookmark.forSelectedDirectory(url).storedData() }
    func openExternal(_ data: Data) throws -> (NativeWriteDirectoryAccess, WriteDirectoryCapability) {
        let bookmark = try DirectoryWriteBookmark.restore(data)
        let access = NativeWriteDirectoryAccess(backend: SecurityScopedWriteDirectories(withoutMounting: true))
        do { return (access, try access.openBookmark(bookmark)) }
        catch { access.shutdown(); throw error }
    }
    func openDefault() throws -> (NativeWriteDirectoryAccess, WriteDirectoryCapability) {
        try NativeWriteDirectoryAccess.forPrivateContainerDirectory(NativeBackupDirectory.root())
    }
}

// One owned platform selection. Locks cover metadata only, never resolution,
// coordination, persistence or a Rust callback. No descriptor is retained.
final class NativeBackupLocationSelection: @unchecked Sendable {
    private enum Selection: Sendable {
        case appDefault
        case external(bookmark: Data)
        case invalidExternal
    }
    private let store: any NativeBackupLocationStore
    private let backend: any NativeBackupLocationBackend
    private let defaultPath: String
    private let state: UnsafeMutableRawPointer?
    init(store: any NativeBackupLocationStore,
         backend: any NativeBackupLocationBackend = NativeBackupSystemLocationBackend()) {
        self.store = store; self.backend = backend; self.defaultPath = backend.defaultDisplayPath
        var created: UnsafeMutableRawPointer?
        let initialized = kl_backup_selection_create(&created) == KL_OK ? created : nil
        self.state = initialized
        guard let initialized else { return }
        do {
            let reference = try store.loadForSelection(initialized)
            _ = Self.observe(reference, state: initialized)
        } catch { /* No reference is available to present. */ }
    }
    deinit { kl_backup_selection_dispose(state) }

    private func transition(_ action: UInt32, expected: UInt64 = 0, observation: UInt32 = 0) throws -> (generation: UInt64, available: Bool) {
        guard let state else { throw FileAccessFailure.unavailable }
        var generation: UInt64 = 0
        var available: UInt32 = 0
        let status = kl_backup_selection_transition(state, action, expected, observation, &generation, &available)
        try checkStatus(status)
        return (generation, available == 1)
    }
    private func checkStatus(_ status: UInt32) throws {
        switch status {
        case UInt32(KL_OK): return
        case UInt32(KL_STALE_EPOCH): throw FileAccessFailure.revoked
        case UInt32(KL_COMMIT_UNCERTAIN): throw NativeCoreFailure(status: status)
        case UInt32(KL_CONFLICT): throw FileAccessFailure.conflict
        case UInt32(KL_RESOURCE_LIMIT): throw FileAccessFailure.resourceLimit
        default: throw FileAccessFailure.unavailable
        }
    }
    private final class DecodedReference {
        var selection: Selection = .invalidExternal
    }

    private static func decode(_ data: Data) -> Selection {
        let decoded = DecodedReference()
        let status = data.withUnsafeBytes { bytes in
            kl_backup_reference_decode(bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count,
                { raw, _, _, bookmark, bookmarkLength in
                    guard let raw, let bookmark else { return }
                    let decoded = Unmanaged<DecodedReference>.fromOpaque(raw).takeUnretainedValue()
                    decoded.selection = .external(bookmark: Data(bytes: bookmark, count: bookmarkLength))
                }, Unmanaged.passUnretained(decoded).toOpaque())
        }
        return status == KL_OK ? decoded.selection : .invalidExternal
    }

    private static func encode(path: String, bookmark: Data) throws -> Data {
        let pathBytes = Array(path.utf8)
        var encoded = Data(count: NativeWriteDirectoryAccess.maxBookmarkBytes + 65536)
        var length = 0
        let status = pathBytes.withUnsafeBufferPointer { path in
            bookmark.withUnsafeBytes { grant in
                encoded.withUnsafeMutableBytes { output in
                    kl_backup_reference_encode(path.baseAddress, path.count,
                        grant.bindMemory(to: UInt8.self).baseAddress, grant.count,
                        output.bindMemory(to: UInt8.self).baseAddress, output.count, &length)
                }
            }
        }
        guard status == KL_OK, length <= encoded.count else {
            switch status {
            case UInt32(KL_INVALID_ARGUMENT): throw FileAccessFailure.invalidGrant
            case UInt32(KL_RESOURCE_LIMIT): throw FileAccessFailure.resourceLimit
            default: throw FileAccessFailure.unavailable
            }
        }
        return Data(encoded.prefix(length))
    }

    private static func observe(_ reference: Data?, state: UnsafeMutableRawPointer?) -> UInt32 {
        (reference ?? Data()).withUnsafeBytes { bytes in
            kl_backup_selection_observe_reference(state, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count)
        }
    }

    private final class Presentation {
        var value = NativeBackupLocationSnapshot(isDefault: false, path: "", available: false, generation: 0)
        let defaultPath: String
        init(defaultPath: String) { self.defaultPath = defaultPath }
    }

    func snapshot() -> NativeBackupLocationSnapshot {
        try? recoverCommittedLocation()
        let presentation = Presentation(defaultPath: defaultPath)
        _ = withExtendedLifetime(presentation) {
            kl_backup_selection_presentation(state, { raw, isDefault, path, length, available, generation in
                guard let raw, let path else { return }
                let presentation = Unmanaged<Presentation>.fromOpaque(raw).takeUnretainedValue()
                let displayPath = isDefault ? presentation.defaultPath :
                    String(decoding: UnsafeBufferPointer(start: path, count: length), as: UTF8.self)
                presentation.value = NativeBackupLocationSnapshot(isDefault: isDefault, path: displayPath,
                    available: available, generation: generation)
            }, Unmanaged.passUnretained(presentation).toOpaque())
        }
        return presentation.value
    }
    var canChange: Bool { kl_backup_selection_can_change(state) == 1 }
    var currentGeneration: UInt64 {
        (try? transition(UInt32(KL_BACKUP_SELECTION_SNAPSHOT)).generation) ?? 0
    }
    private static let readback: KlBackupSelectionReadback = { raw, initial in
        guard let raw else { return UInt32(KL_INVALID_ARGUMENT) }
        let current = Unmanaged<NativeBackupLocationSelection>.fromOpaque(raw).takeUnretainedValue()
        do {
            let stored = try initial ? current.store.load() : current.store.loadCommitted()
            return NativeBackupLocationSelection.observe(stored, state: current.state)
        } catch { return UInt32(KL_STORAGE_UNAVAILABLE) }
    }

    func beginChange(settings: SettingsIdentity? = nil) throws -> UInt64 {
        guard let state else { throw FileAccessFailure.unavailable }
        var ticket: UInt64 = 0
        let status = withExtendedLifetime(self) {
            let context = Unmanaged.passUnretained(self).toOpaque()
            guard let settings else {
                return kl_backup_selection_reserve_change(state, Self.readback, context, &ticket)
            }
            return Array(settings.presentation.utf8).withUnsafeBufferPointer { presentation in
                Array(settings.operation.utf8).withUnsafeBufferPointer { operation in
                    kl_backup_settings_begin(
                        state, presentation.baseAddress, presentation.count,
                        operation.baseAddress, operation.count, Self.readback, context, &ticket)
                }
            }
        }
        try checkStatus(status)
        return ticket
    }

    func finishCancelledSelection(ticket: UInt64, settings: SettingsIdentity) throws {
        guard let state else { throw FileAccessFailure.unavailable }
        let status = Array(settings.presentation.utf8).withUnsafeBufferPointer { presentation in
            Array(settings.operation.utf8).withUnsafeBufferPointer { operation in
                kl_backup_settings_finish_change(
                    state, ticket, presentation.baseAddress, presentation.count,
                    operation.baseAddress, operation.count, nil, nil, nil)
            }
        }
        try checkStatus(status)
    }

    private func recoverCommittedLocation() throws {
        guard let state else { throw FileAccessFailure.unavailable }
        let status = withExtendedLifetime(self) {
            kl_backup_selection_recover(state, Self.readback, Unmanaged.passUnretained(self).toOpaque())
        }
        try checkStatus(status)
    }

    func cancelChange(_ ticket: UInt64, presentation: String? = nil) {
        if let state, let presentation {
            _ = Array(presentation.utf8).withUnsafeBufferPointer { id in
                kl_backup_settings_cancel(state, ticket, id.baseAddress, id.count)
            }
        } else {
            _ = try? transition(UInt32(KL_BACKUP_SELECTION_CANCEL_CHANGE), expected: ticket)
        }
    }

    private final class ChangeEffects {
        let prepare: () -> UInt32
        let persist: () -> UInt32
        init(prepare: @escaping () -> UInt32, persist: @escaping () -> UInt32) {
            self.prepare = prepare; self.persist = persist
        }
    }

    private typealias LocationCandidate = (
        reference: Data?,
        access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability
    )

    typealias SettingsIdentity = (presentation: String, operation: String)

    private func change(ticket: UInt64?, settings: SettingsIdentity?, _ prepare: @escaping () throws -> LocationCandidate) throws {
        guard let state else { throw FileAccessFailure.unavailable }
        let ticket = try settings == nil ? ticket ?? beginChange() : ticket
        var candidate: LocationCandidate?
        defer { candidate?.access.shutdown() }
        var issue: Error?
        let effects = ChangeEffects(prepare: {
            do { candidate = try prepare(); return UInt32(KL_OK) }
            catch { issue = error; return UInt32(KL_STORAGE_UNAVAILABLE) }
        }, persist: {
            guard let candidate else { return UInt32(KL_INVALID_ARGUMENT) }
            var write: Result<Void, Error>?
            do {
                try candidate.access.withDirectory(candidate.capability) { lease in
                    try lease.withDescriptor { _ in
                        write = Result { try self.store.save(candidate.reference) }
                    }
                }
                guard let write else { throw FileAccessFailure.unavailable }
                try write.get()
                let status = Self.observe(candidate.reference, state: state)
                return status == KL_OK ? UInt32(KL_OK) : UInt32(KL_COMMIT_UNCERTAIN)
            } catch {
                if case .success? = write { return UInt32(KL_COMMIT_UNCERTAIN) }
                let failure: Error
                if case let .failure(writeFailure)? = write { failure = writeFailure }
                else { failure = error }
                if let native = failure as? NativeCoreFailure, native.status == KL_COMMIT_UNCERTAIN {
                    return UInt32(KL_COMMIT_UNCERTAIN)
                }
                issue = failure
                return UInt32(KL_STORAGE_UNAVAILABLE)
            }
        })
        let prepareEffect: KlBackupSelectionEffect = { raw in
            guard let raw else { return UInt32(KL_INVALID_ARGUMENT) }
            return Unmanaged<ChangeEffects>.fromOpaque(raw).takeUnretainedValue().prepare()
        }
        let persistEffect: KlBackupSelectionEffect = { raw in
            guard let raw else { return UInt32(KL_INVALID_ARGUMENT) }
            return Unmanaged<ChangeEffects>.fromOpaque(raw).takeUnretainedValue().persist()
        }
        let status = withExtendedLifetime(effects) {
            let context = Unmanaged.passUnretained(effects).toOpaque()
            guard let settings else {
                guard let ticket else { return UInt32(KL_INTERNAL) }
                return kl_backup_selection_finish_change(state, ticket, prepareEffect, persistEffect, context)
            }
            return Array(settings.presentation.utf8).withUnsafeBufferPointer { presentation in
                Array(settings.operation.utf8).withUnsafeBufferPointer { operation in
                    guard let ticket else {
                        return kl_backup_settings_apply(
                            state, presentation.baseAddress, presentation.count,
                            operation.baseAddress, operation.count,
                            Self.readback, Unmanaged.passUnretained(self).toOpaque(),
                            prepareEffect, persistEffect, context)
                    }
                    return kl_backup_settings_finish_change(
                        state, ticket, presentation.baseAddress, presentation.count,
                        operation.baseAddress, operation.count, prepareEffect, persistEffect, context)
                }
            }
        }
        if let issue { throw issue }
        try checkStatus(status)
    }
    func choose(_ url: URL, ticket: UInt64? = nil, settings: SettingsIdentity? = nil) throws {
        try change(ticket: ticket, settings: settings) { [self] in
            guard url.isFileURL else { throw FileAccessFailure.invalidGrant }
            let path = url.standardizedFileURL.path
            let bookmark = try backend.bookmark(forSelected: url)
            let data = try Self.encode(path: path, bookmark: bookmark)
            let (access, capability) = try backend.openExternal(bookmark)
            return (data, access, capability)
        }
    }
    func useDefault(ticket: UInt64? = nil, settings: SettingsIdentity? = nil) throws {
        try change(ticket: ticket, settings: settings) { [self] in
            let (access, capability) = try backend.openDefault()
            return (nil, access, capability)
        }
    }
    private static func provesUnavailable(_ error: Error) -> Bool {
        guard let failure = error as? FileAccessFailure else { return false }
        switch failure {
        case .invalidGrant, .staleBookmark, .permissionDenied, .revoked, .notFound, .conflict: return true
        case .resourceLimit, .unavailable: return false
        }
    }
    private enum AvailabilityProbeSkipped: Error { case busy }

    private final class CommittedReference {
        let store: any NativeBackupLocationStore
        let state: UnsafeMutableRawPointer?
        let perform: (Selection) -> UInt32
        var selection: Selection?
        var failure: Error?

        init(_ store: any NativeBackupLocationStore, state: UnsafeMutableRawPointer?, perform: @escaping (Selection) -> UInt32) {
            self.store = store
            self.state = state
            self.perform = perform
        }

        func read() -> UInt32 {
            do {
                let stored = try store.loadCommitted()
                let status = NativeBackupLocationSelection.observe(stored, state: state)
                guard status == KL_OK else { return status }
                selection = stored.map(NativeBackupLocationSelection.decode) ?? .appDefault
                return UInt32(KL_OK)
            } catch {
                failure = error
                return UInt32(KL_STORAGE_UNAVAILABLE)
            }
        }
    }
    func withSelectedDirectory<T>(_ action: (NativeWriteDirectoryAccess, WriteDirectoryCapability) throws -> T) throws -> T {
        try withSelectedDirectory(onlyWhenIdle: false, expectedGeneration: nil, action)
    }
    func withSelectedDirectory<T>(expectedGeneration: UInt64, _ action: (NativeWriteDirectoryAccess, WriteDirectoryCapability) throws -> T) throws -> T {
        guard expectedGeneration != 0 else { throw FileAccessFailure.revoked }
        return try withSelectedDirectory(onlyWhenIdle: false, expectedGeneration: expectedGeneration, action)
    }
    private func withSelectedDirectory<T>(onlyWhenIdle: Bool, expectedGeneration: UInt64?, _ action: (NativeWriteDirectoryAccess, WriteDirectoryCapability) throws -> T) throws -> T {
        try recoverCommittedLocation()
        return try withoutActuallyEscaping(action) { action in
            var outcome: Result<T, Error>?
            let reference = CommittedReference(store, state: state) { [self] selected in
                let pair: (NativeWriteDirectoryAccess, WriteDirectoryCapability)
                do {
                    switch selected {
                    case .appDefault: pair = try backend.openDefault()
                    case let .external(bookmark): pair = try backend.openExternal(bookmark)
                    case .invalidExternal: throw FileAccessFailure.invalidGrant
                    }
                } catch {
                    outcome = .failure(error)
                    return UInt32(KL_BACKUP_SCOPE_UNAVAILABLE)
                }
                defer { pair.0.shutdown() }
                do {
                    let value = try action(pair.0, pair.1)
                    guard pair.0.isCurrent(pair.1) else { throw FileAccessFailure.revoked }
                    outcome = .success(value)
                    return UInt32(KL_BACKUP_SCOPE_AVAILABLE)
                } catch {
                    outcome = .failure(error)
                    return pair.0.isCurrent(pair.1) && !Self.provesUnavailable(error)
                        ? UInt32(KL_BACKUP_SCOPE_ACTION_FAILED_WITH_GRANT)
                        : UInt32(KL_BACKUP_SCOPE_UNAVAILABLE)
                }
            }
            let status = withExtendedLifetime(reference) {
                kl_backup_selection_with_lease(state, expectedGeneration ?? 0, onlyWhenIdle, { raw in
                    guard let raw else { return UInt32(KL_INVALID_ARGUMENT) }
                    return Unmanaged<CommittedReference>.fromOpaque(raw).takeUnretainedValue().read()
                }, { raw in
                    guard let raw else { return 0 }
                    let reference = Unmanaged<CommittedReference>.fromOpaque(raw).takeUnretainedValue()
                    guard let selection = reference.selection else { return 0 }
                    return reference.perform(selection)
                }, Unmanaged.passUnretained(reference).toOpaque())
            }
            if let failure = reference.failure { throw failure }
            do { try checkStatus(status) }
            catch FileAccessFailure.conflict where onlyWhenIdle { throw AvailabilityProbeSkipped.busy }
            guard let outcome else { throw FileAccessFailure.unavailable }
            return try outcome.get()
        }
    }

    func refreshAvailability() {
        do { try withSelectedDirectory(onlyWhenIdle: true, expectedGeneration: nil) { access, capability in
            try access.withDirectory(capability) { lease in try lease.withDescriptor { _ in () } }
        } } catch { return }
    }
}

// Owns only platform capabilities: never a Binding, CoreBridge or business state.
private final class NativeSaveScopeProvider: @unchecked Sendable {
    let original: NativeVaultWriteAccess
    let recoveryAccess: NativeWriteDirectoryAccess
    let recovery: WriteDirectoryCapability
    init(_ original: NativeVaultWriteAccess,
         _ recoveryAccess: NativeWriteDirectoryAccess, _ recovery: WriteDirectoryCapability) {
        self.original = original
        self.recoveryAccess = recoveryAccess; self.recovery = recovery
    }
    func descriptor() -> KlSaveScopePort {
        KlSaveScopePort(abi_version: 2, reserved: 0,
            context: Unmanaged.passUnretained(self).toOpaque(),
            retain: { raw in _ = Unmanaged<NativeSaveScopeProvider>.fromOpaque(raw!).retain() },
            release: { raw in Unmanaged<NativeSaveScopeProvider>.fromOpaque(raw!).release() },
            with_scopes: { raw, requested, action, context in
                guard let action, requested == 3 || requested == 7 else { return UInt32(KL_INVALID_ARGUMENT) }
                let provider = Unmanaged<NativeSaveScopeProvider>.fromOpaque(raw!).takeUnretainedValue()
                do {
                    return try provider.original.withScope { v in
                        try provider.recoveryAccess.withDirectory(provider.recovery) { recovery in
                            try withLocalDirectoryScope(recovery) { r in
                                if requested == 3 {
                                    let absent = KlLocalScope(descriptor: -1, reserved: 0,
                                        callbacks: KlLocalCallbacks(context: nil, check: nil, publish: nil, io_denied: nil), selected_file: nil)
                                    _ = action(context, v, r, absent)
                                    return UInt32(KL_OK)
                                }
                                do {
                                    return try NativeBackupDirectory.withSelectedDirectory { access, capability in
                                        try access.withDirectory(capability) { backup in
                                            try withLocalDirectoryScope(backup) { b in
                                                // Rust owns action result, backup policy and commit uncertainty.
                                                _ = action(context, v, r, b)
                                                return UInt32(KL_OK)
                                            }
                                        }
                                    }
                                } catch { return UInt32(KL_BACKUP_FAILED) }
                            }
                        }
                    }
                } catch { return UInt32(KL_STALE_EPOCH) }
            })
    }
}

struct NativeSaveScopeIdentity: Sendable {
    let host: UInt64
    let writer: UInt64
    let handle: UInt64
    let epoch: UInt64
    let registration: UInt64
}

// An exact transport cookie, independent of the Binding lifetime. Rust withdraws
// it on close/revocation; a late deinit cannot withdraw a newer registration.
final class NativeSaveScopeRegistration: @unchecked Sendable {
    private let host: UInt64
    private let writer: UInt64
    private let token: KlSessionToken
    private let identity: UInt64
    private let mutex = NSLock()
    private var withdrawn = false
    fileprivate init(host: UInt64, writer: UInt64, token: KlSessionToken, identity: UInt64) {
        self.host = host; self.writer = writer; self.token = token; self.identity = identity
    }
    fileprivate var isWithdrawn: Bool { mutex.lock(); defer { mutex.unlock() }; return withdrawn }
    var scopeIdentity: NativeSaveScopeIdentity {
        NativeSaveScopeIdentity(host: host, writer: writer, handle: token.handle,
                                epoch: token.epoch, registration: identity)
    }
    func unregister() throws {
        let status = kl_local_save_port_unregister(host, writer, token, identity)
        if status == KL_OK || status == KL_INVALID_HANDLE || status == KL_STALE_EPOCH {
            mutex.lock(); withdrawn = true; mutex.unlock()
        }
        guard status == KL_OK else { throw NativeCoreFailure(status: status) }
    }
    deinit { _ = kl_local_save_port_unregister(host, writer, token, identity) }
}

private final class LocalHandle: @unchecked Sendable {
    let host: UInt64
    let context: UInt64
    let token: KlSessionToken
    private let ownershipMutex = NSLock()
    private var ownsContext: Bool
    init(host: UInt64, context: UInt64, token: KlSessionToken, ownsContext: Bool) {
        self.host = host; self.context = context; self.token = token; self.ownsContext = ownsContext
    }
    func claimContextOwnership() { ownershipMutex.lock(); ownsContext = true; ownershipMutex.unlock() }
    deinit {
        ownershipMutex.lock(); let close = ownsContext; ownershipMutex.unlock()
        if close { _ = kl_local_close(host, context) }
    }
    @discardableResult
    func revoke(_ authority: UInt64) -> UInt32 { kl_local_revoke(host, context, authority) }
}

struct NativeWriterTransportIdentity: Sendable {
    let host: UInt64
    let writer: UInt64
    let handle: UInt64
    let epoch: UInt64
    let authority: UInt64
}

// Synchronous publication trampoline only. It retains no model or business
// state; Rust decides whether this exact saved revision may publish metadata.
private final class NativeSavedLocationPublication {
    let action: () throws -> Void
    var failure: Error?
    var invoked = false
    init(_ action: @escaping () throws -> Void) { self.action = action }
    func run() -> UInt32 {
        guard !invoked else { return UInt32(KL_INVALID_ARGUMENT) }
        invoked = true
        do { try action(); return UInt32(KL_OK) }
        catch { failure = error; return UInt32(KL_STORAGE_UNAVAILABLE) }
    }
}

// Rust owns Dirty, revision, candidate identity and uncertain outcomes. This
// object holds scoped Native capabilities and exact observer cookies only.
final class NativeLocalWriteBinding: @unchecked Sendable {
    private let owner: LocalHandle
    let boundAuthority: UInt64
    private let original: NativeVaultWriteAccess
    private let recoveryAccess: NativeWriteDirectoryAccess
    private let recovery: WriteDirectoryCapability
    private let vaultObserver: UUID
    private let recoveryObserver: UUID
    #if KEEPLUNE_LEGACY_HARNESS
    // Internal compatibility harness access to platform capabilities only.
    // These accessors do not exist in the product build.
    var legacyVaultAccess: NativeWriteDirectoryAccess {
        guard case let .directory(access, _) = original else { preconditionFailure("Expected directory scope") }
        return access
    }
    var legacyVault: WriteDirectoryCapability {
        guard case let .directory(_, capability) = original else { preconditionFailure("Expected directory scope") }
        return capability
    }
    var legacyRecoveryAccess: NativeWriteDirectoryAccess { recoveryAccess }
    var legacyRecovery: WriteDirectoryCapability { recovery }
    #endif
    private let saveScopeMutex = NSLock()
    private var saveScopeRegistration: NativeSaveScopeRegistration?

    private init(owner: LocalHandle, authority: UInt64,
                 original: NativeVaultWriteAccess,
                 recoveryAccess: NativeWriteDirectoryAccess, recovery: WriteDirectoryCapability) throws {
        let first = try original.observeRevocation { owner.revoke(authority) }
        do {
            let second = try recoveryAccess.observeRevocation(recovery) { owner.revoke(authority) }
            self.owner = owner; self.boundAuthority = authority; self.original = original
            self.recoveryAccess = recoveryAccess; self.recovery = recovery
            self.vaultObserver = first; self.recoveryObserver = second
        } catch {
            original.removeRevocationObserver(first); owner.revoke(authority); throw error
        }
    }
    #if KEEPLUNE_LEGACY_HARNESS
    static func adoptRestored(host: UInt64, token: KlSessionToken, context: UInt64, authority: UInt64,
                              vaultAccess: NativeWriteDirectoryAccess, vault: WriteDirectoryCapability,
                              recoveryAccess: NativeWriteDirectoryAccess, recovery: WriteDirectoryCapability) throws -> NativeLocalWriteBinding {
        guard context != 0, authority != 0 else { throw FileAccessFailure.invalidGrant }
        var state = KlLocalState(), session = KlSessionStatus()
        let status = kl_local_state(host, context, &state)
        guard status == KL_OK else { throw NativeCoreFailure(status: status) }
        guard state.authority == authority,
              kl_session_status(host, token.handle, &session) == KL_OK,
              session.unlocked == 1, session.epoch == token.epoch else { throw FileAccessFailure.revoked }
        return try Self(owner: LocalHandle(host: host, context: context, token: token, ownsContext: true), authority: authority,
                        original: .directory(vaultAccess, vault), recoveryAccess: recoveryAccess, recovery: recovery)
    }
    #endif
    var writerHandle: UInt64 { owner.context }
    var transportIdentity: NativeWriterTransportIdentity {
        NativeWriterTransportIdentity(host: owner.host, writer: owner.context,
            handle: owner.token.handle, epoch: owner.token.epoch, authority: boundAuthority)
    }
    func claimEditingOwnership() { owner.claimContextOwnership() }
    @discardableResult
    func revokeBoundAuthority() -> UInt32 { owner.revoke(boundAuthority) }
    #if KEEPLUNE_LEGACY_HARNESS
    static func adoptEditing(host: UInt64, token: KlSessionToken, context: UInt64, authority: UInt64,
                             previous: NativeLocalWriteBinding?,
                             vaultAccess: NativeWriteDirectoryAccess, vault: WriteDirectoryCapability,
                             recoveryAccess: NativeWriteDirectoryAccess, recovery: WriteDirectoryCapability) throws -> NativeLocalWriteBinding {
        try adoptEditing(host: host, token: token, context: context, authority: authority,
            previous: previous, original: .directory(vaultAccess, vault),
            recoveryAccess: recoveryAccess, recovery: recovery)
    }
    #endif

    static func adoptEditing(host: UInt64, token: KlSessionToken, context: UInt64, authority: UInt64,
                             previous: NativeLocalWriteBinding?,
                             original: NativeVaultWriteAccess,
                             recoveryAccess: NativeWriteDirectoryAccess, recovery: WriteDirectoryCapability) throws -> NativeLocalWriteBinding {
        guard context != 0, authority != 0 else { throw FileAccessFailure.invalidGrant }
        var state = KlLocalState(), session = KlSessionStatus()
        let code = kl_local_state(host, context, &state)
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        guard state.authority == authority,
              kl_session_status(host, token.handle, &session) == KL_OK,
              session.unlocked == 1, session.epoch == token.epoch else { throw FileAccessFailure.revoked }
        let owner: LocalHandle
        if let previous {
            guard previous.owner.host == host, previous.owner.context == context,
                  previous.owner.token.handle == token.handle, previous.owner.token.epoch == token.epoch else {
                throw FileAccessFailure.invalidGrant
            }
            owner = previous.owner
        } else {
            // Rust retains provisional ownership until confirm. Failed observer
            // installation must not close a later authority unconditionally.
            owner = LocalHandle(host: host, context: context, token: token, ownsContext: false)
        }
        return try Self(owner: owner, authority: authority, original: original,
                        recoveryAccess: recoveryAccess, recovery: recovery)
    }
    deinit {
        original.removeRevocationObserver(vaultObserver)
        recoveryAccess.removeRevocationObserver(recoveryObserver)
    }
    func acceptsSession(handle: UInt64, epoch: UInt64) -> Bool {
        owner.token.handle == handle && owner.token.epoch == epoch
    }
    // Platform transfer only. Rust owns staged bytes, limits and token lifetime.
    func stageAttachment(name: String, data: Data, identity: NativeSaveScopeIdentity) throws -> String {
        let name = Array(name.utf8)
        var token = [UInt8](repeating: 0, count: 65)
        let status = name.withUnsafeBufferPointer { name in
            data.withUnsafeBytes { bytes in
                token.withUnsafeMutableBufferPointer { output in
                    kl_local_stage_attachment(identity.host, identity.writer, identity.handle,
                        identity.epoch, identity.registration, name.baseAddress, name.count,
                        bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count,
                        output.baseAddress, output.count)
                }
            }
        }
        guard status == KL_OK else { throw NativeCoreFailure(status: status) }
        return try Self.attachmentToken(token)
    }

    private static func attachmentToken(_ token: [UInt8]) throws -> String {
        guard token[64] == 0, token.prefix(64).allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw NativeCoreFailure(status: UInt32(KL_INTERNAL))
        }
        return String(decoding: token.prefix(64), as: UTF8.self)
    }
    private final class AttachmentWitness {
        let confirm: () -> Bool
        init(_ confirm: @escaping () -> Bool) { self.confirm = confirm }
    }

    func stageAttachment(name: String, descriptor: Int32, identity: NativeSaveScopeIdentity,
                         confirm: () -> Bool) throws -> (token: String, size: Int) {
        let name = Array(name.utf8)
        var token = [UInt8](repeating: 0, count: 65)
        var size = 0
        let status = withoutActuallyEscaping(confirm) { confirm in
            let witness = AttachmentWitness(confirm)
            return withExtendedLifetime(witness) {
                name.withUnsafeBufferPointer { name in
                    token.withUnsafeMutableBufferPointer { output in
                        kl_local_stage_attachment_verified_fd(identity.host, identity.writer, identity.handle,
                            identity.epoch, identity.registration, name.baseAddress, name.count,
                            descriptor, output.baseAddress, output.count, &size, { raw in
                                guard let raw else { return false }
                                return Unmanaged<AttachmentWitness>.fromOpaque(raw).takeUnretainedValue().confirm()
                            }, Unmanaged.passUnretained(witness).toOpaque())
                    }
                }
            }
        }
        guard status == KL_OK else { throw NativeCoreFailure(status: status) }
        return (try Self.attachmentToken(token), size)
    }

    func savedFileBookmark(for url: URL) throws -> Data { try original.bookmark(for: url) }

    func checkSavedLocation(revision: UInt64) throws {
        let code = kl_local_saved_location_check(owner.host, owner.context, owner.token,
            boundAuthority, revision)
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
    }
    func publishSavedLocation(revision: UInt64, action: () throws -> Void) throws {
        try withoutActuallyEscaping(action) { escaped in
            let publication = NativeSavedLocationPublication(escaped)
            let code = kl_local_saved_location_publish(owner.host, owner.context, owner.token,
                boundAuthority, revision, { raw in
                    guard let raw else { return UInt32(KL_INVALID_ARGUMENT) }
                    return Unmanaged<NativeSavedLocationPublication>.fromOpaque(raw).takeUnretainedValue().run()
                }, Unmanaged.passUnretained(publication).toOpaque())
            withExtendedLifetime(publication) {}
            if let failure = publication.failure { throw failure }
            guard code == KL_OK else { throw NativeCoreFailure(status: code) }
            guard publication.invoked else { throw NativeCoreFailure(status: UInt32(KL_INTERNAL)) }
        }
    }

    // Explicit preparation only. The current save path continues to require its
    // existing backup admission; registration does not initiate a transaction.
    func prepareSaveScopePort() throws -> NativeSaveScopeRegistration {
        saveScopeMutex.lock(); defer { saveScopeMutex.unlock() }
        var session = KlSessionStatus()
        let sessionStatus = kl_session_status(owner.host, owner.token.handle, &session)
        guard sessionStatus == KL_OK else { throw NativeCoreFailure(status: sessionStatus) }
        guard session.unlocked == 1, session.epoch == owner.token.epoch else {
            throw NativeCoreFailure(status: UInt32(KL_STALE_EPOCH))
        }
        if let registration = saveScopeRegistration, !registration.isWithdrawn { return registration }
        let provider = NativeSaveScopeProvider(original, recoveryAccess, recovery)
        var identity: UInt64 = 0
        let status = kl_local_save_port_register(owner.host, owner.context, owner.token,
                                                provider.descriptor(), &identity)
        withExtendedLifetime(provider) {}
        guard status == KL_OK else { throw NativeCoreFailure(status: status) }
        let registration = NativeSaveScopeRegistration(host: owner.host, writer: owner.context,
                                                       token: owner.token, identity: identity)
        saveScopeRegistration = registration
        return registration
    }

    func existingSaveScopeIdentity(registration: UInt64) throws -> NativeSaveScopeIdentity {
        saveScopeMutex.lock(); defer { saveScopeMutex.unlock() }
        guard let scope = saveScopeRegistration, !scope.isWithdrawn,
              scope.scopeIdentity.registration == registration else {
            throw FileAccessFailure.revoked
        }
        return scope.scopeIdentity
    }

}
