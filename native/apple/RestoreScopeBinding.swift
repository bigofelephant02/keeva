import Foundation
import KeepluneNative

// Owned macOS directory leases only. Rust owns draft authentication, file
// transaction settlement, writer creation and recovery publication rules.
private final class NativeRestoreScopeProvider: @unchecked Sendable {
    let vaultAccess: NativeWriteDirectoryAccess
    let vault: WriteDirectoryCapability
    let recoveryAccess: NativeWriteDirectoryAccess
    let recovery: WriteDirectoryCapability
    init(_ vaultAccess: NativeWriteDirectoryAccess, _ vault: WriteDirectoryCapability,
         _ recoveryAccess: NativeWriteDirectoryAccess, _ recovery: WriteDirectoryCapability) {
        self.vaultAccess = vaultAccess; self.vault = vault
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
                    return try provider.vaultAccess.withDirectory(provider.vault) { vault in
                        try provider.recoveryAccess.withDirectory(provider.recovery) { recovery in
                            try withLocalDirectoryScope(vault) { v in
                                try withLocalDirectoryScope(recovery) { r in
                                    return action(context, v, r)
                                }
                            }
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
    init(host: UInt64, source: UInt64, sourceID: Data, name: String,
         vaultAccess: NativeWriteDirectoryAccess, vault: WriteDirectoryCapability,
         recoveryAccess: NativeWriteDirectoryAccess, recovery: WriteDirectoryCapability) throws {
        guard sourceID.count == 32 else { throw NativeCoreFailure(status: UInt32(KL_INVALID_ARGUMENT)) }
        let provider = NativeRestoreScopeProvider(vaultAccess, vault, recoveryAccess, recovery)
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
        mutex.lock()
        guard !closed else { mutex.unlock(); return UInt32(KL_INVALID_HANDLE) }
        closed = true
        mutex.unlock()
        return kl_restore_scope_unregister(host, registration)
    }
    func adopt(token: KlSessionToken, writer: UInt64, authority: UInt64) throws -> NativeLocalWriteBinding {
        mutex.lock(); let available = !closed; mutex.unlock()
        guard available else { throw FileAccessFailure.revoked }
        // Install observers without taking context ownership. Rust still owns
        // the exact restored receipt until the one-use claim succeeds.
        let candidate = try NativeLocalWriteBinding.adoptEditing(host: host, token: token,
            context: writer, authority: authority, previous: nil,
            vaultAccess: provider.vaultAccess, vault: provider.vault,
            recoveryAccess: provider.recoveryAccess, recovery: provider.recovery)
        let code = kl_restore_scope_unlock_claim(host, source, registration, token, writer, authority)
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        candidate.claimEditingOwnership()
        return candidate
    }
    func checkEditing(token: KlSessionToken, writer: UInt64, authority: UInt64) throws {
        mutex.lock(); let available = !closed; mutex.unlock()
        guard available else { throw FileAccessFailure.revoked }
        let code = kl_restore_scope_editing_check(host, source, registration, token, writer, authority)
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
    }
    func claimEditing(token: KlSessionToken, writer: UInt64, authority: UInt64) throws {
        mutex.lock(); let available = !closed; mutex.unlock()
        guard available else { throw FileAccessFailure.revoked }
        let code = kl_restore_scope_editing_claim(host, source, registration, token, writer, authority)
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
    }
    func adoptEditing(token: KlSessionToken, writer: UInt64, authority: UInt64,
                      previous: NativeLocalWriteBinding?) throws -> NativeLocalWriteBinding {
        mutex.lock(); let available = !closed; mutex.unlock()
        guard available else { throw FileAccessFailure.revoked }
        try checkEditing(token: token, writer: writer, authority: authority)
        return try NativeLocalWriteBinding.adoptEditing(host: host, token: token, context: writer, authority: authority,
            previous: previous, vaultAccess: provider.vaultAccess, vault: provider.vault,
            recoveryAccess: provider.recoveryAccess, recovery: provider.recovery)
    }

}
