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
    return try lease.withDescriptor { try action(KlLocalScope(descriptor: $0, reserved: 0, callbacks: callbacks)) }
}
// App-owned directory location and permissions only; Rust selects backup policy.
enum NativeBackupDirectory {
    private static let selected = NativeBackupLocationSelection()
    static func defaultLocationURL() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return support.appendingPathComponent("Keeplune/Backups", isDirectory: true)
    }
    static func locationSnapshot() -> NativeBackupLocationSnapshot { selected.snapshot() }
    static func chooseLocation(_ url: URL) throws { try selected.choose(url) }
    static func useDefaultLocation() throws { try selected.useDefault() }
    static func refreshLocationAvailability() { selected.refreshAvailability() }
    static var currentGeneration: UInt64 { selected.currentGeneration }
    static func withSelectedDirectory<T>(expectedGeneration: UInt64, _ action: (NativeWriteDirectoryAccess, WriteDirectoryCapability) throws -> T) throws -> T {
        try selected.withSelectedDirectory(expectedGeneration: expectedGeneration, action)
    }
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
    var transport: [String: Any] { ["isDefault": isDefault, "path": path, "available": available] }
}
protocol NativeBackupLocationStore: Sendable {
    func load() throws -> Data?
    // Must leave the preceding selection intact when persistence fails.
    func save(_ value: Data?) throws
}
final class NativeBackupUserDefaultsStore: NativeBackupLocationStore, @unchecked Sendable {
    static let selectionKey = "keeplune.backup.directory.selection.v1"
    private let defaults: UserDefaults
    init(_ defaults: UserDefaults = .standard) { self.defaults = defaults }
    func load() throws -> Data? {
        guard let object = defaults.object(forKey: Self.selectionKey) else { return nil }
        guard let data = object as? Data else { throw FileAccessFailure.invalidGrant }
        return data
    }
    func save(_ value: Data?) throws {
        let preceding = defaults.object(forKey: Self.selectionKey)
        if let value { defaults.set(value, forKey: Self.selectionKey) }
        else { defaults.removeObject(forKey: Self.selectionKey) }
        guard defaults.synchronize() else {
            if let preceding { defaults.set(preceding, forKey: Self.selectionKey) }
            else { defaults.removeObject(forKey: Self.selectionKey) }
            _ = defaults.synchronize()
            throw FileAccessFailure.unavailable
        }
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
    private enum Selection: Sendable { case appDefault, external(bookmark: Data?, path: String) }
    private let mutex = NSLock()
    private let store: any NativeBackupLocationStore
    private let backend: any NativeBackupLocationBackend
    private let defaultPath: String
    private var selection: Selection
    private var available = false
    private var generation: UInt64 = 1
    private var active = 0
    private var changing = false
    init(store: any NativeBackupLocationStore = NativeBackupUserDefaultsStore(),
         backend: any NativeBackupLocationBackend = NativeBackupSystemLocationBackend()) {
        self.store = store; self.backend = backend; self.defaultPath = backend.defaultDisplayPath
        do {
            if let data = try store.load() { self.selection = Self.decode(data) }
            else { self.selection = .appDefault }
        } catch { self.selection = .external(bookmark: nil, path: "") }
    }
    private static func displayPath(_ value: String) -> String {
        guard !value.isEmpty, value.hasPrefix("/"),
              value.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value != 127 }),
              value.utf8.count <= 32768 else { return "" }
        return value
    }
    private static func decode(_ data: Data) -> Selection {
        guard data.count <= NativeWriteDirectoryAccess.maxBookmarkBytes + 65536,
              let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let record = object as? [String: Any] else { return .external(bookmark: nil, path: "") }
        let path = displayPath(record["path"] as? String ?? "")
        guard record["version"] as? Int == 1, let bookmark = record["bookmark"] as? Data,
              !path.isEmpty, bookmark.count <= NativeWriteDirectoryAccess.maxBookmarkBytes else {
            return .external(bookmark: nil, path: path)
        }
        return .external(bookmark: bookmark, path: path)
    }
    func snapshot() -> NativeBackupLocationSnapshot {
        mutex.lock(); defer { mutex.unlock() }
        switch selection {
        case .appDefault: return NativeBackupLocationSnapshot(isDefault: true, path: defaultPath, available: available)
        case let .external(_, path): return NativeBackupLocationSnapshot(isDefault: false, path: path, available: available)
        }
    }
    var currentGeneration: UInt64 {
        mutex.lock(); defer { mutex.unlock() }
        return generation
    }
    private func checkGeneration(_ expected: UInt64) throws {
        mutex.lock(); defer { mutex.unlock() }
        guard !changing, generation == expected else { throw FileAccessFailure.revoked }
    }
    private func beginChange() throws -> UInt64 {
        mutex.lock(); defer { mutex.unlock() }
        guard !changing, active == 0 else { throw FileAccessFailure.conflict }
        let next = generation.addingReportingOverflow(1)
        guard !next.overflow else { throw FileAccessFailure.resourceLimit }
        changing = true; return next.partialValue
    }
    private func abortChange() { mutex.lock(); changing = false; mutex.unlock() }
    private func publish(_ value: Selection, next: UInt64) {
        mutex.lock(); selection = value; generation = next; available = true; changing = false; mutex.unlock()
    }
    private func validate(_ pair: (NativeWriteDirectoryAccess, WriteDirectoryCapability)) throws {
        defer { pair.0.shutdown() }
        try pair.0.withDirectory(pair.1) { lease in try lease.withDescriptor { _ in () } }
    }
    func choose(_ url: URL) throws {
        let next = try beginChange(); var published = false
        defer { if !published { abortChange() } }
        guard url.isFileURL else { throw FileAccessFailure.invalidGrant }
        let path = Self.displayPath(url.standardizedFileURL.path)
        guard !path.isEmpty else { throw FileAccessFailure.invalidGrant }
        let bookmark = try backend.bookmark(forSelected: url)
        guard bookmark.count <= NativeWriteDirectoryAccess.maxBookmarkBytes else { throw FileAccessFailure.resourceLimit }
        try validate(backend.openExternal(bookmark))
        let data = try PropertyListSerialization.data(fromPropertyList: ["version": 1, "bookmark": bookmark, "path": path], format: .binary, options: 0)
        try store.save(data)
        publish(.external(bookmark: bookmark, path: path), next: next); published = true
    }
    func useDefault() throws {
        let next = try beginChange(); var published = false
        defer { if !published { abortChange() } }
        try validate(backend.openDefault())
        try store.save(nil)
        publish(.appDefault, next: next); published = true
    }
    private func finishLease(_ started: UInt64, availability: Bool?) {
        mutex.lock(); active -= 1
        if generation == started, let availability { available = availability }
        mutex.unlock()
    }
    private static func provesUnavailable(_ error: Error) -> Bool {
        guard let failure = error as? FileAccessFailure else { return false }
        switch failure {
        case .invalidGrant, .staleBookmark, .permissionDenied, .revoked, .notFound, .conflict: return true
        case .resourceLimit, .unavailable: return false
        }
    }
    private enum AvailabilityProbeSkipped: Error { case busy }
    func withSelectedDirectory<T>(_ action: (NativeWriteDirectoryAccess, WriteDirectoryCapability) throws -> T) throws -> T {
        try withSelectedDirectory(onlyWhenIdle: false, expectedGeneration: nil, action)
    }
    func withSelectedDirectory<T>(expectedGeneration: UInt64, _ action: (NativeWriteDirectoryAccess, WriteDirectoryCapability) throws -> T) throws -> T {
        try withSelectedDirectory(onlyWhenIdle: false, expectedGeneration: expectedGeneration, action)
    }
    private func withSelectedDirectory<T>(onlyWhenIdle: Bool, expectedGeneration: UInt64?, _ action: (NativeWriteDirectoryAccess, WriteDirectoryCapability) throws -> T) throws -> T {
        mutex.lock()
        if let expectedGeneration, expectedGeneration != generation {
            mutex.unlock(); throw FileAccessFailure.revoked
        }
        guard !changing && (!onlyWhenIdle || active == 0) else {
            mutex.unlock()
            if onlyWhenIdle { throw AvailabilityProbeSkipped.busy }
            throw FileAccessFailure.conflict
        }
        let next = active.addingReportingOverflow(1)
        guard !next.overflow else { mutex.unlock(); throw FileAccessFailure.resourceLimit }
        active = next.partialValue; let started = generation; let selected = selection
        mutex.unlock()
        let pair: (NativeWriteDirectoryAccess, WriteDirectoryCapability)
        do {
            try checkGeneration(started)
            switch selected {
            case .appDefault: pair = try backend.openDefault()
            case let .external(bookmark, _):
                guard let bookmark else { throw FileAccessFailure.invalidGrant }
                pair = try backend.openExternal(bookmark)
            }
        } catch { finishLease(started, availability: false); throw error }
        var outcomeAvailable: Bool? = nil
        defer { pair.0.shutdown(); finishLease(started, availability: outcomeAvailable) }
        do {
            try checkGeneration(started)
            let result = try action(pair.0, pair.1)
            try checkGeneration(started)
            guard pair.0.isCurrent(pair.1) else { throw FileAccessFailure.revoked }
            outcomeAvailable = true
            return result
        } catch {
            // A Rust business/authentication error is not evidence that the
            // selected directory went offline. Only platform failures/revocation
            // change its cached availability; they never change its selection.
            outcomeAvailable = pair.0.isCurrent(pair.1) && !Self.provesUnavailable(error)
            throw error
        }
    }

    func refreshAvailability() {
        mutex.lock(); let started = generation; mutex.unlock()
        do { try withSelectedDirectory(onlyWhenIdle: true, expectedGeneration: nil) { access, capability in
            try access.withDirectory(capability) { lease in try lease.withDescriptor { _ in () } }
        } } catch AvailabilityProbeSkipped.busy { return }
        catch {
            mutex.lock(); if generation == started && !changing && active == 0 { available = false }; mutex.unlock()
        }
    }
}

