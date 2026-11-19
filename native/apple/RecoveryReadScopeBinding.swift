import Foundation
import KeepluneNative

// A private-directory capability only. Rust interprets the encrypted record and
// the exact source snapshot; this provider never decides recovery disposition.
final class NativeRecoveryReadScopeProvider: @unchecked Sendable {
    let access: NativeWriteDirectoryAccess
    let capability: WriteDirectoryCapability
    init(access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability) {
        self.access = access; self.capability = capability
    }
    func descriptor() -> KlRecoveryReadScopePort {
        KlRecoveryReadScopePort(abi_version: 1, reserved: 0,
            context: Unmanaged.passUnretained(self).toOpaque(),
            retain: { raw in _ = Unmanaged<NativeRecoveryReadScopeProvider>.fromOpaque(raw!).retain() },
            release: { raw in Unmanaged<NativeRecoveryReadScopeProvider>.fromOpaque(raw!).release() },
            with_scope: { raw, action, context in
                guard let raw, let action else { return UInt32(KL_INVALID_ARGUMENT) }
                let provider = Unmanaged<NativeRecoveryReadScopeProvider>.fromOpaque(raw).takeUnretainedValue()
                do {
                    return try provider.access.withDirectory(provider.capability) { lease in
                        try withLocalDirectoryScope(lease) { scope in action(context, scope) }
                    }
                } catch { return UInt32(KL_STALE_EPOCH) }
            })
    }
}

final class NativeRecoveryReadScopeRegistration: @unchecked Sendable {
    let host: UInt64
    let source: UInt64
    let registration: UInt64
    private let provider: NativeRecoveryReadScopeProvider
    private let mutex = NSLock()
    private var closed = false
    init(host: UInt64, source: UInt64, sourceID: Data,
         access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability) throws {
        guard sourceID.count == 32 else { throw NativeCoreFailure(status: UInt32(KL_INVALID_ARGUMENT)) }
        let provider = NativeRecoveryReadScopeProvider(access: access, capability: capability)
        var registration: UInt64 = 0
        let code = sourceID.withUnsafeBytes { bytes in
            kl_recovery_read_scope_register(host, source, bytes.bindMemory(to: UInt8.self).baseAddress,
                provider.descriptor(), &registration)
        }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        self.host = host; self.source = source; self.registration = registration; self.provider = provider
    }
    deinit { close() }
    @discardableResult
    func close() -> UInt32 {
        mutex.lock(); defer { mutex.unlock() }
        guard !closed else { return UInt32(KL_INVALID_HANDLE) }
        let status = kl_recovery_read_scope_unregister(host, registration)
        closed = kl_scoped_release_status(status) == KL_OK
        return status
    }
}
