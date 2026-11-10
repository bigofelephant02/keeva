import Foundation
import KeepluneNative

// Only the destination lease and immutable basename cross the platform bridge.
// Rust owns creation candidates, encryption, outcome checks and cancellation.
final class NativeCreationScopeRegistration: @unchecked Sendable {
    let host: UInt64
    let registration: UInt64
    private let provider: NativeOutputScopeProvider
    private let mutex = NSLock()
    private var closed = false
    init(host: UInt64, request: UInt64 = 0, name: String,
         access: NativeWriteDirectoryAccess, capability: WriteDirectoryCapability) throws {
        let provider = NativeOutputScopeProvider(access: access, capability: capability)
        let bytes = Array(name.utf8)
        var registration: UInt64 = 0
        let code = bytes.withUnsafeBufferPointer {
            kl_creation_scope_register(host, request, $0.baseAddress, $0.count, provider.descriptor(), &registration)
        }
        guard code == KL_OK, registration != 0 else {
            throw NativeCoreFailure(status: code == KL_OK ? UInt32(KL_INTERNAL) : code)
        }
        self.host = host; self.registration = registration; self.provider = provider
    }
    func created(request: UInt64) -> Bool {
        var value: UInt8 = 0
        return kl_creation_scope_created(host, request, registration, &value) == KL_OK && value == 1
    }
    deinit { close() }
    @discardableResult
    func close(replacedByRust: Bool = false) -> UInt32 {
        mutex.lock()
        guard !closed else { mutex.unlock(); return UInt32(KL_INVALID_HANDLE) }
        closed = true; mutex.unlock()
        // The location owner controls grant transfer or shutdown.
        return replacedByRust ? UInt32(KL_OK) : kl_creation_scope_unregister(host, registration)
    }
}
