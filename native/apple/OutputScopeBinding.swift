import Foundation
import KeepluneNative

// Owned destination directory capability only. Rust owns attachment lookup,
// revision checks, create-only publication and all commit outcome decisions.
final class NativeOutputScopeProvider: @unchecked Sendable {
    let access: NativeWriteDirectoryAccess
    let capability: WriteDirectoryCapability
    init(access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability) {
        self.access = access; self.capability = capability
    }
    func descriptor() -> KlOutputScopePort {
        KlOutputScopePort(abi_version: 1, reserved: 0,
            context: Unmanaged.passUnretained(self).toOpaque(),
            retain: { raw in _ = Unmanaged<NativeOutputScopeProvider>.fromOpaque(raw!).retain() },
            release: { raw in Unmanaged<NativeOutputScopeProvider>.fromOpaque(raw!).release() },
            with_scope: { raw, action, context in
                guard let raw, let action else { return UInt32(KL_INVALID_ARGUMENT) }
                let provider = Unmanaged<NativeOutputScopeProvider>.fromOpaque(raw).takeUnretainedValue()
                do {
                    return try provider.access.withDirectory(provider.capability) { lease in
                        try withLocalDirectoryScope(lease) { scope in action(context, scope) }
                    }
                } catch { return UInt32(KL_STALE_EPOCH) }
            })
    }
}

final class NativeOutputScopeRegistration: @unchecked Sendable {
    let host: UInt64
    let token: KlSessionToken
    let registration: UInt64
    private let provider: NativeOutputScopeProvider
    private let mutex = NSLock()
    private var closed = false
    init(host: UInt64, token: KlSessionToken, name: String,
         access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability) throws {
        let provider = NativeOutputScopeProvider(access: access, capability: capability)
        let bytes = Array(name.utf8)
        var registration: UInt64 = 0
        let code = bytes.withUnsafeBufferPointer {
            kl_output_scope_register(host, token, $0.baseAddress, $0.count, provider.descriptor(), &registration)
        }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        self.host = host; self.token = token; self.registration = registration; self.provider = provider
    }
    init(host: UInt64, recoverySource: UInt64, request: UInt64, name: String,
         access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability) throws {
        let provider = NativeOutputScopeProvider(access: access, capability: capability)
        let bytes = Array(name.utf8)
        var registration: UInt64 = 0
        let code = bytes.withUnsafeBufferPointer {
            kl_recovery_copy_output_scope_register(host, recoverySource, request,
                $0.baseAddress, $0.count, provider.descriptor(), &registration)
        }
        guard code == KL_OK else { throw NativeCoreFailure(status: code) }
        self.host = host; self.token = KlSessionToken(handle: 0, epoch: 0)
        self.registration = registration; self.provider = provider
    }
    deinit { close() }
    // The registration owns the grant until a caller explicitly transfers it
    // to the selected document. Retiring its Rust scope must not revoke the
    // transferred directory capability used to unlock/edit that document.
    func close(revokeDirectoryGrant: Bool = true) {
        mutex.lock()
        guard !closed else { mutex.unlock(); return }
        closed = true
        mutex.unlock()
        _ = kl_output_scope_unregister(host, registration)
        if revokeDirectoryGrant { provider.access.shutdown() }
    }
}