// Owns only platform capabilities: never a Binding, CoreBridge or business state.
private final class NativeSaveScopeProvider: @unchecked Sendable {
    let vaultAccess: NativeWriteDirectoryAccess
    let vault: WriteDirectoryCapability
    let recoveryAccess: NativeWriteDirectoryAccess
    let recovery: WriteDirectoryCapability
    init(_ vaultAccess: NativeWriteDirectoryAccess, _ vault: WriteDirectoryCapability,
         _ recoveryAccess: NativeWriteDirectoryAccess, _ recovery: WriteDirectoryCapability) {
        self.vaultAccess = vaultAccess; self.vault = vault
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
                    return try provider.vaultAccess.withDirectory(provider.vault) { vault in
                        try provider.recoveryAccess.withDirectory(provider.recovery) { recovery in
                            try withLocalDirectoryScope(vault) { v in
                                try withLocalDirectoryScope(recovery) { r in
                                    if requested == 3 {
                                        let absent = KlLocalScope(descriptor: -1, reserved: 0,
                                            callbacks: KlLocalCallbacks(context: nil, check: nil, publish: nil, io_denied: nil))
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
    init(host: UInt64, context: UInt64, token: KlSessionToken) { self.host = host; self.context = context; self.token = token }
    deinit { _ = kl_local_close(host, context) }
    func revoke(_ authority: UInt64) { _ = kl_local_revoke(host, context, authority) }
}

// Exact encrypted observation returned by Rust. Keep identity/fingerprint out of
// Dart and never construct a discard choice from a mutable UI projection.
struct NativeRecoveryObservation: Sendable {
    let disposition: UInt32
    fileprivate let sourceID: Data
    fileprivate let fingerprint: Data
}

struct NativeNewAttachment: Sendable {
    let name: String
    let data: Data
}

// Keep every Data borrow alive until the synchronous Rust call returns.
private func withNewAttachments<T>(_ attachments: [NativeNewAttachment],
                                   _ action: (UnsafePointer<KlNewAttachment>?, Int) throws -> T) throws -> T {
    var descriptors: [KlNewAttachment] = []
    func borrow(_ index: Int) throws -> T {
        if index == attachments.count {
            return try descriptors.withUnsafeBufferPointer { try action($0.baseAddress, $0.count) }
        }
        let name = Array(attachments[index].name.utf8)
        return try name.withUnsafeBufferPointer { name in
            try attachments[index].data.withUnsafeBytes { data in
                descriptors.append(KlNewAttachment(name: name.baseAddress, name_len: name.count,
                    data: data.bindMemory(to: UInt8.self).baseAddress, data_len: data.count))
                defer { descriptors.removeLast() }
                return try borrow(index + 1)
            }
        }
    }
    return try borrow(0)
}

struct NativeRecoveryRetirementObservation: Sendable {
    fileprivate let sourceID: Data
    fileprivate let fingerprint: Data
    func withNativeArguments<T>(_ action: (UnsafePointer<UInt8>?, UnsafePointer<UInt8>?) throws -> T) rethrows -> T {
        try sourceID.withUnsafeBytes { id in try fingerprint.withUnsafeBytes { hash in
            try action(id.bindMemory(to: UInt8.self).baseAddress, hash.bindMemory(to: UInt8.self).baseAddress)
        } }
    }
}

// Rust owns Dirty, revision, candidate identity and uncertain outcomes. This
// object holds scoped Native capabilities and exact observer cookies only.
final class NativeLocalWriteBinding: @unchecked Sendable {
    private let owner: LocalHandle
    private let vaultAccess: NativeWriteDirectoryAccess
    private let vault: WriteDirectoryCapability
    private let recoveryAccess: NativeWriteDirectoryAccess
    private let recovery: WriteDirectoryCapability
    private let vaultObserver: UUID
    private let recoveryObserver: UUID
    private let saveScopeMutex = NSLock()
    private var saveScopeRegistration: NativeSaveScopeRegistration?

    private init(owner: LocalHandle, authority: UInt64,
                 vaultAccess: NativeWriteDirectoryAccess, vault: WriteDirectoryCapability,
                 recoveryAccess: NativeWriteDirectoryAccess, recovery: WriteDirectoryCapability) throws {
        let first = try vaultAccess.observeRevocation(vault) { owner.revoke(authority) }
        do {
            let second = try recoveryAccess.observeRevocation(recovery) { owner.revoke(authority) }
            self.owner = owner; self.vaultAccess = vaultAccess; self.vault = vault
            self.recoveryAccess = recoveryAccess; self.recovery = recovery
            self.vaultObserver = first; self.recoveryObserver = second
        } catch {
            vaultAccess.removeRevocationObserver(first); owner.revoke(authority); throw error
        }
    }
    convenience init(host: UInt64, token: KlSessionToken, name: String, sourceID: Data,
                     vaultAccess: NativeWriteDirectoryAccess, vault: WriteDirectoryCapability,
                     recoveryAccess: NativeWriteDirectoryAccess, recovery: WriteDirectoryCapability) throws {
        guard kl_local_abi_version() == 1, sourceID.count == 32 else { throw NativeCoreFailure(status: UInt32(KL_UNSUPPORTED_FORMAT)) }
        var context: UInt64 = 0, authority: UInt64 = 0
        do {
            let status = try Self.scopes(vaultAccess, vault, recoveryAccess, recovery) { v, r in
                try Self.selection(name, sourceID) { n, count, id in
                    kl_local_bind(host, token, v, r, n, count, id, &context, &authority)
                }
            }
            guard status == KL_OK else { throw NativeCoreFailure(status: status) }
        } catch { if context != 0 { _ = kl_local_close(host, context) }; throw error }
        try self.init(owner: LocalHandle(host: host, context: context, token: token), authority: authority,
                      vaultAccess: vaultAccess, vault: vault, recoveryAccess: recoveryAccess, recovery: recovery)
    }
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
        return try Self(owner: LocalHandle(host: host, context: context, token: token), authority: authority,
                        vaultAccess: vaultAccess, vault: vault, recoveryAccess: recoveryAccess, recovery: recovery)
    }
    deinit {
        vaultAccess.removeRevocationObserver(vaultObserver)
        recoveryAccess.removeRevocationObserver(recoveryObserver)
    }
    private static func selection<T>(_ name: String, _ sourceID: Data,
                                     _ body: (UnsafePointer<UInt8>?, Int, UnsafePointer<UInt8>?) throws -> T) throws -> T {
        guard sourceID.count == 32 else { throw NativeCoreFailure(status: UInt32(KL_INVALID_ARGUMENT)) }
        let bytes = Array(name.utf8)
        return try bytes.withUnsafeBufferPointer { n in try sourceID.withUnsafeBytes { id in
            try body(n.baseAddress, n.count, id.bindMemory(to: UInt8.self).baseAddress)
        } }
    }
    private static func scopes<T>(_ vAccess: NativeWriteDirectoryAccess, _ vault: WriteDirectoryCapability,
                                  _ rAccess: NativeWriteDirectoryAccess, _ recovery: WriteDirectoryCapability,
                                  _ body: (KlLocalScope, KlLocalScope) throws -> T) throws -> T {
        try vAccess.withDirectory(vault) { v in try rAccess.withDirectory(recovery) { r in
            try withLocalDirectoryScope(v) { vs in try withLocalDirectoryScope(r) { rs in try body(vs, rs) } }
        } }
    }
    static func unlockSource(host: UInt64, source: UInt64, password: Data?, keyfile: Data?) throws -> KlSessionToken {
        var p = password ?? Data(), k = keyfile ?? Data(), token = KlSessionToken()
        defer { p.resetBytes(in: 0..<p.count); k.resetBytes(in: 0..<k.count) }
        let flags = (password == nil ? 0 : UInt32(KL_CREDENTIAL_PASSWORD)) | (keyfile == nil ? 0 : UInt32(KL_CREDENTIAL_KEY_FILE))
        let code = p.withUnsafeBytes { passwordBytes in k.withUnsafeBytes { keyBytes in
            kl_local_source_unlock(host, source, password == nil ? nil : passwordBytes.bindMemory(to: UInt8.self).baseAddress, passwordBytes.count,
                keyfile == nil ? nil : keyBytes.bindMemory(to: UInt8.self).baseAddress, keyBytes.count, flags, &token)
        } }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        return token
    }
    static func inspectRecovery(sourceID: Data, observed: Data,
                                access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability) throws -> NativeRecoveryObservation {
        guard sourceID.count == 32, observed.count <= NativeFileAccess.maxSnapshotBytes else {
            throw NativeCoreFailure(status: UInt32(KL_INVALID_ARGUMENT))
        }
        var info = KlLocalRecoveryInfo()
        let code = try access.withDirectory(capability) { lease in try withLocalDirectoryScope(lease) { scope in
            sourceID.withUnsafeBytes { identity in observed.withUnsafeBytes { original in
                kl_local_recovery_inspect(scope, identity.bindMemory(to: UInt8.self).baseAddress,
                    original.bindMemory(to: UInt8.self).baseAddress, original.count, &info)
            } }
        } }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        guard info.disposition <= 3, info.reserved == 0 else { throw NativeCoreFailure(status: UInt32(KL_INTERNAL)) }
        let fingerprint = withUnsafeBytes(of: info.fingerprint) { Data($0) }
        return NativeRecoveryObservation(disposition: info.disposition, sourceID: sourceID, fingerprint: fingerprint)
    }
    static func savedRecoveryObservation(sourceID: Data, observed: Data,
                                         access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability) throws -> NativeRecoveryRetirementObservation {
        let info = try inspectRecovery(sourceID: sourceID, observed: observed, access: access, capability: capability)
        guard info.disposition == 2 else { throw NativeCoreFailure(status: UInt32(KL_CONFLICT)) }
        return NativeRecoveryRetirementObservation(sourceID: sourceID, fingerprint: info.fingerprint)
    }

    // AlreadySaved only, with exact file/record witnesses; caller must have locked
    // or revoked sessions. Safe for automatic retirement of redundant records;
    // unsaved/conflicting records still require the separate user decision.
    static func retireSavedRecovery(_ observation: NativeRecoveryRetirementObservation, expectedHash: Data,
                                    name: String, reads: NativeFileAccess, read: FileCapability,
                                    writes: NativeWriteDirectoryAccess, vault: WriteDirectoryCapability,
                                    recoveryAccess: NativeWriteDirectoryAccess, recovery: WriteDirectoryCapability) throws {
        let before = try reads.read(read)
        guard before.observation.sha256 == expectedHash else { throw NativeCoreFailure(status: UInt32(KL_CONFLICT)) }
        let info = try inspectRecovery(sourceID: observation.sourceID, observed: before.bytes, access: recoveryAccess, capability: recovery)
        guard info.disposition == 2, info.fingerprint == observation.fingerprint else { throw NativeCoreFailure(status: UInt32(KL_CONFLICT)) }
        let code = try writes.withDirectory(vault) { lease in try withLocalDirectoryScope(lease) { scope in
            let bytes = Array(name.utf8)
            return bytes.withUnsafeBufferPointer { kl_local_file_recover(scope, $0.baseAddress, $0.count) }
        } }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        guard try reads.read(read).bytes == before.bytes else { throw NativeCoreFailure(status: UInt32(KL_CONFLICT)) }
        try retireRecovery(observation, access: recoveryAccess, capability: recovery)
        guard try reads.read(read).bytes == before.bytes else { throw NativeCoreFailure(status: UInt32(KL_CONFLICT)) }
    }

    static func observeRecoveryForRetirement(sourceID: Data, access: NativeWriteDirectoryAccess,
                                              capability: WriteDirectoryCapability) throws -> NativeRecoveryRetirementObservation {
        guard sourceID.count == 32 else { throw NativeCoreFailure(status: UInt32(KL_INVALID_ARGUMENT)) }
        var fingerprint = [UInt8](repeating: 0, count: 32)
        let code = try access.withDirectory(capability) { lease in try withLocalDirectoryScope(lease) { scope in
            sourceID.withUnsafeBytes { id in fingerprint.withUnsafeMutableBufferPointer { out in
                kl_local_recovery_observe(scope, id.bindMemory(to: UInt8.self).baseAddress, out.baseAddress)
            } }
        } }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        return NativeRecoveryRetirementObservation(sourceID: sourceID, fingerprint: Data(fingerprint))
    }
    // UI must first revoke/lock its editing session and require an explicit
    // discard choice. Encrypted archives are retained, never permanently purged.
    static func retireRecovery(_ observation: NativeRecoveryObservation,
                               access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability) throws {
        guard observation.disposition != 0 else { throw NativeCoreFailure(status: UInt32(KL_INVALID_ARGUMENT)) }
        try retireRecovery(NativeRecoveryRetirementObservation(sourceID: observation.sourceID, fingerprint: observation.fingerprint), access: access, capability: capability)
    }
    static func retireRecovery(_ observation: NativeRecoveryRetirementObservation,
                               access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability) throws {
        var attempted = false, code = UInt32(KL_STORAGE_UNAVAILABLE)
        do {
            try access.withDirectory(capability) { lease in try withLocalDirectoryScope(lease) { scope in
                attempted = true
                code = observation.sourceID.withUnsafeBytes { id in observation.fingerprint.withUnsafeBytes { hash in
                    kl_local_recovery_retire(scope, id.bindMemory(to: UInt8.self).baseAddress, hash.bindMemory(to: UInt8.self).baseAddress)
                } }
            } }
            guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        } catch {
            if attempted && (code == KL_OK || code == KL_COMMIT_UNCERTAIN) {
                throw NativeCoreFailure(status: UInt32(KL_COMMIT_UNCERTAIN))
            }
            throw error
        }
    }

    func acceptsSession(handle: UInt64, epoch: UInt64) -> Bool {
        owner.token.handle == handle && owner.token.epoch == epoch
    }
    // Platform transfer only. Rust owns staged bytes, limits and token lifetime.
    func stageAttachment(name: String, data: Data) throws -> String {
        let identity = try prepareSaveScopePort().scopeIdentity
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
        guard token[64] == 0, token.prefix(64).allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw NativeCoreFailure(status: UInt32(KL_INTERNAL))
        }
        return String(decoding: token.prefix(64), as: UTF8.self)
    }
    func discardStagedAttachment(_ token: String) throws {
        let identity = try prepareSaveScopePort().scopeIdentity
        let token = Array(token.utf8)
        let status = token.withUnsafeBufferPointer {
            kl_local_discard_staged_attachment(identity.host, identity.writer, identity.handle,
                identity.epoch, identity.registration, $0.baseAddress, $0.count)
        }
        guard status == KL_OK else { throw NativeCoreFailure(status: status) }
    }
    func discardStagedAttachments() throws {
        let identity = try prepareSaveScopePort().scopeIdentity
        let status = kl_local_discard_all_staged_attachments(identity.host, identity.writer,
            identity.handle, identity.epoch, identity.registration)
        guard status == KL_OK else { throw NativeCoreFailure(status: status) }
    }
    func state() throws -> KlLocalState {
        var state = KlLocalState()
        let code = kl_local_state(owner.host, owner.context, &state)
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        return state
    }
    func edit(entry: String, group: String? = nil, tags: Data? = nil,
              removals: [String] = [], fields: Data) throws {
        let id = Array(entry.utf8), destination = group.map { Array($0.utf8) }
        var json = fields
        var tagJSON = tags
        var removalJSON = removals.isEmpty ? nil : try JSONSerialization.data(withJSONObject: removals)
        defer {
            json.resetBytes(in: 0..<json.count)
            if tagJSON != nil { tagJSON!.resetBytes(in: 0..<tagJSON!.count) }
            if removalJSON != nil { removalJSON!.resetBytes(in: 0..<removalJSON!.count) }
        }
        if let removalJSON {
            let code = try recoveryAccess.withDirectory(recovery) { lease in try withLocalDirectoryScope(lease) { scope in
                id.withUnsafeBufferPointer { identity in json.withUnsafeBytes { input in
                    if let tagJSON {
                        return tagJSON.withUnsafeBytes { tags in
                            removalJSON.withUnsafeBytes { removes in
                                destination?.withUnsafeBufferPointer { target in
                                    kl_local_edit_with_removals(owner.host, owner.context, scope,
                                                                identity.baseAddress, identity.count,
                                                                target.baseAddress, target.count,
                                                                tags.bindMemory(to: UInt8.self).baseAddress, tags.count,
                                                                removes.bindMemory(to: UInt8.self).baseAddress, removes.count,
                                                                input.bindMemory(to: UInt8.self).baseAddress, input.count)
                                } ?? kl_local_edit_with_removals(owner.host, owner.context, scope,
                                                                 identity.baseAddress, identity.count,
                                                                 nil, 0,
                                                                 tags.bindMemory(to: UInt8.self).baseAddress, tags.count,
                                                                 removes.bindMemory(to: UInt8.self).baseAddress, removes.count,
                                                                 input.bindMemory(to: UInt8.self).baseAddress, input.count)
                            }
                        }
                    }
                    return removalJSON.withUnsafeBytes { removes in
                        destination?.withUnsafeBufferPointer { target in
                            kl_local_edit_with_removals(owner.host, owner.context, scope,
                                                        identity.baseAddress, identity.count,
                                                        target.baseAddress, target.count,
                                                        nil, 0,
                                                        removes.bindMemory(to: UInt8.self).baseAddress, removes.count,
                                                        input.bindMemory(to: UInt8.self).baseAddress, input.count)
                        } ?? kl_local_edit_with_removals(owner.host, owner.context, scope,
                                                         identity.baseAddress, identity.count,
                                                         nil, 0, nil, 0,
                                                         removes.bindMemory(to: UInt8.self).baseAddress, removes.count,
                                                         input.bindMemory(to: UInt8.self).baseAddress, input.count)
                    }
                } }
            } }
            guard code == KL_OK else { throw NativeCoreFailure(status: code) }
            return
        }
        let code = try recoveryAccess.withDirectory(recovery) { lease in try withLocalDirectoryScope(lease) { scope in
            id.withUnsafeBufferPointer { identity in json.withUnsafeBytes { input in
                if let tagJSON {
                    return tagJSON.withUnsafeBytes { tags in
                        destination?.withUnsafeBufferPointer { target in
                            kl_local_edit_with_tags(owner.host, owner.context, scope, identity.baseAddress, identity.count,
                                                    target.baseAddress, target.count,
                                                    tags.bindMemory(to: UInt8.self).baseAddress, tags.count,
                                                    input.bindMemory(to: UInt8.self).baseAddress, input.count)
                        } ?? kl_local_edit_with_tags(owner.host, owner.context, scope, identity.baseAddress, identity.count,
                                                     nil, 0, tags.bindMemory(to: UInt8.self).baseAddress, tags.count,
                                                     input.bindMemory(to: UInt8.self).baseAddress, input.count)
                    }
                }
                if let destination {
                    return destination.withUnsafeBufferPointer { target in
                        kl_local_edit_in_group(owner.host, owner.context, scope, identity.baseAddress, identity.count,
                                               target.baseAddress, target.count,
                                               input.bindMemory(to: UInt8.self).baseAddress, input.count)
                    }
                }
                return kl_local_edit(owner.host, owner.context, scope, identity.baseAddress, identity.count,
                                     input.bindMemory(to: UInt8.self).baseAddress, input.count)
            } }
        } }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
    }
    func mutate(_ input: Data) throws {
        var json = input
        defer { json.resetBytes(in: 0..<json.count) }
        let code = try recoveryAccess.withDirectory(recovery) { lease in try withLocalDirectoryScope(lease) { scope in
            json.withUnsafeBytes { bytes in kl_local_mutate(owner.host, owner.context, scope, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count) }
        } }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
    }
    func createEntry(_ input: Data, attachments: [NativeNewAttachment]) throws {
        guard attachments.count <= 8 else { throw NativeCoreFailure(status: UInt32(KL_RESOURCE_LIMIT)) }
        var json = input
        defer { json.resetBytes(in: 0..<json.count) }
        let code = try recoveryAccess.withDirectory(recovery) { lease in try withLocalDirectoryScope(lease) { scope in
            try withNewAttachments(attachments) { attachments, count in
                json.withUnsafeBytes { input in
                    kl_local_create_with_attachments(owner.host, owner.context, scope,
                        input.bindMemory(to: UInt8.self).baseAddress, input.count, attachments, count)
                }
            }
        } }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
    }
    func editEntry(_ input: Data, attachments: [NativeNewAttachment]) throws {
        guard attachments.count <= 8 else { throw NativeCoreFailure(status: UInt32(KL_RESOURCE_LIMIT)) }
        var json = input
        defer { json.resetBytes(in: 0..<json.count) }
        let code = try recoveryAccess.withDirectory(recovery) { lease in try withLocalDirectoryScope(lease) { scope in
            try withNewAttachments(attachments) { attachments, count in
                json.withUnsafeBytes { input in
                    kl_local_edit_with_attachments(owner.host, owner.context, scope,
                        input.bindMemory(to: UInt8.self).baseAddress, input.count, attachments, count)
                }
            }
        } }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
    }
    func changeCredentials(password: Data?, keyfile: Data?, revision: UInt64) throws {
        var p = password ?? Data(), k = keyfile ?? Data()
        defer { p.resetBytes(in: 0..<p.count); k.resetBytes(in: 0..<k.count) }
        let flags: UInt32 = (password == nil ? 0 : 1) | (keyfile == nil ? 0 : 2)
        let code = try recoveryAccess.withDirectory(recovery) { lease in try withLocalDirectoryScope(lease) { scope in
            p.withUnsafeBytes { p in k.withUnsafeBytes { k in
                kl_local_change_credentials(owner.host, owner.context, scope, revision,
                    password == nil ? nil : p.bindMemory(to: UInt8.self).baseAddress, p.count,
                    keyfile == nil ? nil : k.bindMemory(to: UInt8.self).baseAddress, k.count, flags)
            } }
        } }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
    }
    func addAttachment(entry: String, name: String, data: Data, revision: UInt64) throws {
        let id = Array(entry.utf8), name = Array(name.utf8)
        let code = try recoveryAccess.withDirectory(recovery) { lease in try withLocalDirectoryScope(lease) { scope in
            id.withUnsafeBufferPointer { id in name.withUnsafeBufferPointer { name in data.withUnsafeBytes { input in
                kl_local_attachment_add(owner.host, owner.context, scope, id.baseAddress, id.count, name.baseAddress, name.count,
                    input.bindMemory(to: UInt8.self).baseAddress, input.count, revision)
            } } }
        } }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
    }
    static func exportAttachment(host: UInt64, token: KlSessionToken, entry: String, name: String, revision: UInt64,
                                 access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability, filename: String) throws {
        let id = Array(entry.utf8), name = Array(name.utf8), filename = Array(filename.utf8)
        var attempted = false, code = UInt32(KL_STORAGE_UNAVAILABLE)
        do {
            try access.withDirectory(capability) { lease in try withLocalDirectoryScope(lease) { scope in
                attempted = true
                code = id.withUnsafeBufferPointer { id in name.withUnsafeBufferPointer { name in filename.withUnsafeBufferPointer { file in
                    kl_attachment_export(host, token, id.baseAddress, id.count, name.baseAddress, name.count, revision, scope, file.baseAddress, file.count)
                } } }
            } }
            guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        } catch {
            if attempted && (code == KL_OK || code == KL_COMMIT_UNCERTAIN) { throw NativeCoreFailure(status: UInt32(KL_COMMIT_UNCERTAIN)) }
            throw error
        }
    }
    // Exact Rust verification ticket; platform code only borrows capabilities
    // and preserves a completed-write witness across outer coordinator failure.
    func restoreVerifiedBackup(registration: UInt64, verifiedToken: UInt64, revision: UInt64,
                               locationGeneration: UInt64, limit: UInt32, password: Data) throws {
        var secret = password
        defer { secret.resetBytes(in: 0..<secret.count) }
        var attempted = false, code = UInt32(KL_STORAGE_UNAVAILABLE)
        do {
            try NativeBackupDirectory.withSelectedDirectory(expectedGeneration: locationGeneration) { backupAccess, backup in
                try Self.scopes(vaultAccess, vault, backupAccess, backup) { v, b in
                    try recoveryAccess.withDirectory(recovery) { lease in
                        try withLocalDirectoryScope(lease) { r in
                            attempted = true
                            code = secret.withUnsafeBytes { payload in
                                kl_local_restore_backup_verified(owner.host, owner.context, v, b, r,
                                    registration, verifiedToken, revision, limit,
                                    payload.bindMemory(to: UInt8.self).baseAddress, payload.count)
                            }
                        }
                    }
                }
            }
            guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        } catch {
            if attempted && (code == KL_OK || code == KL_COMMIT_UNCERTAIN) {
                throw NativeCoreFailure(status: UInt32(KL_COMMIT_UNCERTAIN))
            }
            throw error
        }
    }

    func restoreBackup(root: String, vaultID: String, limit: UInt32,
                       name: String, password: Data) throws {
        // This root is the app-owned backup workspace, never an external grant.
        let (access, capability) = try NativeWriteDirectoryAccess.forPrivateContainerDirectory(URL(fileURLWithPath: root, isDirectory: true))
        defer { access.shutdown() }
        try restoreBackup(backupAccess: access, backup: capability,
                          vaultID: vaultID, limit: limit, name: name, password: password)
    }
    func restoreBackup(backupAccess: NativeWriteDirectoryAccess, backup: WriteDirectoryCapability,
                       vaultID: String, limit: UInt32, name: String, password: Data) throws {
        let vaultBytes = Array(vaultID.utf8), nameBytes = Array(name.utf8)
        var secret = password
        defer { secret.resetBytes(in: 0..<secret.count) }
        var attempted = false, code = UInt32(KL_STORAGE_UNAVAILABLE)
        do {
            try Self.scopes(vaultAccess, vault, backupAccess, backup) { v, b in
                try recoveryAccess.withDirectory(recovery) { lease in
                    try withLocalDirectoryScope(lease) { r in
                        attempted = true
                        code = vaultBytes.withUnsafeBufferPointer { identity in
                            nameBytes.withUnsafeBufferPointer { entry in secret.withUnsafeBytes { payload in
                                kl_local_restore_backup_recovery(owner.host, owner.context, v, b, r,
                                    identity.baseAddress, identity.count, limit, entry.baseAddress, entry.count,
                                    payload.bindMemory(to: UInt8.self).baseAddress, payload.count)
                            } }
                        }
                    }
                }
            }
            guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        } catch {
            if attempted && (code == KL_OK || code == KL_COMMIT_UNCERTAIN) { throw NativeCoreFailure(status: UInt32(KL_COMMIT_UNCERTAIN)) }
            throw error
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
        let provider = NativeSaveScopeProvider(vaultAccess, vault, recoveryAccess, recovery)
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

    func save() throws {
        var attempted = false, code = UInt32(KL_STORAGE_UNAVAILABLE)
        do {
            try Self.scopes(vaultAccess, vault, recoveryAccess, recovery) { v, r in
                attempted = true; code = kl_local_save(owner.host, owner.context, v, r)
            }
            guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        } catch {
            // A lease/coordination failure after success cannot prove rollback.
            if attempted && (code == KL_OK || code == KL_COMMIT_UNCERTAIN) { throw NativeCoreFailure(status: UInt32(KL_COMMIT_UNCERTAIN)) }
            throw error
        }
    }
    func reconcile() throws { try reconcile(using: vaultAccess, capability: vault) }
    func reconcile(using access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability) throws {
        let code = try access.withDirectory(capability) { lease in try withLocalDirectoryScope(lease) { scope in
            kl_local_reconcile(owner.host, owner.context, scope)
        } }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
    }
    func reauthorized(vaultAccess: NativeWriteDirectoryAccess, vault: WriteDirectoryCapability,
                      recoveryAccess: NativeWriteDirectoryAccess, recovery: WriteDirectoryCapability) throws -> NativeLocalWriteBinding {
        // The caller explicitly chose reauthorization/recovery. Retire the old
        // cookie first, reconcile only known old/new bytes under the fresh grant,
        // then ask Core to rebind the still-unlocked model without marking saved.
        owner.revoke(try state().authority)
        try reconcile(using: vaultAccess, capability: vault)
        var authority: UInt64 = 0
        let code = try vaultAccess.withDirectory(vault) { lease in try withLocalDirectoryScope(lease) { scope in
            kl_local_reauthorize(owner.host, owner.context, scope, &authority)
        } }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        return try Self(owner: owner, authority: authority, vaultAccess: vaultAccess, vault: vault,
                        recoveryAccess: recoveryAccess, recovery: recovery)
    }
    static func restore(host: UInt64, source: UInt64, name: String, sourceID: Data,
                        password: Data?, keyfile: Data?, vaultAccess: NativeWriteDirectoryAccess,
                        vault: WriteDirectoryCapability, recoveryAccess: NativeWriteDirectoryAccess,
                        recovery: WriteDirectoryCapability) throws -> (NativeLocalWriteBinding, KlSessionToken) {
        guard kl_local_abi_version() == 1 else { throw NativeCoreFailure(status: UInt32(KL_UNSUPPORTED_FORMAT)) }
        var context: UInt64 = 0, authority: UInt64 = 0, token = KlSessionToken()
        var p = password ?? Data(), k = keyfile ?? Data()
        defer { p.resetBytes(in: 0..<p.count); k.resetBytes(in: 0..<k.count) }
        let flags = (password == nil ? 0 : UInt32(KL_CREDENTIAL_PASSWORD)) | (keyfile == nil ? 0 : UInt32(KL_CREDENTIAL_KEY_FILE))
        do {
            let code = try Self.scopes(vaultAccess, vault, recoveryAccess, recovery) { v, r in
                try Self.selection(name, sourceID) { n, count, id in
                    // Only the explicit restore action reaches here. Settle the
                    // interrupted file transaction before binding the original;
                    // encrypted draft authentication remains mandatory below.
                    let recovered = kl_local_file_recover(v, n, count)
                    guard recovered == KL_OK else { throw NativeCoreFailure(status: recovered) }
                    return p.withUnsafeBytes { pb in k.withUnsafeBytes { kb in
                        kl_local_restore(host, source, v, r, n, count, id,
                            password == nil ? nil : pb.bindMemory(to: UInt8.self).baseAddress, pb.count,
                            keyfile == nil ? nil : kb.bindMemory(to: UInt8.self).baseAddress, kb.count,
                            flags, &token, &context, &authority)
                    } }
                }
            }
            guard code == KL_OK else { throw NativeCoreFailure(status: code) }
            let binding = try Self(owner: LocalHandle(host: host, context: context, token: token), authority: authority,
                                   vaultAccess: vaultAccess, vault: vault, recoveryAccess: recoveryAccess, recovery: recovery)
            return (binding, token)
        } catch {
            if context != 0 { _ = kl_local_close(host, context) }
            if token.handle != 0 { _ = kl_session_close(host, token.handle) }
            throw error
        }
    }
}
