import Foundation
import KeepluneNative

// Shared by the actual platform mutation entry and the strict Swift harness.
// Snapshot admission is independent of the automatic daily-backup preference.
enum NativeMutationRisk {
    static func requiresSnapshot(_ input: Data) -> Bool {
        guard let object = try? JSONSerialization.jsonObject(with: input) as? [String: Any] else { return false }
        return requiresSnapshot(object)
    }
    private static func requiresSnapshot(_ object: [String: Any]) -> Bool {
        guard let kind = object["kind"] as? String else { return false }
        if kind == "edit_metadata" {
            return ["history_max_items", "history_max_size"].contains {
                object[$0] != nil && !(object[$0] is NSNull)
            }
        }
        if kind == "batch" {
            return (object["operations"] as? [[String: Any]] ?? []).contains { requiresSnapshot($0) }
        }
        return ["delete_entry", "delete_group", "empty_recycle_bin"].contains(kind)
    }
}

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
                                        let root = try NativeBackupDirectory.root()
                                        let (access, capability) = try NativeWriteDirectoryAccess.forPrivateContainerDirectory(root)
                                        defer { access.shutdown() }
                                        return try access.withDirectory(capability) { backup in
                                            try withLocalDirectoryScope(backup) { b in
                                                // Rust owns action result, backup policy and commit uncertainty.
                                                _ = action(context, v, r, b)
                                                return UInt32(KL_OK)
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
