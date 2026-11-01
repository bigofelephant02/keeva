import Foundation
import KeepluneNative

// A borrowed private recovery-directory capability only. Rust owns recovery
// authentication, exact fingerprint binding and transaction settlement.
final class NativeRecoveryCopyScopeProvider: @unchecked Sendable {
    private let access: NativeWriteDirectoryAccess
    private let capability: WriteDirectoryCapability
    private let mutex = NSLock()
    private var revoked = false
    init(access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability) {
        self.access = access; self.capability = capability
    }
    func revoke() { mutex.lock(); revoked = true; mutex.unlock() }
    private func check() throws {
        mutex.lock(); let active = !revoked; mutex.unlock()
        guard active, access.isCurrent(capability) else { throw FileAccessFailure.revoked }
    }
    func descriptor() -> KlRecoveryCopyScopePort {
        KlRecoveryCopyScopePort(abi_version: 1, reserved: 0,
            context: Unmanaged.passUnretained(self).toOpaque(),
            retain: { raw in _ = Unmanaged<NativeRecoveryCopyScopeProvider>.fromOpaque(raw!).retain() },
            release: { raw in Unmanaged<NativeRecoveryCopyScopeProvider>.fromOpaque(raw!).release() },
            with_scope: { raw, action, context in
                guard let raw, let action else { return UInt32(KL_INVALID_ARGUMENT) }
                let provider = Unmanaged<NativeRecoveryCopyScopeProvider>.fromOpaque(raw).takeUnretainedValue()
                do {
                    try provider.check()
                    try provider.access.withDirectory(provider.capability) { lease in
                        try provider.check()
                        try withLocalDirectoryScope(lease) { scope in
                            // Inner action status is Rust's business result.
                            // This callback reports only the outer lease status.
                            _ = action(context, scope)
                        }
                    }
                    try provider.check()
                    return UInt32(KL_OK)
                } catch { return UInt32(KL_STALE_EPOCH) }
            })
    }
}

final class NativeRecoveryCopyScopeRegistration: @unchecked Sendable {
    let host: UInt64
    let registration: UInt64
    private let mutex = NSLock()
    private var provider: NativeRecoveryCopyScopeProvider?
    init(host: UInt64, source: UInt64, sourceID: Data, expectedFingerprint: Data,
         access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability) throws {
        guard sourceID.count == 32, expectedFingerprint.count == 32 else {
            throw NativeCoreFailure(status: UInt32(KL_INVALID_ARGUMENT))
        }
        let provider = NativeRecoveryCopyScopeProvider(access: access, capability: capability)
        var registration: UInt64 = 0
        let code = sourceID.withUnsafeBytes { identity in
            expectedFingerprint.withUnsafeBytes { fingerprint in
                kl_recovery_copy_scope_register(host, source,
                    identity.bindMemory(to: UInt8.self).baseAddress,
                    fingerprint.bindMemory(to: UInt8.self).baseAddress,
                    provider.descriptor(), &registration)
            }
        }
        guard code == KL_OK, registration != 0 else {
            throw NativeCoreFailure(status: code == KL_OK ? UInt32(KL_INTERNAL) : code)
        }
        self.host = host; self.registration = registration; self.provider = provider
    }
    init(host: UInt64, source: UInt64, confirmation: UInt64,
         access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability) throws {
        guard confirmation != 0 else { throw NativeCoreFailure(status: UInt32(KL_INVALID_ARGUMENT)) }
        let provider = NativeRecoveryCopyScopeProvider(access: access, capability: capability)
        var registration: UInt64 = 0
        let code = kl_recovery_copy_scope_register_discard(host, source, confirmation,
            provider.descriptor(), &registration)
        guard code == KL_OK, registration != 0 else {
            throw NativeCoreFailure(status: code == KL_OK ? UInt32(KL_INTERNAL) : code)
        }
        self.host = host; self.registration = registration; self.provider = provider
    }
    deinit { close() }
    func close() {
        mutex.lock()
        guard let provider else { mutex.unlock(); return }
        self.provider = nil
        mutex.unlock()
        // Never hold the ownership mutex while Rust releases or invokes a port.
        provider.revoke()
        _ = kl_recovery_copy_scope_unregister(host, registration)
    }
}
