import Foundation
import KeepluneNative

// A borrowed private-directory capability only. Rust owns the exact copied
// recovery identity, publication rules and completion outcome.
final class NativeRecoveryMutationScopeProvider: @unchecked Sendable {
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
    func descriptor() -> KlRecoveryMutationScopePort {
        KlRecoveryMutationScopePort(abi_version: 1, reserved: 0,
            context: Unmanaged.passUnretained(self).toOpaque(),
            retain: { raw in _ = Unmanaged<NativeRecoveryMutationScopeProvider>.fromOpaque(raw!).retain() },
            release: { raw in Unmanaged<NativeRecoveryMutationScopeProvider>.fromOpaque(raw!).release() },
            with_scope: { raw, action, context in
                guard let raw, let action else { return UInt32(KL_INVALID_ARGUMENT) }
                let provider = Unmanaged<NativeRecoveryMutationScopeProvider>.fromOpaque(raw).takeUnretainedValue()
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

final class NativeRecoveryMutationScopeRegistration: @unchecked Sendable {
    let host: UInt64
    let request: UInt64
    let registration: UInt64
    private let mutex = NSLock()
    private var provider: NativeRecoveryMutationScopeProvider?
    init(host: UInt64, request: UInt64, access: NativeWriteDirectoryAccess,
         capability: WriteDirectoryCapability) throws {
        let provider = NativeRecoveryMutationScopeProvider(access: access, capability: capability)
        var registration: UInt64 = 0
        let code = kl_recovery_mutation_scope_register(host, request, provider.descriptor(), &registration)
        guard code == KL_OK, registration != 0 else {
            throw NativeCoreFailure(status: code == KL_OK ? UInt32(KL_INTERNAL) : code)
        }
        self.host = host; self.request = request; self.registration = registration; self.provider = provider
    }
    deinit { close() }
    func close() {
        mutex.lock()
        guard let provider else { mutex.unlock(); return }
        self.provider = nil
        mutex.unlock()
        // Never hold the ownership mutex while Rust releases or invokes a port.
        provider.revoke()
        _ = kl_recovery_mutation_scope_unregister(host, registration)
    }
}
