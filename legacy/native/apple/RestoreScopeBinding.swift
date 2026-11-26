import Foundation
import KeepluneNative

// Owned macOS file and directory leases only. Rust owns draft authentication, file
// transaction settlement, writer creation and recovery publication rules.
private final class NativeRestoreScopeProvider: @unchecked Sendable {
    let original: NativeVaultWriteAccess
    let recoveryAccess: NativeWriteDirectoryAccess
    let recovery: WriteDirectoryCapability
    init(_ original: NativeVaultWriteAccess,
         _ recoveryAccess: NativeWriteDirectoryAccess, _ recovery: WriteDirectoryCapability) {
        self.original = original
        self.recoveryAccess = recoveryAccess; self.recovery = recovery
    }
    func descriptor() -> KlRestoreScopePort {
        KlRestoreScopePort(abi_version: 1, reserved: 0,
            context: Unmanaged.passUnretained(self).toOpaque(),
            retain: { raw in _ = Unmanaged<NativeRestoreScopeProvider>.fromOpaque(raw!).retain() },
            release: { raw in Unmanaged<NativeRestoreScopeProvider>.fromOpaque(raw!).release() },
            with_scopes: { raw, action, context in
                guard let raw, let action else { return UInt32(KL_INVALID_ARGUMENT) }
                let provider = Unmanaged<NativeRestoreScopeProvider>.fromOpaque(raw).takeUnretainedValue()
                do {
                    return try provider.original.withScope { v in
                        try provider.recoveryAccess.withDirectory(provider.recovery) { recovery in
                            try withLocalDirectoryScope(recovery) { r in action(context, v, r) }
                        }
                    }
                } catch { return UInt32(KL_STALE_EPOCH) }
            })
    }
}

final class NativeRestoreScopeRegistration: @unchecked Sendable {
    let host: UInt64
    let source: UInt64
    let registration: UInt64
    private let provider: NativeRestoreScopeProvider
    private let mutex = NSLock()
    private var closed = false
    convenience init(host: UInt64, source: UInt64, sourceID: Data, name: String,
         vaultAccess: NativeWriteDirectoryAccess, vault: WriteDirectoryCapability,
         recoveryAccess: NativeWriteDirectoryAccess, recovery: WriteDirectoryCapability) throws {
        try self.init(host: host, source: source, sourceID: sourceID, name: name,
            original: .directory(vaultAccess, vault), recoveryAccess: recoveryAccess, recovery: recovery)
    }

    init(host: UInt64, source: UInt64, sourceID: Data, name: String,
         original: NativeVaultWriteAccess,
         recoveryAccess: NativeWriteDirectoryAccess, recovery: WriteDirectoryCapability) throws {
        guard sourceID.count == 32 else { throw NativeCoreFailure(status: UInt32(KL_INVALID_ARGUMENT)) }
        let provider = NativeRestoreScopeProvider(original, recoveryAccess, recovery)
        let nameBytes = Array(name.utf8)
        var registration: UInt64 = 0
        let code = nameBytes.withUnsafeBufferPointer { name in sourceID.withUnsafeBytes { identity in
            kl_restore_scope_register(host, source, identity.bindMemory(to: UInt8.self).baseAddress,
                name.baseAddress, name.count, provider.descriptor(), &registration)
        } }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        self.host = host; self.source = source; self.registration = registration; self.provider = provider
    }
    deinit { close() }
    @discardableResult
    func close() -> UInt32 {
        mutex.lock(); defer { mutex.unlock() }
        guard !closed else { return UInt32(KL_INVALID_HANDLE) }
        let status = kl_restore_scope_unregister(host, registration)
        closed = kl_scoped_release_status(status) == KL_OK
        return status
    }
    private func requireOpen() throws {
        mutex.lock(); defer { mutex.unlock() }
        guard !closed else { throw FileAccessFailure.revoked }
    }

    private func makeCandidate(token: KlSessionToken, writer: UInt64, authority: UInt64,
                               previous: NativeLocalWriteBinding?) throws -> NativeLocalWriteBinding {
        try NativeLocalWriteBinding.adoptEditing(host: host, token: token, context: writer, authority: authority,
            previous: previous, original: provider.original,
            recoveryAccess: provider.recoveryAccess, recovery: provider.recovery)
    }

    func installPendingWriter(token: KlSessionToken, writer: UInt64, authority: UInt64) throws -> NativeLocalWriteBinding {
        try requireOpen()
        let status = kl_restore_scope_unlock_check(host, source, registration, token, writer, authority)
        guard status == KL_OK else { throw NativeCoreFailure(status: status) }
        // Rust retains the pending receipt while native observers are installed.
        let candidate = try makeCandidate(token: token, writer: writer, authority: authority, previous: nil)
        candidate.claimEditingOwnership()
        return candidate
    }
    func checkEditing(token: KlSessionToken, writer: UInt64, authority: UInt64) throws {
        try requireOpen()
        let code = kl_restore_scope_editing_check(host, source, registration, token, writer, authority)
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
    }
    func adoptEditing(token: KlSessionToken, writer: UInt64, authority: UInt64,
                      previous: NativeLocalWriteBinding?) throws -> NativeLocalWriteBinding {
        try checkEditing(token: token, writer: writer, authority: authority)
        return try makeCandidate(token: token, writer: writer, authority: authority, previous: previous)
    }

}
